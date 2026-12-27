import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/core/interfaces/repositories/i_chapter_repository.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/providers/relationship_graph_providers.dart';
import 'package:novel_app/models/character.dart';
import 'package:novel_app/models/character_relationship.dart';
import 'package:novel_app/models/relation_type.dart';
import 'package:novel_app/models/relationship_graph_snapshot.dart';
import 'package:novel_app/screens/relationship_graph_screen.dart';
import 'package:novel_app/widgets/relationship/relationship_graph_view.dart';

class _ChapterRepository implements IChapterRepository {
  @override
  Future<int> getTotalChaptersCount(String novelUrl) async => 6;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('关系图首帧 attach 后注入节点与关系', (tester) async {
    const novelUrl = 'qa-graph';
    final snapshot = RelationshipGraphSnapshot(
      chapter: 0,
      characters: [
        Character(id: 1, novelUrl: novelUrl, name: '林舟'),
        Character(id: 2, novelUrl: novelUrl, name: '沈砚'),
      ],
      relationships: [
        CharacterRelationship(
          sourceCharacterId: 1,
          targetCharacterId: 2,
          relationType: RelationType.companion,
          startChapter: 0,
          novelUrl: novelUrl,
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          chapterRepositoryProvider.overrideWithValue(_ChapterRepository()),
          currentChapterProvider(novelUrl).overrideWith((ref) async => 0),
          relationshipGraphProvider(novelUrl, 0)
              .overrideWith((ref) async => snapshot),
        ],
        child: const MaterialApp(
          home: RelationshipGraphScreen(novelUrl: novelUrl),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.byType(GraphNodeWidget), findsNWidgets(2));
    expect(find.text('林舟'), findsOneWidget);
    expect(find.text('沈砚'), findsOneWidget);
    expect(find.byType(GraphEdgeWidget), findsOneWidget);
    final edge = tester.widget<GraphEdgeWidget>(find.byType(GraphEdgeWidget));
    expect(edge.label, '同伴/同行者');
    expect(tester.takeException(), isNull);
  });
}
