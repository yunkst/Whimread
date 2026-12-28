import 'package:flutter/material.dart';

import '../core/theme/app_typography.dart';
import 'reader_display_settings.dart';

/// 段落排版度量的单一真理源。
///
/// [ParagraphWidget] 的实际渲染与拼接测高（[ChapterBlockMeasurer]，
/// TextPainter 纯计算）都从这里取样式与内边距——测高结果直接决定
/// 顶部拼接的滚动补偿量，两处任何一处漂移都会造成补偿误差、视野跳动。
/// 修改任何一项，必须同时过渲染与测高两条路径。
class ParagraphMetrics {
  ParagraphMetrics._();

  /// 段落容器水平内边距
  static const double containerPaddingH = 8.0;

  /// 段落容器垂直内边距（同时充当段落间距）
  static const double containerPaddingV = 6.0;

  /// 阅读视图 ListView 的内容宽。
  ///
  /// [pageMargin] 应传入 `ReaderDisplaySettings.pageMargin`，确保滚动渲染、
  /// 分页渲染与拼接测高使用完全相同的内容宽。
  static double listContentWidth(double screenWidth,
          {double pageMargin = 16.0}) =>
      screenWidth - pageMargin * 2;

  /// 段落正文可用文本宽度（内容宽 - 段落容器左右 padding）
  static double textWidth(double contentWidth) =>
      contentWidth - containerPaddingH * 2;

  /// 正文字体样式的唯一构建入口。
  ///
  /// 阅读器三条路径（滚动、分页、拼接测高）必须传 [settings]，使字号、行距、
  /// 字距、字体族与字重完全同源。仅保留 [fontSize] 作为非阅读器组件的兼容
  /// 入口；新代码不要用该分支。
  static TextStyle bodyStyle({
    ReaderDisplaySettings? settings,
    double? fontSize,
  }) {
    assert(settings != null || fontSize != null,
        'bodyStyle requires settings (or legacy fontSize).');
    if (settings == null) {
      return AppTypography.bodyProse.copyWith(fontSize: fontSize);
    }
    final TextStyle style = TextStyle(
      fontSize: settings.fontSize,
      height: settings.lineHeight,
      letterSpacing: settings.letterSpacingEm * settings.fontSize,
      fontWeight: settings.bold ? FontWeight.w600 : FontWeight.w400,
    );
    final family = settings.fontFamily;
    if (family.family == null) return style; // 系统字体
    return style.copyWith(
      fontFamily: family.family,
      fontFamilyFallback: family.fallback,
    );
  }

  // ─── UI 2.0 分页/滚动统一排版（样式与展示文本的单一事实源）────────────────

  /// 正文样式兼容别名：历史分页调用点继续可用，实际统一转发到 [bodyStyle]。
  static TextStyle pageBodyStyle({
    required ReaderDisplaySettings settings,
  }) =>
      bodyStyle(settings: settings);

  /// 段落展示文本：按缩进设置补足段首两格。
  ///
  /// 调用方应先 `raw.trim()`，再以 `trimText: false` 交给 ParagraphWidget；
  /// 这样补入的全角空格会参与渲染，而 ParagraphWidget 内部仍按 trim 坐标
  /// 处理选区/划线/长按偏移。切片 [start] > 0（跨页续行）不缩进。
  static String pageParagraphText(String raw,
      {required bool indent, int start = 0}) {
    if (start != 0 || raw.isEmpty) return raw;
    final int first = raw.runes.first;
    final bool startsWithSpace =
        first == 0x3000 || first == 0x20 || first == 0x09;
    if (!indent || startsWithSpace) return raw;
    return '　　$raw';
  }

  /// 单行行高（样式 height 倍数 × 字号）
  static double lineHeightPx(TextStyle style, double fontSize) =>
      fontSize * (style.height ?? 1.0);
}
