import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../models/reader_display_settings.dart';
import '../../services/reader_settings_service.dart';

part 'reader_settings_state.g.dart';

/// ReaderSettingsState
///
/// 阅读器设置状态：
/// - 旧三项（fontSize/scrollSpeed/textBrightness）：滚动模式沿用，
///   fontSize 与 [ReaderDisplaySettings.fontSize] 同源。
/// - [global]：UI 2.0 全局默认排版/翻页/背景（Aa 面板「设为默认」的落点）。
/// - [perNovel]：按书记忆的完整覆盖快照；有效设置见 [effective]。
class ReaderSettingsState {
  final double? fontSize;
  final double? scrollSpeed;
  final double? textBrightness;

  /// UI 2.0 全局默认
  final ReaderDisplaySettings global;

  /// per-novel 覆盖（novelUrl → 完整设置快照）
  final Map<String, ReaderDisplaySettings> perNovel;

  const ReaderSettingsState({
    this.fontSize,
    this.scrollSpeed,
    this.textBrightness,
    this.global = const ReaderDisplaySettings(),
    this.perNovel = const {},
  });

  /// 有效设置 = 本书覆盖 ⊕ 全局默认
  ReaderDisplaySettings effective(String novelUrl) =>
      perNovel[novelUrl] ?? global;

  /// 本书是否有覆盖（Aa 面板副标题「仅这本书/默认设置」展示用）
  bool hasNovelOverride(String novelUrl) => perNovel.containsKey(novelUrl);

  ReaderSettingsState copyWith({
    double? fontSize,
    double? scrollSpeed,
    double? textBrightness,
    ReaderDisplaySettings? global,
    Map<String, ReaderDisplaySettings>? perNovel,
  }) {
    return ReaderSettingsState(
      fontSize: fontSize ?? this.fontSize,
      scrollSpeed: scrollSpeed ?? this.scrollSpeed,
      textBrightness: textBrightness ?? this.textBrightness,
      global: global ?? this.global,
      perNovel: perNovel ?? this.perNovel,
    );
  }
}

/// ReaderSettingsStateNotifier Provider
///
/// 管理阅读器设置状态，自动持久化到 SharedPreferences。
/// UI 2.0 改动入口：Aa 面板 → [setForNovel]（即改即见）/
/// [resetNovel]（恢复默认）/ [saveAsDefault]（设为默认）。
@riverpod
class ReaderSettingsStateNotifier extends _$ReaderSettingsStateNotifier {
  @override
  Future<ReaderSettingsState> build() async {
    final service = ReaderSettingsService.instance;
    final fontSize = await service.getFontSize();
    final scrollSpeed = await service.getScrollSpeed();
    final textBrightness = await service.getTextBrightness();
    final global = await service.getGlobalSettings();
    final perNovel = await service.getAllNovelSettings();

    return ReaderSettingsState(
      fontSize: fontSize,
      scrollSpeed: scrollSpeed,
      textBrightness: textBrightness,
      global: global,
      perNovel: perNovel,
    );
  }

  /// 更新字体大小（滚动模式旧路径；UI 2.0 排版走 [setForNovel]）
  Future<void> setFontSize(double newSize) async {
    final service = ReaderSettingsService.instance;
    await service.setFontSize(newSize);

    // 更新状态
    state = AsyncData(state.value?.copyWith(fontSize: newSize) ??
        ReaderSettingsState(fontSize: newSize));
  }

  /// 更新滚动速度
  Future<void> setScrollSpeed(double newSpeed) async {
    final service = ReaderSettingsService.instance;
    await service.setScrollSpeed(newSpeed);

    // 更新状态
    state = AsyncData(state.value?.copyWith(scrollSpeed: newSpeed) ??
        ReaderSettingsState(scrollSpeed: newSpeed));
  }

  /// 更新文字亮度
  Future<void> setTextBrightness(double newBrightness) async {
    final service = ReaderSettingsService.instance;
    await service.setTextBrightness(newBrightness);

    // 更新状态
    state = AsyncData(state.value?.copyWith(textBrightness: newBrightness) ??
        ReaderSettingsState(textBrightness: newBrightness));
  }

  // ========== UI 2.0：按书记忆 ==========

  /// 本书设置整份生效并持久化（Aa 面板每一步「即改即见」都走这里）
  ///
  /// 先同步更新内存 state 再异步落盘：快速连点 A+/A- 时 UI 立即跟手，
  /// 且持久化由 [ReaderSettingsService] 按调用顺序串行执行，避免旧请求
  /// 晚完成覆盖新值（此前连点后字号可能跳回中间值）。
  Future<void> setForNovel(String novelUrl, ReaderDisplaySettings next) async {
    final service = ReaderSettingsService.instance;
    final ReaderDisplaySettings sanitized = next.sanitized();
    final current = state.value;
    if (current != null) {
      state = AsyncData(current.copyWith(
        perNovel: {
          ...current.perNovel,
          novelUrl: sanitized,
        },
      ));
    }
    await service.saveNovelSettings(novelUrl, sanitized);
  }

  /// 恢复默认：删除本书覆盖，回落全局默认
  Future<void> resetNovel(String novelUrl) async {
    final service = ReaderSettingsService.instance;
    await service.removeNovelSettings(novelUrl);

    final current = state.value;
    if (current == null) return;
    state = AsyncData(current.copyWith(
      perNovel: Map.of(current.perNovel)..remove(novelUrl),
    ));
  }

  /// 设为默认：把本书当前有效设置写入全局默认，并清掉本书覆盖
  Future<void> saveAsDefault(String novelUrl) async {
    final service = ReaderSettingsService.instance;
    final current = state.value;
    if (current == null) return;
    final ReaderDisplaySettings next = current.effective(novelUrl);
    await service.saveGlobalSettings(next);
    await service.removeNovelSettings(novelUrl);
    state = AsyncData(current.copyWith(
      global: next,
      perNovel: Map.of(current.perNovel)..remove(novelUrl),
    ));
  }
}
