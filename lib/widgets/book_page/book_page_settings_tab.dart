import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// 作品页「设定」页签。
class BookPageSettingsTab extends StatelessWidget {
  final VoidCallback onOpenOutline;
  final VoidCallback onOpenBackground;

  const BookPageSettingsTab({
    super.key,
    required this.onOpenOutline,
    required this.onOpenBackground,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
      children: [
        _settingEntry(
          icon: Icons.layers_rounded,
          title: '大纲',
          subtitle: '章节梗概与情节走向',
          c: c,
          onTap: onOpenOutline,
        ),
        const SizedBox(height: 12),
        _settingEntry(
          icon: Icons.sticky_note_2_outlined,
          title: '背景设定',
          subtitle: '地点、器物与事件',
          c: c,
          onTap: onOpenBackground,
        ),
      ],
    );
  }

  Widget _settingEntry({
    required IconData icon,
    required String title,
    required String subtitle,
    required AppColors c,
    required VoidCallback onTap,
  }) {
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.line),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 20, color: c.accent2),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.ink)),
                    Text(subtitle,
                        style: TextStyle(fontSize: 12, color: c.inkSoft)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: c.inkSoft),
            ],
          ),
        ),
      ),
    );
  }
}
