import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:novel_app/core/providers/database_providers.dart';
import 'package:novel_app/core/theme/app_colors.dart';
import 'package:novel_app/models/site_script.dart';
import 'package:novel_app/repositories/site_script_repository.dart';
import 'package:novel_app/utils/shelf_filter.dart';
import 'package:novel_app/widgets/bookshelf/bookshelf_toolbar.dart';

final _viewData = ShelfViewData(
  totalCount: 10000,
  visible: [],
  totals: {},
  counts: {
    ShelfFilter.all(): 10000,
    ShelfFilter.original(): 8888,
    ShelfFilter.reading(): 9999,
    ShelfFilter.finished(): 1111,
  },
);

Future<void> _pumpHeader(
  WidgetTester tester, {
  required double width,
  required double textScale,
}) async {
  tester.view.physicalSize = Size(width, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        siteScriptRepositoryProvider
            .overrideWithValue(_FakeSiteScriptRepository()),
      ],
      child: MaterialApp(
        theme: ThemeData(
          extensions: const <ThemeExtension<dynamic>>[AppColors.light],
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: BookshelfHeader(
            viewData: _viewData,
            gridView: true,
            onOpenCompanion: _noop,
            onGridViewChanged: _ignoreBool,
            onActivateSearch: _noop,
            onRefreshShelf: _noop,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _FakeSiteScriptRepository implements SiteScriptRepository {
  @override
  Future<List<SiteScript>> getAll(
          {int limit = 50, ScriptSource? sourceFilter}) async =>
      [];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  for (final width in [320.0, 360.0, 400.0]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('书架页头 ${width.toInt()}dp / ${scale}x 不挤压且无溢出',
          (tester) async {
        await _pumpHeader(tester, width: width, textScale: scale);

        expect(find.text('书架'), findsOneWidget);
        expect(find.text('10000 本 · 在读 9999 · 原创 8888'), findsOneWidget);
        expect(find.byTooltip('网格视图'), findsOneWidget);
        expect(find.byTooltip('列表视图'), findsOneWidget);
        expect(find.byTooltip('搜索'), findsOneWidget);
        expect(tester.takeException(), isNull);

        final titleBottom = tester.getBottomLeft(find.text('书架')).dy;
        final actionsTop = tester.getTopLeft(find.byTooltip('网格视图')).dy;
        expect(titleBottom, lessThanOrEqualTo(actionsTop));
      });
    }
  }
}

void _noop() {}

void _ignoreBool(bool value) {}
