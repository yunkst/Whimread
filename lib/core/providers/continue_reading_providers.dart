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

  /// 阅读进度（与 shelf_filter.readPercent 同口径：(index + 1) / 总数）
  double get percent => totalChapters <= 0
      ? 0
      : ((chapterIndex + 1) / totalChapters).clamp(0.0, 1.0);
}

/// 全本最近阅读时间表（novelUrl → lastReadTime 毫秒）
@riverpod
Future<Map<String, int>> shelfLastReadTimes(Ref ref) {
  return ref.watch(novelRepositoryProvider).getLastReadTimes();
}

/// 续读卡：最近阅读的一本（无阅读记录 / 书已不在架 / 章节为空 → null）
///
/// 注意：所有 `ref.watch` 必须在首个 `await` 之前完成。Riverpod 在 provider
/// 重算时会清空旧依赖订阅；若在 `await` 之后才 watch 一个 autoDispose
/// provider（此前是 `bookshelfNovelsProvider`），它在等待期间会因失去监听被
/// 销毁，随后重建成 loading → 返回 null → 完成通知又触发本 provider 重算，
/// 形成无限重启循环，导致书架续读卡占位（120dp）与空态（8dp）每帧交替、
/// 整页上下抖动（2026-12-23 预览版实证）。
///
/// 同时不走 `bookshelfNovelsProvider` / `currentBookshelfProvider`：续读卡是
/// 全书维度，不应受当前选中分架影响；并只从主线小说（`getNovels` 排除番外行）
/// 中挑选最近阅读的一本。
@riverpod
Future<ContinueReadingInfo?> continueReadingInfo(Ref ref) async {
  final repo = ref.watch(novelRepositoryProvider);
  final chapterLoader = ref.watch(chapterLoaderProvider);
  final chapterRepository = ref.watch(chapterRepositoryProvider);

  final times = await repo.getLastReadTimes();
  if (times.isEmpty) return null;

  // 在书架主线小说中挑 lastReadTime 最大的一本（排除番外行，也不依赖分架）。
  final novels = await repo.getNovels();
  Novel? novel;
  var latest = -1;
  for (final n in novels) {
    final t = times[n.url];
    if (t != null && t >= latest) {
      latest = t;
      novel = n;
    }
  }
  if (novel == null) return null;

  final url = novel.url;
  final int chapterIndex = await repo.getLastReadChapter(url);
  if (chapterIndex < 0) return null;

  final chapters = await chapterLoader.loadChapters(url);
  if (chapters.isEmpty) return null;
  // 章数变少导致旧索越界时回落第一章，同时对外返回修正后的 index，
  // 避免卡片「第 N 章 + 第一章标题」错位。
  final int effectiveIndex =
      chapterIndex < chapters.length ? chapterIndex : 0;
  final Chapter chapter = chapters[effectiveIndex];

  // 最后读到的句子：阅读锚点 → 章节缓存 → 锚点段落 → 句边界截取
  String lastLine = '';
  final anchor = await repo.getLastReadAnchor(url);
  if (anchor != null && anchor.chapterUrl == chapter.url) {
    final content = await chapterRepository.getCachedChapter(chapter.url);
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
    chapterIndex: effectiveIndex,
    chapter: chapter,
    totalChapters: chapters.length,
    lastLine: lastLine,
  );
}
