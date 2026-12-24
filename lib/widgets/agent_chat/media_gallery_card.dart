/// 媒体画廊卡片 — 渲染 create_images 工具结果
///
/// 替代旧 image_gallery_card.dart。区别：
/// - 工具结果统一用 mediaId（不再有 imageId+taskId 双字段）
/// - 单张渲染交给 MediaView（状态机/轮询/全屏缩放都在那里），本卡片只负责
///   "解析 + 排版（单条直出 / 多条 PageView + 页码）"
/// - 只认 create_images 结果的 images 数组
library;

import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../screens/media_preview_screen.dart';
import '../media/media_view.dart';

class MediaGalleryItem {
  final String mediaId;
  final String prompt;

  const MediaGalleryItem({
    required this.mediaId,
    required this.prompt,
  });
}

class MediaGalleryData {
  final List<MediaGalleryItem> items;
  const MediaGalleryData({required this.items});
}

/// 解析工具结果 JSON（create_images 的 images 数组，每项含 mediaId）。
/// 成功且至少一项有效时返回 MediaGalleryData，否则 null。
MediaGalleryData? parseMediaGallery(String? toolResultJson) {
  if (toolResultJson == null) return null;
  try {
    final json = jsonDecode(toolResultJson) as Map<String, dynamic>;
    if (json['success'] != true) return null;
    final items = <MediaGalleryItem>[];

    final rawImages = json['images'];
    if (rawImages is List) {
      for (final m in rawImages) {
        if (m is! Map) continue;
        final mediaId = m['mediaId'] as String?;
        if (mediaId == null) continue;
        items.add(MediaGalleryItem(
          mediaId: mediaId,
          prompt: (m['prompt'] as String?) ?? '',
        ));
      }
    }

    if (items.isEmpty) return null;
    return MediaGalleryData(items: items);
  } catch (_) {
    return null;
  }
}

class MediaGalleryCard extends StatelessWidget {
  final MediaGalleryData data;
  const MediaGalleryCard({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    final items = data.items;
    if (items.length == 1) {
      return _GallerySlot(item: items.first, allItems: items, index: 0);
    }
    return _MultiGallery(items: items);
  }
}

class _MultiGallery extends StatefulWidget {
  final List<MediaGalleryItem> items;
  const _MultiGallery({required this.items});
  @override
  State<_MultiGallery> createState() => _MultiGalleryState();
}

class _MultiGalleryState extends State<_MultiGallery> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final total = widget.items.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: AspectRatio(
              aspectRatio: 1,
            child: PageView.builder(
              itemCount: total,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (context, i) => _GallerySlot(
                item: widget.items[i],
                allItems: widget.items,
                index: i,
              ),
            ),
          ),
        ),
        ),
        const SizedBox(height: 6),
        Text(
          '${_index + 1} / $total',
          style: AppTypography.metaItalic.copyWith(
            color: context.appColors.inkSoft,
          ),
        ),
      ],
    );
  }
}

/// 单个媒体槽位：MediaView + 点击全屏（全屏可滑动看 allItems 全部）。
///
/// 重要：[MediaView] 非全屏分支内部用了 `Stack(fit: StackFit.expand)`（见
/// media_view.dart），该 Stack 在父约束纵轴 unbounded（如本卡片嵌在
/// ListView.builder 的 item 的 Column 中时）会触发
/// `BoxConstraints forces an infinite height` 异常，导致 ListView item
/// 高度塌缩、滚动手势失灵。
///
/// 因此本槽位必须为 [MediaView] 提供 **bounded 父约束**：1:1 方形适合
/// AI 生成的小说插图（端侧引擎默认方形输出）。如未来需要其他比例，
/// 把 [AspectRatio] 换成 [ConstrainedBox(maxHeight: ...)] 即可。
class _GallerySlot extends StatelessWidget {
  final MediaGalleryItem item;
  final List<MediaGalleryItem> allItems;
  final int index;

  const _GallerySlot({
    required this.item,
    required this.allItems,
    required this.index,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Semantics(
        image: true,
        button: true,
        label: 'AI 生成图片 ${index + 1}，共 ${allItems.length} 张',
      child: MediaView(
        mediaId: item.mediaId,
        onTap: () => MediaPreviewScreen.openGallery(
          context,
          allItems.map((e) => e.mediaId).toList(),
          initialIndex: index,
        ),
      ),
      ),
    );
  }
}
