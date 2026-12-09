/**
 * 网关批量切流:whimread.dazhi.site 的 SCF 路由 → 云托管(CBR)
 * 逐条 Describe→Modify,保留原 Enable/EnableAuth/EnablePathTransmission。
 */
const { execFileSync } = require('child_process');
const path = require('path');

const OPS = 'D:/myspace/whimread-admin/scripts/cloudbase-ops/tcbr-api.js';
const TMP = __dirname;
const ENV_ID = 'whimread-dev-d0gm4oi0z3099082d';
const DOMAIN = 'whimread.dazhi.site';

function callApi(action, payload, svc) {
  const f = path.join(TMP, `req-${action}.json`);
  require('fs').writeFileSync(f, JSON.stringify(payload));
  const out = execFileSync('node', [OPS, action, f], {
    env: { ...process.env,
      TCB_API_HOST: svc === 'tcb' ? 'tcb.tencentcloudapi.com' : 'tcbr.tencentcloudapi.com',
      TCB_API_SERVICE: svc,
      TCB_API_VERSION: svc === 'tcb' ? '2018-06-08' : '2022-02-17' },
    encoding: 'utf8', timeout: 60_000,
  });
  return JSON.parse(out);
}

function describeRoutes() {
  return callApi('DescribeHTTPServiceRoute', { EnvId: ENV_ID, Limit: 100 }, 'tcb');
}

function modifyRoute(domain, route) {
  return callApi('ModifyHTTPServiceRoute', {
    EnvId: ENV_ID,
    Domain: { Domain: domain, Routes: [route] },
  }, 'tcb');
}

const SWITCH = [
  { path: '/api/v1/devices', to: 'device-auth' },
  { path: '/admin/api', to: 'admin-console' },
  { path: '/api/admin/app/releases', to: 'app-release' },
  { path: '/api/v1/app', to: 'app-release' },
  { path: '/api/logs', to: 'feedback' },
  { path: '/api/v1/feedback', to: 'feedback' },
];

const data = describeRoutes();
const domain = (data.Domains || []).find((d) => d.Domain === DOMAIN);
if (!domain) { console.error('找不到域名', DOMAIN); process.exit(1); }

const routeMap = new Map((domain.Routes || []).map((r) => [r.Path, r]));
for (const { path: p, to } of SWITCH) {
  const cur = routeMap.get(p);
  if (!cur) { console.log(`跳过 ${p}: 无此路由`); continue; }
  if (cur.UpstreamResourceType === 'CBR' && cur.UpstreamResourceName === to) {
    console.log(`跳过 ${p}: 已指向 CBR:${to}`); continue;
  }
  const payload = {
    Path: p,
    PathRewrite: cur.PathRewrite || {},
    UpstreamResourceType: 'CBR',
    UpstreamResourceName: to,
    EnableAuth: !!cur.EnableAuth,
    EnablePathTransmission: !!cur.EnablePathTransmission,
    Enable: cur.Enable !== false,
  };
  modifyRoute(DOMAIN, payload);
  console.log(`已切换 ${p}: ${cur.UpstreamResourceType}:${cur.UpstreamResourceName} → CBR:${to}`);
}
console.log('切流完成,复核:');
const after = describeRoutes();
const d2 = (after.Domains || []).find((d) => d.Domain === DOMAIN);
for (const rt of d2.Routes || []) {
  console.log(`  ${rt.Path.padEnd(24)} → ${(rt.UpstreamResourceType + ':' + rt.UpstreamResourceName).padEnd(28)} 启用:${rt.Enable}`);
}
