import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/llm_providers_provider.dart';
import 'package:novel_app/core/providers/theme_provider.dart';
import 'package:novel_app/core/providers/ui_providers.dart';
import 'package:novel_app/screens/settings_screen.dart';
import 'package:novel_app/services/backup_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBackupService extends BackupService {
  String? restoredPath;
  BackupException? restoreError;
  int createCount = 0;

  @override
  Future<BackupPackage> createBackup() async {
    createCount++;
    return BackupPackage(
      bytes: Uint8List.fromList([1, 2, 3]),
      exportedAt: DateTime(2026, 12, 26),
      includedPreferenceCount: 3,
    );
  }

  @override
  Future<BackupExportResult> writeBackupPackage(
      BackupPackage package, String outputPath) async {
    return BackupExportResult(
      filePath: outputPath,
      exportedAt: package.exportedAt,
      includedPreferenceCount: package.includedPreferenceCount,
      byteSize: package.bytes.length,
    );
  }

  @override
  Future<BackupRestoreResult> restoreBackup(String backupFilePath) async {
    restoredPath = backupFilePath;
    if (restoreError != null) throw restoreError!;
    return const BackupRestoreResult(
      rollbackPath: '/rollback/current',
      restoredPreferenceCount: 3,
    );
  }
}

class _FakeBackupFilePicker extends BackupFilePicker {
  String? exportPath = '/storage/backup.whimread';
  String? importPath = '/storage/restore.whimread';
  Uint8List? exportedBytes;

  @override
  Future<String?> pickForExport({required Uint8List bytes}) async {
    exportedBytes = bytes;
    return exportPath;
  }

  @override
  Future<String?> pickForImport() async => importPath;
}

class _LoadedLlmProvidersNotifier extends LlmProvidersNotifier {
  _LoadedLlmProvidersNotifier(super.ref) {
    state = const LlmProvidersState(loaded: true);
  }
}

class _TestThemeNotifier extends ThemeNotifier {
  @override
  Future<ThemeState> build() async =>
      const ThemeState(themeMode: AppThemeMode.dark);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const toastChannel = MethodChannel('PonnamKarthik/fluttertoast');
  late List<String> toastMessages;
  late _FakeBackupService backupService;
  late _FakeBackupFilePicker filePicker;
  late int restartCount;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: '随心阅读',
      packageName: 'com.example.novel_app',
      version: '3.4.0',
      buildNumber: '177',
      buildSignature: '',
    );
    toastMessages = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(toastChannel, (call) async {
      final args = call.arguments as Map<dynamic, dynamic>?;
      if (args?['msg'] is String) toastMessages.add(args!['msg'] as String);
      return true;
    });
    backupService = _FakeBackupService();
    filePicker = _FakeBackupFilePicker();
    restartCount = 0;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(toastChannel, null);
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        backupServiceProvider.overrideWithValue(backupService),
        backupFilePickerProvider.overrideWithValue(filePicker),
        applicationRestartProvider.overrideWithValue(() => restartCount++),
        themeNotifierProvider.overrideWith(_TestThemeNotifier.new),
        llmProvidersProvider.overrideWith(_LoadedLlmProvidersNotifier.new),
      ],
      child: MaterialApp(
        theme: const ThemeState(themeMode: AppThemeMode.dark).getDarkTheme(),
        home: const SettingsScreen(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openBackupActions(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text('备份与恢复'), 300);
    await tester.tap(find.text('备份与恢复'));
    await tester.pumpAndSettle();
  }

  testWidgets('阅读分组提供全局统一设置入口', (tester) async {
    await pumpSettings(tester);
    await tester.scrollUntilVisible(find.text('阅读设置'), 300);
    await tester.tap(find.text('阅读设置'));
    await tester.pumpAndSettle();

    expect(find.text('全局设置 · 所有书籍统一'), findsOneWidget);
    expect(find.text('设为默认'), findsNothing);
    await tester.tap(find.byTooltip('关闭阅读设置'));
    await tester.pumpAndSettle();
  });

  testWidgets('数据分组展示备份与恢复入口及两个操作', (tester) async {
    await pumpSettings(tester);
    await openBackupActions(tester);

    expect(find.text('导出备份'), findsOneWidget);
    expect(find.text('从文件恢复'), findsOneWidget);
    expect(find.textContaining('不包含 API Key'), findsOneWidget);
  });

  testWidgets('导出调用 file_picker 与服务并显示成功提示', (tester) async {
    await pumpSettings(tester);
    await openBackupActions(tester);
    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();

    expect(backupService.createCount, 1);
    expect(filePicker.exportedBytes, [1, 2, 3]);
    expect(toastMessages.last, contains('备份已导出'));
  });

  testWidgets('取消文件选择有明确提示且不写入文件', (tester) async {
    filePicker.exportPath = null;
    await pumpSettings(tester);
    await openBackupActions(tester);
    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();

    expect(backupService.createCount, 1);
    expect(filePicker.exportedBytes, [1, 2, 3]);
    expect(toastMessages.last, '已取消导出备份');
  });

  testWidgets('恢复确认后恢复数据并请求重建应用 UI', (tester) async {
    await pumpSettings(tester);
    await openBackupActions(tester);
    await tester.tap(find.text('从文件恢复'));
    await tester.pumpAndSettle();
    expect(find.text('确认恢复备份？'), findsOneWidget);

    await tester.tap(find.text('选择备份并恢复'));
    await tester.pumpAndSettle();

    expect(backupService.restoredPath, '/storage/restore.whimread');
    expect(restartCount, 1);
    expect(toastMessages.last, contains('应用正在重启'));
  });

  testWidgets('损坏备份显示中文错误且不重启应用', (tester) async {
    backupService.restoreError =
        const BackupException('corrupt_backup', '备份文件损坏或格式不正确，请重新选择完整的备份');
    await pumpSettings(tester);
    await openBackupActions(tester);
    await tester.tap(find.text('从文件恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('选择备份并恢复'));
    await tester.pumpAndSettle();

    expect(restartCount, 0);
    expect(toastMessages.last, contains('备份文件损坏'));
  });
}
