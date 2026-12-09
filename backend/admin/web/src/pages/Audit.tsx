import { useCallback, useEffect, useState } from 'react';
import { Alert, Button, Card, Space, Table, Typography } from 'antd';
import { api } from '../api/client';

interface AuditRow { id: number; admin_username: string; action: string; target_type: string | null; target_id: string | null; detail: Record<string, unknown> | null; ip: string | null; created_at: string }
interface ListResp { items: AuditRow[]; has_more: boolean }

const PAGE_SIZE = 20;

export default function Audit() {
  const [items, setItems] = useState<AuditRow[]>([]);
  const [page, setPage] = useState(1);
  const [hasMore, setHasMore] = useState(false);
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState('');

  const load = useCallback(async (p: number) => {
    setLoading(true); setErr('');
    try {
      const r = await api<ListResp>(`/audit?page=${p}&page_size=${PAGE_SIZE}`);
      setItems(r.items); setHasMore(r.has_more); setPage(p);
    } catch (e) { setErr((e as Error).message); } finally { setLoading(false); }
  }, []);

  useEffect(() => { load(1); }, [load]);

  return (
    <Card title="操作审计">
      {err && <Alert type="error" message={err} showIcon style={{ marginBottom: 16 }} />}
      <Table<AuditRow> rowKey="id" loading={loading} dataSource={items} size="small" pagination={false}
        columns={[
          { title: '时间', dataIndex: 'created_at', width: 170, render: (v: string) => new Date(v).toLocaleString('zh-CN') },
          { title: '操作人', dataIndex: 'admin_username', width: 100 },
          { title: '动作', dataIndex: 'action', width: 150 },
          { title: '对象', width: 220, render: (_: unknown, r: AuditRow) => (r.target_id ? `${r.target_type ?? ''}:${r.target_id}` : '-') },
          { title: '详情', render: (_: unknown, r: AuditRow) => (r.detail ? <Typography.Text code style={{ fontSize: 12 }}>{JSON.stringify(r.detail)}</Typography.Text> : '-') },
          { title: 'IP', dataIndex: 'ip', width: 140, render: (v: string | null) => v ?? '-' },
        ]} />
      <Space style={{ marginTop: 16 }}>
        <Button disabled={page <= 1 || loading} onClick={() => load(page - 1)}>上一页</Button>
        <Button disabled={!hasMore || loading} onClick={() => load(page + 1)}>下一页</Button>
        <Typography.Text type="secondary">第 {page} 页</Typography.Text>
      </Space>
    </Card>
  );
}
