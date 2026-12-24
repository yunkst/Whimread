/// 阅读设置面板（UI 2.0「Aa 面板」，design/ui-redesign-v4.html · 05）
///
/// 三页签 字体 / 版式 / 翻页；即改即见（无确定按钮，每步回调生效）；
/// 按书记忆：副标题展示「仅这本书 / 默认设置」，底部 恢复默认 / 设为默认。
/// 配色是 UI 表面，跟随 App 主题（context.appColors），与阅读背景独立。
library;

import 'package:flutter/material.dart';

import '../../core/constants/app_radius.dart';
import '../../core/constants/app_spacing.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/reader_palette.dart';
import '../../utils/haptic_feedback.dart';
import '../../models/reader_display_settings.dart';
import '../common/wh_button.dart';

/// 弹出 Aa 面板
Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required ReaderDisplaySettings settings,
  required bool hasNovelOverride,
  required ValueChanged<ReaderDisplaySettings> onChanged,
  required Future<ReaderDisplaySettings> Function() onReset,
  required Future<ReaderDisplaySettings> Function() onSaveAsDefault,
  // 滚动模式独有（旧三项的其余两项；翻页页签在滚动模式下展示）
  double scrollSpeed = 1.0,
  ValueChanged<double>? onScrollSpeedChanged,
  double textBrightness = 1.0,
  ValueChanged<double>? onTextBrightnessChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    builder: (sheetContext) {
      final AppColors c = sheetContext.appColors;
      // 副标题自治：sheet 打开期间父层不重建，首次落覆盖（A+/换背景…）
      // 与 恢复默认/设为默认 后「仅这本书 / 默认设置」要即时切换。
      bool hasOverride = hasNovelOverride;
      return StatefulBuilder(builder: (sheetContext, setSheetState) {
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
                                style:
                                    AppTypography.head.copyWith(color: c.ink)),
                            const SizedBox(height: 2),
                            Text(
                              hasOverride ? '仅这本书 · 即改即生效' : '默认设置 · 新书沿用',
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
                    onChanged: (next) {
                      // 首次落 per-novel 覆盖 → 副标题即时切换
                      if (!hasOverride) setSheetState(() => hasOverride = true);
                      onChanged(next);
                    },
                    onReset: () async {
                      final ReaderDisplaySettings s = await onReset();
                      if (sheetContext.mounted) {
                        setSheetState(() => hasOverride = false);
                      }
                      return s;
                    },
                    onSaveAsDefault: () async {
                      final ReaderDisplaySettings s = await onSaveAsDefault();
                      if (sheetContext.mounted) {
                        setSheetState(() => hasOverride = false);
                      }
                      return s;
                    },
                    scrollSpeed: scrollSpeed,
                    onScrollSpeedChanged: onScrollSpeedChanged,
                    textBrightness: textBrightness,
                    onTextBrightnessChanged: onTextBrightnessChanged,
                  ),
                ),
              ],
            ),
          ),
        );
      });
    },
  );
}

/// Aa 面板内容（也供「我的 · 阅读设置」默认设置页复用）
class ReaderSettingsPanel extends StatefulWidget {
  final ReaderDisplaySettings settings;
  final ValueChanged<ReaderDisplaySettings> onChanged;

  /// 恢复默认：执行外部重置后返回生效的（默认）设置，面板即时跟随。
  final Future<ReaderDisplaySettings> Function() onReset;

  /// 设为默认：执行保存后返回生效设置（全局 = 当前值，覆盖已清）。
  final Future<ReaderDisplaySettings> Function() onSaveAsDefault;
  final double scrollSpeed;
  final ValueChanged<double>? onScrollSpeedChanged;
  final double textBrightness;
  final ValueChanged<double>? onTextBrightnessChanged;

  const ReaderSettingsPanel({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.onReset,
    required this.onSaveAsDefault,
    this.scrollSpeed = 1.0,
    this.onScrollSpeedChanged,
    this.textBrightness = 1.0,
    this.onTextBrightnessChanged,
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

  @override
  void initState() {
    super.initState();
    _settings = widget.settings;
    _scrollSpeed = widget.scrollSpeed;
    _textBrightness = widget.textBrightness;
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
  }

  ReaderDisplaySettings get _s => _settings;

  void _patch(ReaderDisplaySettings Function(ReaderDisplaySettings) f) {
    final ReaderDisplaySettings next = f(_settings).sanitized();
    setState(() => _settings = next);
    widget.onChanged(next);
  }

  void _setScrollSpeed(double v) {
    setState(() => _scrollSpeed = v);
    widget.onScrollSpeedChanged?.call(v);
  }

  void _setTextBrightness(double v) {
    setState(() => _textBrightness = v);
    widget.onTextBrightnessChanged?.call(v);
  }

  Future<void> _runReset() async {
    final ReaderDisplaySettings s = await widget.onReset();
    if (mounted) setState(() => _settings = s);
  }

  Future<void> _runSaveAsDefault() async {
    final ReaderDisplaySettings s = await widget.onSaveAsDefault();
    if (mounted) setState(() => _settings = s);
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
          child: Row(
            children: [
              Expanded(
                child: WhButton(
                  label: '恢复默认',
                  variant: WhButtonVariant.ghost,
                  height: 40,
                  onPressed: _runReset,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: WhButton(
                  label: '设为默认',
                  height: 40,
                  onPressed: _runSaveAsDefault,
                ),
              ),
            ],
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
        _label('翻页方式', c: c),
        Row(
          children: [
            for (final ReaderPageMode mode in ReaderPageMode.values)
              Expanded(
                child: _PillOption(
                  label: mode.displayName,
                  selected: _s.pageMode == mode,
                  c: c,
                  onTap: () => _patch((s) => s.copyWith(pageMode: mode)),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            _s.pageMode == ReaderPageMode.scroll
                ? '滚动模式：延续旧版上下滚动，自动滚动按钮在此模式下可用'
                : '仿真翻页需要原生着色器，将在后续版本提供',
            style: AppTypography.caption.copyWith(color: c.ink3),
          ),
        ),
        // 滚动模式独有：滚动速度 / 文字亮度（旧三项的其余两项）
        if (_s.pageMode == ReaderPageMode.scroll) ...[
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
        const SizedBox(height: AppSpacing.md),
        _label('点击翻页区', c: c),
        Row(
          children: [
            for (final String zone in const ['上一页', '呼出菜单', '下一页'])
              Expanded(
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
                      style: AppTypography.caption.copyWith(color: c.ink2)),
                ),
              ),
          ],
        ),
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

class _RoundBtn extends StatelessWidget {
  final String glyph;
  final Color ink;
  final Color line2;
  final VoidCallback onTap;

  const _RoundBtn({
    required this.glyph,
    required this.ink,
    required this.line2,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(side: BorderSide(width: 1)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: Text(glyph,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w600, color: ink)),
          ),
        ),
      ),
    );
  }
}

/// 胶囊单选项（字体 / 翻页方式）
class _PillOption extends StatelessWidget {
  final String label;
  final String? glyph;
  final String? glyphFamily;
  final bool selected;
  final AppColors c;
  final VoidCallback? onTap;

  const _PillOption({
    required this.label,
    this.glyph,
    this.glyphFamily,
    required this.selected,
    required this.c,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: selected ? c.ink : c.surface2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          side: BorderSide(color: selected ? c.ink : c.line2),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: SizedBox(
            height: 52,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (glyph != null)
                  Text(glyph!,
                      style: TextStyle(
                          fontFamily: glyphFamily,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: selected ? c.surface : c.ink)),
                Text(label,
                    style: TextStyle(
                        fontSize: 10,
                        color: selected
                            ? c.surface.withValues(alpha: 0.8)
                            : c.ink.withValues(alpha: 0.65))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 分段选择（行距 / 字距 / 边距 / 对齐）
class _SegRow<T> extends StatelessWidget {
  final List<(T, String, String?)> options;
  final T? current;
  final AppColors c;
  final ValueChanged<T>? onSelected;

  const _SegRow({
    required this.options,
    required this.current,
    required this.c,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final (T value, String name, String? sub) in options)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Material(
                color: value == current ? c.ink : c.surface2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  side: BorderSide(color: value == current ? c.ink : c.line2),
                ),
                child: InkWell(
                  onTap: onSelected == null ? null : () => onSelected!(value),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: SizedBox(
                    height: 44,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(name,
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: value == current
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: value == current ? c.surface : c.ink)),
                        if (sub != null)
                          Text(sub,
                              style: TextStyle(
                                  fontSize: 9.5,
                                  color: value == current
                                      ? c.surface.withValues(alpha: 0.7)
                                      : c.ink.withValues(alpha: 0.55))),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 开关行（加粗 / 首行缩进）
class _SwitchRow extends StatelessWidget {
  final String title;
  final String sub;
  final bool value;
  final AppColors c;
  final ValueChanged<bool> onChanged;

  const _SwitchRow({
    required this.title,
    required this.sub,
    required this.value,
    required this.c,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: c.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: AppTypography.body
                        .copyWith(fontSize: 13.5, color: c.ink)),
                const SizedBox(height: 1),
                Text(sub, style: AppTypography.caption.copyWith(color: c.ink2)),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: (next) {
              triggerHapticTap();
              onChanged(next);
            },
            activeThumbColor: c.ink,
          ),
        ],
      ),
    );
  }
}
