/// AI 伴读面板（UI 2.0 P4 · design/ui-redesign-v4 屏 6「伴读」）
///
/// 底部抽屉取代全局悬浮球弹窗：阅读器内默认半屏（56%），书架/作品页
/// 默认全屏；DraggableScrollableSheet 支持拖拽与点击把手切档。
/// 组装现有聊天 Header/Messages/Composer/StatusStrip，保持 BYOK、
/// 流式气泡、历史、模型选择、停止/重试与回滚能力不退化。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/agent_scenario_provider.dart';
import '../../core/providers/database_providers.dart';
import '../../core/providers/reading_context_providers.dart';
import '../../core/providers/scenario_sessions_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../models/agent_chat_message.dart';
import '../../services/dsl_engine/retry_signals.dart';
import '../../services/novel_agent/agent_scenario.dart';
import 'agent_chat_header.dart';
import 'agent_chat_messages.dart';
import 'agent_status_strip.dart';
import 'agent_chat_composer.dart';
import 'chat_history_sheet.dart';
import 'model_picker_sheet.dart';

const double _kHalfHeight = 0.56;
const double _kFullHeight = 0.96;

/// 打开伴读面板。[quote] 为划词引用；[initialDraft] 预填输入框。
/// [fullHeight] 独立入口默认全屏，阅读器内默认半屏。
void showCompanionPanel(
  BuildContext context, {
  String? quote,
  String? initialDraft,
  bool fullHeight = true,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  container.read(currentAgentScenarioProvider.notifier).state =
      ScenarioIds.writing;
  final ctx = container.read(readingContextProvider);
  // 每次打开都刷新引用，防止上次划词引用残留到无划词入口。
  container.read(readingContextProvider.notifier).state = ReadingContext(
    novelTitle: ctx.novelTitle,
    chapterTitle: ctx.chapterTitle,
    novelUrl: ctx.novelUrl,
    chapterUrl: ctx.chapterUrl,
    quote: quote,
  );

  void clearQuote() {
    final latest = container.read(readingContextProvider);
    container.read(readingContextProvider.notifier).state = ReadingContext(
      novelTitle: latest.novelTitle,
      chapterTitle: latest.chapterTitle,
      novelUrl: latest.novelUrl,
      chapterUrl: latest.chapterUrl,
    );
  }

  if (!fullHeight) {
    // 阅读器半屏伴读用 Overlay 而非 modal route：透明遮罩仍会吞掉上方
    // 正文触摸，无法实现设计稿的「边读边聊」。这里只占底部 56%，不拦截
    // 上方翻页/点按；键盘弹出时整体上移。
    final overlay = Overlay.of(context, rootOverlay: true);
    final route = ModalRoute.of(context);
    late final OverlayEntry entry;
    late VoidCallback close;
    var closed = false;
    final heightFactor = ValueNotifier<double>(_kHalfHeight);
    final popEntry = _CompanionPopEntry(() => close());

    close = () {
      if (closed) return;
      closed = true;
      if (route != null) {
        route.unregisterPopEntry(popEntry);
      }
      popEntry.dispose();
      heightFactor.removeListener(entry.markNeedsBuild);
      heightFactor.dispose();
      entry.remove();
      clearQuote();
    };

    if (route != null) {
      route.registerPopEntry(popEntry);
    }

    entry = OverlayEntry(
      builder: (overlayContext) {
        final media = MediaQuery.of(overlayContext);
        // Positioned 必须是 OverlayEntry builder 的直接返回；包一层
        // ValueListenableBuilder 会让 Overlay 同时按非定位子节点布局，
        // 造成面板重复布局/内容被裁（划词入口实测）。
        return Positioned(
          left: 0,
          right: 0,
          bottom: media.viewInsets.bottom,
          height: media.size.height * heightFactor.value,
          child: Material(
            color: context.appColors.ink.withValues(alpha: 0),
            child: CompanionPanelSheet(
              initialDraft: initialDraft,
              initialFull: false,
              embedded: true,
              embeddedHeight: heightFactor,
              onClose: close,
            ),
          ),
        );
      },
    );
    heightFactor.addListener(entry.markNeedsBuild);
    overlay.insert(entry);
    return;
  }

  // 全屏入口避让键盘：modal bottom sheet 本身不消费 viewInsets，
  // 否则输入框/发送按钮被键盘遮住（审计 2026-12-23）。
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.appColors.ink.withValues(alpha: 0),
    barrierColor: context.appColors.avatarShadow,
    builder: (sheetContext) => Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheetContext).bottom),
      child: CompanionPanelSheet(
        initialDraft: initialDraft,
        initialFull: true,
      ),
    ),
  ).then((_) => clearQuote());
}

class CompanionPanelSheet extends ConsumerStatefulWidget {
  final String? initialDraft;
  final bool initialFull;
  final bool embedded;
  final ValueNotifier<double>? embeddedHeight;
  final VoidCallback? onClose;

  const CompanionPanelSheet({
    required this.initialFull,
    this.initialDraft,
    this.embedded = false,
    this.embeddedHeight,
    this.onClose,
  });

  @override
  ConsumerState<CompanionPanelSheet> createState() =>
      CompanionPanelSheetState();
}

class CompanionPanelSheetState extends ConsumerState<CompanionPanelSheet> {
  late double _size = widget.embedded
      ? 1.0
      : (widget.initialFull ? _kFullHeight : _kHalfHeight);
  final _inputController = TextEditingController();
  final _focusNode = FocusNode();
  bool _quotePending = false;

  @override
  void initState() {
    super.initState();
    _quotePending = widget.initialDraft == null &&
        (ref.read(readingContextProvider).quote?.isNotEmpty ?? false);
    if (widget.initialDraft != null) {
      _inputController.text = widget.initialDraft!;
    }
    // 伴读固定绑定 writing 场景，并同步会话的工作小说到当前阅读上下文：
    // 阅读器内嵌半屏入口此前不走 showCompanionPanel，残留 webview_extract/
    // annotation_rewrite 场景会串台；且只写 readingContext 不 selectNovel
    // 会导致上下文显示 B 书而工具目标仍是 A 书/空。
    _bindCompanionContext();
  }

  Future<void> _bindCompanionContext() async {
    ref.read(currentAgentScenarioProvider.notifier).state = ScenarioIds.writing;
    // 没有会话（测试/未初始化）时不做 DB 查询，避免无谓的数据库初始化。
    final session = ref.read(currentSessionProvider);
    if (session == null) return;
    final ctx = ref.read(readingContextProvider);
    final url = ctx.novelUrl;
    if (url == null || url.isEmpty) return;
    try {
      final novel = await ref.read(novelRepositoryProvider).getNovelByUrl(url);
      final id = novel?.id;
      if (id == null) return;
      await session.selectNovel(id);
    } catch (_) {
      // 上下文同步失败不阻断伴读对话；用户仍可手动在头部选书。
    }
  }

  @override
  void dispose() {
    _inputController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  bool get _isFullscreen =>
      (widget.embeddedHeight?.value ?? _size) > (_kHalfHeight + 1) / 2;

  void _toggleSize() {
    if (widget.embedded) {
      widget.embeddedHeight!.value = _isFullscreen ? _kHalfHeight : 1.0;
      return;
    }
    setState(() => _size = _isFullscreen ? _kHalfHeight : _kFullHeight);
  }

  void _onDrag(double delta, double screenHeight) {
    final next =
        ((widget.embeddedHeight?.value ?? _size) - delta / screenHeight)
            .clamp(_kHalfHeight, widget.embedded ? 1.0 : _kFullHeight);
    if (widget.embedded) {
      widget.embeddedHeight!.value = next;
    } else {
      setState(() => _size = next);
    }
  }

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _send(String text) async {
    if (text.isEmpty) return;
    final quote = _quotePending ? ref.read(readingContextProvider).quote : null;
    _quotePending = false;
    final content =
        quote == null || quote.isEmpty ? text : '关于「$quote」：\n$text';
    await ref.read(currentSessionProvider)?.sendMessage(content: content);
    if (mounted) _focusNode.requestFocus();
  }

  Future<void> _rollback(AgentChatMessage message) async {
    final messages = ref.read(currentChatStateProvider).messages;
    final index = messages.indexOf(message);
    if (index < 0 || message.role != AgentChatRole.user) return;
    final remaining = messages.length - index;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('回滚对话'),
        content: Text('将删除此消息及之后的 $remaining 条记录，是否继续？'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认回滚')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(currentSessionProvider)?.rollbackToMessage(
      index,
      contentCallback: (text) {
        if (!mounted) return;
        _inputController.text = text;
        _inputController.selection =
            TextSelection.collapsed(offset: text.length);
        _focusNode.requestFocus();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final reading = ref.watch(readingContextProvider);
    final session = ref.watch(currentSessionProvider);

    final panel = Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
              color: c.avatarShadow,
              blurRadius: 40,
              offset: const Offset(0, -18)),
        ],
      ),
      child: Column(
        children: [
          Tooltip(
            message: _isFullscreen ? '切换为半屏' : '切换为全屏',
            child: Semantics(
              button: true,
              label: _isFullscreen ? '切换为半屏' : '切换为全屏',
              onTap: _toggleSize,
              excludeSemantics: true,
              child: GestureDetector(
                onTap: _toggleSize,
                onVerticalDragUpdate: (details) => _onDrag(
                    details.primaryDelta ?? 0,
                    MediaQuery.sizeOf(context).height),
                behavior: HitTestBehavior.opaque,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Center(
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 10),
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.line2,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          AgentChatHeader(
            titleOverride:
                reading.hasContext ? '伴读 · ${reading.novelTitle}' : '伴读',
            lockScenario: true,
            isFullscreen: _isFullscreen,
            onToggleFullscreen: _toggleSize,
            onClose: _close,
            onHistory: () {
              final scenarioId = ref.read(currentAgentScenarioProvider);
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => ChatHistorySheet(scenarioId: scenarioId),
              );
            },
            onNewSession: () => ref
                .read(scenarioSessionsProvider.notifier)
                .startNewSession(ScenarioIds.writing),
            onPickModel: () => showAgentModelPickerSheet(context),
          ),
          if (reading.quote != null && reading.quote!.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: c.accent2.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border(left: BorderSide(color: c.accent2, width: 3)),
              ),
              child: Text(
                reading.quote!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, height: 1.5, color: c.inkSoft),
              ),
            ),
          ValueListenableBuilder<RetryState?>(
            valueListenable: RetrySignals.instance.notifier,
            builder: (context, _, child) => AgentStatusStrip(
              onStop: () => session?.cancel(),
              onRetry: () => session?.retryLastRound(),
            ),
          ),
          Expanded(
            child: AgentChatMessages(
              onRollback: _rollback,
              onQuickPrompt: _fillQuickPrompt,
            ),
          ),
          _QuickActions(
            hasChapter: reading.chapterTitle != null,
            onTap: _fillQuickPrompt,
          ),
          AgentChatComposer(
            controller: _inputController,
            focusNode: _focusNode,
            hintText: reading.hasContext ? '问问这本书…' : '和伴读说点什么…',
            onSend: (text, _) => _send(text),
          ),
        ],
      ),
    );

    // 全屏入口用 FractionallySizedBox 精确控高；不再叠
    // DraggableScrollableSheet（quote/历史消息较多时会把输入框挤出可视区）。
    if (widget.embedded) return panel;
    return FractionallySizedBox(
      heightFactor: _size,
      child: panel,
    );
  }

  void _fillQuickPrompt(String text) {
    _inputController.text = text;
    _inputController.selection = TextSelection.collapsed(offset: text.length);
    _focusNode.requestFocus();
  }
}

/// 快捷动作（按设计稿：阅读态本章概要/前情提要/梳理人物/写个番外/续写本章）
class _QuickActions extends StatelessWidget {
  final bool hasChapter;
  final ValueChanged<String> onTap;

  const _QuickActions({required this.hasChapter, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final actions = hasChapter
        ? const ['本章概要', '前情提要', '梳理人物', '写个番外', '续写本章']
        : const ['用 AI 写一本新书', '把一本书改成游戏'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (final action in actions)
            ActionChip(
              label: Text(action),
              onPressed: () => onTap(action),
              backgroundColor: c.accent2.withValues(alpha: 0.10),
              side: BorderSide(color: c.accent2.withValues(alpha: 0.35)),
              labelStyle: TextStyle(fontSize: 12, color: c.agentAccent),
              shape: const StadiumBorder(),
            ),
        ],
      ),
    );
  }
}

/// 半屏 Overlay 借用当前阅读路由的返回拦截（PopEntry 是 Flutter 3.12+
/// 推荐 API；不能直接用 PopScope，因为 OverlayEntry 不在 Route 子树内）。
class _CompanionPopEntry extends PopEntry<Object?> {
  final VoidCallback _onPop;
  final _canPop = ValueNotifier<bool>(false);

  _CompanionPopEntry(this._onPop);

  @override
  ValueListenable<bool> get canPopNotifier => _canPop;

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) _onPop();
  }

  void dispose() => _canPop.dispose();
}
