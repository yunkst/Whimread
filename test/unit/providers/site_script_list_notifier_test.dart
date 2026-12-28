import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/webview_providers.dart';
import 'package:novel_app/models/site_script.dart';
import 'package:novel_app/repositories/site_script_repository.dart';
import 'package:novel_app/services/logger_service.dart';

class _FakeSiteScriptRepository implements SiteScriptRepository {
  Object? error;
  int reloads = 0;

  @override
  Future<List<SiteScript>> getAll(
      {int limit = 50, ScriptSource? sourceFilter}) async {
    reloads++;
    return const [];
  }

  @override
  Future<void> delete(String id) async {
    if (error != null) throw error!;
  }

  @override
  Future<void> setVerified(String id, bool verified) async {
    if (error != null) throw error!;
  }

  @override
  Future<void> markUsed(String id) async {
    if (error != null) throw error!;
  }

  @override
  Future<void> setDisplayName(String id, String displayName) async {
    if (error != null) throw error!;
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    if (error != null) throw error!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LoggerService.resetForTesting();
  });
  tearDown(LoggerService.resetForTesting);

  test('站点脚本写操作失败必须 rethrow，且不刷新列表', () async {
    final repo = _FakeSiteScriptRepository();
    final container = ProviderContainer(overrides: [
      siteScriptRepositoryProvider.overrideWithValue(repo),
    ]);
    addTearDown(container.dispose);
    final notifier = container.read(siteScriptListProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    final reloadsBefore = repo.reloads;

    repo.error = StateError('disk failed');
    await expectLater(notifier.deleteScript('s1'), throwsStateError);
    await expectLater(notifier.verifyScript('s1'), throwsStateError);
    await expectLater(
        notifier.renameScript('s1', 'new name'), throwsStateError);
    await expectLater(notifier.setScriptEnabled('s1', false), throwsStateError);
    expect(repo.reloads, reloadsBefore);
  });
}
