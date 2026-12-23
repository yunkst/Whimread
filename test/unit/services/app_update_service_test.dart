/// AppUpdateService 更新源单测（GitHub Releases 唯一更新源）
///
/// 验证:
/// - 有可用 release → AppUpdateAvailable，并透传 SHA256SUMS 哈希
/// - 无 release / 非更新版本 → UpToDate
/// - GitHub 请求抛错 → CheckFailed（不误报「无新版本」）
/// - hasNewVersion 预发布版本比较契约保留
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:novel_app/models/github_release.dart';
import 'package:novel_app/services/app_update_check_exception.dart';
import 'package:novel_app/services/app_update_result.dart';
import 'package:novel_app/services/app_update_service.dart';
import 'package:novel_app/services/github_release_service.dart';

class _FakeGithubService implements GithubReleaseService {
  GithubRelease? release;
  Object? throwOnFetch;
  bool fetchCalled = false;

  /// SHA256SUMS 解析结果（null = 无校验文件）
  Map<String, String>? sha256Sums;

  @override
  Future<GithubRelease?> fetchLatestRelease({
    bool includePrerelease = false,
  }) async {
    fetchCalled = true;
    if (throwOnFetch != null) throw throwOnFetch!;
    return release;
  }

  @override
  Future<Map<String, String>?> fetchSha256Sums(GithubRelease release) async =>
      sha256Sums;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GithubRelease _githubRelease(String version) => GithubRelease(
      tagName: 'v$version',
      body: 'body',
      publishedAt: '2026-09-01T00:00:00Z',
      prerelease: false,
      draft: false,
      assets: [
        GithubAsset(
          name: 'app-arm64-v8a-release.apk',
          size: 1024,
          browserDownloadUrl: 'https://github.com/download/app-arm64-v8a.apk',
          contentType: 'application/vnd.android.package-archive',
        ),
      ],
    );

AppUpdateService _service(_FakeGithubService github) {
  return AppUpdateService(
    githubService: github,
    packageInfoGetter: () async => PackageInfo(
      appName: 'test',
      packageName: 'com.test.app',
      version: '1.0.0',
      buildNumber: '1',
    ),
  );
}

void main() {
  test('GitHub 有可用 release → AppUpdateAvailable', () async {
    final github = _FakeGithubService()
      ..release = _githubRelease('1.8.0')
      ..sha256Sums = {'app-arm64-v8a-release.apk': 'a' * 64};

    final result =
        await _service(github).checkForUpdateDetailed(forceCheck: true);

    expect(result, isA<AppUpdateAvailable>());
    expect((result as AppUpdateAvailable).version.downloadUrl,
        contains('github.com'));
    expect(github.fetchCalled, isTrue);
  });

  test('缺少 SHA256 校验信息 → CheckFailed（fail-closed，不静默跳过校验）', () async {
    final github = _FakeGithubService()..release = _githubRelease('1.8.0');

    final result =
        await _service(github).checkForUpdateDetailed(forceCheck: true);

    expect(result, isA<AppUpdateCheckFailed>());
    expect((result as AppUpdateCheckFailed).reason, contains('校验'));
  });

  test('AppVersion 携带 sha256：按文件名查 SHA256SUMS', () async {
    final github = _FakeGithubService()
      ..release = _githubRelease('1.8.0')
      ..sha256Sums = {'app-arm64-v8a-release.apk': 'b' * 64};

    final result =
        await _service(github).checkForUpdateDetailed(forceCheck: true);

    final available = result as AppUpdateAvailable;
    expect(available.version.sha256, 'b' * 64,
        reason: 'SHA256SUMS.txt 中所选 APK 的哈希必须传到下载校验');
  });

  test('GitHub 请求失败 → CheckFailed（不误报无新版本）', () async {
    final github = _FakeGithubService()
      ..throwOnFetch =
          AppUpdateCheckException('检查更新失败', cause: 'network_error');

    final result =
        await _service(github).checkForUpdateDetailed(forceCheck: true);

    expect(result, isA<AppUpdateCheckFailed>());
    expect(github.fetchCalled, isTrue);
  });

  test('无 release 时返回 UpToDate', () async {
    final github = _FakeGithubService();

    final result =
        await _service(github).checkForUpdateDetailed(forceCheck: true);

    expect(result, isA<AppUpdateUpToDate>());
  });

  test('两源无新版本时返回 UpToDate', () async {
    final github = _FakeGithubService()
      ..release = _githubRelease('1.0.0')
      ..sha256Sums = {'app-arm64-v8a-release.apk': 'a' * 64};

    final result = await _service(github).checkForUpdateDetailed();

    expect(result, isA<AppUpdateUpToDate>());
  });

  group('hasNewVersion 预发布版本比较', () {
    final service = AppUpdateService();

    test('正式版用户收到数值段更新的预发布', () {
      expect(service.hasNewVersion('1.9.0', '2.0.0-preview.1'), isTrue);
    });

    test('预览版之间按后缀序号递进', () {
      expect(service.hasNewVersion('2.0.0-preview.1', '2.0.0-preview.2'),
          isTrue);
      expect(service.hasNewVersion('2.0.0-preview.2', '2.0.0-preview.1'),
          isFalse);
    });

    test('预览版收到同版本的正式版', () {
      expect(service.hasNewVersion('2.0.0-preview.2', '2.0.0'), isTrue);
    });

    test('正式版不提示语义上更旧的预发布', () {
      expect(service.hasNewVersion('2.0.0', '2.0.0-preview.9'), isFalse);
    });

    test('两位数后缀按数值而非字符串比较', () {
      expect(service.hasNewVersion('2.0.0-preview.9', '2.0.0-preview.10'),
          isTrue);
    });

    test('相同版本与回退版本不提示', () {
      expect(service.hasNewVersion('1.0.0', '1.0.0'), isFalse);
      expect(service.hasNewVersion('1.0.0', '0.9.9'), isFalse);
    });

    test('更高正式版之后收到新预览版', () {
      expect(service.hasNewVersion('2.1.0', '2.2.0-preview.1'), isTrue);
    });

    test('非法版本号不抛异常，返回 false（保留历史契约）', () {
      expect(service.hasNewVersion('not-a-version', '2.0.0'), isFalse);
      expect(service.hasNewVersion('1.0.0', ''), isFalse);
    });
  });
}
