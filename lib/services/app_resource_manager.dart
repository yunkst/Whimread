/// 统一动态资源管理器（启动资源引导）
///
/// 背景（2026-09-13 APK 瘦身决策）：
///   - arm64 APK 135MB 中，UI 字体 ~38MB + libsds.so ~57MB 占 70%
///   - 连同 OCR 模型（~21MB，此前已动态化）统一纳入启动校验 + 下载
///   - manifest 沿用 OcrModelDownloader 验证过的模式：
///     COS 公开读 bucket + json manifest + sha256 校验 + 原子替换
///
/// 资源清单（`app-resources/v1/manifest.json`，各资源独立版本化）：
///   - ui_fonts  : Noto Serif/Sans SC 四个 ttf，下载后用 FontLoader 运行时注册
///   - local_dream_qnn : 嵌入式引擎 dlopen 的 QNN 运行库 .so 集合
///   - ocr_model : 不走本 manifest，由 OcrModelDownloader 独立下载（已有链路），
///     由 bootstrap 编排层统一调度与展示进度
///
/// 降级语义（所有失败都不阻塞进 App）：
///   - 字体缺失 → fontFamilyFallback 系统字体
///   - OCR 模型缺失 → OcrRestoreService 现有"模型下载中/失败"提示
///   - QNN 运行库缺失 → NPU 模型包启动时 engine_not_ready，CPU 包不受影响
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show ByteData, FontLoader;
import 'package:path_provider/path_provider.dart';

import 'logger_service.dart';
import 'verified_downloader.dart';

// ============================================================
// manifest 模型
// ============================================================

/// 资源 id 白名单字符集（同时用于目录名，杜绝 `../` 路径穿越）。
bool _isSafeResourceId(String id) =>
    RegExp(r'^[a-z0-9_]{1,64}$').hasMatch(id);

/// 资源文件名：单层文件名，无路径分隔符/`..`。
bool _isSafeResourceFileName(String name) =>
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(name) &&
    !name.contains('..');

/// 资源 URL 白名单：正式环境仅 https + COS 源站域名；测试允许 loopback http。
bool _isAllowedResourceUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.userInfo.isNotEmpty) return false;
  if (uri.scheme == 'https') return uri.host == 'cos.dazhi.site';
  if (uri.scheme == 'http') {
    return uri.host == '127.0.0.1' || uri.host == 'localhost';
  }
  return false;
}

/// manifest 中单个资源条目（一组文件 + 版本号）
class DynamicResourceSpec {
  final String id;
  final String version;
  final List<DynamicResourceFile> files;

  DynamicResourceSpec({
    required this.id,
    required this.version,
    required this.files,
  });

  factory DynamicResourceSpec.fromJson(Map<String, dynamic> j) {
    final id = j['id'] as String;
    if (!_isSafeResourceId(id)) {
      throw FormatException('资源 manifest id 非法: $id');
    }
    return DynamicResourceSpec(
      id: id,
      version: j['version'] as String? ?? '',
      files: (j['files'] as List<dynamic>)
          .map((e) => DynamicResourceFile.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class DynamicResourceFile {
  final String name;
  final String url;
  final String sha256;
  final int size;

  DynamicResourceFile({
    required this.name,
    required this.url,
    required this.sha256,
    required this.size,
  });

  factory DynamicResourceFile.fromJson(Map<String, dynamic> j) {
    final name = j['name'] as String;
    final url = j['url'] as String;
    final sha256 = j['sha256'] as String;
    final size = (j['size'] as num).toInt();
    if (!_isSafeResourceFileName(name)) {
      throw FormatException('资源 manifest 文件名非法: $name');
    }
    if (!_isAllowedResourceUrl(url)) {
      throw FormatException('资源 manifest URL 不受信任: $url');
    }
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha256)) {
      throw FormatException('资源 manifest sha256 非法: $name');
    }
    if (size < 0) {
      throw FormatException('资源 manifest size 非法: $name');
    }
    return DynamicResourceFile(
      name: name,
      url: url,
      sha256: sha256.toLowerCase(),
      size: size,
    );
  }
}

class AppResourcesManifest {
  final int manifestVersion;
  final Map<String, DynamicResourceSpec> resources; // id → spec

  AppResourcesManifest({required this.manifestVersion, required this.resources});

  factory AppResourcesManifest.fromJson(Map<String, dynamic> j) {
    final list = j['resources'] as List<dynamic>? ?? const [];
    final map = <String, DynamicResourceSpec>{};
    for (final e in list) {
      final spec = DynamicResourceSpec.fromJson(e as Map<String, dynamic>);
      map[spec.id] = spec;
    }
    return AppResourcesManifest(
      manifestVersion: (j['manifest_version'] as num?)?.toInt() ?? 1,
      resources: map,
    );
  }
}

// ============================================================
// 引导状态（UI 订阅）
// ============================================================

enum ResourceItemStatus { pending, checking, downloading, ready, failed }

class ResourceItemState {
  final String id;
  final ResourceItemStatus status;
  final int received;
  final int total;
  final String? error;

  const ResourceItemState({
    required this.id,
    this.status = ResourceItemStatus.pending,
    this.received = 0,
    this.total = 0,
    this.error,
  });

  double? get progress =>
      total <= 0 ? null : (received / total).clamp(0.0, 1.0);

  ResourceItemState copyWith({
    ResourceItemStatus? status,
    int? received,
    int? total,
    String? error,
  }) =>
      ResourceItemState(
        id: id,
        status: status ?? this.status,
        received: received ?? this.received,
        total: total ?? this.total,
        error: error ?? this.error,
      );
}

/// bootstrap 整体状态。itemIds 顺序即 UI 展示顺序。
class ResourceBootstrapState {
  final List<String> itemIds;
  final Map<String, ResourceItemState> items;
  final bool checking;   // 正在校验本地（尚未开始下载）
  final bool completed;  // 全部就绪（或无需下载）

  const ResourceBootstrapState({
    required this.itemIds,
    required this.items,
    this.checking = false,
    this.completed = false,
  });

  /// 总进度（已就绪资源按 100% 计入）。total 未知时返回 null。
  double? get overallProgress {
    var received = 0, total = 0, unknown = false;
    for (final id in itemIds) {
      final s = items[id];
      if (s == null) continue;
      if (s.status == ResourceItemStatus.ready) {
        total += 1;
        received += 1;
        continue;
      }
      if (s.total > 0) {
        total += s.total;
        received += s.received.clamp(0, s.total);
      } else {
        unknown = true;
      }
    }
    if (total == 0) return unknown ? null : 1.0;
    return received / total;
  }

  bool get hasFailure =>
      items.values.any((s) => s.status == ResourceItemStatus.failed);

  ResourceBootstrapState copyWith({
    Map<String, ResourceItemState>? items,
    bool? checking,
    bool? completed,
  }) =>
      ResourceBootstrapState(
        itemIds: itemIds,
        items: items ?? this.items,
        checking: checking ?? this.checking,
        completed: completed ?? this.completed,
      );
}

// ============================================================
// 管理器
// ============================================================

/// 统一资源 id 约定
abstract final class ResourceIds {
  static const String uiFonts = 'ui_fonts';
  static const String ocrModel = 'ocr_model';

  /// Local Dream 嵌入式引擎的 QNN 运行库（多个 .so，dlopen 语义，
  /// 不受 W^X exec 限制，可运行时下载）。
  /// 由启动资源引导统一下载，引擎启动只解析本地目录。
  static const String localDreamQnn = 'local_dream_qnn';
}

class AppResourceManager {
  /// 公网统一 manifest URL（只读，bucket 同 OCR 模型）
  /// 2026-12-10 从 CloudBase 桶迁移至独立 COS 桶(自定义源站域名 cos.dazhi.site)
  static const String manifestUrl =
      'https://cos.dazhi.site/'
      'app-resources/v1/manifest.json';

  static const int _maxRetries = 3;
  static const Duration _retryDelay = Duration(seconds: 5);

  final Dio _dio;
  final Duration retryDelay;

  AppResourceManager({Dio? dio, Duration? retryDelay})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(minutes: 30),
            )),
        retryDelay = retryDelay ?? _retryDelay;

  // ---- manifest ----
  Future<AppResourcesManifest> fetchManifest() async {
    final resp = await _dio.get<String>(
      manifestUrl,
      options: Options(responseType: ResponseType.plain),
    );
    return AppResourcesManifest.fromJson(
        json.decode(resp.data ?? '{}') as Map<String, dynamic>);
  }

  // ---- 本地目录：<appSupport>/dynamic_resources/<id>/ ----
  Future<Directory> resourceDir(String id) async {
    if (!_isSafeResourceId(id)) {
      throw ArgumentError.value(id, 'id', '非法资源 id（可能路径穿越）');
    }
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/dynamic_resources/$id');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 校验资源 spec 的文件名/URL 合法，防止绕过 `fromJson` 直接构造的脏数据。
  void _validateSpecFiles(DynamicResourceSpec spec) {
    if (!_isSafeResourceId(spec.id)) {
      throw FormatException('非法资源 id: ${spec.id}');
    }
    for (final f in spec.files) {
      if (!_isSafeResourceFileName(f.name)) {
        throw FormatException('非法资源文件名: ${f.name}');
      }
      if (!_isAllowedResourceUrl(f.url)) {
        throw FormatException('不受信任的资源 URL: ${f.url}');
      }
      if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(f.sha256)) {
        throw FormatException('非法资源 sha256: ${f.name}');
      }
    }
  }

  Future<File> _metaFile(String id) async =>
      File('${(await resourceDir(id)).path}/meta.json');

  /// 资源本地就绪且 sha256 匹配时返回本地文件路径表；否则返回 null。
  /// 就绪判定：所有文件存在 + sha256 匹配 spec（meta 版本号仅作日志参考，
  /// sha256 是唯一事实来源——模型/字体文件被用户清理后能自动重下）。
  Future<Map<String, String>?> localReadyFiles(DynamicResourceSpec spec) async {
    _validateSpecFiles(spec);
    final dir = await resourceDir(spec.id);
    final paths = <String, String>{};
    for (final f in spec.files) {
      final file = File('${dir.path}/${f.name}');
      if (!await file.exists()) return null;
      if (await sha256OfFile(file) != f.sha256) return null;
      paths[f.name] = file.path;
    }
    return paths;
  }

  /// 校验并按需下载一个资源。返回本地文件路径表。
  /// [onProgress] 以该资源全部文件的总字节为口径回报。
  Future<Map<String, String>> ensureResource(
    DynamicResourceSpec spec, {
    void Function(int received, int total)? onProgress,
  }) async {
    _validateSpecFiles(spec);
    final ready = await localReadyFiles(spec);
    if (ready != null) {
      LoggerService.instance.i(
        '动态资源 ${spec.id} 已就绪(sha256 命中) version=${spec.version}',
        category: LogCategory.general,
        tags: ['resource', spec.id, 'hit'],
      );
      onProgress?.call(1, 1);
      return ready;
    }

    final dir = await resourceDir(spec.id);
    final totalBytes = spec.files.fold<int>(0, (a, f) => a + f.size);
    var doneBytes = 0;
    final paths = <String, String>{};

    for (final f in spec.files) {
      final dest = File('${dir.path}/${f.name}');
      await _downloadWithRetry(
        url: f.url,
        expectSha256: f.sha256,
        dest: dest,
        label: '${spec.id}/${f.name}',
        onProgress: (rec, _) => onProgress?.call(doneBytes + rec, totalBytes),
      );
      doneBytes += f.size;
      paths[f.name] = dest.path;
    }

    // meta（仅记录用途，校验以 sha256 为准）
    final meta = await _metaFile(spec.id);
    final tmp = File('${meta.path}.tmp');
    await tmp.writeAsString(json.encode({
      'version': spec.version,
      'downloadedAt': DateTime.now().toIso8601String(),
    }));
    await tmp.rename(meta.path);

    return paths;
  }

  /// 下载 + sha256 校验 + 原子替换（带重试）。
  Future<void> _downloadWithRetry({
    required String url,
    required String expectSha256,
    required File dest,
    required String label,
    void Function(int received, int total)? onProgress,
  }) async {
    Object? lastErr;
    for (var attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        await _downloadOnce(url, expectSha256, dest, onProgress);
        return;
      } catch (e) {
        lastErr = e;
        LoggerService.instance.w(
          '动态资源 $label 下载失败(尝试 $attempt/$_maxRetries): $e',
          category: LogCategory.general,
          tags: ['resource', 'download', 'retry'],
        );
        if (attempt < _maxRetries) await Future.delayed(retryDelay);
      }
    }
    throw StateError('动态资源 $label 下载失败(重试 $_maxRetries 次): $lastErr');
  }

  Future<void> _downloadOnce(
    String url,
    String expectSha256,
    File dest,
    void Function(int received, int total)? onProgress,
  ) {
    return downloadVerified(
      dio: _dio,
      url: url,
      expectSha256: expectSha256,
      dest: dest,
      onProgress: onProgress,
    );
  }

  // ---- local_dream_qnn 专用 ----

  /// QNN 运行库是否已下载就绪（资源目录内存在任一 .so；不触发网络/下载）。
  /// 权威校验以 ensureResource 的 sha256 为准，这里仅供状态展示。
  Future<bool> localDreamQnnReady() async {
    final dir = await resourceDir(ResourceIds.localDreamQnn);
    if (!await dir.exists()) return false;
    await for (final e in dir.list()) {
      if (e is File && e.path.endsWith('.so')) return true;
    }
    return false;
  }

  // ---- ui_fonts 专用 ----

  /// 用 FontLoader 把下载的 ttf 注册进引擎（family 名与原打包字体一致，
  /// 主题/样式零改动）。必须在 UI 首帧后调用也安全——引擎热注册后自动重绘。
  ///
  /// 已注册过的 family 幂等跳过（FontLoader 重复 load 会抛重复注册）。
  Future<void> registerFonts(Map<String, String> nameToPath) async {
    // family → [(bytes, bold?)]，与 pubspec 原声明一致：
    // NotoSerifSC / NotoSansSC 各含 Regular + Bold(700)
    const families = <String, List<String>>{
      'NotoSerifSC': ['NotoSerifSC-Regular.ttf', 'NotoSerifSC-Bold.ttf'],
      'NotoSansSC': ['NotoSansSC-Regular.ttf', 'NotoSansSC-Bold.ttf'],
    };
    for (final entry in families.entries) {
      if (_registeredFamilies.contains(entry.key)) continue;
      final loader = FontLoader(entry.key);
      var added = 0;
      for (final fileName in entry.value) {
        final path = nameToPath[fileName];
        if (path == null) continue;
        final bytes = await File(path).readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        added++;
      }
      if (added == 0) continue;
      await loader.load();
      _registeredFamilies.add(entry.key);
      LoggerService.instance.i(
        '动态字体已注册 family=${entry.key} files=$added',
        category: LogCategory.general,
        tags: ['resource', ResourceIds.uiFonts, 'font-registered'],
      );
    }
  }

  static final Set<String> _registeredFamilies = {};
}
