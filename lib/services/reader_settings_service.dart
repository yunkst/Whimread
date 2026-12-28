import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/reader_display_settings.dart';
import '../models/reader_preferences.dart';
import 'preferences_service.dart';

/// 全局阅读器偏好服务。
///
/// 新数据统一写入 `reader_preferences_v2`；首次读取时迁移旧全局键与一致的
/// 按书快照。迁移完成后删除旧按书键，所有小说共用同一份偏好。
class ReaderSettingsService {
  static ReaderSettingsService? _instance;
  static ReaderSettingsService get instance =>
      _instance ??= ReaderSettingsService._();

  ReaderSettingsService._();

  /// canonical 单键。
  static const String preferencesKey = 'reader_preferences_v2';

  static const String _keyFontSize = 'reader_font_size';
  static const String _keyScrollSpeed = 'reader_scroll_speed';
  static const String _keyTextBrightness = 'reader_text_brightness';
  static const String _keyLineHeight = 'reader_line_height';
  static const String _keyLetterSpacing = 'reader_letter_spacing';
  static const String _keyPageMargin = 'reader_page_margin';
  static const String _keyFontFamily = 'reader_font_family';
  static const String _keyAlign = 'reader_align';
  static const String _keyBold = 'reader_bold';
  static const String _keyIndent = 'reader_indent';
  static const String _keyPageMode = 'reader_page_mode';
  static const String _keyBackground = 'reader_background';
  static const String _keyPerNovel = 'reader_settings_per_novel';

  // 少数历史版本曾使用不带 reader_ 前缀的键，迁移时一并兼容。
  static const String _legacyScrollSpeedAlias = 'scroll_speed';
  static const String _legacyTextBrightnessAlias = 'text_brightness';

  static const Set<String> _legacyGlobalKeys = {
    _keyFontSize,
    _keyScrollSpeed,
    _legacyScrollSpeedAlias,
    _keyTextBrightness,
    _legacyTextBrightnessAlias,
    _keyLineHeight,
    _keyLetterSpacing,
    _keyPageMargin,
    _keyFontFamily,
    _keyAlign,
    _keyBold,
    _keyIndent,
    _keyPageMode,
    _keyBackground,
  };

  static final PreferencesService _prefs = PreferencesService.instance;

  // 读取迁移与写入共用队列，避免首次迁移和 save 并发产生半套状态。
  Future<void> _operationQueue = Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final next = _operationQueue.then((_) => operation());
    _operationQueue = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return next;
  }

  /// 读取全局偏好；首次读取自动迁移旧数据。
  Future<ReaderPreferences> getPreferences() {
    return _enqueue(_getPreferences);
  }

  Future<ReaderPreferences> _getPreferences() async {
    final prefs = await _prefs.getInstance();
    if (prefs.containsKey(preferencesKey)) {
      final raw = prefs.get(preferencesKey);
      ReaderPreferences? preferences;
      if (raw is String) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            preferences = ReaderPreferences.fromJson(decoded).sanitized();
          }
        } catch (_) {
          // 损坏 canonical 安全回落默认，并在下方修复为可再次读取的 canonical。
        }
      }
      if (preferences != null) {
        // canonical 存在时不读取旧键，仅修复字号镜像并清理残留按书键。
        await _syncFontSizeMirror(prefs, preferences);
        if (prefs.containsKey(_keyPerNovel)) {
          await prefs.remove(_keyPerNovel);
        }
        return preferences;
      }
      const fallback = ReaderPreferences();
      await _savePreferences(prefs, fallback);
      return fallback;
    }

    final migrated = await _migrateLegacy(prefs);
    await _savePreferences(prefs, migrated);
    return migrated;
  }

  /// 整份写入全局偏好，并同步旧 `reader_font_size` 镜像。
  Future<void> savePreferences(ReaderPreferences preferences) {
    final sanitized = preferences.sanitized();
    return _enqueue(() async {
      final prefs = await _prefs.getInstance();
      await _savePreferences(prefs, sanitized);
    });
  }

  Future<void> _savePreferences(
    SharedPreferences prefs,
    ReaderPreferences preferences,
  ) async {
    final sanitized = preferences.sanitized();
    final encoded = jsonEncode(sanitized.toJson());
    if (!await prefs.setString(preferencesKey, encoded)) {
      throw StateError('阅读偏好写入失败: $preferencesKey');
    }
    await _syncFontSizeMirror(prefs, sanitized);
    // 旧按书偏好在迁移或新偏好落盘后均不再有效。
    if (prefs.containsKey(_keyPerNovel)) {
      await prefs.remove(_keyPerNovel);
    }
  }

  Future<void> _syncFontSizeMirror(
    SharedPreferences prefs,
    ReaderPreferences preferences,
  ) async {
    final fontSize = preferences.display.fontSize;
    if (prefs.getDouble(_keyFontSize) != fontSize) {
      if (!await prefs.setDouble(_keyFontSize, fontSize)) {
        throw StateError('阅读字号镜像写入失败: $_keyFontSize');
      }
    }
  }

  Future<ReaderPreferences> _migrateLegacy(
    SharedPreferences prefs,
  ) async {
    final hasGlobal = _legacyGlobalKeys.any(prefs.containsKey);
    if (hasGlobal) return _readLegacyGlobal(prefs);

    final promoted = _readConsistentPerNovelSnapshot(prefs);
    return promoted ?? const ReaderPreferences();
  }

  ReaderPreferences _readLegacyGlobal(SharedPreferences prefs) {
    double number(String key, double fallback) {
      final value = prefs.get(key);
      return value is num && value.toDouble().isFinite
          ? value.toDouble()
          : fallback;
    }

    String string(String key) {
      final value = prefs.get(key);
      return value is String ? value : '';
    }

    bool boolValue(String key, bool fallback) {
      final value = prefs.get(key);
      return value is bool ? value : fallback;
    }

    final scrollSpeed = prefs.containsKey(_keyScrollSpeed)
        ? number(_keyScrollSpeed, 1.0)
        : number(_legacyScrollSpeedAlias, 1.0);
    final textBrightness = prefs.containsKey(_keyTextBrightness)
        ? number(_keyTextBrightness, 1.0)
        : number(_legacyTextBrightnessAlias, 1.0);

    final display = ReaderDisplaySettings.fromLegacyJson({
      'fontSize': number(_keyFontSize, 18.0),
      'lineHeight': number(_keyLineHeight, 1.85),
      'letterSpacingEm': number(_keyLetterSpacing, 0.02),
      'pageMargin': number(_keyPageMargin, 24.0),
      'fontFamily': string(_keyFontFamily),
      'align': string(_keyAlign),
      'bold': boolValue(_keyBold, false),
      'indent': boolValue(_keyIndent, true),
      'pageMode': string(_keyPageMode),
      'background': string(_keyBackground),
    });

    return ReaderPreferences(
      display: display,
      scrollSpeed: scrollSpeed,
      textBrightness: textBrightness,
    ).sanitized();
  }

  ReaderPreferences? _readConsistentPerNovelSnapshot(
    SharedPreferences prefs,
  ) {
    final raw = prefs.get(_keyPerNovel);
    if (raw is! String || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded.isEmpty) return null;
      ReaderDisplaySettings? first;
      for (final entry in decoded.values) {
        if (entry is! Map<String, dynamic>) return null;
        final snapshot = ReaderDisplaySettings.fromLegacyJson(entry);
        if (first == null) {
          first = snapshot;
        } else if (first != snapshot) {
          return null;
        }
      }
      return first == null ? null : ReaderPreferences(display: first);
    } catch (_) {
      return null;
    }
  }
}
