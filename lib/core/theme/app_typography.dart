/// 书馆美学 · 字体令牌
///
/// 字体不是随 APK 打包的（pubspec 无 assets 段）：Noto Serif SC / Noto Sans SC
/// 源码字体在 assets/fonts/ 供子集化发布，运行时由 AppResourceManager 下载
/// 清单里的子集并经 FontLoader 注册，跨平台衬线/无衬线质感稳定。
/// - 标题/书名/章名用 Noto Serif SC（书卷气）
/// - UI 正文用 Noto Sans SC
/// fallback 链保留，兜底极少数子集未覆盖的生僻字（人名/古字等）。
library;

import 'package:flutter/material.dart';

/// 字体族常量
class AppTypography {
  AppTypography._();

  /// 衬线 · Noto Serif SC · 用于书名/章名/书架标题（书卷气）
  static const String serif = 'NotoSerifSC';

  /// 衬线 fallback 链（跨平台系统宋体）
  static const List<String> serifFallback = [
    'Songti SC', // macOS / iOS
    'STSong',
    'SimSun', // Windows
    'Noto Serif CJK SC', // Android / Linux
    'Noto Serif SC',
    'Source Han Serif SC',
  ];

  /// 无衬线 · Noto Sans SC · UI 正文默认
  static const String sans = 'NotoSansSC';

  /// 无衬线 fallback 链
  static const List<String> sansFallback = [
    'PingFang SC', // macOS / iOS
    'Microsoft YaHei', // Windows
    'Noto Sans CJK SC', // Android / Linux
    'Noto Sans SC',
    'Source Han Sans SC',
  ];

  // ─── 预设 TextStyle（供书架等重写页面直接复用）──────────────────

  /// 书架顶部标题「我的书架」
  static const TextStyle shelfTitle = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 22,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.5,
  );

  /// 品牌英文副标题（斜体装饰）
  static const TextStyle brandSubtitle = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontStyle: FontStyle.italic,
    fontSize: 11,
    letterSpacing: 0.3,
  );

  /// 书名（封面下方 / 卡片标题）
  static const TextStyle novelTitle = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 14,
    fontWeight: FontWeight.w600,
  );

  /// 章节名（阅读器内）
  static const TextStyle chapterTitle = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.3,
  );

  /// 计数 / 元信息斜体（如「共 6 本」）
  static const TextStyle metaItalic = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontStyle: FontStyle.italic,
    fontSize: 12,
  );

  /// 阅读正文（阅读器段落）
  static const TextStyle bodyProse = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 17,
    height: 2.0,
    letterSpacing: 0.2,
  );

  /// 引导页大标题 · 衬线醒目款
  /// 用于 onboarding 各步骤的主标题，比 shelfTitle 更大、更有仪式感。
  static const TextStyle onboardingTitle = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 26,
    fontWeight: FontWeight.w700,
    height: 1.3,
    letterSpacing: 0.3,
  );

  // ─── UI 2.0 字阶（design/ui-redesign-v4.html · 04 设计系统）──────
  // 8 级中的 6 个静态级；第 7 级 reader 正文由用户排版参数动态构建
  // （见 reader_pagination / ParagraphMetrics），第 8 级 num 等宽数字
  // 直接用 tabular figures，不单独设预设。新页面统一从这里取样式；
  // 旧预设（上方 7 个）待各页迁移后废弃。

  /// 页面大标题「书架 / 找书 / 我的」
  static const TextStyle display = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 30,
    fontWeight: FontWeight.w600,
    height: 1.2,
  );

  /// 书名级标题（作品页 / 卡片主标题）
  static const TextStyle title = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 20,
    fontWeight: FontWeight.w600,
    height: 1.4,
  );

  /// 区块标题（卡片内 / 弹层标题）
  static const TextStyle head = TextStyle(
    fontFamily: serif,
    fontFamilyFallback: serifFallback,
    fontSize: 17,
    fontWeight: FontWeight.w600,
    height: 1.4,
  );

  /// 正文（列表副文本 / 说明段落）
  static const TextStyle body = TextStyle(
    fontFamily: sans,
    fontFamilyFallback: sansFallback,
    fontSize: 15,
    height: 1.5,
  );

  /// 行标签（「正在读 · 第 2 章」）
  static const TextStyle label = TextStyle(
    fontFamily: sans,
    fontFamilyFallback: sansFallback,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.4,
  );

  /// 脚注 / 输入提示
  static const TextStyle caption = TextStyle(
    fontFamily: sans,
    fontFamilyFallback: sansFallback,
    fontSize: 12,
    height: 1.35,
  );

  /// Material 3 字阶：UI 默认无衬线，标题使用品牌衬线。
  /// 页面应优先从 `Theme.of(context).textTheme` 取样式，避免各页重写字号。
  static TextTheme materialTextTheme(TextTheme base) {
    TextStyle ui(TextStyle style) => style.apply(
          fontFamily: sans,
          fontFamilyFallback: sansFallback,
        );
    TextStyle serifStyle(TextStyle style) =>
        style.copyWith(fontWeight: FontWeight.w600).apply(
              fontFamily: serif,
              fontFamilyFallback: serifFallback,
            );

    return base.copyWith(
      displayLarge: serifStyle(base.displayLarge!),
      displayMedium: serifStyle(base.displayMedium!),
      displaySmall: serifStyle(base.displaySmall!),
      headlineLarge: serifStyle(base.headlineLarge!),
      headlineMedium: serifStyle(base.headlineMedium!),
      headlineSmall: serifStyle(base.headlineSmall!),
      titleLarge: serifStyle(base.titleLarge!),
      titleMedium: ui(base.titleMedium!),
      titleSmall: ui(base.titleSmall!),
      bodyLarge: ui(base.bodyLarge!),
      bodyMedium: ui(base.bodyMedium!),
      bodySmall: ui(base.bodySmall!),
      labelLarge: ui(base.labelLarge!),
      labelMedium: ui(base.labelMedium!),
      labelSmall: ui(base.labelSmall!),
    );
  }
}
