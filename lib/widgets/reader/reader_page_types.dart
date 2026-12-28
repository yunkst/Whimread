part of 'reader_page_view.dart';

/// 分页排版几何（ReaderPageView 在重排落定后上报给上层控制器的预分页输入）。
class ReaderPageLayoutMetrics {
  final ReaderDisplaySettings settings;
  final Size contentSize;
  final TextScaler textScaler;

  const ReaderPageLayoutMetrics({
    required this.settings,
    required this.contentSize,
    required this.textScaler,
  });

  @override
  bool operator ==(Object other) =>
      other is ReaderPageLayoutMetrics &&
      other.settings == settings &&
      other.contentSize == contentSize &&
      other.textScaler == textScaler;

  @override
  int get hashCode => Object.hash(settings, contentSize, textScaler);
}

/// 程序化翻页控制（锚点恢复 / 目录跳章 / 回退到末页）
class ReaderPageViewController implements ReaderPageNavigation {
  _ReaderPageViewState? _state;

  void _attach(_ReaderPageViewState state) => _state = state;
  void _detach(_ReaderPageViewState state) {
    if (_state == state) _state = null;
  }

  @override
  int get currentPage => _state?._page ?? 0;

  @override
  int get pageCount => _state?._pages.length ?? 0;

  @override
  void jumpToPage(int page) => _state?._jumpTo(page);

  @override
  void jumpToAnchor(ReadingAnchor anchor, String chapterUrl) {
    final state = _state;
    if (state == null ||
        chapterUrl != state._activeChapterKey ||
        state._lastLayoutChapterKey != state._activeChapterKey) {
      return;
    }
    state._jumpToAnchor(anchor, chapterUrl);
  }

  @override
  ReadingAnchor? currentAnchor(String chapterUrl) {
    final state = _state;
    if (state == null ||
        chapterUrl != state._activeChapterKey ||
        state._lastLayoutChapterKey != state._activeChapterKey) {
      return null;
    }
    return state._currentAnchor(chapterUrl);
  }
}
