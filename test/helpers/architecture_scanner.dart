import 'dart:io';

/// 架构守卫使用的轻量源码扫描工具。
///
/// 只做确定性的词法/正则检查，不替代 analyzer；重点避免注释、文档示例和
/// 非 SQL 的同名方法造成误报。
class ArchitectureScanner {
  ArchitectureScanner._();

  static String normalizePath(String path) => path.replaceAll('\\', '/');

  static List<File> collectDartFiles(Directory root) {
    return root
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where((file) => !file.path.endsWith('.g.dart'))
        .where((file) => !file.path.endsWith('.freezed.dart'))
        .toList()
      ..sort((a, b) => normalizePath(a.path).compareTo(normalizePath(b.path)));
  }

  static String relativeTo(String rootPath, File file) {
    final root = normalizePath(Directory(rootPath).absolute.path);
    final path = normalizePath(file.absolute.path);
    if (path == root) return '';
    if (path.startsWith('$root/')) return path.substring(root.length + 1);
    return path;
  }

  static String resolveRelative(String fromFile, String target) {
    final normalized = normalizePath(fromFile);
    final dir = normalized.substring(0, normalized.lastIndexOf('/') + 1);
    // POSIX 绝对路径以 '/' 开头：split('/') 产生的首空段若被当垃圾丢弃，
    // 根斜杠就丢了（Windows 盘符路径首段 'C:' 非空不受影响，Linux CI 才炸）。
    final isAbsolute = dir.startsWith('/');
    final parts = <String>[];
    for (final part in '$dir$target'.split('/')) {
      if (part.isEmpty || part == '.') continue;
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(part);
      }
    }
    return (isAbsolute ? '/' : '') + parts.join('/');
  }

  /// 去除注释但保留字符串内容，避免 URL 中的 `//` 被当成注释。
  static String stripComments(String source) {
    final out = StringBuffer();
    var i = 0;
    String? quote;
    while (i < source.length) {
      final c = source[i];
      final next = i + 1 < source.length ? source[i + 1] : '';

      if (quote != null) {
        out.write(c);
        if (c == '\\' && next.isNotEmpty) {
          out.write(next);
          i += 2;
          continue;
        }
        if (c == quote) quote = null;
        i++;
        continue;
      }

      if (c == '/' && next == '/') {
        i += 2;
        while (i < source.length && source[i] != '\n') {
          i++;
        }
        continue;
      }
      if (c == '/' && next == '*') {
        i += 2;
        while (i < source.length) {
          if (source[i] == '*' &&
              i + 1 < source.length &&
              source[i + 1] == '/') {
            i += 2;
            break;
          }
          i++;
        }
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
        out.write(c);
        i++;
        continue;
      }
      out.write(c);
      i++;
    }
    return out.toString();
  }

  static final RegExp _repositoryAccess = RegExp(
    r'\b(?:read|watch|listen)\s*\(\s*([A-Za-z_]\w*RepositoryProvider)\b',
  );

  static List<String> repositoryProviderAccesses(String source) {
    final code = stripComments(source);
    return _repositoryAccess
        .allMatches(code)
        .map((match) => match.group(1)!)
        .toSet()
        .toList();
  }

  static final RegExp _widgetRef = RegExp(r'\bWidgetRef\b');

  static bool hasWidgetRef(String source) =>
      _widgetRef.hasMatch(stripComments(source));

  static final RegExp _globalNotifier = RegExp(
    r'(?:static\s+)?(?:final\s+)?[A-Za-z_]\w*\s*=\s*(?:ValueNotifier|ChangeNotifier)\s*[<(]',
  );

  static final RegExp _singletonFactory = RegExp(
    r'\bstatic\s+final\s+[A-Za-z_]\w*\s+instance\s*=\s*[A-Za-z_]\w*\._\s*\(\s*\)\s*;',
  );

  static final RegExp _singletonAccessor = RegExp(
    r'\bfactory\s+[A-Za-z_]\w*\s*\(\s*\)\s*=>\s*[A-Za-z_]\w*\._instance\s*;',
  );

  static List<String> globalMutableStateDeclarations(String source) {
    final code = stripComments(source);
    final matches = <String>{};
    for (final re in [_globalNotifier, _singletonFactory, _singletonAccessor]) {
      for (final match in re.allMatches(code)) {
        matches.add(match.group(0)!.replaceAll(RegExp(r'\s+'), ' ').trim());
      }
    }
    return matches.toList();
  }

  static final RegExp _databaseExecutorType = RegExp(
    r'\b(?:Database|DatabaseExecutor)\b',
  );

  static final RegExp _sqlCall = RegExp(
    r'\b(db|txn|database|executor|_dbConn)\s*\.\s*'
    r'(rawQuery|rawInsert|rawUpdate|rawDelete|query|insert|update|delete|execute|batch|transaction)\s*\(',
  );

  static List<String> sqlBoundaryViolations(String source) {
    final code = stripComments(source);
    final matches = <String>{};
    if (_databaseExecutorType.hasMatch(code)) {
      matches.add('Database/DatabaseExecutor');
    }
    for (final match in _sqlCall.allMatches(code)) {
      final receiver = match.group(1)!;
      final method = match.group(2)!;
      // Agent 的 executor.execute(...) 是工具执行，不是 SQLite。
      if (receiver == 'executor' && method == 'execute') continue;
      matches.add(match.group(0)!);
    }
    return matches.toList();
  }

  /// 按 `part of` 归属把库文件与手写 part 合并成逻辑库。
  static Map<String, List<File>> logicalLibraries(List<File> files) {
    final byPath = <String, File>{};
    for (final file in files) {
      byPath[normalizePath(file.path)] = file;
    }

    final partToLibrary = <String, String>{};
    final partDirective = RegExp(
      r'''^\s*part\s+['"]([^'"]+)['"]\s*;''',
      multiLine: true,
    );
    final partOfDirective = RegExp(r'^\s*part\s+of\b', multiLine: true);

    for (final entry in byPath.entries) {
      final source = entry.value.readAsStringSync();
      for (final match in partDirective.allMatches(source)) {
        final target = resolveRelative(entry.key, match.group(1)!);
        partToLibrary[target] = entry.key;
      }
    }

    final groups = <String, List<File>>{
      for (final entry in byPath.entries) entry.key: [entry.value],
    };
    for (final entry in byPath.entries) {
      if (!partOfDirective.hasMatch(entry.value.readAsStringSync())) continue;
      final library = partToLibrary[entry.key];
      if (library != null) {
        groups[library]!.add(entry.value);
      }
    }
    return groups;
  }
}
