import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../core/theme/gender_palette.dart';
import '../../models/character.dart';
import '../../screens/media_preview_screen.dart';
import 'avatar_media.dart';

/// 人物卡详情页的资料区：头像、标题/别名、性格/背景信息卡、
/// 外貌与 AI 生图提示词。
class CharacterProfileSection extends StatelessWidget {
  final Character character;

  const CharacterProfileSection({
    super.key,
    required this.character,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHero(context, colors),
        const SizedBox(height: 16),
        _buildTitleBlock(context),
        const SizedBox(height: 20),
        _buildInfoCard(
            context, '性格', Icons.psychology_outlined, character.personality),
        const SizedBox(height: 12),
        _buildAppearanceCard(context),
        const SizedBox(height: 12),
        _buildInfoCard(context, '背景', Icons.history_edu_outlined,
            character.backgroundStory),
        const SizedBox(height: 12),
        _buildAiPromptsCard(context),
      ],
    );
  }

  // ─── 头部 ───────────────────────────────────────────────────

  Widget _buildHero(BuildContext context, AppColors colors) {
    final mediaId = character.avatarMediaId;
    final genderColor = GenderPalette.of(character.gender);
    final hasMedia = mediaId != null && mediaId.isNotEmpty;
    return Center(
      child: Container(
        width: 180,
        height: 240,
        decoration: BoxDecoration(
          color: genderColor.withValues(alpha: 0.18),
          borderRadius: BorderRadius.circular(16),
          border:
              Border.all(color: genderColor.withValues(alpha: 0.5), width: 2),
        ),
        child: Semantics(
          image: hasMedia,
          button: hasMedia,
          label: hasMedia
              ? '${character.name}的头像，点击查看大图'
              : '${character.name}的头像占位',
          onTap:
              hasMedia ? () => MediaPreviewScreen.open(context, mediaId) : null,
          excludeSemantics: hasMedia,
          child: AvatarMedia(
            mediaId: mediaId,
            name: character.name,
            genderColor: genderColor,
            borderRadius: 14,
            fontSize: 72,
            onTap: hasMedia
                ? () => MediaPreviewScreen.open(context, mediaId)
                : null,
          ),
        ),
      ),
    );
  }

  Widget _buildTitleBlock(BuildContext context) {
    final c = character;
    final subtitleParts = <String>[
      if (c.gender != null && c.gender!.isNotEmpty) c.gender!,
      if (c.age != null) '${c.age}岁',
      if (c.occupation != null && c.occupation!.isNotEmpty) c.occupation!,
    ];

    return Column(
      children: [
        Text(
          c.name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.chapterTitle.copyWith(
            fontSize: 22,
            color: context.appColors.ink,
          ),
        ),
        if (subtitleParts.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            subtitleParts.join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppTypography.metaItalic.copyWith(
              color: context.appColors.inkSoft,
            ),
          ),
        ],
        if (c.aliases != null && c.aliases!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: c.aliases!
                .map((a) => Chip(
                      label: Text(a),
                      padding: EdgeInsets.zero,
                      labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                      visualDensity: VisualDensity.compact,
                    ))
                .toList(),
          ),
        ],
      ],
    );
  }

  // ─── 分区卡片 ───────────────────────────────────────────────

  Widget _buildInfoCard(
      BuildContext context, String title, IconData icon, String? content) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: context.appColors.agentAccent),
                const SizedBox(width: 6),
                Text(
                  title,
                  style: AppTypography.novelTitle.copyWith(
                    fontSize: 15,
                    color: context.appColors.ink,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              (content == null || content.isEmpty) ? '—' : content,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                  fontSize: 14, height: 1.6, color: context.appColors.ink),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppearanceCard(BuildContext context) {
    final c = character;
    final rows = <_AppearanceRow>[
      _AppearanceRow('外貌特征', c.appearanceFeatures),
      _AppearanceRow('身材体型', c.bodyType),
      _AppearanceRow('穿衣风格', c.clothingStyle),
    ];
    final hasAny = rows.any((r) => r.value != null && r.value!.isNotEmpty);

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.face_retouching_natural_outlined,
                    size: 18, color: context.appColors.agentAccent),
                const SizedBox(width: 6),
                Text(
                  '外貌',
                  style: AppTypography.novelTitle.copyWith(
                    fontSize: 15,
                    color: context.appColors.ink,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (!hasAny)
              Text('—',
                  style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                      fontSize: 14, height: 1.6, color: context.appColors.ink))
            else
              ...rows.map((r) => _appearanceRow(context, r)),
          ],
        ),
      ),
    );
  }

  Widget _appearanceRow(BuildContext context, _AppearanceRow r) {
    final empty = r.value == null || r.value!.isEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(
              r.label,
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              ),
            ),
          ),
          Expanded(
            child: Text(
              empty ? '—' : r.value!,
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                  fontSize: 14, height: 1.6, color: context.appColors.ink),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiPromptsCard(BuildContext context) {
    final c = character;
    final hasFace = c.facePrompts != null && c.facePrompts!.isNotEmpty;
    final hasBody = c.bodyPrompts != null && c.bodyPrompts!.isNotEmpty;
    if (!hasFace && !hasBody) return const SizedBox.shrink();

    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome,
                    size: 18, color: context.appColors.info),
                const SizedBox(width: 6),
                Expanded(
                  child: Text('AI 生图提示词',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.novelTitle.copyWith(
                        fontSize: 15,
                        color: context.appColors.ink,
                      )),
                ),
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    'Beta',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3,
                      color: Theme.of(context).colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (hasFace) _promptLine(context, '面部', c.facePrompts),
            if (hasFace && hasBody) const SizedBox(height: 6),
            if (hasBody) _promptLine(context, '身材', c.bodyPrompts),
          ],
        ),
      ),
    );
  }

  Widget _promptLine(BuildContext context, String label, String? value) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 48,
          child: Text(label,
              style: AppTypography.metaItalic.copyWith(
                color: context.appColors.inkSoft,
              )),
        ),
        Expanded(
          child: Text(value ?? '',
              style: Theme.of(context).textTheme.bodyMedium!.copyWith(
                  fontSize: 14, height: 1.6, color: context.appColors.ink)),
        ),
      ],
    );
  }
}

class _AppearanceRow {
  final String label;
  final String? value;
  const _AppearanceRow(this.label, this.value);
}
