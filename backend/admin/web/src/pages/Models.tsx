import { useCallback, useEffect, useState } from 'react';
import {
  Alert, Button, Card, Input, InputNumber, Modal, Popconfirm, Radio, Space,
  Switch, Table, Tag, Typography, message,
} from 'antd';
import { ApiError, api } from '../api/client';
// 契约类型单一来源(后端同源 zod schema 推导,禁止手抄 interface)
import type { ModelRow, ModelImportResponse } from '@whimread/contracts';

interface EditForm {
  id: string;
  display_name: string;
  short_name: string;
  ratio: number;
  description: string;
  enabled: boolean;
  is_baseline: boolean;
}

const EMPTY_FORM: EditForm = {
  id: '', display_name: '', short_name: '', ratio: 1,
  description: '', enabled: true, is_baseline: false,
};

/** 把 LLM_MODELS_CONFIG 环境变量内容粘进来:{"baseline":"...","models":[...]} */
interface ImportConfig { baseline?: string; models?: Array<Record<string, unknown>> }

export default function Models() {
  const [items, setItems] = useState<ModelRow[]>([]);
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState('');
  const [editing, setEditing] = useState<null | 'create' | 'edit'>(null);
  const [form, setForm] = useState<EditForm>(EMPTY_FORM);
  const [importOpen, setImportOpen] = useState(false);
  const [importText, setImportText] = useState('');
  const [importMode, setImportMode] = useState<'merge' | 'replace'>('merge');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    setLoading(true); setErr('');
    try {
      const r = await api<{ models: ModelRow[] }>('/models');
      setItems(r.models);
    } catch (e) { setErr((e as Error).message); } finally { setLoading(false); }
  }, []);

  useEffect(() => { load(); }, [load]);

  const openCreate = () => { setForm(EMPTY_FORM); setEditing('create'); };
  const openEdit = (m: ModelRow) => {
    setForm({
      id: m.id, display_name: m.display_name, short_name: m.short_name ?? '',
      ratio: m.ratio, description: m.description ?? '',
      enabled: m.enabled, is_baseline: m.is_baseline,
    });
    setEditing('edit');
  };

  const saveEdit = async () => {
    setBusy(true);
    try {
      const payload = {
        display_name: form.display_name.trim() || form.id.trim(),
        short_name: form.short_name.trim() || null,
        ratio: form.ratio,
        description: form.description.trim() || null,
        enabled: form.enabled,
        is_baseline: form.is_baseline,
      };
      if (editing === 'create') {
        await api('/models', {
          method: 'POST',
          body: JSON.stringify({ id: form.id.trim(), ...payload }),
        });
      } else {
        await api(`/models/${encodeURIComponent(form.id)}`, {
          method: 'PUT', body: JSON.stringify(payload),
        });
      }
      message.success('已保存,目录最长 30 秒内生效');
      setEditing(null);
      await load();
    } catch (e) {
      message.error((e as Error).message);
    } finally { setBusy(false); }
  };

  const setBaseline = async (m: ModelRow) => {
    try {
      await api(`/models/${encodeURIComponent(m.id)}`, {
        method: 'PUT', body: JSON.stringify({ is_baseline: true }),
      });
      message.success(`基准模型已切换为 ${m.id}`);
      await load();
    } catch (e) { message.error((e as Error).message); }
  };

  const toggleEnabled = async (m: ModelRow, enabled: boolean) => {
    try {
      await api(`/models/${encodeURIComponent(m.id)}`, {
        method: 'PUT', body: JSON.stringify({ enabled }),
      });
      await load();
    } catch (e) { message.error((e as Error).message); }
  };

  const removeModel = async (m: ModelRow) => {
    try {
      await api(`/models/${encodeURIComponent(m.id)}`, { method: 'DELETE' });
      message.success('已删除');
      await load();
    } catch (e) {
      if (e instanceof ApiError && e.code === 'BASELINE_UNDELETABLE') {
        message.warning('基准模型不可删除,请先把其他模型设为基准');
      } else {
        message.error((e as Error).message);
      }
    }
  };

  const runImport = async () => {
    let config: ImportConfig;
    try {
      config = JSON.parse(importText);
    } catch {
      message.error('JSON 解析失败,请检查格式');
      return;
    }
    setBusy(true);
    try {
      const r = await api<ModelImportResponse>('/models/import', {
        method: 'POST',
        body: JSON.stringify({ config, mode: importMode }),
      });
      message.success(`已导入 ${r.count} 个模型,基准 ${r.baseline}`);
      setImportOpen(false); setImportText('');
      await load();
    } catch (e) { message.error((e as Error).message); } finally { setBusy(false); }
  };

  const canSave = !busy && form.id.trim().length > 0 && form.ratio > 0;

  return (
    <Card
      title="模型目录(托管 LLM)"
      extra={
        <Space>
          <Button type="primary" onClick={openCreate}>新增模型</Button>
          <Button onClick={() => setImportOpen(true)}>JSON 导入</Button>
        </Space>
      }
    >
      <Typography.Paragraph type="secondary" style={{ marginBottom: 16 }}>
        倍率以「基准模型」为 1;App 端模型列表与扣费倍率最长 30 秒内随此处的修改生效。
      </Typography.Paragraph>
      {err && <Alert type="error" message={err} showIcon style={{ marginBottom: 16 }} />}
      <Table<ModelRow>
        rowKey="id" loading={loading} dataSource={items} pagination={false}
        columns={[
          { title: '模型 ID', dataIndex: 'id', render: (v: string) => <code>{v}</code> },
          { title: '显示名', dataIndex: 'display_name', width: 160 },
          { title: '简称', dataIndex: 'short_name', width: 90, render: (v: string | null) => v ?? '-' },
          { title: '倍率', dataIndex: 'ratio', width: 80 },
          { title: '说明', dataIndex: 'description', render: (v: string | null) => v ?? '-' },
          {
            title: '基准', dataIndex: 'is_baseline', width: 110,
            render: (_: boolean, m: ModelRow) => (m.is_baseline
              ? <Tag color="gold">基准</Tag>
              : <Button size="small" onClick={() => setBaseline(m)}>设为基准</Button>),
          },
          {
            title: '启用', dataIndex: 'enabled', width: 80,
            render: (_: boolean, m: ModelRow) => (
              <Switch size="small" checked={m.enabled}
                disabled={m.is_baseline}
                onChange={(v) => toggleEnabled(m, v)} />
            ),
          },
          {
            title: '更新时间', dataIndex: 'updated_at', width: 170,
            render: (v: string) => new Date(v).toLocaleString('zh-CN'),
          },
          {
            title: '操作', width: 120,
            render: (_: unknown, m: ModelRow) => (
              <Space>
                <Button size="small" onClick={() => openEdit(m)}>编辑</Button>
                <Popconfirm title={`确认删除 ${m.id}?`} onConfirm={() => removeModel(m)}
                  disabled={m.is_baseline}>
                  <Button size="small" danger disabled={m.is_baseline}>删除</Button>
                </Popconfirm>
              </Space>
            ),
          },
        ]}
      />

      <Modal
        open={editing !== null}
        title={editing === 'create' ? '新增模型' : `编辑 ${form.id}`}
        onCancel={() => setEditing(null)}
        onOk={saveEdit}
        okButtonProps={{ disabled: !canSave }}
        confirmLoading={busy}
        okText="保存"
      >
        <Space direction="vertical" style={{ width: '100%' }} size="middle">
          <div>
            模型 ID(上游 model 名,保存后不可改):
            <Input value={form.id} disabled={editing === 'edit'}
              onChange={(e) => setForm({ ...form, id: e.target.value })}
              placeholder="例如 deepseek-v4-pro" />
          </div>
          <div>
            显示名:
            <Input value={form.display_name}
              onChange={(e) => setForm({ ...form, display_name: e.target.value })}
              placeholder="例如 DeepSeek V4 Pro" />
          </div>
          <div>
            简称(App 内倍率文案用):
            <Input value={form.short_name} style={{ width: 200 }}
              onChange={(e) => setForm({ ...form, short_name: e.target.value })}
              placeholder="例如 Pro" />
          </div>
          <div>
            消耗倍率(相对基准模型):
            <InputNumber min={0.1} step={0.5} value={form.ratio}
              onChange={(v) => setForm({ ...form, ratio: v || 1 })} style={{ width: 140 }} />
          </div>
          <div>
            说明:
            <Input.TextArea value={form.description} rows={2} maxLength={200}
              onChange={(e) => setForm({ ...form, description: e.target.value })}
              placeholder="例如 增强档 · 更强的长上下文理解" />
          </div>
          <Space size="large">
            <span>
              启用:{' '}
              <Switch checked={form.enabled}
                onChange={(v) => setForm({ ...form, enabled: v })} />
            </span>
            <span>
              设为基准:{' '}
              <Switch checked={form.is_baseline}
                onChange={(v) => setForm({ ...form, is_baseline: v })} />
            </span>
          </Space>
          {form.is_baseline && (
            <Typography.Text type="warning">
              勾选后该模型倍率视为 1,原基准模型的基准标记会被移除(其倍率数值不变,需手动调整)。
            </Typography.Text>
          )}
        </Space>
      </Modal>

      <Modal
        open={importOpen}
        title="JSON 导入模型目录"
        onCancel={() => setImportOpen(false)}
        onOk={runImport}
        okButtonProps={{ disabled: busy || importText.trim().length === 0 }}
        confirmLoading={busy}
        okText="导入"
        width={640}
      >
        <Space direction="vertical" style={{ width: '100%' }} size="middle">
          <Typography.Paragraph type="secondary" style={{ marginBottom: 0 }}>
            粘贴与 LLM_MODELS_CONFIG 环境变量相同格式的 JSON(baseline 必须命中 models 中的 id)。
          </Typography.Paragraph>
          <Radio.Group value={importMode} onChange={(e) => setImportMode(e.target.value)}>
            <Radio value="merge">合并(更新同名,保留其他)</Radio>
            <Radio value="replace">替换全部(删除目录中不在 JSON 内的模型)</Radio>
          </Radio.Group>
          <Input.TextArea
            value={importText}
            onChange={(e) => setImportText(e.target.value)}
            rows={10}
            placeholder={'{\n  "baseline": "deepseek-v4-flash",\n  "models": [\n    { "id": "deepseek-v4-flash", "display_name": "DeepSeek V4 Flash", "short_name": "Flash", "ratio": 1 }\n  ]\n}'}
          />
        </Space>
      </Modal>
    </Card>
  );
}
