/// 游戏设定手动编辑页（游玩页/管理页的查看设定 sheet 进入）
///
/// 可改：标题 / 核心体验 / 世界观 / 开场 / 规则 / 参战名单（勾选该小说下的
/// 角色卡）/ 玩家角色（在参战名单中指定）。**角色卡内容**（性格/近况/
/// 说话风格/头像）属共享角色卡，在角色卡详情/编辑页维护（本页提供入口）。
/// 保存 = repo.update 整行更新 + invalidate 列表；游戏中编辑下一轮生效
/// （场景每次运行从数据库重载角色卡）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/database_providers.dart'
    show
        characterRepositoryProvider,
        novelRepositoryProvider,
        textGameRepositoryProvider;
import '../../core/providers/text_game_providers.dart' show textGamesProvider;
import '../../models/character.dart';
import '../../models/novel.dart';
import '../../models/text_game.dart';
import '../character_detail_screen.dart';
import '../character_revision_history_screen.dart';
import 'text_game_play_controller.dart' show textGamePlayControllerProvider;
import '../../utils/toast_utils.dart';

class TextGameSettingsEditScreen extends ConsumerStatefulWidget {
  final int gameId;

  const TextGameSettingsEditScreen({super.key, required this.gameId});

  @override
  ConsumerState<TextGameSettingsEditScreen> createState() =>
      _TextGameSettingsEditScreenState();
}

class _TextGameSettingsEditScreenState
    extends ConsumerState<TextGameSettingsEditScreen> {
  final _title = TextEditingController();
  final _coreExperience = TextEditingController();
  final _worldview = TextEditingController();
  final _opening = TextEditingController();
  final _narrativeStyle = TextEditingController();
  final _contentBoundary = TextEditingController();
  final _worldNotes = TextEditingController();

  int _choicesCount = 3;
  GameImagePolicy _imagePolicy = GameImagePolicy.auto;
  Set<int> _castIds = {};
  int? _playerId;

  Novel? _novel;
  List<Character> _allCharacters = const [];

  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final game =
          await ref.read(textGameRepositoryProvider).getById(widget.gameId);
      if (!mounted) return;
      if (game == null) {
        setState(() {
          _loading = false;
          _error = '游戏不存在或已被删除';
        });
        return;
      }
      final s = game.settings;
      _title.text = game.title;
      _coreExperience.text = s.coreExperience;
      _worldview.text = s.worldview;
      _opening.text = s.opening;
      _narrativeStyle.text = s.rules.narrativeStyle;
      _contentBoundary.text = s.rules.contentBoundary;
      _worldNotes.text = s.worldNotes.join('\n');
      _choicesCount = s.rules.choicesCount.clamp(2, 4);
      _imagePolicy = s.rules.imagePolicy;
      _castIds = s.characterIds.toSet();
      _playerId = s.playerCharacterId;

      if (game.sourceNovelId != null) {
        _novel = await ref
            .read(novelRepositoryProvider)
            .getNovelById(game.sourceNovelId!);
        if (!mounted) return;
      }
      if (_novel != null) {
        _allCharacters = await ref
            .read(characterRepositoryProvider)
            .getCharacters(_novel!.url);
        if (!mounted) return;
        // 名单里有但卡已不存在的 id 清理掉；玩家卡缺失时回退第一个参战角色
        _castIds.removeWhere((id) => _allCharacters.every((c) => c.id != id));
        if (_playerId != null && _castIds.contains(_playerId) == false) {
          _playerId = null;
        }
      } else {
        _castIds.clear();
        _playerId = null;
      }
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载游戏设定失败: $e';
      });
    }
  }

  Future<void> _reloadCharacters() async {
    if (!mounted) return;
    final novel = _novel;
    if (novel == null) return;
    try {
      final characters =
          await ref.read(characterRepositoryProvider).getCharacters(novel.url);
      if (!mounted) return;
      setState(() {
        _allCharacters = characters;
        _castIds.removeWhere((id) => characters.every((c) => c.id != id));
        if (_playerId != null && !_castIds.contains(_playerId)) {
          _playerId = null;
        }
      });
    } catch (e) {
      if (!mounted) return;
      ToastUtils.showError('刷新角色列表失败: $e', context: context);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _coreExperience.dispose();
    _worldview.dispose();
    _opening.dispose();
    _narrativeStyle.dispose();
    _contentBoundary.dispose();
    _worldNotes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final title = _title.text.trim();
    if (title.isEmpty) {
      ToastUtils.showError('游戏标题不能为空', context: context);
      return;
    }
    if (_playerId == null) {
      ToastUtils.showError('请指定玩家角色', context: context);
      return;
    }

    setState(() => _saving = true);
    try {
      final game =
          await ref.read(textGameRepositoryProvider).getById(widget.gameId);
      if (!mounted) return;
      if (game == null) {
        ToastUtils.showError('游戏已不存在', context: context);
        return;
      }

      // 玩家角色必须总在参战名单中
      final castIds = {..._castIds, _playerId!};
      await ref.read(textGameRepositoryProvider).update(game.copyWith(
            title: title,
            settings: game.settings.copyWith(
              coreExperience: _coreExperience.text.trim(),
              worldview: _worldview.text.trim(),
              opening: _opening.text.trim(),
              worldNotes: _worldNotes.text
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList(),
              characterIds: castIds.toList(),
              playerCharacterId: _playerId,
              rules: GameRules(
                narrativeStyle: _narrativeStyle.text.trim(),
                contentBoundary: _contentBoundary.text.trim(),
                choicesCount: _choicesCount,
                imagePolicy: _imagePolicy,
              ),
            ),
          ));
      if (!mounted) return;
      ref.invalidate(textGamesProvider);
      ref.invalidate(textGamePlayControllerProvider(widget.gameId));
      ToastUtils.showSuccess('设定已保存，游戏中下一轮生效', context: context);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ToastUtils.showError('保存设定失败: $e', context: context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('编辑设定')),
      // 底部固定保存栏：表单两屏多长，滚到底部改完参战名单不必滚回顶部保存
      bottomNavigationBar: (_loading || _error != null)
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('保存设定'),
                ),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel(context, '基本信息'),
                      _field(_title, label: '游戏标题'),
                      _field(_coreExperience,
                          label: '核心体验',
                          helper:
                              '想获得的游玩感受：节奏/爽感来源/叙事人称/挫败感——GM 演出的最高准则，与其它设定冲突时优先',
                          maxLines: 4),
                      _field(_worldview,
                          label: '世界观背景',
                          helper: '留空 = 用绑定小说的背景设定',
                          maxLines: 5),
                      _field(_opening, label: '开场情境', maxLines: 3),
                      const SizedBox(height: 20),
                      _sectionLabel(context, '游戏规则'),
                      _field(_narrativeStyle,
                          label: '叙事风格',
                          helper: '文风基调（如古龙式短句）；与核心体验冲突时以核心体验为准',
                          maxLines: 2),
                      _field(_contentBoundary, label: '内容边界', maxLines: 2),
                      Row(
                        children: [
                          Text('每回合选项数', style: theme.textTheme.bodyMedium),
                          const SizedBox(width: 12),
                          SegmentedButton<int>(
                            segments: const [
                              ButtonSegment(value: 2, label: Text('2')),
                              ButtonSegment(value: 3, label: Text('3')),
                              ButtonSegment(value: 4, label: Text('4')),
                            ],
                            selected: {_choicesCount},
                            onSelectionChanged: (v) =>
                                setState(() => _choicesCount = v.first),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Text('场景插图', style: theme.textTheme.bodyMedium),
                          const SizedBox(width: 12),
                          SegmentedButton<GameImagePolicy>(
                            segments: const [
                              ButtonSegment(
                                  value: GameImagePolicy.auto,
                                  label: Text('自动配图')),
                              ButtonSegment(
                                  value: GameImagePolicy.manual,
                                  label: Text('手动生成')),
                            ],
                            selected: {_imagePolicy},
                            onSelectionChanged: (v) =>
                                setState(() => _imagePolicy = v.first),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      _sectionLabel(context, '世界与剧情线'),
                      _field(_worldNotes,
                          label: '任务/势力动向/未解悬念',
                          helper: '每行一条；游戏内 AI 也会更新',
                          maxLines: 4),
                      const SizedBox(height: 20),
                      _sectionLabel(context, '参战角色（角色卡内容在角色卡页维护，点行进详情）'),
                      if (_novel == null)
                        Text('绑定的小说已不存在，无法管理参战名单',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: theme.colorScheme.error)),
                      ..._allCharacters.map(_castTile),
                      const SizedBox(height: 32),
                    ],
                  ),
                ),
    );
  }

  Widget _castTile(Character c) {
    final theme = Theme.of(context);
    final id = c.id;
    if (id == null) return const SizedBox.shrink();
    final inCast = _castIds.contains(id);
    final isPlayer = _playerId == id;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      leading: Checkbox(
        value: inCast,
        onChanged: (v) => setState(() {
          if (v == true) {
            _castIds.add(id);
          } else {
            _castIds.remove(id);
            if (_playerId == id) _playerId = null;
          }
        }),
      ),
      title: Text(
        '${c.name}${isPlayer ? ' · 玩家' : ''}',
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: isPlayer ? FontWeight.w600 : null,
        ),
      ),
      subtitle: (c.personality?.isNotEmpty == true)
          ? Text(c.personality!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.outline))
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 玩家角色指定：仅在参战名单内可选
          if (inCast)
            TextButton(
              onPressed: () => setState(() => _playerId = id),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: isPlayer
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline,
              ),
              child: Text(isPlayer ? '玩家' : '设为玩家'),
            ),
          IconButton(
            tooltip: '版本历史',
            icon: const Icon(Icons.history, size: 18),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CharacterRevisionHistoryScreen(characterId: id),
            )),
          ),
        ],
      ),
      onTap: () {
        final novel = _novel;
        if (novel == null) return;
        Navigator.of(context)
            .push(MaterialPageRoute(
              builder: (_) => CharacterDetailScreen(character: c, novel: novel),
            ))
            .then((_) => _reloadCharacters());
      },
    );
  }

  Widget _sectionLabel(BuildContext context, String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(text,
          style: theme.textTheme.titleSmall
              ?.copyWith(color: theme.colorScheme.primary)),
    );
  }

  Widget _field(
    TextEditingController controller, {
    required String label,
    String? helper,
    int maxLines = 1,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          // 说明文字放 helperText（可换行）：label 在边框上单行省略，
          // 长说明挂 label 会被截断（核心体验字段踩过）
          helperText: helper,
          helperMaxLines: 2,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }
}
