/// 直连 AI 供应商状态管理
///
/// - [llmProvidersProvider]：供应商 CRUD + 当前生效切换（持久化到 llm_configs
///   表 + 安全存储）；UI 监听它渲染管理页 / 模型抽屉 / 模型 chip。
/// - [providerModelsProvider]：各供应商的模型列表长期缓存（GET /models），
///   供模型抽屉分组展示。长期缓存 + 持久化：只在用户显式刷新（抽屉 ↻ /
///   管理页「测试连接」）时更新；无缓存的供应商（新增）首次打开抽屉自动
///   拉取一次；失败结果同样入缓存，显式刷新前不自动重试。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/llm_provider_config.dart';
import '../../services/llm_config/provider_model_discovery.dart';
import '../../services/llm_config/provider_models_cache_store.dart';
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
  ///
  /// 同时清掉该供应商的模型列表缓存（内存 + 持久层），避免残留孤儿条目。
  Future<bool> delete(int id) async {
    try {
      final repo = _ref.read(llmConfigRepositoryProvider);
      await repo.delete(id);
      final remain = await repo.getAll();
      if (remain.isNotEmpty && !remain.any((p) => p.isDefault)) {
        await repo.setDefault(remain.first.id!);
      }
      await load(silent: true);
      // best-effort：模型缓存清理失败不影响删除结果
      await _ref.read(providerModelsProvider.notifier).removeProvider(id);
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
// 各供应商模型列表缓存（GET {baseUrl}/models）——长期缓存，显式刷新
// ---------------------------------------------------------------------------

/// 单个供应商的模型列表状态（内存态，镜像 [ProviderModelsCacheStore] 持久层）。
class ProviderModelsState {
  final Map<int, List<String>> modelsByProvider;
  final Set<int> loadingProviders;
  final Map<int, String> errorsByProvider;

  /// 各供应商最近一次拉取时间（含失败），仅供诊断/未来展示「更新于 x 前」。
  final Map<int, DateTime> fetchedAtByProvider;

  const ProviderModelsState({
    this.modelsByProvider = const {},
    this.loadingProviders = const {},
    this.errorsByProvider = const {},
    this.fetchedAtByProvider = const {},
  });

  bool isLoading(int providerId) => loadingProviders.contains(providerId);
  List<String> modelsFor(int providerId) =>
      modelsByProvider[providerId] ?? const [];
  String? errorFor(int providerId) => errorsByProvider[providerId];

  /// 该供应商是否已有缓存条目（成功列表或失败记录都算）。
  bool hasCacheEntry(int providerId) =>
      modelsByProvider.containsKey(providerId) ||
      errorsByProvider.containsKey(providerId);

  ProviderModelsState copyWith({
    Map<int, List<String>>? modelsByProvider,
    Set<int>? loadingProviders,
    Map<int, String>? errorsByProvider,
    Map<int, DateTime>? fetchedAtByProvider,
  }) {
    return ProviderModelsState(
      modelsByProvider: modelsByProvider ?? this.modelsByProvider,
      loadingProviders: loadingProviders ?? this.loadingProviders,
      errorsByProvider: errorsByProvider ?? this.errorsByProvider,
      fetchedAtByProvider: fetchedAtByProvider ?? this.fetchedAtByProvider,
    );
  }

  /// 移除单个供应商的全部状态（供应商被删除时调用）。
  ProviderModelsState withoutProvider(int providerId) {
    return ProviderModelsState(
      modelsByProvider: Map.of(modelsByProvider)..remove(providerId),
      loadingProviders: Set.of(loadingProviders)..remove(providerId),
      errorsByProvider: Map.of(errorsByProvider)..remove(providerId),
      fetchedAtByProvider: Map.of(fetchedAtByProvider)..remove(providerId),
    );
  }
}

class ProviderModelsNotifier extends StateNotifier<ProviderModelsState> {
  ProviderModelsNotifier(this._discovery, this._store)
      : super(const ProviderModelsState());

  final ProviderModelDiscovery _discovery;
  final ProviderModelsCacheStore _store;

  bool _persistedLoaded = false;

  /// 首次访问时从持久层载入历史缓存（幂等，仅一次）。
  Future<void> _ensurePersistedLoaded() async {
    if (_persistedLoaded) return;
    _persistedLoaded = true;
    final persisted = await _store.readAll();
    if (!mounted || persisted.isEmpty) return;
    state = ProviderModelsState(
      modelsByProvider: {
        for (final e in persisted.entries)
          if (e.value.isOk) e.key: e.value.models,
      },
      errorsByProvider: {
        for (final e in persisted.entries)
          if (!e.value.isOk) e.key: e.value.error ?? '获取模型列表失败',
      },
      fetchedAtByProvider: {
        for (final e in persisted.entries) e.key: e.value.fetchedAt,
      },
    );
  }

  /// 拉取供应商的模型列表并写入状态 + 持久缓存。
  Future<void> _fetchAndStore(List<LlmProviderConfig> targets) async {
    final ids = targets.map((p) => p.id!).toSet();
    state = state.copyWith(
        loadingProviders: Set<int>.from(state.loadingProviders)..addAll(ids));

    final models = Map<int, List<String>>.from(state.modelsByProvider);
    final errors = Map<int, String>.from(state.errorsByProvider);
    final fetchedAt = Map<int, DateTime>.from(state.fetchedAtByProvider);

    await Future.wait(targets.map((p) async {
      final id = p.id!;
      final result = await _discovery.fetchModels(
        baseUrl: p.apiUrl,
        apiKey: p.apiKey,
      );
      final now = DateTime.now();
      if (result.ok) {
        models[id] = result.models;
        errors.remove(id);
      } else {
        errors[id] = result.errorMessage ?? '获取模型列表失败';
      }
      fetchedAt[id] = now;
      // 每个供应商独立落盘（best-effort，失败只影响下次启动的缓存）
      await _store.write(
        id,
        ProviderModelsCacheEntry(
          models: result.ok ? result.models : const [],
          error: result.ok ? null : errors[id],
          fetchedAt: now,
        ),
      );
    }));

    if (!mounted) return;
    final nextLoading = Set<int>.from(state.loadingProviders)..removeAll(ids);
    state = ProviderModelsState(
      modelsByProvider: models,
      loadingProviders: nextLoading,
      errorsByProvider: errors,
      fetchedAtByProvider: fetchedAt,
    );
  }

  /// 并发拉取供应商模型列表。
  ///
  /// 长期缓存策略：`force`（抽屉 ↻ 显式刷新）拉全部；否则只拉**没有任何
  /// 缓存条目**的供应商（新增供应商首次打开抽屉自动拉一次）——已有缓存
  /// （成功列表或失败记录）的供应商一律跳过，绝不自动更新。
  Future<void> refreshAll(
    List<LlmProviderConfig> providers, {
    bool force = false,
  }) async {
    if (state.loadingProviders.isNotEmpty) return;
    await _ensurePersistedLoaded();
    if (state.loadingProviders.isNotEmpty) return;
    final targets = providers
        .where((p) => p.id != null && (force || !state.hasCacheEntry(p.id!)))
        .toList();
    if (targets.isEmpty) return;
    await _fetchAndStore(targets);
  }

  /// 单个供应商刷新（抽屉 ↻ 定向 / 管理页「测试连接」）——显式动作，
  /// 无视缓存强制拉取并回写缓存。
  Future<ModelDiscoveryResult?> refreshOne(LlmProviderConfig provider) async {
    final id = provider.id;
    if (id == null) return null;
    await _ensurePersistedLoaded();
    final result = await _discovery.fetchModels(
      baseUrl: provider.apiUrl,
      apiKey: provider.apiKey,
    );
    if (!mounted) return result;
    final models = Map<int, List<String>>.from(state.modelsByProvider);
    final errors = Map<int, String>.from(state.errorsByProvider);
    final fetchedAt = Map<int, DateTime>.from(state.fetchedAtByProvider);
    final now = DateTime.now();
    if (result.ok) {
      models[id] = result.models;
      errors.remove(id);
    } else {
      errors[id] = result.errorMessage ?? '获取模型列表失败';
    }
    fetchedAt[id] = now;
    state = state.copyWith(
      modelsByProvider: models,
      errorsByProvider: errors,
      fetchedAtByProvider: fetchedAt,
      loadingProviders: Set<int>.from(state.loadingProviders)..remove(id),
    );
    await _store.write(
      id,
      ProviderModelsCacheEntry(
        models: result.ok ? result.models : const [],
        error: result.ok ? null : errors[id],
        fetchedAt: now,
      ),
    );
    return result;
  }

  /// 供应商被删除时移除其缓存（内存 + 持久层）。
  Future<void> removeProvider(int providerId) async {
    state = state.withoutProvider(providerId);
    await _store.remove(providerId);
  }

  void clear() {
    state = const ProviderModelsState();
    _store.clear();
  }
}

final providerModelDiscoveryProvider = Provider<ProviderModelDiscovery>(
  (ref) => ProviderModelDiscovery(),
);

/// 模型列表缓存持久层 Provider（测试 override 为内存实现）
final providerModelsCacheStoreProvider = Provider<ProviderModelsCacheStore>(
  (ref) => PreferencesProviderModelsCacheStore(),
);

final providerModelsProvider =
    StateNotifierProvider<ProviderModelsNotifier, ProviderModelsState>(
  (ref) => ProviderModelsNotifier(
    ref.watch(providerModelDiscoveryProvider),
    ref.watch(providerModelsCacheStoreProvider),
  ),
);
