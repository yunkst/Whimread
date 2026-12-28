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

/// 支持 endpoint 绑定与严格读取的安全存储能力。
///
/// 测试或旧实现可以只实现 [ProviderKeyStore]；生产实现必须同时实现本接口，
/// 避免恢复备份后按 ID 误用旧 Key。
abstract interface class ProviderKeyBindingStore {
  Future<String?> readStrict(int providerId);
  Future<String?> readEndpointBinding(int providerId);
  Future<void> writeEndpointBinding(int providerId, String endpoint);
  Future<void> deleteEndpointBinding(int providerId);
}

/// 生产实现：flutter_secure_storage。读取失败返回 null（不阻塞 UI），
/// 写入失败记录 warning 但仍抛出由调用方决定。
class SecureProviderKeyStore
    implements ProviderKeyStore, ProviderKeyBindingStore {
  SecureProviderKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  static String keyFor(int providerId) => 'llm_api_key_$providerId';
  static String bindingKeyFor(int providerId) => 'llm_key_endpoint_$providerId';

  @override
  Future<String?> read(int providerId) async {
    try {
      return await readStrict(providerId);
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
  Future<String?> readStrict(int providerId) async {
    final v = await _storage.read(key: keyFor(providerId));
    return (v == null || v.isEmpty) ? null : v;
  }

  @override
  Future<String?> readEndpointBinding(int providerId) async {
    final v = await _storage.read(key: bindingKeyFor(providerId));
    return (v == null || v.isEmpty) ? null : v;
  }

  @override
  Future<void> writeEndpointBinding(int providerId, String endpoint) async {
    await _storage.write(key: bindingKeyFor(providerId), value: endpoint);
  }

  @override
  Future<void> deleteEndpointBinding(int providerId) async {
    try {
      await _storage.delete(key: bindingKeyFor(providerId));
    } catch (e) {
      LoggerService.instance.w(
        '删除供应商 Key 绑定失败（安全存储不可用）: $e',
        category: LogCategory.ai,
        tags: ['llm_provider', 'secure_storage', 'delete_binding_failed'],
      );
    }
  }

  @override
  Future<void> delete(int providerId) async {
    try {
      await _storage.delete(key: keyFor(providerId));
      await _storage.delete(key: bindingKeyFor(providerId));
    } catch (e) {
      LoggerService.instance.w(
        '删除供应商 API Key 失败（安全存储不可用）: $e',
        category: LogCategory.ai,
        tags: ['llm_provider', 'secure_storage', 'delete_failed'],
      );
    }
  }
}
