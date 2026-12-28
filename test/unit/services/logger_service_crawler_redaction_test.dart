import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/logger_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => LoggerService.resetForTesting());
  tearDown(() => LoggerService.resetForTesting());

  test('crawler 日志统一脱敏 URL 并自动添加 domain 标签', () {
    LoggerService.instance.i(
      'fetch https://user:pass@example.com/chapter/1?token=secret#fragment',
      category: LogCategory.crawler,
      tags: ['headless-webview'],
    );

    final log =
        LoggerService.instance.getLogsByCategory(LogCategory.crawler).single;
    expect(log.message, isNot(contains('user:pass')));
    expect(log.message, isNot(contains('token=secret')));
    expect(log.message, isNot(contains('#fragment')));
    expect(log.tags, contains('domain:example.com'));
  });

  test('非 crawler 日志不自动改写消息或标签', () {
    const message = 'https://example.com/path?token=keep';
    LoggerService.instance.i(message, tags: ['custom']);

    final log = LoggerService.instance.getLogs().single;
    expect(log.message, message);
    expect(log.tags, ['custom']);
  });
}
