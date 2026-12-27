/// AI 供应商管理页（直连模式）
///
/// - 顶部「当前使用」卡片：当前生效供应商 + 模型 + 测试连接/模型数
/// - 下方全部供应商列表：点选圆点切换当前；行尾 ⋮ 编辑/复制/测试连接/删除
/// - 底部「添加供应商」→ [LlmProviderEditScreen]
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/llm_providers_provider.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../models/llm_provider_config.dart';
import '../widgets/common/library_app_bar.dart';
import '../widgets/empty_states/empty_state_view.dart';
import '../utils/toast_utils.dart';
import 'llm_provider_edit_screen.dart';

class LlmProviderManagementScreen extends ConsumerStatefulWidget {
  const LlmProviderManagementScreen({super.key});

  @override
  ConsumerState<LlmProviderManagementScreen> createState() =>
      _LlmProviderManagementScreenState();
}

class _LlmProviderManagementScreenState
    extends ConsumerState<LlmProviderManagementScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(llmProvidersProvider.notifier);
      if (!ref.read(llmProvidersProvider).loaded) {
        notifier.load();
      }
    });
  }

  Future<void> _openEditor({LlmProviderConfig? config}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LlmProviderEditScreen(existing: config),
      ),
    );
  }

  Future<void> _setActive(LlmProviderConfig config) async {
    final state = ref.read(llmProvidersProvider);
    if (config.id == null || state.active?.id == config.id) return;
    final ok =
        await ref.read(llmProvidersProvider.notifier).setActive(config.id!);
    if (!mounted) return;
    if (ok) {
      ToastUtils.showSuccess('已切换到 ${config.name}', context: context);
    } else {
      ToastUtils.showError('切换失败，请重试');
    }
  }

  Future<void> _testConnection(LlmProviderConfig config) async {
    if (config.id == null) return;
    final notifier = ref.read(providerModelsProvider.notifier);
    final result = await notifier.refreshOne(config);
    if (!mounted || result == null) return;
    if (result.ok) {
      ToastUtils.showSuccess('连接成功 · 发现 ${result.models.length} 个模型',
          context: context);
    } else {
      ToastUtils.showError(result.errorMessage ?? '连接失败');
    }
  }

  Future<void> _delete(LlmProviderConfig config) async {
    if (config.id == null) return;
    final state = ref.read(llmProvidersProvider);
    final isActive = state.active?.id == config.id;
    final remaining = state.providers.where((p) => p.id != config.id).toList();
    final confirmContent = isActive && remaining.isNotEmpty
        ? '该供应商的 API Key 将同时从本机清除。当前将自动切换到「${remaining.first.name}」。'
        : '该供应商的 API Key 将同时从本机清除。';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${config.name}？'),
        content: Text(confirmContent),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('删除', style: TextStyle(color: context.appColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref.read(llmProvidersProvider.notifier).delete(config.id!);
    if (!mounted) return;
    if (ok) {
      ToastUtils.showSuccess('已删除 ${config.name}', context: context);
    } else {
      ToastUtils.showError('删除失败，请重试');
    }
  }

  Future<void> _duplicate(LlmProviderConfig config) async {
    if (config.id == null) return;
    final id =
        await ref.read(llmProvidersProvider.notifier).duplicate(config.id!);
    if (!mounted) return;
    if (id != null) {
      ToastUtils.showSuccess('已复制为「${config.name} 副本」', context: context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(llmProvidersProvider);
    final colors = context.appColors;

    return Scaffold(
      appBar: LibraryAppBar(
        title: 'AI 供应商',
        actions: [
          IconButton(
            tooltip: '添加供应商',
            icon: const Icon(Icons.add),
            onPressed: () => _openEditor(),
          ),
        ],
      ),
      body: Stack(
        children: [
          _buildBody(state, colors),
          if (state.hasAny)
            Positioned(
              left: 0,
              right: 0,
              bottom: 16,
              child: Center(
                child: FilledButton.icon(
                  onPressed: () => _openEditor(),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加供应商'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody(LlmProvidersState state, AppColors colors) {
    if (!state.loaded && state.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!state.loaded && state.error != null) {
      return EmptyStateView(
        icon: Icons.error_outline,
        title: '加载失败',
        subtitle: state.error,
        actionText: '重试',
        onAction: () => ref.read(llmProvidersProvider.notifier).load(),
      );
    }
    if (!state.hasAny) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyStateView(
              icon: Icons.power_off_outlined,
              title: '还没有配置 AI 供应商',
              subtitle: '添加你自己的 OpenAI 兼容供应商后，即可使用全部 AI 能力。',
              actionText: '添加供应商',
              onAction: () => _openEditor(),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                'API Key 仅保存在本机安全存储，使用时会直接发送给你配置的供应商，不会发送给 Whimread 服务器。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colors.inkSoft),
              ),
            ),
          ],
        ),
      );
    }

    final active = state.active;
    final modelsState = ref.watch(providerModelsProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 96),
      children: [
        if (active != null) _buildActiveCard(active, modelsState, colors),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
          child: Row(
            children: [
              Text('全部供应商',
                  style: TextStyle(fontSize: 12, color: colors.inkSoft)),
              const Spacer(),
              Text('${state.providers.length} 个',
                  style: TextStyle(fontSize: 12, color: colors.inkSoft)),
            ],
          ),
        ),
        for (final p in state.providers)
          _buildProviderTile(p, active?.id == p.id, colors),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 14, color: colors.inkSoft),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'API Key 仅保存在本机安全存储（Keystore / Keychain），使用时会直接发送给你配置的供应商，不会发送给 Whimread 服务器，也不会写入应用日志。',
                  style: TextStyle(
                      fontSize: 11.5, color: colors.inkSoft, height: 1.6),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildActiveCard(
    LlmProviderConfig active,
    ProviderModelsState modelsState,
    AppColors colors,
  ) {
    final id = active.id!;
    final modelCount = modelsState.modelsFor(id).length;
    final error = modelsState.errorFor(id);
    final loading = modelsState.isLoading(id);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.chatButtonPrimary.withValues(alpha: 0.16),
            colors.paper,
          ],
        ),
        border:
            Border.all(color: colors.chatButtonPrimary.withValues(alpha: 0.32)),
        boxShadow: [
          BoxShadow(
            color: colors.chatButtonPrimary.withValues(alpha: 0.12),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: colors.chatButtonPrimary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '当前使用',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: colors.agentAccent,
                letterSpacing: 1,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(active.name,
              style: AppTypography.novelTitle
                  .copyWith(fontSize: 17, color: colors.ink),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Text(
            LlmProviderConfig.normalizeApiUrl(active.apiUrl),
            style: TextStyle(
              fontSize: 11.5,
              color: colors.inkSoft,
              fontFamily: 'JetBrainsMono',
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (loading)
                _StatusChip(
                  label: '测试中…',
                  color: colors.inkSoft,
                )
              else if (error != null)
                _StatusChip(label: '连接失败', color: colors.error)
              else
                _StatusChip(
                  label: modelCount > 0 ? '已连接 · $modelCount 个模型' : '已连接',
                  color: colors.success,
                  dot: true,
                ),
              if (active.model.isNotEmpty)
                _StatusChip(
                  label: active.model,
                  color: colors.agentAccent,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: colors.divider),
          InkWell(
            onTap: () => _openEditor(config: active),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    Text('当前模型',
                        style:
                            TextStyle(fontSize: 12.5, color: colors.inkSoft)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        active.model.isEmpty ? '未设置' : active.model,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                          fontFamily: 'JetBrainsMono',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text('编辑 ›',
                        style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: colors.agentAccent)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProviderTile(
      LlmProviderConfig p, bool isActive, AppColors colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: isActive
            ? colors.chatButtonPrimary.withValues(alpha: 0.08)
            : colors.paper.withValues(alpha: 0),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _setActive(p),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isActive ? colors.chatButtonPrimary : null,
                    border: Border.all(
                      color:
                          isActive ? colors.chatButtonPrimary : colors.divider,
                      width: 1.5,
                    ),
                  ),
                  child: isActive
                      ? Icon(Icons.check, size: 13, color: colors.onSemantic)
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.name,
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: colors.ink,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${p.model.isEmpty ? '未选模型' : p.model} · ${p.hostLabel}',
                        style: TextStyle(fontSize: 11.5, color: colors.inkSoft),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: '更多操作',
                  padding: EdgeInsets.zero,
                  icon: Icon(Icons.more_vert, size: 18, color: colors.inkSoft),
                  onSelected: (value) {
                    switch (value) {
                      case 'edit':
                        _openEditor(config: p);
                      case 'duplicate':
                        _duplicate(p);
                      case 'test':
                        _testConnection(p);
                      case 'delete':
                        _delete(p);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('编辑')),
                    PopupMenuItem(value: 'duplicate', child: Text('复制一份')),
                    PopupMenuItem(value: 'test', child: Text('测试连接')),
                    PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String label;
  final Color color;
  final bool dot;
  const _StatusChip(
      {required this.label, required this.color, this.dot = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: color,
                fontWeight: FontWeight.w600,
                fontFamily: 'JetBrainsMono',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
