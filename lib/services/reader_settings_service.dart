import 'dart:convert';

import 'preferences_service.dart';
import '../core/theme/reader_palette.dart';
import '../models/reader_display_settings.dart';

/// 阅读器设置服务
///
/// 负责管理阅读器的用户偏好设置持久化。
/// - 旧三项（fontSize/scrollSpeed/textBrightness）：滚动模式继续使用，
///   其中 fontSize 与 UI 2.0 排版同源（`reader_font_size`）。
/// - UI 2.0 全局默认：排版/翻页/背景等（Aa 面板「设为默认」写入处）。
/// - per-novel 覆盖：按书记忆。`reader_settings_per_novel` 单键存
///   `{novelUrl: 完整 ReaderDisplaySettings JSON}`；首次在 Aa 面板
///   改动本书即整份快照，删除覆盖即回落全局默认。
class ReaderSettingsService {
  // ========== 单例模式 ==========
  static ReaderSettingsService? _instance;
  static ReaderSettingsService get instance {
    _instance ??= ReaderSettingsService._();
    return _instance!;
  }

  ReaderSettingsService._();

  // ========== SharedPreferences 键常量 ==========
  static const String _keyFontSize = 'reader_font_size';
  static const String _keyScrollSpeed = 'reader_scroll_speed';
  static const String _keyTextBrightness = 'reader_text_brightness';

  // UI 2.0 全局默认
  static const String _keyLineHeight = 'reader_line_height';
  static const String _keyLetterSpacing = 'reader_letter_spacing';
  static const String _keyPageMargin = 'reader_page_margin';
  static const String _keyFontFamily = 'reader_font_family';
  static const String _keyAlign = 'reader_align';
  static const String _keyBold = 'reader_bold';
  static const String _keyIndent = 'reader_indent';
  static const String _keyPageMode = 'reader_page_mode';
  static const String _keyBackground = 'reader_background';

  /// per-novel 覆盖（单键 JSON map，见类注释）
  static const String _keyPerNovel = 'reader_settings_per_novel';

  // ========== 默认值常量 ==========
  static const double _defaultFontSize = 18.0;
  static const double _defaultScrollSpeed = 1.0;
  static const double _defaultTextBrightness = 1.0;

  // ========== Preferences 服务实例 ==========
  static final PreferencesService _prefs = PreferencesService();

  // ========== 旧三项（滚动模式；fontSize 与 UI 2.0 同源）==========

  /// 获取字体大小
  Future<double> getFontSize() async {
    return await _prefs.getDouble(_keyFontSize, defaultValue: _defaultFontSize);
  }

  /// 设置字体大小
  Future<void> setFontSize(double fontSize) async {
    await _prefs.setDouble(_keyFontSize, fontSize);
  }

  /// 获取滚动速度
  Future<double> getScrollSpeed() async {
    return await _prefs.getDouble(_keyScrollSpeed,
        defaultValue: _defaultScrollSpeed);
  }

  /// 设置滚动速度
  Future<void> setScrollSpeed(double scrollSpeed) async {
    await _prefs.setDouble(_keyScrollSpeed, scrollSpeed);
  }

  /// 获取文字亮度
  ///
  /// 范围 0.0(最暗) ~ 1.0(最亮,默认)
  Future<double> getTextBrightness() async {
    return await _prefs.getDouble(_keyTextBrightness,
        defaultValue: _defaultTextBrightness);
  }

  /// 设置文字亮度
  Future<void> setTextBrightness(double brightness) async {
    await _prefs.setDouble(_keyTextBrightness, brightness);
  }

  // ========== UI 2.0 全局默认 ==========

  /// 读取全局默认排版设置（fontSize 取旧键，其余取新键，缺省回落内置默认）
  Future<ReaderDisplaySettings> getGlobalSettings() async {
    final double fontSize =
        await _prefs.getDouble(_keyFontSize, defaultValue: _defaultFontSize);
    final String fontFamily = await _prefs.getString(_keyFontFamily);
    final String align = await _prefs.getString(_keyAlign);
    final String pageMode = await _prefs.getString(_keyPageMode);
    final String background = await _prefs.getString(_keyBackground);
    return ReaderDisplaySettings(
      fontSize: fontSize,
      lineHeight: await _prefs.getDouble(_keyLineHeight, defaultValue: 1.85),
      letterSpacingEm:
          await _prefs.getDouble(_keyLetterSpacing, defaultValue: 0.02),
      pageMargin: await _prefs.getDouble(_keyPageMargin, defaultValue: 24.0),
      fontFamily: ReaderFontFamily.fromName(fontFamily.isEmpty ? null : fontFamily),
      align: ReaderTextAlign.fromName(align.isEmpty ? null : align),
      bold: await _prefs.getBool(_keyBold, defaultValue: false),
      indent: await _prefs.getBool(_keyIndent, defaultValue: true),
      pageMode:
          ReaderPageMode.fromName(pageMode.isEmpty ? null : pageMode),
      background: ReaderBackground.fromName(
          background.isEmpty ? null : background),
    ).sanitized();
  }

  /// 整份写入全局默认（Aa 面板「设为默认」）
  Future<void> saveGlobalSettings(ReaderDisplaySettings settings) async {
    final ReaderDisplaySettings s = settings.sanitized();
    await _prefs.setDouble(_keyFontSize, s.fontSize);
    await _prefs.setDouble(_keyLineHeight, s.lineHeight);
    await _prefs.setDouble(_keyLetterSpacing, s.letterSpacingEm);
    await _prefs.setDouble(_keyPageMargin, s.pageMargin);
    await _prefs.setString(_keyFontFamily, s.fontFamily.name);
    await _prefs.setString(_keyAlign, s.align.name);
    await _prefs.setBool(_keyBold, s.bold);
    await _prefs.setBool(_keyIndent, s.indent);
    await _prefs.setString(_keyPageMode, s.pageMode.name);
    await _prefs.setString(_keyBackground, s.background.name);
  }

  // ========== per-novel 覆盖（按书记忆）==========

  /// 读取某本书的覆盖设置；无覆盖返回 null
  Future<ReaderDisplaySettings?> getNovelSettings(String novelUrl) async {
    final Map<String, dynamic> all = await _readPerNovel();
    final dynamic raw = all[novelUrl];
    if (raw is! Map<String, dynamic>) return null;
    return ReaderDisplaySettings.fromJson(raw);
  }

  /// 读取全部书的覆盖（状态装载用；损坏条目逐条跳过，不拖垮整份设置）
  Future<Map<String, ReaderDisplaySettings>> getAllNovelSettings() async {
    final Map<String, dynamic> all = await _readPerNovel();
    final Map<String, ReaderDisplaySettings> out = {};
    all.forEach((url, raw) {
      if (raw is! Map<String, dynamic>) return;
      try {
        out[url] = ReaderDisplaySettings.fromJson(raw);
      } catch (_) {
        // 单条坏数据只跳过该条
      }
    });
    return out;
  }

  /// per-novel 覆盖的读-改-写串行队列：避免快速连点/跨书并发时
  /// 旧请求晚完成覆盖新值（整份 JSON 的 RMW 竞态）。
  Future<void> _novelWriteQueue = Future<void>.value();

  Future<void> _enqueueNovelWrite(Future<void> Function() op) {
    final next = _novelWriteQueue.then((_) => op());
    // 队列本身吞错避免一次失败卡死后续写；错误仍经 next 抛给调用方
    _novelWriteQueue = next.catchError((_) {});
    return next;
  }

  /// 整份写入某本书的覆盖（Aa 面板改动本书时快照生效值）
  Future<void> saveNovelSettings(
      String novelUrl, ReaderDisplaySettings settings) {
    final map = settings.sanitized().toJson();
    return _enqueueNovelWrite(() async {
      final Map<String, dynamic> all = await _readPerNovel();
      all[novelUrl] = map;
      await _prefs.setString(_keyPerNovel, jsonEncode(all));
    });
  }

  /// 删除某本书的覆盖（Aa 面板「恢复默认」）
  Future<void> removeNovelSettings(String novelUrl) {
    return _enqueueNovelWrite(() async {
      final Map<String, dynamic> all = await _readPerNovel();
      if (all.remove(novelUrl) == null) return;
      await _prefs.setString(_keyPerNovel, jsonEncode(all));
    });
  }

  Future<Map<String, dynamic>> _readPerNovel() async {
    final String raw = await _prefs.getString(_keyPerNovel);
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      // 损坏即丢弃覆盖（回落全局默认），不阻塞阅读
      return {};
    }
  }
}
