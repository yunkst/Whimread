/// 生图模型管理页
///
/// 一页完成生图模型的全部管理：
/// - 「可下载模型包」：内置目录（与 Local Dream App 同款转换包）按设备
///   SoC 过滤展示，点下载即建行并开始（进度/失败/续传都在卡片上）
/// - 「我的模型」：image_models 表全部模型（含目录导入），就绪模型可
///   编辑 / 设为默认 / 启停 / 删除 / **测试生图**（门面同步链路）
/// - AppBar：HF / HF Mirror 源切换、从目录导入模型包
///
/// 架构：watch [imageModelLifecycleProvider]（下载事件自动刷新），CRUD 经
/// [imageModelAdminServiceProvider] 门面（改库 → 刷新的约定只此一份）。
library;

import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/device_soc_provider.dart';
import '../../core/providers/image_model_download_providers.dart';
import '../../models/image_model.dart';
import '../../services/image_generation/image_generation_providers.dart';
import '../../services/local_dream_embedded/model_pack.dart';
import '../../services/logger_service.dart';
import '../../utils/toast_utils.dart';
import '../../widgets/common/common_widgets.dart';
import '../../widgets/image_model/image_model_cards.dart';

class ImageModelManagementScreen extends ConsumerStatefulWidget {
  const ImageModelManagementScreen({super.key});

  @override
  ConsumerState<ImageModelManagementScreen> createState() =>
      _ImageModelManagementScreenState();
}

class _ImageModelManagementScreenState
    extends ConsumerState<ImageModelManagementScreen> {
  /// 下载源（HuggingFace / HF Mirror；本页内存态，重进恢复默认）。
  /// 默认国内镜像——主要用户群在国内，直连 HuggingFace 常年超时
  /// （hf-mirror.com 为其完整反代，模型包内容一致）。
  String _baseUrl = LocalDreamBaseUrl.defaultUrl;
  bool _startingDownload = false;

  @override
  Widget build(BuildContext context) {
    final modelsAsync = ref.watch(imageModelLifecycleProvider);
    final soc = ref.watch(deviceSocProvider).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('生图模型管理'),
            const SizedBox(width: 8),
            const BetaTag(),
          ],
        ),
        actions: [
          _mirrorMenu(),
          IconButton(
            onPressed: () => _importPack(context),
            icon: const Icon(Icons.folder_open_outlined),
            tooltip: '从目录导入模型包',
          ),
        ],
      ),
      body: modelsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline,
                    size: 40, color: Theme.of(context).colorScheme.error),
                const SizedBox(height: 10),
                Text('加载失败：$e',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () =>
                      ref.read(imageModelAdminServiceProvider).refresh(),
                  icon: const Icon(Icons.refresh),
                  label: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
        data: (models) {
          // 下载/进行中任务排前面，其余按 sort_order
          final sorted = List<ImageModel>.of(models)
            ..sort((a, b) {
              final aActive = a.status.isActive ? 0 : 1;
              final bActive = b.status.isActive ? 0 : 1;
              if (aActive != bActive) return aActive - bActive;
              return a.sortOrder.compareTo(b.sortOrder);
            });
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            children: [
              _readinessBanner(),
              _sectionHeader('可下载模型包'),
              _socHint(soc?.npuSuffix),
              const SizedBox(height: 6),
              ...catalogForSoc(soc?.socModel).map(
                (e) => ImageModelCatalogEntryCard(
                  entry: e,
                  match: _matchRow(models, e),
                  onDownload: () => _startDownload(e, soc?.npuSuffix),
                  starting: _startingDownload,
                ),
              ),
              const SizedBox(height: 16),
              _sectionHeader('我的模型'),
              if (sorted.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    '还没有模型。从上方目录下载一个，下载完成后即可测试生图，'
                    'Agent 也会根据模型特点自动选型出图。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withValues(alpha: 0.6),
                        ),
                  ),
                ),
              ...sorted.map((m) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ImageModelCard(
                      model: m,
                      existingNames: _nameSet(sorted, m),
                      onRedownload: (m) => _redownload(m, soc?.npuSuffix),
                    ),
                  )),
              const SizedBox(height: 8),
            ],
          );
        },
      ),
    );
  }

  static Set<String> _nameSet(List<ImageModel> all, ImageModel exclude) => {
        for (final m in all)
          if (m.id != exclude.id) m.name
      };

  // ===== 可下载目录 =====

  Widget _sectionHeader(String title) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 4),
        child: Text(title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                )),
      );

  Widget _socHint(String? socSuffix) => Text(
        socSuffix == null
            ? '未检测到骁龙 NPU，仅显示 CPU 兜底模型包。'
            : 'NPU 芯片源：$socSuffix（与 Local Dream 相同的转换包）。',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.6),
            ),
      );

  /// 引擎/运行库自检提示条：只在缺东西时出现（都就绪则零噪音）
  Widget _readinessBanner() {
    final readiness = ref.watch(localDreamReadinessProvider).valueOrNull;
    if (readiness == null) return const SizedBox.shrink();
    final hints = <String>[];
    if (!readiness.binary) {
      hints.add('引擎二进制未打包（需按 docs/local_dream_engine.md 放置产物重新构建，'
          '下载模型包仍可提前进行）');
    }
    if (!readiness.qnn) {
      hints.add('QNN 运行库未就绪（NPU 模型包需联网重启应用完成启动引导下载，'
          'CPU 包不受影响）');
    }
    if (hints.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        elevation: 0,
        color: Theme.of(context)
            .colorScheme
            .errorContainer
            .withValues(alpha: 0.35),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            hints.join('\n'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onErrorContainer,
                ),
          ),
        ),
      ),
    );
  }

  /// 下载源切换菜单（HuggingFace / HF Mirror）
  Widget _mirrorMenu() {
    return PopupMenuButton<String>(
      tooltip: '下载源',
      icon: const Icon(Icons.dns_outlined),
      onSelected: (url) => setState(() => _baseUrl = url),
      itemBuilder: (_) => LocalDreamBaseUrl.choices
          .map((c) => PopupMenuItem(
                value: c.$1,
                child: Row(
                  children: [
                    if (_baseUrl == c.$1)
                      const Icon(Icons.check, size: 18)
                    else
                      const SizedBox(width: 18),
                    const SizedBox(width: 6),
                    Text(c.$2),
                  ],
                ),
              ))
          .toList(),
    );
  }

  /// 找目录条目对应的行（按 catalog_id 匹配；目录导入的包 catalogId 为空，
  /// 不会与目录条目混淆）
  ({
    ImageModel? downloading,
    ImageModel? paused,
    ImageModel? failed,
    ImageModel? ready
  }) _matchRow(List<ImageModel> rows, LocalDreamPackEntry entry) {
    ImageModel? downloading;
    ImageModel? paused;
    ImageModel? failed;
    ImageModel? ready;
    for (final r in rows) {
      if (r.catalogId != entry.id) continue;
      switch (r.status) {
        case ImageModelStatus.downloading:
          downloading = r;
        case ImageModelStatus.paused:
          paused = r;
        case ImageModelStatus.failed:
          failed = r;
        case ImageModelStatus.ready:
          ready = r;
      }
    }
    return (
      downloading: downloading,
      paused: paused,
      failed: failed,
      ready: ready
    );
  }

  Future<void> _startDownload(
      LocalDreamPackEntry entry, String? socSuffix) async {
    if (_startingDownload) return;
    final zipUrl = entry.resolveZipUrl(baseUrl: _baseUrl, socSuffix: socSuffix);
    if (zipUrl == null) {
      // 目录里能看到 NPU 包却下不了，说明「探测说无 NPU」与用户认知冲突，
      // 与反馈 #8 同款矛盾点。warning 级随反馈上传，便于核对探测结果。
      LoggerService.instance.w(
        'NPU 模型包下载被拦截：pack=${entry.id}，socSuffix=$socSuffix',
        category: LogCategory.ai,
        tags: const ['image', 'npu', 'download-block'],
      );
      ToastUtils.showError('当前设备无可用 NPU 源', context: context);
      return;
    }
    setState(() => _startingDownload = true);
    final downloader = ref.read(localDreamPackDownloaderProvider);
    try {
      final row = await downloader.createDownloadingRow(
        entry: entry,
        zipUrl: zipUrl,
      );
      if (!mounted) return;
      ToastUtils.showInfo('开始下载「${entry.name}」', context: context);
      unawaited(downloader.startDownload(row));
    } catch (e) {
      if (mounted) ToastUtils.showError('创建下载任务失败：$e', context: context);
    } finally {
      if (mounted) setState(() => _startingDownload = false);
    }
  }

  /// 重新下载已就绪的模型包（坏包自愈入口）：删除本地包与记录后，
  /// 从当前所选下载源重新下载。
  Future<void> _redownload(ImageModel model, String? socSuffix) async {
    final entry = _catalogEntryOf(model);
    if (entry == null) {
      ToastUtils.showError('目录导入的模型包无法重新下载，请删除后重新导入', context: context);
      return;
    }
    final sourceName = LocalDreamBaseUrl.choices
        .where((c) => c.$1 == _baseUrl)
        .map((c) => c.$2)
        .firstOrNull;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重新下载'),
        content: Text(
          '将删除本地「${model.name}」模型包（约 ${entry.approximateSize}），'
          '并从 ${sourceName ?? "当前下载源"} 重新下载。确定吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('重新下载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await ref.read(localDreamPackDownloaderProvider).cancelAndDelete(model);
    if (!mounted) return;
    await _startDownload(entry, socSuffix);
  }

  /// 按目录 id 找回目录条目（导入的包 catalogId 为空，返回 null）
  LocalDreamPackEntry? _catalogEntryOf(ImageModel model) {
    for (final e in localDreamPackCatalog) {
      if (e.id == model.catalogId) return e;
    }
    return null;
  }

  /// 导入 Local Dream 模型包目录（选类型 → SAF 选目录 → 拷贝校验落库）
  Future<void> _importPack(BuildContext context) async {
    // 1. 选包类型（sd15cpu 与 sd15npu 文件相同，无法从内容推断）
    final type = await showModalBottomSheet<LocalDreamPackType>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('选择模型包类型',
                  style: Theme.of(sheetContext).textTheme.titleMedium),
            ),
            ...LocalDreamPackType.values.map(
              (t) => ListTile(
                title: Text(t.label),
                subtitle: Text('必需文件 ${t.requiredFiles.length} 个'
                    '${t == LocalDreamPackType.sdxl ? ' · 需骁龙 8 Gen 3+' : t == LocalDreamPackType.sd15Npu ? ' · 需骁龙 NPU (V68+)' : ' · CPU 兜底'}'),
                onTap: () => Navigator.pop(sheetContext, t),
              ),
            ),
          ],
        ),
      ),
    );
    if (type == null || !context.mounted) return;

    // 2. 选目录
    final sourceDirPath = await FilePicker.getDirectoryPath(
      dialogTitle: '选择 Local Dream 模型包目录（将复制文件）',
    );
    if (sourceDirPath == null || !context.mounted) return;

    // 3. 拷贝必需文件到包目录（建行/拷贝/v3/config 合并/置状态都在服务层）
    final downloader = ref.read(localDreamPackDownloaderProvider);
    try {
      final dirName = sourceDirPath
          .split(Platform.pathSeparator)
          .where((s) => s.isNotEmpty)
          .last;
      final result = await downloader.importPackDirectory(
        type: type,
        sourceDir: sourceDirPath,
        displayName: dirName,
      );
      ref.read(imageModelAdminServiceProvider).refresh();
      if (!context.mounted) return;
      if (result.row.status == ImageModelStatus.ready) {
        ToastUtils.showSuccess('已导入「${result.row.name}」', context: context);
      } else {
        ToastUtils.showError('导入失败：${result.row.errorMessage}',
            context: context);
      }
    } catch (e) {
      LoggerService.instance.e('导入模型包失败: $e',
          category: LogCategory.ai, tags: ['local_dream_pack', 'import']);
      if (context.mounted) ToastUtils.showError('导入失败：$e', context: context);
    }
  }
}
