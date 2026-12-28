/// Riverpod UI Providers
///
/// 此文件提供UI状态管理相关的 Providers。
///
/// **功能域**:
/// - [HomeTabNotifier] - 底部导航 Tab 状态管理
///
/// **架构原则**:
/// - UI层只触发事件（调用Notifier方法）
/// - Notifier处理业务逻辑和更新状态
library;

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../services/backup_service.dart';
import '../../services/logger_service.dart';
import '../navigation/home_tab.dart';
import 'database_providers.dart';

part 'ui_providers.g.dart';

/// 应用 UI 重启回调。
///
/// 生产由 main.dart 注入：释放旧 ProviderContainer 后重新 runApp。
/// 测试可覆盖为普通回调，以验证恢复完成后确实请求重启。
typedef ApplicationRestartCallback = void Function();

/// 由 main 在启动时赋值；默认实现保留为安全兜底。
ApplicationRestartCallback? applicationRestartHandler;

/// 请求重建 ProviderContainer 与整个应用 UI。
void restartApplicationUi() {
  final handler = applicationRestartHandler;
  if (handler == null) {
    LoggerService.instance.w(
      '应用重启请求被忽略：尚未注册重启处理器',
      category: LogCategory.ui,
      tags: ['restart', 'missing-handler'],
    );
    return;
  }
  handler();
}

final applicationRestartProvider =
    Provider<ApplicationRestartCallback>((ref) => restartApplicationUi);

/// 备份服务 Provider，供设置页注入 fake/ mock。
final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(
    providerKeyStore: ref.read(llmProviderKeyStoreProvider),
  );
});

// ==================== Home Tab Switcher ====================

/// 当前选中的底部导航 Tab
///
/// 状态是 [HomeTab] 枚举而非裸 int：Tab 的顺序/文案/图标定义在枚举里，
/// 页面栈与导航栏都由它派生，任何地方不再出现魔法索引。
/// HomePage 监听此 Provider 切换 Tab；其他页面可通过
/// `ref.read(homeTabNotifierProvider.notifier).state = ...` 切换 Tab。
@riverpod
class HomeTabNotifier extends _$HomeTabNotifier {
  @override
  HomeTab build() {
    return HomeTab.bookshelf;
  }

  /// 跳转到指定 Tab
  void switchTo(HomeTab tab) {
    if (state != tab) {
      state = tab;
    }
  }
}
