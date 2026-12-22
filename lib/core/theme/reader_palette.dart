/// 阅读背景配色 · 独立于 App 主题（design/ui-redesign-v4.html · 04 设计系统）
///
/// App 主题（晨读/夜读）管界面，阅读背景管正文——二者独立组合：
/// 「App 亮色 + 阅读夜间」是合法状态。默认纸白，底栏一键切夜间。
/// 数值与设计稿 04 节、原型 `.app[data-rt]` 六套主题一一对应。
/// bar 底色原取设计稿 86%~88% 透明，实测分页模式正文透出底栏影响
/// 可读性（UI 2.0 验收），收敛为全不透明（同页面底色）。
library;

import 'package:flutter/services.dart';

/// 阅读背景 6 选 1
enum ReaderBackground {
  paper(
    '纸白', //
    bgArgb: 0xFFFBF7EF, inkArgb: 0xFF2A2520, inkDimArgb: 0x8C2A2520, lineArgb: 0x1A2A2520,
    barArgb: 0xFFFBF7EF, highlightArgb: 0x38B8843A, selectionArgb: 0x4DB8843A,
  ),
  sepia(
    '米黄', //
    bgArgb: 0xFFF3E7CD, inkArgb: 0xFF3A2E22, inkDimArgb: 0x8C3A2E22, lineArgb: 0x1F3A2E22,
    barArgb: 0xFFF3E7CD, highlightArgb: 0x3DB06C28, selectionArgb: 0x52B06C28,
  ),
  green(
    '护眼', //
    bgArgb: 0xFFE2EBD6, inkArgb: 0xFF2F3A2B, inkDimArgb: 0x8C2F3A2B, lineArgb: 0x1F2F3A2B,
    barArgb: 0xFFE2EBD6, highlightArgb: 0x42608046, selectionArgb: 0x57608046,
  ),
  ink(
    '水墨', //
    bgArgb: 0xFFE9EAEB, inkArgb: 0xFF26282B, inkDimArgb: 0x8C26282B, lineArgb: 0x1C26282B,
    barArgb: 0xFFE9EAEB, highlightArgb: 0x33465A78, selectionArgb: 0x4D465A78,
  ),
  night(
    '夜间', //
    bgArgb: 0xFF1B1917, inkArgb: 0xFFB8B1A6, inkDimArgb: 0x80B8B1A6, lineArgb: 0x1AFFF0D2,
    barArgb: 0xFF201D1A, highlightArgb: 0x42E3AB5F, selectionArgb: 0x61E3AB5F,
  ),
  black(
    '纯黑', //
    bgArgb: 0xFF000000, inkArgb: 0xFF9A958C, inkDimArgb: 0x809A958C, lineArgb: 0x1FFFF0D2,
    barArgb: 0xFF0C0B0A, highlightArgb: 0x4DE3AB5F, selectionArgb: 0x6BE3AB5F,
  );

  const ReaderBackground(
    this.displayName, {
    required this.bgArgb,
    required this.inkArgb,
    required this.inkDimArgb,
    required this.lineArgb,
    required this.barArgb,
    required this.highlightArgb,
    required this.selectionArgb,
  });

  /// 中文名（Aa 面板背景选择器）
  final String displayName;

  // ARGB 原值（枚举 const 场景存 int，Color 经取值器构建）
  final int bgArgb;
  final int inkArgb;
  final int inkDimArgb;
  final int lineArgb;
  final int barArgb;
  final int highlightArgb;
  final int selectionArgb;

  /// 页面底色
  Color get bgColor => Color(bgArgb);

  /// 正文墨色
  Color get inkColor => Color(inkArgb);

  /// 次级文字（页码/章名百分比，墨色 50%~55% 透明）
  Color get inkDimColor => Color(inkDimArgb);

  /// 发丝线（进度线轨道/覆盖层描边）
  Color get lineColor => Color(lineArgb);

  /// 顶栏/底栏/胶囊底色（bg 86% 透明度，配 backdrop blur）
  Color get barColor => Color(barArgb);

  /// 划线高亮（琥珀系）
  Color get highlightColor => Color(highlightArgb);

  /// 选中高亮
  Color get selectionColor => Color(selectionArgb);

  /// 深色背景（夜间/纯黑）：系统状态栏图标应为亮色
  bool get isDark => this == night || this == black;

  /// 该背景下系统状态栏图标亮度
  SystemUiOverlayStyle get systemOverlayStyle =>
      isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark;

  /// 默认背景：纸白
  static ReaderBackground get defaultValue => paper;

  /// 名称 → 枚举（持久化反序列化；未知值回落纸白）
  static ReaderBackground fromName(String? name) =>
      values.asNameMap()[name] ?? defaultValue;
}
