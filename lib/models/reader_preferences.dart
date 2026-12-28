import 'reader_display_settings.dart';

/// 全局阅读器偏好。
///
/// 所有小说共用同一份设置；不再存在按书覆盖。
class ReaderPreferences {
  /// 排版、内容模式、翻页动画与背景。
  final ReaderDisplaySettings display;

  /// 滚动速度，合法范围 0.1–5.0。
  final double scrollSpeed;

  /// 文字亮度，合法范围 0.0–1.0。
  final double textBrightness;

  /// 点击左右区域翻页（持久化于 display 段；旧 JSON 缺省为 true）。
  bool get tapToTurnPages => display.tapToTurnPages;

  const ReaderPreferences({
    this.display = const ReaderDisplaySettings(),
    this.scrollSpeed = 1.0,
    this.textBrightness = 1.0,
  });

  ReaderPreferences sanitized() => ReaderPreferences(
        display: display.sanitized(),
        scrollSpeed: _clampFinite(scrollSpeed, 0.1, 5.0, 1.0),
        textBrightness: _clampFinite(textBrightness, 0.0, 1.0, 1.0),
      );

  static double _clampFinite(
      double value, double min, double max, double fallback) {
    if (!value.isFinite) return fallback;
    return value.clamp(min, max).toDouble();
  }

  ReaderPreferences copyWith({
    ReaderDisplaySettings? display,
    double? scrollSpeed,
    double? textBrightness,
    bool? tapToTurnPages,
  }) {
    return ReaderPreferences(
      display: tapToTurnPages == null
          ? (display ?? this.display)
          : (display ?? this.display).copyWith(tapToTurnPages: tapToTurnPages),
      scrollSpeed: scrollSpeed ?? this.scrollSpeed,
      textBrightness: textBrightness ?? this.textBrightness,
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': 2,
        'display': display.toJson(),
        'scrollSpeed': scrollSpeed,
        'textBrightness': textBrightness,
      };

  /// 从 canonical JSON 还原；损坏字段逐项回落默认。
  static ReaderPreferences fromJson(Map<String, dynamic> json) {
    final rawDisplay = json['display'];
    final display = rawDisplay is Map<String, dynamic>
        ? ReaderDisplaySettings.fromJson(rawDisplay)
        : const ReaderDisplaySettings();

    double number(String key, double fallback) {
      final value = json[key];
      return value is num && value.toDouble().isFinite
          ? value.toDouble()
          : fallback;
    }

    return ReaderPreferences(
      display: display,
      scrollSpeed: number('scrollSpeed', 1.0),
      textBrightness: number('textBrightness', 1.0),
    ).sanitized();
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderPreferences &&
      other.display == display &&
      other.scrollSpeed == scrollSpeed &&
      other.textBrightness == textBrightness;

  @override
  int get hashCode => Object.hash(display, scrollSpeed, textBrightness);
}
