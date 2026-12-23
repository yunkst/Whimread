/// 找书页数据源（UI 2.0 P4 · design/ui-redesign-v4 屏 7「找书」）
///
/// 常用站点与最近访问均持久化在 SharedPreferences JSON。读路径是异步
/// provider（PreferencesService 的 getInstance 为异步），写路径经
/// [findBookPrefsProvider] 完成后 invalidate 对应列表。
library;

import 'dart:convert';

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
        name: json['name'] as String? ?? '',
        badge: json['badge'] as String?,
        url: json['url'] as String? ?? '',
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

  factory FindBookRecent.fromJson(Map<String, dynamic> json) => FindBookRecent(
        title: json['title'] as String? ?? '',
        url: json['url'] as String? ?? '',
        visitedAtMs: json['visitedAt'] as int? ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      other is FindBookRecent &&
      other.title == title &&
      other.url == url &&
      other.visitedAtMs == visitedAtMs;

  @override
  int get hashCode => Object.hash(title, url, visitedAtMs);
}

/// 内置默认站点（与设计稿 60-data.js 对齐；用户可在宫格「管理」增删）
const List<FindBookSite> kDefaultFindBookSites = [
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

  const FindBookPrefs(this._prefs);

  Future<List<FindBookSite>> loadSites() async {
    final raw = await _prefs.getString(_kSitesKey);
    if (raw.isEmpty) return kDefaultFindBookSites;
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => FindBookSite.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return kDefaultFindBookSites;
    }
  }

  Future<void> saveSites(List<FindBookSite> sites) async {
    await _prefs.setString(
        _kSitesKey, jsonEncode(sites.map((s) => s.toJson()).toList()));
  }

  Future<List<FindBookRecent>> loadRecent() async {
    final raw = await _prefs.getString(_kRecentKey);
    if (raw.isEmpty) return const <FindBookRecent>[];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => FindBookRecent.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return const <FindBookRecent>[];
    }
  }

  /// 同 URL 去重置顶，超限截尾
  Future<void> pushRecent(FindBookRecent entry) async {
    final list = (await loadRecent()).toList()
      ..removeWhere((e) => e.url == entry.url)
      ..insert(0, entry);
    if (list.length > _kRecentLimit) {
      list.removeRange(_kRecentLimit, list.length);
    }
    await _prefs.setString(
        _kRecentKey, jsonEncode(list.map((e) => e.toJson()).toList()));
  }

  Future<void> clearRecent() async {
    await _prefs.setString(_kRecentKey, '[]');
  }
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
