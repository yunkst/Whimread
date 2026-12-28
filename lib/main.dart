import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/navigation/home_tab.dart';
import 'screens/home_tab_pages.dart';
import 'screens/onboarding/onboarding_screen.dart';
import 'screens/resource_bootstrap/resource_bootstrap_screen.dart';
import 'services/app_update_service.dart';
import 'services/app_resource_manager.dart' show ResourceItemStatus;
import 'services/app_update_result.dart';
import 'services/backup_service.dart';
import 'core/providers/image_model_download_providers.dart';
import 'core/providers/theme_provider.dart';
import 'core/providers/onboarding_providers.dart';
import 'core/providers/ui_providers.dart';
import 'core/providers/agent_scenario_provider.dart';
import 'core/providers/resource_bootstrap_providers.dart';
import 'core/theme/app_colors.dart';
import 'utils/toast_utils.dart';
import 'utils/cancellation_token.dart';
import 'widgets/common/confirm_dialog.dart';
import 'services/logger_service.dart';
import 'services/llm_logger/llm_logger.dart';
import 'services/native_crash_reporter.dart' show NativeCrashReporter;
import 'services/novel_agent/agent_scenario.dart';
import 'services/novel_agent/tool_confirmation.dart';
import 'services/startup_prompts_runner.dart';
import 'widgets/app_update_dialog.dart';
import 'widgets/startup_splash.dart';

/// 已记录的全局异常签名 hash（前 200 字符）集合，用于去重。
///
/// 4 层全局异常捕获可能对同一条异常触发多次回调，
/// 此函数对签名去重避免日志中重复 2-3 次。
///
/// 容量上限 8 条；溢出时按 FIFO 移除最早插入的条目（而非 LRU），
/// 因为这里只想压住同一异常的重复上报，不需要"最近最常抛出"的语义。
final _seenErrorSignatures = <int>{};

/// 应用标题（用于 MaterialApp.title，在任务切换器/窗口标题上展示）。
/// 遵循项目规则：UI 文案中文、品牌名「随心阅读」。
const String kAppTitle = '随心阅读';

/// 根 Navigator key：供无 BuildContext 的 Agent 工具确认弹窗定位宿主。
GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// 高风险 Agent 工具（删除章节/角色等）的人工确认对话框。
/// 未注册/取不到 Navigator 时 fail-closed 拒绝执行。
Future<bool> _confirmDestructiveTool(
  String toolName,
  Map<String, dynamic> arguments,
  CancellationToken? cancellationToken,
) async {
  final navState = appNavigatorKey.currentState;
  final context = navState?.overlay?.context;
  if (context == null) return false;
  final summary = <String>[];
  arguments.forEach((k, v) {
    if (summary.length >= 3) return;
    final s = '$v';
    summary.add('$k: ${s.length > 80 ? '${s.substring(0, 80)}…' : s}');
  });
  final approved = await ConfirmDialog.show(
    context,
    title: '确认${ToolConfirmation.displayName(toolName)}？',
    message: 'AI 请求执行高风险操作，可能不可恢复。\n'
        '${summary.isEmpty ? '' : '\n${summary.join('\n')}\n'}'
        '\n是否允许执行？',
    confirmText: '允许执行',
    cancelText: '拒绝',
    icon: Icons.warning_amber_rounded,
    isDangerous: true,
    barrierDismissible: false,
    cancellationToken: cancellationToken,
  );
  return approved == true;
}

/// 启动期对账：进程被杀遗留的 downloading 行归位为 failed（可重试）。
/// 异步执行，失败仅记日志，不阻塞启动。
Future<void> _recoverImageModelDownloads(ProviderContainer container) async {
  try {
    await container
        .read(localDreamPackDownloaderProvider)
        .recoverInterruptedDownloads();
  } catch (e) {
    LoggerService.instance.w(
      '生图模型下载对账失败: $e',
      category: LogCategory.general,
      tags: ['startup', 'image-model', 'recover'],
    );
  }
}

/// 回前台自愈：库里 downloading 但任务已死的孤儿行自动续传。
/// 覆盖启动对账管不到的场景（同进程内被冻结后恢复），失败仅记日志。
Future<void> _resumeOrphanImageModelDownloads(WidgetRef ref) async {
  try {
    await ref.read(localDreamPackDownloaderProvider).resumeOrphanDownloads();
  } catch (e) {
    LoggerService.instance.w(
      '孤儿下载自愈失败: $e',
      category: LogCategory.general,
      tags: ['lifecycle', 'image-model', 'orphan-heal'],
    );
  }
}

/// 记录全局异常（带去重）。
///
/// 4 层全局异常捕获可能对同一条异常触发多次回调，
/// 此函数对签名去重避免日志中重复 2-3 次。
void _logGlobalError(String source, Object error, StackTrace? stack,
    {LogCategory category = LogCategory.general}) {
  final raw = error.toString();
  final sig = raw.length > 200 ? raw.substring(0, 200).hashCode : raw.hashCode;
  if (_seenErrorSignatures.contains(sig)) return;
  _seenErrorSignatures.add(sig);
  if (_seenErrorSignatures.length > 8) {
    _seenErrorSignatures.remove(_seenErrorSignatures.first);
  }

  LoggerService.instance.e(
    '[$source] $error',
    stackTrace: stack?.toString(),
    category: category,
    tags: [source, 'crash'],
  );
}

void main() async {
  // 确保 Flutter 初始化完成
  WidgetsFlutterBinding.ensureInitialized();

  // 强制竖屏：全平台统一锁定（Android manifest 已声明 portrait，
  // 这里兜住 iOS/桌面端；包 try 防止个别平台不支持时阻塞启动）
  try {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  } catch (e) {
    LoggerService.instance.w('竖屏锁定设置失败: $e', tags: ['startup']);
  }

  // 初始化日志服务
  await LoggerService.instance.init();
  LoggerService.instance.i(
    'LoggerService 初始化完成',
    category: LogCategory.general,
    tags: ['startup', 'logger'],
  );

  // 初始化 LLM 调用日志服务（拦截器在 llm_provider.dart 中调用，失败不阻塞）
  await LlmLogger.instance.initialize();
  LoggerService.instance.i(
    'LlmLogger 初始化完成',
    category: LogCategory.general,
    tags: ['startup', 'llm-logger'],
  );

  // 启用详细的错误日志 - 全局错误处理器（带去重）
  FlutterError.onError = (FlutterErrorDetails details) {
    _logGlobalError('flutter-error', details.exception, details.stack,
        category: LogCategory.general);
  };

  // 捕获并记录所有 Widget 构建错误（带去重）— 在 main() 顶层一次性注册，
  // 不随 Widget rebuild 反复赋值。兜底页必须是**零依赖**组件：自带
  // Directionality、不查 Theme/MediaQuery——一旦兜底页自身在构建期再抛
  // （例如嵌在缺 View/Theme 边界的槽位里），会再次触发 ErrorWidget 形成
  // 无限递归（P3 排障实证：release 启动 ANR，MaterialApp 被递归构建
  // 3000+ 层）。异常详情只进日志，不在屏上展开。
  ErrorWidget.builder = (FlutterErrorDetails errorDetails) {
    _logGlobalError('widget-error', errorDetails.exception, errorDetails.stack,
        category: LogCategory.ui);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF221E19),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.error_outline, size: 56, color: Colors.redAccent),
              SizedBox(height: 12),
              Text(
                '页面出错了，请重启应用或导出问题报告',
                style: TextStyle(fontSize: 14, color: Color(0xFFEEE6D6)),
              ),
            ],
          ),
        ),
      ),
    );
  };

  // 捕获 isolate / 平台层异步错误（绕过 runZonedGuarded 的最后一道网）
  //
  // FlutterError.onError 只接管框架抛出的同步错误，runZonedGuarded 只接管 zone 内的
  // 未捕获异步错误；Dart VM / 平台通道 / isolate 抛出的部分错误会绕过这两者，需要在此兜底。
  // 返回 true 表示已处理，避免再走默认崩溃处理器（直接 crash 退出）。
  WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
    _logGlobalError('platform', error, stack, category: LogCategory.general);
    return true;
  };

  // 高风险 Agent 工具执行前必须人工确认（提示注入防线）
  ToolConfirmation.cancellableHandler = _confirmDestructiveTool;

  // 捕获未处理的异步错误
  runZonedGuarded(() async {
    try {
      final recovered = await BackupService().recoverInterruptedRestore();
      if (recovered) {
        LoggerService.instance
            .w('已回滚上次中断的备份恢复', tags: ['startup', 'backup', 'recovered']);
      }
    } catch (e, stackTrace) {
      // 保留恢复日志；DatabaseConnection 会拒绝打开半套数据库，避免被
      // 自动迁移成空库。用户仍可进入设置导出问题报告。
      LoggerService.instance.e('备份恢复中断回滚失败: $e',
          stackTrace: stackTrace.toString(),
          category: LogCategory.database,
          tags: ['startup', 'backup', 'recovery', 'failed']);
    }

    // 直连供应商模式：客户端不再依赖任何内置后端服务（无设备注册/额度/日志上报）
    var activeContainer = ProviderContainer();
    applicationRestartHandler = () {
      // 恢复数据库后不能只刷新当前页面：旧容器中的书架、阅读设置、AI 配置等
      // 都可能持有旧数据。释放整个容器并重新挂载应用，确保所有 provider 重载。
      activeContainer.dispose();
      activeContainer = ProviderContainer();
      // 同时替换 Navigator 的 GlobalKey，避免旧路由栈被 GlobalKey 复用。
      appNavigatorKey = GlobalKey<NavigatorState>();
      runApp(UncontrolledProviderScope(
        key: ValueKey(activeContainer),
        container: activeContainer,
        child: const NovelReaderApp(),
      ));
    };

    // 生图模型下载/转换的对账（异步执行，不阻塞启动）
    unawaited(_recoverImageModelDownloads(activeContainer));

    runApp(UncontrolledProviderScope(
      container: activeContainer,
      child: const NovelReaderApp(),
    ));

    // 动态资源（字体/OCR 模型/QNN 运行库）的启动校验与下载已移交
    // _ResourceGate → resourceBootstrapNotifierProvider（见 _AppRoot）。
  }, (error, stackTrace) {
    _logGlobalError('async-unhandled', error, stackTrace,
        category: LogCategory.general);
  });
}

class NovelReaderApp extends ConsumerWidget {
  const NovelReaderApp({super.key});

  /// 构建 Material 3 主题数据（统一 light/dark 两套 + loading/error 兜底）
  ///
  /// 亮/暗主题分别通过 [ThemeState] 提供（含 AppColors 扩展）；
  /// loading/error 兜底场景使用固定 dark 主题（同样注入 AppColors.dark），
  /// 保证 `context.appColors` 永远命中真实扩展而非兜底值。
  ThemeData _buildFallbackThemeData() {
    return const ThemeState(themeMode: AppThemeMode.dark).getDarkTheme();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 监听主题提供者
    final themeAsync = ref.watch(themeNotifierProvider);

    // 同步主题色到 Toast 工具 — 通过 ref.listen 在主题变更时副作用执行，
    // 不再写在 build 方法体内，避免每次 rebuild 都覆盖全局 Toast 配置。
    ref.listen(themeNotifierProvider, (_, next) {
      next.whenData((themeState) {
        final platformBrightness = MediaQuery.platformBrightnessOf(context);
        final isLight = themeState.flutterThemeMode == ThemeMode.light ||
            (themeState.flutterThemeMode == ThemeMode.system &&
                platformBrightness == Brightness.light);
        ToastUtils.setThemeColors(isLight ? AppColors.light : AppColors.dark);
      });
    });

    // 系统主题下 Toast 颜色跟随平台亮度，保持与 MaterialApp 实际渲染一致
    final platformBrightness = MediaQuery.platformBrightnessOf(context);
    return themeAsync.when(
      data: (themeState) {
        final isLight = themeState.flutterThemeMode == ThemeMode.light ||
            (themeState.flutterThemeMode == ThemeMode.system &&
                platformBrightness == Brightness.light);
        // 首次渲染同步一次主题色（ref.listen 只在变更时触发，初始值需在这里补一次）
        ToastUtils.setThemeColors(isLight ? AppColors.light : AppColors.dark);
        return MaterialApp(
          title: kAppTitle,
          navigatorKey: appNavigatorKey,
          theme: themeState.getLightTheme(),
          darkTheme: themeState.getDarkTheme(),
          themeMode: themeState.flutterThemeMode,
          home: const _AppRoot(),
          debugShowCheckedModeBanner: true,
        );
      },
      loading: () {
        // 主题加载中：品牌开屏层（与原生启动屏同底色，无背景跳变）
        return MaterialApp(
          title: kAppTitle,
          theme: _buildFallbackThemeData(),
          home: const AppStartupSplash(),
          debugShowCheckedModeBanner: true,
        );
      },
      error: (error, stack) {
        LoggerService.instance.e(
          '主题加载失败: $error',
          stackTrace: stack.toString(),
          category: LogCategory.ui,
          tags: ['theme', 'load', 'error'],
        );
        // 错误时显示错误信息
        return MaterialApp(
          title: kAppTitle,
          theme: _buildFallbackThemeData(),
          home: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.error, size: 64, color: context.appColors.error),
                const SizedBox(height: 16),
                Text('主题加载失败: $error'),
                const SizedBox(height: 8),
                const Text('使用默认主题继续运行'),
              ],
            ),
          ),
          debugShowCheckedModeBanner: true,
        );
      },
    );
  }
}

/// 应用根 Widget，根据 Onboarding 状态决定显示引导页还是主页
class _AppRoot extends ConsumerWidget {
  const _AppRoot();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onboardingAsync = ref.watch(onboardingNotifierProvider);

    return onboardingAsync.when(
      // onboarding 状态读取中：开屏层继续遮，避免深浅主题切换闪帧
      loading: () => const AppStartupSplash(),
      data: (onboardingState) {
        if (onboardingState.onboardingCompleted) {
          return const _ResourceGate(child: HomePage());
        }
        return const OnboardingScreen();
      },
      error: (error, stack) {
        // 加载失败时直接进入主页
        LoggerService.instance.e(
          '加载 Onboarding 状态失败，直接进入主页: $error',
          stackTrace: stack.toString(),
          category: LogCategory.general,
          tags: ['onboarding', 'error', 'fallback'],
        );
        return const HomePage();
      },
    );
  }
}

/// 动态资源门卫：onboarding 完成后、进首页前，先做一次启动资源校验/下载。
///
/// - 校验期间展示品牌开屏层（与原生启动屏/兜底主题同底色，
///   资源快路径下全程无背景跳变、无闪烁）；
/// - 有缺失且用户在本 manifest 版本内跳过过 → 放行（后台静默补下载）；
/// - 有缺失且未跳过 → 展示 ResourceBootstrapScreen（可跳过/重试）；
/// - manifest 拉取失败 → 放行（各功能按需降级，不比旧行为差）；
/// - 放行时首页在开屏层之上淡入，首页首帧构建被开屏层盖住。
class _ResourceGate extends ConsumerStatefulWidget {
  final Widget child;

  const _ResourceGate({required this.child});

  @override
  ConsumerState<_ResourceGate> createState() => _ResourceGateState();
}

class _ResourceGateState extends ConsumerState<_ResourceGate>
    with SingleTickerProviderStateMixin {
  /// 放行后首页淡入时长：短到不拖慢感知，足够盖掉首页首帧构建的抖动。
  static const _revealDuration = Duration(milliseconds: 420);
  static const _timeoutSkipDelay = Duration(seconds: 5);

  Timer? _timeoutSkipTimer;
  bool _timeoutElapsed = false;
  bool _releasedByTimeout = false;

  late final AnimationController _revealController =
      AnimationController(vsync: this, duration: _revealDuration)
        ..addStatusListener((status) {
          // 淡入结束后把开屏层从渲染树移除，首页独占
          if (status == AnimationStatus.completed && mounted) {
            setState(() {});
          }
        });

  /// 是否已触发放行淡入（只触发一次）
  bool _revealArmed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
          ref.read(resourceBootstrapNotifierProvider.notifier).bootstrap());
    });
    _timeoutSkipTimer = Timer(_timeoutSkipDelay, () {
      if (!mounted) return;
      final state = ref.read(resourceBootstrapNotifierProvider);
      if (!state.completed && state.checking) {
        setState(() => _timeoutElapsed = true);
      }
    });
  }

  @override
  void dispose() {
    _timeoutSkipTimer?.cancel();
    _revealController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(resourceBootstrapNotifierProvider);

    // 超时放行只改变 UI 门卫，不调用 skip()：原 bootstrap 任务继续 watched，
    // 避免在 manifest/资源校验仍在运行时再启动一份重复的后台下载。
    if (_releasedByTimeout) return _buildRevealingChild();

    if (!state.completed) {
      if (!state.checking) {
        final notifier = ref.read(resourceBootstrapNotifierProvider.notifier);
        // 用户跳过过 → 放行（资源在后台静默补下载）
        if (notifier.skippedThisManifest) return _buildRevealingChild();
        // manifest 拉到后各资源逐个校验/下载；仍全部处于校验态时保持
        // 开屏层，任一资源进入下载/失败态（即确实需要下载）才切引导页，
        // 避免缓存全命中时闪一帧
        final needsUi = state.items.values
            .any((s) => s.status != ResourceItemStatus.checking);
        if (needsUi) return const ResourceBootstrapScreen();
      }
      // 校验中 → 开屏层继续遮；超过 5 秒给出不打断后台任务的放行入口。
      return Stack(
        children: [
          const Positioned.fill(child: AppStartupSplash()),
          if (_timeoutElapsed)
            Positioned.fill(
              child: SafeArea(
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.dark.ink,
                      ),
                      onPressed: _releaseAfterTimeout,
                      child: const Text('跳过'),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    return _buildRevealingChild();
  }

  void _releaseAfterTimeout() {
    _timeoutSkipTimer?.cancel();
    setState(() => _releasedByTimeout = true);
  }

  /// 放行进首页：首页在开屏层之上淡入，替代硬切。
  Widget _buildRevealingChild() {
    _armReveal();
    if (_revealController.isCompleted) return widget.child;
    return Stack(
      children: [
        const Positioned.fill(child: AppStartupSplash()),
        FadeTransition(
          opacity:
              CurvedAnimation(parent: _revealController, curve: Curves.easeOut),
          child: widget.child,
        ),
      ],
    );
  }

  /// 首帧把 Stack 摆好后再开始淡入，避免首帧即半透明。
  void _armReveal() {
    if (_revealArmed) return;
    _revealArmed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _revealController.forward();
    });
  }
}

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with WidgetsBindingObserver {
  void _onItemTapped(int index, WidgetRef ref) {
    // NavigationBar 回调的是位置 → 映射回枚举；Tab 身份与顺序都在
    // HomeTab 枚举里（core/navigation/home_tab.dart）。
    ref.read(homeTabNotifierProvider.notifier).switchTo(HomeTab.values[index]);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LoggerService.instance.i(
      'HomePage: 初始化并添加生命周期监听器',
      category: LogCategory.ui,
      tags: ['lifecycle', 'init'],
    );
    // post-frame 后执行启动期副作用（只执行一次：
    // _HomePageState 在 app 生命周期内只 initState 一次）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_runStartupPrompts());
    });
  }

  /// 启动期一次性副作用，串行执行：crash 上报 → 静默检查更新。
  ///
  /// 编排交给 [StartupPromptsRunner]：每个阶段「不适用或抛异常」只跳过
  /// 自身，不短路后续阶段；整体只受 mounted 门控。
  Future<void> _runStartupPrompts() async {
    final runner = StartupPromptsRunner(
      canContinue: () => mounted,
      crashReportStage: () => NativeCrashReporter.checkAndReport(context),
      updateCheckStage: _silentCheckStableUpdate,
    );
    await runner.run();
  }

  /// 启动期静默检查更新：有新版本则弹窗，失败 / 已是最新均不打扰。
  ///
  /// 通道跟随用户设置：预览版开关开启时含 prerelease，否则仅查 stable。
  /// 全程打 info 级日志（release 可见），便于排查「为什么没弹更新」。
  Future<void> _silentCheckStableUpdate() async {
    try {
      final updateService = AppUpdateService();
      final previewChannel = await AppUpdateService.isPreviewChannelEnabled();
      LoggerService.instance.i(
        '启动期更新检查开始 (channel=${previewChannel ? 'preview' : 'stable'})',
        category: LogCategory.network,
        tags: ['update', 'startup-check'],
      );
      final result = await updateService.checkForUpdateDetailed(
        forceCheck: false, // 仅确有新版本时返回 Available
        includePrerelease: previewChannel,
      );
      if (!mounted) return;

      if (result is! AppUpdateAvailable) {
        // UpToDate / CheckFailed：静默吞掉，不打扰用户。
        // CheckFailed 的详细 reason 已由 checkForUpdateDetailed 内部以
        // w 级记录，此处只补一条结果摘要日志便于串联时间线。
        final summary = switch (result) {
          AppUpdateCheckFailed(:final reason) => 'CheckFailed($reason)',
          _ => result.runtimeType.toString(),
        };
        LoggerService.instance.i(
          '启动期更新检查结束: $summary',
          category: LogCategory.network,
          tags: ['update', 'startup-check'],
        );
        return;
      }

      final version = result.version;

      // 用户此前已点过「稍后提醒」忽略该版本 → 不再弹
      if (await updateService.isVersionIgnored(version.version)) {
        LoggerService.instance.i(
          '启动期更新检查: 新版本 ${version.version} 已被用户忽略, 不弹窗',
          category: LogCategory.network,
          tags: ['update', 'startup-check'],
        );
        return;
      }

      LoggerService.instance.i(
        '启动期更新检查: 发现新版本 ${version.version}, 弹出更新弹窗',
        category: LogCategory.network,
        tags: ['update', 'startup-check'],
      );
      await showAppUpdateDialog(
        context,
        version: version,
        updateService: updateService,
        isNewVersion: true,
      );
    } catch (e, stackTrace) {
      LoggerService.instance.w(
        '启动期更新检查异常(不影响 App): $e',
        stackTrace: stackTrace.toString(),
        category: LogCategory.general,
        tags: ['update', 'startup-check', 'silent-error'],
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LoggerService.instance.i(
      'HomePage: 移除生命周期监听器并清理资源',
      category: LogCategory.ui,
      tags: ['lifecycle', 'dispose', 'cleanup'],
    );
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    LoggerService.instance.i(
      'HomePage: 应用生命周期状态变化: $state',
      category: LogCategory.ui,
      tags: ['lifecycle', 'state-change'],
    );

    switch (state) {
      case AppLifecycleState.paused:
        break;
      case AppLifecycleState.resumed:
        // 切后台被系统冻结后恢复前台：库里 downloading 但任务已死的行
        // 自动续传（启动对账只覆盖进程重启场景）
        unawaited(_resumeOrphanImageModelDownloads(ref));
        break;
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.detached:
        break;
      case AppLifecycleState.hidden:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    // 当前选中的 Tab（枚举，非裸 int）。Tab 顺序/文案/图标定义在 HomeTab，
    // 导航栏与页面栈都从它派生 → 二者不可能再错位。
    final currentTab = ref.watch(homeTabNotifierProvider);

    // 响应外部/导航触发的 Tab 切换，执行副作用：
    // 切换 AI Agent 场景（文字游戏 Tab 不切场景——它有专属游玩页，
    // 不依赖聊天场景选择）
    ref.listen<HomeTab>(homeTabNotifierProvider, (previous, next) {
      if (previous == null || previous == next) return;
      if (next == HomeTab.textGame) return;
      ref.read(currentAgentScenarioProvider.notifier).state =
          next == HomeTab.browser
              ? ScenarioIds.webviewExtract
              : ScenarioIds.writing;
    });

    // 所有 Tab（含浏览器）统一使用 IndexedStack 保持状态：
    // 浏览器 Tab 此前每次切换都会销毁重建 WebView，导致浏览页面/历史丢失。
    // IndexedStack 会保留各 Tab 的 element 与 State，切换 Tab 不再销毁 WebView。
    // children 与 destinations 均按 HomeTab.values 顺序生成（见
    // screens/home_tab_pages.dart），顺序天然一致。
    return Scaffold(
      // UI 2.0 P4：全局 AI 悬浮球退役，伴读入口归口到阅读器/书架/作品页。
      body: IndexedStack(
        index: currentTab.index,
        children: buildHomeTabPages(current: currentTab),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentTab.index,
        onDestinationSelected: (index) {
          _onItemTapped(index, ref);
        },
        destinations: buildHomeTabDestinations(),
      ),
    );
  }
}
