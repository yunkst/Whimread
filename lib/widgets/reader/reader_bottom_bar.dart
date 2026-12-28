/// 阅读器底栏（UI 2.0，design/ui-redesign-v4.html · 05 阅读器·菜单态）
///
/// 章节滑杆（拖动跳章）+ 五件套：目录 / 书签 / 日夜 / Aa / 伴读。
/// 书签按章 toggle（P2），当前章已加时琥珀高亮。配色跟随阅读背景，
/// 浮于正文之上。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_motion.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/theme/reader_palette.dart';

/// 底栏
class ReaderBottomBar extends StatefulWidget {
  /// 当前章序号（0 基）
  final int currentIndex;

  /// 章节总数
  final int totalChapters;

  /// 阅读背景（配色）
  final ReaderBackground palette;

  /// 滑杆松手提交跳章（拖动中只更新本地预览，避免每 tick 触发切章加载）
  final ValueChanged<int> onChapterSelected;

  /// 目录
  final VoidCallback onToc;

  /// 书签：当前章是否已加（高亮态）；按下 toggle（P2）
  final bool isBookmarked;
  final VoidCallback onBookmark;

  /// 日/夜切换
  final VoidCallback onToggleNight;

  /// 当前背景是否为深色（夜间按钮图标切换）
  final bool isDarkBackground;

  /// Aa 设置面板
  final VoidCallback onSettings;

  /// 伴读
  final VoidCallback onCompanion;

  const ReaderBottomBar({
    super.key,
    required this.currentIndex,
    required this.totalChapters,
    required this.palette,
    required this.onChapterSelected,
    required this.onToc,
    required this.isBookmarked,
    required this.onBookmark,
    required this.onToggleNight,
    required this.isDarkBackground,
    required this.onSettings,
    required this.onCompanion,
  });

  @override
  State<ReaderBottomBar> createState() => _ReaderBottomBarState();
}

class _ReaderBottomBarState extends State<ReaderBottomBar> {
  /// 拖动中的本地滑杆值（0~1）；null = 未拖动
  double? _dragValue;

  int get _shownIndex {
    final total = widget.totalChapters;
    if (total <= 0) return 0;
    if (_dragValue != null && total > 1) {
      return (_dragValue! * (total - 1)).round().clamp(0, total - 1);
    }
    return widget.currentIndex.clamp(0, total - 1);
  }

  double get _sliderValue {
    final total = widget.totalChapters;
    if (total <= 1) return 0;
    return _dragValue ?? (widget.currentIndex / (total - 1)).clamp(0.0, 1.0);
  }

  void _commit(double v) {
    final total = widget.totalChapters;
    if (total <= 1) return;
    final index = (v * (total - 1)).round().clamp(0, total - 1);
    setState(() => _dragValue = null);
    if (index != widget.currentIndex) widget.onChapterSelected(index);
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final ink = palette.inkColor;
    final inkDim = palette.inkDimColor;
    return Container(
      decoration: BoxDecoration(
        color: palette.barColor,
        border: Border(top: BorderSide(color: palette.lineColor)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 章节滑杆
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg, vertical: 2),
              child: Row(
                children: [
                  Text(
                    '${_shownIndex + 1} 章',
                    style: TextStyle(fontSize: 11, color: inkDim),
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2,
                        thumbShape:
                            const RoundSliderThumbShape(enabledThumbRadius: 7),
                        overlayShape:
                            const RoundSliderOverlayShape(overlayRadius: 14),
                        activeTrackColor: ink.withValues(alpha: 0.7),
                        inactiveTrackColor: palette.lineColor,
                        thumbColor: ink,
                        overlayColor: ink.withValues(alpha: 0.12),
                      ),
                      child: Slider(
                        value: _sliderValue,
                        onChanged: widget.totalChapters <= 1
                            ? null
                            : (v) => setState(() => _dragValue = v),
                        onChangeEnd: widget.totalChapters <= 1 ? null : _commit,
                      ),
                    ),
                  ),
                  Text(
                    '${widget.totalChapters} 章',
                    style: TextStyle(fontSize: 11, color: inkDim),
                  ),
                ],
              ),
            ),
            // 五件套（Expanded 均分，窄屏/大字体不溢出）
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(AppSpacing.sm, 0, AppSpacing.sm, 8),
              child: Row(
                children: [
                  Expanded(
                    child: _BarAction(
                      icon: Icons.format_list_bulleted_rounded,
                      label: '目录',
                      ink: ink,
                      inkDim: inkDim,
                      onTap: widget.onToc,
                    ),
                  ),
                  Expanded(
                    child: _BarAction(
                      icon: widget.isBookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      label: '书签',
                      amber: widget.isBookmarked,
                      ink: ink,
                      inkDim: inkDim,
                      onTap: widget.onBookmark,
                    ),
                  ),
                  Expanded(
                    child: _BarAction(
                      icon: widget.isDarkBackground
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      label: widget.isDarkBackground ? '日间' : '夜间',
                      ink: ink,
                      inkDim: inkDim,
                      onTap: widget.onToggleNight,
                    ),
                  ),
                  Expanded(
                    child: _BarAction(
                      icon: Icons.text_fields_rounded,
                      label: '设置',
                      textGlyph: 'Aa',
                      ink: ink,
                      inkDim: inkDim,
                      onTap: widget.onSettings,
                    ),
                  ),
                  Expanded(
                    child: _BarAction(
                      icon: Icons.auto_awesome_rounded,
                      label: '伴读',
                      amber: true,
                      ink: ink,
                      inkDim: inkDim,
                      onTap: widget.onCompanion,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 底栏按钮（图标 + 小字）
class _BarAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color ink;
  final Color inkDim;
  final VoidCallback onTap;
  final bool amber;
  final String? textGlyph; // 「Aa」字形按钮

  const _BarAction({
    required this.icon,
    required this.label,
    required this.ink,
    required this.inkDim,
    required this.onTap,
    this.amber = false,
    this.textGlyph,
  });

  @override
  Widget build(BuildContext context) {
    final Color tone = amber ? ink : inkDim;
    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: 20,
                child: textGlyph != null
                    ? Text(
                        textGlyph!,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: tone,
                          letterSpacing: -0.5,
                        ),
                      )
                    : Icon(icon, size: 20, color: tone),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  color: amber ? ink : inkDim,
                  fontWeight: amber ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶栏（返回 / 章名 / 更多）。UI 2.0：章名居中 + 百分比小字。
class ReaderTopBar extends StatelessWidget {
  final ReaderBackground palette;
  final String chapterTitle;
  final String bookTitle;
  final int chapterPercent;
  final VoidCallback onBack;
  final VoidCallback onMore;
  final bool isEditMode;
  final VoidCallback? onSaveAndExitEditMode;
  final int sideStoryCount;
  final VoidCallback? onSideStoryTap;

  const ReaderTopBar({
    super.key,
    required this.palette,
    required this.chapterTitle,
    required this.bookTitle,
    required this.chapterPercent,
    required this.onBack,
    required this.onMore,
    this.isEditMode = false,
    this.onSaveAndExitEditMode,
    this.sideStoryCount = 0,
    this.onSideStoryTap,
  });

  @override
  Widget build(BuildContext context) {
    final Color ink = palette.inkColor;
    final Color inkDim = palette.inkDimColor;
    return Container(
      decoration: BoxDecoration(
        color: palette.barColor,
        border: Border(bottom: BorderSide(color: palette.lineColor)),
      ),
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              IconButton(
                icon: Icon(Icons.arrow_back_rounded, size: 22, color: ink),
                tooltip: '返回',
                onPressed: onBack,
              ),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      chapterTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ink),
                    ),
                    Text(
                      isEditMode
                          ? '编辑模式 · 完成后保存'
                          : '《$bookTitle》 · $chapterPercent%',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: inkDim),
                    ),
                  ],
                ),
              ),
              if (!isEditMode && sideStoryCount > 0)
                IconButton(
                  tooltip: '查看本章番外（$sideStoryCount）',
                  onPressed: onSideStoryTap,
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(Icons.auto_stories_rounded, size: 21, color: ink),
                      Positioned(
                        right: -6,
                        top: -5,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: palette.highlightColor,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '$sideStoryCount',
                            style: TextStyle(
                              fontSize: 9,
                              height: 1,
                              color: palette.bgColor,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (isEditMode)
                IconButton(
                  icon: Icon(Icons.check_rounded, size: 22, color: ink),
                  tooltip: '完成编辑并保存',
                  onPressed: onSaveAndExitEditMode,
                )
              else
                IconButton(
                  icon: Icon(Icons.more_horiz_rounded, size: 22, color: ink),
                  tooltip: '更多功能',
                  onPressed: onMore,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 沉浸态底部的「伴读」胶囊（替代旧 AI 悬浮球在阅读器内的职责）
class ReaderCompanionPeek extends StatelessWidget {
  final ReaderBackground palette;
  final VoidCallback onTap;

  const ReaderCompanionPeek({
    super.key,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: palette.barColor,
        shape: const StadiumBorder(
          side: BorderSide(width: 0.5),
        ),
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.emphasized,
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome_rounded,
                    size: 13, color: palette.highlightColor),
                const SizedBox(width: 5),
                Text(
                  '伴读',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkColor.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
