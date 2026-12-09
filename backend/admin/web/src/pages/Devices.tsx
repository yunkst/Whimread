import { useCallback, useEffect, useState } from 'react';
import { Alert, Card, Input, Select, Space, Table, Tag } from 'antd';
import { Link } from 'react-router-dom';
import { api } from '../api/client';

interface DeviceRow {
  android_id: string; quota_balance: number; total_consumed: number | null;
  status: string; last_seen_at: string | null; created_at: string;
  attestation_verified: boolean; attestation_cert_present: boolean;
}
interface ListResp { items: DeviceRow[]; total: number }

const STATUS_TAG: Record<string, { color: string; text: string }> = {
  active: { color: 'green', text: '正常' },
  banned: { color: 'red', text: '已封禁' },
};

// Attestation 三态:证书链锚定 Google 硬件根 + challenge 匹配 + TEE 级别(规格 §设备注册)
function AttestationTag({ verified, certPresent }: { verified: boolean; certPresent: boolean }) {
  if (verified) return <Tag color="green">已通过</Tag>;
  if (certPresent) return <Tag color="red">未通过</Tag>;
  return <Tag>未提交</Tag>;
}

export default function Devices() {
  const [items, setItems] = useState<DeviceRow[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(1);
  const [pageSize, setPageSize] = useState(20);
  const [query, setQuery] = useState('');
  const [status, setStatus] = useState('');
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState('');

  const load = useCallback(async () => {
    setLoading(true); setErr('');
    try {
      const qs = new URLSearchParams({ page: String(page), page_size: String(pageSize) });
      if (query) qs.set('query', query);
      if (status) qs.set('status', status);
      const r = await api<ListResp>(`/devices?${qs.toString()}`);
      setItems(r.items); setTotal(r.total);
    } catch (e) { setErr((e as Error).message); } finally { setLoading(false); }
  }, [page, pageSize, query, status]);

  useEffect(() => { load(); }, [load]);

  return (
    <Card title="设备管理">
      {err && <Alert type="error" message={err} showIcon style={{ marginBottom: 16 }} />}
      <Space style={{ marginBottom: 16 }}>
        <Input.Search
          placeholder="按 android_id 搜索" allowClear style={{ width: 280 }}
          onSearch={(v) => { setPage(1); setQuery(v.trim()); }}
        />
        <Select
          value={status || 'all'} style={{ width: 140 }}
          onChange={(v) => { setPage(1); setStatus(v === 'all' ? '' : v); }}
          options={[
            { value: 'all', label: '全部状态' },
            { value: 'active', label: '正常' },
            { value: 'banned', label: '已封禁' },
          ]}
        />
      </Space>
      <Table<DeviceRow>
        rowKey="android_id" loading={loading} dataSource={items}
        pagination={{ current: page, pageSize, total, showSizeChanger: true,
          onChange: (p, ps) => { setPage(p); setPageSize(ps); } }}
        columns={[
          { title: 'android_id', dataIndex: 'android_id',
            render: (v: string) => <Link to={`/devices/${encodeURIComponent(v)}`}><code>{v}</code></Link> },
          { title: '额度', dataIndex: 'quota_balance', width: 100 },
          { title: '累计消耗', dataIndex: 'total_consumed', width: 110,
            render: (v: number | null) => v ?? '-' },
          { title: '状态', dataIndex: 'status', width: 100,
            render: (v: string) => <Tag color={STATUS_TAG[v]?.color}>{STATUS_TAG[v]?.text ?? v}</Tag> },
          { title: 'Attestation', key: 'attestation', width: 120,
            render: (_: unknown, row: DeviceRow) => (
              <AttestationTag verified={row.attestation_verified} certPresent={row.attestation_cert_present} />
            ) },
          { title: '注册时间', dataIndex: 'created_at', width: 180,
            render: (v: string) => new Date(v).toLocaleString('zh-CN') },
          { title: '最近活跃', dataIndex: 'last_seen_at', width: 180,
            render: (v: string | null) => (v ? new Date(v).toLocaleString('zh-CN') : '-') },
        ]}
      />
    </Card>
  );
}
