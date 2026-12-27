import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/character_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../models/novel.dart';

/// 作品页「人物」页签。
class BookPageCharactersTab extends ConsumerWidget {
  final Novel novel;
  final VoidCallback onManageCharacters;

  const BookPageCharactersTab({
    super.key,
    required this.novel,
    required this.onManageCharacters,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.appColors;
    final charactersAsync = ref.watch(characterListProvider(novel.url));
    return Column(
      children: [
        Expanded(
          child: charactersAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.people_outline, size: 36, color: c.error),
                    const SizedBox(height: 10),
                    Text('人物卡加载失败：$e',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: c.inkSoft)),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () =>
                          ref.invalidate(characterListProvider(novel.url)),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
            ),
            data: (characters) {
              if (characters.isEmpty) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.people_outline, size: 36, color: c.inkSoft),
                      const SizedBox(height: 10),
                      Text('还没有人物卡',
                          style: TextStyle(fontSize: 14, color: c.ink)),
                      const SizedBox(height: 4),
                      Text('可让 AI 阅读章节后创建人物卡；关系图按已记录的关系与登场章节展示。',
                          style: TextStyle(fontSize: 12, color: c.inkSoft)),
                    ],
                  ),
                );
              }
              return GridView.builder(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.5,
                ),
                itemCount: characters.length,
                itemBuilder: (context, index) {
                  final ch = characters[index];
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(ch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: c.ink)),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (ch.gender != null && ch.gender!.isNotEmpty)
                              ch.gender!,
                            if (ch.age != null) '${ch.age} 岁',
                            if (ch.occupation != null &&
                                ch.occupation!.isNotEmpty)
                              ch.occupation!,
                          ].where((s) => s.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, color: c.inkSoft),
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 14),
            child: SizedBox(
              height: 40,
              child: OutlinedButton.icon(
                onPressed: onManageCharacters,
                icon: Icon(Icons.people_outline, size: 16, color: c.ink),
                label:
                    Text('管理人物卡', style: TextStyle(fontSize: 13, color: c.ink)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: c.line2),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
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
