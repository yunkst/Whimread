[根目录](../../CLAUDE.md) > **novel_app**

# Flutter移动应用模块

## 变更记录 (Changelog)

- **2026-10-05**: **死仓储方法清扫（16 个方法 / 44 处声明）+ test/verification 重复测试归并**。以「带接收者的调用点」重新核验（避免把声明行/类内裸调用误计为调用），确认 16 个方法零生产调用：clearMemoryState / countByScenario / findByContent / deleteAllCharacters / deleteMessagesBefore / getMessageCount / touchSession / getBookshelves / getNovelCountByBookshelf / getCachedChaptersCount / getForParagraph / getVersionById / getVersionCount / getAllRelationships / deleteRelationship / updateRelationship——接口+实现一并删除（44 处），连带清理 4 个随之失效的 import 与 1 个 `Random` 字段。对应测试按"保留行为断言、删除对已删方法的断言"改写（如 atomic 测试改用 `listMessages` 断言条数、版本测试改用 `getVersions`），而不是整块删文件。**一处重要修正**：初版把 `createRelationship` 也列入删除，执行前发现它是 `character_relationships` 表在 lib/ 里**唯一的写入口**（删后只剩 `getGraphSnapshot` 读路径，且区间重叠等核心逻辑将无法测试）——已恢复，保留「表可写 + 读路径可测」的完整性；`getChaptersCacheStatus` / `getRevision` / `upsertByDomain` 同样因存在类内裸调用而保留。另将 `test/verification/custom_novel_fix_verification_test.dart` 与 `test/bug/custom_novel_init_failure_test.dart` 的重复用例归并：两条存活的「空章节」用例移植进 bug 测试后删除整个 verification 目录（其中「普通小说走 API 路径」用例早已 skip——依赖已移除的 `ApiServiceWrapper.getChapters`）。analyze 0 告警。

- **2026-10-05**: **同款病灶普查 + 四个实锤 bug 修复（竞速类系统性问题收口）**。按"锚点病灶"模式（多写入方竞速 / 双真理源 / 静默守卫 / 标志位管时序 / 注释性不变量 / 零覆盖 / 探针测试转正）普查 providers + services + controllers 六个子系统，修复四处实锤缺陷。①**上下文压缩预剪枝改写落点错一格**（`scenario_session_chain.dart`）：marker 插入头部使压缩后索引为 `压缩前 index - cut + 1`，代码误用 `- cut` —— 应裁剪的超长 tool 结果永远没裁，反而改坏它前一条消息；内存与 DB 同步写同一错值，测试长期不可见（代码注释曾自述该 off-by-one"属 P1 范围外不修"）。修复后补回归测试（构造 user+assistant+tool 链，断言两条 tool 被精确改写、assistant 不被波及），并**验证该测试在旧代码下确实失败**（`期望'精简后的 T1' / 实际'原始超长工具结果'`）。②**章节内容被过期抓取覆盖**（`reader_content_controller` + `reader_state_providers`）：loadChapter 的秒级抓取 await 期间滚动切章会写入新章内容，旧抓取落地后无条件 setContent 把 A 的正文写进 B 的状态（B 标题下显示 A 正文），下游守卫比较的是被污染后的 currentChapter 挡不住。新增**加载世代号**（`setCurrentContext` 自增并返回，异步回写经 `finishLoad`/`failLoad` 校验，过期世代直接丢弃），补 4 个 notifier 单测。③**拼接期间导航把旧章串进新视图**（`reader_concat_controller`）：append/prepend 的 await 之后只查 `_isMounted`（导航复用同一 State 恒真），旧章落地会拼进新视图并经当前章检测把旧章写成 lastReadChapterIndex（进度被污染）——新增导航世代号 `resetForNavigation` 自增、两个 await 后各校验一次。④**日志上报退后台崩溃**（`log_reporter_service`）：flush 上传期间 `setEnabled(false)` 清空缓冲区，恢复后 `removeRange(0, batch.length)` 越界抛 RangeError，异常经 unawaited 的 Timer 回调与退后台钩子逃逸——加长度守卫。⑤**PreloadService 丢失唤醒**：`_processQueue` 开头 `if (_isRunning) return` 静默丢弃再投递请求，resume 撞上在途抓取（返回 busy → 任务放回 → break 退出）后无人重启，队列整段会话搁浅——改为 `_wakePending` 记录并在循环退出时重投。⑥**测试债清理**：三个 preload 探针文件剥除 19 处 print 调试残留（保留其真实行为断言——它们并非纯化石，删掉会削掉安全网），其中两个"只验证不异常"的测试补上真断言；headless_webview 的"高优先级可抢占"假绿测试（只断言 `isNotNull`）改为显式 skip 并标注为已知覆盖缺口，让缺口在 CI 可见而非被绿灯掩盖。analyze 0 告警，全量 2190 测试通过。

- **2026-10-05**: **章内阅读位置重构：几何层单一真理源 + 锚点写入时序修复（治"重进回到章首"）**。诊断确认偏差主因不在偏移计算，而在时序：重进章节的首帧（offset≈0，视口顶是分隔线）就会采样到「第 0 段 0 比例」，且控制器每次新建、节流时间戳为 epoch → 立即落库，与恢复的 DB 读竞速——读到覆盖值就"恢复"到章首；即使读赢，退出兜底也会把内存里的 p=0 写回。修复分两层。**① 采样窗口**：进入页面后窗口关闭，直到用户真实滚动（offset>0 且非恢复跳转）或恢复成功落位才打开；窗口关闭期间不采样不落库，重进不滚动就退出 = 零写入，离开时存好的锚点原样保留；显式切章（`resetForNavigation`）同样关窗并清内存锚点，退出兜底不会把旧章位置写进新章会话。**② 几何层单一真理源**：新建纯 Dart `ReadingGeometry`（`lib/utils/reading_geometry.dart`），把散落三处的换算收口——段落高表（逐章逐段实测高 + 分隔线高，块形状同步时同 URL 同段数保留实测、段数变化/内容替换/字号变化失效）、扁平索引 ↔ (章节, 段落) 映射（替代控制器三份手写游标循环）、锚点 → 全局内容偏移（表驱动前缀和累加，未实测段按块内均高兜底）。滚动采样喂表（`_sampleListItems` 顺带 ingest），恢复第一跳从「相邻两三个样本的线性外推」（段落高度差异大时能差好几屏）改为按表累加；`estimateJumpOffset`/`_nearestOther` 及其测试随之外推路径一并删除。**新增 13 个几何层单测**（形状同步保留/失效语义、扁平映射与显示层序列一致、表驱动偏移精确可验、兜底与边界），补上此前阅读器几何逻辑零覆盖的最大缺口。已知边界（未动）：`_knownBlockHeights`/`_blockStartOffsets` 仍服务章检测与窗口回收（独立关注点，带采样/推导/兜底三层，合并进几何层留待下一步）；恢复首跳在整块零实测时仍用兜底高（首次校正后即精确）。analyze 0 告警，全量 2185 测试通过。

- **2026-10-05**: **死代码与重复实现大清理（约 -3400 行）**。四个并行参考分析（UI 层 / 服务层 / 数据层 / 依赖·资产·测试）+ 全仓逐符号 grep 复核后删除：①**已下线的备份功能整链**——3.2.0-preview.6 删了备份管理页却遗留服务层（`BackupService` 815 行 + 4 个备份/恢复弹窗 + `ApiServiceWrapper` 4 个 `/api/backup/*` 方法 + `backupServiceProvider`），且私有仓后端已无对应端点；顺带 `novel_api` 生成包（70 文件）+ openapi 流水线（config/脚本/文档/regenerate-flutter-api 技能）成为孤儿一并移除，`novel_api` 全仓 0 import。②**失效入口与脚本**——两个 OCR PoC 调试入口（引用的 `tool/ocr_test_assets/` 已不存在，自 2026-09-08 起不可运行）、`tool/` 下 10 个一次性 codemod 与断链脚本（migrate_dify_* 指向已删除的 dify_service、convert_checkpoint/inspect_safetensors 指向已删除的 conversion 模块）、`test/helpers/safetensors_fixture.dart`、`assets/database/migration_v4.sql`。③**9 个 pubspec 依赖**（cupertino_icons/equatable/html/ffi/yaml/jinja/built_value/built_collection/built_value_generator + 未激活的 riverpod_lint），均 0 import。④**逐符号死代码**——chatForJson/chat 阻塞调用链（连带整个 json_utils.dart 失去唯一调用方）、`isRetryableStatus`、4 个仓储死方法对（getAllOutlines/deleteOutline/findMessageByToolCallId/updateRelationship/getRandomPromptText/getRandomTag/isLocalChapter 双副本）、`bookshelfCacheStats`、`localDreamEngineStateProvider`+`statusStream`、新手引导 4 个从未被读写/标记的 per-场景引导标记子功能（`mark*GuideShown`/`resetOnboarding`/`guide_*` 持久化键/字段）、惰性对话框动画配置机制（`DialogAnimationConfig` 全部字段存储后从未读取）、onboarding 之外的 20+ 个零引用方法/常量/getter、`SavedTagGroup` 模型。⑤**重复实现收口两处**——下载+SHA256+原子替换三函数在 `AppResourceManager` 与 `OcrModelDownloader` 逐行相同（收口为 `verified_downloader.dart`，重试与日志文案留在各自调用层）；关系图 `_NodeWidget`/`_EdgeWidget`/`GraphNode` 在整页与视图组件逐字重复（提升为公开 `GraphNodeWidget`/`GraphEdgeWidget`，整页复用）。⑥**test/** 重新纳入 analyze**——2026-08-05 的「39 error 死测试」早已修完，本次修复剩余 109 条 lint 后永久移除 `test/**` 排除项（CI `--no-fatal-infos` 全绿），未来死测试将直接被分析器拦截。⑦CLAUDE.md 与 pubspec 中指向已删代码的失实段落同步修正。analyze 0 告警，全量测试通过。

- **2026-10-04**: **文字游戏打字机「吞字」修复：流结束后补发被节流扣住的尾字**。用户反馈「文本游戏存在吞字现象，完整内容要等本轮 loop 结束才能正常展示」，怀疑是参数流式提前显示、完整调用后未正确渲染。先用探针用例走真实链路坐实（分片 LLM 流 → 对比最后一次 `ToolArgDeltaEvent` 与工具完整参数）：**第一帧后追加 8 字的末块被 12 字符节流扣住，打字机停在半句**——机制：`emitStreamableToolArgDeltas` 按「≥12 字符增量」节流且只在 delta chunk 里调用，**流结束后无补发**，末块（不足阈值的一截，最多 11 字符或整块）永远发不出去；而工具执行后到回合结束之间没有任何机制用完整参数回填直播画面（pending 段按设计跳过 narrate/speak），只能等 AgentDone 定稿投影——与用户观察完全吻合。修复：新增 `flushStreamableToolArgs`，在**工具执行前**（assistant 消息入链后）按流结束后的完整参数补发一次（仅在确有缺口时 emit），打字机即时完整；同时记 `流式参数收尾: <工具>, 流式期间已发 X 字, 完整 Y 字`（tag `arg_stream_flush`）——现场反馈日志从此可直接佐证这类问题（此前该路径零日志，现有日志无法作证，这是用户「日志能否有线索」的答案）。测试：探针转正为 `agent_loop_arg_flush_test` 4 用例（末块不足阈值补齐 / 参数整块在收尾帧才到、流式期间一字未发 / 已发全不重复发 / speak 同享），并验证了修复摘除后测试失败（回归有效）；顺带确认未破坏既有增量流式契约（`agent_loop_tool_arg_delta_test` 等 116 用例通过）。analyze 0 告警。

- **2026-10-04**: **文字游戏「AI 模型」入口改为选模型（不再是点开就一个说明弹窗）**。用户反馈「AI 模型配置好奇怪，点开就一个弹窗，按道理应该是让用户选择模型的」。根因：该入口（游玩页「更多」菜单 + 管理页 AppBar 调参图标）挂的是**场景级自配 LLM 覆盖**弹窗（`AgentScenarioConfigDialog`），而发布包注入 `BACKEND_BASE_URL` 走托管模式——API Key 在服务端、场景级自配机制不生效，弹窗只能显示一段「托管模式已启用」说明，用户点开什么都选不了，是条死胡同（与设置页已有的「AI 模型选择」、Agent Chat 里的模型切换 chip 割裂）。修复：两个入口改为直开 `showAgentModelPickerSheet` 模型切换抽屉（目录来自 `GET /v1/models`，选中写 `managed_model_selection`，全局单值对所有 Agent 场景生效），入口文案从「AI 模型配置」改为「AI 模型选择」以免名不副实。方向上与并行进行中的「用户自配 AI 供应商模式整体移除」重构一致（managed-only），因此未保留按 `kHasBundledBackend` 分流的自配分支。配套：`AgentModelPickerSheet` 由私有类转公开（便于测试直接驱动），新增 `model_picker_sheet_test` 3 用例（目录渲染含相对基准消耗倍数与选中态 / 点选写入并关抽屉 / 目录不可达的空态与重试）。analyze 0 告警，文字游戏 + agent_chat 组件 104 用例通过。

- **2026-10-04**: **文字游戏「重新开始」：保留设定，回到开始游戏之前**。游玩页 AppBar「更多」菜单新增「重新开始」（`isEmptyGame` 时隐藏——没开局没有可重开的剧情），确认弹窗如实告知「设定保留、剧情不可恢复、运行中会先中断」。实现：控制器 `restartGame`（复位 `_cancelRequested`/`_autoNudgeCount`/`_wasRunning` → `ScenarioSession.clearConversation()` → `_reproject`）——`clearConversation` 是现成原语（内存消息链 + `chat_session` 消息表一并清空，运行中先取消当前回合；`cancel()` 会摘掉 `_agentSub` 事件订阅，残留 loop 软中断期间的迟到 ToolCallEnd/AgentDone 事件不会写回清空后的会话）；**清的是剧情消息不是游戏行**，会话 id 复用，设定全部保留（世界观/开场/参战名单/玩家角色/规则/世界线，含游玩期 `update_game_state`/`create_character` 的演化）——与回溯重选「设定演化不随剧情回退」同一语义。游玩页动画记账（`_settledRollIds`/`_settledChoiceIds`/`_seededTranscriptLen` 等）在清空前复位：否则空链先走「缩短重算」分支把播种长度钉在 0，新一局内容不会按新到访重播动画。已知边界：取消后旧 loop 收尾窗口内（LLM 流未断完的几秒）立即「开始游戏」，输入会被服务层 A 方案排队进濒死 run 而静默丢弃——这是「停止后立即输入」同款的既有竞态（56928895 同族），非本特性引入，范围不扩大。测试：新增 `text_game_play_restart_test` 集成用例（真实链路：控制器 → ScenarioSession → 内存 DB；断言扉页回归/内存与 DB 剧情清空/游戏行与设定原样/重开后再开局正常；autoDispose 控制器在测试中需 `container.listen` 保活）。analyze 0 告警（文字游戏目录定向；全仓 analyze 被并行会话的章节搜索重构 WIP 短暂阻塞），text_game 相关 90 用例通过。

- **2026-10-04**: **AgentLoop 审查清理（终止工具/补充注入跟进）**。对文字游戏三连修复（78810a88/56928895/714f3a16）做中文规范代码审查后的 `[仅供参考]` 清理：①补充注入 drain 逻辑（轮顶 `pendingInjections` 与终止工具命中后两处）提取为 `drainSupplementaryInjections` 闭包——原先两处各写一遍「拉队列 → 过滤空白 → append messages → 记日志」，且过滤位置不一致（循环内 skip vs 先滤再加），提取后行为统一，日志签名与 tags 分支保持不变（现场排障靠签名区分注入时机）；②并行派发路径的终止工具检查改用 `call.name`（原硬编码 `'dispatch_subagent'` 字面量），`Future.wait` 处把工具名与结果配对成三元记录返回——顺带修正了改用 `call.name` 时暴露的闭包作用域问题（`call` 在 `map` 闭包外不可见），`Future.wait` 保持原序返回，append 顺序不变；③`_executeSingleTool` 两段矛盾文档块（旧文档仍写「统一返回构造好的 ChatMessage」）合并为一段，并写明成功标志（`!result.containsKey('error')`，经 ToolCallEndEvent 落库为工具状态）是「调用是否失败」的唯一真理源，供下游投影器等直接读状态；④`agent_loop_terminal_tool_test` 头注释补上 56928895 新增的第 4 例。analyze 0 告警，全量回归 2200 通过（`subagent_runner_prune_test` 并发时序偶发，单独复跑通过，与本次改动无关）。

- **2026-10-04**: **文字游戏失败调用过滤补齐直播侧，判定收敛到持久化状态单源**。对文字游戏三连修复（78810a88/56928895/714f3a16）做中文规范代码审查，发现 `[建议修改]` 一处：714f3a16 只修了定稿投影，**直播打字机不滤失败调用**——narrate/speak 的台词在 LLM 参数流式阶段就经 `ToolArgDeltaEvent` 打出，失败要等工具执行才知道，游玩页控制器收到 `success=false` 的 `ToolCallEndEvent` 时直接忽略（只处理 Retry/Reasoning/ToolCallStart/ArgDelta），失败块与重调块会并存到回合 finalize 才被整体清掉（玩家看到失败台词先出现、回合结束又消失）。修复：投影器新增纯函数 `dropFailedStoryStreamingPart`（与 `isFailedToolCall` 同源语义；成功块与非叙事工具原样保留、生图/骰子失败态本身是信息不剔除；真实 id 帧晚于最后一个参数帧时打字机块仍挂在 `call_N` 占位上，按同名 + 占位 id 兜底剔除——占位 id 由 SSE 聚合层按 `call_$index` 合成纯数字后缀，正则 `^call_\d+$` 精确匹配，不误删供应商下发的真实 id），控制器在 ToolArgDelta 分支前加 `ToolCallEndEvent` 分支（按 runId 过滤，无变化返回原列表不触发 setState）。顺带收敛 `[仅供参考]` 双真理源：`isFailedToolCall` 从「解析结果 JSON 找 error 键」改为直接读持久化状态 `AgentToolStatus.error/rejected`——已核实两者严格同源（三处 `ToolCallEndEvent` 构造点全部透传 success；`rejected` 语义「已取消」同为"没演成"），UI 层不再复制执行器的错误约定。测试：投影器失败过滤用例改到状态语义（补 rejected 态、坏 JSON 不再参与判定）+ 新增打字机剔除 4 用例（精确 id 剔除 / 占位兜底 / 成功与非叙事工具保留 / 占位兜底不误删真实 id）。analyze 0 告警，全量回归 2200 通过。

- **2026-10-04**: **文字游戏重复渲染第三成因：校验失败的 speak 照样渲染成气泡**。用户 23:20 截图（两句几乎同文、背靠背的台词）与已修的"交选项后被续写"签名不符（无交替选项组），重新拉反馈日志定位：#11 未带日志（0 条），但 #10 的 300 条日志（同游戏 session 59）给出关键序列——GM 一轮一个工具，且 round 3 `speak` 报 `unknown_character`（角色不在参战名单）→ round 4 `create_character`（建虞欢卡）→ round 5 `speak` 同文重调成功；text_game 场景无空响应/网络重试（12 次空响应全在 subagent）。**代码缺陷**：投影器渲染 narrate/speak 不判断工具成功与否，失败的调用照样进剧情流——"失败版 + 重调版"同一句台词显示两遍，正是"重复渲染"，且终止工具/回合截断都覆盖不到（发生在回合中途、源头是工具校验）。修复：投影器新增纯函数 `isFailedToolCall`（完成态 + 结果 JSON 含 error；运行中/结果解析失败按未失败处理防误伤），narrate/speak 命中即跳过——失败尝试视为"没演成"，只渲染重调成功那次；插图/骰子例外（失败态本身是信息，照常渲染）。测试：投影器补 4 用例（speak 失败+同文重调只渲染一条 / narrate 失败不渲染 / 坏 JSON 与运行中防误伤 / isFailedToolCall 四态），analyze 0 告警，相关套件 617 通过。待定项：23:20 截图回合日志缺失（#11 上传 0 条），该成因是推断而非定谳；若复测仍出现双气泡，剩余候选为模型自发重复（工具结果 `{"ok":true}` 不回显内容），候选修复为 narrate/speak 结果回显已输出文本（待确认再做）。

- **2026-10-03**: **文字游戏自由输入丢失修复（终止工具 × 补充输入队列的竞态）**。用户报告「agent 完全看不到用户自定义输入」。链路排查：空闲输入走 `sendMessage` 新建 run（设定块 + 输入同条 user 消息，载荷正确）；**运行中输入走 supplementary inject 队列，而队列只在每轮 LLM 调用前 drain**——上一条引入的终止工具让回合在 present_choices 处立即结束，之后不再有任何轮次，排队中的玩家发言被 run 结束的 finally 清队**静默丢弃**（UI 里输入气泡还在、GM 毫无反应，且比旧行为更糟：旧代码 present_choices 后还有 2-3 个尾巴轮可 drain）。修复：**AgentLoop 终止工具命中后先 drain 一次补充队列**——有排队内容说明玩家在回合期间又发了言 → 注入 messages 并继续下一轮（GM 对新输入做出反应、重新收尾），队列为空才真正终止（接口文档同步补充该语义）。附带加固：`buildDynamicContext` 结尾加显式划界（`---` + "紧随其后的是玩家本回合的行动或台词"）——设定块与玩家输入在同一条 user 消息且块以"### 规则"列表结尾，输入无边界标记易被模型当设定数据忽略/误读。测试：terminal_tool 套件新增"终止时队列有补充输入 → 注入并继续回合，不丢弃玩家发言"（LLM 调用快照断言注入文本到达下一轮载荷、队列 drain 干净），场景测试补划界断言；analyze 0 告警，全量回归 2190 通过。

- **2026-10-03**: **文字游戏反馈 #10 修复：重复渲染根因（present_choices 非终止）+ 台词/旁白区分度**。用户反馈（3.2.0-preview.12 现场日志实锤）：①**重复内容重复渲染**——`present_choices` 只是提示词意义上的"结束回合"，AgentLoop 只认「本轮零工具调用」为终点，GM 交完选项后输出一句收尾语即触发 onNoToolCalls 的协议提醒（"你没调工具，请重新输出"），被迫把同一段剧情用工具重演一遍并**第二次调用 present_choices**（实测一回合 15 轮、双份剧情 + 双组选项）。修复分三层：**AgentLoop 新增 `AgentScenario.terminalToolNames` 终止工具机制**（默认空集零行为变化；本轮工具全部执行、结果入链后若命中终止工具且成功 → 立即 AgentDoneEvent，不终止于 error——让 LLM 纠偏重调；`_executeSingleTool` 返回值改 `(ChatMessage, bool)` 带出成功标记），text_game 声明 `{present_choices}`；**投影器回合关闭截断**（`projectGameTranscript` 内 `turnClosed` 标记：每回合首个 present_choices 之后同回合的旁白/台词/插图/判定/重复选项一律不渲染，历史脏会话重放即自愈，下一条玩家输入重开回合）；协议侧 present_choices 的 note 与工具描述已明示"调用后不要输出内容"。②**台词/旁白区分度不够**——渲染层 GameDialogueView 与 GameNarrationView 几乎同款（同字号同色无容器），且 speak 工具描述鼓励"可夹杂动作神态描写"。渲染上台词改为**对话气泡**（彩色角色名签 + 24px 头像 + surfaceContainerLow 底色圆角气泡、左上角 4px 话尾尖角，按文本收缩上限 0.82 屏宽），旁白保持无装饰阅读段落；协议上系统提示词规则 1 与 speak/narrate 工具描述改为「台词与描写严格分离：speak.text 只放直接引语，动作/神态/心理一律 narrate 单独输出」。测试：新建 `agent_loop_terminal_tool_test` 3 用例（终止/报错不终止/未声明场景行为不变）、`game_dialogue_distinction_test` 2 用例（气泡有装饰、旁白无装饰），投影器补回合关闭截断 2 用例；analyze 0 告警，全量回归 2189 通过。文档 docs/text_game.md 同步。

- **2026-10-03**: **文字游戏 UI 全面审核修复（1 协议缺口 + 2 状态缺陷 + 2 交互打磨）**。通读游玩页/管理页/投影器/组件/设定页全链路后修复五项：① **回合漏收尾自动补选**：回合协议「必须 present_choices 收尾」只是提示词约定，GM 演完剧情忘了给选项时回合正常 finalize，玩家端只剩自由输入框（onNoToolCalls 兜底仅覆盖零工具回合）。新增纯函数 `diagnoseTurnEnding`（最后一条玩家输入后「有剧情、无选项」判定）+ `shouldAutoNudgeChoices`（守卫：失败回合不补/玩家按过停止绝不重启/每条玩家输入至多补 1 次防无限续跑），游玩页控制器在回合 finalize 下降沿自动注入一条 kGameProtocolNudge 前缀消息（投影器跳过渲染）让 GM 补选项；发送/回溯时重置记账，cancelTurn 置取消标记。② **管理页「剧情推进中」徽标错挂**：text_game 场景会话是单例，isLoading 套到所有卡片——切玩别的游戏后每张卡都亮徽标；改按 ScenarioSession.sessionId == game.chatSessionId 精确归属。③ **首回合失败扉页丢失**：isEmptyGame 原要求 error == null，首回合网络失败后玩家掉进空白剧情列表且失去开始入口；去掉该条件（错误横幅叠加显示，开始按钮兼作重试）。④ **键盘弹出剧情流不贴底**：键盘收窄视口后末条内容被顶出屏幕，跟随状态（距底 480px 内）继续自动贴底（与内容增长共用 _followBottom），回看历史不打断。⑤ **流式空角色名**：speak 的 character 参数晚于 text 到达时先按旁白渲染（定稿投影与流式视图两处），不再出现只有空名字签的台词行；工具侧本就拒绝缺 character，此为流式过渡期与防御。测试：投影器新增 speak 降级 2 用例 + 收尾诊断/补选守卫 5 用例，新建 play 状态语义测试（isEmptyGame 4 用例），流式视图补空角色名用例；analyze 0 告警，全量回归通过。

- **2026-10-03**: **文字游戏新游戏扉页重构（开场页可滚动）**。游玩页空态原为 `Center > Column` 居中排版：开场情境是 agent 写的整段文本，超一屏即 RenderFlex 溢出（内容被裁切且不可滚动），且整段小号 outline 色居中文字排版观感差。抽出独立组件 `GameIntroView`（`lib/widgets/text_game/game_intro_view.dart`）：标题区（图标 + 游戏名）与开场卡（开场情境正文级排版为主体、世界观为分隔补充分区）放进 `SingleChildScrollView`（`LayoutBuilder` + `minHeight` + `IntrinsicHeight` + Spacer 实现"短内容垂直居中、长内容撑开滚动"），「开始游戏」固定在滚动区外底部始终可见可点；`_buildEmptyGame` 改为薄委托。新增 `game_intro_view_test` 3 用例（短内容渲染 / 长文本滚动范围与末尾可见性 / 空设定占位降级；注意 SingleChildScrollView 构建全部子节点，屏幕外文本也在树里，可滚动性须断言 maxScrollExtent 与视口内底边可见性而非 find 有无）。analyze 0 告警，text_game 全部 37 用例 + widgets/screens 目录 177 用例通过。

- **2026-10-03**: **文字游戏六期：概率判定工具 `roll_random_event` + 命运骰子卡（随机过程可视化）+ 二批入场动画**。① **概率判定**：GM 游玩时遇不确定性分岔（战斗能否获胜、行动能否成功、机关是否触发、随机遭遇）调用本工具：`events` 提交全部分支（2-6 个，必须含失败/意外分支）与相对权重（省略=1 等概率，宽容解析字符串数字），系统按权重归一化后随机抽取一个分支作为既定事实回填，返回值给出选中分支 + 各分支百分比 + 锁定提示（不得改写/重判，防掷骰作弊），每次判定落日志（分支/权重/结果）便于回溯。实现：纯函数 `pickWeightedEvent`（point 落点累加权重）+ 纯展示 `weightedPercent`；`TextGameScenario` 构造新增可选 `Random?` 注入（测试可复现），校验从严（缺 events/单分支/超 6 个/非正权重/缺 label 各自引导）；系统提示词新增第 9 条协议；游玩页幕后动作标签「正在进行概率判定…」。② **命运骰子卡**：投影器新增 `GameDiceRoll` 段（分支/百分比/选中从参数与 tool result 解析，`parseRollBranches` 复用 `weightedPercent` 归一化、`parseRollResult` 解成功/失败），控制器 pending 投影接入（live=true，结果一出即播不等回合结束）；新组件 `GameDiceRollView` 三态——判定中（骰子自旋 + 分支高亮轮转 + 边框呼吸辉光）、揭晓（1.8s 减速扫动，步数 3n+选中项保证落点即选中；选中分支弹簧放大过冲回落 + 主色辉光 + 骰子减速回正）、静态（历史回放/滚动重建不重播/判定中断/失败降级）；判定结果不直接渲染进剧情流，由 GM 照结果用 narrate/speak 演出。③ **二批入场动画**：选项组错峰入场（GameChoicesView 转 StatefulWidget，活动选项逐个上滑淡入 460ms；GameChoices 加 toolCallId 稳定身份，动画由输入区上方 composer 实例承担）、打字机光标（流式最后一段末尾闪烁竖块，定稿段不带避免流式→定稿二次动画）、玩家输入气泡上滑淡入（260ms）、插图占位 shimmer 流光 + 出图淡入缩放登场（AnimatedSwitcher 按 mediaId 记账）、运行状态条动态省略号。**动画纪律（全部动画统一）**：游玩页首次见到非空定稿链时播种（`_seedAnimationBookkeeping`：链内判定/选项 toolCallId 记为已播 + 记录链长度，回溯缩短时重新起算），动画只为本次到访新增内容播放，历史/滚动重建/页面重入永不重播。无 DB 迁移。文档 docs/text_game.md 同步。顺带修复：ask_user 在途改动给 NovelAgentService 新增 tokenFor 后 4 份手写 mock 未同步实现（scenario_session 系测试编译失败），补 `CancellationToken? tokenFor => null` 桩。analyze 0 告警；场景测试新增概率判定 5 用例 + 工具面 6→7（补 manual 策略断言），投影器测试新增 roll 段 6 用例，新建 game_dice_roll_view_test 7 用例 + game_segment_animations_test 12 用例（选项错峰/静态不重播/光标只在流式末段/输入气泡入场/插图 shimmer 与错误降级），全量回归通过。

- **2026-10-02**: **文字游戏五期：状态账本（add/remove 条目）+ 世界与剧情线 + 工具易用性改进**。① **update_game_state 账本化**：`arc` 覆盖式散文摘要改为 `add_facts`/`remove_facts` 条目账本（单条 ≤60 字、每目标 ≤8 条）——加事实不丢旧事实、过期状态显式退场（remove 按归一化包含匹配，未命中/超限在返回值引导 GM 纠偏）；currentState 按行存储，旧单行散文自然退化为单条目（无迁移）。② **世界与剧情线**：settings_json 新增 `worldNotes` 条目（target="world"），动态块独立小节每轮在场——任务/势力动向/未解悬念的持久锚点，压缩裁剪后主线不丢；游戏侧数据不进版本管理（变更痕迹在消息链）。③ **动态上下文**：近况/玩家状态逐条 `·` 渲染在档案之后（演出以账本为准）；提示词第 6 条改写为账本语义 + 正反例（掉血不记/致残记）稳定触发。④ **update_text_game 增量参战名单**：新增 add/remove_character_ids（与 character_ids 整体替换互斥；玩家角色不可移出）。⑤ **手动编辑**：角色编辑页补 speechStyle/currentState 字段（近况每行一条）；游戏设定 sheet/编辑页新增「世界与剧情线」。边界：角色基底（性格/来历/说话风格）GM 不可写，近况覆盖演出，基底仅手动编辑/写作助手改动（过版本）。analyze 0 告警；场景测试状态组重写（账本 6 用例）+ 执行器增量用例 + 仓库 worldNotes 往返，全量回归通过。

- **2026-10-02**: **文字游戏四期：统一模型（必绑小说共享角色卡）+ 角色卡版本管理 + 台词头像**。① **DB v53**：characters 加 speechStyle/currentState 列；新建 character_revisions 表（characterId/改后整卡快照/source/sourceRef/reason）。② **版本管理**：CharacterRepository 全写路径（create/update/头像变更）成功后自动追加快照版本（append-only）；rollbackToRevision = 写回快照 + 追加 rollback 版本（线性历史）；版本历史页（`character_revision_history_screen.dart`，来源徽标/原因/快照详情/一键回滚），入口在角色详情页与游戏设定 sheet 每个角色行。来源三元组覆盖全部写路径：手动编辑页/角色详情页（manual）、写作助手 create_character·update_character（writing_agent，工具新增可选 reason 参数）、文字游戏场景（text_game，reason 由 GM 给出）。③ **文字游戏必绑小说**：TextGameSource 仅 novel；settings_json 瘦身为 worldview（空回退 novel.backgroundSetting）/opening/rules/characterIds（参战名单）/playerCharacterId（玩家也是一张卡，occupation=身份、backgroundStory=目标），删除拷贝式 GameCharacter/GamePlayer；create_text_game 必传 source_novel_id + character_ids + player_character_id（全经小说归属校验）；系统提示词改流程（书架小说或 create_novel 建轻量壳 → create_character 落卡 → create_text_game 传 id）。④ **TextGameScenario**：factory 按参战名单加载角色卡（小说被删优雅降级）；动态上下文渲染共享卡（档案/说话风格/近况）；update_game_state 写角色卡 currentState（版本 source=text_game）；新工具 create_character（游戏内建卡自动入名单，同名复用）。⑤ **删小说检查绑定**：书架删除入口检测绑定的游戏，确认后级联删游戏（运行中先中断）。⑥ **台词头像**：控制器按参战名单建 名字/别名→avatarMediaId 映射，GameDialogue/打字机台词段经 AvatarMedia 渲染小圆头像。存量预览数据不做迁移（未发布版本）。analyze 0 告警；重写 text_game_scenario/executor/repository 测试，新增 v53 迁移测试 + character_revision 测试 + 投影器头像用例，全量回归通过。

- **2026-10-02**: **文字游戏增强：历史选项回溯重选**。游玩页历史选项组新增「回溯到这一步」（确认弹窗）：删除该选择点之后的玩家输入及全部后续剧情，回到该节点重新决定（重选/换选/自由输入均可）。实现：投影器给历史 `GameChoices` 记录锚点 `rollbackUiIndex`（其后玩家输入在 UI 消息链中的索引；跳过型系统文本不产生锚点，活动选项 null 不可回溯）；控制器 `rollbackToChoices` 复用 `session.rollbackToMessage`（运行中先取消，partial 随切尾删除，内存+DB 同步重写）；`GameChoicesView` 增 `onRollback` 入口（历史选项组专属）。边界：设定演化（arc/stateNote）不随剧情回退；被删消息上的未完成生图任务完成时按 toolCallId 定位失败安全 no-op。文档同步。analyze 0 告警，投影器新增锚点用例，测试通过。

- **2026-10-02**: **文字游戏三期：「GM 思考」开关（可选幕后展示）**。① **思维链透出**：`LlmStreamChunk` 增 `reasoningChunk` 字段（`chatStreamWithTools` 此前在解析层丢弃 `delta.reasoning_content`，现保留并进 `.where` 过滤）；新事件 `ReasoningDeltaEvent`（agent_loop 原样透出，与工具白名单无关，不入 streamingResult/消息链），4 个 exhaustive switch 同步（Session/Projector 均 no-op）。② **游玩偏好**：`gmThinkingVisibleProvider`（StateNotifier + PreferencesService 持久化，全局默认关）。③ **控制器**：消费 ReasoningDelta（本局 runId 过滤，实时累积 gmThinking）与 ToolCallStart（语义化幕后动作标签 gmAction："正在描写旁白…"/"林昭 正在说话…" 等；动作开始即清思考防跨轮堆积），Retry/finalize 一并清理。④ **游玩页 UI**：AppBar 心理学图标切换（默认关），开启后剧情流尾部渲染「GM 幕后」块（思维链 italic 文本 reverse 滚动保持最新可见 + 当前动作行）。约束：思维链不落库不进消息链，仅实时展示，离开页面/回合结束不可回看；仅支持 reasoning_content 扩展的模型，无则区域为空。文档同步。analyze 0 告警，新增 reasoning 发射用例，全量测试通过。

- **2026-10-02**: **文字游戏二期：状态回写 + 缓存友好上下文布局 + 设定手动编辑**。① **上下文布局重构**：`AgentScenario` 新增 `buildDynamicContext` 钩子（默认空由 CleanupMixin 提供），`NovelAgentService` 两条路径（sendMessage/resumeFromMessages）把场景动态上下文拼在载荷最后一条 user 消息前缀（仅运行时载荷不落库）；`TextGameScenario` 据此拆分——system prompt 瘦身为静态协议（GM 身份+输出协议+设定指针），设定数据（世界观/角色档案含 arc/玩家 stateNote/规则）每轮新鲜渲染到请求尾部：静态前缀+append-only 历史可命中 prompt cache，设定变更不再使缓存前缀失效。② **新工具 `update_game_state`**（text_game 场景第 5 个工具）：AI 在角色/玩家发生重大持久变化（立场质变/重伤/关键物品/突破等级）时回写状态摘要——patch `GameCharacter.arc` / `GamePlayer.stateNote`（基于最新 DB 设定 merge，只改目标字段；200 字限长；未知角色/超长报引导错误），下一轮动态块即生效，治长游戏角色弧光/等级漂移。③ **设定手动编辑**：查看 sheet 底部「编辑设定」进全屏编辑页（`text_game_settings_edit_screen.dart`，标题/世界观/开场/玩家含状态/规则/角色列表增删改全字段），保存后下一轮生效；sheet 展示角色近况与玩家当前状态。无 DB 迁移（arc/stateNote 为 settings_json 内新字段，fromJson 容错旧数据）。文档 `docs/text_game.md` 同步。analyze 0 告警，场景测试重写（静态/动态断言拆分 + 状态回写 4 用例），全量测试通过。

- **2026-10-02**: **文字游戏（互动小说）功能**。新玩法：agent 扮演 GM 按设定输出旁白/台词/场景插图，玩家点选项或自由输入推进剧情；游戏可改编自书架小说或自定义设定，创建入口在小说写作助手对话。架构：① **text_game AgentScenario**（一个游戏 = 场景下一个 chat_session，持久化/压缩/hydrate 全复用；同刻只玩一局，切局 adoptSession 自动存档）；回合协议 = `narrate`/`speak` 工具输出剧情（禁裸文本，onNoToolCalls 协议提醒兜底）+ `present_choices`(2-4) 收尾 + `create_scene_image` 异步生图，设定每回合常驻 system prompt（factory 每轮重载）。② **打字机流式**：`AgentScenario.streamableToolNames` 白名单 + AgentLoop 在 tool_call delta 累积中经宽容提取器（半截 JSON 解 text/character）节流 emit 新事件 `ToolArgDeltaEvent`（4 个 exhaustive switch 同步）；text_game 运行统一 runId=sessionId 打标防跨场景污染。③ **异步生图** `TextGameImageService`（校验+共享选取器 `image_model_picker` 选模型+入队立即返回；后台串行链完成后 `updateMessageContent` 把消息链 tool 消息改写为 create_images 同构结果 + onChanged 广播；游玩页 `session.updateToolMessageContent` 同步内存链防 compaction 覆盖）。④ **游玩页全新独立页面**（`lib/screens/text_game/` + `lib/widgets/text_game/`，零复用聊天壳）：投影器（消息链→GameSegment：旁白/台词/插图/选项/玩家输入，最后一条选项可点、精确命中标已选）、autoDispose 控制器（订阅 scenarioSessions 状态 + ToolArgDelta 打字机 + 生图完成联动）、玩家输入统一走 sendMessage（运行中走 supplementary inject）。⑤ **创建工具**：`create_text_game`/`list_text_games`/`update_text_game`（TextGameExecutor，双行落库 chat_sessions+text_games）；系统提示词加「文字游戏」探讨→确认→创建流程。⑥ **UI**：底部第 2 个 Tab 管理页（列表/进行中徽标/空态引导/新建预填草稿开写作助手）；`ScenarioInfo.showInChatMenu=false` 从通用聊天场景菜单隐藏；游玩页菜单可开 AgentScenarioConfigDialog 绑 LLM。DB v51→v52 `text_games` 表（settingsJson 结构化设定，删除级联清 session）；`_buildScenarioContext` 异步化（按 sessionId 反查游戏 + 游戏场景不注入阅读上下文）。文档见 `docs/text_game.md`。analyze 0 告警，新增 8 个测试文件（迁移/仓库/提取器/流式事件/场景/执行器/生图服务/投影器，另改 agent_tools_test 工具数断言 27→30），全量测试通过。

- **2026-09-25**: **Local Dream 产物从 v2.8.1 APK 提取完成，发布停在 tcb 登录**。用户提供 `LocalDream_armv8a_2.8.1.apk`（54MB，与源码同版本）：解压提取 `libstable_diffusion_core.so`（**11.1MB**，已放入 jniLibs——下次构建 APK 增量即此数）+ QNN 运行库 **20 个 .so 共 131.9MB**（暂存 `tool/app_resources/qnnlibs/`，V68/69/73/75/79/81 全架构）。manifest 采用**合并策略**而非重新生成（拉取线上 → 仅追加 local_dream_qnn 条目，保留已发布 ui_fonts/sd_engine 的原 sha256），产物 `tool/app_resources/dist/manifest.json` 就绪。`publish_resources.dart` 已扩展 `--qnn-dir/--ld-engine-so`。用户 `tcb login` 后**上传全部完成并线上验证通过**：manifest.json 含 `ui_fonts`/`sd_engine`/`local_dream_qnn` 三组资源，抽查 `libQnnHtp.so` sha256 匹配、引擎 URL（gradle `-PlocalDreamEngineUrl=` 用）HTTP 200 可达。功能状态：重新构建后引擎二进制 ✓；下载 SDXL/NPU 包首次启动自动下载 131.9MB QNN 运行库（测试页有进度条），sd15cpu 包无 QNN 依赖可直接用。
- **2026-09-25**: **QNN 运行库改运行时下载 + 引擎构建期自动获取（减包）**。用户反馈"引擎未打包即不可用"不可接受且要求避免 APK 膨胀。平台判定：引擎是 **exec** 可执行文件，Android 10+ W^X（targetSdk 35）禁止 exec 私有目录文件 → 不能像 libsds.so（**dlopen** 语义）那样运行时下载，必须留在 APK；QNN 库是引擎子进程 **dlopen** 的 → 与 libsds 同语义，可运行时下载且是体积大头。改动：① QNN 库出包 → `app_resource_manager` 统一 manifest 新增 `local_dream_qnn` 资源（多 .so + sha256 + 重试），`engine_manager._ensureQnnRuntime` 首次启动 NPU 类型时按需拉取（`ensureStarted` 加 `onQnnProgress` 透传），`LD_LIBRARY_PATH` 指向 `dynamic_resources/local_dream_qnn/`；`isQnnAssetsAvailable`（assets 查询）改 `isQnnRuntimeReady`（本地目录检查，不触发网络），MainActivity 移除 prepareQnnLibs/hasQnnLibsAssets 通道方法与 assets/qnnlibs 目录。**manifest 未发布前 sd15cpu 包（纯 MNN 无 QNN 依赖）完整可用**。② 引擎 .so 加 Gradle task `downloadLocalDreamEngine`（`-PlocalDreamEngineUrl=` 驱动，本地已有则跳过），消除手动放置。引擎测试页：QNN 行改"已下载/未下载（启动时自动下载）"语义 + 下载进度条。docs/local_dream_engine.md 同步（含 exec vs dlopen 约束说明）。analyze 0 告警，全量 2071 测试通过。
- **2026-09-25**: **删除生图死代码（ComfyUI 托管遗留）**。`ApiServiceWrapper` 删除三个零调用方的 ComfyUI 遗留方法：`getText2ImgModels`（GET /api/models 的 text2img 节）、`submitText2ImgTask`（POST /api/text2img/generate）、`submitImageToVideoTask`（POST /api/image-to-video/generate multipart）——全部随 2026-09 生图客户端化下线。保留 `fetchText2ImgImage` / `fetchImageToVideoVideo`（`media_proxy.resolve` 仍用其为存量 `source=text2img/imageToVideo` 媒体回源），section 头加 TODO 标注清理条件（存量媒体清零后连同 `MediaSource.text2img/imageToVideo` 与 resolve 分支一并删）。`build_runner` 重新生成 8 个 .mocks.dart（移除陈旧 override、补齐缺失成员）。analyze 0 告警（仅 2 个无关历史 info），test/unit + test/bug 全量 2098 测试通过。
- **2026-09-25**: **Local Dream 集成代码评审修复（1 崩溃 + 4 应修 + 5 瑕疵）**。P1：引擎测试页 `build()` 内调 `_applyModelDefaults` → 内部 `setState` 触发 during-build 断言崩溃（有就绪模型包时一进页即红屏），改为纯字段赋值（onChanged 路径由外层 setState 包裹）。P2：① zip 解压（GB 级目录解析+流式拷贝）从 UI isolate 移入 `Isolate.run`，close 改 `closeSync`（isolate 内禁 await void）；② 两个生图后端逐字复制的 `_generateOne` 上提到 `LocalDreamClient.generateAndWait`（进度钳制/error 映射单一实现）；③ `isQnnAssetsAvailable` 原先调 `prepareQnnLibs`（查询带解压副作用），Kotlin 侧拆出纯查询通道 `hasQnnLibsAssets`（仅 list assets）；④ 目录导入的模型包（sourceUrl 空）失败后"重试"走 startDownload 必再失败——failed 菜单按 sourceUrl 门控隐藏重试，且导入逻辑从 UI 下沉为 `LocalDreamModelPackDownloader.importPackDirectory`（建行→拷贝→v3→config 合并→ready/failed，UI 只选目录与提示）。P3：`cancelAndDelete` 补删包目录外的 `<dir>.zip.part` 孤儿；`_applyPackConfig` 去掉未用 `type` 参数；`buildEngineArgs` 从列表字面量内 throw 改前置守卫（并修回归：lib_dir 仅 QNN 类型携带，sd15cpu 给了 runtimeDir 也不带）；client 的 Timeout/Socket/Http 连接错误三连 catch 两处重复提取为 `_connectionError(e, hint:)`。analyze 0 告警（仅 2 个无关历史 info），全量 2028 测试通过。
- **2026-09-25**: **生图尺寸改按 Local Dream 预设比例（移除像素指定）**。SDXL/Anima 在引擎端是固定 1024 画布 + `aspect_ratio` 合成重绘裁切（Local Dream AdvancedSettingsDialog 快捷项 `1:1/3:4/4:3` + 任意 w:h），SD1.5 恒为原生 512（非原生分辨率需独立 resolution patch + 启动参数挂载，本期未做）——模型条目的 defaultWidth/Height 透传像素只会踩坑（SDXL 被强制、SD1.5 NPU 报错）。改动：`LocalDreamGenerateRequest`/`ImageGenerationRequest` 加 `aspectRatio` 字段（像素后端 local_sd 与 SD1.5 忽略）；embedded 后端 submit 改用**包类型原生画布**（`type.generationSize`），不再读模型像素，SDXL 透传 aspect_ratio、SD1.5 不发该键；remote 后端同步透传；`create_images` 工具加可选 `aspect_ratio`（正则校验 w:h 格式，非法返回 invalid_aspect_ratio 引导），schema 注明仅 SDXL 生效；引擎测试页"尺寸"改为比例下拉（SDXL 三预设/SD1.5 显示固定画布）。测试：embedded backend 断言 SDXL 透传 16:9 + 1024 画布且模型像素被忽略、SD1.5 恒 512 无该键。
- **2026-09-25**: **模型目录对齐 Local Dream + 下载/测试体验同款化**。模型分发从"占位多文件 catalog"重做为 **Local Dream 同款真实目录**（逐条移植 `ModelRepository.kt` v2.8.1）：SDXL NPU 4 款（Illustrious v16/DMD2、CyberRealistic v10/DMD2，仅 8 Gen 3+ SoC 可见）+ SD1.5 NPU 5 款 + SD1.5 CPU 5 款，全部为 **HuggingFace 预转换 ZIP**（`xororz/sd-qnn`/`sdxl-qnn`/`sd-mnn`），无需 App 内转换。`model_pack.dart` 重写：`LocalDreamPackEntry`（zipUri/approximateSize/默认 prompt+negative/`{soc}` 占位）、`chipsetSuffixForSoc`（SM8450→8gen1、SM8550 系→8gen2、SM*→min，逐字对齐）、`sdxlCapableSocs` 门控、`catalogForSoc(soc)`；删除 catalog.json 资产与多文件 manifest 解析。`model_pack_downloader.dart` 改 **ZIP 全链路**（对齐 Local Dream ModelDownloadService）：.part+Range 断点续传（字节级节流进度）→ archive 包 `InputFileStream` 流式解压（GB 级不进内存，basename 防 zip-slip）→ NPU 包打 `v3` 标记 → 读包内 `config.json` 合并 steps/cfg/negativePrompt（DMD2 蒸馏模型）→ 必需文件校验置 ready；`createDownloadingRow(entry:, zipUrl:)` 预填目录条目的负向词/描述/体积。下载页重做：三分组列表（SDXL·NPU / SD1.5·NPU / SD1.5·CPU）+ HF/HF Mirror 源切换 + SoC 探测（device_info_plus socModel，API<31 视为无 NPU）+ 已下载✓/下载中进度条/上次失败原因。引擎测试页重做为 **Local Dream 生成页同款**：完整参数表单（提示词/负向词/步数/CFG/调度器 dpm|euler|euler_a|lcm/seed/固定尺寸）+ 逐步预览（`show_diffusion_process` + `preview_format:jpeg`，progress 事件带中间图，保留最近 8 帧 gaplessPlayback）+ 完成图与耗时；`LocalDreamGenerateRequest` 加 `scheduler`/`showDiffusionProcess`/`previewFormat`，`LocalDreamProgressEvent` 加 `previewBytes`。测试更新：catalog 14 条断言（分组/SoC 过滤/URL 芯片后缀）、ZIP 全链路（zip 构建→下载→解压→v3→config 合并→ready）、404/空 URL/取消删除；analyze 0 告警（仅 2 个无关历史 info），全量 2027 测试通过。
- **2026-09-25**: **Local Dream 嵌入式引擎（方案 A：可执行子进程 + localhost HTTP）**。经作者授权把 Local Dream 推理引擎嵌入 App，单机离线 NPU 生图。Android：Manifest 加 `EXECUTE_PRIVATE_BINARY`、gradle `jniLibs.useLegacyPackaging=true`（引擎是伪装 .so 的可执行文件，Android 10+ W^X 禁止 exec 私有目录，必须 installer 解包到 nativeLibraryDir，故不能像 libsds.so 动态下载）；MainActivity 加 `engine` 通道（`getNativeLibraryDir` + `prepareQnnLibs`：assets/local_dream/qnnlibs 解压到 filesDir/local_dream_runtime，rootBundle 无法枚举资产目录故须 Kotlin 侧 list）。新服务层 `lib/services/local_dream_embedded/`：`model_pack.dart`（sd15cpu/sd15npu/sdxl 三类，必需文件清单来自 RemoteProtocol.kt；catalog/manifest 解析）+ `engine_manager.dart`（探测降级、参数相同复用进程/不同重启切换模型、poll /health 120s、stdout/stderr 转发应用日志、`buildEngineArgs` 纯函数可测）+ `model_pack_downloader.dart`（多文件 .part+Range 续传、聚合进度写 image_models 行、齐全校验置 ready、`importFromDirectory` 目录导入、cancelAndDelete 清包目录）。`ImageModelBackendType` 加 `localDreamEmbedded`（filePath=包目录、remoteModelId=包类型 dbName，字段复用免迁移），`local_dream_embedded_backend.dart` 复用 local_dream_client 的 127.0.0.1 /generate SSE，注册进后端映射表——Agent/封面/图集上层零改动。UI：管理页 AppBar 下载图标（下载模型包/从目录导入两个入口，卡片显示包类型+文件数，菜单 pause/resume/retry/delete 按 backendType 分流到包下载器）+ 新下载页 `local_dream_pack_download_screen.dart`（内置 catalog.json/自定义 manifest URL）+ 新引擎测试页 `local_dream_engine_screen.dart`（设置→AI 入口：二进制/QNN/进程状态、启停、8 步测试生图 SSE 进度+耗时、SoC 信息）。测试：`model_pack_test`（清单/校验/命令矩阵）+ `model_pack_downloader_test`（fake HttpServer 全链路/空 manifest/取消删除）+ `local_dream_embedded_backend_test`（fake manager+8081 全链路/四类 validate 文案）。注意：新测试套件不调 ensureInitialized（TestWidgetsFlutterBinding 会把 dart:io HTTP 劫持为 400）。产物放置与授权说明见 `docs/local_dream_engine.md`。analyze 0 告警（仅 2 个无关历史 info），相关目录 809 测试全通过。
- **2026-09-25**: **角色卡图集（character_images，v50）**。每个角色可挂多张图（mediaId 关联表），三个入口：Agent 生成自动入集、详情页相册上传、详情页管理（全屏/设为头像/移除）。Schema：DB v49→v50 新建 `character_images(id, characterId, mediaId, sort, createdAt)` + `idx_character_images_character` 索引（v49 已被章内阅读位置锚点占用）；新模型 `lib/models/character_gallery_image.dart`；`CharacterRepository` 新增 `addCharacterImage`（sort=max+1）/`getCharacterImages`/`removeCharacterImage`（仅删关联不删媒体文件——mediaId 可能被头像/聊天共享）/`clearCharacterImages`，`deleteCharacter`/`deleteAllCharacters` 联动清图集行。新 Provider `characterGalleryProvider`（family by characterId）。Agent：`create_images` 加可选 `character` 参数（签名加 `scenarioContext`，dispatch 同步传）——命中角色后生成结果全部 `addCharacterImage` + invalidate 让打开中的详情页实时刷新，成功 JSON 的 images 项带 `character`/`addedToGallery`（设头像仍走 update_character.avatarMediaId）；**不自动拼接**角色 facePrompts/bodyPrompts（LLM 已从 list_characters 拿到这些字段自行写进 prompt，自动追加会造成特征重复与场景冲突——如背影图被强加面部描述，此行为经评审后移除）；`list_characters` 输出补 facePrompts/bodyPrompts；系统提示词"工作原则"插入规则 7（为角色生图：把 facePrompts/bodyPrompts 自行写进 prompt 并始终传 character），原规则 7 顺移为 8（`agent_system_prompt_test` 断言同步更新）。UI：`character_detail_screen` 新增 `_buildGalleryCard`（watch characterGalleryProvider；空态引导文案；横向缩略图 MediaView，点按全屏、长按 sheet 设为头像/移除；添加走 ImagePickerService.pickAndCrop → mediaProxy.upload，对齐书架封面上传模式）。测试：`database_migration_v50_test`(2) + `character_gallery_test`(5，repository 排序/移除/删除联动) + `create_images_character_test`(5，fake ImageGenerationBackend override family provider，断言 prompt 拼接/入集/JSON 标记/两类引导错误/不传 character 行为不变)。analyze 0 告警（仅 2 个无关历史 info），相关目录 830 测试全通过。
- **2026-09-24**: **接入 Local Dream 远程设备生图（local_dream 后端）**。对接局域网内 Local Dream 安卓端"宿主模式"HTTP API：控制端口 8808（`/info` `/status` `/models` `/select`，无鉴权，端口为协议常量）+ 生成端口 8081（`POST /generate` SSE 流式：`event: progress/complete/error` + `data: {json}`，图片 base64 PNG）。`ImageModelBackendType` 新增 `localDream`（dbName `local_dream`，未知值仍回退 localSd）；DB v47→v48 `image_models` 加 `remote_host` / `remote_model_id` 两列；新建 `lib/services/image_generation/local_dream_client.dart`（dart:io HttpClient 直连而非 Dio，规避设备鉴权拦截器；`utf8.decoder` 增量解码防多字节跨 chunk 截断；SSE 帧解析器 `_SseParser`）+ `local_dream_backend.dart`（实现 `ImageGenerationBackend`：submit 前 `/status` 检查 → 空闲则 `/select` 轮询至 running（保持运行不自动停止）→ count 张循环生成（seed 递增），`output_format:"png"` 与 MediaStore image 扩展名对齐免二次编码，经 `MediaProxy.upload` 落库返回 mediaIds；validate 校验设备身份+模型已装）；`image_generation_providers.dart` 注册映射（backend 以 `clientFactory` 参数注入 client，测试可指向临时端口）。UI：`image_model_management_screen` AppBar 加"添加 Local Dream 设备模型"入口 + 新对话框 `local_dream_model_dialog.dart`（填设备地址 → 拉取 `/models` 下拉选择 → 自动填充默认参数/负向词/描述），`_ModelCard` 远程模型显示 `设备 · host · modelId`，编辑菜单按 backendType 分流。`media_executor` / `MediaView` / 封面 / 头像等调用方零改动（按 backendType 自动路由）。测试：`database_migration_v48_test`(3) + `local_dream_client_test`(12，fake HttpServer 覆盖 SSE 跨 chunk 解析/三类事件/连接失败) + `local_dream_backend_test`(6，fake 两端口 + 内存库 + FakePathProvider 全链路)。analyze 0 告警（仅 2 个无关历史 info）。
- **2026-09-08**: **书架按"小说来源"派生 + 顶部 TabBar 切换**。旧版书架由用户在 UI 中增删改（`bookshelves` + `novel_bookshelves` 多对多关联），新设计三档系统分类**由小说 URL 前缀派生**——`BookshelfKind.all` / `original`（`custom://` 前缀，原创）/ `online`（其它，联网）。`Bookshelf` 模型简化为不可变 + `Bookshelf.systemShelves` 三档常量；`IBookshelfRepository` 删 `createBookshelf` / `deleteBookshelf` / `reorderBookshelves` / `updateBookshelf` 及 `IBookshelfAssociationWriter`；`BookshelfRepository.getNovelsByBookshelf` 改按 `BookshelfKind` 走 `url LIKE 'custom://%'` SQL 派生；`BookshelfMutationNotifier` 删 `moveToBookshelf` / `copyToBookshelf`（分类由 URL 决定，无"从 A 架搬到 B 架"概念）；`currentBookshelfIdProvider` 改 `currentBookshelfKindProvider`（`BookshelfKind` 类型），持久化键 `current_bookshelf_kind`（存 `kind.name`），旧 `current_bookshelf_id` int 经 `Bookshelf.fromLegacyId` 兜底映射。`BookshelfSelector` 从"下拉框 → 二级菜单弹窗（带新建/删除）"重写为**顶部三 Tab 单步切换**；`BookshelfScreen._showNovelMenu` 删"加入/移动/复制到书架"三个入口（长按菜单只剩编辑书名/封面/移除）。Schema 层 `bookshelves` / `novel_bookshelves` 表保留（避免破坏性 migration），运行时不再读写；后续确认无用户数据可 DROP。测试侧：删 `bookshelf_mutation_move_all_novels_test.dart` / `bookshelf_repository_move_all_novels_test.dart`，加 `bookshelf_repository_source_filter_test.dart` 覆盖三档过滤；`bookshelf_providers_test` 重写覆盖新键/旧键兜底/unknown 兜底；provider 是 `AutoDispose`，load 路径测试需用 `container.listen` 保持 notifier 存活等待异步回写。analyze 0 告警（仅 1 个无关历史 info），`flutter test test/unit/ test/bug/` 1595 测试全通过。
- **2026-08-05**: **修复"全部小说"书架移动图书失败 + 合并冗余菜单**。`BookshelfRepository.moveNovelToBookshelf` 在 `from=1`(虚拟书架"全部小说")时从抛 `ArgumentError` 改为 add-only 降级;`BookshelfScreen._showNovelMenu` 在 `currentBookshelfId==1` 时把"移动到书架"和"复制到书架"两条菜单合并为单一"加入书架"入口(走 `copyToBookshelf`,UI 文案诚实表达"书仍留在全部小说")。`_showBookshelfSelectionDialog` 新增 `mode='join'` 分支。(原 spec 与 plan 文档已于 2026-09-10 清理删除。)widget test 豁免(测试环境启动全屏 BookshelfScreen 卡在原生插件 channel MissingPlugin),菜单渲染由手动验证覆盖。
- **2026-08-05**: **修复应用日志「全部级别」/「全部分类」按钮失效**。根因：Flutter `PopupMenuItem` 文档明确 "If itemBuilder returns an item with a null value, the item will not be selectable." —— 原代码两个过滤菜单的"全部"项用 `value: null`，framework 故意吞掉点击、`onSelected` 不触发，表现为"点了没反应、列表仍是当前过滤结果"。修复：`log_viewer_screen.dart` 顶部加文件级 `const Object _kNoFilterSentinel = Object()`，两个 `PopupMenuButton<T?>` 改 `PopupMenuButton<Object?>`，菜单项的"全部"项 `value: _kNoFilterSentinel`，`onSelected` 用 `identical(v, _kNoFilterSentinel)` 判别还原成 nullable。回归测试：`test/unit/screens/log_viewer_filter_menu_test.dart`(3 个 widget test 端到端) + `test/bug/log_viewer_all_level_button_repro_test.dart`(framework 行为对比)。analyze 0 告警。
- **2026-07-29**: **修复 Agent Chat 对话窗口「新建会话」入口丢失**。`a52c8ab`(2026-07-27 dialog 瘦身 shell)删除顶栏 inline「新建会话」按钮后,入口被埋进 `⋮ → 会话历史 → sheet +` 三层菜单,可发现性回归。`AgentChatHeader` 加 `onNewSession` 字段 + `IconButton(AgentIcons.plus, tooltip '新建会话')`(全屏按钮后、关闭按钮前);`agent_chat_dialog.dart` 加 `_startNewSession()` 连线 `scenarioSessionsProvider.notifier.startNewSession`。更新 `agent_chat_header_test.dart` 四按钮断言 + 回调触发用例。analyze 零告警、dialog 测试无回归。
- **2026-07-27**: **文档同步现状**。App 版本 2.0.2-preview.2+111，DB v39，3 Tab（书架 / 浏览器 / 设置，删除"生图调试"），Repository 12 个（按 `ls novel_app/lib/repositories/` 实际结果，剔除 `base_repository.dart`；plan 写的 15 是粗估），Screen 24+，Service 48+，Widget 50+，Provider 40+，Model 25；删除 `core/di/`（实际不存在）、`illustration_repository` / `chat_scene_repository` / `novel_export_repository` / `prompt_history_repository` 等幽灵 module 引用；`chapter_cache` 服务端 PostgreSQL 段删除（2026-07-08 后端已删 `/api/cache/*`）；DSL Engine 段去"本地 Dify 工作流复刻"措辞，标 2026-06-09 已彻底解耦。(原 spec 与 plan 文档已于 2026-09-10 清理删除。)
- **2026-07-18**: **LLM 重试 UI 展示**。Agent Chat 底部输入栏上方浮动横幅(变体 2:错误码类别 + 倒计时,传输层橙/回合层蓝)。新建 `retry_signals.dart`(模块级单例 + `categorizeRetryError` 共享工具);`withRetry` 加可选 `onRetry` 回调(向后兼容);`IoLlmHttpClient` 接入 `RetrySignals.reportTransport` + 成功 `clear()`(rethrow 不 clear 避免与 round-level race);`agent_loop` round-level `emit RetryEvent` + `reportRound` 同一处(绕开事件流过滤);新建 `RetryBanner` widget(订阅 `RetrySignals.instance.notifier`,Timer.periodic 倒计时)。(原 spec 与 plan 文档已于 2026-09-10 清理删除。)
- **2026-07-18**: **上下文压缩 UI 展示**。Agent Chat 消息流内嵌可展开分隔条(M3) + 一次性 SnackBar + 持久落 DB 重启可见。压缩提示以 `role:'system'` 约定 KV 消息(`[上下文压缩|...]`)为唯一真理源,运行时与 hydrate 走同一 `_projectUiMessages` 投影层,marker 渲染不依赖 `CompactionEvent`。新建 `CompactionMarkerSegment`(AgentChatSegment sealed 子类) + `AgentChatRole.marker` + `CompactionNoteParser`(KV 解析器) + `CompactionMarkerCard`(可展开卡片) + `agentEventsProvider`(StreamProvider)。改 `context_compactor._buildCompactionNote`(加 KV) + `CompactionEvent`(补 `compactedChars`/`compactionNote`) + `_handleCompaction`(insert 压缩提示) + `_projectUiMessages`(system 分流) + `agent_chat_dialog`(itemBuilder marker 分支 + ref.listen SnackBar)。新增 69 个测试(模型序列化/解析器/投影/hydrate/marker 卡片/dialog 集成/SnackBar/回归)。不改 DB schema。(原 spec 与 plan 文档已于 2026-09-10 清理删除。)
- **2026-07-18**: **ContextCompactor P1 预剪枝层**。`context_compactor.dart` `compact()` 第一步新增 `_pruneOldToolResults`：Pass 1 MD5 去重（200 字符阈值，保留最新一条，前面重复替换为 `[toolName dup of idx#md5]`）+ Pass 2 按工具类型 1-liner 改写（500 字符阈值，覆盖 read_chapter_content / list_chapters / search_in_chapters / execute_js 四个高频工具 + 通用 fallback，错误分支保留 `{error, message}`）。默认保护最近 6 条 tool result 不动（`protectRecentToolResults`）。只改 tool result 的 content（改写后仍是合法 JSON，read_chapter 纯文本特例除外），assistant.toolCalls / system / user / toolCallId / 消息顺序不变。改写后同样 `preserveTailChars` 预算能装下更多消息，减少丢消息数。`CompactionResult.rewrittenContent` + `CompactionEvent.rewrittenContent` 携带改写记录透传给 `ScenarioSession._handleCompaction`，复用现有 `_deleteAgentMessagesBeforeDb`（clearMessages + 重写 `_agentMessages`）自动把 1-liner 版落库，hydrate 续聊时 LLM 看精简版。新增 `CompactorConfig.{prePruneEnabled, dedupThresholdChars, longFieldChars, protectRecentToolResults}` 4 个配置项，`prePruneEnabled=false` 退化为 v32 行为。借鉴 `hermes-agent/agent/context_compressor.py` 的 `_prune_old_tool_results`。agent_loop emit / scenario_session `_handleCompaction` 同步更新。新增 20 个单测（4 group：1-liner 模板 / 去重 / 保护区间 / 契约）。
- **2026-07-17**: **LLM HTTP 错误统一重试**。`retry_helper` 删除 `NonRetryableHttpException` 类，`isRetryableStatus` 改为 `>= 400`（所有 4xx/5xx 一律重试）；`llm_provider` 的 `_postJsonOnce`/`_postJsonStreamHandshake` 移除 4xx 分支，统一抛 `RetryableHttpException`；`chatForJson` 应用层 `retryOnParseError` 默认 1→0（彻底交给传输层 8 次/60s 重试）。瞬态 4xx（代理网关偶发 400/401 等）不再直接打断会话。同步反转 `retry_helper_test`/`agent_loop_retry_test` 断言并新增 400/401 round-level 重试用例。
- **2026-07-17**: **save_script 错误归因修正**。`validateAndPersistScript` 内 `await _validateOcr` 包 `try/catch TimeoutException`，新增 `ocr_verify_timeout` reason，区分 OCR 验证超时（实际 30s，源自 OCR-JS 模板首行 `await document.fonts.ready` 在 `loadUrl(test_url)` 冷启动页面上等字体下载）与主脚本超时（>120s）；`_saveScript` 外层 `on TimeoutException` 文案改为"主脚本…超时(>120s)"，避免 OCR 渲染超时被误报成主脚本 120s。仅 catch `TimeoutException`，OCR 渲染失败抛的 `Exception` 仍冒泡走 `internal_error`。新增 2 个单测覆盖 verifyFontFamily / restorePuaInText 超时归因。后续 P2（未做）：`loadUrl` 后显式等 `document.fonts.ready` 把字体冷加载从 OCR-JS 内部抽到外层阶段。
- **2026-07-15**: OCR 提取器产品化。site_scripts 加 ocr 列（v37）；OcrPredictor 改 recognizeImage(base64Png)；新增 OcrRestoreService（restorePuaInText/verifyFontFamily/readableRatio）+ 系统 OCR-JS 模板；HeadlessWebViewContentService/ChapterListService 加 OCR 还原钩子；save_script 重写为分次保存+落库前验证（domain/run_id/script_type/test_url/ocr）；prompt 加提取器创建流程。番茄字体反爬正文可读。
- **2026-07-17**: **移除 webview 模型下载链路**。Webview 浏览器不再支持下载模型到后端 `/app/models`：删除 `model_download_manager_screen` / `model_save_location_dialog` / `model_download_service` / `model_download_repository` / `model_download_task` 模型 / `model_download_providers` 共 6 文件；移除 `webview_providers.handleDownloadStart` + `InAppWebView.onDownloadStartRequest` 入口；删除 `ApiServiceWrapper` 中 `listModelDirs` / `initModelUpload` / `uploadModelChunk` / `getModelUploadStatus` / `completeModelUpload` / `cancelModelUpload` 6 个方法；DB v37→v38 migration drop `model_download_tasks` 表；pubspec 移除 `background_downloader` 依赖、Manifest 同步删除 `Background Downloader Service`；原本器自带的模型文件可通过 `docker compose cp` / `scp` 直传，不再需要 APP 内导。
- **2026-07-17**: **site_scripts 拆 ocr 为两列，番茄场景 list/content OCR 独立判定**。v38→v39 migration 加 `chapter_list_ocr` + `chapter_content_ocr` 两列（INTEGER NOT NULL DEFAULT 0）；旧 `ocr` 列保留不读不写（SQLite < 3.35 不支持 DROP COLUMN，避免 Android < 12 风险）；`SiteScript` 模型 `ocr`/`needsOcr` 字段改为 `chapterListOcr`/`chapterContentOcr`；`SiteScriptRepository.updateScriptPart` 按 `scriptType` 写对应列，`upsertByDomain` 签名改为两个独立参数；`HeadlessWebViewChapterListService` 读 `chapterListOcr`、`HeadlessWebViewContentService` 读 `chapterContentOcr`，互不影响；save_script 工具描述 / buildSystemPrompt / 设计文档去掉"list+content 必须一致"的措辞。修复番茄小说场景：目录页 title/chapter.title 是正常汉字（`chapterListOcr=false`），正文页 content 有 PUA（`chapterContentOcr=true`），分次保存互不覆盖。
- **2026-07-14**: 浏览器桌面/手机模式切换开关。新建 `BrowserSettingsService`（SharedPreferences 持久化 + 桌面 UA 常量）+ `browserDesktopModeProvider`（手写 StateNotifier）；`WebViewControllerNotifier` 加 `applyDesktopMode`（运行时 setSettings + reload）；浏览器 AppBar 改部分溢出菜单（保留后退/前进/刷新 + `⋮` 收纳收藏夹/脚本/模型下载/桌面模式开关）。仅影响用户浏览器 Tab，不动后台 Headless WebView。
- **2026-07-13**: Agent Chat 图片上传。输入栏加 `+` 按钮（相册选图 + image_cropper 1:1 裁剪），复用 `MediaProxy.upload` 注册 `local_` mediaId；`AgentChatSegment` 新增 `ImageSegment` 子类；`ScenarioSession.sendMessage` 加 `imageMediaIds` 参数，mediaId 编码成占位文本 `[用户上传了图片 mediaId=xxx]` 拼进 content 落库；投影层 `_projectUiMessages` 解析占位文本还原 `ImageSegment`（重启可见，无需 DB 迁移）；user 气泡按 segments 渲染遇 `ImageSegment` 走 `MediaView`。新增 `image_picker` 依赖、iOS 相册/相机权限描述。图片作为"素材"供 `create_image_to_video` / `update_character` 等工具使用，不走多模态 LLM 链路。
- **2026-06-29**: DatabaseService 门面彻底删除，所有调用改为直接使用 Repository Provider；删除 PaginationController、repository_providers.dart（合并入 database_providers.dart）等死代码；清理 Dify 残留引用
- **2026-06-11**: 更新文档，移除 Dify 引用，DSL Engine + AI Agent 成为 AI 主力
- **2026-06-09**: 移除 Dify 云端依赖（v1.7.4），仅保留本地 DSL Engine
- **2026-06-05**: DSL Engine 客户端 Dify 工作流复刻（v1.7.0）
- **2026-05-10**: Riverpod 状态管理迁移完成（v1.5.0）
- **2026-02-04**: 完整更新项目架构文档，反映 Riverpod 状态管理、Repository 模式和数据库 v21
- **2025-11-13**: 模块文档初始化，详细描述应用架构和核心功能

## 模块职责

Flutter移动应用是Whimread 平台的前端客户端，提供跨平台的小说阅读体验。主要负责：
- 小说搜索与发现（章节内容搜索，阅读器内）
- 本地书架管理
- 离线阅读体验
- AI增强功能（角色聊天、特写生成）
- 大纲管理（全书大纲、章节细纲）
- 用户偏好设置

## 入口与启动

### 主入口文件
- **路径**: `lib/main.dart`
- **应用类**: `NovelReaderApp`
- **主页**: `HomePage` 底部导航结构

### 应用启动流程
1. **初始化Flutter绑定**: `WidgetsFlutterBinding.ensureInitialized()`
2. **API服务初始化**: `ApiServiceWrapper().init()`
3. **Provider容器初始化**: `UncontrolledProviderScope` 创建 Riverpod 容器
4. **Material3主题设置**: 默认暗色主题
5. **Onboarding 状态分支**: `_AppRoot` 检查 `onboardingNotifierProvider.onboardingCompleted`；首次启动进入 `OnboardingScreen`，完成后进入 `HomePage`（后续可从设置复看 onboarding）
6. **底部导航**（HomePage）: **3 个 Tab** —— 书架（`BookshelfScreen`）/ 浏览器（`WebViewBrowserScreen`）/ 设置（`SettingsScreen`）。**注意**：不存在独立的"生图调试"Tab，相关入口在书架内或通过 debug 屏幕访问。

## 项目架构

### 架构层次

```
┌─────────────────────────────────────────────────────────┐
│                    UI Layer (Screens)                    │
│  ConsumerWidget + Riverpod Watch/Read                   │
└─────────────────────────────────────────────────────────┘
                           ↓
┌─────────────────────────────────────────────────────────┐
│                  State Management (Providers)            │
│  flutter_riverpod + riverpod_annotation                 │
└─────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────┬──────────────────────────────────┐
│  Controller Layer    │         Repository Layer         │
│  业务逻辑协调         │         数据访问层               │
└──────────────────────┴──────────────────────────────────┘
                           ↓
┌─────────────────────────────────────────────────────────┐
│                   Service Layer                          │
│              网络请求、文件操作、业务服务                  │
└─────────────────────────────────────────────────────────┘
                           ↓
┌──────────────────────┬──────────────────────────────────┐
│    SQLite Database   │      Backend API Service         │
│   本地数据存储        │        远程数据服务               │
└──────────────────────┴──────────────────────────────────┘
```

### 目录结构

#### lib/ 目录详解

**核心架构目录**:
- `core/` - 核心架构组件
  - `database/` - 数据库连接与迁移（v1→v39，inline 在 `database_migrations.dart`）
  - `interfaces/` - 接口定义（IDatabaseConnection、I*Repository）
  - `providers/` - Riverpod 状态管理 Providers（40+ 个文件，含 `.g.dart` 派生）
    - `services/` - 服务层 Provider 分类（AI service / core / database / network）
    - `*_providers.dart` - 各业务域 Provider（bookshelf / chapter_list / chapter_search / character / chat_session / agent_chat / agent_scenario / ocr / onboarding / reader_* / relationship_graph / prompt_tag 等）
    - `database_providers.dart` - 数据库连接 + Repository Provider 统一入口

**业务逻辑层**:
- `controllers/` - 控制器层（`lib/controllers/` 下 reader_content + chapter_list/ 子控制器；具体计数以代码为准）
  - `reader_content_controller.dart` - 阅读器内容控制器
  - `chapter_list/` - 章节列表相关控制器
    - `chapter_action_handler.dart` - 章节操作处理器
    - `chapter_reorder_controller.dart` - 章节重排控制器
    - `chapter_loader.dart` - 章节加载器

- `repositories/` - 数据访问层（按 `ls` 实际文件计 13 个 .dart，剔除 `base_repository.dart` 后 12 个 Repository；多用途 Repository 用括号说明合并的实体）
  - `base_repository.dart` - Repository 基类
  - `agent_memory_repository.dart` - Agent 经验记忆数据访问
  - `bookshelf_repository.dart` - 书架分类数据访问（书架 CRUD + 小说-书架多对多）
  - `chapter_repository.dart` - 章节缓存与章节列表元数据访问
  - `chapter_version_repository.dart` - 章节版本历史访问（AI 编辑/重写留档）
  - `character_relation_repository.dart` - 角色关系访问
  - `character_repository.dart` - 角色数据访问（含 v34 `avatar_media_id` / v35 `first_appearance_chapter`）
  - `chat_session_repository.dart` - Agent Chat 会话 / 聊天场景访问（v31，含 `scenarioId` / `currentNovelId`，承接旧 `chat_scenes` 用途）
  - `llm_config_repository.dart` - LLM 配置 CRUD（v29）
  - `novel_repository.dart` - 小说数据访问（含 v36 `coverMediaId`）
  - `outline_repository.dart` - 大纲数据访问（v9）
  - `prompt_tag_category_repository.dart` - 标签分类数据访问（v23）
  - `prompt_tag_repository.dart` - 标签数据访问（v23）
  - `site_script_repository.dart` - 站点提取脚本数据访问（v25+，含 v37 `ocr` / v39 `chapter_list_ocr` + `chapter_content_ocr`）

- `services/` - 业务服务层（48+ 个文件）
  - `chapter_history_service.dart` - 章节历史服务
  - `chapter_search_service.dart` - 章节搜索服务
  - `preferences_service.dart` - 偏好设置服务
  - `reader_settings_service.dart` - 阅读器设置服务
  - `novel_context_service.dart` - 小说上下文服务
  - `llm_config_service.dart` - LLM配置服务
  - `api_service_wrapper.dart` - API服务包装器
  - `dsl_engine/` - DSL Engine 本地工作流引擎
  - `novel_agent/` - AI Agent 智能对话
  - `llm_logger/` - LLM调用日志

**UI层**:
- `screens/` - 完整页面界面（24+ 个 Screen）
- `widgets/` - 可复用 UI 组件（50+ 个 Widget）
- `dialogs/` - 对话框组件（1个对话框）

**辅助层**:
- `models/` - 数据模型（25 个 Model 类）
- `utils/` - 工具类（13个工具类）
- `constants/` - 常量定义
- `config/` - 配置文件
- `mixins/` - Mixin复用代码（1个Mixin）
- `extensions/` - API扩展方法（已删除，功能合并入其他模块）

**生成代码**:
- `generated/` - OpenAPI生成的API客户端代码（70+个文件）

## 状态管理架构

### Riverpod状态管理

应用使用 **Riverpod** 作为状态管理方案，而非文档早期版本的Provider。

### 核心依赖

```yaml
dependencies:
  flutter_riverpod: ^2.4.9        # Riverpod核心
  riverpod_annotation: ^2.3.3     # 注解支持

dev_dependencies:
  riverpod_generator: ^2.3.9      # 代码生成器
  riverpod_lint: ^2.3.7           # Lint规则
```

### Provider类型

#### 1. Service Providers (`core/providers/service_providers.dart`)

```dart
// 服务单例Providers
final apiServiceProvider = Provider<ApiServiceWrapper>((ref) {
  return ApiServiceWrapper();
});

final preferencesServiceProvider = Provider<PreferencesService>((ref) {
  return PreferencesService();
});

final loggerServiceProvider = Provider<LoggerService>((ref) {
  return LoggerService.instance;
});
```

#### 2. Repository Providers (`core/providers/database_providers.dart`)

```dart
// Repository Providers（通过DatabaseConnection注入，统一入口）
final databaseConnectionProvider = Provider<IDatabaseConnection>((ref) {
  return DatabaseConnection();
});

final novelRepositoryProvider = Provider<NovelRepository>((ref) {
  final dbConnection = ref.watch(databaseConnectionProvider);
  return NovelRepository(dbConnection: dbConnection);
});

final chapterRepositoryProvider = Provider<ChapterRepository>((ref) {
  final dbConnection = ref.watch(databaseConnectionProvider);
  return ChapterRepository(dbConnection: dbConnection);
});
```

#### 3. StateNotifierProviders（状态管理）

```dart
// 示例：章节列表状态管理
final chapterListProvider = StateNotifierProvider.family<
    ChapterList, ChapterListState, Novel>((ref, novel) {
  return ChapterList(ref, novel);
});

// 使用方式
class ChapterListScreen extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(chapterListProvider(widget.novel));
    final notifier = ref.read(chapterListProvider(widget.novel).notifier);

    return Scaffold(...);
  }
}
```

### 状态管理模式

- **ConsumerWidget**: 使用 `ref.watch()` 读取状态
- **ConsumerStatefulWidget**: 使用 `ref.watch()` 和 `ref.listen()`
- **StateNotifierProvider**: 可变状态管理
- **Provider**: 不可变服务/依赖
- **FutureProvider**: 异步数据加载
- **StreamProvider**: 流式数据监听

## 对外接口

### API服务层

#### API Service Wrapper
**文件**: `lib/services/api_service_wrapper.dart`

**职责**:
- OpenAPI生成代码的包装器
- 自动初始化和配置
- 统一错误处理
- 认证Token管理

**使用方式**:
```dart
final apiService = ref.watch(apiServiceProvider);
```

### AI集成接口

#### DSL Engine（本地工作流引擎）
**文件**: `lib/services/dsl_engine/`

**功能**:
- 流式AI响应处理
- 特写内容生成
- 角色聊天对话
- 大纲生成辅助

#### AI Agent（LLM 直连对话）
**文件**: `lib/services/novel_agent/`、`lib/core/providers/agent_chat_providers.dart`

**功能**:
- 角色对话（单角色 / 多角色）
- 沉浸式聊天
- 流式输出支持

## 关键依赖与配置

### 核心依赖

#### UI框架与渲染
```yaml
flutter:
  sdk: flutter
flutter_markdown: ^0.6.14    # Markdown渲染
```

#### 状态管理
```yaml
flutter_riverpod: ^2.4.9      # Riverpod状态管理
riverpod_annotation: ^2.3.3   # Riverpod注解
```

#### 网络请求
```yaml
http: ^1.1.0                  # HTTP客户端
dio: ^5.4.0                   # Dio HTTP客户端
```

#### 数据序列化
```yaml
json_annotation: ^4.8.0       # JSON注解
```

#### 数据库与存储
```yaml
sqflite: ^2.3.0               # SQLite数据库
path_provider: ^2.1.1         # 文件路径
shared_preferences: ^2.2.2    # 键值存储
```

#### 图片与媒体
```yaml
image_cropper: ^8.0.2         # 图片裁剪
```

#### 应用功能
```yaml
fluttertoast: ^8.2.4          # Toast消息
permission_handler: ^11.0.0   # 权限请求
package_info_plus: ^8.0.0     # 包信息
```

> 已移除：`background_downloader: ^8.0.0`（2026-07-17 webview 不再下载模型；APP更新仍走 `AppUpdateService` + `Dio.download`）。

#### 图可视化
```yaml
flutter_force_directed_graph: ^1.0.8  # 力导向图
```

#### 加密工具
```yaml
crypto: ^3.0.7                # 加密算法
```

### 开发工具依赖

```yaml
dev_dependencies:
  flutter_test:
    sdk: flutter

  # Lint规则
  flutter_lints: ^5.0.0

  # 测试依赖
  sqflite_common_ffi: ^2.3.0  # 桌面平台SQLite
  mockito: ^5.4.0             # Mock框架
  coverage: ^1.6.0            # 代码覆盖率
  integration_test:
    sdk: flutter              # 集成测试

  # 代码生成
  build_runner: ^2.4.7        # 代码生成工具
  json_serializable: ^6.7.0   # JSON序列化生成

  # Riverpod代码生成
  riverpod_generator: ^2.3.9  # Provider生成器
```

### 配置文件

- **pubspec.yaml** - 项目依赖和配置
- **analysis_options.yaml** - 代码分析配置
- **dart_test.yaml** - Dart测试配置
- **coverage_config.yaml** - 覆盖率配置

## 数据模型

### Novel模型
**文件**: `lib/models/novel.dart`

```dart
class Novel {
  final String title;              // 小说标题
  final String author;             // 作者
  final String url;                // 小说URL（唯一标识）
  final bool isInBookshelf;        // 是否在书架
  final String? coverUrl;          // 封面URL（旧字段，兼容保留）
  final String? coverMediaId;      // 封面媒体资源 ID（图/视频，v36 新增，走 MediaView，BoxFit.cover 不拉伸）
  final String? description;       // 简介
  final String? backgroundSetting; // 背景设定
}
```

### Chapter模型
**文件**: `lib/models/chapter.dart`

```dart
class Chapter {
  final String title;          // 章节标题
  final String url;            // 章节URL
  final String? content;       // 章节内容
  final bool isCached;         // 是否已缓存
  final int? chapterIndex;     // 章节索引
  final bool isUserInserted;   // 是否用户插入
  final int? readAt;           // 阅读时间戳
  final bool isAccompanied;    // 是否有AI特写

  /// 是否已读
  bool get isRead => readAt != null;
}
```

### Character模型
**文件**: `lib/models/character.dart`

角色数据模型，支持角色管理和多角色聊天。

### ~~SceneIllustration 模型~~（v34 已删）
**状态**: v34 起移除，AI 生成的场景插图统一由 `media_items` 媒体代理承载（见"8. 插图管理"段）。

### Outline模型
**文件**: `lib/models/outline.dart`

```dart
class Outline {
  final int? id;
  final String novelUrl;       // 关联小说URL
  final String title;          // 大纲标题
  final String content;        // 大纲内容（JSON/Markdown）
  final DateTime createdAt;
  final DateTime updatedAt;
}

class ChapterOutlineDraft {
  final String title;          // 章节细纲标题
  final String content;        // 章节细纲内容
  final List<String> keyPoints; // 关键点列表
}
```

### ChatScene模型
**文件**: `lib/models/chat_scene.dart`

聊天场景模型，用于角色对话场景管理。

### CharacterRelationship模型
**文件**: `lib/models/character_relationship.dart`

角色关系模型，支持人物关系图可视化。

### AI模型

#### LlmConfig
**文件**: `lib/models/llm_config.dart`

LLM 配置模型（API URL、Key、模型名称等）。

#### AgentChatMessage
**文件**: `lib/models/agent_chat_message.dart`

AI Agent 对话消息模型。

### 其他模型

- **SearchResult** - 搜索结果封装
- **Bookshelf** - 书架分类模型（id, name, icon, color）
- **RoleGallery** - 角色画廊模型
- **AppVersion** - 应用版本信息

## 数据库设计

### 本地数据库

- **类型**: SQLite
- **版本**: v39
- **文件名**: novel_reader.db
- **位置**: 应用私有目录（通过`path_provider`获取）
- **迁移工具**: inline `_migrateToVersion(int oldVersion, int newVersion)` 在 `lib/core/database/database_migrations.dart`；`currentVersion` 常量统一在同文件 `DatabaseMigrations.currentVersion`（v39）

### 表结构

#### 重要命名说明

- `bookshelf` 表：物理表，存储小说元数据（历史遗留命名）
- `novels` 视图：bookshelf表的别名视图，提供更清晰的语义
- `bookshelves` 表：书架分类表（注意复数形式）
- `Bookshelf` 模型：书架分类功能（id, name, icon, color）

#### 物理表列表

1. **bookshelf** (小说表，v1+ ; v3 `background_setting` ; v36 `coverMediaId`)
   - 存储小说元数据、阅读进度
   - 字段：id, title, author, url, coverUrl, coverMediaId, description, background_setting
   - 索引：url（唯一）、last_read_at、is_in_bookshelf
   - coverMediaId（v36 新增）存 set_novel_cover 工具写入的 mediaId，NovelCover 命中走 MediaView 渲染（图/视频，BoxFit.cover 不拉伸）

2. **bookshelves** (书架分类表，v16)
   - 书架分类功能（如"我的收藏"、"玄幻小说"）
   - 字段：id, name, icon, color, created_at

3. **novel_bookshelves** (小说-书架关联表，v16)
   - 多对多关系表
   - 字段：novel_url, bookshelf_id
   - 支持一本小说属于多个书架

4. **chapter_cache** (章节内容缓存，v1+ ; v18 `isAccompanied`)
   - 章节内容、索引、缓存时间
   - 字段：id, novel_url, chapter_url, title, content, chapter_index, cached_at
   - 特性：支持 `isUserInserted` 章节保护、`isAccompanied` 标记是否带 AI 特写

5. **novel_chapters** (章节列表元数据，v1+ ; v2 `is_user_inserted` ; v11 `read_at` ; v18 `is_accompanied`)
   - 章节索引自动管理
   - 字段：id, novel_url, title, url, chapter_index, is_user_inserted, read_at, is_accompanied

6. **characters** (角色表，v1+ ; v5 `face_prompts` ; v6 `cached_image_url` ; v12 `aliases` ; v34 `avatar_media_id` ; v35 `first_appearance_chapter`)
   - 角色基本信息和头像
   - 字段：id, novel_url, name, avatar_url, avatar_media_id, description, face_prompts, aliases, first_appearance_chapter

7. **character_relationships** (角色关系表，v13+ ; v35 区间模型重建)
   - 人物关系图数据
   - 字段：id, novel_url, character1_name, character2_name, relationship_type

8. **outlines** (大纲表，v9)
   - 小说全书大纲
   - 字段：id, novel_url, title, content, created_at, updated_at

9. **chat_scenes** (聊天场景表，v10 — 与 chat_sessions 不同)
   - 角色对话场景
   - 字段：id, title, characters_json, created_at

10. **chat_sessions** (Agent Chat 会话表，v31)
    - 字段含 `scenarioId` / `currentNovelId`，区分 scenario 与 novel 上下文

11. **chat_messages** (Agent Chat 消息表，v31-32)
    - 字段含 `toolCallsJson` / `toolCallId` / `agentMsgIndex`

12. **media_items** (统一媒体代理表，v34)
    - mediaId / kind / source / local_only
    - 承接旧 `scene_illustrations` 与角色头像二进制，统一走 MediaProxy + MediaView

13. **prompt_history** (提示词历史表，v22 ; v26 `tag_group_ids`)

14. **prompt_tag_categories** (标签分类表，v23)

15. **prompt_tags** (标签表，v23 ; v24 约束重建 ; v28 `reason`)

16. **agent_memory** (Agent 经验记忆表，v27)

17. **prompt_tag_history** (标签变更历史表，v28)

18. **llm_configs** (LLM 配置表，v29)
    - API URL / Key / 模型名称 CRUD

19. **chapter_versions** (章节版本历史表，v30)
    - AI 编辑/重写留档

20. **site_scripts** (站点提取脚本表，v25+ ; v37 `ocr` ; v39 加 `chapter_list_ocr` + `chapter_content_ocr` 两列)
    - 番茄字体反爬场景：目录页正常汉字 → `chapterListOcr=false`、正文页 PUA → `chapterContentOcr=true`，分次保存互不覆盖
    - 旧 `ocr` 列保留不读不写（SQLite < 3.35 不支持 DROP COLUMN，避免 Android < 12 风险）

**已删除表**:
- `scene_illustrations`（v34 删除，由 `media_items` 替代）
- `model_download_tasks`（v38 删除，webview 不再下载模型，2026-07-17）
- 后端 `novel_cache_tasks` / `novel_chapters_cache` / `chapter_list_cache`（2026-07-08 由后端迁移删除，前端不再相关）

#### 逻辑视图

- **novels**: bookshelf表的别名视图
  - 推荐新代码使用此视图进行查询
  - 保持数据兼容性

### 数据库连接

**接口**: `lib/core/interfaces/i_database_connection.dart`

**实现**: `lib/core/database/database_connection.dart`

```dart
class DatabaseConnection implements IDatabaseConnection {
  @override
  Future<Database> get database async {
    // 单例模式，返回SQLite实例
    // 版本: v39（DatabaseMigrations.currentVersion）
    // onCreate: 创建所有表
    // onUpgrade: 委托 DatabaseMigrations._migrateToVersion
  }
}
```

### Repository模式

**架构说明**:

所有数据库操作通过专门的 Repository 类完成，Repository Provider 统一在 `database_providers.dart` 中注册。DatabaseService 门面类已删除，所有调用点改为直接使用 Repository Provider。

#### Repository层列表

**文件**: `lib/repositories/`（按 `ls` 实际文件；详见上文目录结构中的清单）

1. **base_repository.dart** - Repository基类
   - 定义通用数据库操作接口
   - 提供事务处理方法

2. **novel_repository.dart** - 小说Repository
   - CRUD操作
   - 阅读进度更新
   - 书架状态管理（v36 `coverMediaId` 写入由 set_novel_cover 工具触发）

3. **chapter_repository.dart** - 章节Repository
   - 章节缓存管理
   - 章节列表维护
   - 用户插入章节保护（`is_user_inserted`）

4. **character_repository.dart** - 角色Repository
   - 角色信息管理
   - 角色头像存储（v34 `avatar_media_id` 走 MediaProxy）

5. **character_relation_repository.dart** - 角色关系Repository
   - 关系图数据管理（v35 区间模型重建）
   - 关系查询和更新

6. **outline_repository.dart** - 大纲Repository
   - 全书大纲CRUD
   - 大纲版本管理

7. **bookshelf_repository.dart** - 书架分类Repository
   - 书架分类CRUD
   - 小说-书架关联管理

8. **chat_session_repository.dart** - Agent Chat 会话/聊天场景 Repository（v31）
   - 会话与场景管理（`scenarioId` / `currentNovelId`）
   - 承接旧 `chat_scenes` 用途

9. **llm_config_repository.dart** - LLM 配置 Repository（v29）
   - API URL / Key / 模型名称 CRUD

10. **agent_memory_repository.dart** - Agent 经验记忆 Repository（v27）
    - 跨会话记忆持久化

11. **chapter_version_repository.dart** - 章节版本历史 Repository（v30）
    - AI 编辑/重写留档

12. **prompt_tag_repository.dart** / **prompt_tag_category_repository.dart** - 标签 + 分类 Repository（v23/24/28）
    - 写作标签库 CRUD

13. **site_script_repository.dart** - 站点提取脚本 Repository（v25+ → v39）
    - `chapterListOcr` / `chapterContentOcr` 两列独立判定（2026-07-17）

#### 使用方式

**推荐方式（Riverpod Providers）**:
```dart
class NovelListScreen extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repository = ref.watch(novelRepositoryProvider);

    return FutureBuilder(
      future: repository.getNovelsInBookshelf(),
      builder: (context, snapshot) {
        // ...
      },
    );
  }
}
```

## 核心功能

### 1. 书架管理

**Screen**: `lib/screens/bookshelf_screen.dart`

**功能**:
- 小说收藏与管理
- 阅读进度跟踪
- 书架分类（多个书架）
- 批量操作（删除、移动）

**状态管理**: `core/providers/bookshelf_providers.dart`

**数据存储**: 本地SQLite

### 2. 章节内容搜索

**Screen**: 阅读器内 `chapter_search_screen.dart`

**Service**:
- `chapter_search_service.dart` - 章节内容搜索

**Provider**: `core/providers/chapter_search_providers.dart`

**支持**: 已缓存章节内容全文搜索、搜索结果高亮定位

### 3. 章节列表

**Screen**: `lib/screens/chapter_list_screen_riverpod.dart`

**Controller**:
- `chapter_list/chapter_action_handler.dart` - 章节操作
- `chapter_list/chapter_reorder_controller.dart` - 章节重排
- `chapter_list/chapter_loader.dart` - 章节加载

**Provider**: `core/providers/chapter_list_providers.dart`

**功能**:
- 章节列表展示（分页，每页100章）
- 自动滚动到上次阅读位置
- 章节重排序
- 大纲集成显示
- 章节搜索和过滤

**Bug修复**:
- ✅ 异步加载时序问题已修复（使用-1作为未加载默认值）

### 4. 阅读体验

**Screen**: `lib/screens/reader_screen.dart`

**Controller**:
- `reader_content_controller.dart` - 内容管理

**Provider**: `core/providers/reader_state_providers.dart`、`core/providers/reader_settings_state.dart`

**功能**:
- 章节阅读（段落式渲染）
- AI特写生成
- 场景插图请求
- 阅读进度自动保存
- 编辑模式（段落改写、删除）

**特色**:
- 支持用户插入章节保护
- 自动滚动控制（`mixins/reader/auto_scroll_mixin.dart`）
- 流式AI响应显示

### 5. 角色管理

**Widget**: `lib/widgets/agent_chat/` - Agent 对话组件（支持角色对话场景）

**Repository**: `character_repository.dart`, `character_relation_repository.dart`

**功能**:
- 角色信息管理
- 角色头像（AI生成/自定义）
- 角色关系可视化（力导向图）
- 多角色对话（通过 AI Agent）

### 6. 大纲管理

**Repository**: `outline_repository.dart`

**功能**:
- 全书大纲生成（AI辅助）
- 章节细纲草稿
- 大纲与章节集成

### 7. 设置管理

**Screen**: `lib/screens/settings_screen.dart`

**子页面**:
- `prompt_tag_management_screen.dart` - 提示词标签管理
- `agent_memory_management_screen.dart` - Agent 记忆管理
- `log_report_settings_screen.dart` - 日志上报设置
- `log_viewer_screen.dart` - 日志查看
- `preload_queue_debug_screen.dart` - 预加载队列调试

**存储**: SharedPreferences

**功能**:
- 阅读设置(字体、字号、行间距)
- 主题设置
- Agent 提示词 / 记忆管理
- 检查 APP 更新(后端为主,GitHub Release 兜底)

### 8. 插图管理

**说明**: 旧 `illustration_repository.dart` 与 `scene_illustrations` 表已于 v34（media_items 引入时）移除，现统一走 `MediaProxy` + `media_items` 表 + `NovelCover` / `MediaView` 渲染。

**功能**:
- AI 文生图（Agent 工具 `create_images`；唯一后端为本机嵌入式 Local Dream
  引擎 `local_dream_embedded_backend.dart` + `local_dream_client.dart`；
  2026-10 精简：local_sd/local_dream 后端及其模型行由 v54 迁移清除）
- 小说封面媒体化（v36 `coverMediaId`，`NovelCover` 命中走 `MediaView`）
- 角色头像镜像媒体化（v34 `avatar_media_id`）

## 缓存系统

### 章节内容缓存

**本地SQLite**:
- 表：`chapter_cache` / `novel_chapters`
- Repository: `ChapterRepository`
- 特性：用户插入章节保护（`is_user_inserted`）、`is_accompanied` 标记是否带 AI 特写

**后端兜底已移除**（2026-07-08）：`/api/cache/*` 等服务端接口已删除，前端不再依赖服务端缓存。如需重新跨设备同步，需另建方案（旧的备份链路已随 3.2.0-preview.6 的备份管理页下线而整体移除，含 `BackupService` 与 `/api/backup/*` 客户端）。

### 缓存策略

- **章节内容**: 本地 SQLite（`chapter_cache` 表，无服务端兜底）
- **搜索结果**: 内存缓存
- **图片/视频资源**: 统一媒体代理 `MediaProxy` + `media_items` 表（`lib/services/media/`）

### 缓存相关服务

- `chapter_history_service.dart` - 章节缓存协调
- `preload_service.dart` - 预加载服务

## AI集成功能

### DSL Engine（本地 LLM 工作流引擎）

**核心组件** (`lib/services/dsl_engine/`):
- `llm_provider.dart` / `llm_provider_client.dart` / `llm_provider_config.dart` / `llm_provider_core.dart` / `llm_provider_sse.dart` - OpenAI 兼容的 LLM 调用
- `retry_signals.dart` - LLM 重试 UI 信号（2026-07-18 重构：`RetrySignals` 模块级单例 + `categorizeRetryError` 共享工具）

**说明**: DSL Engine 已与 Dify 完全解耦（2026-06-09 移除 Dify 云端依赖；2026-06-29 清理 Dify 残留引用）。当前仅保留 LLM 调用核心；结构化工作流能力迁移至 AI Agent（`lib/services/novel_agent/`）。

**用途**:
- 创意写作（段落重写、全文重写）
- 章节/背景摘要生成
- 场景插图提示词生成
- 统一错误重试（`withRetry` / `RetrySignals`）

**配置** (设置 → AI 配置):
- LLM API URL（OpenAI 兼容地址）
- LLM API Key
- 默认模型（可选）

### AI Agent（LLM 直连对话）

**核心组件**:
- `lib/core/providers/agent_chat_providers.dart` - Riverpod Provider
- `lib/widgets/agent_chat/` - 对话 UI 组件
- `lib/services/novel_agent/` - Agent 执行引擎（agent_loop、agent_scenario 等）

**用途**:
- 角色对话（单角色 / 多角色）
- 沉浸式聊天
- 流式输出支持
- AI 续写/重写章节（`create_chapter` / `update_chapter_content` 工具，组合"修改要求 + 人物卡 + 写作标签 + AI 作家设定"调 LLM）
- AI 文生图（`list_text2img_models` + `create_images` 工具，统一经
  `image_generation_service.dart` 门面提交到本机嵌入式 Local Dream 引擎，
  见 `lib/services/image_generation/image_generation_providers.dart`）
  - `create_images` 参数: `prompt`(必填) / `count`(1-4) / `modelName` / `aspect_ratio`(可选，仅 SDXL)
  - `list_text2img_models` 返回 `promptSkill` 字段供 LLM 撰写针对性提示词
  - 这两个工具始终由 `WritingScenario` 注入 LLM；模型包未就绪或引擎不可用
    （引擎二进制未打包，仅 Android arm64-v8a 随包发布；或 QNN 运行库未就绪）
    时返回 engine_not_ready 等结构化错误

**兼容层**:
- `AgentChatNotifier` 保留为兼容层（仍被测试使用），`agent_chat_dialog.dart` 的写入路径已改为直接使用 ScenarioSession

### AI相关Widget

- `widgets/streaming_content_display.dart` - 流式内容显示
- `widgets/streaming_status_indicator.dart` - 状态指示器

## 控制器层

### Controller职责

Controller负责协调业务逻辑，连接UI层和数据层。

### Controller列表

**文件位置**: `lib/controllers/`

1. **reader_content_controller.dart** - 阅读器内容控制器
   - 章节内容管理
   - 段落渲染控制
   - 编辑模式切换

2. **chapter_list/chapter_action_handler.dart** - 章节操作处理器
   - 章节删除、缓存等操作
   - 批量操作支持

3. **chapter_list/chapter_reorder_controller.dart** - 章节重排控制器
   - 拖拽重排序
   - 重排序状态管理

4. **chapter_list/chapter_loader.dart** - 章节加载器
   - 章节列表加载
   - 最后阅读位置加载

## Mixins

### Mixin列表

**文件位置**: `lib/mixins/`

1. **reader/auto_scroll_mixin.dart** - 阅读器自动滚动Mixin
   - 自动滚动控制
   - 滚动速度调节

## 扩展方法

**说明**: `lib/extensions/` 目录已删除，API 模型转换功能已合并入其他模块。

## 测试与质量

### 测试结构

**test/** 目录:

```
test/
├── helpers/              # 测试辅助工具
├── mocks/               # Mock对象
├── factories/           # 测试数据工厂
├── unit/                # 单元测试
│   ├── repositories/    # Repository测试
│   ├── services/        # Service测试
│   ├── providers/       # Provider测试
│   ├── screens/         # Screen测试
│   └── widgets/         # Widget测试
├── bug/                 # Bug修复验证测试
├── verification/        # 功能验证测试
├── experiments/         # 实验性测试
└── reports/             # 测试报告
```

### 主要测试文件

- `test/widget_test.dart` - 主测试文件
- `test/unit/screens/chapter_list_auto_scroll_test.dart` - 自动滚动测试（23个用例）
- `test/unit/screens/chapter_list_scroll_bug_verification_test.dart` - Bug验证测试（7个用例）

### 测试配置

- `dart_test.yaml` - Dart测试配置
- `coverage_config.yaml` - 覆盖率配置
- `playwright.config.ts` - E2E测试配置（Playwright集成）

### 代码质量

**静态分析**:
```bash
flutter analyze                    # 代码分析
flutter analyze --no-fatal-infos   # 严格模式
```

**代码格式化**:
```bash
flutter format lib/                # 格式化代码
flutter format --set-exit-if-changed lib/  # CI检查
```

**依赖管理**:
```bash
flutter pub get                    # 获取依赖
flutter pub upgrade               # 升级依赖
flutter pub outdated              # 检查过时依赖
```

### 开发工具

**数据库工具**:
```bash
# 清理测试数据库
dart run tool/clean_test_database.dart

# 强制重建数据库
dart run tool/force_rebuild_database.dart
```

**字体子集化脚本**:
- `tool/subset_fonts.py` / `tool/subset_fonts_tight.py` - 发布用字体裁剪

## 构建与部署

### 构建配置

```bash
# Android
flutter build apk                              # APK调试版
flutter build apk --release                    # APK发布版
flutter build appbundle --release              # App Bundle（Google Play）

# Windows
flutter build windows                          # Windows可执行文件

# iOS (仅macOS)
flutter build ios                              # iOS应用
flutter build ios --release                    # iOS发布版

# Web（实验性）
flutter build web                              # Web应用
```

### 平台支持

| 平台 | 支持状态 | 说明 |
|------|---------|------|
| Android | ✅ 完整支持 | APK + App Bundle |
| iOS | ✅ 支持开发 | 需要macOS开发环境 |
| Windows | ✅ 支持开发 | 桌面应用（SQLite FFI） |
| Web | ⚠️ 实验性 | sqflite不支持，需替代方案 |

### 版本管理

**当前版本**: 2.0.2-preview.2+111

**版本号规则**: `major.minor.patch+build`

## 常见问题 (FAQ)

### Q: 如何解决API连接失败？

**A**: 检查以下项目：
1. 后端服务是否运行（`http://localhost:3800`）
2. 在设置页面重新配置API地址
3. 检查API Token是否正确
4. 查看日志：`lib/screens/log_viewer_screen.dart`

### Q: 用户插入章节如何保护？

**A**: 数据库操作中 `isUserInserted=1` 的章节：
- 不会被自动删除
- 不会被爬虫更新
- 保留用户编辑内容

### Q: 后端接口变更后，客户端要改哪里？

**A**: 直接改 `ApiServiceWrapper`（`lib/services/api_service_wrapper.dart`）——
本仓不生成 API 客户端代码（OpenAPI 流水线已随 2026-10 的死代码清理整体移除），
后端请求一律手写 Dio 调用。

### Q: Riverpod vs Provider，应该用哪个？

**A**: **使用Riverpod**。
- ✅ 项目已迁移到Riverpod（`flutter_riverpod: ^2.4.9`）
- ❌ Provider已弃用（`pubspec.yaml`中已注释）
- 使用 `ConsumerWidget` + `ref.watch()`
- 查看 `lib/core/providers/` 了解Provider定义

### Q: 如何添加新的Repository？

**A**:
1. 创建 `lib/repositories/your_repository.dart`
2. 继承 `BaseRepository`
3. 注入 `IDatabaseConnection`
4. 在 `lib/core/providers/database_providers.dart` 中添加Provider
5. 使用 `ref.watch(yourRepositoryProvider)` 访问

### Q: 数据库版本如何升级？

**A**:
1. 修改 `lib/core/database/database_connection.dart` 中的版本号
2. 在 `_onUpgrade()` 方法中添加迁移逻辑
3. 测试数据库迁移
4. 更新文档中的版本号

## 相关文件清单

### 核心文件

**应用入口**:
- `lib/main.dart` - 应用入口

**架构层**:
- `lib/core/providers/` - Riverpod 状态管理（40+ 个文件，含派生）
- `lib/repositories/` - 数据访问层（12 个 Repository + base_repository；按 `ls` 实际文件）
- `lib/controllers/` - 控制器层（`lib/controllers/` 下 reader_content + chapter_list/ 子控制器；具体计数以代码为准）
- `lib/services/` - 业务服务层（48+ 个 Service）

**UI层**:
- `lib/screens/` - 完整页面（24+ 个 Screen）
- `lib/widgets/` - UI 组件（50+ 个 Widget）
- `lib/dialogs/` - 对话框（1 个 Dialog）

**数据层**:
- `lib/models/` - 数据模型（25 个 Model）
- `lib/core/database/` - 数据库连接
- `lib/core/interfaces/` - 接口定义

**工具层**:
- `lib/utils/` - 工具类（13个工具）
- `lib/constants/` - 常量定义
- `lib/config/` - 配置文件

**复用代码**:
- `lib/mixins/` - Mixin（1个）

### 配置文件

- `pubspec.yaml` - 项目配置和依赖
- `analysis_options.yaml` - 代码分析规则
- `.gitignore` - Git忽略规则
- `dart_test.yaml` - Dart测试配置
- `coverage_config.yaml` - 覆盖率配置

### 工具和脚本

**Dart工具**:
- `tool/clean_test_database.dart` - 清理测试数据库
- `tool/force_rebuild_database.dart` - 重建数据库

**Python脚本**:
- `tool/subset_fonts.py` / `tool/subset_fonts_tight.py` - 字体子集化
- `tool/publish_resources.dart` - 资源发布（字体/引擎/QNN 运行库）

**Shell脚本**:
- `tool/run_all_tests.sh` / `tool/run_unit_tests.sh` / `tool/run_integration_tests.sh` - 测试批处理

### 测试文件

- `test/widget_test.dart` - 主测试文件
- `test/helpers/` - 测试辅助工具
- `test/mocks/` - Mock对象
- `test/factories/` - 测试数据工厂
- `test/unit/` - 单元测试（repositories, services, providers, screens, widgets）
- `test/bug/` - Bug修复验证
- `test/verification/` - 功能验证
- `test/reports/` - 测试报告

### 构建产物

- `build/` - 构建输出（忽略提交）
- （OpenAPI 生成代码已整体移除，见「FAQ: 后端接口变更后，客户端要改哪里」）

### 平台配置

- `android/` - Android平台配置
- `windows/` - Windows平台配置
- `ios/` - iOS平台配置
- `web/` - Web平台配置

## 开发工作流

### 新功能开发

1. **创建功能分支**
   ```bash
   git checkout -b feature/your-feature-name
   ```

2. **更新数据模型**（如需要）
   - 修改/创建 `lib/models/your_model.dart`
   - 运行 `dart run build_runner build` 生成代码

3. **创建Repository**（如需要）
   - 创建 `lib/repositories/your_repository.dart`
   - 继承 `BaseRepository`
   - 在 `database_providers.dart` 中注册Provider

4. **创建Service**（如需要）
   - 创建 `lib/services/your_service.dart`
   - 在 `service_providers.dart` 中注册Provider

5. **创建Controller**（如需要）
   - 创建 `lib/controllers/your_controller.dart`
   - 协调业务逻辑

6. **编写UI界面**
   - 创建 `lib/screens/your_screen.dart`
   - 使用 `ConsumerWidget` 或 `ConsumerStatefulWidget`
   - 使用 `ref.watch()` 读取状态
   - 使用 `ref.read()` 调用方法

7. **添加测试用例**
   - 单元测试：`test/unit/your_test.dart`
   - Widget测试：`test/widgets/your_widget_test.dart`
   - 运行 `flutter test`

8. **运行代码检查**
   ```bash
   flutter analyze
   flutter format lib/
   flutter test
   ```

9. **提交代码审查**
   ```bash
   git add .
   git commit -m "feat: add your feature"
   git push origin feature/your-feature-name
   ```

### API集成更新

1. **确认后端接口契约**（后端在本仓 `backend/` 目录，契约定义见 `backend/contracts/`）

2. **更新API包装器**（如需要）
   - 修改 `lib/services/api_service_wrapper.dart`（手写 Dio 调用，无生成客户端）

3. **添加转换方法**（如需要）
   - 在对应 model 的 `fromJson` 中适配新字段
   - 方便API模型转换

5. **测试集成功能**
   - 单元测试：Mock API响应
   - 集成测试：连接真实API
   - E2E测试：Playwright自动化

6. **验证错误处理**
   - 网络错误
   - API错误响应
   - 数据解析错误

### 数据库变更

1. **更新Repository**
   - 修改对应的Repository类
   - 添加新方法或字段

2. **添加迁移逻辑**
   ```dart
   // lib/core/database/database_connection.dart
   Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
     if (oldVersion < 22) {
       // 添加新表或修改表结构
       await db.execute('ALTER TABLE xxx ADD COLUMN yyy TEXT');
     }
   }
   ```

3. **更新数据库版本**
   ```dart
   version: 22, // 增加版本号
   ```

4. **测试数据兼容性**
   - 测试从旧版本升级
   - 验证数据迁移正确性

5. **更新模型定义**
   - 修改 `lib/models/your_model.dart`
   - 确保与数据库表结构匹配

6. **验证回滚机制**
   - 测试降级场景
   - 确保不丢失数据

### Riverpod Provider开发

1. **定义状态类**
   ```dart
   class YourState {
     final bool isLoading;
     final List<Item> items;
     final String? error;

     const YourState({
       this.isLoading = false,
       this.items = const [],
       this.error,
     });

     YourState copyWith({...}) => ...;
   }
   ```

2. **创建StateNotifier**
   ```dart
   class YourNotifier extends StateNotifier<YourState> {
     YourNotifier(this.ref) : super(const YourState());

     final Ref ref;

     Future<void> loadData() async {
       state = state.copyWith(isLoading: true);
       try {
         final repository = ref.watch(yourRepositoryProvider);
         final items = await repository.getItems();
         state = state.copyWith(items: items, isLoading: false);
       } catch (e) {
         state = state.copyWith(error: e.toString(), isLoading: false);
       }
     }
   }
   ```

3. **创建Provider**
   ```dart
   final yourProvider = StateNotifierProvider.family<YourNotifier, YourState, String>(
     (ref, id) => YourNotifier(ref),
   );
   ```

4. **使用Provider**
   ```dart
   class YourScreen extends ConsumerWidget {
     @override
     Widget build(BuildContext context, WidgetRef ref) {
       final state = ref.watch(yourProvider('id'));
       final notifier = ref.read(yourProvider('id').notifier);

       return Scaffold(
         body: state.isLoading
           ? CircularProgressIndicator()
           : ListView.builder(
               itemCount: state.items.length,
               itemBuilder: (context, index) => ...,
             ),
       );
     }
   }
   ```

5. **生成代码**（使用注解时）
   ```bash
   dart run build_runner build --delete-conflicting-outputs
   ```

### Bug修复流程

1. **创建Bug分支**
   ```bash
   git checkout -b fix/bug-name
   ```

2. **编写测试用例**
   - 在 `test/bug/` 中创建复现测试
   - 在 `test/unit/` 中编写修复验证测试

3. **修复Bug**
   - 修改相关代码
   - 运行测试验证

4. **更新文档**（如需要）
   - 在 `test/reports/` 中添加Bug报告
   - 更新CLAUDE.md

5. **提交修复**
   ```bash
   git add .
   git commit -m "fix: resolve bug-name"
   git push origin fix/bug-name
   ```

## 架构演进历史

### Phase 1: 初始架构
- Provider状态管理
- DatabaseService单例（已删除，改为 Repository Provider 直连）
- 紧耦合的Service层

### Phase 2: 代码质量改进（当前）
- ✅ 迁移到Riverpod状态管理
- ✅ 引入Repository模式
- ✅ DatabaseConnection接口化
- ✅ Controller层解耦
- ✅ 依赖注入通过Providers
- ✅ DatabaseService门面删除，全部改为 Repository Provider
- ✅ Dify云端链路完全删除，DSL Engine + AI Agent 成为主力

### 未来计划
- 添加更多集成测试
- 优化性能和内存使用
- 增强错误处理和日志
- 改进离线功能

## 参考资源

### 官方文档
- [Flutter Documentation](https://flutter.dev/docs)
- [Riverpod Documentation](https://riverpod.dev)
- [sqflite Documentation](https://pub.dev/packages/sqflite)

### 内部文档
- 根目录CLAUDE.md - 项目总览
- backend/CLAUDE.md - 后端服务文档

### 测试报告
- `test/reports/chapter_list_auto_scroll_test_report.md` - 自动滚动测试报告
- `test/reports/chapter_list_scroll_bug_report.md` - Bug分析报告

---

**文档维护**: 本文档应随代码变更同步更新
**最后更新**: 2026-07-27
**文档状态**: 🔄 已同步现状（2026-07-27 文档系统梳理）
