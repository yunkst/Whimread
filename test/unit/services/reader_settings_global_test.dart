// ignore_for_file: lines_longer_than_80_chars

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:novel_app/core/providers/reader_settings_state.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/models/reader_preferences.dart';
import 'package:novel_app/services/reader_settings_service.dart';

/// 全局阅读器偏好测试：新 schema 往返、旧数据迁移与并发写入。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('ReaderDisplaySettings', () {
    test('新枚举应提供设置面板中文 displayName', () {
      expect(ReaderContentMode.paged.displayName, '分页');
      expect(ReaderContentMode.scroll.displayName, '滚动');
      expect(ReaderPageTurnAnimation.cover.displayName, '覆盖');
      expect(ReaderPageTurnAnimation.slide.displayName, '平移');
      expect(ReaderPageTurnAnimation.none.displayName, '无');
    });

    test('全字段 JSON 往返应保留内容模式与翻页动画', () {
      const settings = ReaderDisplaySettings(
        fontSize: 22,
        lineHeight: 2.2,
        letterSpacingEm: 0.06,
        pageMargin: 34,
        fontFamily: ReaderFontFamily.sans,
        align: ReaderTextAlign.left,
        bold: true,
        indent: false,
        contentMode: ReaderContentMode.scroll,
        pageTurnAnimation: ReaderPageTurnAnimation.slide,
        tapToTurnPages: false,
        background: ReaderBackground.night,
      );

      final json = settings.toJson();
      expect(json.containsKey('pageMode'), isFalse);
      expect(json['contentMode'], 'scroll');
      expect(json['pageTurnAnimation'], 'slide');
      expect(json['tapToTurnPages'], isFalse);
      expect(ReaderDisplaySettings.fromJson(json), settings);
      final base = const ReaderDisplaySettings(
        fontSize: 22,
        lineHeight: 2.2,
        letterSpacingEm: 0.06,
        pageMargin: 34,
        fontFamily: ReaderFontFamily.sans,
        align: ReaderTextAlign.left,
        bold: true,
        indent: false,
      );
      expect(settings.layoutKey, base.layoutKey);
      expect(
        settings
            .copyWith(
              contentMode: ReaderContentMode.paged,
              pageTurnAnimation: ReaderPageTurnAnimation.none,
              background: ReaderBackground.paper,
            )
            .layoutKey,
        settings.layoutKey,
      );
    });

    test('旧 pageMode 应迁移为内容模式和翻页动画', () {
      final scroll =
          ReaderDisplaySettings.fromLegacyJson({'pageMode': 'scroll'});
      expect(scroll.contentMode, ReaderContentMode.scroll);
      expect(scroll.pageTurnAnimation, ReaderPageTurnAnimation.cover);

      final none = ReaderDisplaySettings.fromLegacyJson({'pageMode': 'none'});
      expect(none.contentMode, ReaderContentMode.paged);
      expect(none.pageTurnAnimation, ReaderPageTurnAnimation.none);

      final mixed = ReaderDisplaySettings.fromLegacyJson({
        'pageMode': 'scroll',
        'contentMode': 'paged',
        'pageTurnAnimation': 'slide',
      });
      expect(mixed.contentMode, ReaderContentMode.paged);
      expect(mixed.pageTurnAnimation, ReaderPageTurnAnimation.slide);
    });
  });

  group('ReaderPreferences', () {
    test('全字段往返与 sanitized 应覆盖显示、速度和亮度', () {
      const preferences = ReaderPreferences(
        display: ReaderDisplaySettings(
          fontSize: 20,
          contentMode: ReaderContentMode.scroll,
          pageTurnAnimation: ReaderPageTurnAnimation.none,
          tapToTurnPages: false,
          background: ReaderBackground.sepia,
        ),
        scrollSpeed: 2.5,
        textBrightness: 0.6,
      );

      final json = preferences.toJson();
      expect(json['schemaVersion'], 2);
      expect(
          (json['display'] as Map<String, dynamic>)['tapToTurnPages'], false);
      expect(ReaderPreferences.fromJson(json), preferences);
      expect(ReaderPreferences.fromJson(json).hashCode, preferences.hashCode);
      expect(ReaderPreferences.fromJson(json).tapToTurnPages, isFalse);
      expect(preferences.copyWith(tapToTurnPages: true).tapToTurnPages, isTrue);

      final sanitized = const ReaderPreferences(
        scrollSpeed: 99,
        textBrightness: -1,
      ).sanitized();
      expect(sanitized.scrollSpeed, 5.0);
      expect(sanitized.textBrightness, 0.0);
    });

    test('旧 JSON 缺省 tapToTurnPages 时按 true 兼容，显式 false 往返保留', () {
      final legacy = ReaderPreferences.fromJson({
        'schemaVersion': 2,
        'display': {
          'fontSize': 18,
          'lineHeight': 1.85,
          'letterSpacingEm': 0.02,
          'pageMargin': 24,
          'contentMode': 'paged',
          'pageTurnAnimation': 'cover',
          'background': 'paper',
        },
        'scrollSpeed': 1.0,
        'textBrightness': 1.0,
      });
      expect(legacy.tapToTurnPages, isTrue);
      expect(legacy.display.tapToTurnPages, isTrue);

      final disabled = legacy.sanitized().copyWith(tapToTurnPages: false);
      final roundTrip = ReaderPreferences.fromJson(disabled.toJson());
      expect(roundTrip.tapToTurnPages, isFalse);
      expect(roundTrip, disabled);
      expect(
        const ReaderDisplaySettings(tapToTurnPages: false).layoutKey,
        const ReaderDisplaySettings().layoutKey,
      );
    });
  });

  group('ReaderSettingsService', () {
    late ReaderSettingsService service;

    setUp(() => service = ReaderSettingsService.instance);

    test('首次读取应创建 canonical 默认值与字号镜像', () async {
      final preferences = await service.getPreferences();
      expect(preferences, const ReaderPreferences());

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReaderSettingsService.preferencesKey), isNotNull);
      expect(prefs.getDouble('reader_font_size'), 18.0);
    });

    test('全字段保存后应可从 canonical 往返并同步字号镜像', () async {
      const preferences = ReaderPreferences(
        display: ReaderDisplaySettings(
          fontSize: 24,
          lineHeight: 1.6,
          letterSpacingEm: 0.0,
          pageMargin: 16,
          fontFamily: ReaderFontFamily.system,
          align: ReaderTextAlign.left,
          bold: true,
          indent: false,
          contentMode: ReaderContentMode.scroll,
          pageTurnAnimation: ReaderPageTurnAnimation.none,
          tapToTurnPages: false,
          background: ReaderBackground.black,
        ),
        scrollSpeed: 3.2,
        textBrightness: 0.4,
      );

      await service.savePreferences(preferences);
      expect(await service.getPreferences(), preferences);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('reader_font_size'), 24.0);
      expect(prefs.getString('reader_settings_per_novel'), isNull);
    });

    test('canonical 存在时不应被旧全局键覆盖', () async {
      const canonical = ReaderPreferences(
        display: ReaderDisplaySettings(fontSize: 27),
        scrollSpeed: 2.0,
      );
      await service.savePreferences(canonical);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('reader_font_size', 12);
      await prefs.setDouble('reader_scroll_speed', 4.5);
      await prefs.setString('reader_page_mode', 'none');
      await prefs.setString('reader_settings_per_novel', '{"legacy":{}}');

      expect(await service.getPreferences(), canonical);
      expect(prefs.containsKey('reader_settings_per_novel'), isFalse);
    });

    test('应迁移旧全局键、旧 pageMode、滚动速度与亮度', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('reader_font_size', 21);
      await prefs.setDouble('reader_line_height', 2.2);
      await prefs.setDouble('reader_letter_spacing', 0.06);
      await prefs.setDouble('reader_page_margin', 34);
      await prefs.setString('reader_font_family', 'sans');
      await prefs.setString('reader_align', 'left');
      await prefs.setBool('reader_bold', true);
      await prefs.setBool('reader_indent', false);
      await prefs.setString('reader_page_mode', 'slide');
      await prefs.setString('reader_background', 'night');
      await prefs.setDouble('reader_scroll_speed', 2.4);
      await prefs.setDouble('reader_text_brightness', 0.55);

      final migrated = await service.getPreferences();
      expect(migrated.display.fontSize, 21);
      expect(migrated.display.lineHeight, 2.2);
      expect(migrated.display.letterSpacingEm, 0.06);
      expect(migrated.display.pageMargin, 34);
      expect(migrated.display.fontFamily, ReaderFontFamily.sans);
      expect(migrated.display.align, ReaderTextAlign.left);
      expect(migrated.display.bold, isTrue);
      expect(migrated.display.indent, isFalse);
      expect(migrated.display.contentMode, ReaderContentMode.paged);
      expect(migrated.display.pageTurnAnimation, ReaderPageTurnAnimation.slide);
      expect(migrated.display.background, ReaderBackground.night);
      expect(migrated.display.tapToTurnPages, isTrue);
      expect(migrated.scrollSpeed, 2.4);
      expect(migrated.textBrightness, 0.55);
      expect(prefs.getString(ReaderSettingsService.preferencesKey), isNotNull);
    });

    test('无旧全局键且按书快照一致时应提升该快照', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'reader_settings_per_novel',
        jsonEncode({
          'https://example.com/a': {'fontSize': 23, 'pageMode': 'none'},
          'https://example.com/b': {'fontSize': 23, 'pageMode': 'none'},
        }),
      );

      final migrated = await service.getPreferences();
      expect(migrated.display.fontSize, 23);
      expect(migrated.display.pageTurnAnimation, ReaderPageTurnAnimation.none);
      expect(migrated.scrollSpeed, 1.0);
      expect(migrated.textBrightness, 1.0);
      expect(prefs.containsKey('reader_settings_per_novel'), isFalse);
    });

    test('按书快照不一致时应回落全局默认并清理旧键', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'reader_settings_per_novel',
        jsonEncode({
          'https://example.com/a': {'fontSize': 20},
          'https://example.com/b': {'fontSize': 25},
        }),
      );

      expect(await service.getPreferences(), const ReaderPreferences());
      expect(prefs.containsKey('reader_settings_per_novel'), isFalse);
    });

    test('旧全局键存在时应优先于按书快照', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('reader_font_size', 19);
      await prefs.setString(
        'reader_settings_per_novel',
        jsonEncode({
          'https://example.com/a': {'fontSize': 28},
          'https://example.com/b': {'fontSize': 28},
        }),
      );

      final migrated = await service.getPreferences();
      expect(migrated.display.fontSize, 19);
      expect(prefs.containsKey('reader_settings_per_novel'), isFalse);
    });

    test('损坏按书 JSON 应安全回落默认并清理', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('reader_settings_per_novel', '{broken json');

      expect(await service.getPreferences(), const ReaderPreferences());
      expect(prefs.containsKey('reader_settings_per_novel'), isFalse);
    });

    test('损坏 canonical 应修复为默认且后续保存可恢复', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          ReaderSettingsService.preferencesKey, '{broken json');

      expect(await service.getPreferences(), const ReaderPreferences());
      expect(prefs.getString(ReaderSettingsService.preferencesKey), isNotNull);

      const recovered = ReaderPreferences(
        display: ReaderDisplaySettings(fontSize: 26),
        scrollSpeed: 1.8,
      );
      await service.savePreferences(recovered);
      expect(await service.getPreferences(), recovered);
    });

    test('全局偏好不提供按书入口，所有 novel 共用 canonical 单键', () async {
      const preferences = ReaderPreferences(
        display: ReaderDisplaySettings(fontSize: 25),
      );
      await service.savePreferences(preferences);

      final prefs = await SharedPreferences.getInstance();
      expect(
          prefs.getKeys().where((key) => key.contains('per_novel')), isEmpty);
      expect(await service.getPreferences(), preferences);
    });
  });

  group('ReaderSettingsStateNotifier', () {
    late ProviderContainer container;
    late ReaderSettingsStateNotifier notifier;

    setUp(() {
      container = ProviderContainer();
      notifier = container.read(readerSettingsStateNotifierProvider.notifier);
    });

    tearDown(() => container.dispose());

    test('显示设置、速度和亮度应全局生效并持久化', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      const display = ReaderDisplaySettings(
        fontSize: 24,
        contentMode: ReaderContentMode.scroll,
        pageTurnAnimation: ReaderPageTurnAnimation.slide,
        background: ReaderBackground.green,
      );

      await notifier.updateDisplaySettings(display);
      await notifier.setScrollSpeed(2.2);
      await notifier.setTextBrightness(0.65);

      final state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.display, display);
      expect(state.scrollSpeed, 2.2);
      expect(state.textBrightness, 0.65);
      expect(await ReaderSettingsService.instance.getPreferences(),
          state.preferences);
    });

    test('reset 应恢复内置默认并同步磁盘', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      await notifier
          .updateDisplaySettings(const ReaderDisplaySettings(fontSize: 29));
      await notifier.setScrollSpeed(4.0);
      await notifier.setTextBrightness(0.2);

      await notifier.reset();

      final state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.preferences, const ReaderPreferences());
      expect(await ReaderSettingsService.instance.getPreferences(),
          const ReaderPreferences());
    });

    test('tapToTurnPages 随显示设置全局持久化并参与 reset 默认 true', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      await notifier.updateDisplaySettings(
        const ReaderDisplaySettings(tapToTurnPages: false),
      );
      var state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.preferences.tapToTurnPages, isFalse);
      expect(
        (await ReaderSettingsService.instance.getPreferences()).tapToTurnPages,
        isFalse,
      );

      await notifier.reset();
      state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.preferences.tapToTurnPages, isTrue);
    });

    test('并发 update 最终内存与磁盘应保持最后一次调用', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      final updates = List.generate(12, (index) {
        return notifier.updateDisplaySettings(
          ReaderDisplaySettings(fontSize: 18.0 + index),
        );
      });

      await Future.wait(updates);

      final state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.display.fontSize, 29);
      expect(
          (await ReaderSettingsService.instance.getPreferences())
              .display
              .fontSize,
          29);
    });

    test('并发 update 与 reset 最终内存和磁盘应一致', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      final update = notifier.updateDisplaySettings(
        const ReaderDisplaySettings(fontSize: 30),
      );
      final reset = notifier.reset();

      await Future.wait([update, reset]);

      final state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.preferences, const ReaderPreferences());
      expect(await ReaderSettingsService.instance.getPreferences(),
          const ReaderPreferences());
    });

    test('build 期间发起 mutation 不应被异步装载覆盖', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('reader_font_size', 20);

      final update = notifier.updateDisplaySettings(
        const ReaderDisplaySettings(fontSize: 26),
      );
      await Future.wait([
        container.read(readerSettingsStateNotifierProvider.future),
        update,
      ]);

      final state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.display.fontSize, 26);
      expect(
          (await ReaderSettingsService.instance.getPreferences())
              .display
              .fontSize,
          26);
    });

    test('旧 build 的写入队列只持久化，不覆盖新 build 的状态', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      await ReaderSettingsService.instance.savePreferences(
        const ReaderPreferences(
          display: ReaderDisplaySettings(fontSize: 30),
        ),
      );

      final oldUpdate = notifier.updateDisplaySettings(
        const ReaderDisplaySettings(fontSize: 22),
      );
      container.invalidate(readerSettingsStateNotifierProvider);
      final rebuilt =
          await container.read(readerSettingsStateNotifierProvider.future);
      await oldUpdate;

      expect(rebuilt.display.fontSize, 30);
      expect(
          container
              .read(readerSettingsStateNotifierProvider)
              .value!
              .display
              .fontSize,
          30);
    });
  });
}
