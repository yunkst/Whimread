// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:novel_app/widgets/paragraph_widget.dart';

/// ParagraphWidget 划词扩展测试（UI 2.0 P2）
///
/// - 长按落点 → trim 坐标字符偏移换算（TextPainter 同源，所见即所测）
/// - selection（trim 坐标）→ 渲染文本坐标的选区 span 背景
void main() {
  // 容器 300 宽、padding H=8 → 文本区 284px；fontSize 10 的中文字宽≈10px
  Widget host({
    required String paragraph,
    bool trimText = true,
    ({int start, int end})? selection,
    void Function(int charOffset, Offset globalPos)? onLongPressAt,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: ParagraphWidget(
              paragraph: paragraph,
              index: 0,
              fontSize: 10,
              isEditMode: false,
              trimText: trimText,
              selection: selection,
              selectionColor: const Color(0x33000000),
              onLongPressAt: onLongPressAt,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('长按落点换算 trim 坐标偏移（无缩进段落）', (tester) async {
    int? captured;
    // 20 个中文字，每字 ≈10px；无句末符
    await tester.pumpWidget(host(
      paragraph: '一二三四五六七八九十甲乙丙丁戊己庚辛壬癸',
      onLongPressAt: (offset, _) => captured = offset,
    ));
    // 容器居中于 800×600 → 左上 (250,300)；文本起点 x = 250+8
    // 落点 x = 250 + 8 + 45 → 第 45/10 ≈ 第 4~5 个字符之间（偏移 4 或 5）
    // 按住超过长按阈值（500ms）再抬起
    final gesture = await tester.startGesture(const Offset(303, 300));
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    // 前导空白为 0：trim 坐标 = 渲染坐标；容差 ±1 字（断行/取整边界）
    expect(captured, inInclusiveRange(3, 5),
        reason: '落点 x=45px 应换算到第 4~5 字符（trim 坐标）');
  });

  testWidgets('长按落点换算含前导缩进的偏移（分页 trimText=false）', (tester) async {
    int? captured;
    // 分页补足缩进：原文 2 个全角空格 + 正文；每字（含全角空格）≈10px
    await tester.pumpWidget(host(
      paragraph: '\u3000\u3000一二三四五六七八九十甲乙丙丁戊己庚辛壬癸',
      trimText: false,
      onLongPressAt: (offset, _) => captured = offset,
    ));
    // 落点 x=45px：全角空格占 0-20px，正文首字 20-30px → 渲染偏移≈4；
    // trim 坐标 = 渲染偏移 - 前导 2 = 2 或 3
    // 按住超过长按阈值（500ms）再抬起
    final gesture = await tester.startGesture(const Offset(303, 300));
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(captured, isNotNull);
    expect(captured, inInclusiveRange(1, 3),
        reason: '渲染偏移 ~4 减去前导缩进 2 → trim 坐标 2±1');
  });

  testWidgets('selection 传入后走富文本渲染，选区 span 换算到渲染坐标',
      (tester) async {
    // 分页形态：原文含 2 字缩进；selection trim 坐标 [0,2) = 正文前 2 字
    await tester.pumpWidget(host(
      paragraph: '\u3000\u3000一二三四五六',
      trimText: false,
      selection: (start: 0, end: 2),
    ));
    await tester.pumpAndSettle();

    // 递归找三段选区结构（可能嵌在揭示动画外壳的 WidgetSpan 内层）
    final root = _findThreePartSpan(
        find.byWidgetPredicate((w) => w is RichText));
    expect(root, isNotNull, reason: '选区段落应拆三段 span');
    // 选区换算：trim [0,2) + leading 2 - slice 0 → 渲染 [2,4)
    final mid = root!.children![1] as TextSpan;
    expect(mid.text, '一二');
    expect(mid.style!.backgroundColor, const Color(0x33000000));
    expect((root.children![0] as TextSpan).text, '\u3000\u3000');
    expect((root.children![2] as TextSpan).text, '三四五六');
  });

  testWidgets('selection 为 null 时保持纯 Text 快路径（单 span 无选区背景）',
      (tester) async {
    await tester.pumpWidget(host(
      paragraph: '一二三四五六',
      selection: null,
    ));
    await tester.pumpAndSettle();
    // Text 内部渲染也是 RichText，但快路径为单 span（无 children）
    final rich = tester.widget<RichText>(find.byType(RichText).first);
    final root = rich.text as TextSpan;
    expect(root.children, isNull, reason: '快路径不拆三段选区 span');
  });

  testWidgets('长按触发揭示动画中的段落不回调（防文本错位）', (tester) async {
    bool called = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            child: ParagraphWidget(
              paragraph: '旧文本占位',
              index: 0,
              fontSize: 10,
              isEditMode: false,
              revealNewText: '揭示中的新文本内容',
              onLongPressAt: (_, __) => called = true,
            ),
          ),
        ),
      ),
    ));
    await tester.pump(); // 揭示动画启动
    // 按住超过长按阈值
    final gesture = await tester.startGesture(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(called, isFalse, reason: '揭示动画期间不应触发选句回调');
  });
}

/// 递归在所有 RichText 的 span 树里找 children 恰好 3 段的选区结构
TextSpan? _findThreePartSpan(Finder richTextFinder) {
  TextSpan? visit(TextSpan span) {
    if (span.children == null) return null;
    if (span.children!.length == 3) return span;
    for (final InlineSpan child in span.children!) {
      if (child is WidgetSpan) {
        final inner = child.child;
        if (inner is RichText) {
          final found = visit(inner.text as TextSpan);
          if (found != null) return found;
        }
      }
      if (child is TextSpan) {
        final found = visit(child);
        if (found != null) return found;
      }
    }
    return null;
  }

  for (final Element e
      in richTextFinder.evaluate()) {
    final found = visit((e.widget as RichText).text as TextSpan);
    if (found != null) return found;
  }
  return null;
}
