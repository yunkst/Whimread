part of 'text_game_scenario.dart';

/// 近况/世界条目单条长度上限（一句话）
const int kGameStateFactMaxLength = 60;

/// 每个记录目标（角色卡/玩家卡/世界与剧情线）的条目数量上限
const int kGameStateMaxEntries = 8;

/// 近况文本 → 条目列表（每行一条；旧的单行散文自然退化为单条目）
List<String> gameStateEntries(String? state) => (state ?? '')
    .split('\n')
    .map((e) => e.trim())
    .where((e) => e.isNotEmpty)
    .toList();

/// 归一化包含匹配（remove 用）：去空白后相等或互为包含。返回索引，-1 未命中。
int matchStateEntry(List<String> entries, String key) {
  String norm(String s) => s.replaceAll(RegExp(r'\s+'), '');
  final k = norm(key);
  for (var i = 0; i < entries.length; i++) {
    final e = norm(entries[i]);
    if (e == k || e.contains(k) || k.contains(e)) return i;
  }
  return -1;
}

/// 账本应用结果（供工具结果引导 GM 纠偏）
class StateLedgerResult {
  /// 实际划掉的条目原文
  final List<String> removed;

  /// remove 未命中的关键词（原条目已不存在或表述对不上）
  final List<String> unmatched;

  /// 实际新增的条目
  final List<String> added;

  /// 因达到条目数量上限未加入的
  final List<String> overflow;

  const StateLedgerResult({
    required this.removed,
    required this.unmatched,
    required this.added,
    required this.overflow,
  });

  bool get changed => removed.isNotEmpty || added.isNotEmpty;
}

/// 对条目账本就地应用 add/remove：
/// - remove 按包含匹配划掉首个命中条目（GM 引用动态块原文，模糊可容错）
/// - add 精确去重（归一化后相同跳过），达到上限进入 overflow
StateLedgerResult applyStateLedger(
  List<String> entries, {
  required List<String> addFacts,
  required List<String> removeFacts,
}) {
  String norm(String s) => s.replaceAll(RegExp(r'\s+'), '');
  final result =
      StateLedgerResult(removed: [], unmatched: [], added: [], overflow: []);

  for (final key in removeFacts) {
    final idx = matchStateEntry(entries, key);
    if (idx >= 0) {
      result.removed.add(entries[idx]);
      entries.removeAt(idx);
    } else {
      result.unmatched.add(key);
    }
  }
  for (final fact in addFacts) {
    final f = norm(fact);
    if (entries.any((e) => norm(e) == f)) continue; // 已存在，精确去重
    if (entries.length >= kGameStateMaxEntries) {
      result.overflow.add(fact);
      continue;
    }
    entries.add(fact);
    result.added.add(fact);
  }
  return result;
}

/// 概率判定的一个分支（roll_random_event 参数项）
class WeightedEvent {
  /// 结果短标签（GM 据此演出分支）
  final String label;

  /// 相对权重（正数；按总和归一化为概率）
  final double weight;

  const WeightedEvent({required this.label, required this.weight});
}

/// 按权重抽取一个分支（纯函数，便于边界测试）
///
/// [point] 取值域 [0, totalWeight)，逐项累加权重落入首个超过 point 的分支。
WeightedEvent pickWeightedEvent(List<WeightedEvent> events, double point) {
  var acc = 0.0;
  for (final e in events) {
    acc += e.weight;
    if (point < acc) return e;
  }
  return events.last; // 浮点兜底：point 落在区间右端时归最后一项
}

/// 权重归一化为百分比文案（整数不带小数，否则保留 1 位）
String weightedPercent(double weight, double total) {
  if (total <= 0) return '0%';
  final pct = weight / total * 100;
  final s = pct == pct.roundToDouble()
      ? pct.toStringAsFixed(0)
      : pct.toStringAsFixed(1);
  return '$s%';
}
