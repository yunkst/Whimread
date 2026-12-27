import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/database_providers.dart';
import '../../core/providers/relationship_graph_providers.dart';
import '../widgets/relationship/timeline_chapter_slider.dart';
import '../widgets/relationship/relationship_graph_view.dart';

/// 人物关系图页面。
///
/// 顶部章节时间轴滑块 + 下方力导向图。拖动滑块按章节过滤"已登场人物 +
/// 当前生效关系",复现人物关系随剧情的演变。
class RelationshipGraphScreen extends ConsumerStatefulWidget {
  final String novelUrl;

  const RelationshipGraphScreen({super.key, required this.novelUrl});

  @override
  ConsumerState<RelationshipGraphScreen> createState() =>
      _RelationshipGraphScreenState();
}

class _RelationshipGraphScreenState
    extends ConsumerState<RelationshipGraphScreen> {
  /// 滑块手动覆盖值(为 null 表示跟随阅读进度)。
  int? _chapterOverride;

  /// 章节总数(用于滑块 max),异步加载。
  int? _totalChapters;

  @override
  void initState() {
    super.initState();
    _loadTotalChapters();
  }

  Future<void> _loadTotalChapters() async {
    final repo = ref.read(chapterRepositoryProvider);
    final count = await repo.getTotalChaptersCount(widget.novelUrl);
    if (mounted) setState(() => _totalChapters = count);
  }

  void _onSliderChanged(int v) {
    setState(() => _chapterOverride = v);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final defaultChapterAsync =
        ref.watch(currentChapterProvider(widget.novelUrl));

    return Scaffold(
      appBar: AppBar(title: const Text('人物关系图')),
      body: defaultChapterAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('加载阅读进度失败: $e')),
        data: (defaultChapter) {
          final maxChapter = (_totalChapters ?? 1) - 1;
          final chapter = (_chapterOverride ?? defaultChapter)
              .clamp(0, maxChapter < 0 ? 0 : maxChapter);
          final snapAsync =
              ref.watch(relationshipGraphProvider(widget.novelUrl, chapter));

          return Column(
            children: [
              TimelineChapterSlider(
                maxChapter: maxChapter < 0 ? 0 : maxChapter,
                chapter: chapter,
                onChanged: _onSliderChanged,
              ),
              if (_chapterOverride != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () => setState(() => _chapterOverride = null),
                      icon: const Icon(Icons.my_location, size: 18),
                      label: const Text('回到当前进度'),
                    ),
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: snapAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('加载关系图失败: $e')),
                  data: (snap) => snap.isEmpty
                      ? Center(
                          child: Text(
                            '本章暂无已登场人物',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.outline,
                            ),
                          ),
                        )
                      : RelationshipGraphView(snapshot: snap),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
