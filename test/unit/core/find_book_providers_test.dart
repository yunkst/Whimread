import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/find_book_providers.dart';
import 'package:novel_app/core/providers/services/core_service_providers.dart';
import 'package:novel_app/services/preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('无持久化数据时返回内置站点与空最近访问', () async {
    final prefs = FindBookPrefs(PreferencesService.instance);
    expect(await prefs.loadSites(), kDefaultFindBookSites);
    expect(await prefs.loadRecent(), isEmpty);
  });

  test('站点 JSON 损坏时回退默认站点', () async {
    await SharedPreferences.getInstance()
        .then((p) => p.setString('find_book_sites_json', '{broken'));
    final prefs = FindBookPrefs(PreferencesService.instance);
    expect(await prefs.loadSites(), kDefaultFindBookSites);
  });

  test('保存站点后可读回，空列表不被默认值覆盖', () async {
    final prefs = FindBookPrefs(PreferencesService.instance);
    const sites = [FindBookSite(name: '测试站', url: 'https://example.com')];
    await prefs.saveSites(sites);
    expect(await prefs.loadSites(), sites);
    await prefs.saveSites(const []);
    expect(await prefs.loadSites(), isEmpty);
  });

  test('默认站点使用当前可用域名', () {
    expect(
      kDefaultFindBookSites.map((site) => site.url),
      [
        'https://fanqienovel.com/',
        'https://www.zongheng.com/',
        'https://www.17k.com/',
        'https://www.jjwxc.net/',
      ],
    );
  });

  test('旧版默认站点自动迁移，自定义列表不被覆盖', () async {
    const legacy = [
      FindBookSite(name: '笔岸文学', url: 'https://www.bioan.com/'),
      FindBookSite(name: '星文网', url: 'https://www.xingwen.tv/'),
      FindBookSite(name: '沧浪书院', url: 'https://www.canglan.club/'),
      FindBookSite(name: '旧籍档案', url: 'https://www.jiudang.net/'),
    ];
    final prefs = FindBookPrefs(PreferencesService.instance);
    await prefs.saveSites(legacy);
    expect(await prefs.loadSites(), kDefaultFindBookSites);

    const custom = [FindBookSite(name: '我的站点', url: 'https://example.com')];
    await prefs.saveSites(custom);
    expect(await prefs.loadSites(), custom);
  });

  test('最近访问同 URL 去重置顶，并按 20 条截断', () async {
    final prefs = FindBookPrefs(PreferencesService.instance);
    await prefs.pushRecent(const FindBookRecent(
        title: '旧', url: 'https://a.test', visitedAtMs: 1));
    await prefs.pushRecent(const FindBookRecent(
        title: '新', url: 'https://a.test', visitedAtMs: 2));
    var recent = await prefs.loadRecent();
    expect(recent, hasLength(1));
    expect(recent.single.title, '新');

    for (var i = 0; i < 25; i++) {
      await prefs.pushRecent(
          FindBookRecent(title: '$i', url: 'https://$i.test', visitedAtMs: i));
    }
    recent = await prefs.loadRecent();
    expect(recent, hasLength(20));
    expect(recent.first.title, '24');
    expect(recent.last.title, '5');
  });

  test('provider 暴露异步站点与最近访问列表', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sites = await container.read(findBookSitesProvider.future);
    expect(sites, kDefaultFindBookSites);
    expect(await container.read(findBookRecentProvider.future), isEmpty);
    expect(container.read(findBookPrefsProvider), isA<FindBookPrefs>());
    // 引用 provider 本身，确保 core_service_providers 导入被测试覆盖。
    expect(container.read(preferencesServiceProvider), isNotNull);
  });
}
