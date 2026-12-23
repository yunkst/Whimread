/// 阅读器目录抽屉（UI 2.0，design/ui-redesign-v4.html · 05 目录抽屉）
///
/// 双页签：「目录」（全部章节，当前章高亮在读）、「书签 · 笔记」（合并
/// 列表：书签/划线/想法/AI 批注按章序+段序混排，点击定位到含偏移的页，
/// 长按删除——列表内管理为设计稿未覆盖的增强项）。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/constants/app_radius.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/reader_palette.dart';
import '../../models/chapter.dart';
import '../../models/reader_bookmark.dart';
import '../../models/reader_mark.dart';

/// 抽屉跳转结果：目标章 + 可选的章内锚点（书签·笔记条目定位用）
class TocJump {
  final int chapterIndex;

  /// 目标章节 URL（章删改/重排后按 URL 反查当前索引，防旧 index 跳错/越界）
  final String? chapterUrl;

  /// 章内段落序号（null = 仅跳章；书签/标注条目带值）
  final int? paragraphIndex;
  final double? ratio;

  const TocJump(this.chapterIndex,
      {this.chapterUrl, this.paragraphIndex, this.ratio});
}

/// 弹出目录抽屉；返回跳转目标（null = 直接关闭）
Future<TocJump?> showReaderTocDrawer({
  required BuildContext context,
  required ReaderBackground palette,
  required List<Chapter> chapters,
  required int currentIndex,
  required List<ReaderMark> marks,
  required List<ReaderBookmark> bookmarks,
  required Future<void> Function(ReaderMark mark) onDeleteMark,
  required Future<void> Function(ReaderBookmark bookmark) onDeleteBookmark,
}) {
  return showGeneralDialog<TocJump>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '目录',
    barrierColor: Colors.black.withValues(alpha: 0.42),
    transitionDuration: AppMotion.layer,
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ReaderTocDrawer(
          palette: palette,
          chapters: chapters,
          currentIndex: currentIndex,
          marks: marks,
          bookmarks: bookmarks,
          onDeleteMark: onDeleteMark,
          onDeleteBookmark: onDeleteBookmark,
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.layerEmphasized,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(-1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// 书签·笔记合并列表条目
class _MarkEntry {
  final ReaderMark? mark;
  final ReaderBookmark? bookmark;

  const _MarkEntry.mark(this.mark) : bookmark = null;
  const _MarkEntry.bookmark(this.bookmark) : mark = null;

  bool get isBookmark => bookmark != null;
  int get chapterIndex =>
      isBookmark ? bookmark!.chapterIndex : mark!.chapterIndex;
  String get chapterUrl =>
      isBookmark ? bookmark!.chapterUrl : mark!.chapterUrl;

  /// 按当前章节列表（chapterUrl）解析最新索引；找不到回退持久化旧值。
  int resolvedIndex(List<Chapter> chapters) {
    final i = chapters.indexWhere((c) => c.url == chapterUrl);
    return i >= 0 ? i : chapterIndex;
  }

  int get paragraphIndex =>
      isBookmark ? bookmark!.paragraphIndex : mark!.paragraphIndex;

  /// 引文行文本：书签=章标题；标注=选中文字
  String get quoteText =>
      isBookmark ? bookmark!.chapterTitle : mark!.selectedText;

  /// 批注行文本（划线/书签无）
  String? get noteText {
    if (isBookmark) return null;
    return mark!.note.isEmpty ? null : mark!.note;
  }

  ReaderMarkKind? get kind => isBookmark ? null : mark!.kind;
}

/// 目录抽屉本体
class ReaderTocDrawer extends StatefulWidget {
  final ReaderBackground palette;
  final List<Chapter> chapters;
  final int currentIndex;
  final List<ReaderMark> marks;
  final List<ReaderBookmark> bookmarks;
  final Future<void> Function(ReaderMark mark) onDeleteMark;
  final Future<void> Function(ReaderBookmark bookmark) onDeleteBookmark;

  const ReaderTocDrawer({
    super.key,
    required this.palette,
    required this.chapters,
    required this.currentIndex,
    required this.marks,
    required this.bookmarks,
    required this.onDeleteMark,
    required this.onDeleteBookmark,
  });

  @override
  State<ReaderTocDrawer> createState() => _ReaderTocDrawerState();
}

class _ReaderTocDrawerState extends State<ReaderTocDrawer> {
  int _tab = 0; // 0 目录 / 1 书签·笔记

  List<ReaderMark> _marks = const [];
  List<ReaderBookmark> _bookmarks = const [];

  @override
  void initState() {
    super.initState();
    _marks = List.of(widget.marks);
    _bookmarks = List.of(widget.bookmarks);
  }

  /// 书签+标注合并排序（章序号 → 段序号）
  List<_MarkEntry> get _entries {
    final List<_MarkEntry> list = [
      for (final m in _marks) _MarkEntry.mark(m),
      for (final b in _bookmarks) _MarkEntry.bookmark(b),
    ]..sort((a, b) {
        final byChapter = a.chapterIndex - b.chapterIndex;
        if (byChapter != 0) return byChapter;
        return a.paragraphIndex - b.paragraphIndex;
      });
    return list;
  }

  Future<void> _confirmDelete(_MarkEntry entry) async {
    final palette = widget.palette;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: palette.bgColor,
        title: Text('删除这条${entry.isBookmark ? '书签' : (entry.kind == ReaderMarkKind.ai ? 'AI 批注' : entry.kind?.displayName ?? '笔记')}？',
            style: AppTypography.head.copyWith(
                fontSize: 16, color: palette.inkColor)),
        content: Text(
          entry.isBookmark
              ? entry.bookmark!.chapterTitle
              : entry.mark!.selectedText,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.body.copyWith(
              fontSize: 13, color: palette.inkDimColor),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('取消',
                style: TextStyle(color: palette.inkDimColor)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('删除',
                style: TextStyle(color: palette.highlightColor)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (entry.isBookmark) {
      await widget.onDeleteBookmark(entry.bookmark!);
      if (!mounted) return;
      setState(() => _bookmarks
          .removeWhere((b) => b.chapterUrl == entry.bookmark!.chapterUrl));
    } else {
      await widget.onDeleteMark(entry.mark!);
      if (!mounted) return;
      setState(() => _marks.removeWhere((m) => m.id == entry.mark!.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    return Material(
      color: palette.bgColor,
      elevation: 0,
      child: SafeArea(
        child: Container(
          width: 300,
          decoration: BoxDecoration(
            border: Border(
              right: BorderSide(color: palette.lineColor),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 页签行（目录 n 章 / 书签·笔记 m 条）
              _buildTabs(palette),
              Divider(height: 1, color: palette.lineColor),
              Expanded(
                child: _tab == 0
                    ? _buildChapterList(palette)
                    : _buildMarkList(palette),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 页签行：文字 + 角标，选中态 ink 600 + 3px 琥珀下划线（设计稿 tabs2）
  Widget _buildTabs(ReaderBackground palette) {
    final List<_MarkEntry> entries = _entries;
    Widget tab(String label, int count, int index) {
      final bool selected = _tab == index;
      return Expanded(
        child: InkWell(
          onTap: () => setState(() => _tab = index),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 3,
                  color: selected
                      ? palette.highlightColor
                      : Colors.transparent,
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: selected
                          ? palette.inkColor
                          : palette.inkDimColor,
                    )),
                const SizedBox(width: 4),
                Text('$count',
                    style: TextStyle(
                        fontSize: 11, color: palette.inkDimColor)),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        tab('目录', widget.chapters.length, 0),
        tab('书签 · 笔记', entries.length, 1),
      ],
    );
  }

  /// 目录页签：全部章节
  Widget _buildChapterList(ReaderBackground palette) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      itemCount: widget.chapters.length,
      itemBuilder: (context, index) {
        final bool isCurrent = index == widget.currentIndex;
        final bool isRead = index < widget.currentIndex;
        return _TocRow(
          palette: palette,
          title: widget.chapters[index].title,
          index: index,
          isCurrent: isCurrent,
          isRead: isRead,
          onTap: () => Navigator.of(context).pop(TocJump(index)),
        );
      },
    );
  }

  /// 书签·笔记页签：合并列表 + 空态
  Widget _buildMarkList(ReaderBackground palette) {
    final List<_MarkEntry> entries = _entries;
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bookmark_border_rounded,
                size: 36, color: palette.inkDimColor),
            const SizedBox(height: AppSpacing.sm),
            Text('还没有书签和笔记',
                style: AppTypography.label.copyWith(
                    color: palette.inkColor)),
            const SizedBox(height: 4),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: Text(
                '长按正文可以划线、写想法；底栏可以加书签。',
                textAlign: TextAlign.center,
                style: AppTypography.caption
                    .copyWith(color: palette.inkDimColor),
              ),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final resolved = entry.resolvedIndex(widget.chapters);
        return _MarkRow(
          palette: palette,
          entry: entry,
          chapterNumber: resolved + 1,
          onTap: () => Navigator.of(context).pop(TocJump(
            resolved,
            chapterUrl: entry.chapterUrl,
            paragraphIndex: entry.paragraphIndex,
            ratio: entry.isBookmark ? entry.bookmark!.ratio : 0,
          )),
          onLongPress: () => _confirmDelete(entry),
        );
      },
    );
  }
}

/// 目录页签章节行
class _TocRow extends StatelessWidget {
  final ReaderBackground palette;
  final String title;
  final int index;
  final bool isCurrent;
  final bool isRead;
  final VoidCallback onTap;

  const _TocRow({
    required this.palette,
    required this.title,
    required this.index,
    required this.isCurrent,
    required this.isRead,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color textColor = isCurrent
        ? palette.bgColor
        : isRead
            ? palette.inkDimColor
            : palette.inkColor;
    return Material(
      color: isCurrent ? palette.inkColor.withValues(alpha: 0.92) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: Text(
                  '${index + 1}'.padLeft(2, '0'),
                  style: TextStyle(
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: textColor.withValues(alpha: 0.65),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.body.copyWith(
                    fontSize: 14,
                    color: textColor,
                    fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
              if (isCurrent && !isRead)
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: palette.highlightColor,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Text('在读',
                      style: TextStyle(
                          fontSize: 9.5, color: palette.inkColor)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 书签·笔记页签条目：引文行（左琥珀竖线）+ 批注行 + 元信息行
class _MarkRow extends StatelessWidget {
  final ReaderBackground palette;
  final _MarkEntry entry;
  final int chapterNumber;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _MarkRow({
    required this.palette,
    required this.entry,
    required this.chapterNumber,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final Color ink = palette.inkColor;
    final Color inkDim = palette.inkDimColor;
    final Color amber = palette.highlightColor;
    final String? note = entry.noteText;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.lineColor)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 引文行：左 2px 琥珀竖线 + 引文（书签=章标题，标注=选中文字）
              Container(
                padding: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(
                  border: Border(
                      left: BorderSide(width: 2, color: palette.highlightColor)),
                ),
                child: Text(
                  entry.quoteText.isEmpty
                      ? (entry.isBookmark
                          ? entry.bookmark!.chapterTitle
                          : '（无选中文本）')
                      : entry.quoteText,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, height: 1.65, color: ink),
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: 4),
                Text(note,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, height: 1.6, color: ink.withValues(alpha: 0.72))),
              ],
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(
                    entry.isBookmark
                        ? Icons.bookmark_rounded
                        : (entry.kind == ReaderMarkKind.ai
                            ? Icons.auto_awesome
                            : Icons.highlight),
                    size: 13,
                    color: entry.isBookmark || entry.kind == ReaderMarkKind.ai
                        ? amber
                        : inkDim,
                  ),
                  const SizedBox(width: 4),
                  Text('第 $chapterNumber 章',
                      style: TextStyle(fontSize: 11, color: inkDim)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
