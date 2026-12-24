import 'dart:async' show StreamSubscription;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/interfaces/repositories/i_image_model_repository.dart';
import '../../core/providers/image_model_download_providers.dart';
import '../../models/image_model.dart';
import '../../services/local_dream_embedded/model_pack.dart';
import '../../services/local_dream_embedded/model_pack_downloader.dart';
import '../../screens/image_model/dialogs/image_gen_test_sheet.dart';
import '../../screens/image_model/dialogs/image_model_edit_dialog.dart';
import '../../utils/format_utils.dart';
import '../../utils/toast_utils.dart';
import '../common/common_widgets.dart';

/// 内置目录条目卡片：下载入口 / 下载进度 / 失败原因 / 已添加标记
class ImageModelCatalogEntryCard extends StatelessWidget {
  final LocalDreamPackEntry entry;
  final ({
    ImageModel? downloading,
    ImageModel? paused,
    ImageModel? failed,
    ImageModel? ready
  }) match;
  final VoidCallback onDownload;
  final bool starting;

  const ImageModelCatalogEntryCard({
    super.key,
    required this.entry,
    required this.match,
    required this.onDownload,
    required this.starting,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final added = match.ready != null;
    final downloadingRow = match.downloading;
    final pausedRow = match.paused;
    final failRow = match.failed;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${entry.name} · ${entry.description}',
                      style: theme.textTheme.titleSmall),
                ),
                if (added)
                  // 已就绪：测试入口就在下载卡上（用户要求），▶ 直达测试弹层
                  IconButton(
                    tooltip: '测试生图',
                    icon: Icon(Icons.play_arrow_rounded,
                        color: theme.colorScheme.primary, size: 28),
                    onPressed: match.ready!.isEnabled
                        ? () => ImageGenTestSheet.show(context, match.ready!)
                        : null,
                  )
                else
                  IconButton(
                    tooltip: '下载',
                    icon: const Icon(Icons.download_outlined),
                    onPressed: starting ? null : onDownload,
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              '${entry.type.label} · 约 ${entry.approximateSize}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
            if (downloadingRow != null) ...[
              const SizedBox(height: 6),
              ImageModelLiveDownloadProgress(
                  modelId: downloadingRow.id!,
                  dbPercent: downloadingRow.progress),
            ],
            // failed/paused 不算已添加，此处仍显示下载入口；failed 附失败原因
            if (failRow != null) ...[
              const SizedBox(height: 6),
              Text('上次失败：${failRow.errorMessage}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ],
            if (pausedRow != null && downloadingRow == null) ...[
              const SizedBox(height: 6),
              Text('已暂停（点下载图标继续，从断点续传）',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color:
                            theme.colorScheme.onSurface.withValues(alpha: 0.6),
                      )),
            ],
          ],
        ),
      ),
    );
  }
}

/// 我的模型卡片
class ImageModelCard extends ConsumerWidget {
  final ImageModel model;
  final Set<String> existingNames;

  /// 重新下载（已就绪的坏包自愈入口，由父 State 复用下载流程）
  final void Function(ImageModel model)? onRedownload;

  const ImageModelCard({
    super.key,
    required this.model,
    required this.existingNames,
    this.onRedownload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isReady = model.status.isReady;
    final body = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        model.name,
                        style: Theme.of(context).textTheme.titleMedium,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (model.status != ImageModelStatus.ready) ...[
                      const SizedBox(width: 6),
                      _chip(context, _statusLabel(model.status),
                          _statusColor(model.status, colorScheme)),
                    ],
                    if (model.isDefault) ...[
                      const SizedBox(width: 6),
                      _chip(context, '默认', colorScheme.primary),
                    ],
                    if (!model.isEnabled) ...[
                      const SizedBox(width: 6),
                      _chip(context, '已停用', colorScheme.outline),
                    ],
                  ],
                ),
              ),
              // 对齐 Local Dream：已就绪模型一键直达测试生图，不用翻菜单
              if (isReady)
                IconButton(
                  tooltip: '测试生图',
                  icon: Icon(Icons.play_arrow_rounded,
                      color: colorScheme.primary, size: 28),
                  onPressed: () => ImageGenTestSheet.show(context, model),
                ),
              PopupMenuButton<String>(
                onSelected: (action) => _onMenu(context, ref, action),
                itemBuilder: (_) => _menuItems(),
              ),
            ],
          ),
          // 生命周期区：进度条 / 错误信息 / 状态操作按钮
          if (model.status == ImageModelStatus.downloading) ...[
            const SizedBox(height: 10),
            ImageModelLiveDownloadProgress(
                modelId: model.id!, dbPercent: model.progress),
          ] else if (model.status == ImageModelStatus.paused) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: model.progress / 100.0),
            const SizedBox(height: 4),
            Text('已暂停（${model.progress}%）',
                style: Theme.of(context).textTheme.bodySmall),
          ] else if (model.status == ImageModelStatus.failed) ...[
            const SizedBox(height: 10),
            Text(
              model.errorMessage.isEmpty ? '下载失败' : model.errorMessage,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (isReady && model.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              model.description,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                  ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (isReady && model.tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: model.tags
                  .map((t) => _chip(context, t, colorScheme.tertiary))
                  .toList(),
            ),
          ],
          const SizedBox(height: 8),
          if (isReady) ...[
            Text(
              'Local Dream 本机引擎 · ${_packTypeLabel(model)} · '
              '${_packFileCount(model)} 个文件',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
            ),
          ],
        ],
      ),
    );
    // 已就绪模型：整卡可点直达测试生图（对齐 Local Dream 的「点模型即运行」）
    return Card(
      margin: EdgeInsets.zero,
      child: isReady
          ? InkWell(
              onTap: model.isEnabled
                  ? () => ImageGenTestSheet.show(context, model)
                  : null,
              child: body,
            )
          : body,
    );
  }

  String _statusLabel(ImageModelStatus s) {
    switch (s) {
      case ImageModelStatus.downloading:
        return '下载中';
      case ImageModelStatus.paused:
        return '已暂停';
      case ImageModelStatus.failed:
        return '失败';
      case ImageModelStatus.ready:
        return '';
    }
  }

  Color _statusColor(ImageModelStatus s, ColorScheme scheme) {
    switch (s) {
      case ImageModelStatus.downloading:
        return scheme.tertiary;
      case ImageModelStatus.paused:
        return scheme.outline;
      case ImageModelStatus.failed:
        return scheme.error;
      case ImageModelStatus.ready:
        return scheme.primary;
    }
  }

  List<PopupMenuItem<String>> _menuItems() {
    switch (model.status) {
      case ImageModelStatus.downloading:
        return const [
          PopupMenuItem(value: 'pause', child: Text('暂停')),
          PopupMenuItem(value: 'delete', child: Text('取消并删除')),
        ];
      case ImageModelStatus.paused:
        return const [
          PopupMenuItem(value: 'resume', child: Text('继续下载')),
          PopupMenuItem(value: 'delete', child: Text('取消并删除')),
        ];
      case ImageModelStatus.failed:
        // 目录导入的包（无下载源）重试只会再次失败，应重新导入而非重试
        final importedPack = model.sourceUrl.isEmpty;
        return [
          if (!importedPack)
            const PopupMenuItem(value: 'retry', child: Text('重试')),
          const PopupMenuItem(value: 'delete', child: Text('删除')),
        ];
      case ImageModelStatus.ready:
        return [
          const PopupMenuItem(value: 'test', child: Text('测试生图')),
          const PopupMenuItem(value: 'edit', child: Text('编辑')),
          if (model.catalogId.isNotEmpty)
            const PopupMenuItem(value: 'redownload', child: Text('重新下载')),
          if (!model.isDefault)
            const PopupMenuItem(value: 'default', child: Text('设为默认')),
          PopupMenuItem(
            value: 'toggle',
            child: Text(model.isEnabled ? '停用' : '启用'),
          ),
          const PopupMenuItem(value: 'delete', child: Text('删除')),
        ];
    }
  }

  static String _packTypeLabel(ImageModel model) {
    final type = LocalDreamPackType.parse(model.remoteModelId);
    return type?.label ??
        (model.remoteModelId.isEmpty ? '未知类型' : model.remoteModelId);
  }

  static int _packFileCount(ImageModel model) =>
      LocalDreamPackType.parse(model.remoteModelId)?.requiredFiles.length ?? 0;

  Widget _chip(BuildContext context, String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          color: color.withValues(alpha: 0.12),
        ),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
        ),
      );

  Future<void> _onMenu(
      BuildContext context, WidgetRef ref, String action) async {
    final admin = ref.read(imageModelAdminServiceProvider);
    switch (action) {
      // ===== 生命周期动作 =====
      case 'pause':
        admin.pause(model.id!);
        break;
      case 'resume':
      case 'retry':
        await admin.resume(model);
        break;
      case 'redownload':
        onRedownload?.call(model);
        break;
      case 'delete':
        if (!context.mounted) return;
        final confirmed = await ConfirmDialog.show(
          context,
          title: '确认删除',
          message: model.status.isReady
              ? '将删除模型「${model.name}」及其模型文件，此操作不可恢复。'
              : '将取消「${model.name}」的下载并删除相关文件。',
          confirmText: '删除',
          isDangerous: true,
        );
        if (confirmed != true) return;
        await admin.delete(model);
        if (context.mounted) {
          ToastUtils.showSuccess('已删除「${model.name}」', context: context);
        }
        break;
      // ===== ready 模型的常规动作 =====
      case 'test':
        if (!context.mounted) return;
        await ImageGenTestSheet.show(context, model);
        break;
      case 'edit':
        if (!context.mounted) return;
        final updated = await showDialog<ImageModel>(
          context: context,
          builder: (_) => ImageModelEditDialog(
            model: model,
            existingNames: existingNames,
          ),
        );
        if (updated == null) return;
        try {
          await admin.save(updated);
          if (context.mounted) {
            ToastUtils.showSuccess('已保存「${updated.name}」', context: context);
          }
        } on ImageModelNameConflictException {
          if (context.mounted) {
            ToastUtils.showError('模型名称「${updated.name}」已存在', context: context);
          }
        }
        break;
      case 'default':
        await admin.setDefault(model.id!);
        break;
      case 'toggle':
        await admin.save(model.copyWith(isEnabled: !model.isEnabled));
        break;
    }
  }
}

/// 下载进度行（细粒度实时）：百分比 + 已下/总量 + 速度 + 剩余时间
///
/// 库里的 progress 是 1% 粒度的整数（4GB 包的 1% = 40MB，慢速下载时
/// 几十秒不动，看着像卡死）。这里订阅下载器的 ≈2Hz 内存采样流，展示真实
/// 字节与速度——用户在动还是真卡住一眼可见。流还没产出时回退 DB 百分比。
class ImageModelLiveDownloadProgress extends ConsumerStatefulWidget {
  final int modelId;

  /// 冷启动/流未就绪时的回退百分比
  final int dbPercent;

  const ImageModelLiveDownloadProgress({
    super.key,
    required this.modelId,
    required this.dbPercent,
  });

  @override
  ConsumerState<ImageModelLiveDownloadProgress> createState() =>
      ImageModelLiveDownloadProgressState();
}

class ImageModelLiveDownloadProgressState
    extends ConsumerState<ImageModelLiveDownloadProgress> {
  StreamSubscription<PackTransferSample>? _sub;
  PackTransferSample? _sample;

  @override
  void initState() {
    super.initState();
    _sub =
        ref.read(localDreamPackDownloaderProvider).progressSamples.listen((s) {
      if (s.modelId != widget.modelId || !mounted) return;
      setState(() => _sample = s);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  static String _eta(double seconds) {
    if (seconds < 60) return '${seconds.ceil()} 秒';
    if (seconds < 3600) {
      final m = seconds ~/ 60;
      final s = (seconds % 60).round();
      return '$m 分 $s 秒';
    }
    return '约 ${(seconds / 3600).ceil()} 小时';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = _sample;
    final isExtract = s?.phase == PackTransferPhase.extract;
    final percent = s?.percent ?? widget.dbPercent;
    final ratio = s?.totalBytes != null && s!.totalBytes! > 0
        ? (s.receivedBytes / s.totalBytes!).clamp(0.0, 1.0)
        : widget.dbPercent / 100.0;

    final parts = <String>[];
    if (s == null) {
      // 冷启动/回前台时还没有采样：DB ≥95% 多半是「下载完、解压没做完」
      parts.add(widget.dbPercent >= 95 ? '已下载完成，等待解压' : '下载中 $percent%');
    } else if (isExtract) {
      parts.add('正在解压 $percent%');
      parts.add(s.totalBytes != null
          ? '${FormatUtils.formatFileSize(s.receivedBytes)} / '
              '${FormatUtils.formatFileSize(s.totalBytes!)}'
          : FormatUtils.formatFileSize(s.receivedBytes));
      if (s.bytesPerSecond > 0) {
        parts.add('${FormatUtils.formatFileSize(s.bytesPerSecond.round())}/s');
        final eta = s.etaSeconds;
        if (eta != null) parts.add('剩余 ${_eta(eta)}');
      } else {
        parts.add('等待数据…');
      }
    } else {
      parts.add('下载中 $percent%');
      parts.add(s.totalBytes != null
          ? '${FormatUtils.formatFileSize(s.receivedBytes)} / '
              '${FormatUtils.formatFileSize(s.totalBytes!)}'
          : FormatUtils.formatFileSize(s.receivedBytes));
      if (s.bytesPerSecond > 0) {
        parts.add('${FormatUtils.formatFileSize(s.bytesPerSecond.round())}/s');
        final eta = s.etaSeconds;
        if (eta != null) parts.add('剩余 ${_eta(eta)}');
      } else {
        parts.add('等待数据…');
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(value: ratio),
        const SizedBox(height: 4),
        Text(
          parts.join(' · '),
          style: theme.textTheme.bodySmall,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}
