// ignore_for_file: lines_longer_than_80_chars

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:novel_app/core/providers/reader_settings_state.dart';
import 'package:novel_app/core/theme/reader_palette.dart';
import 'package:novel_app/models/reader_display_settings.dart';
import 'package:novel_app/services/reader_settings_service.dart';

/// 阅读器设置 per-novel 记忆 + 有效设置合并 测试
///
/// 覆盖：
/// - 全局默认读写（含 fontSize 与旧键 reader_font_size 同源）
/// - per-novel 覆盖写入/读取/删除；损坏 JSON 回落空
/// - Notifier：setForNovel / resetNovel / saveAsDefault（设为默认后清覆盖）
/// - effective 合并语义：无覆盖 = 全局；有覆盖 = 本书快照
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  group('ReaderSettingsService', () {
    test('全局默认：fontSize 写旧键 reader_font_size', () async {
      final service = ReaderSettingsService.instance;
      expect(await service.getFontSize(), 18.0);

      await service.saveGlobalSettings(const ReaderDisplaySettings(
        fontSize: 20,
        lineHeight: 2.2,
        pageMode: ReaderPageMode.slide,
        background: ReaderBackground.night,
      ));
      // 旧键同源可读（滚动模式不受影响）
      expect(await service.getFontSize(), 20.0);

      final global = await service.getGlobalSettings();
      expect(global.fontSize, 20);
      expect(global.lineHeight, 2.2);
      expect(global.pageMode, ReaderPageMode.slide);
      expect(global.background, ReaderBackground.night);
    });

    test('per-novel：写入/读取/删除整份覆盖', () async {
      final service = ReaderSettingsService.instance;
      const novelUrl = 'https://example.com/book/1';

      expect(await service.getNovelSettings(novelUrl), isNull);

      const override = ReaderDisplaySettings(
        fontSize: 22,
        lineHeight: 1.6,
        background: ReaderBackground.sepia,
      );
      await service.saveNovelSettings(novelUrl, override);
      final loaded = await service.getNovelSettings(novelUrl);
      expect(loaded, isNotNull);
      expect(loaded!.fontSize, 22);
      expect(loaded.lineHeight, 1.6);
      expect(loaded.background, ReaderBackground.sepia);
      // 其他书不受影响
      expect(await service.getNovelSettings('https://other.com'), isNull);

      await service.removeNovelSettings(novelUrl);
      expect(await service.getNovelSettings(novelUrl), isNull);
    });

    test('per-novel 存储损坏 → 读取返回 null（不抛异常）', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('reader_settings_per_novel', '{broken json');
      final service = ReaderSettingsService.instance;
      expect(await service.getNovelSettings('https://example.com'), isNull);
      expect(await service.getAllNovelSettings(), isEmpty);
    });

    test('覆盖值超界 → sanitized 回落合法值', () async {
      final service = ReaderSettingsService.instance;
      const novelUrl = 'https://example.com/book/2';
      await service.saveNovelSettings(novelUrl, const ReaderDisplaySettings(
        fontSize: 99,
        lineHeight: 3.5,
      ));
      final loaded = await service.getNovelSettings(novelUrl);
      expect(loaded!.fontSize, 30.0); // clamp 到上限
      expect(loaded.lineHeight, 1.85); // 非档位值回落默认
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

    test('setForNovel → effective 用本书快照；resetNovel 回落全局', () async {
      // 等 build 完成再拿 notifier（首次 read 会同步启动异步 build）
      await container.read(readerSettingsStateNotifierProvider.future);
      const novelUrl = 'https://example.com/book/3';

      // 初始：无覆盖 → 有效设置 = 全局默认
      expect(container.read(readerSettingsStateNotifierProvider).value!
          .effective(novelUrl).background,
          ReaderBackground.paper);

      await notifier.setForNovel(
          novelUrl,
          const ReaderDisplaySettings(
              fontSize: 24, background: ReaderBackground.green));

      final after = container.read(readerSettingsStateNotifierProvider).value!;
      expect(after.hasNovelOverride(novelUrl), isTrue);
      expect(after.effective(novelUrl).fontSize, 24);
      expect(after.effective(novelUrl).background, ReaderBackground.green);
      // 其他书仍是全局
      expect(after.effective('https://other.com').fontSize, 18);

      // 持久化可读回
      expect(
          (await ReaderSettingsService.instance.getNovelSettings(novelUrl))!
              .fontSize,
          24);

      await notifier.resetNovel(novelUrl);
      final reset = container.read(readerSettingsStateNotifierProvider).value!;
      expect(reset.hasNovelOverride(novelUrl), isFalse);
      expect(reset.effective(novelUrl).background, ReaderBackground.paper);
    });

    test('saveAsDefault：本书设置写入全局并清掉覆盖', () async {
      await container.read(readerSettingsStateNotifierProvider.future);
      const novelUrl = 'https://example.com/book/4';
      await notifier.setForNovel(novelUrl, const ReaderDisplaySettings(
        fontSize: 26,
        background: ReaderBackground.black,
        pageMode: ReaderPageMode.none,
      ));

      await notifier.saveAsDefault(novelUrl);

      final state = container.read(readerSettingsStateNotifierProvider).value!;
      expect(state.hasNovelOverride(novelUrl), isFalse);
      expect(state.global.fontSize, 26);
      expect(state.global.background, ReaderBackground.black);
      expect(state.effective(novelUrl).fontSize, 26); // 经全局生效
      // 持久化：全局键 + 旧 fontSize 键同步
      expect(await ReaderSettingsService.instance.getFontSize(), 26);
      expect(await ReaderSettingsService.instance.getNovelSettings(novelUrl),
          isNull);
    });
  });
}
