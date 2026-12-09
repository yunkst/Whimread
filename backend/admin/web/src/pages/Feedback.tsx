import { useCallback, useEffect, useState } from 'react';
import { Alert, Card, Drawer, Descriptions, Segmented, Space, Table, Tag, Typography } from 'antd';
import { api } from '../api/client';

interface FeedbackRow { id: number; device_id: string; kind: string; category: string | null; title: string; app_version: string | null; log_count: number; status: string; created_at: string }
interface LogRow { seq: number; ts: string; level: string; category: string | null; message: string; stack_trace: string | null }
interface ListResp { items: FeedbackRow[]; total: number }
interface DetailResp { report: FeedbackRow & { description: string; steps: string | null; contact: string | null; device_model: string | null; platform: string | null }; logs: LogRow[] }

const LEVEL_COLOR: Record<string, string> = { error: 'red', warning: 'orange', info: 'blue', debug: 'default' };
const STATUS_TEXT: Record<string, string> = { open: '待处理', triaged: '已分诊', closed: '已关闭' };
const STATUS_COLOR: Record<string, string> = { open: 'gold', triaged: 'blue', closed: 'default' };
const STATUS_OPTIONS = [
  { value: 'open', label: '待处理' },
  { value: 'triaged', label: '已分诊' },
  { value: 'closed', label: '已关闭' },
];

export default function Feedback() {
  const [items, setItems] = useState<FeedbackRow[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [status, setStatus] = useState('open');
  const [detail, setDetail] = useState<DetailResp | null>(null);
  const [saving, setSaving] = useState(false);
  const [err, setErr] = useState('');
  const [loading, setLoading] = useState(false);

  const load = useCallback(async () => {
    setLoading(true); setErr('');
    try {
      const qs = new URLSearchParams({ page: String(page), page_size: '20' });
      if (status) qs.set('status', status);
      const r = await api<ListResp>(`/feedback?${qs.toString()}`);
      setItems(r.items); setTotal(r.total);
    } catch (e) { setErr((e as Error).message); } finally { setLoading(false); }
  }, [page, status]);

  useEffect(() => { load(); }, [load]);

  const openDetail = async (id: number) => {
    try { setDetail(await api<DetailResp>(`/feedback/${id}`)); } catch (e) { setErr((e as Error).message); }
  };

  const changeStatus = async (id: number, next: string) => {
    setSaving(true); setErr('');
    try {
      await api(`/feedback/${id}/status`, { method: 'POST', body: JSON.stringify({ status: next }) });
      setDetail((d) => (d && d.report.id === id ? { ...d, report: { ...d.report, status: next } } : d));
      await load();
    } catch (e) { setErr((e as Error).message); } finally { setSaving(false); }
  };

  return (
    <Card title="反馈工单" extra={
      <Segmented value={status} onChange={(v) => { setPage(1); setStatus(v as string); }}
        options={[{ value: 'open', label: '待处理' }, { value: 'triaged', label: '已分诊' },
                  { value: 'closed', label: '已关闭' }, { value: '', label: '全部' }]} />
    }>
      {err && <Alert type="error" message={err} showIcon style={{ marginBottom: 16 }} />}
      <Table<FeedbackRow> rowKey="id" loading={loading} dataSource={items} size="small"
        pagination={{ current: page, pageSize: 20, total, onChange: setPage }}
        onRow={(r) => ({ onClick: () => openDetail(r.id), style: { cursor: 'pointer' } })}
        columns={[
          { title: 'ID', dataIndex: 'id', width: 70 },
          { title: '标题', dataIndex: 'title' },
          { title: '类型', dataIndex: 'kind', width: 110, render: (v: string) => (v === 'native_crash' ? <Tag color="volcano">原生崩溃</Tag> : '用户反馈') },
          { title: '状态', dataIndex: 'status', width: 90, render: (v: string) => <Tag color={STATUS_COLOR[v] ?? 'default'}>{STATUS_TEXT[v] ?? v}</Tag> },
          { title: 'App 版本', dataIndex: 'app_version', width: 120, render: (v: string | null) => v ?? '-' },
          { title: '日志条数', dataIndex: 'log_count', width: 90 },
          { title: '时间', dataIndex: 'created_at', width: 170, render: (v: string) => new Date(v).toLocaleString('zh-CN') },
        ]} />
      <Drawer open={!!detail} onClose={() => setDetail(null)} width={720} title={detail?.report.title}>
        {detail && (
          <>
            <Space style={{ marginBottom: 16 }}>
              <Typography.Text type="secondary">处理状态:</Typography.Text>
              <Segmented value={detail.report.status} disabled={saving}
                onChange={(v) => changeStatus(detail.report.id, v as string)}
                options={STATUS_OPTIONS} />
              {saving && <Typography.Text type="secondary">保存中…</Typography.Text>}
            </Space>
            <Descriptions size="small" column={2} bordered>
              <Descriptions.Item label="设备" span={2}><code>{detail.report.device_id}</code></Descriptions.Item>
              <Descriptions.Item label="机型">{detail.report.device_model ?? '-'}</Descriptions.Item>
              <Descriptions.Item label="平台/版本">{detail.report.platform ?? '-'} / {detail.report.app_version ?? '-'}</Descriptions.Item>
              <Descriptions.Item label="联系方式" span={2}>{detail.report.contact ?? '未留'}</Descriptions.Item>
              <Descriptions.Item label="描述" span={2}><Typography.Paragraph style={{ whiteSpace: 'pre-wrap' }}>{detail.report.description}</Typography.Paragraph></Descriptions.Item>
              <Descriptions.Item label="复现步骤" span={2}><Typography.Paragraph style={{ whiteSpace: 'pre-wrap' }}>{detail.report.steps ?? '-'}</Typography.Paragraph></Descriptions.Item>
            </Descriptions>
            <Typography.Title level={5} style={{ marginTop: 16 }}>附带日志({detail.logs.length} 条)</Typography.Title>
            <Table<LogRow> rowKey="seq" dataSource={detail.logs} size="small" pagination={{ pageSize: 20 }}
              columns={[
                { title: '时间', dataIndex: 'ts', width: 110, render: (v: string) => new Date(v).toLocaleTimeString('zh-CN') },
                { title: '级别', dataIndex: 'level', width: 80, render: (v: string) => <Tag color={LEVEL_COLOR[v] ?? 'default'}>{v}</Tag> },
                { title: '分类', dataIndex: 'category', width: 120, render: (v: string | null) => v ?? '-' },
                { title: '内容', dataIndex: 'message', ellipsis: true },
              ]}
              expandable={{
                rowExpandable: (r) => !!r.stack_trace,
                expandedRowRender: (r) => <Typography.Paragraph code style={{ whiteSpace: 'pre-wrap' }}>{r.stack_trace}</Typography.Paragraph>,
              }} />
          </>
        )}
      </Drawer>
    </Card>
  );
}
