import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/theme_provider.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/core/theme/app_typography.dart';

double _contrast(Color a, Color b) {
  final luminances = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (luminances[1] + 0.05) / (luminances[0] + 0.05);
}

void main() {
  const state = ThemeState(themeMode: AppThemeMode.light);

  for (final brightness in Brightness.values) {
    test('${brightness.name} 主题注入字阶、组件主题与品牌扩展', () {
      final theme = brightness == Brightness.light
          ? state.getLightTheme()
          : state.getDarkTheme();
      final colors =
          brightness == Brightness.light ? AppColors.light : AppColors.dark;

      expect(theme.useMaterial3, isTrue);
      expect(theme.extension<AppColors>(), same(colors));
      expect(theme.textTheme.bodyMedium?.fontFamily, AppTypography.sans);
      expect(theme.textTheme.titleLarge?.fontFamily, AppTypography.serif);
      expect(theme.dialogTheme.backgroundColor, colors.surface);
      expect(theme.bottomSheetTheme.backgroundColor, colors.surface);
      expect(theme.navigationBarTheme.backgroundColor, colors.surface);
      expect(theme.chipTheme.selectedColor, colors.ink);
      expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
    });
  }

  test('浅色弱文字达到 WCAG AA 正文对比度', () {
    expect(_contrast(AppColors.light.ink3, AppColors.light.bg),
        greaterThanOrEqualTo(4.5));
    expect(_contrast(AppColors.light.ink3, AppColors.light.surface2),
        greaterThanOrEqualTo(4.5));
    expect(
        _contrast(
            AppColors.light.chatHintText, AppColors.light.chatInputBackground),
        greaterThanOrEqualTo(4.5));
  });
}
