import { HashRouter, Navigate, Route, Routes } from 'react-router-dom';
import { Button, Layout, Menu } from 'antd';
import { Link, useLocation } from 'react-router-dom';
import 'antd/dist/reset.css';
import { SessionProvider, useSession } from './auth';
import Login from './pages/Login';
import Overview from './pages/Overview';
import Devices from './pages/Devices';
import DeviceDetail from './pages/DeviceDetail';
import Feedback from './pages/Feedback';
import Audit from './pages/Audit';
import Models from './pages/Models';
import Scripts from './pages/Scripts';

const { Sider, Content } = Layout;
const { Header } = Layout;

const NAV = [
  { key: '/overview', label: <Link to="/overview">总览</Link> },
  { key: '/devices', label: <Link to="/devices">设备</Link> },
  { key: '/feedback', label: <Link to="/feedback">反馈</Link> },
  { key: '/scripts', label: <Link to="/scripts">脚本</Link> },
  { key: '/models', label: <Link to="/models">模型</Link> },
  { key: '/audit', label: <Link to="/audit">审计</Link> },
];

function Shell({ children }: { children: React.ReactNode }) {
  const { pathname } = useLocation();
  const { logout } = useSession();
  return (
    <Layout style={{ minHeight: '100vh' }}>
      <Sider>
        <div style={{ color: '#fff', padding: 16, fontWeight: 600 }}>控制台</div>
        <Menu theme="dark" mode="inline" selectedKeys={[pathname]} items={NAV} />
      </Sider>
      <Layout>
        <Header style={{ background: '#fff', display: 'flex', justifyContent: 'flex-end', alignItems: 'center', padding: '0 24px' }}>
          <Button onClick={logout}>退出登录</Button>
        </Header>
        <Content style={{ padding: 24 }}>{children}</Content>
      </Layout>
    </Layout>
  );
}

function RequireAuth({ children }: { children: React.ReactNode }) {
  const { authed } = useSession();
  return authed ? <Shell>{children}</Shell> : <Navigate to="/login" replace />;
}

export default function App() {
  return (
    <SessionProvider>
      <HashRouter>
        <Routes>
          <Route path="/login" element={<Login />} />
          <Route path="/overview" element={<RequireAuth><Overview /></RequireAuth>} />
          <Route path="/devices" element={<RequireAuth><Devices /></RequireAuth>} />
          <Route path="/devices/:androidId" element={<RequireAuth><DeviceDetail /></RequireAuth>} />
          <Route path="/feedback" element={<RequireAuth><Feedback /></RequireAuth>} />
          <Route path="/scripts" element={<RequireAuth><Scripts /></RequireAuth>} />
          <Route path="/models" element={<RequireAuth><Models /></RequireAuth>} />
          <Route path="/audit" element={<RequireAuth><Audit /></RequireAuth>} />
          <Route path="*" element={<Navigate to="/overview" replace />} />
        </Routes>
      </HashRouter>
    </SessionProvider>
  );
}
