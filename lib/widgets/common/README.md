# 通用 UI 组件

本目录只保留当前仍在使用的对话框、导航栏、按钮和标记组件。旧的
`async_state_widget.dart`、`loading_widget.dart`、`error_widget.dart`、
`loading_states.dart`、`title_row.dart` 等文件已删除，不再从 `common_widgets.dart`
导出。

## 当前组件

| 文件 | 组件 | 用途 |
| --- | --- | --- |
| `base_dialog.dart` | `BaseDialog`、`DialogCreatorsMixin` | 无状态对话框的统一宽度、圆角、阴影与标题样式 |
| `base_stateful_dialog.dart` | `BaseStatefulDialog`、`BaseStatefulDialogState` | 需要管理 controller/焦点生命周期的有状态对话框基类 |
| `confirm_dialog.dart` | `ConfirmDialog` | 确认/取消操作，可标记危险操作 |
| `text_prompt_dialog.dart` | `TextPromptDialog` | 单行文本输入，返回 trim 后的字符串或 `null` |
| `wh_button.dart` | `WhButton`、`WhButtonSm`、`WhButtonVariant` | 主操作、AI 操作与次要操作按钮 |
| `library_app_bar.dart` | `LibraryAppBar` | 书馆主题 AppBar，支持副标题、品牌方块和 actions |
| `bottom_sheet_header.dart` | `BottomSheetHeader` | 底部面板统一标题与关闭入口 |
| `beta_tag.dart` | `BetaTag` | 功能Beta标记 |

`common_widgets.dart` 目前只导出 `BetaTag` 与 `ConfirmDialog`。其余组件按文件直接
导入，避免依赖一个不断扩张的 barrel 文件。

## 导入

```dart
import 'package:novel_app/widgets/common/confirm_dialog.dart';
import 'package:novel_app/widgets/common/library_app_bar.dart';
import 'package:novel_app/widgets/common/wh_button.dart';
```

## 用法

### 确认对话框

```dart
final confirmed = await ConfirmDialog.show(
  context,
  title: '删除章节',
  message: '删除后无法恢复，是否继续？',
  confirmText: '删除',
  isDangerous: true,
);
if (confirmed == true) {
  // 执行删除
}
```

### 文本输入

```dart
final name = await TextPromptDialog.show(
  context,
  title: '重命名分组',
  initialValue: currentName,
  label: '分组名',
);
if (name != null && name.isNotEmpty) {
  // 保存名称
}
```

### 按钮

```dart
WhButton(
  label: '继续阅读',
  icon: Icons.book,
  onPressed: onContinueReading,
)

WhButtonSm(
  label: 'AI 改写',
  variant: WhButtonVariant.amber,
  onPressed: onRewrite,
)
```

### AppBar

```dart
Scaffold(
  appBar: LibraryAppBar(
    title: '我的书架',
    subtitle: 'Midnight Library',
    actions: [IconButton(onPressed: onSearch, icon: const Icon(Icons.search))],
  ),
)
```

## 约定

- 新组件优先复用 `lib/core/theme/` 下的 `AppColors`、`AppTypography`、
  `AppSpacing`、`AppMotion`；`lib/core/constants/` 下的同名文件只是兼容旧 import。
- 对话框统一继承 `BaseDialog` 或 `BaseStatefulDialog`，不要在各页面复制
  `AlertDialog` 样式。
- 组件不直接读取数据库或 Repository；状态与命令由上层 Provider/controller 提供。
- 新增公共组件时补充 README 和 `test/unit/widgets/wh_common_components_test.dart`
  等对应测试，并运行 `flutter analyze`。

更多对话框示例见 [`DIALOG_README.md`](DIALOG_README.md)，历史用法汇编见
[`USAGE_EXAMPLES.md`](USAGE_EXAMPLES.md)；若示例引用已删除组件，以本 README 的
当前文件清单为准。
