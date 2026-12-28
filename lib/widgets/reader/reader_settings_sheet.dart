/// 阅读设置面板（UI 2.0「Aa 面板」，design/ui-redesign-v4.html · 05）
///
/// 三页签 字体 / 版式 / 翻页；即改即见（无确定按钮，每步回调生效）。
/// 所有阅读器与设置页共用同一份全局偏好，副标题固定展示全局作用域。
/// 配色是 UI 表面，跟随 App 主题（context.appColors），与阅读背景独立。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/constants/app_radius.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/reader_palette.dart';
import '../../utils/haptic_feedback.dart';
import '../../models/reader_display_settings.dart';
import '../common/wh_button.dart';

part 'reader_settings_controls.dart';

/// 弹出 Aa 面板
Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required ReaderDisplaySettings settings,
  required FutureOr<void> Function(ReaderDisplaySettings) onChanged,
  required Future<ReaderDisplaySettings> Function() onReset,
  // 滚动模式独有（旧三项的其余两项；翻页页签在滚动模式下展示）
  double scrollSpeed = 1.0,
  FutureOr<void> Function(double)? onScrollSpeedChanged,
  double textBrightness = 1.0,
  FutureOr<void> Function(double)? onTextBrightnessChanged,
  // 点击左右区域翻页（持久化于 ReaderPreferences.display.tapToTurnPages）
  bool tapToTurnPages = true,
  FutureOr<void> Function(bool)? onTapToTurnPagesChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (sheetContext) {
      final AppColors c = sheetContext.appColors;
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.82,
          ),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadius.sheet)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 4),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.line2,
                    borderRadius: AppRadius.pillBr,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('阅读设置',
                              style: AppTypography.head.copyWith(color: c.ink)),
                          const SizedBox(height: 2),
                          Text(
                            '全局设置 · 所有书籍统一',
                            style:
                                AppTypography.caption.copyWith(color: c.ink3),
                          ),
                        ],
                      ),
                    ),
                    Tooltip(
                      message: '关闭阅读设置',
                      child: Material(
                        color: c.surface2,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => Navigator.of(sheetContext).maybePop(),
                          child: SizedBox(
                            width: 30,
                            height: 30,
                            child: Icon(Icons.close_rounded,
                                size: 16, color: c.ink2),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ReaderSettingsPanel(
                  settings: settings,
                  onChanged: onChanged,
                  onReset: onReset,
                  scrollSpeed: scrollSpeed,
                  onScrollSpeedChanged: onScrollSpeedChanged,
                  textBrightness: textBrightness,
                  onTextBrightnessChanged: onTextBrightnessChanged,
                  tapToTurnPages: tapToTurnPages,
                  onTapToTurnPagesChanged: onTapToTurnPagesChanged,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Aa 面板内容（也供「我的 · 阅读设置」默认设置页复用）
class ReaderSettingsPanel extends StatefulWidget {
  final ReaderDisplaySettings settings;
  final FutureOr<void> Function(ReaderDisplaySettings) onChanged;

  /// 恢复默认：执行外部重置后返回生效的默认设置，面板即时跟随。
  final Future<ReaderDisplaySettings> Function() onReset;
  final double scrollSpeed;
  final FutureOr<void> Function(double)? onScrollSpeedChanged;
  final double textBrightness;
  final FutureOr<void> Function(double)? onTextBrightnessChanged;

  /// 兼容外部显式传入；默认取 [settings.tapToTurnPages]。
  final bool tapToTurnPages;
  final FutureOr<void> Function(bool)? onTapToTurnPagesChanged;

  const ReaderSettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.onReset,
    this.scrollSpeed = 1.0,
    this.onScrollSpeedChanged,
    this.textBrightness = 1.0,
    this.onTextBrightnessChanged,
    this.tapToTurnPages = true,
    this.onTapToTurnPagesChanged,
  });

  @override
  State<ReaderSettingsPanel> createState() => _ReaderSettingsPanelState();
}

class _ReaderSettingsPanelState extends State<ReaderSettingsPanel> {
  int _tab = 0; // 0 字体 / 1 版式 / 2 翻页

  // 自治镜像：modal sheet 打开期间父层（阅读器）不会重建，widget.settings
  // 是打开时的快照——渲染若直读 widget，点击后的数值/选中态将一直 stale
  //（UI 2.0 验收缺陷）。所有变更先落本地再回调，didUpdateWidget 时跟随外部。
  late ReaderDisplaySettings _settings;
  late double _scrollSpeed;
  late double _textBrightness;

  /// 点击左右区域翻页开关；外部显式传入时优先，否则跟随 settings。
  late bool _tapToTurnPages;

  @override
  void initState() {
    super.initState();
    _settings = widget.settings;
    _scrollSpeed = widget.scrollSpeed;
    _textBrightness = widget.textBrightness;
    _tapToTurnPages = widget.tapToTurnPages && widget.settings.tapToTurnPages;
  }

  @override
  void didUpdateWidget(ReaderSettingsPanel old) {
    super.didUpdateWidget(old);
    // 外部显式变化（受控驱动）才跟随，避免把本地已生效的值回退
    if (widget.settings.layoutKey != old.settings.layoutKey ||
        widget.settings != old.settings && widget.settings != _settings) {
      _settings = widget.settings;
    }
    if (widget.scrollSpeed != old.scrollSpeed) {
      _scrollSpeed = widget.scrollSpeed;
    }
    if (widget.textBrightness != old.textBrightness) {
      _textBrightness = widget.textBrightness;
    }
    if (widget.tapToTurnPages != old.tapToTurnPages ||
        widget.settings.tapToTurnPages != old.settings.tapToTurnPages) {
      _tapToTurnPages = widget.tapToTurnPages && widget.settings.tapToTurnPages;
    }
  }

  ReaderDisplaySettings get _s => _settings;

  Future<void> _runSave(
    FutureOr<void> Function() action,
    String failureMessage,
  ) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$failureMessage: $e')),
      );
    }
  }

  Future<void> _patch(
      ReaderDisplaySettings Function(ReaderDisplaySettings) f) async {
    final ReaderDisplaySettings next = f(_settings).sanitized();
    setState(() {
      _settings = next;
      _tapToTurnPages = next.tapToTurnPages;
    });
    await _runSave(
      () => widget.onChanged(next),
      '保存阅读设置失败',
    );
  }

  Future<void> _setTapToTurnPages(bool v) async {
    setState(() => _tapToTurnPages = v);
    final callback = widget.onTapToTurnPagesChanged;
    if (callback != null) {
      await _runSave(() => callback(v), '保存翻页设置失败');
    }
    if (!mounted) return;
    await _patch((s) => s.copyWith(tapToTurnPages: v));
  }

  Future<void> _setScrollSpeed(double v) async {
    setState(() => _scrollSpeed = v);
    final callback = widget.onScrollSpeedChanged;
    if (callback != null) {
      await _runSave(() => callback(v), '保存滚动速度失败');
    }
  }

  Future<void> _setTextBrightness(double v) async {
    setState(() => _textBrightness = v);
    final callback = widget.onTextBrightnessChanged;
    if (callback != null) {
      await _runSave(() => callback(v), '保存文字亮度失败');
    }
  }

  Future<void> _runReset() async {
    try {
      final ReaderDisplaySettings s = await widget.onReset();
      if (mounted) setState(() => _settings = s);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('恢复默认设置失败: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors c = context.appColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 页签
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            children: [
              for (final (int i, String name) in const [
                (0, '字体'),
                (1, '版式'),
                (2, '翻页')
              ])
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _tab = i),
                    child: Container(
                      height: 34,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _tab == i ? c.ink : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Text(name,
                          style: AppTypography.label.copyWith(
                              fontSize: 12.5,
                              color: _tab == i ? c.surface : c.ink2)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.lg),
            child: switch (_tab) {
              0 => _buildFontTab(c),
              1 => _buildLayoutTab(c),
              _ => _buildFlipTab(c),
            },
          ),
        ),
        // 底部动作
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.lg),
          child: WhButton(
            label: '恢复默认',
            variant: WhButtonVariant.ghost,
            height: 40,
            onPressed: _runReset,
          ),
        ),
      ],
    );
  }

  // ─── 字体页 ───────────────────────────────────────────────────

  Widget _buildFontTab(AppColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label('字号', detail: _s.fontSize.round().toString(), c: c),
        Row(
          children: [
            _RoundBtn(
              glyph: 'A−',
              ink: c.ink,
              line2: c.line2,
              onTap: () => _patch((s) =>
                  s.copyWith(fontSize: (s.fontSize - 1).clamp(12.0, 30.0))),
            ),
            Expanded(
              child: Center(
                child: Text('${_s.fontSize.round()}',
                    style: AppTypography.head.copyWith(
                        fontSize: 20,
                        color: c.ink,
                        fontFeatures: const [FontFeature.tabularFigures()])),
              ),
            ),
            _RoundBtn(
              glyph: 'A＋',
              ink: c.ink,
              line2: c.line2,
              onTap: () => _patch((s) =>
                  s.copyWith(fontSize: (s.fontSize + 1).clamp(12.0, 30.0))),
            ),
          ],
        ),
        _label('字体', c: c),
        Row(
          children: [
            for (final ReaderFontFamily family in ReaderFontFamily.values)
              Expanded(
                child: _PillOption(
                  label: family.displayName,
                  glyph: '永',
                  glyphFamily: family.family,
                  selected: _s.fontFamily == family,
                  c: c,
                  onTap: () => _patch((s) => s.copyWith(fontFamily: family)),
                ),
              ),
          ],
        ),
        _label('行距', c: c),
        _SegRow<double>(
          options: const [
            (1.6, '紧凑', '1.60'),
            (1.85, '标准', '1.85'),
            (2.2, '宽松', '2.20'),
          ],
          current: _s.lineHeight,
          c: c,
          onSelected: (v) => _patch((s) => s.copyWith(lineHeight: v)),
        ),
        _label('字距', c: c),
        _SegRow<double>(
          options: const [
            (0.0, '紧', null),
            (0.02, '标准', '0.02'),
            (0.06, '宽', '0.06'),
          ],
          current: _s.letterSpacingEm,
          c: c,
          onSelected: (v) => _patch((s) => s.copyWith(letterSpacingEm: v)),
        ),
        const SizedBox(height: AppSpacing.xs),
        _SwitchRow(
          title: '加粗',
          sub: '笔画更重，适合远距离阅读',
          value: _s.bold,
          c: c,
          onChanged: (v) => _patch((s) => s.copyWith(bold: v)),
        ),
      ],
    );
  }

  // ─── 版式页 ───────────────────────────────────────────────────

  Widget _buildLayoutTab(AppColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label('背景', c: c),
        Row(
          children: [
            for (final ReaderBackground bg in ReaderBackground.values)
              Expanded(
                child: GestureDetector(
                  onTap: () => _patch((s) => s.copyWith(background: bg)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      children: [
                        Container(
                          height: 46,
                          decoration: BoxDecoration(
                            color: bg.bgColor,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            border: Border.all(
                              color: _s.background == bg
                                  ? bg.inkColor.withValues(alpha: 0.7)
                                  : bg.lineColor,
                              width: _s.background == bg ? 1.5 : 1,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text('灯',
                              style: TextStyle(
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 15,
                                  color: bg.inkColor)),
                        ),
                        const SizedBox(height: 4),
                        Text(bg.displayName,
                            style: TextStyle(
                                fontSize: 10,
                                color: _s.background == bg ? c.ink : c.ink3)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        _label('页边距', c: c),
        _SegRow<double>(
          options: const [
            (16.0, '窄', null),
            (24.0, '标准', null),
            (34.0, '宽', null),
          ],
          current: _s.pageMargin,
          c: c,
          onSelected: (v) => _patch((s) => s.copyWith(pageMargin: v)),
        ),
        _label('对齐', c: c),
        _SegRow<ReaderTextAlign>(
          options: const [
            (ReaderTextAlign.justify, '两端对齐', null),
            (ReaderTextAlign.left, '左对齐', null),
          ],
          current: _s.align,
          c: c,
          onSelected: (v) => _patch((s) => s.copyWith(align: v)),
        ),
        const SizedBox(height: AppSpacing.xs),
        _SwitchRow(
          title: '首行缩进',
          sub: '每段开头空两格',
          value: _s.indent,
          c: c,
          onChanged: (v) => _patch((s) => s.copyWith(indent: v)),
        ),
      ],
    );
  }

  // ─── 翻页页 ───────────────────────────────────────────────────

  Widget _buildFlipTab(AppColors c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label('阅读方式', c: c),
        Row(
          children: [
            for (final ReaderContentMode mode in ReaderContentMode.values)
              Expanded(
                child: _PillOption(
                  label: mode == ReaderContentMode.scroll ? '滚动' : '分页',
                  selected: _s.contentMode == mode,
                  c: c,
                  onTap: () => _patch((s) => s.copyWith(contentMode: mode)),
                ),
              ),
          ],
        ),
        if (_s.contentMode == ReaderContentMode.paged) ...[
          _label('翻页动画', c: c),
          Row(
            children: [
              for (final ReaderPageTurnAnimation animation
                  in ReaderPageTurnAnimation.values)
                Expanded(
                  child: _PillOption(
                    label: animation.displayName,
                    selected: _s.pageTurnAnimation == animation,
                    c: c,
                    onTap: () =>
                        _patch((s) => s.copyWith(pageTurnAnimation: animation)),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '仿真翻页需要原生着色器，将在后续版本提供',
              style: AppTypography.caption.copyWith(color: c.ink3),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          _label('点击翻页区', c: c),
          // 图示与 ReaderPageView 真实热区一致：水平三等分，
          // 左 1/3 上一页 / 中 1/3 呼出菜单 / 右 1/3 下一页。
          Row(
            children: [
              for (final (String key, String zone) in const [
                ('prev', '上一页（左 1/3）'),
                ('menu', '呼出菜单（中 1/3）'),
                ('next', '下一页（右 1/3）'),
              ])
                Expanded(
                  key: ValueKey('reader_tap_zone_$key'),
                  child: Container(
                    height: 52,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.surface2.withValues(alpha: 0.5),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(color: c.line2),
                    ),
                    child: Text(zone,
                        textAlign: TextAlign.center,
                        style: AppTypography.caption
                            .copyWith(color: c.ink2, height: 1.25)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          _SwitchRow(
            title: '点击左右区域翻页',
            sub: '关闭后点击任意位置只呼出菜单，滑动翻页仍可用',
            value: _tapToTurnPages,
            c: c,
            onChanged: _setTapToTurnPages,
          ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '滚动模式：延续上下滚动，自动滚动按钮在此模式下可用',
              style: AppTypography.caption.copyWith(color: c.ink3),
            ),
          ),
          _label('滚动速度', detail: _scrollSpeedLabel(_scrollSpeed), c: c),
          Slider(
            value: _scrollSpeed.clamp(0.1, 5.0),
            min: 0.1,
            max: 5.0,
            divisions: 49,
            activeColor: c.accent2,
            onChanged: _setScrollSpeed,
          ),
          _label('文字亮度', detail: '${(_textBrightness * 100).round()}%', c: c),
          Slider(
            value: _textBrightness.clamp(0.0, 1.0),
            min: 0.0,
            max: 1.0,
            divisions: 100,
            activeColor: c.accent2,
            onChanged: _setTextBrightness,
          ),
        ],
      ],
    );
  }

  String _scrollSpeedLabel(double v) {
    if (v < 0.75) return '很慢';
    if (v < 1.5) return '适中';
    if (v < 3) return '较快';
    return '很快';
  }

  // ─── 小部件 ───────────────────────────────────────────────────

  Widget _label(String text, {String? detail, required AppColors c}) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md, bottom: AppSpacing.sm),
      child: Row(
        children: [
          Text(text,
              style: AppTypography.label.copyWith(fontSize: 12, color: c.ink3)),
          if (detail != null) ...[
            const Spacer(),
            Text(detail,
                style: AppTypography.caption.copyWith(
                    color: c.ink2,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ],
        ],
      ),
    );
  }
}
