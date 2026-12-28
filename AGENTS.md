# Whimread — Flutter 客户端

> AI 原生小说阅读平台「随心阅读」的 Flutter 客户端。
> 模块级文档见 [CLAUDE.md](CLAUDE.md)，架构/状态/阅读器交互硬规则见
> [docs/architecture.md](docs/architecture.md)（由 `test/unit/architecture/architecture_test.dart` 守护）。

## 技术栈

- Flutter 3.35.x（CI 锁定）/ Dart 3.x
- Riverpod（代码生成）状态管理
- SQLite（drift 前身 sqflite 体系）本地书架/章节/角色/大纲
- Headless WebView + 本地 JS 提取脚本（章节获取，支持字体反爬 OCR 还原）
- AI 接入：BYOK 直连用户自配的 OpenAI 兼容供应商（`llm_configs` 表 + 安全存储 Key，
  多供应商管理与模型列表拉取）；客户端零后端依赖

## 常用命令

```bash
flutter pub get
flutter analyze
flutter test test/unit/ test/bug/
dart run build_runner build --delete-conflicting-outputs   # Riverpod/mock 代码生成
flutter build apk --release --split-per-abi
```

## 目录速览

```
lib/                  # 全部业务代码
  core/               # providers / theme / database / constants
  services/           # API / novel_agent / dsl_engine / device / media …
  screens/ widgets/   # 页面与组件
  models/ repositories/
android/ ios/ web/ windows/ linux/ macos/
assets/               # 字体 / 模型 / 图片
docs/                 # 开发者文档（架构图 / 日志规范 / 计划）
tool/                 # 测试脚本 / 字体子集化
```

## 规则

- 提交遵循 Conventional Commits（中文描述），一仓一事一 commit
- Riverpod provider 新增后跑 build_runner，勿手改 .g.dart；共享可变状态使用 `@riverpod` Notifier/AsyncNotifier
- UI 不直接依赖数据库/仓储实现，service/controller 不依赖 UI 层（见 docs/architecture.md 与架构守卫测试）
- 数据库升版（`lib/core/database/migrations/`）必须写迁移 + 补测试
- UI 文案使用中文；对外品牌名 Whimread /「随心阅读」

## Bug 修复闭环（USB adb 自动化）

用户手机开 USB 调试连电脑。adb 在 `D:\software\androidSDK\platform-tools\adb.exe`（已在 PATH），
包名 `com.example.novel_app`。手机连不上时用**本地模拟器**迭代：

- 模拟器：AVD `Medium_Phone_API_35`（API 35, x86_64），emulator 在
  `D:\software\androidSDK\emulator\emulator.exe`
- ⚠️ **启动必须剥离代理环境变量**（shell 里 http_proxy=127.0.0.1:7897 会被
  模拟器注入 guest 导致 adbd 握手卡 `offline`）：
  `env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy emulator -avd Medium_Phone_API_35`
- 等 `adb -s emulator-5554 shell getprop sys.boot_completed` = 1 再操作

流程：

1. **取证（自动）**：`adb devices` 确认设备 → 截图 `adb exec-out screencap -p`、
   `adb logcat -d`（release 包无 Flutter 日志，仅原生崩溃/ANR）；
   **主力取证是 App 内**「设置 → 日志查看 → 🐞 导出问题报告」：一键打包
   通用日志 + 最近 LLM 调用 + 版本/平台，落到
   `/storage/emulated/0/Android/data/com.example.novel_app/files/`，
   `adb pull` 直接拉到电脑分析
2. **复现**：逻辑层先固化成失败单测（新 bug 放 `test/bug/`）；UI 层可
   `adb shell am start` + `input tap` 驱动，或 `flutter run -d <设备>` 真机调试
   （热重载 + 全量日志）
3. **修复**：失败用例转绿 + analyze 零问题
4. **真机验证（免发布）**：`flutter build apk --release` → `adb install -r` →
   `adb shell am start -n com.example.novel_app/.MainActivity`，用户当场验收
5. 回归通过后再走 novel-app-release 技能发预览版
