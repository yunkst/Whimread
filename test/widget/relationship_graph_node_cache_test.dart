import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/models/character.dart';
import 'package:novel_app/models/character_relationship.dart';
import 'package:novel_app/models/relation_type.dart';
import 'package:novel_app/models/relationship_graph_snapshot.dart';
import 'package:novel_app/widgets/relationship/relationship_graph_view.dart';

/// 等待力导向布局真正停止调度帧，避免在随机初速度仍在收敛时采样坐标。
Future<void> _settleLayout(WidgetTester tester) async {
  for (var frame = 0;
      frame < 240 && tester.binding.hasScheduledFrame;
      frame++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  expect(tester.binding.hasScheduledFrame, isFalse, reason: '力导向布局应在有限帧内停止');
}

/// 验证 RelationshipGraphView 的增量 diff 行为:
/// - 切章节时已登场人物复用同一 Node(位置稳定)
/// - 已消失人物从 graph 移除但保留在 cache(再次出现复用)
void main() {
  testWidgets('切章节时已登场人物复用同一 Node(位置稳定)', (tester) async {
    Character char(int id, String name, int firstChapter) => Character(
          id: id,
          novelUrl: 'n',
          name: name,
          firstAppearanceChapter: firstChapter,
        );

    final snap1 = RelationshipGraphSnapshot(
      chapter: 0,
      characters: [char(1, '甲', 0), char(2, '乙', 0)],
      relationships: [
        CharacterRelationship(
          sourceCharacterId: 1,
          targetCharacterId: 2,
          relationType: RelationType.friend,
          startChapter: 0,
          novelUrl: 'n',
        ),
      ],
    );
    final snap2 = RelationshipGraphSnapshot(
      chapter: 8,
      characters: [char(1, '甲', 0), char(2, '乙', 0), char(3, '丙', 8)],
      relationships: [
        CharacterRelationship(
          sourceCharacterId: 1,
          targetCharacterId: 2,
          relationType: RelationType.friend,
          startChapter: 0,
          novelUrl: 'n',
        ),
        CharacterRelationship(
          sourceCharacterId: 1,
          targetCharacterId: 3,
          relationType: RelationType.masterDisciple,
          startChapter: 8,
          novelUrl: 'n',
        ),
      ],
    );

    final innerKey = GlobalKey<State<RelationshipGraphView>>();
    var current = snap1;
    late StateSetter setStateOuter;

    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) {
          setStateOuter = setState;
          return Material(
            child: RelationshipGraphView(key: innerKey, snapshot: current),
          );
        },
      ),
    ));
    await _settleLayout(tester);

    GraphViewState state() => innerKey.currentState! as GraphViewState;

    final firstNodes = state().debugNodes();
    expect(firstNodes.length, 2);
    final firstNodeA = firstNodes.firstWhere((n) => n.data.id == 1);
    final firstNodeB = firstNodes.firstWhere((n) => n.data.id == 2);
    final firstPositionA = firstNodeA.position;
    final firstX = firstPositionA.x;
    final firstY = firstPositionA.y;

    // 切到 snap2(丙登场)。零时长 pump 只应用 didUpdateWidget，不推进物理帧。
    setStateOuter(() => current = snap2);
    await tester.pump();

    final secondNodes = state().debugNodes();
    expect(secondNodes.length, 3, reason: '甲乙丙');
    final secondNodeA = secondNodes.firstWhere((n) => n.data.id == 1);
    final secondNodeB = secondNodes.firstWhere((n) => n.data.id == 2);
    // 关键断言:已登场人物复用同一 Node，且没有重建/重置 position。
    expect(identical(firstNodeA, secondNodeA), isTrue,
        reason: '甲复用同一 Node;fix 前会每次重建');
    expect(identical(firstNodeB, secondNodeB), isTrue, reason: '乙复用同一 Node');
    expect(secondNodeA.position, same(firstPositionA),
        reason: '复用 Node 时必须沿用原 position 对象');
    expect(secondNodeA.position.x, firstX);
    expect(secondNodeA.position.y, firstY);
    // 新登场人物应是新 Node
    final secondNodeC = secondNodes.firstWhere((n) => n.data.id == 3);
    expect(identical(firstNodeA, secondNodeC), isFalse);
  });

  testWidgets('已消失人物从 graph 移除但保留在 cache(再次出现复用)', (tester) async {
    Character char(int id, String name, int firstChapter) => Character(
          id: id,
          novelUrl: 'n',
          name: name,
          firstAppearanceChapter: firstChapter,
        );

    final snapFull = RelationshipGraphSnapshot(
      chapter: 0,
      characters: [char(1, '甲', 0), char(2, '乙', 0)],
      relationships: [],
    );
    final snapEmpty = RelationshipGraphSnapshot(
      chapter: 99,
      characters: [],
      relationships: [],
    );
    final snapBack = RelationshipGraphSnapshot(
      chapter: 100,
      characters: [char(1, '甲', 0), char(2, '乙', 0)],
      relationships: [],
    );

    final innerKey = GlobalKey<State<RelationshipGraphView>>();
    var current = snapFull;
    late StateSetter setStateOuter;

    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) {
          setStateOuter = setState;
          return Material(
            child: RelationshipGraphView(key: innerKey, snapshot: current),
          );
        },
      ),
    ));
    await _settleLayout(tester);

    GraphViewState state() => innerKey.currentState! as GraphViewState;

    final nodeA1 = state().debugNodes().firstWhere((n) => n.data.id == 1);
    final positionA1 = nodeA1.position;
    final xA1 = positionA1.x;
    final yA1 = positionA1.y;

    setStateOuter(() => current = snapEmpty);
    await tester.pump();
    expect(state().debugNodes(), isEmpty, reason: '空 snapshot 时 graph 无节点');
    await _settleLayout(tester);

    setStateOuter(() => current = snapBack);
    await tester.pump();
    final nodeA3 = state().debugNodes().firstWhere((n) => n.data.id == 1);
    // 关键:再次出现应复用 cache 中的同一 Node 和原 position。
    expect(identical(nodeA1, nodeA3), isTrue,
        reason: '消失后再次出现应复用 cache 中的同一 Node');
    expect(nodeA3.position, same(positionA1));
    expect(nodeA3.position.x, xA1);
    expect(nodeA3.position.y, yA1);
  });
}
