import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/novel.dart';
import '../../screens/book_page_screen.dart';

/// 作品页路由名，用于识别并去重栈中的作品页。
const String bookPageRouteName = '/book-page';

final _bookPageRoutes = Expando<Set<Route<dynamic>>>();

Set<Route<dynamic>> _routesFor(NavigatorState navigator) {
  return _bookPageRoutes[navigator] ??= <Route<dynamic>>{};
}

/// 打开作品页，并移除栈中已有的作品页及其上方路由。
///
/// 从番外列表进入时，当前列表路由也会被替换；更底层的阅读器等非作品页
/// 路由会保留，避免「阅读器 → 番外 → 作品页 → 阅读器」循环叠栈。
Future<T?> pushBookPage<T>(BuildContext context, Novel novel) {
  final navigator = Navigator.of(context);
  final routes = _routesFor(navigator)..removeWhere((route) => !route.isActive);
  final route = MaterialPageRoute<T>(
    settings: const RouteSettings(name: bookPageRouteName),
    builder: (_) => BookPageScreen(novel: novel),
  );
  routes.add(route);
  unawaited(route.completed.then((_) => routes.remove(route)));

  // 先回到最近的作品页，再替换它：这样会一并移除其上方所有路由，
  // 同时保留作品页更底层的非作品页路由。没有作品页时替换当前番外列表。
  if (routes.any((existing) => existing.isActive)) {
    navigator.popUntil(routes.contains);
  }
  return navigator.pushReplacement<T, T?>(route);
}
