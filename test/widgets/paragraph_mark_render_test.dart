// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/models/reader_mark.dart';
import 'package:novel_app/widgets/paragraph_widget.dart';

/// ParagraphWidget 划线标记渲染测试（UI 2.0 P2）
///
/// - marks 荧光笔背景（r-hl 色）+ 尾随琥珀气泡图标 + 点击回调
/// - 偏移失配（章节内容被改写）时 indexOf 兜底 / 退化整段染色
/// - 无 marks 保持纯 Text 快路径
///
/// 断言方式：从已构建 element 树收集全部 RichText，递归 span 树
///（WidgetSpan.child 是未构建的 widget 配置，直接读其 textSpan/decoration）
void main() {
  ReaderMark mark({
    String selectedText = '刀背上有七道缺口',
    int selStart = 0,
    int selEnd = 0,
    ReaderMarkKind kind = ReaderMarkKind.highlight,
    String note = '',
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return ReaderMark(
      novelUrl: 'n1',
      chapterUrl: 'ch-1',
      paragraphIndex: 0,
      selStart: selStart,
      selEnd: selEnd,
      selectedText: selectedText,
      kind: kind,
      note: note,
      createdAt: now,
      updatedAt: now,
    );
  }

  /// 递归 span 树，收集带指定背景色的 TextSpan（深入 WidgetSpan.child）
  void walkSpans(InlineSpan span, Color color, List<TextSpan> out) {
    if (span is TextSpan) {
      if (span.style?.backgroundColor == color) out.add(span);
      span.children?.forEach((c) => walkSpans(c, color, out));
    } else if (span is WidgetSpan) {
      final Widget child = span.child;
      if (child is Text) {
        final ts = child.textSpan;
        if (ts != null) walkSpans(ts, color, out);
      } else if (child is RichText) {
        walkSpans(child.text, color, out);
      }
    }
  }

  List<TextSpan> findColoredSpans(WidgetTester tester, Color color) {
    final result = <TextSpan>[];
    for (final Element e
        in find.byWidgetPredicate((w) => w is RichText).evaluate()) {
      walkSpans((e.widget as RichText).text, color, result);
    }
    return result;
  }

  /// 是否存在琥珀气泡 Container（0xFFB8843A；藏在 WidgetSpan.child 里）
  bool hasAmberBubble(WidgetTester tester) {
    bool found = false;

    bool checkWidget(Widget? w) {
      if (w == null) return false;
      if (w is Container) {
        final deco = w.decoration;
        if (deco is BoxDecoration && deco.color == const Color(0xFFB8843A)) {
          return true;
        }
      }
      if (w is GestureDetector) return checkWidget(w.child);
      if (w is Padding) return checkWidget(w.child);
      if (w is SizedBox) return checkWidget(w.child);
      if (w is Center) return checkWidget(w.child);
      if (w is Tooltip) return checkWidget(w.child);
      if (w is MergeSemantics) return checkWidget(w.child);
      if (w is Semantics) return checkWidget(w.child);
      if (w is ConstrainedBox) return checkWidget(w.child);
      if (w is ExcludeSemantics) return checkWidget(w.child);
      return false;
    }

    void walkSpans(InlineSpan span) {
      if (found) return;
      if (span is WidgetSpan) {
        if (checkWidget(span.child)) {
          found = true;
          return;
        }
        final Widget child = span.child;
        if (child is Text) {
          final ts = child.textSpan;
          if (ts != null) walkSpans(ts);
        } else if (child is RichText) {
          walkSpans(child.text);
        }
      } else if (span is TextSpan) {
        span.children?.forEach(walkSpans);
      }
    }

    for (final Element e
        in find.byWidgetPredicate((w) => w is RichText).evaluate()) {
      walkSpans((e.widget as RichText).text);
      if (found) break;
    }
    return found;
  }

  Widget host({
    required String paragraph,
    required List<ReaderMark> marks,
    void Function(ReaderMark mark, Offset pos)? onMarkTap,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: ParagraphWidget(
              paragraph: paragraph,
              index: 0,
              fontSize: 12,
              isEditMode: false,
              trimText: false,
              marks: marks,
              markHighlightColor: const Color(0x38B8843A),
              onMarkTap: onMarkTap ?? (_, __) {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('划线标记：selectedText 范围荧光笔高亮 + 尾随琥珀气泡', (tester) async {
    await tester.pumpWidget(host(
      paragraph: '船头坐着个胖和尚，看见刀背上有七道缺口，便问来由。',
      marks: [mark(selStart: 13, selEnd: 21, selectedText: '刀背上有七道缺口')],
    ));
    await tester.pumpAndSettle();

    final colored = findColoredSpans(tester, const Color(0x38B8843A));
    expect(colored, isNotEmpty, reason: '划线范围应有 r-hl 背景色 span');
    expect(
      colored.any((s) => s.text == '刀背上有七道缺口'),
      isTrue,
      reason: '高亮 span 文本 = selectedText',
    );
    expect(hasAmberBubble(tester), isTrue, reason: '应有尾随琥珀气泡图标');
  });

  testWidgets('偏移失配：indexOf 兜底重放高亮', (tester) async {
    // selStart/selEnd 是旧坐标（内容已变），selectedText 仍能在段落中找到
    await tester.pumpWidget(host(
      paragraph: '改写后的段落里仍然保留刀背上有七道缺口这句关键描述。',
      marks: [mark(selStart: 0, selEnd: 9, selectedText: '刀背上有七道缺口')],
    ));
    await tester.pumpAndSettle();

    final colored = findColoredSpans(tester, const Color(0x38B8843A));
    expect(colored.any((s) => s.text == '刀背上有七道缺口'), isTrue,
        reason: '偏移失配时按 indexOf(selectedText) 兜底重放');
  });

  testWidgets('完全失配：退化整段染色', (tester) async {
    await tester.pumpWidget(host(
      paragraph: '改写后原文已不存在。',
      marks: [mark(selStart: 3, selEnd: 10, selectedText: '旧文本早已消失')],
    ));
    await tester.pumpAndSettle();

    final colored = findColoredSpans(tester, const Color(0x38B8843A));
    expect(
      colored.any((s) => s.text == '改写后原文已不存在。'),
      isTrue,
      reason: '整段退化染色兜底（旧整段级标注的迁移形态）',
    );
  });

  testWidgets('无 marks 保持纯 Text 快路径（无高亮无气泡）', (tester) async {
    await tester.pumpWidget(host(
      paragraph: '普通段落。',
      marks: const [],
    ));
    await tester.pumpAndSettle();

    expect(findColoredSpans(tester, const Color(0x38B8843A)), isEmpty);
    expect(hasAmberBubble(tester), isFalse);
  });
}
