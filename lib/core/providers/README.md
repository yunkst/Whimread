# Riverpod Providers

本目录是应用的依赖注入与状态层：UI 读取 Provider 并调用 Notifier/controller
暴露的意图方法，Provider 组织 Repository、Service 与跨页面状态。完整分层规则见
[`docs/architecture.md`](../../../docs/architecture.md)。

## 当前目录结构

```text
lib/core/providers/
├── service_providers.dart          # 服务 Provider 统一导出
├── services/                       # 核心、AI、网络、数据库服务 Provider
├── database_providers.dart         # 数据库连接、Repository、Writer 注入
├── bookshelf_providers.dart        # 书架列表、站点 Tab、缓存统计
├── bookshelf_mutation_provider.dart# 书架写操作与查询失效
├── chapter_list_providers.dart     # 章节列表、分页、重排、预加载进度
├── chapter_mutation_provider.dart  # 章节写操作
├── chapter_mutation_signal_provider.dart # 章节变更信号
├── chapter_search_providers.dart   # 章节搜索
├── reader_state_providers.dart     # 阅读器当前章与章节内容状态
├── reader_settings_state.dart      # 全局阅读设置
├── reader_edit_mode_provider.dart  # 阅读编辑模式
├── reader_mark_signal_providers.dart # 标注/书签变更信号
├── continue_reading_providers.dart # 续读信息
├── reading_context_providers.dart  # Agent 当前阅读上下文
├── relationship_graph_providers.dart # 关系图快照
├── character_providers.dart        # 角色列表与图集
├── side_story_*                    # 番外查询、写操作与信号
├── scenario_session*.dart          # Agent 会话状态及 part 扩展
├── scenario_sessions_provider.dart # 多场景会话容器
├── agent_*                         # Agent 事件、启动、场景与子 Agent
├── chat_session_providers.dart     # 聊天会话记录
├── text_game_providers.dart        # 文字游戏
├── llm_providers_provider.dart     # LLM 供应商与模型发现
├── extraction_task_providers.dart  # WebView 提取任务状态
├── webview_providers.dart          # WebView、站点脚本与书签
├── find_book_providers.dart        # 找书偏好、站点与最近记录
├── theme_provider.dart             # 主题
├── ui_providers.dart               # 首页 Tab、重启、备份服务
└── *.g.dart                        # 生成文件，不手改
```

## 主要 Provider

| 领域 | Provider/Notifier | 说明 |
| --- | --- | --- |
| 数据库 | `databaseConnectionProvider` | 应用数据库连接 |
| 数据库 | `novelRepositoryProvider`、`chapterRepositoryProvider`、`characterRepositoryProvider` | Repository 注入 |
| 书架 | `bookshelfShelvesProvider`、`shelfNovelsProvider`、`shelfCacheStatsProvider` | 书架查询 |
| 书架 | `bookshelfMutationProvider` | 新增、删除、封面回填等写操作 |
| 章节 | `chapterListProvider(novel)` | 章节列表与分页状态 |
| 章节 | `chapterMutationProvider`、`chapterMutationSignalProvider(novelUrl)` | 写操作及变更通知 |
| 阅读器 | `chapterContentStateNotifierProvider` | 当前章节内容状态与世代校验 |
| 阅读器 | `readerSettingsStateNotifierProvider` | 全局阅读设置 |
| 预加载 | `preloadServiceProvider`、`preloadProgressByUrlProvider` | 队列服务与进度事件 |
| Agent | `scenarioSessionsProvider`、`currentSessionProvider`、`agentEventsProvider` | 多场景会话与事件 |
| Agent | `readingContextProvider` | 当前小说/章节/引用上下文 |
| 提取 | `extractionTaskNotifierProvider` | WebView 提取任务阶段 |
| UI | `themeNotifierProvider`、`homeTabNotifierProvider` | 主题与首页 Tab |

## 约定

- 新增共享可变状态使用代码生成式 `@riverpod Notifier` / `AsyncNotifier`。
- 不在 `lib/screens/` 定义 Provider；页面私有临时状态才使用 `setState`。
- UI 不直接读取 Repository 写库，统一调用 mutation/controller 暴露的方法。
- `build()` 只构造状态与依赖，不执行会写 Provider 的副作用；需要启动任务时使用
  microtask、post-frame 或明确的生命周期回调。
- 异步回写必须校验世代/令牌，过期结果不得覆盖新状态。
- Provider 不持有 `BuildContext` 或 `WidgetRef`；服务和控制器通过构造函数或 `Ref`
  接收依赖。
- `*.g.dart` 由 build_runner 生成。修改 Provider 后运行：

```bash
dart run build_runner build --delete-conflicting-outputs
git diff --exit-code
```

CI 会执行相同新鲜度校验，生成文件未提交会导致失败。

## 使用

### ConsumerWidget

```dart
class NovelList extends ConsumerWidget {
  const NovelList({super.key, required this.shelf});

  final Bookshelf shelf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final novelsAsync = ref.watch(shelfNovelsProvider(shelf));
    return novelsAsync.when(
      data: (novels) => ListView(
        children: novels.map((novel) => Text(novel.title)).toList(),
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => Center(child: Text('加载失败：$error')),
    );
  }
}
```

### 调用写操作

```dart
final added = await ref.read(bookshelfMutationProvider.notifier).addNovel(novel);
```

具体方法签名以 `bookshelf_mutation_provider.dart` 为准；写操作负责刷新相关查询，
页面不要自行维护第二份书架缓存。

### 测试 override

```dart
final container = ProviderContainer(
  overrides: [
    chapterRepositoryProvider.overrideWithValue(fakeRepository),
  ],
);
addTearDown(container.dispose);
```

Widget 测试使用 `ProviderScope(overrides: [...])`。异步 Provider 用
`container.read(provider.future)` 等待真实完成；队列/流用事件驱动，不用固定睡眠。

## 存量迁移

仓库仍保留部分 `StateNotifierProvider` / `StateProvider` 兼容实现，例如
`webview_providers.dart`、`llm_providers_provider.dart`、`scenario_sessions_provider.dart`、
`text_game_providers.dart`。这些是架构守卫 allowlist 中的存量债，只减不增；新代码
不要复制旧模式。Provider 规模与依赖方向由
`test/unit/architecture/architecture_test.dart` 守护。
