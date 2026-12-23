import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../models/github_release.dart';
import 'logger_service.dart';

/// GitHub Releases API 服务
///
/// 从 GitHub Releases 获取最新版本信息并下载 APK
class GithubReleaseService {
  static const String _apiBase = 'https://api.github.com';
  static const String _repoOwner = 'yunkst';
  static const String _repoName = 'Whimread';

  final Dio _dio;

  GithubReleaseService({Dio? dio})
      : _dio = dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 15), receiveTimeout: const Duration(seconds: 15)));

  /// 获取最新 Release 信息
  ///
  /// - [includePrerelease] 为 false（默认，stable 通道）时，调用
  ///   `/repos/{owner}/{repo}/releases/latest`：GitHub API 原生会跳过所有
  ///   prerelease，永远只返回最新的稳定版。
  /// - [includePrerelease] 为 true（preview 通道）时，调用
  ///   `/repos/{owner}/{repo}/releases?per_page=10` 拉取最近 10 条，
  ///   然后客户端按 `created_at` 降序取最新一条（排除 draft）。
  ///   GitHub API 默认排序在 prerelease 存在时不可靠（讨论 #21901），
  ///   所以客户端显式排序确保拿到发布时间最新的版本。
  ///
  /// 返回 null 表示无可用 release 或网络错误。
  Future<GithubRelease?> fetchLatestRelease({
    bool includePrerelease = false,
  }) async {
    try {
      final path = includePrerelease
          ? '/repos/$_repoOwner/$_repoName/releases?per_page=10'
          : '/repos/$_repoOwner/$_repoName/releases/latest';
      final url = '$_apiBase$path';
      LoggerService.instance.d(
        'GitHub API: $url',
        category: LogCategory.network,
        tags: ['update', 'github', includePrerelease ? 'preview' : 'stable'],
      );

      final response = await _dio.get<dynamic>(url);

      if (response.statusCode == 200 && response.data != null) {
        // latest 接口返回单个对象；列表接口返回数组。
        // preview 通道需要客户端按 created_at desc 排序取最新一条，
        // 因为 GitHub API 默认排序在 prerelease 存在时不可靠。
        final dynamic data = response.data;
        final GithubRelease release;
        if (data is List) {
          if (data.isEmpty) return null;
          final releases = data
              .map((e) => GithubRelease.fromJson(e as Map<String, dynamic>))
              .where((r) => !r.draft) // draft 永远跳过
              .toList();
          if (releases.isEmpty) return null;
          // 按 created_at 降序取最新一条
          // （publishedAt 是 String 类型，ISO 8601 格式直接按字符串排序即可）
          releases.sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
          release = releases.first;
        } else {
          release = GithubRelease.fromJson(data as Map<String, dynamic>);
        }

        // draft 永远跳过（preview 通道已在列表筛选时跳过，
        // stable 通道 /latest 不返回 draft，此处双保险）
        if (release.draft) {
          LoggerService.instance.d(
            '跳过 draft: ${release.tagName}',
            category: LogCategory.network,
            tags: ['update', 'github'],
          );
          return null;
        }

        // prerelease：stable 通道跳过，preview 通道接受
        if (release.prerelease && !includePrerelease) {
          LoggerService.instance.d(
            'stable 通道跳过 prerelease: ${release.tagName}',
            category: LogCategory.network,
            tags: ['update', 'github'],
          );
          return null;
        }

        // 确认有 APK asset
        if (release.apkAsset == null) {
          LoggerService.instance.w(
            'Release ${release.tagName} 无 APK asset',
            category: LogCategory.network,
            tags: ['update', 'github'],
          );
          return null;
        }

        return release;
      }

      return null;
    } on DioException catch (e) {
      // 404 = 没有 release，静默处理
      if (e.response?.statusCode == 404) {
        LoggerService.instance.d(
          'GitHub: 无 latest release (404)',
          category: LogCategory.network,
          tags: ['update', 'github'],
        );
        return null;
      }

      LoggerService.instance.e(
        'GitHub API 请求失败: ${e.message}',
        category: LogCategory.network,
        tags: ['update', 'github', 'error'],
      );
      return null;
    } catch (e) {
      LoggerService.instance.e(
        '获取 GitHub Release 失败: $e',
        category: LogCategory.network,
        tags: ['update', 'github', 'error'],
      );
      return null;
    }
  }

  /// 下载 release 附带的 SHA256SUMS.txt，解析为 文件名→哈希 映射。
  ///
  /// 发布流水线随 APK 一起上传 SHA256SUMS.txt（`sha256sum app-*.apk` 产物，
  /// 行格式 `<hash>  <filename>`）。旧 release 可能没有该 asset；尽力而为，
  /// 任何失败都返回 null（调用方跳过校验，不阻断更新流程）。
  Future<Map<String, String>?> fetchSha256Sums(GithubRelease release) async {
    try {
      final GithubAsset sumsAsset;
      final candidates = release.assets
          .where((a) => a.name.toUpperCase() == 'SHA256SUMS.TXT')
          .toList();
      if (candidates.isEmpty) return null;
      sumsAsset = candidates.first;
      if (!_isTrustedUpdateUrl(sumsAsset.browserDownloadUrl)) {
        LoggerService.instance.w(
          'SHA256SUMS 地址不受信任: ${sumsAsset.browserDownloadUrl}',
          category: LogCategory.network,
          tags: ['update', 'github', 'checksum', 'untrusted'],
        );
        return null;
      }

      final response = await _dio.get<String>(
        sumsAsset.browserDownloadUrl,
        options: Options(responseType: ResponseType.plain),
      );
      final text = response.data;
      if (text == null || text.isEmpty) return null;

      final result = <String, String>{};
      for (final line in text.split('\n')) {
        final parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length >= 2 &&
            parts.first.isNotEmpty &&
            RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(parts.first)) {
          result[parts.last] = parts.first.toLowerCase();
        }
      }
      return result;
    } catch (e) {
      LoggerService.instance.d(
        '获取 SHA256SUMS 失败（跳过校验）: $e',
        category: LogCategory.network,
        tags: ['update', 'github', 'checksum'],
      );
      return null;
    }
  }

  /// 下载 APK 文件
  ///
  /// [downloadUrl] GitHub asset 的 browser_download_url（完整 URL）
  /// [fileName] 保存的文件名（如 novel_app_v1.7.7.apk）
  /// [expectedSha256] 发布方提供的安装包 SHA256；提供则下载后校验，
  /// 不匹配时删除文件并返回 false（写入应用私有目录，无需存储权限）
  /// [onProgress] 进度回调 0.0-1.0
  /// [onStatus] 状态文本回调
  /// 更新链路 URL 白名单：仅允许 https + GitHub 官方/资源域名。
  static bool _isTrustedUpdateUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery) {
      return false;
    }
    const hosts = {
      'github.com',
      'objects.githubusercontent.com',
      'release-assets.githubusercontent.com',
    };
    return hosts.contains(uri.host.toLowerCase());
  }

  /// 文件名清洗：版本号来自远端 tag，禁止路径分隔符/.. 注入。
  static String _safeFileName(String name) =>
      name.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');

  Future<bool> downloadApk({
    required String downloadUrl,
    required String fileName,
    String? expectedSha256,
    void Function(double progress)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    try {
      onStatus?.call('准备下载...');

      // 校验信息缺失 / URL 不受信任时 fail-closed，不下载未校验的 APK。
      if (expectedSha256 == null ||
          !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(expectedSha256)) {
        LoggerService.instance.e(
          'APK 下载缺少有效 SHA256 校验值，已拒绝下载',
          category: LogCategory.network,
          tags: ['update', 'download', 'checksum', 'missing'],
        );
        onStatus?.call('缺少安装包校验信息，已取消更新');
        return false;
      }
      if (!_isTrustedUpdateUrl(downloadUrl)) {
        LoggerService.instance.e(
          'APK 下载地址不受信任，已拒绝下载: $downloadUrl',
          category: LogCategory.network,
          tags: ['update', 'download', 'untrusted'],
        );
        onStatus?.call('更新下载地址不安全，已取消更新');
        return false;
      }
      final safeFileName = _safeFileName(fileName);

      // 获取下载目录（应用私有支持目录 filesDir/updates，Android 无需存储
      // 权限，且与 FileProvider files-path 白名单一致）
      final directory = await getApplicationSupportDirectory();
      final updatesDir = Directory('${directory.path}/updates');
      if (!await updatesDir.exists()) {
        await updatesDir.create(recursive: true);
      }

      final filePath = '${updatesDir.path}/$safeFileName';

      // 如果已存在同名文件，先删除
      final existingFile = File(filePath);
      if (await existingFile.exists()) {
        await existingFile.delete();
      }

      onStatus?.call('开始下载...');

      LoggerService.instance.i(
        '从 GitHub 下载 APK: $downloadUrl',
        category: LogCategory.network,
        tags: ['update', 'download'],
      );

      await _dio.download(
        downloadUrl,
        filePath,
        options: Options(
          receiveTimeout: const Duration(minutes: 10),
        ),
        onReceiveProgress: (received, total) {
          if (total > 0) {
            final progress = received / total;
            onProgress?.call(progress);
          }
        },
      );

      onStatus?.call('校验安装包...');
      // 流式计算（APK 数十 MB，避免整文件读进内存）
      final digest = await sha256.bind(File(filePath).openRead()).first;
      if (digest.toString().toLowerCase() !=
          expectedSha256.toLowerCase()) {
        try {
          await File(filePath).delete();
        } catch (_) {}
        LoggerService.instance.e(
          'APK SHA256 校验失败，已删除: expected=$expectedSha256 actual=$digest',
          category: LogCategory.network,
          tags: ['update', 'download', 'checksum', 'error'],
        );
        onStatus?.call('安装包校验失败，已放弃安装');
        return false;
      }

      onStatus?.call('下载完成');
      onProgress?.call(1.0);

      LoggerService.instance.i(
        'APK 下载完成: $filePath',
        category: LogCategory.network,
        tags: ['update', 'download', 'success'],
      );

      return true;
    } on DioException catch (e) {
      LoggerService.instance.e(
        'APK 下载失败: ${e.message}',
        category: LogCategory.network,
        tags: ['update', 'download', 'error'],
      );

      if (e.response != null) {
        onStatus?.call('下载失败: 服务器错误 ${e.response?.statusCode}');
      } else {
        onStatus?.call('下载失败: ${e.message ?? "网络错误"}');
      }

      return false;
    } catch (e) {
      LoggerService.instance.e(
        'APK 下载异常: $e',
        category: LogCategory.network,
        tags: ['update', 'download', 'error'],
      );
      onStatus?.call('下载出错: $e');
      return false;
    }
  }
}
