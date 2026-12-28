# Whimread — Flutter 客户端模块文档

> 「随心阅读」Flutter 客户端。详细架构约定见 [docs/architecture.md](docs/architecture.md)。
> 本文件只保留当前事实与开发约定；历史变更记录请查看 git history。

## 技术栈

- Flutter 3.35.5（CI 锁定）/ Dart 3.x；本地常用 Flutter 3.32.x
- Riverpod（`@riverpod` 代码生成 + AsyncNotifier/Notifier 为主）
- SQLite（sqflite，`DatabaseMigrations.currentVersion = 59`）
- Headless WebView + 本地 JS 提取脚本（OCR 还原字体反爬）
- AI：BYOK 直连 OpenAI 兼容供应商（`llm_configs` + 安全存储 Key）
- 本地能力：Local Dream 嵌入式生图、备份/恢复（`.whimread` v1）、媒体缓存、关系图

## 常用命令

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test --no-pub test/unit/ test/bug/ test/widgets/ test/widget/ test/screens/
dart run build_runner build --delete-conflicting-outputs
flutter build apk --release --split-per-abi
```

- 测试目录：`test/unit`（含 `test/unit/architecture/architecture_test.dart` 架构守卫）、
  `test/bug`、`test/widgets`、`test/widget`、`test/screens`；`test/integration` 与
  `integration_test/` 依赖真实 WebView/网络，暂未纳入 CI。
- 覆盖率：CI 行覆盖率门槛 35%（2026-12-27 本地实测约 55%），配置见
  `docs/coverage_config.yaml` 与 `.github/workflows/flutter-ci.yml`。

## 目录结构

```
lib/
  main.dart                     # 启动、全局异常、ProviderContainer、资源门卫
  core/
    database/                   # DatabaseConnection + migrations/（v1→v59 分段）
    interfaces/repositories/    # I*Repository 接口
    navigation/                 # HomeTab 单一真相源
    providers/                  # Riverpod Providers / feature controllers
    theme/                      # AppColors / AppTypography / AppSpacing / AppMotion
    constants/                  # 兼容 re-export 与少量常量
  models/                       # 数据模型 / 纯领域值对象
  repositories/                 # SQLite 仓储实现（SQL 只允许出现在这里）
  services/
    novel_agent/                # AgentLoop 及其协作者、tool_definitions/、scenarios/
    reader_pagination/          # 分页算法、PageCache（ParagraphMetrics/ChapterParagraphs 在 models/）
    backup/                     # BackupService 协作类（archive/偏好/DB 快照）
    dsl_engine/                 # LLM 流式客户端、重试、工具调用解析
    media/ image_generation/ ocr/ local_dream_embedded/ llm_logger/ …
  controllers/                  # 应用层控制器（reader_paged_book、reader_content、…）
  screens/                      # 页面（reader、bookshelf、book_page、settings、text_game…）
  widgets/                      # 展示组件（common/ reader/ bookshelf/ book_page/ …）
  utils/                        # 纯工具（锚点数学、错误处理、Toast…）
docs/                           # architecture.md、text_game.md、coverage_config.yaml 等
tool/ scripts/                  # 发布资源、QA 夹具、覆盖率/架构脚本
```

## 架构分层（硬规则，由架构测试守护）

```
presentation (screens/widgets)
  → feature controller (@riverpod Notifier/AsyncNotifier)
  → domain/service（纯逻辑，不依赖 Flutter/WidgetRef）
  → repository interface → SQLite/网络
```

- R1 UI 不直接 import `sqflite` / `database_connection.dart` / `repositories/` 实现。
- R2 `services/`、`controllers/` 不反向依赖 `screens/`、`widgets/`、`material.dart`；
  controller 不接收 `WidgetRef`。
- R3 共享可变状态统一使用 `@riverpod` 生成式 Notifier/AsyncNotifier；冻结新增
  `StateNotifierProvider` / `StateProvider` / `ChangeNotifierProvider`；Provider 定义
  放 `lib/core/providers/`，不得写在 `screens/`。屏幕私有临时状态可用 `setState`。
- R4 文件预算：screen/controller/provider ≤600 行；service/widget ≤800 行。
- R5 UI 使用设计令牌（`core/theme/`）与 `widgets/common/` 公共组件。
- R6 SQL 只出现在 `repositories/` 与 `core/database/`（备份恢复白名单）。

存量债登记在 `test/unit/architecture/architecture_test.dart` allowlist，只减不增。
异步流程遵守「世代/令牌」模式：发起时捕获世代，await 后校验仍为最新，过期结果丢弃。

## 核心子系统速览

- **阅读器**：`ReaderScreen` 组合 `ReaderShell`；分页与滚动共用外壳/全局阅读设置
  （`reader_preferences_v2` 单键原子快照，旧按书设置自动迁移）。分页支持跨章连续翻页：
  三等分热区（左上一页/中菜单/右下一页）、末页滑动或点击无缝进入下一章、
  邻章预取 + 预分页（`ReaderPageCache`/`paginateChapter`，不污染全局内容状态）、
  加载期保留原页 + 轻量指示、`tapToTurnPages` 全局开关。交互规范与调研来源见
  `docs/architecture.md`。
- **Agent**：`AgentLoop`（编排） + `agent_loop_stream/tools/compaction/retry/message_chain`
  协作者；`ScenarioSession` 按 `scenarioId` 隔离运行时（runId 过滤、消息链四方同步、
  压缩/回滚/重试原子重写 DB）。工具 schema 位于 `services/novel_agent/tool_definitions/`。
- **文字游戏**：`TextGameScenario`（GM 工具协议）+ `TextGamePlayController` 投影；
  进度/设定存 `text_games` + `chat_sessions`。
- **备份恢复**：`BackupService` 门面 + `services/backup/`（archive codec、偏好白名单、
  SQLite 快照/回滚）；`.whimread` v1 格式，明确排除 API Key 与安全存储凭据。
- **数据库**：`DatabaseMigrations` 门面 + `core/database/migrations/` 版本段文件；
  升版必须写迁移 + 迁移测试（现有 v1→v59 全覆盖），不改已发布迁移语义。

## 页面与导航

- 底部 4 Tab（`HomeTab` 单一真相源）：书架 / 找书 / 文字游戏 / 我的（设置）。
- 主要页面：书架、找书（WebView 浏览器 + 站点脚本）、作品页（目录/人物/设定/番外/互动）、
  阅读器（滚动/分页覆盖/平移/无动画）、Agent Chat、角色/大纲/背景设定、文字游戏、
  设置（AI、阅读设置、备份恢复、诊断、关于）。

## 开发约定

- 提交用 Conventional Commits + 中文描述；一仓一事一 commit（仅在用户要求时提交）。
- 新增/修改 Riverpod provider 后跑 `build_runner`，不要手改 `.g.dart`。
- UI 文案使用中文；品牌名 Whimread /「随心阅读」。
- 不在 `build()` 内产生副作用或写 Provider；异步后使用 `mounted` 守卫。
- 不改变数据库 schema 时不要新增迁移；需要时同步 `database_migrations` 与测试。
- 阅读器交互/文件预算/新增配置必须满足 `docs/architecture.md` 与架构守卫测试。

## Bug 修复闭环（USB adb / 模拟器）

- adb：`D:\software\androidSDK\platform-tools\adb.exe`（已在 PATH），包名
  `com.example.novel_app`；模拟器 AVD `Medium_Phone_API_35`，启动须剥离代理
  （`env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy emulator -avd Medium_Phone_API_35`）。
- 流程：取证（adb 截图/logcat、App 内导出问题报告）→ 逻辑层失败单测（新 bug 放
  `test/bug/`）→ 修复 → `flutter analyze` 零问题 + 定向测试 → release APK 装到设备验收 →
  回归通过后再按需发预览版（见 novel-app-release）。

## 相关文档

- [docs/architecture.md](docs/architecture.md) — 分层/状态/阅读器交互规范与工程门禁
- [docs/text_game.md](docs/text_game.md) — 文字游戏设计与协议
- [docs/TESTING.md](docs/TESTING.md)、[docs/COVERAGE_GUIDE.md](docs/COVERAGE_GUIDE.md)
- [docs/logging-guidelines.md](docs/logging-guidelines.md)
