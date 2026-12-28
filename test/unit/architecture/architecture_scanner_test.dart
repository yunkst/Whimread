import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../helpers/architecture_scanner.dart';

void main() {
  group('ArchitectureScanner', () {
    test('识别 UI 直接读取 RepositoryProvider，忽略注释和普通 repository', () {
      const source = '''
        // ref.read(oldRepositoryProvider);
        final repo = ref.read(novelRepositoryProvider);
        ref.watch(chapterRepositoryProvider.notifier);
        ref.read(novelRepository);
      ''';

      expect(
        ArchitectureScanner.repositoryProviderAccesses(source),
        unorderedEquals(
            ['novelRepositoryProvider', 'chapterRepositoryProvider']),
      );
    });

    test('WidgetRef 检查忽略注释但捕获字段和参数', () {
      expect(ArchitectureScanner.hasWidgetRef('// WidgetRef docs'), isFalse);
      expect(ArchitectureScanner.hasWidgetRef('final WidgetRef ref;'), isTrue);
      expect(ArchitectureScanner.hasWidgetRef('({required WidgetRef ref})'),
          isTrue);
    });

    test('全局可变状态检查覆盖 Notifier 与单例工厂', () {
      const source = '''
        static final ValueNotifier<int> counter = ValueNotifier(0);
        static final RetrySignals instance = RetrySignals._();
        factory LoggerService() => LoggerService._instance;
        static final RegExp pattern = RegExp('x');
      ''';

      final matches =
          ArchitectureScanner.globalMutableStateDeclarations(source);
      expect(matches, hasLength(3));
      expect(matches.any((m) => m.contains('ValueNotifier')), isTrue);
      expect(matches.any((m) => m.contains('RetrySignals')), isTrue);
      expect(matches.any((m) => m.contains('LoggerService')), isTrue);
    });

    test('SQL 边界检查捕获数据库类型与 SQL 形态调用', () {
      const source = '''
        final DatabaseExecutor executor = db;
        await db.query('bookshelf');
        await txn.rawUpdate('UPDATE bookshelf SET title = ?', ['x']);
        await executor.delete('bookshelf');
        await toolExecutor.execute('delete_chapter');
        items.delete('x');
      ''';

      final matches = ArchitectureScanner.sqlBoundaryViolations(source);
      expect(matches, contains('Database/DatabaseExecutor'));
      expect(matches.any((m) => m.contains('db.query')), isTrue);
      expect(matches.any((m) => m.contains('txn.rawUpdate')), isTrue);
      expect(matches.any((m) => m.contains('executor.delete')), isTrue);
      expect(matches.any((m) => m.contains('toolExecutor.execute')), isFalse);
      expect(matches.any((m) => m.contains('items.delete')), isFalse);
    });

    test('逻辑库行数按 part of 归属累计', () async {
      final dir =
          await Directory.systemTemp.createTemp('architecture_scanner_');
      addTearDown(() => dir.deleteSync(recursive: true));
      File write(String path, String content) {
        final file = File('${dir.path}/$path');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(content);
        return file;
      }

      final library =
          write('lib/foo.dart', "part 'foo_part.dart';\nclass Foo {}\n");
      final part = write('lib/foo_part.dart', 'part of;\nclass Bar {}\n');
      write('lib/other.dart', 'class Other {}\n');

      final groups = ArchitectureScanner.logicalLibraries([library, part]);
      expect(groups[ArchitectureScanner.normalizePath(library.path)],
          hasLength(2));
      expect(
        groups[ArchitectureScanner.normalizePath(library.path)]!
            .expand((file) => file.readAsLinesSync())
            .length,
        4,
      );
    });
  });
}
