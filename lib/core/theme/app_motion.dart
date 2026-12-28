/// UI 2.0 动效令牌（design/ui-redesign-v4.html · 04 设计系统）
///
/// 只在层级变化时动：微交互 120ms、状态 200ms、层级 360ms。
/// 列表项不做入场动画——书架 100 本书逐个飞入是灾难。
library;

import 'package:flutter/animation.dart';

/// 动效时长与曲线
abstract final class AppMotion {
  /// 微交互：按钮按下、图标切换
  static const Duration fast = Duration(milliseconds: 120);

  /// 状态：选中、菜单出现
  static const Duration base = Duration(milliseconds: 200);

  /// 层级：页面推入/弹出、底部面板、抽屉、翻页
  static const Duration layer = Duration(milliseconds: 360);

  /// 通用缓动（微交互与状态）
  static const Curve emphasized = Cubic(0.2, 0, 0, 1);

  /// 层级转场缓动（页面/面板/翻页）
  static const Curve layerEmphasized = Cubic(0.3, 0, 0, 1);
}
