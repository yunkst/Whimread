/// UI 2.0 间距令牌 · 4pt 栅格（design/ui-redesign-v4.html · 04 设计系统）
///
/// 现状 EdgeInsets/SizedBox 是 12/14/16/20 随手取值；新页面统一从这里取。
/// 页边距统一 22，卡片内距 16，列表行高 50。
library;

/// 间距常量（逻辑像素）
abstract final class AppSpacing {
  /// 微间距：图标与文字之间
  static const double xs = 4;

  /// 小间距：相关元素组内
  static const double sm = 8;

  /// 组间距
  static const double md = 12;

  /// 区块间距 / 卡片内距
  static const double lg = 16;

  /// 大区块间距
  static const double xl = 20;

  /// 页面级区块间距
  static const double xxl = 24;

  /// 跨区块
  static const double huge = 32;

  /// 屏级留白
  static const double massive = 40;

  /// 页面水平边距（设计稿统一值）
  static const double pageMargin = 22;

  /// 列表行高（设置行 / 菜单行）
  static const double listItemHeight = 50;
}
