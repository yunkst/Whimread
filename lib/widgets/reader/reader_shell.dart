import 'package:flutter/material.dart';

import '../../core/theme/reader_palette.dart';
import 'reader_bottom_bar.dart';
import 'reader_companion_panel.dart';

/// 阅读器唯一外壳。
///
/// 顶栏、底栏、菜单、伴读、沉浸态、系统返回与内容状态提示只在这里装配一次；
/// 滚动、分页和编辑 surface 仅通过 [body] 注入，不允许再复制 chrome。
class ReaderShell extends StatelessWidget {
  final ReaderBackground palette;
  final Widget body;
  final Duration chromeFadeDuration;

  final bool isEditMode;
  final bool chromeVisible;
  final bool companionVisible;
  final ValueNotifier<double> companionHeight;
  final String? companionDraft;

  final String chapterTitle;
  final String bookTitle;
  final int chapterPercent;
  final int currentIndex;
  final int totalChapters;
  final bool isBookmarked;
  final int sideStoryCount;

  final Widget? floatingActionButton;
  final Widget? topOverlay;
  final Widget? bottomOverlay;
  final Widget? progress;

  final VoidCallback onBack;
  final ValueChanged<int> onChapterSelected;
  final VoidCallback onToc;
  final VoidCallback onBookmark;
  final VoidCallback onToggleNight;
  final VoidCallback onSettings;
  final VoidCallback onCompanion;
  final VoidCallback onMore;
  final VoidCallback onSideStoryTap;
  final VoidCallback onCloseCompanion;
  final Future<void> Function() onSaveAndExitEditMode;

  const ReaderShell({
    super.key,
    required this.palette,
    required this.body,
    required this.chromeFadeDuration,
    required this.isEditMode,
    required this.chromeVisible,
    required this.companionVisible,
    required this.companionHeight,
    required this.companionDraft,
    required this.chapterTitle,
    required this.bookTitle,
    required this.chapterPercent,
    required this.currentIndex,
    required this.totalChapters,
    required this.isBookmarked,
    required this.sideStoryCount,
    required this.floatingActionButton,
    required this.topOverlay,
    required this.bottomOverlay,
    required this.progress,
    required this.onBack,
    required this.onChapterSelected,
    required this.onToc,
    required this.onBookmark,
    required this.onToggleNight,
    required this.onSettings,
    required this.onCompanion,
    required this.onMore,
    required this.onSideStoryTap,
    required this.onCloseCompanion,
    required this.onSaveAndExitEditMode,
  });

  double _toolbarHeight(BuildContext context) =>
      MediaQuery.paddingOf(context).top + kToolbarHeight;

  double _bottomBarHeight(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + 88;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !companionVisible && !isEditMode,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (companionVisible) {
          onCloseCompanion();
        } else if (isEditMode) {
          await onSaveAndExitEditMode();
        }
      },
      child: Scaffold(
        backgroundColor: palette.bgColor,
        body: Stack(
          children: [
            Positioned.fill(child: body),
            if (progress != null)
              Positioned(
                left: 0,
                right: 0,
                top: MediaQuery.paddingOf(context).top +
                    (chromeVisible && !isEditMode ? 48 : 0) +
                    2,
                child: IgnorePointer(child: progress!),
              ),
            if (topOverlay != null)
              Positioned(
                top: chromeVisible && !isEditMode
                    ? _toolbarHeight(context) + 8
                    : 8,
                left: 16,
                right: 16,
                child: topOverlay!,
              ),
            if (bottomOverlay != null)
              Positioned(
                bottom: chromeVisible && !isEditMode
                    ? _bottomBarHeight(context)
                    : 88,
                left: 16,
                right: 16,
                child: Center(child: bottomOverlay!),
              ),
            if (!chromeVisible && !isEditMode && !companionVisible)
              Positioned(
                bottom: MediaQuery.paddingOf(context).bottom + 10,
                left: 0,
                right: 0,
                child: ReaderCompanionPeek(
                  palette: palette,
                  onTap: onCompanion,
                ),
              ),
            if (!isEditMode)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !chromeVisible,
                  child: AnimatedOpacity(
                    opacity: chromeVisible ? 1 : 0,
                    duration: chromeFadeDuration,
                    child: ReaderBottomBar(
                      currentIndex: currentIndex,
                      totalChapters: totalChapters,
                      palette: palette,
                      onChapterSelected: onChapterSelected,
                      onToc: onToc,
                      isBookmarked: isBookmarked,
                      onBookmark: onBookmark,
                      onToggleNight: onToggleNight,
                      isDarkBackground: palette.isDark,
                      onSettings: onSettings,
                      onCompanion: onCompanion,
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: IgnorePointer(
                ignoring: !chromeVisible,
                child: AnimatedOpacity(
                  opacity: chromeVisible ? 1 : 0,
                  duration: chromeFadeDuration,
                  child: ReaderTopBar(
                    palette: palette,
                    chapterTitle: chapterTitle,
                    bookTitle: bookTitle,
                    chapterPercent: chapterPercent,
                    onBack: onBack,
                    onMore: onMore,
                    isEditMode: isEditMode,
                    onSaveAndExitEditMode: onSaveAndExitEditMode,
                    sideStoryCount: sideStoryCount,
                    onSideStoryTap: onSideStoryTap,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: ReaderCompanionPanel(
                visible: companionVisible,
                height: companionHeight,
                initialDraft: companionDraft,
                onClose: onCloseCompanion,
              ),
            ),
          ],
        ),
        floatingActionButton: floatingActionButton,
      ),
    );
  }
}
