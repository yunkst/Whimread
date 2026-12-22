/// 应用自定义颜色主题扩展
///
/// 通过 [ThemeData.extensions] 注入到主题中，提供品牌色、语义色等
/// Material 3 [ColorScheme] 之外的扩展颜色。
///
/// 使用方式：
/// ```dart
/// final colors = context.appColors; // BuildContext 扩展
/// Container(color: colors.agentAccent);
/// ```
library;

import 'package:flutter/material.dart';

/// 书馆美学种子色（琥珀）：暗夜书馆 / 晨读书馆 共用基调。
/// ThemeState 默认值与 main() 兜底主题必须引用同一常量，避免启动闪色差。
const Color kBrandSeedColor = Color(0xFFB8843A);

/// 应用自定义颜色主题扩展
@immutable
class AppColors extends ThemeExtension<AppColors> {
  // ─── Agent 品牌色 ────────────────────────────────────────────
  /// Agent 主强调色（琥珀）。浮动按钮渐变收尾借用 [chatButtonPrimary]，
  /// 不再单独定义渐变起止色。
  final Color agentAccent;

  /// Agent 头部主文字/图标色
  final Color agentOnBrand;

  /// Agent 头部次要图标色
  final Color agentOnBrandMuted;

  // ─── 语义色（Toast/状态）─────────────────────────────────────
  final Color success;
  final Color error;
  final Color warning;
  final Color info;
  final Color neutral;

  /// 语义色上的文字色
  final Color onSemantic;

  // ─── 语义容器色（卡片背景/边框/次级文字）───────────────────────
  /// 错误容器背景（替代 Colors.red.shade50）
  final Color errorContainer;

  /// 错误容器上的文字/图标（替代 Colors.red.shade700）
  final Color onErrorContainer;

  /// 成功容器背景（替代 Colors.green.shade50）
  final Color successContainer;

  /// 成功容器上的文字/图标（替代 Colors.green.shade700）
  final Color onSuccessContainer;

  /// 警告容器背景（替代 Colors.orange.shade50）
  final Color warningContainer;

  /// 警告容器上的文字/图标（替代 Colors.orange.shade700）
  final Color onWarningContainer;

  /// 信息容器背景（替代 Colors.blue.shade50）
  final Color infoContainer;

  /// 信息容器上的文字/图标（替代 Colors.blue.shade700）
  final Color onInfoContainer;

  // ─── Gallery ──────────────────────────────────────────────────
  /// Gallery 深色背景上的纯白文字/图标
  final Color galleryOnDark;

  // ─── 聊天色系 ──────────────────────────────────────────────
  /// 聊天输入框背景米色（比 [paper] 深一档，视觉聚焦输入区）。
  /// chat 语义专属，阅读风体系无对应。
  final Color chatInputBackground;

  /// 聊天输入框 hint / 次要弱对比文字色。hint 该弱一点，不与 [inkSoft] 合并。
  /// chat 语义专属。
  final Color chatHintText;

  /// 聊天发送按钮主色 / 笔盒强调 / Agent 品牌渐变收尾
  final Color chatButtonPrimary;

  // ─── 阅读风语义色（纸感容器/墨字/分割线）──────────────────────
  /// 卡片纸张色（浅色暖白纸 / 深色炭纸）
  final Color paper;

  /// 主墨字色（标题/强文字 / 聊天主文字）
  final Color ink;

  /// 柔墨灰（正文/次要文字）
  final Color inkSoft;

  /// 分割线 / 边线
  final Color divider;

  // ─── 其他 ─────────────────────────────────────────────────────
  /// 头像/沉浸式半透明阴影（30% 黑）
  final Color avatarShadow;

  // ─── UI 2.0 三级面色（design/ui-redesign-v4.html · 04 设计系统）───
  /// 页面底色。比 [paper] 压深一档，让卡片浮在页面上（三级面：
  /// 卡片浮于页面、面板浮于卡片）。浅色 #F3EDE1 / 深色 #12100D。
  final Color bg;

  /// 卡片面。浅色 #FFFDF9 / 深色 #1B1814。
  final Color surface;

  /// 次级面（chip/内嵌块）。浅色 #F8F3EA / 深色 #23201A。
  final Color surface2;

  /// 输入框 / 强调面。浅色 #EEE6D6 / 深色 #2E2922。
  final Color surface3;

  /// 次文字（比 [inkSoft] 更中性的层级，取设计稿 ink-2）
  final Color ink2;

  /// 说明 / 占位文字（设计稿 ink-3）
  final Color ink3;

  /// 发丝线（正文分隔/卡片描边，墨色 10%）
  final Color line;

  /// 强描边（按钮描边/滑轨，墨色 22%）
  final Color line2;

  /// AI 填充色（琥珀，AI 专属：填充/标记）。文字/图标用 [agentAccent]。
  final Color accent2;

  /// 成功语义色（苔绿，替代部分 [success] 用途的新令牌；语义同 success）
  final Color ok;

  const AppColors({
    required this.agentAccent,
    required this.agentOnBrand,
    required this.agentOnBrandMuted,
    required this.success,
    required this.error,
    required this.warning,
    required this.info,
    required this.neutral,
    required this.onSemantic,
    required this.errorContainer,
    required this.onErrorContainer,
    required this.successContainer,
    required this.onSuccessContainer,
    required this.warningContainer,
    required this.onWarningContainer,
    required this.infoContainer,
    required this.onInfoContainer,
    required this.galleryOnDark,
    required this.chatInputBackground,
    required this.chatHintText,
    required this.chatButtonPrimary,
    required this.paper,
    required this.ink,
    required this.inkSoft,
    required this.divider,
    required this.avatarShadow,
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.ink2,
    required this.ink3,
    required this.line,
    required this.line2,
    required this.accent2,
    required this.ok,
  });

  /// 亮色主题配色 · 晨读书馆
  ///
  /// 暖白纸底 + 墨色字 + 琥珀强调，护眼且有书卷气。
  /// 业务色（关系图/性别/Agent 品牌）与暗色保持一致，不随主题变化。
  static const AppColors light = AppColors(
    // Agent 品牌色 · 琥珀系（与晨读书馆暖纸主题一致）。
    agentAccent: Color(0xFF8C5A1F),
    agentOnBrand: Colors.white,
    agentOnBrandMuted: Colors.white70,
    success: Color(0xFF5E7A3C),
    error: Color(0xFFB23A2E),
    warning: Color(0xFFB8732A),
    // info 比 neutral(debug 灰)深一档，保持日志 INFO/debug 区分；
    // 走暖中性灰系，不再用冷蓝。
    info: Color(0xFF4A4034),
    neutral: Color(0xFF6B5D48),
    onSemantic: Colors.white,
    // 容器色 · 米白纸感
    errorContainer: Color(0xFFF3DAD5),
    onErrorContainer: Color(0xFF5C1A12),
    successContainer: Color(0xFFE0E8CF),
    onSuccessContainer: Color(0xFF2A3A14),
    warningContainer: Color(0xFFF3E2C5),
    onWarningContainer: Color(0xFF4A2E08),
    infoContainer: Color(0xFFE8E0D0),
    onInfoContainer: Color(0xFF3A3024),
    galleryOnDark: Color(0xFFFFFFFF),
    // 聊天 · 暖纸色系
    chatInputBackground: Color(0xFFEBE3D2),
    chatHintText: Color(0xFF9C8A6E),
    chatButtonPrimary: Color(0xFFB8843A),
    // 阅读风语义色 · 晨读书馆
    paper: Color(0xFFFFFDF8),
    ink: Color(0xFF2B2620),
    inkSoft: Color(0xFF6B6358),
    divider: Color(0xFFE5DDCC),
    avatarShadow: Color(0x2A000000),
    // UI 2.0 三级面 · 晨读
    bg: Color(0xFFF3EDE1),
    surface: Color(0xFFFFFDF9),
    surface2: Color(0xFFF8F3EA),
    surface3: Color(0xFFEEE6D6),
    ink2: Color(0xFF5E5548),
    ink3: Color(0xFF8F8574),
    line: Color(0x1A322818),
    line2: Color(0x38322818),
    accent2: kBrandSeedColor,
    ok: Color(0xFF557A3E),
  );

  /// 暗色主题配色 · 暗夜书馆
  ///
  /// 深炭黑底 + 羊皮纸字 + 琥珀暖光，沉浸夜读。
  static const AppColors dark = AppColors(
    // Agent 品牌色 · 琥珀系（与暗夜书馆暖纸主题一致）。
    agentAccent: Color(0xFFB8843A),
    agentOnBrand: Colors.white,
    agentOnBrandMuted: Colors.white70,
    success: Color(0xFF7A9A55),
    error: Color(0xFFD9685A),
    warning: Color(0xFFE0A050),
    // info 比 neutral(debug 灰)亮一档，走暖中性灰系。
    info: Color(0xFFB0A282),
    neutral: Color(0xFF8A7C66),
    onSemantic: Color(0xFF1A1610),
    // 容器色 · 深炭低饱和
    errorContainer: Color(0xFF4A1A14),
    onErrorContainer: Color(0xFFF3DAD5),
    successContainer: Color(0xFF2A3A14),
    onSuccessContainer: Color(0xFFE0E8CF),
    warningContainer: Color(0xFF4A2E08),
    onWarningContainer: Color(0xFFF3E2C5),
    infoContainer: Color(0xFF342D22),
    onInfoContainer: Color(0xFFECE3D0),
    galleryOnDark: Color(0xFFFFFFFF),
    // 聊天 · 深炭羊皮纸系
    chatInputBackground: Color(0xFF241F16),
    chatHintText: Color(0xFF7A6B52),
    chatButtonPrimary: Color(0xFFD9A05B),
    // 阅读风语义色 · 暗夜书馆
    paper: Color(0xFF241F16),
    ink: Color(0xFFE8DCC4),
    inkSoft: Color(0xFFB5A482),
    divider: Color(0xFF3A3128),
    avatarShadow: Color(0x4D000000),
    // UI 2.0 三级面 · 夜读
    bg: Color(0xFF12100D),
    surface: Color(0xFF1B1814),
    surface2: Color(0xFF23201A),
    surface3: Color(0xFF2E2922),
    ink2: Color(0xFFB8AD9A),
    ink3: Color(0xFF7E7464),
    line: Color(0x1AFFF0D2),
    line2: Color(0x38FFF0D2),
    accent2: Color(0xFFD9A05B),
    ok: Color(0xFF8FB06A),
  );

  @override
  AppColors copyWith({
    Color? agentAccent,
    Color? agentOnBrand,
    Color? agentOnBrandMuted,
    Color? success,
    Color? error,
    Color? warning,
    Color? info,
    Color? neutral,
    Color? onSemantic,
    Color? errorContainer,
    Color? onErrorContainer,
    Color? successContainer,
    Color? onSuccessContainer,
    Color? warningContainer,
    Color? onWarningContainer,
    Color? infoContainer,
    Color? onInfoContainer,
    Color? galleryOnDark,
    Color? chatInputBackground,
    Color? chatHintText,
    Color? chatButtonPrimary,
    Color? paper,
    Color? ink,
    Color? inkSoft,
    Color? divider,
    Color? avatarShadow,
    Color? bg,
    Color? surface,
    Color? surface2,
    Color? surface3,
    Color? ink2,
    Color? ink3,
    Color? line,
    Color? line2,
    Color? accent2,
    Color? ok,
  }) {
    return AppColors(
      agentAccent: agentAccent ?? this.agentAccent,
      agentOnBrand: agentOnBrand ?? this.agentOnBrand,
      agentOnBrandMuted: agentOnBrandMuted ?? this.agentOnBrandMuted,
      success: success ?? this.success,
      error: error ?? this.error,
      warning: warning ?? this.warning,
      info: info ?? this.info,
      neutral: neutral ?? this.neutral,
      onSemantic: onSemantic ?? this.onSemantic,
      errorContainer: errorContainer ?? this.errorContainer,
      onErrorContainer: onErrorContainer ?? this.onErrorContainer,
      successContainer: successContainer ?? this.successContainer,
      onSuccessContainer: onSuccessContainer ?? this.onSuccessContainer,
      warningContainer: warningContainer ?? this.warningContainer,
      onWarningContainer: onWarningContainer ?? this.onWarningContainer,
      infoContainer: infoContainer ?? this.infoContainer,
      onInfoContainer: onInfoContainer ?? this.onInfoContainer,
      galleryOnDark: galleryOnDark ?? this.galleryOnDark,
      chatInputBackground: chatInputBackground ?? this.chatInputBackground,
      chatHintText: chatHintText ?? this.chatHintText,
      chatButtonPrimary: chatButtonPrimary ?? this.chatButtonPrimary,
      paper: paper ?? this.paper,
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      divider: divider ?? this.divider,
      avatarShadow: avatarShadow ?? this.avatarShadow,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      ink2: ink2 ?? this.ink2,
      ink3: ink3 ?? this.ink3,
      line: line ?? this.line,
      line2: line2 ?? this.line2,
      accent2: accent2 ?? this.accent2,
      ok: ok ?? this.ok,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      agentAccent: Color.lerp(agentAccent, other.agentAccent, t)!,
      agentOnBrand: Color.lerp(agentOnBrand, other.agentOnBrand, t)!,
      agentOnBrandMuted:
          Color.lerp(agentOnBrandMuted, other.agentOnBrandMuted, t)!,
      success: Color.lerp(success, other.success, t)!,
      error: Color.lerp(error, other.error, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      info: Color.lerp(info, other.info, t)!,
      neutral: Color.lerp(neutral, other.neutral, t)!,
      onSemantic: Color.lerp(onSemantic, other.onSemantic, t)!,
      errorContainer: Color.lerp(errorContainer, other.errorContainer, t)!,
      onErrorContainer:
          Color.lerp(onErrorContainer, other.onErrorContainer, t)!,
      successContainer:
          Color.lerp(successContainer, other.successContainer, t)!,
      onSuccessContainer:
          Color.lerp(onSuccessContainer, other.onSuccessContainer, t)!,
      warningContainer:
          Color.lerp(warningContainer, other.warningContainer, t)!,
      onWarningContainer:
          Color.lerp(onWarningContainer, other.onWarningContainer, t)!,
      infoContainer: Color.lerp(infoContainer, other.infoContainer, t)!,
      onInfoContainer: Color.lerp(onInfoContainer, other.onInfoContainer, t)!,
      galleryOnDark: Color.lerp(galleryOnDark, other.galleryOnDark, t)!,
      chatInputBackground:
          Color.lerp(chatInputBackground, other.chatInputBackground, t)!,
      chatHintText: Color.lerp(chatHintText, other.chatHintText, t)!,
      chatButtonPrimary:
          Color.lerp(chatButtonPrimary, other.chatButtonPrimary, t)!,
      paper: Color.lerp(paper, other.paper, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkSoft: Color.lerp(inkSoft, other.inkSoft, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      avatarShadow: Color.lerp(avatarShadow, other.avatarShadow, t)!,
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      ink2: Color.lerp(ink2, other.ink2, t)!,
      ink3: Color.lerp(ink3, other.ink3, t)!,
      line: Color.lerp(line, other.line, t)!,
      line2: Color.lerp(line2, other.line2, t)!,
      accent2: Color.lerp(accent2, other.accent2, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
    );
  }
}

/// 便捷访问 [AppColors] 的 [BuildContext] 扩展
///
/// 当 [ThemeData] 未注入 [AppColors] 时（如 loading 兜底分支），
/// 兜底返回 [AppColors.dark] 保持行为稳定。
extension AppColorsX on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.dark;
}
