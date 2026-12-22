/// 阅读排版与翻页设置（UI 2.0，design/ui-redesign-v4.html · 05 Aa 面板）
///
/// 用户可见的阅读器显示设置：字体三页签的 12 项里可持久化的部分。
/// 「即改即见」直接改字段；「按书记忆」= per-novel 覆盖 ⊕ 全局默认
/// （合并逻辑见 [ReaderSettingsState.effective]）。
/// 与滚动模式旧设置（fontSize/scrollSpeed/textBrightness）的兼容：
/// fontSize 与旧 `reader_font_size` 键同源，滚动速度/文字亮度不在本模型
/// 内（仅滚动模式使用，继续走旧键）。
library;

import 'package:flutter/painting.dart' show TextAlign;

import '../core/theme/reader_palette.dart';

/// 翻页方式（仿真翻页需要原生着色器，后置二期）
enum ReaderPageMode {
  cover('覆盖'),
  slide('平移'),
  scroll('滚动'),
  none('无');

  const ReaderPageMode(this.displayName);

  /// 中文名（Aa 面板翻页方式）
  final String displayName;

  static ReaderPageMode fromName(String? name) =>
      values.asNameMap()[name] ?? cover;
}

/// 正文字体（运行时下载注册的只有 Noto 两族；楷/仿宋依赖系统字体，
/// 可用性不稳，先不提供）
enum ReaderFontFamily {
  serif('思源宋体'),
  sans('思源黑体'),
  system('系统');

  const ReaderFontFamily(this.displayName);

  /// fontFamily 值；null = 跟随系统默认
  String? get family => switch (this) {
        serif => 'NotoSerifSC',
        sans => 'NotoSansSC',
        system => null,
      };

  /// fallback 链（与 AppTypography 同源语义；system 用 null family）
  List<String>? get fallback => switch (this) {
        serif => const [
            'Songti SC',
            'STSong',
            'SimSun',
            'Noto Serif CJK SC',
            'Noto Serif SC',
            'Source Han Serif SC',
          ],
        sans => const [
            'PingFang SC',
            'Microsoft YaHei',
            'Noto Sans CJK SC',
            'Noto Sans SC',
            'Source Han Sans SC',
          ],
        system => null,
      };

  /// 显示名
  final String displayName;

  static ReaderFontFamily fromName(String? name) =>
      values.asNameMap()[name] ?? serif;
}

/// 正文对齐
enum ReaderTextAlign {
  justify('两端对齐'),
  left('左对齐');

  const ReaderTextAlign(this.displayName);

  /// 中文名
  final String displayName;

  TextAlign get textAlign =>
      this == justify ? TextAlign.justify : TextAlign.left;

  static ReaderTextAlign fromName(String? name) =>
      values.asNameMap()[name] ?? justify;
}

/// 阅读器显示设置（完整快照，可整份存为某本书的覆盖）
class ReaderDisplaySettings {
  /// 正文字号（12–30，与旧设置同源，默认 18）
  final double fontSize;

  /// 行距倍数（1.6 / 1.85 / 2.2）
  final double lineHeight;

  /// 字距（em：0 / 0.02 / 0.06）
  final double letterSpacingEm;

  /// 页边距（16 / 24 / 34）
  final double pageMargin;

  /// 字体族
  final ReaderFontFamily fontFamily;

  /// 对齐
  final ReaderTextAlign align;

  /// 加粗
  final bool bold;

  /// 首行缩进两格
  final bool indent;

  /// 翻页方式
  final ReaderPageMode pageMode;

  /// 阅读背景（独立于 App 主题）
  final ReaderBackground background;

  const ReaderDisplaySettings({
    this.fontSize = 18.0,
    this.lineHeight = 1.85,
    this.letterSpacingEm = 0.02,
    this.pageMargin = 24.0,
    this.fontFamily = ReaderFontFamily.serif,
    this.align = ReaderTextAlign.justify,
    this.bold = false,
    this.indent = true,
    this.pageMode = ReaderPageMode.cover,
    this.background = ReaderBackground.paper,
  });

  /// 防御式拷贝（字段超界回落默认；来自持久化/合并时使用）
  ReaderDisplaySettings sanitized() => ReaderDisplaySettings(
        fontSize: fontSize.clamp(12.0, 30.0),
        lineHeight: _snap(lineHeight, const [1.6, 1.85, 2.2], 1.85),
        letterSpacingEm: _snap(letterSpacingEm, const [0.0, 0.02, 0.06], 0.02),
        pageMargin: _snap(pageMargin, const [16.0, 24.0, 34.0], 24.0),
        fontFamily: fontFamily,
        align: align,
        bold: bold,
        indent: indent,
        pageMode: pageMode,
        background: background,
      );

  static double _snap(double v, List<double> steps, double fallback) =>
      steps.contains(v) ? v : fallback;

  /// 布局相关字段的缓存键（背景/翻页方式不影响排版，不参与）
  String get layoutKey =>
      '$fontSize|$lineHeight|$letterSpacingEm|$pageMargin|'
      '${fontFamily.name}|${align.name}|$bold|$indent';

  ReaderDisplaySettings copyWith({
    double? fontSize,
    double? lineHeight,
    double? letterSpacingEm,
    double? pageMargin,
    ReaderFontFamily? fontFamily,
    ReaderTextAlign? align,
    bool? bold,
    bool? indent,
    ReaderPageMode? pageMode,
    ReaderBackground? background,
  }) {
    return ReaderDisplaySettings(
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      letterSpacingEm: letterSpacingEm ?? this.letterSpacingEm,
      pageMargin: pageMargin ?? this.pageMargin,
      fontFamily: fontFamily ?? this.fontFamily,
      align: align ?? this.align,
      bold: bold ?? this.bold,
      indent: indent ?? this.indent,
      pageMode: pageMode ?? this.pageMode,
      background: background ?? this.background,
    );
  }

  /// per-novel JSON 快照（完整序列化，不做稀疏合并）
  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'letterSpacingEm': letterSpacingEm,
        'pageMargin': pageMargin,
        'fontFamily': fontFamily.name,
        'align': align.name,
        'bold': bold,
        'indent': indent,
        'pageMode': pageMode.name,
        'background': background.name,
      };

  /// 从 JSON 还原（缺字段回落默认；值超界/未知枚举回落默认）
  static ReaderDisplaySettings fromJson(Map<String, dynamic> json) {
    double d(String key, double fallback) {
      final v = json[key];
      return v is num ? v.toDouble() : fallback;
    }

    bool b(String key, bool fallback) {
      final v = json[key];
      return v is bool ? v : fallback;
    }

    return const ReaderDisplaySettings().copyWith(
      fontSize: d('fontSize', 18.0),
      lineHeight: d('lineHeight', 1.85),
      letterSpacingEm: d('letterSpacingEm', 0.02),
      pageMargin: d('pageMargin', 24.0),
      fontFamily: ReaderFontFamily.fromName(json['fontFamily'] as String?),
      align: ReaderTextAlign.fromName(json['align'] as String?),
      bold: b('bold', false),
      indent: b('indent', true),
      pageMode: ReaderPageMode.fromName(json['pageMode'] as String?),
      background: ReaderBackground.fromName(json['background'] as String?),
    ).sanitized();
  }

  @override
  bool operator ==(Object other) =>
      other is ReaderDisplaySettings &&
      other.fontSize == fontSize &&
      other.lineHeight == lineHeight &&
      other.letterSpacingEm == letterSpacingEm &&
      other.pageMargin == pageMargin &&
      other.fontFamily == fontFamily &&
      other.align == align &&
      other.bold == bold &&
      other.indent == indent &&
      other.pageMode == pageMode &&
      other.background == background;

  @override
  int get hashCode => Object.hash(fontSize, lineHeight, letterSpacingEm,
      pageMargin, fontFamily, align, bold, indent, pageMode, background);
}
