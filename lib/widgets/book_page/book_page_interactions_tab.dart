import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/text_game_providers.dart';
import '../../core/theme/app_colors.dart';

/// 作品页「互动」页签。
class BookPageInteractionsTab extends ConsumerWidget {
  final int? novelId;
  final ValueChanged<int> onOpenGame;

  const BookPageInteractionsTab({
    super.key,
    required this.novelId,
    required this.onOpenGame,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.appColors;
    final gamesState = novelId == null
        ? const NovelTextGamesState()
        : ref.watch(textGamesForNovelProvider(novelId!));
    if (gamesState.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (gamesState.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 36, color: c.error),
              const SizedBox(height: 10),
              Text('文字游戏加载失败：${gamesState.error}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: c.inkSoft)),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => ref.read(textGamesProvider.notifier).refresh(),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    final mine = gamesState.games;
    if (mine.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.videogame_asset_outlined, size: 36, color: c.inkSoft),
            const SizedBox(height: 10),
            Text('还没有基于本书的文字游戏', style: TextStyle(fontSize: 14, color: c.ink)),
            const SizedBox(height: 4),
            Text('到「文字游戏」页创建一个，把这本书玩起来。',
                style: TextStyle(fontSize: 12, color: c.inkSoft)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
      itemCount: mine.length,
      itemBuilder: (context, index) {
        final g = mine[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: c.surface,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: g.id == null ? null : () => onOpenGame(g.id!),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: c.line),
                ),
                child: Row(
                  children: [
                    Icon(Icons.videogame_asset_outlined,
                        size: 22, color: c.accent2),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(g.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: c.ink)),
                          Text('文字游戏 · 点击继续游玩',
                              style: TextStyle(fontSize: 12, color: c.inkSoft)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 20, color: c.inkSoft),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
