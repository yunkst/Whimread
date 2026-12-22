import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';

/// AppColors.lerp 字段完整性守护。
///
/// ThemeExtension 的 lerp 必须覆盖每一个颜色字段：漏掉一个，主题明暗过渡时
/// 该字段会直接从亮色跳到暗色（不渐变）甚至断色。Dart 无运行时反射可枚举
/// 字段，因此这里手工列出全部公开字段——新增颜色字段时必须同步更新本清单
/// 与 lerp 实现，两处漏任何一处本测试都会失败。
void main() {
  test('AppColors.lerp 覆盖全部字段', () {
    const AppColors light = AppColors.light;
    const AppColors dark = AppColors.dark;

    // 汇总字段清单：左侧期望值逐字段 Color.lerp，右侧拿 lerp 结果对比。
    // t=0.5 时若某字段未被 lerp 实现（沿用 a 侧），亮暗色差大的字段必然不等。
    final AppColors mixed = light.lerp(dark, 0.5);

    final Map<String, Color> expected = {
      'agentAccent': Color.lerp(light.agentAccent, dark.agentAccent, .5)!,
      'agentOnBrand': Color.lerp(light.agentOnBrand, dark.agentOnBrand, .5)!,
      'agentOnBrandMuted':
          Color.lerp(light.agentOnBrandMuted, dark.agentOnBrandMuted, .5)!,
      'success': Color.lerp(light.success, dark.success, .5)!,
      'error': Color.lerp(light.error, dark.error, .5)!,
      'warning': Color.lerp(light.warning, dark.warning, .5)!,
      'info': Color.lerp(light.info, dark.info, .5)!,
      'neutral': Color.lerp(light.neutral, dark.neutral, .5)!,
      'onSemantic': Color.lerp(light.onSemantic, dark.onSemantic, .5)!,
      'errorContainer':
          Color.lerp(light.errorContainer, dark.errorContainer, .5)!,
      'onErrorContainer':
          Color.lerp(light.onErrorContainer, dark.onErrorContainer, .5)!,
      'successContainer':
          Color.lerp(light.successContainer, dark.successContainer, .5)!,
      'onSuccessContainer':
          Color.lerp(light.onSuccessContainer, dark.onSuccessContainer, .5)!,
      'warningContainer':
          Color.lerp(light.warningContainer, dark.warningContainer, .5)!,
      'onWarningContainer':
          Color.lerp(light.onWarningContainer, dark.onWarningContainer, .5)!,
      'infoContainer': Color.lerp(light.infoContainer, dark.infoContainer, .5)!,
      'onInfoContainer':
          Color.lerp(light.onInfoContainer, dark.onInfoContainer, .5)!,
      'galleryOnDark':
          Color.lerp(light.galleryOnDark, dark.galleryOnDark, .5)!,
      'chatInputBackground':
          Color.lerp(light.chatInputBackground, dark.chatInputBackground, .5)!,
      'chatHintText': Color.lerp(light.chatHintText, dark.chatHintText, .5)!,
      'chatButtonPrimary':
          Color.lerp(light.chatButtonPrimary, dark.chatButtonPrimary, .5)!,
      'paper': Color.lerp(light.paper, dark.paper, .5)!,
      'ink': Color.lerp(light.ink, dark.ink, .5)!,
      'inkSoft': Color.lerp(light.inkSoft, dark.inkSoft, .5)!,
      'divider': Color.lerp(light.divider, dark.divider, .5)!,
      'avatarShadow':
          Color.lerp(light.avatarShadow, dark.avatarShadow, .5)!,
      // UI 2.0 三级面
      'bg': Color.lerp(light.bg, dark.bg, .5)!,
      'surface': Color.lerp(light.surface, dark.surface, .5)!,
      'surface2': Color.lerp(light.surface2, dark.surface2, .5)!,
      'surface3': Color.lerp(light.surface3, dark.surface3, .5)!,
      'ink2': Color.lerp(light.ink2, dark.ink2, .5)!,
      'ink3': Color.lerp(light.ink3, dark.ink3, .5)!,
      'line': Color.lerp(light.line, dark.line, .5)!,
      'line2': Color.lerp(light.line2, dark.line2, .5)!,
      'accent2': Color.lerp(light.accent2, dark.accent2, .5)!,
      'ok': Color.lerp(light.ok, dark.ok, .5)!,
    };

    final Map<String, Color> actual = {
      'agentAccent': mixed.agentAccent,
      'agentOnBrand': mixed.agentOnBrand,
      'agentOnBrandMuted': mixed.agentOnBrandMuted,
      'success': mixed.success,
      'error': mixed.error,
      'warning': mixed.warning,
      'info': mixed.info,
      'neutral': mixed.neutral,
      'onSemantic': mixed.onSemantic,
      'errorContainer': mixed.errorContainer,
      'onErrorContainer': mixed.onErrorContainer,
      'successContainer': mixed.successContainer,
      'onSuccessContainer': mixed.onSuccessContainer,
      'warningContainer': mixed.warningContainer,
      'onWarningContainer': mixed.onWarningContainer,
      'infoContainer': mixed.infoContainer,
      'onInfoContainer': mixed.onInfoContainer,
      'galleryOnDark': mixed.galleryOnDark,
      'chatInputBackground': mixed.chatInputBackground,
      'chatHintText': mixed.chatHintText,
      'chatButtonPrimary': mixed.chatButtonPrimary,
      'paper': mixed.paper,
      'ink': mixed.ink,
      'inkSoft': mixed.inkSoft,
      'divider': mixed.divider,
      'avatarShadow': mixed.avatarShadow,
      'bg': mixed.bg,
      'surface': mixed.surface,
      'surface2': mixed.surface2,
      'surface3': mixed.surface3,
      'ink2': mixed.ink2,
      'ink3': mixed.ink3,
      'line': mixed.line,
      'line2': mixed.line2,
      'accent2': mixed.accent2,
      'ok': mixed.ok,
    };

    // 两份清单字段数必须一致：测试自身漏列与实现漏 lerp 同样视为失败。
    expect(actual.length, expected.length);

    final List<String> mismatches = <String>[
      for (final MapEntry<String, Color> e in expected.entries)
        if (actual[e.key] != e.value) e.key,
    ];
    expect(mismatches, isEmpty,
        reason: '以下字段未参与 lerp（亮暗过渡会断色）：$mismatches');
  });

  test('UI 2.0 三级面：页面底比卡片深一档（两个主题都成立）', () {
    // 设计稿 04：bg 压深一档，surface 浮在页面上。用亮度校验层级关系。
    double luminance(Color c) => c.computeLuminance();
    expect(luminance(AppColors.light.bg) < luminance(AppColors.light.surface),
        isTrue);
    expect(luminance(AppColors.dark.bg) < luminance(AppColors.dark.surface),
        isTrue);
    // line 比 line2 淡（发丝线 < 强描边 → alpha 更小）
    int alpha8(Color c) => (c.a * 255.0).round();
    expect(alpha8(AppColors.light.line) < alpha8(AppColors.light.line2), isTrue);
  });
}
