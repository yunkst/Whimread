import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/theme/reader_palette.dart';

/// 阅读背景底栏底色全不透明。
///
/// 回归背景：底栏/顶栏覆盖层原本 86%~88% 透明，分页模式 chrome 展开
/// 时正文文字透过底栏与滑杆/按钮重叠，可读性差（UI 2.0 验收发现）。
/// 底栏底色与页面底色同色系、又未叠加 backdrop blur，半透明没有视觉
/// 收益，收敛为全不透明（同页面底色）。
void main() {
  test('六套阅读背景的 bar 底色全不透明（正文不透出）', () {
    for (final ReaderBackground bg in ReaderBackground.values) {
      final int alpha = (bg.barColor.a * 255).round();
      expect(alpha, 255, reason: '${bg.displayName}(${bg.name}) 的 bar 底色仍半透明');
    }
  });
}
