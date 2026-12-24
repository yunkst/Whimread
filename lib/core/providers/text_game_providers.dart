/// 文字游戏 Provider
///
/// 手写 Provider（与 chat_session_providers / scenario_sessions_provider
/// 同风格，避免引入 build_runner）。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/text_game.dart';
import 'database_providers.dart';
import 'service_providers.dart' show preferencesServiceProvider;

/// 文字游戏列表状态（管理页数据源）
class TextGamesState {
  final List<TextGame> games;
  final bool isLoading;
  final String? error;

  const TextGamesState({
    this.games = const [],
    this.isLoading = false,
    this.error,
  });

  TextGamesState copyWith({
    List<TextGame>? games,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) {
    return TextGamesState(
      games: games ?? this.games,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 文字游戏列表 Notifier
///
/// 创建（写作助手 create_text_game 工具）/ 删除后 invalidate 本 provider
/// 刷新；列表按 lastPlayedAt DESC 排序（repo 保证）。
class TextGamesNotifier extends StateNotifier<TextGamesState> {
  final Ref _ref;

  TextGamesNotifier(this._ref) : super(const TextGamesState(isLoading: true)) {
    _reload();
  }

  Future<void> _reload() async {
    try {
      final games = await _ref.read(textGameRepositoryProvider).listAll();
      if (!mounted) return;
      state = state.copyWith(games: games, isLoading: false, clearError: true);
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  /// 手动刷新（管理页下拉/删除/创建后）
  Future<void> refresh() => _reload();
}

final textGamesProvider =
    StateNotifierProvider<TextGamesNotifier, TextGamesState>((ref) {
  return TextGamesNotifier(ref);
});

/// 单本作品互动页所需的最小状态。
///
/// 仅比较列表展示字段，避免其它作品的游戏创建/删除导致作品页无效重建。
class NovelTextGamesState {
  final List<TextGame> games;
  final bool isLoading;
  final String? error;

  const NovelTextGamesState({
    this.games = const [],
    this.isLoading = false,
    this.error,
  });

  static bool _sameGames(List<TextGame> left, List<TextGame> right) {
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if (left[i].id != right[i].id || left[i].title != right[i].title) {
        return false;
      }
    }
    return true;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is NovelTextGamesState &&
            other.isLoading == isLoading &&
            other.error == error &&
            _sameGames(other.games, games);
  }

  @override
  int get hashCode => Object.hash(
        isLoading,
        error,
        Object.hashAll(games.map((g) => Object.hash(g.id, g.title))),
      );
}

/// 按 bookshelf.id 派生作品页互动列表；只在该书游戏列表变化时通知 UI。
final textGamesForNovelProvider =
    Provider.autoDispose.family<NovelTextGamesState, int>(
  (ref, novelId) {
    final state = ref.watch(textGamesProvider);
    final games = List<TextGame>.unmodifiable(
      state.games.where((game) => game.sourceNovelId == novelId),
    );
    return NovelTextGamesState(
      games: games,
      isLoading: state.isLoading,
      error: state.error,
    );
  },
);

/// "GM 思考"开关（游玩页显示思维链与幕后动作，SharedPreferences 持久化）
///
/// 纯 UI 展示偏好：思维链不落库不进消息链，开启只影响实时过程展示，
/// 离开页面/回合结束后历史不可回看。
class GmThinkingVisibleNotifier extends StateNotifier<bool> {
  static const _key = 'text_game.gm_thinking_visible';

  GmThinkingVisibleNotifier(this._ref) : super(false) {
    _load();
  }

  final Ref _ref;

  Future<void> _load() async {
    try {
      final value = await _ref
          .read(preferencesServiceProvider)
          .getBool(_key, defaultValue: false);
      if (!mounted) return;
      state = value;
    } catch (_) {
      // 读取失败保持默认关闭
    }
  }

  Future<void> toggle() async {
    final next = !state;
    state = next;
    try {
      await _ref.read(preferencesServiceProvider).setBool(_key, next);
    } catch (_) {
      // 持久化失败不影响本次会话内的展示
    }
  }
}

final gmThinkingVisibleProvider =
    StateNotifierProvider<GmThinkingVisibleNotifier, bool>((ref) {
  return GmThinkingVisibleNotifier(ref);
});
