/// 子 Agent 注册表（内存，按 parentSessionId 索引）
///
/// 生命周期：随 ScenarioSessionsNotifier 一起 dispose（clearForSession）。
/// 不持久化。
library;

import 'subagent_run.dart';

class SubagentRegistry {
  /// spec §5.3：每个 parentSession 保留最近 20 个 run 供回看
  /// （[pruneForSession] 的默认/生产上限）。
  static const int historyKeepLimit = 20;

  final Map<String, Map<String, SubagentRun>> _runsBySession = {};
  final Map<String, Map<String, SubagentRun>> _toolCallIndex = {};

  int _seq = 0;

  /// 生成 runId（不用 uuid 避免引入依赖；session 内唯一即可）
  String _newRunId(String sessionId) {
    _seq++;
    return 'sub-${sessionId.hashCode.toRadixString(36)}-$_seq';
  }

  SubagentRun create({
    required String parentSessionId,
    required String task,
    required List<String> allowedTools,
    String toolCallId = '', // 由 SubagentRunner.dispatch 传入父 toolCallId；测试可省略
  }) {
    final run = SubagentRun(
      runId: _newRunId(parentSessionId),
      parentSessionId: parentSessionId,
      task: task,
      allowedTools: List<String>.unmodifiable(allowedTools),
      toolCallId: toolCallId,
    );
    // 同时索引 toolCallId → run（同一 session 内 toolCallId 唯一）
    if (toolCallId.isNotEmpty) {
      (_toolCallIndex[parentSessionId] ??=
          <String, SubagentRun>{})[toolCallId] = run;
    }
    (_runsBySession[parentSessionId] ??= <String, SubagentRun>{})[run.runId] =
        run;
    return run;
  }

  SubagentRun? get(String parentSessionId, String runId) =>
      _runsBySession[parentSessionId]?[runId];

  /// 按 toolCallId 反查（供 UI 从主气泡 ToolCallSegment 找到子 run）
  SubagentRun? getByToolCallId(String parentSessionId, String toolCallId) =>
      _toolCallIndex[parentSessionId]?[toolCallId];

  List<SubagentRun> listForSession(String parentSessionId) {
    final m = _runsBySession[parentSessionId];
    if (m == null) return const <SubagentRun>[];
    // 按 createdAt 升序，便于 UI 稳定展示
    final list = m.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  /// 统计某 session 占用槽位/排队的 run（running + pending，即 !isTerminal）
  ///
  /// 用于 4 并发上限判断（[SubagentRunner._waitForSlot]）和 30 排队上限判断
  /// （[SubagentRunner.dispatch]）。两个语义此前由 countActiveBySession 和
  /// countTotalBySession 分别承担，但二者实现等价，已合并以消除歧义。
  int countActiveBySession(String parentSessionId) {
    final m = _runsBySession[parentSessionId];
    if (m == null) return 0;
    return m.values.where((r) => !r.isTerminal).length;
  }

  void remove(String parentSessionId, String runId) {
    final run = _runsBySession[parentSessionId]?.remove(runId);
    if (run != null && run.toolCallId.isNotEmpty) {
      _toolCallIndex[parentSessionId]?.remove(run.toolCallId);
    }
    run?.dispose();
  }

  void clearForSession(String parentSessionId) {
    for (final run
        in _runsBySession[parentSessionId]?.values ?? const <SubagentRun>[]) {
      run.dispose();
    }
    _runsBySession.remove(parentSessionId);
    _toolCallIndex.remove(parentSessionId);
  }

  /// 清空所有 session 的 run（应用级 dispose 时调用，subagentRegistryProvider.onDispose）
  void clearAll() {
    for (final runs in _runsBySession.values) {
      for (final run in runs.values) {
        run.dispose();
      }
    }
    _runsBySession.clear();
    _toolCallIndex.clear();
  }

  /// 保留最近 [keep] 个 run，清掉更早的**终态** run——控制内存
  /// （spec §5.3 N=20，生产接线点：[SubagentRunner.dispatch] 每注册新 run 后调用）。
  ///
  /// 非终态（pending/running）一律保留，**不因其占保留位而被多清一条**：
  /// - [countActiveBySession] 用它们做 4 并发 / 30 排队上限计数，
  ///   清掉会让计数低估、绕过 maxQueue 上限；
  /// - [SubagentRunner.cancelAllForSession]（主 Agent cancel 级联）按注册表
  ///   找活跃 run，清掉会导致取消漏杀。
  ///
  /// 排序稳定性：同一批快速创建的 run createdAt 同毫秒（Windows 时钟粒度粗，
  /// 全量测试高负载下整批挤进同一毫秒实测会发生），Dart 的 List.sort
  /// 不稳定会让"跳过集"随机落在不同 run 上（挂起 run 可能被排进保留位，
  /// 导致多清一个终态或漏清）。Map 保序，createdAt 相同时按插入序**新→旧**
  /// 兜底（索引大者视为较新），与主排序方向一致——最老的挂起 run 稳定落在
  /// 跳过集被保留，清理量确定。
  void pruneForSession(String parentSessionId, {required int keep}) {
    final m = _runsBySession[parentSessionId];
    if (m == null) return;
    if (m.length <= keep) return;
    final sorted = m.values.toList().asMap().entries.toList()
      ..sort((a, b) {
        final byTime = b.value.createdAt.compareTo(a.value.createdAt);
        return byTime != 0 ? byTime : b.key.compareTo(a.key);
      }); // 新→旧
    for (final e in sorted.skip(keep)) {
      final r = e.value;
      if (!r.isTerminal) continue; // 非终态保留（见方法注释）
      m.remove(r.runId);
      r.dispose();
      if (r.toolCallId.isNotEmpty) {
        _toolCallIndex[parentSessionId]?.remove(r.toolCallId);
      }
    }
  }
}
