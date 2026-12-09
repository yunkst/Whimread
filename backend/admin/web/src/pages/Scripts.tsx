import { useCallback, useEffect, useState } from 'react';
import { Alert, Button, Card, Checkbox, Drawer, Input, message, Modal, Space, Table, Tabs, Tag, Typography } from 'antd';
import { api } from '../api/client';

interface ScriptRow {
  remote_id: string;
  domain: string;
  display_name: string;
  version: number;
  sha256: string;
  sample_url: string;
  has_bookshelf_js: boolean;
  approved_at: string | null;
  download_count: number;
  author_display_id: string;
  status: 'pending_review' | 'approved' | 'rejected' | 'disabled';
  chapter_list_js: string;
  chapter_content_js: string;
  bookshelf_js: string;
  chapter_list_ocr: boolean;
  chapter_content_ocr: boolean;
  preferred_mode: number;
  url_pattern: string;
  rejection_reason: string | null;
  created_at: string;
  reviewer_id: string | null;
  author_device_id: string;
}

interface ListResp { scripts: ScriptRow[]; limit: number; offset: number; count: number }

const STATUS_LABEL: Record<ScriptRow['status'], string> = {
  pending_review: '待审核',
  approved: '已通过',
  rejected: '已拒绝',
  disabled: '已禁用',
};

const STATUS_COLOR: Record<ScriptRow['status'], string> = {
  pending_review: 'gold',
  approved: 'green',
  rejected: 'red',
  disabled: 'default',
};

function CodeBlock({ title, code }: { title: string; code: string }) {
  if (!code) {
    return <Typography.Text type="secondary">{title}:（空）</Typography.Text>;
  }
  return (
    <div style={{ marginBottom: 12 }}>
      <Typography.Text strong>{title}</Typography.Text>
      <pre style={{
        background: '#f6f6f6', padding: 8, borderRadius: 4,
        maxHeight: 240, overflow: 'auto', fontSize: 12, fontFamily: 'monospace',
      }}>{code}</pre>
    </div>
  );
}

function ScriptPreviewDrawer({
  script, onClose, onReviewed,
}: {
  script: ScriptRow | null;
  onClose: () => void;
  onReviewed: () => void;
}) {
  const [safetyChecked, setSafetyChecked] = useState(false);
  const [busy, setBusy] = useState(false);

  useEffect(() => { setSafetyChecked(false); }, [script?.remote_id]);

  if (!script) return null;

  const review = async (action: 'approve' | 'reject' | 'disable', rejectionReason?: string) => {
    setBusy(true);
    try {
      await api(`/scripts/${script.remote_id}/review`, {
        method: 'POST',
        body: JSON.stringify({ action, rejection_reason: rejectionReason }),
      });
      message.success(action === 'approve' ? '已通过' : action === 'reject' ? '已拒绝' : '已禁用');
      onClose();
      onReviewed();
    } catch (e) {
      message.error((e as Error).message);
    } finally {
      setBusy(false);
    }
  };

  const reject = () => {
    let reason = '';
    Modal.confirm({
      title: '拒绝该脚本',
      content: (
        <Input.TextArea
          placeholder="拒绝原因（可选）"
          onChange={(e) => { reason = e.target.value; }}
        />
      ),
      onOk: () => review('reject', reason || undefined),
    });
  };

  return (
    <Drawer title={`脚本审核：${script.domain} v${script.version}`} open onClose={onClose} width={720}>
      <Space direction="vertical" style={{ width: '100%' }} size="small">
        <Space wrap>
          <Tag color={STATUS_COLOR[script.status]}>{STATUS_LABEL[script.status]}</Tag>
          {script.has_bookshelf_js && <Tag color="blue">含书架脚本</Tag>}
          {script.chapter_list_ocr && <Tag color="purple">目录 OCR</Tag>}
          {script.chapter_content_ocr && <Tag color="purple">正文 OCR</Tag>}
          {script.preferred_mode === 1 && <Tag>桌面模式</Tag>}
          {script.preferred_mode === 2 && <Tag>手机模式</Tag>}
        </Space>
        <Typography.Text type="secondary">
          提交设备：{script.author_device_id}（展示名 {script.author_display_id}）
          · 提交时间 {new Date(script.created_at).toLocaleString('zh-CN')}
          · 下载 {script.download_count} 次
        </Typography.Text>
        <Typography.Text code copyable style={{ fontSize: 12 }}>
          sha256: {script.sha256}
        </Typography.Text>
        {script.sample_url && <Typography.Text>样本 URL：{script.sample_url}</Typography.Text>}
        {script.rejection_reason && (
          <Alert type="warning" message={`拒绝原因：${script.rejection_reason}`} />
        )}

        <CodeBlock title="目录提取脚本 (chapter_list_js)" code={script.chapter_list_js} />
        <CodeBlock title="内容提取脚本 (chapter_content_js)" code={script.chapter_content_js} />
        <CodeBlock title="书架提取脚本 (bookshelf_js)" code={script.bookshelf_js} />

        <Checkbox
          checked={safetyChecked}
          onChange={(e) => setSafetyChecked(e.target.checked)}
          data-testid="safety-check"
        >
          我已审查脚本安全性（无恶意代码 / 无数据外传 / 选择器合理）
        </Checkbox>

        <Space>
          {script.status === 'pending_review' && (
            <>
              <Button type="primary" disabled={!safetyChecked || busy} onClick={() => review('approve')}>
                通过
              </Button>
              <Button danger disabled={busy} onClick={reject}>
                拒绝
              </Button>
            </>
          )}
          {script.status === 'approved' && (
            <Button danger disabled={busy} onClick={() => review('disable')}>
              紧急下架
            </Button>
          )}
          {script.status === 'rejected' && (
            <Button type="primary" disabled={!safetyChecked || busy} onClick={() => review('approve')}>
              重新通过
            </Button>
          )}
          {script.status === 'disabled' && (
            <Button type="primary" disabled={!safetyChecked || busy} onClick={() => review('approve')}>
              重新启用
            </Button>
          )}
        </Space>
      </Space>
    </Drawer>
  );
}

const STATUS_TABS: Array<{ key: string; label: string }> = [
  { key: 'pending_review', label: '待审核' },
  { key: 'approved', label: '已通过' },
  { key: 'rejected', label: '已拒绝' },
  { key: 'disabled', label: '已禁用' },
];

export default function Scripts() {
  const [status, setStatus] = useState('pending_review');
  const [items, setItems] = useState<ScriptRow[]>([]);
  const [loading, setLoading] = useState(false);
  const [err, setErr] = useState('');
  const [selected, setSelected] = useState<ScriptRow | null>(null);

  const load = useCallback(async (s: string) => {
    setLoading(true); setErr('');
    try {
      const q = s === 'all' ? '' : `status=${s}`;
      const r = await api<ListResp>(`/scripts?${q}`);
      setItems(r.scripts);
    } catch (e) { setErr((e as Error).message); } finally { setLoading(false); }
  }, []);

  useEffect(() => { load(status); }, [status, load]);

  return (
    <Card title="脚本仓库审核">
      {err && <Alert type="error" message={err} showIcon style={{ marginBottom: 16 }} />}
      <Tabs
        activeKey={status}
        onChange={(k) => setStatus(k)}
        items={STATUS_TABS.map((t) => ({ key: t.key, label: t.label }))}
      />
      <Table<ScriptRow>
        rowKey="remote_id"
        loading={loading}
        dataSource={items}
        size="small"
        pagination={false}
        onRow={(r) => ({ onClick: () => setSelected(r), style: { cursor: 'pointer' } })}
        columns={[
          { title: '域名', dataIndex: 'domain', width: 200 },
          { title: '显示名', dataIndex: 'display_name', width: 140, render: (v: string) => v || '-' },
          { title: '版本', dataIndex: 'version', width: 60 },
          {
            title: '状态', dataIndex: 'status', width: 90,
            render: (v: ScriptRow['status']) => <Tag color={STATUS_COLOR[v]}>{STATUS_LABEL[v]}</Tag>,
          },
          {
            title: '提交时间', dataIndex: 'created_at', width: 170,
            render: (v: string) => new Date(v).toLocaleString('zh-CN'),
          },
          { title: '提交设备', dataIndex: 'author_device_id', width: 130 },
          {
            title: '指纹', dataIndex: 'sha256', width: 120,
            render: (v: string) => <Typography.Text code style={{ fontSize: 11 }}>{v.slice(0, 12)}…</Typography.Text>,
          },
          { title: '下载', dataIndex: 'download_count', width: 60 },
        ]}
      />
      <ScriptPreviewDrawer
        script={selected}
        onClose={() => setSelected(null)}
        onReviewed={() => load(status)}
      />
    </Card>
  );
}
