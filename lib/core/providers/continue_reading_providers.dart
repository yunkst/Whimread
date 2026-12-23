/// 续读数据 Provider（UI 2.0 P3 · 书架续读卡）
///
/// [continueReadingInfoProvider]：全书中「最近阅读」的一本 + 章节信息 +
/// 最后读到的句子（阅读锚点 → 章节缓存段落 → 句边界截取）。
/// [shelfLastReadTimesProvider]：全本最近阅读时间表（书架「最近阅读」排序）。
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:riverpod/riverpod.dart' show Ref;
import '../../models/chapter.dart';
import '../../models/novel.dart';
import '../../utils/sentence_selector.dart';
import '../../widgets/reader/reader_chapter_segment.dart';
import 'bookshelf_providers.dart';
import 'service_providers.dart'; // chapterLoaderProvider
import 'database_providers.dart';

part 'continue_reading_providers.g.dart';

/// 续读卡数据（最近阅读一本）
class ContinueReadingInfo {
  /// 小说
  final Novel novel;

  /// 上次阅读的章（0 基）
  final int chapterIndex;
  final Chapter chapter;

  /// 章节总数
  final int totalChapters;

  /// 上次读到的句子（锚点句边界截取；无锚点/无缓存时为空）
  final String lastLine;

  const ContinueReadingInfo({
    required this.novel,
    required this.chapterIndex,
    required this.chapter,
    required this.totalChapters,
    required this.lastLine,
  });

  /// 阅读进度（章节口径，0~1）
  double get percent =>
      totalChapters <= 0 ? 0 : (chapterIndex / totalChapters).clamp(0.0, 1.0);
}

/// 全本最近阅读时间表（novelUrl → lastReadTime 毫秒）
@riverpod
Future<Map<String, int>> shelfLastReadTimes(Ref ref) {
  return ref.watch(novelRepositoryProvider).getLastReadTimes();
}

/// 续读卡：最近阅读的一本（无阅读记录 / 书已不在架 / 章节为空 → null）
@riverpod
Future<ContinueReadingInfo?> continueReadingInfo(Ref ref) async {
  final repo = ref.watch(novelRepositoryProvider);
  final times = await repo.getLastReadTimes();
  if (times.isEmpty) return null;

  // 最近阅读的 novelUrl（书须仍在书架上）
  String url = '';
  int latest = 0;
  times.forEach((u, t) {
    if (t >= latest) {
      latest = t;
      url = u;
    }
  });
  final novels =
      ref.watch(bookshelfNovelsProvider).valueOrNull ?? const <Novel>[];
  final Novel? novel = novels.where((n) => n.url == url).firstOrNull;
  if (novel == null) return null;

  final int chapterIndex = await repo.getLastReadChapter(url);
  if (chapterIndex < 0) return null;

  final chapters =
      await ref.watch(chapterLoaderProvider).loadChapters(url);
  if (chapters.isEmpty) return null;
  final Chapter chapter =
      chapterIndex < chapters.length ? chapters[chapterIndex] : chapters.first;

  // 最后读到的句子：阅读锚点 → 章节缓存 → 锚点段落 → 句边界截取
  String lastLine = '';
  final anchor = await repo.getLastReadAnchor(url);
  if (anchor != null && anchor.chapterUrl == chapter.url) {
    final content =
        await ref.watch(chapterRepositoryProvider).getCachedChapter(chapter.url);
    if (content != null && content.isNotEmpty) {
      final paras = ReaderChapterSegment.splitParagraphs(content);
      if (anchor.paragraphIndex >= 0 &&
          anchor.paragraphIndex < paras.length) {
        final para = paras[anchor.paragraphIndex];
        final int offset =
            (anchor.paragraphRatio * para.length).round().clamp(0, para.length);
        final r = sentenceRangeAt(para, offset);
        lastLine = r == null
            ? para.substring(offset)
            : para.substring(r.start, r.end);
      }
    }
  }

  return ContinueReadingInfo(
    novel: novel,
    chapterIndex: chapterIndex,
    chapter: chapter,
    totalChapters: chapters.length,
    lastLine: lastLine,
  );
}
