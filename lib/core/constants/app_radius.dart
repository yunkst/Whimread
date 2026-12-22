/// UI 2.0 圆角令牌 · 5 档 + 胶囊（design/ui-redesign-v4.html · 04 设计系统）
///
/// 现状 6/10/12/16/20/24 六种圆角散落各处无规律；新页面统一 5 档语义：
/// 书封 6 / 小件 10 / 行与内卡 14 / 卡片 20 / 底部面板 24，胶囊 999。
library;

import 'package:flutter/material.dart';

/// 圆角常量（逻辑像素）
abstract final class AppRadius {
  /// 书封（小尺寸容器的贴纸感）
  static const double cover = 6;

  /// 小件：chip / 小按钮 / 输入框
  static const double sm = 10;

  /// 列表行 / 卡片内嵌块
  static const double md = 14;

  /// 卡片
  static const double lg = 20;

  /// 底部面板 / 大弹层
  static const double sheet = 24;

  /// 胶囊（按钮 / 进度条）
  static const double pill = 999;

  /// 语义化 BorderRadius 快捷方式
  static BorderRadius get coverBr => BorderRadius.circular(cover);
  static BorderRadius get smBr => BorderRadius.circular(sm);
  static BorderRadius get mdBr => BorderRadius.circular(md);
  static BorderRadius get lgBr => BorderRadius.circular(lg);
  static BorderRadius get sheetBr => BorderRadius.circular(sheet);
  static BorderRadius get pillBr => BorderRadius.circular(pill);
}
