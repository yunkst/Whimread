/// 直连 AI 供应商状态管理
///
/// - [llmProvidersProvider]：供应商 CRUD + 当前生效切换（持久化到 llm_configs
///   表 + 安全存储）；UI 监听它渲染管理页 / 模型抽屉 / 模型 chip。
/// - [providerModelsProvider]：各供应商的模型列表缓存（GET /models），
///   供模型抽屉分组展示；5 分钟 TTL，失败只记录错误不阻塞。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/llm_provider_config.dart';
import '../../services/llm_config/provider_model_discovery.dart';
import '../../services/logger_service.dart';
import 'database_providers.dart';

/// 是否已完成至少一次成功加载（false = 尚未加载或加载失败）
class LlmProvidersState {
  final List<LlmProviderConfig> providers;
  final bool loaded;
  final bool loading;
  final String? error;

  const LlmProvidersState({
    this.providers = const [],
    this.loaded = false,
    this.loading = false,
    this.error,
  });

  /// 当前生效供应商：isDefault 那条，否则第一条；无则 null。
  LlmProviderConfig? get active {
    for (final p in providers) {
      if (p.isDefault) return p;
    }
    return providers.isEmpty ? null : providers.first;
  }

  bool get hasAny => providers.isNotEmpty;

  LlmProvidersState copyWith({
    List<LlmProviderConfig>? providers,
    bool? loaded,
    bool? loading,
    String? error,
    bool clearError = false,
  }) {
    return LlmProvidersState(
      providers: providers ?? this.providers,
      loaded: loaded ?? this.loaded,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class LlmProvidersNotifier extends StateNotifier<LlmProvidersState> {
  LlmProvidersNotifier(this._ref) : super(const LlmProvidersState());

  final Ref _ref;

  /// 从仓库重载全部供应商。
  ///
  /// 失败时记日志并保留旧数据；`loaded` 只在成功时置 true（避免加载失败时
  /// UI 误判为「确实没有配置」）。
  Future<void> load({bool silent = false}) async {
    if (!silent) {
      state = state.copyWith(loading: true, clearError: true);
    }
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      final list = await repo.getAll();
      if (!mounted) return;
      state = state.copyWith(
        providers: list,
        loaded: true,
        loading: false,
        clearError: true,
      );
    } catch (e, st) {
      LoggerService.instance.w(
        '加载 AI 供应商配置失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['llm_provider', 'load_failed'],
      );
      if (!mounted) return;
      state = state.copyWith(
        loading: false,
        error: '加载 AI 供应商配置失败',
      );
    }
  }

  /// 保存供应商（新增或编辑）。
  ///
  /// [makeActive] 为 true 或配置本身标记 default、或当前是第一条时，保存后
  /// 设为当前生效供应商。返回保存后的 id；失败返回 null 并写 state.error。
  Future<int?> save(LlmProviderConfig config, {bool makeActive = false}) async {
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      final wasEmpty = state.loaded
          ? state.providers.isEmpty
          : (await repo.getAll()).isEmpty;
      final id = await repo.save(config);
      final shouldActive =
          makeActive || config.isDefault || (config.id == null && wasEmpty);
      if (shouldActive) {
        await repo.setDefault(id);
      }
      await load(silent: true);
      return id;
    } catch (e, st) {
      LoggerService.instance.w(
        '保存 AI 供应商失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['llm_provider', 'save_failed'],
      );
      if (mounted) state = state.copyWith(error: '保存失败：$e');
      return null;
    }
  }

  /// 切换当前生效供应商。
  Future<bool> setActive(int id) async {
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      await repo.setDefault(id);
      await load(silent: true);
      return true;
    } catch (e, st) {
      LoggerService.instance.w(
        '切换 AI 供应商失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['llm_provider', 'set_active_failed'],
      );
      if (mounted) state = state.copyWith(error: '切换失败：$e');
      return false;
    }
  }

  /// 删除供应商；若删掉的是当前生效的，自动把当前让给剩余第一条。
  Future<bool> delete(int id) async {
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      await repo.delete(id);
      final remain = await repo.getAll();
      if (remain.isNotEmpty && !remain.any((p) => p.isDefault)) {
        await repo.setDefault(remain.first.id!);
      }
      await load(silent: true);
      return true;
    } catch (e, st) {
      LoggerService.instance.w(
        '删除 AI 供应商失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['llm_provider', 'delete_failed'],
      );
      if (mounted) state = state.copyWith(error: '删除失败：$e');
      return false;
    }
  }

  /// 在模型抽屉选中模型：一步完成「设为当前供应商 + 写入模型」。
  Future<bool> selectModel(int providerId, String model) async {
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      final current = state.providers.where((p) => p.id == providerId).firstOrNull;
      final config = current ?? await repo.getById(providerId);
      if (config == null || config.id == null) return false;
      await repo.save(config.copyWith(model: model));
      await repo.setDefault(providerId);
      await load(silent: true);
      return true;
    } catch (e, st) {
      LoggerService.instance.w(
        '切换模型失败: $e',
        stackTrace: st.toString(),
        category: LogCategory.ai,
        tags: ['llm_provider', 'select_model_failed'],
      );
      if (mounted) state = state.copyWith(error: '切换模型失败：$e');
      return false;
    }
  }

  /// 复制一份供应商配置（同名加「副本」后缀，不带「当前」标记）。
  Future<int?> duplicate(int id) async {
    final config = state.providers.where((p) => p.id == id).firstOrNull;
    if (config == null || config.id == null) return null;
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      final nextOrder = await repo.getNextSortOrder();
      final now = DateTime.now();
      return await save(
        LlmProviderConfig(
          name: '${config.name} 副本',
          apiUrl: config.apiUrl,
          apiKey: config.apiKey,
          model: config.model,
          isDefault: false,
          sortOrder: nextOrder,
          createdAt: now,
          updatedAt: now,
        ),
      );
    } catch (e) {
      return null;
    }
  }
}

final llmProvidersProvider =
    StateNotifierProvider<LlmProvidersNotifier, LlmProvidersState>(
  (ref) => LlmProvidersNotifier(ref),
);

// ---------------------------------------------------------------------------
// 各供应商模型列表缓存（GET {baseUrl}/models）
// ---------------------------------------------------------------------------

/// 模型发现缓存有效期
const Duration providerModelsCacheTtl = Duration(minutes: 5);

class ProviderModelsState {
  final Map<int, List<String>> modelsByProvider;
  final Set<int> loadingProviders;
  final Map<int, String> errorsByProvider;
  final DateTime? fetchedAt;

  const ProviderModelsState({
    this.modelsByProvider = const {},
    this.loadingProviders = const {},
    this.errorsByProvider = const {},
    this.fetchedAt,
  });

  bool get isFresh =>
      fetchedAt != null &&
      DateTime.now().difference(fetchedAt!) < providerModelsCacheTtl;

  bool isLoading(int providerId) => loadingProviders.contains(providerId);
  List<String> modelsFor(int providerId) =>
      modelsByProvider[providerId] ?? const [];
  String? errorFor(int providerId) => errorsByProvider[providerId];

  ProviderModelsState copyWith({
    Map<int, List<String>>? modelsByProvider,
    Set<int>? loadingProviders,
    Map<int, String>? errorsByProvider,
    DateTime? fetchedAt,
  }) {
    return ProviderModelsState(
      modelsByProvider: modelsByProvider ?? this.modelsByProvider,
      loadingProviders: loadingProviders ?? this.loadingProviders,
      errorsByProvider: errorsByProvider ?? this.errorsByProvider,
      fetchedAt: fetchedAt ?? this.fetchedAt,
    );
  }
}

class ProviderModelsNotifier extends StateNotifier<ProviderModelsState> {
  ProviderModelsNotifier(this._discovery) : super(const ProviderModelsState());

  final ProviderModelDiscovery _discovery;

  /// 并发拉取全部供应商的模型列表（有缓存且未 force 时跳过）。
  ///
  /// 单个供应商失败只影响它自己的分组（errorsByProvider），其余照常展示。
  Future<void> refreshAll(
    List<LlmProviderConfig> providers, {
    bool force = false,
  }) async {
    if (state.loadingProviders.isNotEmpty) return;
    if (!force && state.isFresh) return;
    final targets = providers.where((p) => p.id != null).toList();
    if (targets.isEmpty) return;

    final ids = targets.map((p) => p.id!).toSet();
    state = state.copyWith(loadingProviders: ids);

    final models = Map<int, List<String>>.from(state.modelsByProvider);
    final errors = Map<int, String>.from(state.errorsByProvider);

    await Future.wait(targets.map((p) async {
      final id = p.id!;
      final result = await _discovery.fetchModels(
        baseUrl: p.apiUrl,
        apiKey: p.apiKey,
      );
      if (result.ok) {
        models[id] = result.models;
        errors.remove(id);
      } else {
        errors[id] = result.errorMessage ?? '获取模型列表失败';
      }
    }));

    if (!mounted) return;
    final nextLoading = Set<int>.from(state.loadingProviders)..removeAll(ids);
    state = ProviderModelsState(
      modelsByProvider: models,
      loadingProviders: nextLoading,
      errorsByProvider: errors,
      fetchedAt: DateTime.now(),
    );
  }

  /// 单个供应商刷新（模型抽屉 ↻ / 管理页行内测试用）。
  Future<ModelDiscoveryResult?> refreshOne(LlmProviderConfig provider) async {
    final id = provider.id;
    if (id == null) return null;
    final result = await _discovery.fetchModels(
      baseUrl: provider.apiUrl,
      apiKey: provider.apiKey,
    );
    if (!mounted) return result;
    final loading = Set<int>.from(state.loadingProviders)..add(id);
    state = state.copyWith(loadingProviders: loading);
    final models = Map<int, List<String>>.from(state.modelsByProvider);
    final errors = Map<int, String>.from(state.errorsByProvider);
    if (result.ok) {
      models[id] = result.models;
      errors.remove(id);
    } else {
      errors[id] = result.errorMessage ?? '获取模型列表失败';
    }
    final nextLoading = Set<int>.from(state.loadingProviders)..remove(id);
    state = ProviderModelsState(
      modelsByProvider: models,
      loadingProviders: nextLoading,
      errorsByProvider: errors,
      fetchedAt: DateTime.now(),
    );
    return result;
  }

  void clear() {
    state = const ProviderModelsState();
  }
}

final providerModelDiscoveryProvider = Provider<ProviderModelDiscovery>(
  (ref) => ProviderModelDiscovery(),
);

final providerModelsProvider =
    StateNotifierProvider<ProviderModelsNotifier, ProviderModelsState>(
  (ref) => ProviderModelsNotifier(ref.watch(providerModelDiscoveryProvider)),
);
