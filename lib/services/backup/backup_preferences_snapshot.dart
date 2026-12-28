import 'dart:convert';

import '../preferences_service.dart';
import 'backup_models.dart';

/// 明确的白名单偏好。未列出的键（API Key、日志、缓存、安全存储等）绝不进入备份。
///
/// 这是安全边界而不是「尽量多备份」：新增偏好时必须逐项评估后再加入。
const Set<String> kBackupPreferenceKeys = {
  // 阅读设置（全局 canonical 与旧字号镜像）
  'reader_preferences_v2',
  'reader_font_size',
  'reader_scroll_speed',
  'reader_text_brightness',
  'reader_line_height',
  'reader_letter_spacing',
  'reader_page_margin',
  'reader_font_family',
  'reader_align',
  'reader_bold',
  'reader_indent',
  'reader_page_mode',
  'reader_background',
  // 主题与新手引导
  'theme_mode',
  'onboarding_completed',
  // 浏览器设置、收藏与找书偏好
  'browser_desktop_mode',
  'browser_bookmarks',
  'browser_bookmark_groups',
  'find_book_sites_json',
  'find_book_recent_json',
  // 书架与轻量 UI 偏好
  'current_bookshelf_kind',
  'current_bookshelf_id',
  'text_game.gm_thinking_visible',
  // 应用更新偏好
  'app_update_ignore_version',
  'app_update_preview_channel',
};

enum _PreferenceKind {
  boolean,
  integer,
  double,
  string,
  stringList,
  jsonMap,
  jsonList
}

/// 每个白名单键的精确类型。仅校验“是基础类型”会让合法键携带错误类型，
/// 恢复成功后才在阅读设置等 Provider 中崩溃。
const Map<String, _PreferenceKind> _backupPreferenceTypes = {
  'reader_preferences_v2': _PreferenceKind.string,
  'reader_font_size': _PreferenceKind.double,
  'reader_scroll_speed': _PreferenceKind.double,
  'reader_text_brightness': _PreferenceKind.double,
  'reader_line_height': _PreferenceKind.double,
  'reader_letter_spacing': _PreferenceKind.double,
  'reader_page_margin': _PreferenceKind.double,
  'reader_font_family': _PreferenceKind.string,
  'reader_align': _PreferenceKind.string,
  'reader_bold': _PreferenceKind.boolean,
  'reader_indent': _PreferenceKind.boolean,
  'reader_page_mode': _PreferenceKind.string,
  'reader_background': _PreferenceKind.string,
  'reader_settings_per_novel': _PreferenceKind.jsonMap,
  'theme_mode': _PreferenceKind.string,
  'onboarding_completed': _PreferenceKind.boolean,
  'browser_desktop_mode': _PreferenceKind.boolean,
  'browser_bookmarks': _PreferenceKind.stringList,
  'browser_bookmark_groups': _PreferenceKind.stringList,
  'find_book_sites_json': _PreferenceKind.jsonList,
  'find_book_recent_json': _PreferenceKind.jsonList,
  'current_bookshelf_kind': _PreferenceKind.string,
  'current_bookshelf_id': _PreferenceKind.integer,
  'text_game.gm_thinking_visible': _PreferenceKind.boolean,
  'app_update_ignore_version': _PreferenceKind.string,
  'app_update_preview_channel': _PreferenceKind.boolean,
};

/// 旧备份曾包含按书设置。新备份不再导出，但恢复时必须接受，随后由
/// [ReaderSettingsService] 迁移并清理。
const Set<String> _legacyRestorePreferenceKeys = {
  'reader_settings_per_novel',
};

const Set<String> _restorablePreferenceKeys = {
  ...kBackupPreferenceKeys,
  ..._legacyRestorePreferenceKeys,
};

/// 白名单偏好的读取、校验与恢复。
///
/// 写入/恢复只触及白名单内的键，其余偏好（API Key、日志、缓存等）保持不动。
class BackupPreferencesSnapshot {
  BackupPreferencesSnapshot(this._preferencesService);

  final PreferencesService _preferencesService;

  static bool _isValidPreference(String key, Object? value) {
    final kind = _backupPreferenceTypes[key];
    if (kind == null) return false;
    switch (kind) {
      case _PreferenceKind.boolean:
        return value is bool;
      case _PreferenceKind.integer:
        return value is int;
      case _PreferenceKind.double:
        return value is double && value.isFinite;
      case _PreferenceKind.string:
        return value is String;
      case _PreferenceKind.stringList:
        return value is List && value.every((e) => e is String);
      case _PreferenceKind.jsonMap:
      case _PreferenceKind.jsonList:
        if (value is! String) return false;
        try {
          final decoded = jsonDecode(value);
          return kind == _PreferenceKind.jsonMap
              ? decoded is Map<String, dynamic>
              : decoded is List;
        } catch (_) {
          return false;
        }
    }
  }

  /// 校验 manifest 声明的偏好键与 preferences.json 内容都在白名单内且类型正确。
  static void validateRestorePreferences({
    required List<dynamic> declaredKeys,
    required Map<String, dynamic> preferences,
  }) {
    final declared = declaredKeys.map((e) => e.toString()).toSet();
    if (declared.length != declaredKeys.length ||
        declared.difference(_restorablePreferenceKeys).isNotEmpty ||
        !declared.containsAll(preferences.keys)) {
      throw const BackupException('invalid_preferences', '备份包含白名单之外的偏好，已拒绝恢复');
    }
    for (final entry in preferences.entries) {
      if (!_isValidPreference(entry.key, entry.value)) {
        throw const BackupException(
            'invalid_preferences', '备份包含白名单之外的偏好或偏好类型无效，已拒绝恢复');
      }
    }
  }

  Future<Map<String, dynamic>> readWhitelist({
    bool includeLegacyRestoreKeys = false,
  }) async {
    final prefs = await _preferencesService.getInstance();
    final result = <String, dynamic>{};
    final keys = includeLegacyRestoreKeys
        ? _restorablePreferenceKeys
        : kBackupPreferenceKeys;
    for (final key in keys) {
      final value = prefs.get(key);
      if (value != null) result[key] = value;
    }
    return result;
  }

  Future<void> apply(Map<String, dynamic> desired) async {
    final prefs = await _preferencesService.getInstance();
    for (final key in _restorablePreferenceKeys) {
      final value = desired[key];
      final bool success;
      if (value == null) {
        success = await prefs.remove(key);
      } else if (value is bool) {
        success = await prefs.setBool(key, value);
      } else if (value is int) {
        success = await prefs.setInt(key, value);
      } else if (value is double) {
        success = await prefs.setDouble(key, value);
      } else if (value is String) {
        success = await prefs.setString(key, value);
      } else if (value is List && value.every((e) => e is String)) {
        success = await prefs.setStringList(key, List<String>.from(value));
      } else {
        throw const BackupException('invalid_preferences', '备份中的偏好值类型无效');
      }
      if (!success) throw StateError('偏好写入失败: $key');
    }
    await prefs.reload();
  }
}
