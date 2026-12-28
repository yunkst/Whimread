/// 阅读器显示设置。
///
/// 包含全局排版、内容 mode 与翻页动画。阅读速度、文字亮度等阅读器偏好
/// 由 `ReaderPreferences` 统一承载。
library;

// ReaderPageMode 仅作为本文件旧数据迁移 adapter 使用。
// ignore_for_file: deprecated_member_use_from_same_package

import 'package:flutter/painting.dart' show TextAlign;

import '../core/theme/reader_palette.dart';

/// 正文内容呈现方式。
enum ReaderContentMode {
  paged('分页'),
  scroll('滚动');

  const ReaderContentMode(this.displayName);

  final String displayName;

  static ReaderContentMode fromName(String? name) =>
      values.asNameMap()[name] ?? paged;
}

/// 分页模式下的翻页动画。
enum ReaderPageTurnAnimation {
  cover('覆盖'),
  slide('平移'),
  none('无');

  const ReaderPageTurnAnimation(this.displayName);

  final String displayName;

  static ReaderPageTurnAnimation fromName(String? name) =>
      values.asNameMap()[name] ?? cover;
}

/// 旧版持久化字段适配器。
///
/// 旧数据将内容 mode 与翻页动画合并为 `pageMode`；仅用于迁移读取，
/// 新 UI 与持久化语义应使用 [ReaderContentMode] 和
/// [ReaderPageTurnAnimation]。
@Deprecated('仅用于旧持久化数据迁移，请使用 ReaderContentMode 与 ReaderPageTurnAnimation')
enum ReaderPageMode {
  cover('覆盖'),
  slide('平移'),
  scroll('滚动'),
  none('无');

  const ReaderPageMode(this.displayName);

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

  /// 中文名（Aa 面板对齐方式）
  final String displayName;

  TextAlign get textAlign =>
      this == justify ? TextAlign.justify : TextAlign.left;

  static ReaderTextAlign fromName(String? name) =>
      values.asNameMap()[name] ?? justify;
}

/// 全局阅读器显示设置完整快照。
class ReaderDisplaySettings {
  /// 正文字号（12–30，默认 18）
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

  /// 内容呈现方式。
  final ReaderContentMode contentMode;

  /// 分页翻页动画。
  final ReaderPageTurnAnimation pageTurnAnimation;

  /// 点击左右三等分区域是否翻页（默认 true）。
  ///
  /// 关闭后点击正文任意位置只呼出/隐藏菜单，左右滑动翻页仍然可用。
  /// 持久化在 canonical `reader_preferences_v2` JSON 的 display 段内；
  /// 旧数据缺省按 true 处理。不影响排版测量，故不进入 [layoutKey]。
  final bool tapToTurnPages;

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
    this.contentMode = ReaderContentMode.paged,
    this.pageTurnAnimation = ReaderPageTurnAnimation.cover,
    this.tapToTurnPages = true,
    this.background = ReaderBackground.paper,
  });

  /// 防御式拷贝（字段超界回落默认；来自持久化时使用）。
  ReaderDisplaySettings sanitized() => ReaderDisplaySettings(
        fontSize:
            fontSize.isFinite ? fontSize.clamp(12.0, 30.0).toDouble() : 18.0,
        lineHeight: _snap(lineHeight, const [1.6, 1.85, 2.2], 1.85),
        letterSpacingEm: _snap(letterSpacingEm, const [0.0, 0.02, 0.06], 0.02),
        pageMargin: _snap(pageMargin, const [16.0, 24.0, 34.0], 24.0),
        fontFamily: fontFamily,
        align: align,
        bold: bold,
        indent: indent,
        contentMode: contentMode,
        pageTurnAnimation: pageTurnAnimation,
        tapToTurnPages: tapToTurnPages,
        background: background,
      );

  static double _snap(double v, List<double> steps, double fallback) {
    if (!v.isFinite) return fallback;
    return steps.contains(v) ? v : fallback;
  }

  /// 真正影响排版测量的字段缓存键。
  ///
  /// 内容模式、翻页动画与背景不影响拼接测高，避免它们变化时触发无谓失效。
  String get layoutKey => '$fontSize|$lineHeight|$letterSpacingEm|$pageMargin|'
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
    ReaderContentMode? contentMode,
    ReaderPageTurnAnimation? pageTurnAnimation,
    bool? tapToTurnPages,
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
      contentMode: contentMode ?? this.contentMode,
      pageTurnAnimation: pageTurnAnimation ?? this.pageTurnAnimation,
      tapToTurnPages: tapToTurnPages ?? this.tapToTurnPages,
      background: background ?? this.background,
    );
  }

  /// 新 schema 的完整序列化。
  Map<String, dynamic> toJson() => {
        'fontSize': fontSize,
        'lineHeight': lineHeight,
        'letterSpacingEm': letterSpacingEm,
        'pageMargin': pageMargin,
        'fontFamily': fontFamily.name,
        'align': align.name,
        'bold': bold,
        'indent': indent,
        'contentMode': contentMode.name,
        'pageTurnAnimation': pageTurnAnimation.name,
        'tapToTurnPages': tapToTurnPages,
        'background': background.name,
      };

  /// 从新 schema JSON 还原（缺字段回落默认；未知枚举回落默认）。
  static ReaderDisplaySettings fromJson(Map<String, dynamic> json) {
    double d(String key, double fallback) {
      final v = json[key];
      return v is num && v.toDouble().isFinite ? v.toDouble() : fallback;
    }

    bool b(String key, bool fallback) {
      final v = json[key];
      return v is bool ? v : fallback;
    }

    return const ReaderDisplaySettings()
        .copyWith(
          fontSize: d('fontSize', 18.0),
          lineHeight: d('lineHeight', 1.85),
          letterSpacingEm: d('letterSpacingEm', 0.02),
          pageMargin: d('pageMargin', 24.0),
          fontFamily: ReaderFontFamily.fromName(json['fontFamily'] as String?),
          align: ReaderTextAlign.fromName(json['align'] as String?),
          bold: b('bold', false),
          indent: b('indent', true),
          contentMode:
              ReaderContentMode.fromName(json['contentMode'] as String?),
          pageTurnAnimation: ReaderPageTurnAnimation.fromName(
              json['pageTurnAnimation'] as String?),
          tapToTurnPages: b('tapToTurnPages', true),
          background: ReaderBackground.fromName(json['background'] as String?),
        )
        .sanitized();
  }

  /// 迁移旧 `pageMode` 字段。
  ///
  /// 旧 `scroll` 映射为滚动内容模式；`cover` / `slide` / `none` 映射为
  /// 分页模式及对应动画。已存在的新字段优先，便于容忍混合版本数据。
  static ReaderDisplaySettings fromLegacyJson(Map<String, dynamic> json) {
    final base = fromJson(json);
    final legacyMode = ReaderPageMode.fromName(json['pageMode'] as String?);
    final contentMode = json.containsKey('contentMode')
        ? ReaderContentMode.fromName(json['contentMode'] as String?)
        : legacyMode == ReaderPageMode.scroll
            ? ReaderContentMode.scroll
            : ReaderContentMode.paged;
    final pageTurnAnimation = json.containsKey('pageTurnAnimation')
        ? ReaderPageTurnAnimation.fromName(json['pageTurnAnimation'] as String?)
        : switch (legacyMode) {
            ReaderPageMode.cover => ReaderPageTurnAnimation.cover,
            ReaderPageMode.slide => ReaderPageTurnAnimation.slide,
            ReaderPageMode.none => ReaderPageTurnAnimation.none,
            ReaderPageMode.scroll => ReaderPageTurnAnimation.cover,
          };
    return base.copyWith(
      contentMode: contentMode,
      pageTurnAnimation: pageTurnAnimation,
    );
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
      other.contentMode == contentMode &&
      other.pageTurnAnimation == pageTurnAnimation &&
      other.tapToTurnPages == tapToTurnPages &&
      other.background == background;

  @override
  int get hashCode => Object.hash(
        fontSize,
        lineHeight,
        letterSpacingEm,
        pageMargin,
        fontFamily,
        align,
        bold,
        indent,
        contentMode,
        pageTurnAnimation,
        tapToTurnPages,
        background,
      );
}
