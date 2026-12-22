import 'package:flutter/material.dart';

import '../../core/theme/app_typography.dart';
import '../../models/reader_display_settings.dart';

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

  /// 阅读视图 ListView 的内容宽（padding 16 左右各一）
  static double listContentWidth(double screenWidth) => screenWidth - 32;

  /// 段落正文可用文本宽度（内容宽 - 段落容器左右 padding）
  static double textWidth(double contentWidth) =>
      contentWidth - containerPaddingH * 2;

  /// 正文字体样式（AppTypography.bodyProse + 运行时字号）。
  ///
  /// 滚动模式（无限拼接）沿用；分页模式用 [pageBodyStyle]。
  /// 颜色/透明度只影响显示不影响排版，测高路径无需传色。
  static TextStyle bodyStyle(double fontSize) =>
      AppTypography.bodyProse.copyWith(fontSize: fontSize);

  // ─── UI 2.0 分页模式（样式与展示文本的单一事实源）────────────────

  /// 分页正文样式：Aa 面板全部排版参数在此生效。
  ///
  /// 分页引擎（[ReaderPaginator]）与分页渲染（ReaderPageView）必须
  /// 同源取样式，行数度量才与实际渲染一致；textScaler 由调用方传入
  /// TextPainter（与 MediaQuery.textScalerOf 同源）。
  static TextStyle pageBodyStyle({
    required ReaderDisplaySettings settings,
  }) {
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

  /// 分页模式段落展示文本：按缩进设置补足段首两格。
  ///
  /// 段首已有空白（网文源常自带全角空格）则不重复补；切片 [start] > 0
  /// （跨页续行）不缩进。缩进只在段首追加，正文坐标不受影响。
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
