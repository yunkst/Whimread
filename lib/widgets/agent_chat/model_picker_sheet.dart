/// Agent 模型选择底部抽屉（直连供应商模式）
///
/// 按供应商分组展示所有已配置供应商的模型（GET {baseUrl}/models 缓存）；
/// 点任一模型 = 设为当前供应商 + 当前模型（一步到位）。支持搜索、手动输入
/// 模型 ID、刷新模型列表、跳转供应商管理。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/llm_providers_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../models/llm_provider_config.dart';
import '../../screens/llm_provider_management_screen.dart';
import '../../utils/toast_utils.dart';
import '../common/bottom_sheet_header.dart';
import '../empty_states/empty_state_view.dart';

/// 弹出模型选择抽屉。
Future<void> showAgentModelPickerSheet(
  BuildContext context, {
  bool showManageProviders = true,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) =>
        AgentModelPickerSheet(showManageProviders: showManageProviders),
  );
}

/// 模型选择抽屉本体（公开供测试直接驱动）
class AgentModelPickerSheet extends ConsumerStatefulWidget {
  final bool showManageProviders;

  const AgentModelPickerSheet({super.key, this.showManageProviders = true});

  @override
  ConsumerState<AgentModelPickerSheet> createState() =>
      _AgentModelPickerSheetState();
}

class _AgentModelPickerSheetState extends ConsumerState<AgentModelPickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final providersNotifier = ref.read(llmProvidersProvider.notifier);
      if (!ref.read(llmProvidersProvider).loaded) {
        providersNotifier.load();
      }
      _refreshModels(force: false);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshModels({required bool force}) async {
    final providers = ref.read(llmProvidersProvider).providers;
    if (providers.isEmpty) {
      // 供应商尚未加载完时先等加载，再拉模型
      final notifier = ref.read(llmProvidersProvider.notifier);
      await notifier.load(silent: true);
      if (!mounted) return;
      await ref
          .read(providerModelsProvider.notifier)
          .refreshAll(ref.read(llmProvidersProvider).providers, force: force);
      return;
    }
    await ref
        .read(providerModelsProvider.notifier)
        .refreshAll(providers, force: force);
  }

  Future<void> _select(LlmProviderConfig provider, String model) async {
    if (provider.id == null) return;
    final isSame = provider.isDefault && provider.model == model;
    if (isSame) {
      Navigator.of(context).pop();
      return;
    }
    final ok = await ref
        .read(llmProvidersProvider.notifier)
        .selectModel(provider.id!, model);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
      ToastUtils.showSuccess(
        '已切换到 ${provider.name} · $model',
        context: context,
      );
    } else {
      ToastUtils.showError('切换失败，请重试');
    }
  }

  Future<void> _manualInput(LlmProviderConfig provider) async {
    final controller = TextEditingController(text: provider.model);
    final model = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${provider.name} · 手动输入模型 ID'),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(fontFamily: 'JetBrainsMono', fontSize: 13.5),
          decoration: const InputDecoration(
            hintText: '例如 deepseek-chat',
            isDense: true,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    ).whenComplete(controller.dispose);
    if (model == null || model.isEmpty || !mounted) return;
    await _select(provider, model);
  }

  Future<void> _openManagement() async {
    Navigator.of(context).pop();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const LlmProviderManagementScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.appColors;
    final providersState = ref.watch(llmProvidersProvider);
    final modelsState = ref.watch(providerModelsProvider);

    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: colors.paper,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          ),
          child: Column(
            children: [
              BottomSheetHeader(
                icon: Icons.tune,
                title: '选择模型',
                trailing: IconButton(
                  tooltip: '刷新模型列表',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => _refreshModels(force: true),
                ),
              ),
              Expanded(
                child: _buildBody(
                  providersState,
                  modelsState,
                  scrollController,
                  theme,
                  colors,
                ),
              ),
              if (widget.showManageProviders &&
                  providersState.hasAny &&
                  modelsState.loadingProviders.isNotEmpty == false)
                _buildFooter(colors),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFooter(AppColors colors) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.divider)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: InkWell(
                onTap: () {
                  final active = ref.read(llmProvidersProvider).active;
                  if (active != null) _manualInput(active);
                },
                child: Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 15, color: colors.inkSoft),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '手动输入模型 ID…',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, color: colors.inkSoft),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: InkWell(
              onTap: _openManagement,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  '管理供应商 ›',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colors.agentAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(
    LlmProvidersState providersState,
    ProviderModelsState modelsState,
    ScrollController scrollController,
    ThemeData theme,
    AppColors colors,
  ) {
    if (!providersState.loaded && providersState.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!providersState.hasAny) {
      return EmptyStateView(
        icon: Icons.power_off_outlined,
        title: '还没有配置 AI 供应商',
        subtitle: '添加一个 OpenAI 兼容供应商后，\n即可在此选择模型。',
        actionText: widget.showManageProviders ? '配置 AI 供应商' : null,
        onAction: widget.showManageProviders ? _openManagement : null,
      );
    }

    final active = providersState.active;
    final query = _query.trim().toLowerCase();

    // 构造分组展示数据
    final groups = <_ProviderGroup>[];
    for (final p in providersState.providers) {
      final id = p.id;
      if (id == null) continue;
      final fetched = List<String>.from(modelsState.modelsFor(id));
      // 当前选中的模型即使不在已拉列表里也要显示（手动输入的模型 / 列表未拉）
      if (p.model.isNotEmpty && !fetched.contains(p.model)) {
        fetched.insert(0, p.model);
      }
      final error = modelsState.errorFor(id);
      final loading = modelsState.isLoading(id);
      final nameMatches = query.isEmpty || p.name.toLowerCase().contains(query);

      final matched = query.isEmpty
          ? fetched
          : fetched
              .where((m) =>
                  m.toLowerCase().contains(query) ||
                  p.name.toLowerCase().contains(query))
              .toList();

      // 搜索时：供应商名命中展示全部模型；否则仅展示命中模型；无命中整组隐藏
      final visibleModels = (query.isNotEmpty &&
              nameMatches &&
              matched.isEmpty &&
              fetched.isNotEmpty)
          ? fetched
          : matched;
      if (query.isNotEmpty && visibleModels.isEmpty && !nameMatches) continue;

      groups.add(_ProviderGroup(
        provider: p,
        models: visibleModels,
        allModelsEmpty: fetched.isEmpty,
        error: error,
        loading: loading,
      ));
    }

    if (groups.isEmpty) {
      return Column(
        children: [
          _buildSearchBar(colors),
          Expanded(
            child: Center(
              child: Text(
                '没有匹配「$_query」的模型',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: colors.inkSoft),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        _buildSearchBar(colors),
        Expanded(
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 14),
            children: [
              for (final g in groups) ...[
                _ProviderGroupHeader(
                  provider: g.provider,
                  modelCount: g.models.length,
                  colors: colors,
                ),
                if (g.loading && g.models.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.6),
                        ),
                        const SizedBox(width: 8),
                        Text('正在获取模型列表…',
                            style:
                                TextStyle(fontSize: 12, color: colors.inkSoft)),
                      ],
                    ),
                  )
                else if (g.allModelsEmpty) ...[
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Text(
                      g.error ?? '该供应商不支持查询模型列表',
                      style: TextStyle(fontSize: 12, color: colors.inkSoft),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 12, bottom: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ActionChip(
                        label: const Text('手动输入模型 ID',
                            style: TextStyle(fontSize: 11.5)),
                        onPressed: () => _manualInput(g.provider),
                      ),
                    ),
                  ),
                ] else
                  for (final m in g.models)
                    _ModelRow(
                      model: m,
                      provider: g.provider,
                      isSelected:
                          active?.id == g.provider.id && active?.model == m,
                      colors: colors,
                      onTap: () => _select(g.provider, m),
                    ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBar(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _query = v),
        style: TextStyle(fontSize: 13, color: colors.ink),
        decoration: InputDecoration(
          hintText: '搜索模型名称…',
          hintStyle: TextStyle(fontSize: 13, color: colors.chatHintText),
          prefixIcon: Icon(Icons.search, size: 18, color: colors.inkSoft),
          isDense: true,
          filled: true,
          fillColor: colors.chatInputBackground,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: colors.divider),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: colors.divider),
          ),
        ),
      ),
    );
  }
}

class _ProviderGroup {
  final LlmProviderConfig provider;
  final List<String> models;
  final bool allModelsEmpty;
  final String? error;
  final bool loading;

  const _ProviderGroup({
    required this.provider,
    required this.models,
    required this.allModelsEmpty,
    required this.error,
    required this.loading,
  });
}

class _ProviderGroupHeader extends StatelessWidget {
  final LlmProviderConfig provider;
  final int modelCount;
  final AppColors colors;

  const _ProviderGroupHeader({
    required this.provider,
    required this.modelCount,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
      child: Row(
        children: [
          Flexible(
            child: Text(
              provider.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: colors.agentAccent,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              provider.hostLabel,
              style: TextStyle(fontSize: 11, color: colors.inkSoft),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (modelCount > 0)
            Text(
              '$modelCount',
              style: TextStyle(
                fontSize: 10.5,
                color: colors.inkSoft,
                fontFamily: 'JetBrainsMono',
              ),
            ),
        ],
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  final String model;
  final LlmProviderConfig provider;
  final bool isSelected;
  final AppColors colors;
  final VoidCallback onTap;

  const _ModelRow({
    required this.model,
    required this.provider,
    required this.isSelected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? colors.chatButtonPrimary.withValues(alpha: 0.10)
                : null,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  model,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: colors.ink,
                    fontFamily: 'JetBrainsMono',
                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (isSelected)
                Icon(Icons.check_circle,
                    size: 17, color: colors.chatButtonPrimary),
            ],
          ),
        ),
      ),
    );
  }
}
