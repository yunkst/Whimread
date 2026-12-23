/// LLM 供应商配置模型（直连模式）
///
/// 一个配置 = 一个 OpenAI 兼容供应商：名称、Base URL、API Key、当前模型。
/// - 名称 / 地址 / 模型 / 排序 / 是否当前 存 SQLite `llm_configs` 表；
/// - API Key 只存本机安全存储（`llm_api_key_<id>`），绝不落 SQLite / 日志。
library;

class LlmProviderConfig {
  final int? id;
  final String name;
  final String apiUrl;

  /// API Key（从安全存储读出，仅运行期持有；不参与 toMap）。
  final String apiKey;

  /// 该供应商当前选中的模型 ID。
  final String model;

  /// 是否为当前生效的供应商（全局唯一）。
  final bool isDefault;
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;

  const LlmProviderConfig({
    this.id,
    required this.name,
    required this.apiUrl,
    this.apiKey = '',
    this.model = '',
    this.isDefault = false,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  /// SQLite 行 → 模型（apiKey 由仓储从安全存储注入，不在表里）。
  factory LlmProviderConfig.fromMap(
    Map<String, dynamic> map, {
    String apiKey = '',
  }) {
    return LlmProviderConfig(
      id: map['id'] as int?,
      name: (map['name'] as String?) ?? '',
      apiUrl: (map['api_url'] as String?) ?? '',
      apiKey: apiKey,
      model: (map['model'] as String?) ?? '',
      isDefault: (map['is_default'] as int?) == 1,
      sortOrder: (map['sort_order'] as int?) ?? 0,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
          (map['created_at'] as int?) ?? DateTime.now().millisecondsSinceEpoch),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
          (map['updated_at'] as int?) ?? DateTime.now().millisecondsSinceEpoch),
    );
  }

  /// 落库字段。`api_key` 列恒写空串（历史遗留列；真 Key 走安全存储）。
  Map<String, dynamic> toMap() => {
        if (id != null) 'id': id,
        'name': name,
        'api_url': apiUrl,
        'api_key': '',
        'model': model,
        'is_default': isDefault ? 1 : 0,
        'sort_order': sortOrder,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  LlmProviderConfig copyWith({
    int? id,
    String? name,
    String? apiUrl,
    String? apiKey,
    String? model,
    bool? isDefault,
    int? sortOrder,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return LlmProviderConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      apiUrl: apiUrl ?? this.apiUrl,
      apiKey: apiKey ?? this.apiKey,
      model: model ?? this.model,
      isDefault: isDefault ?? this.isDefault,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  /// 规范化 Base URL：裁空白、去末尾斜杠；若用户误粘了完整的
  /// `/chat/completions` 端点则剥离之，只保留 Base URL。
  static String normalizeApiUrl(String raw) {
    var s = raw.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    const chatSuffix = '/chat/completions';
    if (s.toLowerCase().endsWith(chatSuffix)) {
      s = s.substring(0, s.length - chatSuffix.length);
      while (s.endsWith('/')) {
        s = s.substring(0, s.length - 1);
      }
    }
    return s;
  }

  /// 校验 API Base URL 安全性：必须 https；仅本机/模拟器 loopback 允许 http
  /// （http 会把 API Key 与对话内容明文发到网络，审计 2026-12-23）。
  static bool isAllowedBaseUrl(String raw) {
    final normalized = normalizeApiUrl(raw);
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    if (uri.scheme == 'https') return true;
    if (uri.scheme == 'http') {
      const localHosts = {'localhost', '127.0.0.1', '::1', '10.0.2.2'};
      return localHosts.contains(uri.host.toLowerCase());
    }
    return false;
  }

  /// 展示用主机名（去掉协议/路径）。
  String get hostLabel {
    final normalized = normalizeApiUrl(apiUrl);
    try {
      final uri = Uri.parse(normalized);
      return uri.host.isNotEmpty ? uri.host : normalized;
    } catch (_) {
      return normalized;
    }
  }

  @override
  String toString() =>
      'LlmProviderConfig(id=$id, name=$name, apiUrl=$apiUrl, model=$model, '
      'isDefault=$isDefault)';
}
