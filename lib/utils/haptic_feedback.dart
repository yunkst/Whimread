import 'dart:async';

import 'package:flutter/services.dart';

/// 轻触反馈。用于翻页落定、长按选句、删除和关键开关等明确交互，
/// 不在拖拽/滑块连续回调中调用，避免震动过密。
Future<void> hapticTap() async {
  try {
    await HapticFeedback.selectionClick();
  } catch (_) {
    // 少数平台或不支持触感反馈的设备上静默降级，不阻断业务操作。
  }
}

/// 非阻塞入口，便于在事件回调里直接调用。
void triggerHapticTap() {
  unawaited(hapticTap());
}
