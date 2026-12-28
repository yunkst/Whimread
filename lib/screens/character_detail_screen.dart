import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/character_providers.dart';
import '../core/providers/database_providers.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../models/character.dart';
import '../models/novel.dart';
import '../services/logger_service.dart';
import '../utils/error_helper.dart';
import '../utils/toast_utils.dart';
import '../widgets/character/character_gallery_section.dart';
import '../widgets/character/character_profile_section.dart';
import '../widgets/common/confirm_dialog.dart';
import 'character_edit_screen.dart';
import 'character_revision_history_screen.dart';

/// 人物卡详情页
///
/// 展示单个角色的全部字段（分区卡片），支持 AppBar 编辑 / 删除。
/// 编辑返回后会重新读取最新角色数据；删除成功后返回列表。
/// 图集区块 watch [characterGalleryProvider]，Agent 生成入集后实时刷新。
class CharacterDetailScreen extends ConsumerStatefulWidget {
  final Character character;
  final Novel novel;

  const CharacterDetailScreen({
    required this.character,
    required this.novel,
    super.key,
  });

  @override
  ConsumerState<CharacterDetailScreen> createState() =>
      _CharacterDetailScreenState();
}

class _CharacterDetailScreenState extends ConsumerState<CharacterDetailScreen> {
  late Character _character;

  @override
  void initState() {
    super.initState();
    _character = widget.character;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _character.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.chapterTitle.copyWith(fontSize: 18),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: '版本历史',
            onPressed: () async {
              final id = _character.id;
              if (id == null) return;
              final changed =
                  await Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CharacterRevisionHistoryScreen(characterId: id),
              ));
              if (changed == true && mounted) {
                await _reloadCharacter();
              }
            },
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: '编辑',
            onPressed: _onEdit,
          ),
          IconButton(
            icon: Icon(Icons.delete_outline, color: colors.error),
            tooltip: '删除',
            onPressed: _onDelete,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CharacterProfileSection(character: _character),
            const SizedBox(height: 12),
            if (_character.id != null)
              CharacterGallerySection(
                character: _character,
                novelUrl: widget.novel.url,
                onAvatarMediaIdUpdated: (mediaId) {
                  setState(() => _character = _character.copyWith(
                        avatarMediaId: mediaId,
                      ));
                },
              ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  // ─── 编辑 / 删除 ────────────────────────────────────────────

  Future<void> _onEdit() async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CharacterEditScreen(
          novel: widget.novel,
          existing: _character,
        ),
      ),
    );
    if (changed == true && mounted) {
      ref.invalidate(characterListProvider(widget.novel.url));
      // 重新读取最新数据
      try {
        final repo = ref.read(characterRepositoryProvider);
        final latest = _character.id == null
            ? null
            : await repo.getCharacter(_character.id!);
        if (latest != null && mounted) {
          setState(() => _character = latest);
        } else if (mounted) {
          // 角色已被删除（在编辑页里删了？不会发生），回退
          Navigator.pop(context, true);
        }
      } catch (_) {
        // 静默：列表刷新由返回值触发
      }
    }
  }

  Future<void> _reloadCharacter() async {
    final id = _character.id;
    if (id == null) return;
    try {
      final latest =
          await ref.read(characterRepositoryProvider).getCharacter(id);
      if (latest != null && mounted) {
        ref.invalidate(characterListProvider(widget.novel.url));
        setState(() => _character = latest);
      }
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '刷新人物卡失败: $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.character,
        tags: ['character', 'reload', 'failed'],
      );
    }
  }

  Future<void> _onDelete() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: '删除人物卡',
      message: '确定要删除「${_character.name}」吗？此操作不可撤销。',
      confirmText: '删除',
      isDangerous: true,
    );
    if (confirmed != true || !mounted) return;

    final id = _character.id;
    if (id == null) {
      ToastUtils.showError('角色尚未保存，无法删除', context: context);
      return;
    }
    try {
      final repo = ref.read(characterRepositoryProvider);
      await repo.deleteCharacter(id);
      ref.invalidate(characterListProvider(widget.novel.url));
      if (!mounted) return;
      ToastUtils.showSuccess('已删除', context: context);
      Navigator.pop(context, true);
    } catch (e, stackTrace) {
      if (!mounted) return;
      ErrorHelper.showErrorWithLog(
        context,
        '删除人物卡失败',
        error: e,
        stackTrace: stackTrace,
        category: LogCategory.character,
        tags: ['character', 'delete', 'failed'],
      );
    }
  }
}
