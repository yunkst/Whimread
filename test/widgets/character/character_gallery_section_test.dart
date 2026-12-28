import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/character_providers.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/models/character_gallery_image.dart';
import 'package:novel_app/widgets/character/character_gallery_section.dart';

void main() {
  testWidgets('CharacterGallerySection 空图集展示引导文案与添加入口', (tester) async {
    final character = Character(
      id: 7,
      novelUrl: 'https://example.com/book',
      name: '林晚',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          characterGalleryProvider(7)
              .overrideWith((ref) => const <CharacterGalleryImage>[]),
        ],
        child: MaterialApp(
          theme: ThemeData(
            extensions: const <ThemeExtension<dynamic>>[AppColors.light],
          ),
          home: Scaffold(
            body: CharacterGallerySection(
              character: character,
              novelUrl: character.novelUrl,
              onAvatarMediaIdUpdated: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('图集'), findsOneWidget);
    expect(
      find.text(
        '暂无图片。点右上角从相册添加，'
        '或对 Agent 说"给林晚画几张图"'
        '（生成后自动入集）。',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('从相册添加'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
