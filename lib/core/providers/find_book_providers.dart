/// 找书页数据源（UI 2.0 P4 · design/ui-redesign-v4 屏 7「找书」）
///
/// 常用站点与最近访问均持久化在 SharedPreferences JSON。读路径是异步
/// provider（PreferencesService 的 getInstance 为异步），写路径经
/// [findBookPrefsProvider] 完成后 invalidate 对应列表。
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../services/preferences_service.dart';
import 'services/core_service_providers.dart';

part 'find_book_providers.g.dart';

/// 常用站点条目
class FindBookSite {
  final String name;
  final String? badge;
  final String url;

  const FindBookSite({required this.name, this.badge, required this.url});

  String get displayBadge => badge ?? (name.isEmpty ? '书' : name[0]);

  Map<String, dynamic> toJson() =>
      {'name': name, if (badge != null) 'badge': badge, 'url': url};

  factory FindBookSite.fromJson(Map<String, dynamic> json) => FindBookSite(
        name: json['name']?.toString() ?? '',
        badge: json['badge']?.toString(),
        url: json['url']?.toString() ?? '',
      );

  @override
  bool operator ==(Object other) =>
      other is FindBookSite &&
      other.name == name &&
      other.badge == badge &&
      other.url == url;

  @override
  int get hashCode => Object.hash(name, badge, url);
}

/// 最近访问条目
class FindBookRecent {
  final String title;
  final String url;
  final int visitedAtMs;

  const FindBookRecent({
    required this.title,
    required this.url,
    required this.visitedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'url': url,
        'visitedAt': visitedAtMs,
      };

  factory FindBookRecent.fromJson(Map<String, dynamic> json) {
    final rawVisited = json['visitedAt'];
    return FindBookRecent(
      title: json['title']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      visitedAtMs: rawVisited is num
          ? rawVisited.toInt()
          : int.tryParse('$rawVisited') ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FindBookRecent &&
      other.title == title &&
      other.url == url &&
      other.visitedAtMs == visitedAtMs;

  @override
  int get hashCode => Object.hash(title, url, visitedAtMs);
}

/// 内置默认站点。用户可在宫格「管理」增删。
const List<FindBookSite> kDefaultFindBookSites = [
  FindBookSite(name: '番茄小说', url: 'https://fanqienovel.com/'),
  FindBookSite(name: '纵横中文网', url: 'https://www.zongheng.com/'),
  FindBookSite(name: '17K 小说', badge: '17K', url: 'https://www.17k.com/'),
  FindBookSite(name: '晋江文学城', url: 'https://www.jjwxc.net/'),
];

/// 旧版内置站点。域名已失效，仅用于把“未修改过默认列表”的老用户
/// 自动迁移到新列表；用户自定义列表不会被覆盖。
const List<FindBookSite> _legacyDefaultFindBookSites = [
  FindBookSite(name: '笔岸文学', url: 'https://www.bioan.com/'),
  FindBookSite(name: '星文网', url: 'https://www.xingwen.tv/'),
  FindBookSite(name: '沧浪书院', url: 'https://www.canglan.club/'),
  FindBookSite(name: '旧籍档案', url: 'https://www.jiudang.net/'),
];

const String _kSitesKey = 'find_book_sites_json';
const String _kRecentKey = 'find_book_recent_json';
const int _kRecentLimit = 20;

/// 找书偏好读写（SharedPreferences 小数据，无需 SQLite）
class FindBookPrefs {
  final PreferencesService _prefs;

  FindBookPrefs(this._prefs);

  /// 写队列：最近访问会在 WebView 每次 onLoadStop 时写入，并发读-改-写
  /// 会丢更新；所有写操作串行执行。
  Future<void> _writeQueue = Future<void>.value();

  Future<void> _enqueue(Future<void> Function() op) {
    final next = _writeQueue.then((_) => op());
    _writeQueue = next.catchError((_) {});
    return next;
  }

  Future<List<FindBookSite>> loadSites() async {
    final raw = await _prefs.getString(_kSitesKey);
    if (raw.isEmpty) return kDefaultFindBookSites;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return kDefaultFindBookSites;
      final out = <FindBookSite>[];
      for (final e in decoded) {
        if (e is! Map) continue;
        try {
          final site = FindBookSite.fromJson(Map<String, dynamic>.from(e));
          if (site.name.isEmpty || site.url.isEmpty) continue;
          out.add(site);
        } catch (_) {
          // 单条坏数据只跳过该条
        }
      }
      if (listEquals(out, _legacyDefaultFindBookSites)) {
        return kDefaultFindBookSites;
      }
      return out;
    } catch (_) {
      return kDefaultFindBookSites;
    }
  }

  Future<void> saveSites(List<FindBookSite> sites) {
    final encoded = jsonEncode(sites.map((s) => s.toJson()).toList());
    return _enqueue(() => _prefs.setString(_kSitesKey, encoded));
  }

  Future<List<FindBookRecent>> loadRecent() async {
    final raw = await _prefs.getString(_kRecentKey);
    if (raw.isEmpty) return const <FindBookRecent>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <FindBookRecent>[];
      final out = <FindBookRecent>[];
      for (final e in decoded) {
        if (e is! Map) continue;
        try {
          final item = FindBookRecent.fromJson(Map<String, dynamic>.from(e));
          if (item.url.isEmpty) continue;
          out.add(item);
        } catch (_) {
          // 单条坏数据只跳过该条
        }
      }
      return out;
    } catch (_) {
      return const <FindBookRecent>[];
    }
  }

  /// 同 URL 去重置顶，超限截尾
  Future<void> pushRecent(FindBookRecent entry) {
    // 只接受 http/https 访问记录，过滤异常 scheme
    final uri = Uri.tryParse(entry.url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return Future.value();
    }
    return _enqueue(() async {
      final list = (await loadRecent()).toList()
        ..removeWhere((e) => e.url == entry.url)
        ..insert(0, entry);
      if (list.length > _kRecentLimit) {
        list.removeRange(_kRecentLimit, list.length);
      }
      await _prefs.setString(
          _kRecentKey, jsonEncode(list.map((e) => e.toJson()).toList()));
    });
  }

  Future<void> clearRecent() =>
      _enqueue(() => _prefs.setString(_kRecentKey, '[]'));
}

@riverpod
FindBookPrefs findBookPrefs(Ref ref) {
  return FindBookPrefs(ref.watch(preferencesServiceProvider));
}

/// 常用站点列表
@riverpod
Future<List<FindBookSite>> findBookSites(Ref ref) {
  return ref.watch(findBookPrefsProvider).loadSites();
}

/// 最近访问列表
@riverpod
Future<List<FindBookRecent>> findBookRecent(Ref ref) {
  return ref.watch(findBookPrefsProvider).loadRecent();
}

/// 写路径：保存站点后刷新宫格。
Future<void> writeFindBookSites(
    ProviderContainer container, List<FindBookSite> sites) async {
  await container.read(findBookPrefsProvider).saveSites(sites);
  container.invalidate(findBookSitesProvider);
}

/// 写路径：记录访问后刷新最近访问。
Future<void> recordFindBookVisit(
    ProviderContainer container, String title, String url) async {
  await container.read(findBookPrefsProvider).pushRecent(FindBookRecent(
        title: title.isEmpty ? url : title,
        url: url,
        visitedAtMs: DateTime.now().millisecondsSinceEpoch,
      ));
  container.invalidate(findBookRecentProvider);
}

/// 写路径：清空最近访问。
Future<void> clearFindBookRecent(ProviderContainer container) async {
  await container.read(findBookPrefsProvider).clearRecent();
  container.invalidate(findBookRecentProvider);
}
