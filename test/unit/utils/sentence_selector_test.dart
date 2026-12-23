import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/utils/sentence_selector.dart';

/// 长按选句的句子边界单测
///
/// 交互契约（design/ui-redesign-v4 · 05 节）：整句选取、句末符 +
/// 闭合引号归入本句、压在句末符之后选下一句、短于 2 字无效
void main() {
  group('基础整句选取', () {
    test('多句段落：选中落点所在句', () {
      const text = '第一句。第二句有内容！第三句？';
      // 落点在"第二句"中间
      final r = sentenceRangeAt(text, 6)!;
      expect(text.substring(r.start, r.end), '第二句有内容！');
    });

    test('无句末符的段落：整段返回', () {
      const text = '没有句号的段落文字';
      final r = sentenceRangeAt(text, 3)!;
      expect(text.substring(r.start, r.end), text);
    });

    test('落点在段落开头/结尾也能选中所在句', () {
      const text = '首句内容。末句内容。';
      expect(text.substring(sentenceRangeAt(text, 0)!.start,
          sentenceRangeAt(text, 0)!.end), '首句内容。');
      expect(text.substring(sentenceRangeAt(text, text.length)!.start,
          sentenceRangeAt(text, text.length)!.end), '末句内容。');
    });
  });

  group('句末符与闭合引号', () {
    test('句末符后的闭合引号归入本句', () {
      const text = '他说"走吧。"然后收声。下一句。';
      final r = sentenceRangeAt(text, 3)!;
      expect(text.substring(r.start, r.end), '他说"走吧。"');
    });

    test('中文闭合引号同样归入本句', () {
      const text = '「第一句完。」第二句开始。';
      final r = sentenceRangeAt(text, 4)!;
      expect(text.substring(r.start, r.end), '「第一句完。」');
    });

    test('省略号是句末符', () {
      const text = '欲言又止……后来没说。下一句！';
      final r = sentenceRangeAt(text, 3)!;
      expect(text.substring(r.start, r.end), '欲言又止……');
    });

    test('段尾连续句末符/闭合引号：落点在末尾仍能选中最后一句', () {
      const text = '他说：“走吧。”';
      final r = sentenceRangeAt(text, text.length)!;
      expect(r, isNotNull);
      expect(text.substring(r.start, r.end), text);
      const ellipsis = '欲言又止……';
      final r2 = sentenceRangeAt(ellipsis, ellipsis.length)!;
      expect(ellipsis.substring(r2.start, r2.end), ellipsis);
      const mixed = '真的吗？！';
      final r3 = sentenceRangeAt(mixed, mixed.length)!;
      expect(mixed.substring(r3.start, r3.end), mixed);
    });
  });

  group('落点压在句末符之后', () {
    test('offset 越过句号 → 选中下一句', () {
      const text = '第一句。第二句。';
      // 句号 index=3，offset=4（句号之后一格）
      final r = sentenceRangeAt(text, 4)!;
      expect(text.substring(r.start, r.end), '第二句。');
    });

    test('offset 正好在句号上 → 选中本句', () {
      const text = '第一句。第二句。';
      final r = sentenceRangeAt(text, 3)!;
      expect(text.substring(r.start, r.end), '第一句。');
    });
  });

  group('无效选区', () {
    test('去空白后不足 2 字返回 null', () {
      const text = 'a。bc。';
      // 落点在 "a" 上 → 选区 "a." 长度 2（a + 句号）→ 有效
      expect(sentenceRangeAt(text, 0), isNotNull);
      // 空文本
      expect(sentenceRangeAt('', 0), isNull);
    });

    test('选区首尾空白被裁掉', () {
      const text = '前句。  中间这句。  尾句。';
      final r = sentenceRangeAt(text, 7)!;
      expect(text.substring(r.start, r.end), '中间这句。');
    });
  });
}
