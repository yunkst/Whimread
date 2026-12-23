import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/services/novel_agent/tool_confirmation.dart';

void main() {
  tearDown(() => ToolConfirmation.handler = null);

  test('未注册 handler（测试/headless）默认放行', () async {
    expect(await ToolConfirmation.request('delete_chapter', const {}), isTrue);
  });

  test('破坏性工具经 handler 确认，拒绝/异常按拒绝处理', () async {
    var called = 0;
    ToolConfirmation.handler = (name, args) async {
      called++;
      return false;
    };
    expect(
      await ToolConfirmation.request('delete_character', const {'id': 1}),
      isFalse,
    );
    expect(called, 1);

    ToolConfirmation.handler = (_, __) async => throw StateError('ui gone');
    expect(await ToolConfirmation.request('delete_chapter', const {}), isFalse);
  });

  test('非破坏性工具不弹确认', () async {
    var called = 0;
    ToolConfirmation.handler = (_, __) async {
      called++;
      return false;
    };
    expect(await ToolConfirmation.request('read_chapter', const {}), isTrue);
    expect(called, 0);
    expect(ToolConfirmation.isDestructive('delete_chapter'), isTrue);
    expect(ToolConfirmation.displayName('delete_chapter'), '删除章节');
  });
}
