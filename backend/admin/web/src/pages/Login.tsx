import { useState } from 'react';
import { Alert, Button, Card, Form, Input, Modal, Space, Typography } from 'antd';
import QRCode from 'qrcode';
import { api } from '../api/client';
import { useSession } from '../auth';

type Creds = { access_token: string; refresh_token: string };

interface LoginResp { next: 'change_password' | 'totp_setup' | 'totp'; change_token?: string; login_token?: string }
interface SetupResp { secret_base32: string; otpauth_url: string; backup_codes: string[] }

export default function Login() {
  const { loginSuccess } = useSession();
  const [stage, setStage] = useState<'password' | 'change' | 'bind' | 'totp'>('password');
  const [changeToken, setChangeToken] = useState('');
  const [loginToken, setLoginToken] = useState('');
  const [setup, setSetup] = useState<SetupResp | null>(null);
  const [qr, setQr] = useState('');
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);

  const finish = (data: Creds) => { loginSuccess(data); window.location.hash = '#/overview'; };

  const call = async <T,>(fn: () => Promise<T>): Promise<T | null> => {
    setBusy(true); setErr('');
    try { return await fn(); } catch (e) { setErr((e as Error).message); return null; } finally { setBusy(false); }
  };

  const onPassword = async (v: { username: string; password: string }) => {
    const r = await call(() => api<LoginResp>('/auth/login', { method: 'POST', body: JSON.stringify(v) }));
    if (!r) return;
    if (r.next === 'change_password') { setChangeToken(r.change_token!); setStage('change'); }
    else await enterSetupOrTotp(r);
  };

  const enterSetupOrTotp = async (r: LoginResp) => {
    if (r.next === 'totp_setup') {
      const s = await call(() => api<SetupResp>('/auth/totp/setup', { method: 'POST', body: JSON.stringify({ login_token: r.login_token }) }));
      if (!s) return;
      setSetup(s); setQr(await QRCode.toDataURL(s.otpauth_url, { margin: 1 }));
      setLoginToken(r.login_token!); setStage('bind');
    } else { setLoginToken(r.login_token!); setStage('totp'); }
  };

  const onChangePassword = async (v: { new_password: string }) => {
    const r = await call(() => api<LoginResp>('/auth/change-password', {
      method: 'POST', body: JSON.stringify({ change_token: changeToken, new_password: v.new_password }),
    }));
    if (r) await enterSetupOrTotp(r);
  };

  const onBind = async (v: { code: string }) => {
    const r = await call(() => api<Creds>('/auth/totp/verify-setup', {
      method: 'POST', body: JSON.stringify({ login_token: loginToken, code: v.code.trim() }),
    }));
    if (r) finish(r);
  };

  const onTotp = async (v: { code: string }) => {
    const r = await call(() => api<Creds>('/auth/totp', {
      method: 'POST', body: JSON.stringify({ login_token: loginToken, code: v.code.trim() }),
    }));
    if (r) finish(r);
  };

  return (
    <div style={{ display: 'flex', justifyContent: 'center', paddingTop: 80 }}>
      <Card title="控制台" style={{ width: 420 }}>
        {err && <Alert type="error" message={err} style={{ marginBottom: 16 }} showIcon />}
        {stage === 'password' && (
          <Form layout="vertical" onFinish={onPassword} disabled={busy}>
            <Form.Item name="username" label="用户名" rules={[{ required: true }]}><Input autoComplete="username" /></Form.Item>
            <Form.Item name="password" label="密码" rules={[{ required: true }]}><Input.Password autoComplete="current-password" /></Form.Item>
            <Button type="primary" htmlType="submit" block loading={busy}>登录</Button>
          </Form>
        )}
        {stage === 'change' && (
          <Form layout="vertical" onFinish={onChangePassword} disabled={busy}>
            <Alert type="warning" message="首次登录,请设置新密码(≥12 位,含大小写与数字)" style={{ marginBottom: 16 }} showIcon />
            <Form.Item name="new_password" label="新密码" rules={[{ required: true, min: 12 }]}><Input.Password /></Form.Item>
            <Form.Item name="confirm" label="确认新密码" dependencies={['new_password']} rules={[
              { required: true }, ({ getFieldValue }) => ({
                validator: (_, v) => v === getFieldValue('new_password') ? Promise.resolve() : Promise.reject(new Error('两次输入不一致')),
              }),
            ]}><Input.Password /></Form.Item>
            <Button type="primary" htmlType="submit" block loading={busy}>保存并继续</Button>
          </Form>
        )}
        {stage === 'bind' && setup && (
          <Space direction="vertical" style={{ width: '100%' }} size="middle">
            <Typography.Text>用验证器 App(Google Authenticator 等)扫码,或手动输入密钥:</Typography.Text>
            <img src={qr} alt="TOTP 二维码" style={{ width: 200, display: 'block', margin: '0 auto' }} />
            <Typography.Text code copyable>{setup.secret_base32}</Typography.Text>
            <Form layout="vertical" onFinish={onBind} disabled={busy}>
              <Form.Item name="code" label="输入 6 位验证码确认" rules={[{ required: true }]}><Input maxLength={6} inputMode="numeric" /></Form.Item>
              <Button type="primary" htmlType="submit" block loading={busy}>确认绑定</Button>
            </Form>
            <Button block onClick={() => Modal.info({
              title: '备用恢复码(仅显示一次,请立即保存)',
              width: 520,
              content: <Typography.Paragraph style={{ whiteSpace: 'pre-wrap' }}>{setup.backup_codes.join('\n')}</Typography.Paragraph>,
            })}>查看 10 个备用恢复码</Button>
          </Space>
        )}
        {stage === 'totp' && (
          <Form layout="vertical" onFinish={onTotp} disabled={busy}>
            <Form.Item name="code" label="验证码(6 位 TOTP 或 8 位备用码)" rules={[{ required: true }]}>
              <Input maxLength={8} inputMode="numeric" autoFocus />
            </Form.Item>
            <Button type="primary" htmlType="submit" block loading={busy}>验证</Button>
          </Form>
        )}
      </Card>
    </div>
  );
}
