/// 划词标注/阅读书签的刷新信号与按章聚合计数（UI 2.0 P3）
///
/// 写路径（阅读器保存/删除/清章）bump 信号；消费方（章节行批注角标、
/// 作品页）watch 计数 provider 自动刷新。
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:riverpod/riverpod.dart' show Ref;

import 'database_providers.dart';

part 'reader_mark_signal_providers.g.dart';

/// 划词标注写路径刷新信号（family by novelUrl，bump 自增）
@riverpod
class ReaderMarkSignal extends _$ReaderMarkSignal {
  @override
  int build(String novelUrl) => 0;

  /// 写操作成功后调用
  void bump() => state = state + 1;
}

/// 阅读书签写路径刷新信号（family by novelUrl）
@riverpod
class ReaderBookmarkSignal extends _$ReaderBookmarkSignal {
  @override
  int build(String novelUrl) => 0;

  /// 写操作成功后调用
  void bump() => state = state + 1;
}

/// 每章批注数（chapterUrl → 数量；章节行角标）。
/// watch 信号：标注写路径 bump 后自动重查。
@riverpod
Future<Map<String, int>> readerMarkCountByChapter(
  Ref ref,
  String novelUrl,
) async {
  ref.watch(readerMarkSignalProvider(novelUrl));
  final marks =
      await ref.watch(readerMarkRepositoryProvider).getForNovel(novelUrl);
  final Map<String, int> counts = <String, int>{};
  for (final m in marks) {
    counts[m.chapterUrl] = (counts[m.chapterUrl] ?? 0) + 1;
  }
  return counts;
}

/// 全本书签数（作品页页签角标）。watch 书签信号自动重查。
@riverpod
Future<int> readerBookmarkCount(Ref ref, String novelUrl) async {
  ref.watch(readerBookmarkSignalProvider(novelUrl));
  final bookmarks =
      await ref.watch(readerBookmarkRepositoryProvider).getForNovel(novelUrl);
  return bookmarks.length;
}
