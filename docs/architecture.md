# Whimread 架构与重构约定

本文档记录 2026-12-27 全仓架构重构后确定的分层、状态管理、阅读器交互与工程约束，
并同步 `3.4.0-preview.6` 的工程门禁。新代码必须遵守；旧代码的存量债登记在
`test/unit/architecture/architecture_test.dart` 的 allowlist 中，只减不增。

## 1. 分层与依赖方向

```
presentation   lib/screens, lib/widgets
      ↓ 只读状态 + 派发意图
application    lib/core/providers（Notifier/AsyncNotifier）, lib/controllers
      ↓
domain/service lib/services（纯逻辑/IO 编排，不依赖 Flutter UI）
      ↓
data           lib/repositories（接口 + 实现）→ SQLite / 网络
```

依赖规则：

- **R1** `screens/`、`widgets/` 不直接 import `sqflite`、`database_connection.dart`、
  `repositories/` 实现类；取数与写操作经 feature controller / query provider。
- **R2** `services/`、`controllers/` 不反向 import `screens/`、`widgets/`、
  `package:flutter/material.dart`；纯算法/几何模块（如分页排版、段落度量）如需共享，
  应下沉到 `lib/services` 或 `lib/models`，不得由 `widgets/` 目录承载业务服务。
  控制器不得接收 `WidgetRef`。
- **R3** 共享可变状态统一使用 Riverpod 生成式 `@riverpod Notifier / AsyncNotifier`；
  冻结新增 `StateNotifierProvider` / `StateProvider` / `ChangeNotifierProvider` 以及
  手写全局单例 Controller。屏幕私有、与外部无关的临时 UI 状态可继续使用 `setState`。
  新 Provider 文件放在 `lib/core/providers/`，不得定义在 `lib/screens/`。
- **R4** 文件规模预算：screen / controller ≤ 600 行；service / widget ≤ 800 行。
  超限文件登记在 allowlist，拆分后移除条目。
- **R5** UI 使用设计令牌与公共组件：`AppColors`、`AppTypography`、
  `lib/core/theme/app_spacing.dart` 的 `AppSpacing`、`lib/core/theme/app_motion.dart`
  的 `AppMotion`；`lib/core/constants/` 下的同名文件仅作兼容旧 import。
  确认框、空态、错误态、底部面板优先复用 `lib/widgets/common/`。
- **R6** SQL 只出现在 `lib/repositories/` 与 `lib/core/database/`（备份恢复路径在
  allowlist 中单独登记）。

跨层调用约定：

- UI 不拼派生缓存、不直接 `ref.read(repositoryProvider).xxx` 写库；由 feature
  controller 统一协调 loading / error / invalidate。
- 服务与控制器通过构造函数注入依赖或使用 `Ref`；跨模块通信使用明确的命令/查询
  方法或事件，不持有多份同源状态（章节身份、设置、进度等只保留一个权威来源）。
- 异步操作必须遵守“世代/令牌”模式：发起时捕获世代，await 之后校验仍是最新，
  过期结果不得写入状态或触发副作用。

## 2. 状态管理约定

- 标准写法：`@riverpod class XxxController extends _$XxxController`，
  `build()` 返回不可变状态；状态变更通过 Notifier 方法暴露意图。
- UI 只读状态并在 Intent 方法上派发操作；不在 `build()` 中产生副作用，不在
  `build()` 内调用会触发 Provider 写入的方法（需要时放入 post-frame）。
- 屏幕私有状态（滚动控制器、动画控制器、输入焦点、展开态）留在 State 内。
- 禁用/存量的手写 `StateNotifierProvider` 等登记在架构测试 allowlist，新增即失败。
- Provider 内部不持有 `BuildContext`；需要 UI 反馈时返回结果由 UI 侧处理。

## 3. 阅读器交互规范（2026-12-27 调研落地）

调研对象：微信读书、起点/QQ 阅读、番茄免费小说、Apple Books、Kindle、Google Play
Books、开源阅读 Legado、七猫阅读器排版实践。来源摘要见本文末尾。

### 3.1 点击热区

- 水平三等分：左 1/3 = 上一页，中间 1/3 = 呼出/收起菜单（永不翻页），右 1/3 = 下一页。
- 选区存在时首次点击只清除选区，不翻页（保持既有行为）。
- 全局偏好 `tapToTurnPages`（默认开）：关闭后点击任意位置只切换菜单，滑动翻页保留。
  UI 入口：阅读设置 → 翻页 → “点击左右区域翻页”开关。

### 3.2 章节边界（覆盖 / 平移 / 无动画一致）

- 当前章末页继续左滑或点击右区：直接进入下一章第 0 页；当前章首页反向操作：
  落到上一章最后一页；不要求用户二次操作。
- 下一章已预取并预分页：播放与章内一致的覆盖 / 平移翻页动画，将下一章首页作为
  incoming page；无动画模式就绪即硬切。
- 下一章未就绪：保留当前页画面 + 轻量加载指示（禁止整页骨架/白屏），期间锁定或
  合并重复输入（至多记录一次待执行方向）；加载完成后执行翻页动画/硬切；失败停留
  原页并提供轻量重试，交互解锁。
- 全书最后一章末页继续向后：提示“已读完全书”；第一章反向同理。
- 动画与跨章加载期间输入锁定或合并，防止连点跨过多章。

### 3.3 预取与预分页

- 进入/切换到当前章后，后台预取上一章与下一章正文（缓存优先，不污染全局
  `chapterContentStateNotifierProvider`），并预分页：下一章第 0 页、上一章末页。
- 预分页复用 `ReaderPaginator` / `paginateChapter`；页缓存 `ReaderPageCache` LRU，
  key = `chapterUrl + layoutKey + contentSize + textScaler + 正文 hash`。
- 排版参数（字号/行距/字体/页边距等）、窗口尺寸、正文内容变化时整键失效；
  连续快速翻章取消陈旧任务，不写回旧结果。
- 预取不用全局 `PreloadService.pause/resume` 抢占主加载链路；当前章仍走既有
  内容加载流程。

### 3.4 位置与进度

- 跨章落定后更新当前章、阅读进度与章内锚点；翻页/滑动/点击共用同一套换页状态机。
- 排版变化（字号/行距/边距/字体/窗口）保持当前阅读位置：按页首（段号, 段内偏移）
  在新排版中重新定位，不按固定页码恢复。
- 阅读设置全局统一（所有书籍共享），每本书只保存进度与锚点。

## 4. 当前存量债（架构守卫 allowlist，只减不增）

2026-12-27 重构后剩余条目：

- R2：`reader_concat_controller.dart`（滚动拼接几何与 Flutter 控制器耦合）、
  `native_crash_reporter.dart` / `contextual_agent_launcher.dart`（服务层承载弹窗入口）、
  `logger_service.dart`（Level→IconData）。
- R3：仍在使用的 `StateNotifierProvider` / `StateProvider`（`webview_providers`、
  `llm_providers_provider`、`scenario_sessions_provider`、`text_game_providers` 等 10 个
  `core/providers` 文件 + `screens/text_game/text_game_play_controller.dart`）待按模块迁移到
  `@riverpod`；`settings_screen.dart` 的 `backupFilePickerProvider` 待迁入 `core/providers/`。
- R4：`reader_screen.dart`（2543 行——分页会话/预取/翻页/排版/外壳已拆出，余
  selection/marks/bookmark/rewrite/edit/chrome 待下一轮抽取）、`reader_concat_controller.dart`（968 行）。
- 其余 God 文件（`webview_extract_scenario`、`agent_tools`、`agent_loop`、`scenario_session`、
  `backup_service`、`database_migrations`、`book_page_screen`、`settings_screen`、
  `bookshelf_screen`、`text_game_play_screen`、`character_detail_screen`、`site_script_card`、
  `text_game_scenario`、`reader_page_view`、`reader_settings_sheet`）均已拆分到预算内并移出 allowlist。

## 5. 工程门禁与验证

- `flutter analyze --no-fatal-infos` 零问题。
- CI 代码生成后执行 `git diff --exit-code`：`.g.dart` 等生成产物必须与源码同步，
  不手改生成文件。
- 全量 `flutter test`（CI 运行 `test/unit test/bug test/widgets test/widget test/screens`）。
- Coverage 唯一配置为 `docs/coverage_config.yaml`，当前行覆盖率阈值 35%；
  `scripts/analyze_coverage.py` 是 CI、Shell、Windows 脚本共用的判定器。
  缺失 lcov、无 SF、无 DA、过滤后总行数为 0 都必须失败，include/exclude 必须生效。
- 架构守卫：`test/unit/architecture/architecture_test.dart` 扫描源码校验 R1–R4、R6
  与 Provider 约定；allowlist 只减不增。
- 异步测试优先用 Completer、Stream 事件、Provider 状态或明确 UI 条件驱动；禁止用
  固定睡眠猜测竞态顺序，也禁止只断言对象非 null 的假绿测试。
- 发布前：`flutter build apk --release`、模拟器走路（书架 → 阅读器四种模式跨章/预取/
  点击开关/编辑/设置 → AI 会话烟测）与 `git diff --check`。

## 6. 调研来源（阅读器交互）

- 七猫技术团队《阅读器排版篇》：https://tech.qimao.com/reader
- 华为阅读器翻页最佳实践：
  https://developer.huawei.com/consumer/cn/doc/best-practices/bpta-reader-page-flip
- 腾讯云 iOS 阅读器翻页实现：https://cloud.tencent.com/developer/article/1585676
- 微信读书分片加载分析：https://juejin.cn/post/7702433637682577443
- 微信读书官方操作指引：https://sj.qq.com/blog/1774607873243
- Kindle 操作指南：
  https://www.dummies.com/article/technology/electronics/tablets-e-readers/kindles/how-to-move-through-a-book-on-your-kindle-paperwhite-157130
- Apple Books 官方文档：https://support.apple.com/guide/iphone/read-books-iphc1af7c57/ios
- 开源阅读 Legado（ReadView 三等分热区实现）：https://github.com/CCSSNE/legadoC
- legado-fast-page（章末预加载插件）：https://github.com/caffetsong/legado-fast-page
- 番茄竞品分析：https://www.woshipm.com/evaluating/4421922.html
- Google Play Books Focus 模式：
  https://android.gadgethacks.com/news/google-play-books-focus-mode-explained-features-rollout
- 手势与动效原则：https://www.smashingmagazine.com/2016/10/in-app-gestures-and-mobile-app-user-experience
