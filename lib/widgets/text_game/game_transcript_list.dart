/// 文字游戏游玩页 — 剧情流列表（定稿投影 + GM 幕后 + 末尾留白）
library;

import 'package:flutter/material.dart';

import '../../screens/text_game/game_transcript_projector.dart';
import 'game_play_widgets.dart';
import 'game_segment_views.dart';

/// 剧情流 ListView：只按索引懒构建当前可见条目。
class GameTranscriptList extends StatelessWidget {
  final List<GameSegment> transcript;
  final String gmThinking;
  final String? gmAction;
  final bool showGmView;
  final int entryCount;
  final ScrollController scrollController;
  final Set<String> settledRollIds;
  final Set<String> settledChoiceIds;
  final int seededTranscriptLen;
  final ValueChanged<GameChoice> onChoiceSelected;
  final ValueChanged<GameChoices> onRollback;
  final ValueChanged<String> onRollAnimated;
  final ValueChanged<String> onChoiceAnimated;

  const GameTranscriptList({
    super.key,
    required this.transcript,
    required this.gmThinking,
    required this.gmAction,
    required this.showGmView,
    required this.entryCount,
    required this.scrollController,
    required this.settledRollIds,
    required this.settledChoiceIds,
    required this.seededTranscriptLen,
    required this.onChoiceSelected,
    required this.onRollback,
    required this.onRollAnimated,
    required this.onChoiceAnimated,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      controller: scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      itemCount: entryCount,
      itemBuilder: (_, i) {
        final n = transcript.length;
        if (i < n) {
          return _buildSegment(context, transcript[i], i);
        }
        if (showGmView && i == n) {
          return GmBehindTheScenesView(
            thinking: gmThinking,
            action: gmAction,
          );
        }
        return const SizedBox(height: 8);
      },
    );
  }

  Widget _buildSegment(BuildContext context, GameSegment seg, int index) {
    switch (seg) {
      case GameNarration():
        return GameNarrationView(text: seg.text);
      case GameDialogue():
        return GameDialogueView(character: seg.character, text: seg.text);
      case GameSceneImage():
        return GameSceneImageView(segment: seg);
      case GameDiceRoll():
        final canAnimate = seg.toolCompleted &&
            seg.error == null &&
            seg.selectedLabel != null &&
            !settledRollIds.contains(seg.toolCallId);
        return GameDiceRollView(
          segment: seg,
          animate: canAnimate,
          onAnimated: () => onRollAnimated(seg.toolCallId),
        );
      case GamePlayerInput():
        // 播种长度之后新增的输入才播入场动画（历史/回放直接静态）
        return GamePlayerInputView(
          text: seg.text,
          animate: seededTranscriptLen >= 0 && index >= seededTranscriptLen,
        );
      case GameChoices():
        // 选项组随剧情流内联渲染：回合结束的定稿组紧跟在剧情之后，看完顺手
        // 点选，不占阅读空间。运行中的预览组（pendingSegments，index=-1，
        // active=false）不渲染——它只是投影副产物，灰按钮闪现后紧接着还要
        // 重播入场，不如等定稿一次性入场。历史组只读展示（置灰），带锚点的
        // 提供「回溯到这一步」。入场动画按 toolCallId 记账只播一次
        if (index < 0 && !seg.active) return const SizedBox.shrink();
        final id = seg.toolCallId;
        return GameChoicesView(
          choices: seg,
          onSelected: seg.active ? onChoiceSelected : null,
          onRollback:
              seg.rollbackUiIndex == null ? null : () => onRollback(seg),
          animate: seg.active && id != null && !settledChoiceIds.contains(id),
          onAnimated: id == null ? null : () => onChoiceAnimated(id),
        );
    }
  }
}
