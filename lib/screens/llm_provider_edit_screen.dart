/// 添加 / 编辑 AI 供应商页（直连模式）
///
/// - 顶部常见供应商预设一键填入（名称 + Base URL + 建议模型）
/// - API Key 默认掩码，眼睛切换；编辑时掩码显示，留空表示保持不变
/// - 「拉取模型」调 GET {baseUrl}/models，成功列出可选 chip；失败提示手动输入
/// - 「测试连接」同源请求，反馈三态（进行中/成功/失败）
/// - 「保存并设为当前」新供应商 / 「保存修改」编辑
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers/database_providers.dart';
import '../core/providers/llm_providers_provider.dart';
import '../core/theme/app_colors.dart';
import '../models/llm_provider_config.dart';
import '../services/llm_config/provider_model_discovery.dart';
import '../services/llm_config/provider_presets.dart';
import '../utils/toast_utils.dart';
import '../widgets/common/library_app_bar.dart';

class LlmProviderEditScreen extends ConsumerStatefulWidget {
  /// 传入则为编辑模式；null 为新增。
  final LlmProviderConfig? existing;

  /// 新增时的预填预设（引导页 / 预设一键入口用）；编辑模式忽略。
  final ProviderPreset? initialPreset;

  const LlmProviderEditScreen({super.key, this.existing, this.initialPreset});

  @override
  ConsumerState<LlmProviderEditScreen> createState() =>
      _LlmProviderEditScreenState();
}

class _LlmProviderEditScreenState extends ConsumerState<LlmProviderEditScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;
  late final TextEditingController _keyController;
  late final TextEditingController _modelController;

  bool _obscureKey = true;
  bool _saving = false;
  bool _fetching = false;
  bool _testing = false;
  List<String> _suggestedModels = const [];
  ModelDiscoveryResult? _testResult;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameController = TextEditingController(text: e?.name ?? '');
    _urlController = TextEditingController(text: e?.apiUrl ?? '');
    // 编辑时 Key 以已有值预填（掩码展示）；用户改动才覆盖
    _keyController = TextEditingController(text: e?.apiKey ?? '');
    _modelController = TextEditingController(text: e?.model ?? '');
    final preset = widget.initialPreset;
    if (e == null && preset != null) {
      _nameController.text = preset.name;
      _urlController.text = preset.baseUrl;
      _modelController.text = preset.suggestedModel;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _keyController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  void _applyPreset(ProviderPreset preset) {
    setState(() {
      _nameController.text = preset.name;
      _urlController.text = preset.baseUrl;
      _modelController.text = preset.suggestedModel;
      _suggestedModels = const [];
      _testResult = null;
    });
  }

  Future<ModelDiscoveryResult> _discover({required bool test}) async {
    final url = LlmProviderConfig.normalizeApiUrl(_urlController.text);
    final key = _keyController.text.trim();
    if (url.isEmpty) {
      return ModelDiscoveryResult.failure('请先填写 API 地址');
    }
    if (key.isEmpty) {
      return ModelDiscoveryResult.failure('请先填写 API Key');
    }
    final discovery = ref.read(providerModelDiscoveryProvider);
    return discovery.fetchModels(baseUrl: url, apiKey: key);
  }

  Future<void> _onFetchModels() async {
    if (_fetching) return;
    setState(() {
      _fetching = true;
      _testResult = null;
    });
    final result = await _discover(test: false);
    if (!mounted) return;
    setState(() {
      _fetching = false;
      if (result.ok) {
        _suggestedModels = result.models;
      } else {
        _suggestedModels = const [];
        _testResult = result;
      }
    });
  }

  Future<void> _onTestConnection() async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final result = await _discover(test: true);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = result;
      if (result.ok && _suggestedModels.isEmpty) {
        _suggestedModels = result.models;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameController.text.trim();
    final url = LlmProviderConfig.normalizeApiUrl(_urlController.text);
    final key = _keyController.text.trim();
    final model = _modelController.text.trim();

    if (name.isEmpty) {
      ToastUtils.showError('请填写供应商名称');
      return;
    }
    if (url.isEmpty) {
      ToastUtils.showError('请填写 API 地址');
      return;
    }
    try {
      final uri = Uri.parse(url);
      if (!uri.hasScheme || uri.host.isEmpty) {
        ToastUtils.showError('API 地址格式不正确（需以 https:// 开头）');
        return;
      }
    } catch (_) {
      ToastUtils.showError('API 地址格式不正确');
      return;
    }
    if (key.isEmpty) {
      ToastUtils.showError('请填写 API Key');
      return;
    }

    setState(() => _saving = true);
    final existing = widget.existing;
    final now = DateTime.now();
    final repo = ref.read(llmConfigRepositoryProvider);
    final nextOrder = existing == null
        ? await repo.getNextSortOrder()
        : existing.sortOrder;
    final config = LlmProviderConfig(
      id: existing?.id,
      name: name,
      apiUrl: url,
      apiKey: key,
      model: model,
      isDefault: existing?.isDefault ?? false,
      sortOrder: nextOrder,
      createdAt: existing?.createdAt ?? now,
      updatedAt: now,
    );
    final id = await ref
        .read(llmProvidersProvider.notifier)
        .save(config, makeActive: existing == null);
    if (!mounted) return;
    setState(() => _saving = false);
    if (id == null) {
      ToastUtils.showError('保存失败，请重试');
      return;
    }
    ToastUtils.showSuccess(existing == null ? '已添加并设为当前供应商' : '已保存');
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;

    return Scaffold(
      appBar: LibraryAppBar(title: _isEdit ? '编辑供应商' : '添加供应商'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (!_isEdit) ...[
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final preset in kProviderPresets)
                  ActionChip(
                    label: Text('${preset.emoji} ${preset.name}'),
                    onPressed: () => _applyPreset(preset),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          _field(
            label: '名称',
            hint: '给这个供应商起个名字',
            controller: _nameController,
            colors: colors,
            required: true,
          ),
          _field(
            label: 'API 地址（Base URL）',
            hint: 'https://api.example.com/v1',
            controller: _urlController,
            colors: colors,
            required: true,
            mono: true,
            helper: '客户端请求 {地址}/chat/completions 与 {地址}/models',
          ),
          _buildKeyField(colors),
          _buildModelField(colors),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _testing ? null : _onTestConnection,
                  icon: _testing
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.bolt, size: 18),
                  label: Text(_testing ? '测试中…' : '测试连接'),
                ),
              ),
            ],
          ),
          if (_testResult != null) ...[
            const SizedBox(height: 10),
            _TestResultBanner(result: _testResult!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                _saving
                    ? '保存中…'
                    : (_isEdit ? '保存修改' : '保存并设为当前'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _field({
    required String label,
    required String hint,
    required TextEditingController controller,
    required AppColors colors,
    bool required = false,
    bool mono = false,
    String? helper,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(fontSize: 12.5, color: colors.inkSoft)),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            style: TextStyle(
              fontSize: 13.5,
              color: colors.ink,
              fontFamily: mono ? 'JetBrainsMono' : null,
            ),
            decoration: InputDecoration(
              hintText: hint,
              isDense: true,
              filled: true,
              fillColor: colors.chatInputBackground,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(color: colors.divider),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(color: colors.divider),
              ),
            ),
          ),
          if (helper != null) ...[
            const SizedBox(height: 5),
            Text(helper,
                style: TextStyle(fontSize: 11, color: colors.inkSoft)),
          ],
        ],
      ),
    );
  }

  Widget _buildKeyField(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('API Key',
                  style: TextStyle(fontSize: 12.5, color: colors.inkSoft)),
              const Spacer(),
              if (_isEdit)
                Text('已保存', style: TextStyle(fontSize: 11, color: colors.inkSoft)),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _keyController,
            obscureText: _obscureKey,
            style: TextStyle(
              fontSize: 13.5,
              color: colors.ink,
              fontFamily: 'JetBrainsMono',
            ),
            decoration: InputDecoration(
              hintText: _isEdit ? '保持不变' : 'sk-...',
              isDense: true,
              filled: true,
              fillColor: colors.chatInputBackground,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(color: colors.divider),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(11),
                borderSide: BorderSide(color: colors.divider),
              ),
              suffixIcon: IconButton(
                tooltip: _obscureKey ? '显示 Key' : '隐藏 Key',
                icon: Icon(
                  _obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  size: 18,
                ),
                onPressed: () => setState(() => _obscureKey = !_obscureKey),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '仅保存在本机安全存储，不会上传；编辑时留空表示保持不变。',
            style: TextStyle(fontSize: 11, color: colors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _buildModelField(AppColors colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('默认模型',
              style: TextStyle(fontSize: 12.5, color: colors.inkSoft)),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _modelController,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: colors.ink,
                    fontFamily: 'JetBrainsMono',
                  ),
                  decoration: InputDecoration(
                    hintText: '例如 deepseek-chat',
                    isDense: true,
                    filled: true,
                    fillColor: colors.chatInputBackground,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: colors.divider),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(11),
                      borderSide: BorderSide(color: colors.divider),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _fetching ? null : _onFetchModels,
                child: _fetching
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('拉取模型'),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            _suggestedModels.isEmpty
                ? '拉取后可直接点选，也可手动输入模型 ID'
                : '已获取 ${_suggestedModels.length} 个模型，点击即可填入',
            style: TextStyle(fontSize: 11, color: colors.inkSoft),
          ),
          if (_suggestedModels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final m in _suggestedModels.take(40))
                  ActionChip(
                    label: Text(
                      m,
                      style: const TextStyle(
                          fontSize: 11, fontFamily: 'JetBrainsMono'),
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() {
                      _modelController.text = m;
                    }),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _TestResultBanner extends StatelessWidget {
  final ModelDiscoveryResult result;
  const _TestResultBanner({required this.result});

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final ok = result.ok;
    final color = ok ? colors.success : colors.error;
    final text = ok
        ? '连接成功 · 发现 ${result.models.length} 个模型'
        : (result.errorMessage ?? '连接失败');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        children: [
          Icon(ok ? Icons.check_circle_outline : Icons.error_outline,
              size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 12.5, color: color, height: 1.5)),
          ),
        ],
      ),
    );
  }
}
