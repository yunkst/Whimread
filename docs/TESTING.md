# Whimread 测试与工程门禁

本文档说明当前仓库的测试目录、运行命令和 CI 门禁。源码版本以
`pubspec.yaml` 为准，当前为 `3.4.0-preview.6+180`。

## 测试目录

```text
test/
├── bug/                   # 已复现的回归测试
├── helpers/               # 数据库、fixture 等测试辅助
├── integration/           # 真实 WebView/网络等集成测试，默认不进入 CI
├── screens/               # 屏幕级测试
├── unit/                  # 单元测试
│   ├── architecture/      # 分层、Provider、文件规模守卫
│   ├── controllers/
│   ├── core/
│   ├── database/
│   ├── models/
│   ├── providers/
│   ├── repositories/
│   ├── screens/
│   ├── services/
│   ├── utils/
│   └── widgets/
├── widget/                # 单组件 Widget 测试
└── widgets/               # 按功能域拆分的 Widget 测试
```

仓库没有 `test/scripts/`、`test/e2e/`、`test/performance/` 或旧缓存服务测试套件；
不要使用已删除的 `run_all_tests.dart` 等脚本。

## 常用命令

```bash
# 安装依赖
flutter pub get

# 静态分析
flutter analyze --no-fatal-infos

# CI 等价测试范围（含覆盖率）
flutter test --no-pub --coverage test/unit/ test/bug/ test/widgets/ test/widget/ test/screens/

# 单个回归测试
flutter test --no-pub test/bug/chapter_list_deactivate_ref_disposed_test.dart

# 关系图缓存/布局测试
flutter test --no-pub test/widget/relationship_graph_node_cache_test.dart
```

`test/integration/` 依赖真实 Headless WebView、设备能力或网络，不与 CI 单元测试
混跑。需要验证时使用已连接设备或模拟器单独执行。

## Coverage 门禁

唯一配置来源是 [`coverage_config.yaml`](coverage_config.yaml)：

- `minimum_coverage.lines` 当前为 **35%**；
- `include` 与 `exclude` 使用 glob，先包含再排除；
- 门禁只统计过滤后的源文件行覆盖率。

CI、Shell 和 Windows 脚本都调用同一个 Python 判定器：

```bash
# Unix：跑测试并检查
./scripts/check_coverage.sh

# Unix：只检查已有 coverage/lcov.info
./scripts/check_coverage.sh --no-test

# Windows：跑测试并检查
.\scripts\check_coverage.bat

# Windows：只检查已有数据
.\scripts\check_coverage.bat --no-test
```

也可以直接调用：

```bash
python scripts/analyze_coverage.py --config docs/coverage_config.yaml --lcov coverage/lcov.info
```

以下情况一律失败，不会跳过门禁：

1. `coverage/lcov.info` 缺失；
2. 没有任何 `SF:` 记录；
3. 没有任何 `DA:` 记录；
4. `include/exclude` 过滤后没有文件或总行数为 0；
5. 行覆盖率低于配置阈值。

需要 HTML 报告时可追加 `--html`；该选项要求本机安装 `genhtml`。

## CI 新鲜度校验

`.github/workflows/flutter-ci.yml` 在代码生成后立即执行：

```bash
dart run build_runner build --delete-conflicting-outputs
git diff --exit-code
```

因此提交前必须重新生成并提交所有 `.g.dart` 等生成产物。不要手改生成文件。
CI 随后运行静态分析、测试和统一 Coverage 门禁。

## 测试编写约定

- 固定等待优先改为 `Completer`、Stream 事件、Provider 状态或明确的 UI 条件。
- Widget 测试使用 `pumpAndSettle` 前确认组件不会永久调度帧；力导向布局等持续动画
  应先等待布局停止，再采样稳定状态。
- 异步队列测试等待真实调用/进度事件，不用 `Future.delayed` 猜测执行进度。
- 不使用“只断言对象非 null”“只数期望集合”或“异常被吞即通过”的假绿测试。
- 对失败路径断言失败计数或结果不变量；对抢占路径断言队头与恢复后的执行顺序。
- 架构规则见 [`architecture.md`](architecture.md)，守卫测试为
  `test/unit/architecture/architecture_test.dart`。

## 故障排查

- **编译错误来自生成文件**：运行代码生成后再测试，并检查 `git diff`。
- **CI coverage 失败**：先查看判定器输出的过滤文件数、命中/总行数和阈值；不要
  在 workflow 或脚本中另写阈值。
- **Widget pending timer**：检查测试是否触发真实数据库、日志持久化或未关闭 controller；
  应 override 依赖或关闭资源，而不是随意推进假时钟掩盖。
- **集成测试不可用**：确认设备/模拟器和站点脚本环境；纯 Dart 测试不应伪称覆盖了
  真实 WebView 抢占路径。
