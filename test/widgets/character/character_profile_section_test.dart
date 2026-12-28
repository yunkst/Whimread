import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/widgets/character/character_profile_section.dart';

void main() {
  testWidgets('CharacterProfileSection 展示资料区各分区与缺省值', (tester) async {
    final character = Character(
      id: 1,
      novelUrl: 'https://example.com/book',
      name: '林晚',
      gender: '女',
      age: 20,
      occupation: '画师',
      aliases: const ['晚晚'],
      personality: '沉静',
      appearanceFeatures: '长发',
      facePrompts: 'face prompt',
      bodyPrompts: 'body prompt',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          extensions: const <ThemeExtension<dynamic>>[AppColors.light],
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CharacterProfileSection(character: character),
          ),
        ),
      ),
    );

    expect(find.text('林晚'), findsOneWidget);
    expect(find.text('女 · 20岁 · 画师'), findsOneWidget);
    expect(find.text('晚晚'), findsOneWidget);
    expect(find.text('性格'), findsOneWidget);
    expect(find.text('沉静'), findsOneWidget);
    expect(find.text('外貌'), findsOneWidget);
    expect(find.text('外貌特征'), findsOneWidget);
    expect(find.text('长发'), findsOneWidget);
    expect(find.text('背景'), findsOneWidget);
    expect(find.text('—'), findsWidgets);
    expect(find.text('AI 生图提示词'), findsOneWidget);
    expect(find.text('face prompt'), findsOneWidget);
    expect(find.text('body prompt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
