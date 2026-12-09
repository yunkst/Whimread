import { useEffect, useState } from 'react';
import { Alert, Card, Col, Row, Statistic, Spin } from 'antd';
import { api } from '../api/client';

interface Overview {
  devices_total: number; devices_banned: number; devices_today: number;
  granted_7d: number; consumed_7d: number; llm_calls_7d: number; feedback_open: number;
}

export default function Overview() {
  const [data, setData] = useState<Overview | null>(null);
  const [err, setErr] = useState('');

  useEffect(() => {
    api<Overview>('/overview').then(setData).catch((e) => setErr((e as Error).message));
  }, []);

  if (err) return <Alert type="error" message={err} showIcon />;
  if (!data) return <Spin style={{ display: 'block', margin: '80px auto' }} />;

  return (
    <div>
      <Row gutter={[16, 16]}>
        <Col span={6}><Card><Statistic title="设备总数" value={data.devices_total} /></Card></Col>
        <Col span={6}><Card><Statistic title="今日新增设备" value={data.devices_today} /></Card></Col>
        <Col span={6}><Card><Statistic title="封禁中" value={data.devices_banned} valueStyle={data.devices_banned > 0 ? { color: '#cf1322' } : undefined} /></Card></Col>
        <Col span={6}><Card><Statistic title="待处理反馈" value={data.feedback_open} /></Card></Col>
      </Row>
      <Row gutter={[16, 16]} style={{ marginTop: 16 }}>
        <Col span={8}><Card><Statistic title="7 日发放额度" value={data.granted_7d} /></Card></Col>
        <Col span={8}><Card><Statistic title="7 日消耗额度" value={data.consumed_7d} /></Card></Col>
        <Col span={8}><Card><Statistic title="7 日 LLM 调用" value={data.llm_calls_7d} /></Card></Col>
      </Row>
    </div>
  );
}
