part of 'reader_settings_sheet.dart';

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
