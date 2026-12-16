import '../../../models/llm_provider_config.dart';

/// LLM 供应商配置仓库接口
abstract class ILlmConfigRepository {
  /// 获取所有供应商（按 sort_order、id 升序；apiKey 已从安全存储填充）
  Future<List<LlmProviderConfig>> getAll();

  /// 按 ID 获取
  Future<LlmProviderConfig?> getById(int id);

  /// 当前生效的供应商（is_default=1 的那一行；无则 null）
  Future<LlmProviderConfig?> getDefault();

  /// 保存：id 为 null 插入并返回新 id，否则更新；apiKey 非空时写入安全存储。
  Future<int> save(LlmProviderConfig config);

  /// 删除供应商（连带清除安全存储中的 Key）
  Future<void> delete(int id);

  /// 设为当前供应商（同一事务内取消其它行的 default 标记）
  Future<void> setDefault(int id);

  /// 下一个排序值
  Future<int> getNextSortOrder();
}
