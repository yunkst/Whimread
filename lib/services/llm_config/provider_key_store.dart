/// 供应商 API Key 的本机安全存储抽象。
///
/// 生产实现 [SecureProviderKeyStore] 走 flutter_secure_storage
/// （Android EncryptedSharedPreferences / iOS Keychain）；测试注入内存实现。
/// 键格式 `llm_api_key_<providerId>`（与旧自配模式时代一致）。
library;

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../logger_service.dart';

abstract class ProviderKeyStore {
  Future<String?> read(int providerId);
  Future<void> write(int providerId, String apiKey);
  Future<void> delete(int providerId);
}

/// 生产实现：flutter_secure_storage。读取失败返回 null（不阻塞 UI），
/// 写入失败记录 warning 但仍抛出由调用方决定。
class SecureProviderKeyStore implements ProviderKeyStore {
  SecureProviderKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  static String keyFor(int providerId) => 'llm_api_key_$providerId';

  @override
  Future<String?> read(int providerId) async {
    try {
      final v = await _storage.read(key: keyFor(providerId));
      return (v == null || v.isEmpty) ? null : v;
    } catch (e) {
      LoggerService.instance.w(
        '读取供应商 API Key 失败（安全存储不可用）: $e',
        category: LogCategory.ai,
        tags: ['llm_provider', 'secure_storage', 'read_failed'],
      );
      return null;
    }
  }

  @override
  Future<void> write(int providerId, String apiKey) async {
    try {
      await _storage.write(key: keyFor(providerId), value: apiKey);
    } catch (e) {
      LoggerService.instance.w(
        '写入供应商 API Key 失败（安全存储不可用）: $e',
        category: LogCategory.ai,
        tags: ['llm_provider', 'secure_storage', 'write_failed'],
      );
      rethrow;
    }
  }

  @override
  Future<void> delete(int providerId) async {
    try {
      await _storage.delete(key: keyFor(providerId));
    } catch (e) {
      LoggerService.instance.w(
        '删除供应商 API Key 失败（安全存储不可用）: $e',
        category: LogCategory.ai,
        tags: ['llm_provider', 'secure_storage', 'delete_failed'],
      );
    }
  }
}
