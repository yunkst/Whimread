import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'reader_edit_mode_provider.g.dart';

/// 阅读器编辑模式状态管理Provider
///
/// 用于管理阅读器的编辑模式状态，支持段落编辑、改写等功能
@riverpod
class ReaderEditMode extends _$ReaderEditMode {
  @override
  bool build() => false;

  /// 切换编辑模式
  void toggle() => state = !state;

  /// 显式设置编辑模式（系统返回/页面退出时收口）。
  void setEnabled(bool value) => state = value;

  /// 启用编辑模式

  /// 禁用编辑模式
}
