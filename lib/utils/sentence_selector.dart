/// 长按选句的句子边界纯函数（UI 2.0 P2 · design/ui-redesign-v4 05 节）
///
/// 交互契约（与设计稿 80-reader.js 一致）：
/// - 以长按落点为中心选中**一整句**
/// - 句末符：`。！？…`（含半角 `!?.`）；句末终止符之后的闭合引号/括号
///   （`”’」』）】`）归入本句；连续句末符（如 `……`）整体归入本句
/// - 落点压在句末符之后时（offset 已越过句号），选中**下一句**；
///   若下一句不存在（全文末尾），回退选中**最后一句**
/// - 选区去掉首尾空白；去空白后不足 2 字视为无效（返回 null）
library;

/// 句末终止符
bool _isSentenceEnd(String ch) => '。！？…!?.；;'.contains(ch);

/// 闭合引号/括号（跟随句末符归入本句）
bool _isClosingQuote(String ch) => '”’」』）】")]'.contains(ch);

bool _isWhitespace(String ch) =>
    ch == ' ' || ch == '\u3000' || ch == '\t' || ch == '\u00A0';

/// 选中 [text] 内以 [offset]（字符间位置，clamp 到 [0, length]）为中心的
/// 一整句；返回 trim 后的选区边界，无效（<2 字）返回 null。
({int start, int end})? sentenceRangeAt(String text, int offset) {
  if (text.isEmpty) return null;
  final int caret = offset.clamp(0, text.length);

  // 起点：从落点前一个字符向前回溯最近句末符，越过其后的
  // 连续句末符（如 `……`）与闭合引号
  int start = 0;
  for (int i = caret - 1; i >= 0; i--) {
    if (_isSentenceEnd(text[i])) {
      int j = i + 1;
      while (j < text.length &&
          (_isClosingQuote(text[j]) || _isSentenceEnd(text[j]))) {
        j++;
      }
      start = j;
      break;
    }
  }

  if (start >= text.length) {
    // 落点压在全文最后一个句末符之后：回退选最后一句。
    // 先跳过末尾整组句末符/闭合引号/空白，再向前找上一句的句末符——
    // 此前从 length-2 起找会命中末尾终止符组内部，返回空区间被判无效。
    int e = text.length;
    while (e > 0 &&
        (_isWhitespace(text[e - 1]) ||
            _isClosingQuote(text[e - 1]) ||
            _isSentenceEnd(text[e - 1]))) {
      e--;
    }
    for (int i = e - 1; i >= 0; i--) {
      if (_isSentenceEnd(text[i])) {
        int j = i + 1;
        while (j < text.length &&
            (_isClosingQuote(text[j]) || _isSentenceEnd(text[j]))) {
          j++;
        }
        return _finish(text, j, text.length);
      }
    }
    return _finish(text, 0, text.length);
  }

  // 终点：从起点向后找第一个句末符（含连续句末符与闭合引号）；
  // 句无末符则到段尾
  int end = text.length;
  for (int i = start; i < text.length; i++) {
    if (_isSentenceEnd(text[i])) {
      int j = i + 1;
      while (j < text.length &&
          (_isClosingQuote(text[j]) || _isSentenceEnd(text[j]))) {
        j++;
      }
      end = j;
      break;
    }
  }
  return _finish(text, start, end);
}

/// 裁掉首尾空白并校验最短长度（<2 字无效）
({int start, int end})? _finish(String text, int start, int end) {
  while (start < end && _isWhitespace(text[start])) {
    start++;
  }
  while (end > start && _isWhitespace(text[end - 1])) {
    end--;
  }
  if (end - start < 2) return null;
  return (start: start, end: end);
}
