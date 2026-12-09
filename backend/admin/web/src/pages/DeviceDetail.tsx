import { useCallback, useEffect, useState } from 'react';
import { Alert, Button, Card, Descriptions, Input, InputNumber, Modal, Space, Table, Tag, Typography, message } from 'antd';
import { Link, useParams } from 'react-router-dom';
import { ApiError, api } from '../api/client';

interface Device { android_id: string; quota_balance: number; status: string; created_at: string; last_seen_at: string | null; updated_at: string; attestation_verified: boolean; attestation_cert_present: boolean }
interface QuotaChange { id: number; change_amount: number; reason: string; balance_after: number; metadata: { github_login?: string } | null; created_at: string }
interface Detail { device: Device; quota_changes: QuotaChange[]; active_jwts: number }

const REASON_TEXT: Record<string, string> = {
  register_bonus: '注册奖励', llm_call: 'LLM 消耗', manual_grant: '人工加额',
  manual_reset: '人工重置', admin_revoke: '管理员扣减', star_redeem: 'Star 兑换',
};

export default function DeviceDetail() {
  const { androidId = '' } = useParams();
  const [detail, setDetail] = useState<Detail | null>(null);
  const [err, setErr] = useState('');
  const [modal, setModal] = useState<null | 'grant' | 'reset' | 'ban' | 'unban' | 'revoke'>(null);
  const [note, setNote] = useState('');
  const [amount, setAmount] = useState(50);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    try {
      setDetail(await api<Detail>(`/devices/${encodeURIComponent(androidId)}`));
      setErr('');
    } catch (e) { setErr((e as Error).message); }
  }, [androidId]);

  useEffect(() => { load(); }, [load]);

  const runAction = async () => {
    if (!detail) return;
    const d = detail.device;
    const paths: Record<string, string> = {
      grant: `/devices/${encodeURIComponent(d.android_id)}/quota`,
      reset: `/devices/${encodeURIComponent(d.android_id)}/quota`,
      ban: `/devices/${encodeURIComponent(d.android_id)}/status`,
      unban: `/devices/${encodeURIComponent(d.android_id)}/status`,
      revoke: `/devices/${encodeURIComponent(d.android_id)}/revoke-tokens`,
    };
    const bodies: Record<string, object> = {
      grant: { action: 'grant', amount, note: note.trim() || undefined, expected_updated_at: d.updated_at },
      reset: { action: 'reset', note: note.trim(), expected_updated_at: d.updated_at },
      ban: { status: 'banned', note: note.trim(), expected_updated_at: d.updated_at },
      unban: { status: 'active', note: note.trim(), expected_updated_at: d.updated_at },
      revoke: { note: note.trim() },
    };
    setBusy(true);
    try {
      await api(paths[modal!], { method: 'POST', body: JSON.stringify(bodies[modal!]) });
      message.success('操作成功');
      setModal(null); setNote('');
      await load();
    } catch (e) {
      if (e instanceof ApiError && e.code === 'CONCURRENT_MODIFY') {
        message.warning('设备数据已被其他操作修改,已为你刷新,请重试');
        await load();
      } else {
        message.error((e as Error).message);
      }
    } finally { setBusy(false); }
  };

  if (err) return <Alert type="error" message={err} showIcon />;
  if (!detail) return null;
  const d = detail.device;
  const needsNote = modal === 'reset' || modal === 'ban' || modal === 'unban' || modal === 'revoke';
  const canSubmit = !busy && (!needsNote || note.trim().length > 0);

  return (
    <div>
      <Link to="/devices">← 返回设备列表</Link>
      <Card title={<span>设备 <code>{d.android_id}</code></span>} style={{ marginTop: 8 }}
        extra={
          <Space>
            <Button onClick={() => { setAmount(50); setModal('grant'); }}>加额度</Button>
            <Button danger onClick={() => setModal('reset')}>重置额度</Button>
            {d.status === 'banned'
              ? <Button onClick={() => setModal('unban')}>解封</Button>
              : <Button danger onClick={() => setModal('ban')}>封禁</Button>}
            <Button danger onClick={() => setModal('revoke')}>踢下线({detail.active_jwts} 个活跃令牌)</Button>
          </Space>
        }>
        <Descriptions size="small" column={3} bordered>
          <Descriptions.Item label="额度">{d.quota_balance}</Descriptions.Item>
          <Descriptions.Item label="状态">
            <Tag color={d.status === 'banned' ? 'red' : 'green'}>{d.status === 'banned' ? '已封禁' : '正常'}</Tag>
          </Descriptions.Item>
          <Descriptions.Item label="Attestation">
            {d.attestation_verified
              ? <Tag color="green">TEE 通过</Tag>
              : d.attestation_cert_present
                ? <Tag color="red">未通过(已提交证书)</Tag>
                : <Tag>未提交</Tag>}
          </Descriptions.Item>
          <Descriptions.Item label="注册时间">{new Date(d.created_at).toLocaleString('zh-CN')}</Descriptions.Item>
          <Descriptions.Item label="最近活跃">{d.last_seen_at ? new Date(d.last_seen_at).toLocaleString('zh-CN') : '-'}</Descriptions.Item>
          <Descriptions.Item label="更新时间">{new Date(d.updated_at).toLocaleString('zh-CN')}</Descriptions.Item>
        </Descriptions>
      </Card>

      <Card title="额度流水(最近 50 条)" style={{ marginTop: 16 }}>
        <Table<QuotaChange> rowKey="id" dataSource={detail.quota_changes} pagination={false} size="small"
          columns={[
            { title: '时间', dataIndex: 'created_at', width: 180, render: (v: string) => new Date(v).toLocaleString('zh-CN') },
            { title: '变动', dataIndex: 'change_amount', width: 90,
              render: (v: number) => <Typography.Text type={v >= 0 ? 'success' : 'danger'}>{v >= 0 ? `+${v}` : v}</Typography.Text> },
            { title: '变动后余额', dataIndex: 'balance_after', width: 110 },
            { title: '原因', dataIndex: 'reason', width: 120, render: (v: string) => REASON_TEXT[v] ?? v },
            { title: '备注', render: (_: unknown, r: QuotaChange) => (r.metadata?.github_login ? `GitHub: ${r.metadata.github_login}` : '-') },
          ]} />
      </Card>

      <Modal
        open={modal !== null}
        title={({ grant: '加额度', reset: '重置额度(余额清零)', ban: '封禁设备', unban: '解封设备', revoke: '踢下线(撤销全部设备 JWT)' } as Record<string, string>)[modal || ''] }
        onCancel={() => { setModal(null); setNote(''); }}
        onOk={runAction}
        okButtonProps={{ disabled: !canSubmit, danger: modal === 'reset' || modal === 'ban' || modal === 'revoke' }}
        confirmLoading={busy}
        okText="确认执行"
      >
        <Space direction="vertical" style={{ width: '100%' }} size="middle">
          {(modal === 'grant' || modal === 'reset') && (
            <div>当前余额:{d.quota_balance}{modal === 'reset' && ' → 重置为 0'}</div>
          )}
          {modal === 'grant' && (
            <InputNumber min={1} max={1000000} value={amount} onChange={(v) => setAmount(v || 1)} style={{ width: 160 }} addonAfter="额度" />
          )}
          <div>
            操作说明 {needsNote && <Typography.Text type="danger">(必填,进审计)</Typography.Text>}:
            <Input.TextArea value={note} onChange={(e) => setNote(e.target.value)} rows={2} maxLength={200} placeholder="例如:用户反馈无法注册,补偿额度 / 恶意刷量封禁" />
          </div>
        </Space>
      </Modal>
    </div>
  );
}
