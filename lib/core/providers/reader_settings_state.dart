import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../models/reader_display_settings.dart';
import '../../models/reader_preferences.dart';
import '../../services/reader_settings_service.dart';

part 'reader_settings_state.g.dart';

/// 全局阅读器设置状态。
class ReaderSettingsState {
  final ReaderPreferences preferences;

  const ReaderSettingsState({
    this.preferences = const ReaderPreferences(),
  });

  ReaderDisplaySettings get display => preferences.display;
  double get scrollSpeed => preferences.scrollSpeed;
  double get textBrightness => preferences.textBrightness;

  ReaderSettingsState copyWith({ReaderPreferences? preferences}) {
    return ReaderSettingsState(
      preferences: preferences ?? this.preferences,
    );
  }
}

/// 管理全局阅读器设置，所有 mutation 按调用顺序串行持久化。
@riverpod
class ReaderSettingsStateNotifier extends _$ReaderSettingsStateNotifier {
  Future<void> _writeQueue = Future<void>.value();
  _ReaderSettingsGeneration? _generation;

  @override
  Future<ReaderSettingsState> build() {
    final generation = _ReaderSettingsGeneration(
      bootstrap: ReaderSettingsService.instance.getPreferences(),
    );
    _generation = generation;
    ref.onDispose(() {
      generation.active = false;
    });

    return generation.bootstrap.then((preferences) {
      // build 期间发生的 mutation 优先，避免异步装载晚到覆盖新状态。
      final desired = generation.desiredPreferences;
      if (desired != null) {
        return ReaderSettingsState(preferences: desired);
      }
      return ReaderSettingsState(preferences: preferences);
    });
  }

  Future<void> _mutate(
    ReaderPreferences Function(ReaderPreferences current) transform,
  ) {
    final generation = _generation ??
        _ReaderSettingsGeneration(
          bootstrap: ReaderSettingsService.instance.getPreferences(),
        );
    final revision = ++generation.revision;
    final operation = _writeQueue.then((_) async {
      final current =
          generation.desiredPreferences ?? await generation.bootstrap;
      final next = transform(current).sanitized();
      generation.desiredPreferences = next;

      // 旧 build 的队列仍可完成持久化，但不得回写已经失效的 state。
      if (generation.active && revision == generation.revision) {
        state = AsyncData(ReaderSettingsState(preferences: next));
      }
      await ReaderSettingsService.instance.savePreferences(next);

      if (generation.active && revision == generation.revision) {
        state = AsyncData(ReaderSettingsState(preferences: next));
      }
    });
    // 队列吞掉尾部落错误，避免一次失败卡死后续写；错误仍返回给调用方。
    _writeQueue = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return operation;
  }

  /// 整份更新显示设置。
  Future<void> updateDisplaySettings(ReaderDisplaySettings next) {
    return _mutate((current) => current.copyWith(display: next));
  }

  /// 恢复内置默认设置。
  Future<void> reset() {
    return _mutate((_) => const ReaderPreferences());
  }

  /// 更新滚动速度。
  Future<void> setScrollSpeed(double speed) {
    return _mutate((current) => current.copyWith(scrollSpeed: speed));
  }

  /// 更新文字亮度。
  Future<void> setTextBrightness(double brightness) {
    return _mutate((current) => current.copyWith(textBrightness: brightness));
  }
}

class _ReaderSettingsGeneration {
  _ReaderSettingsGeneration({required this.bootstrap});

  final Future<ReaderPreferences> bootstrap;
  ReaderPreferences? desiredPreferences;
  int revision = 0;
  bool active = true;
}
