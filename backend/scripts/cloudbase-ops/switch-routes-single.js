/**
 * 网关切流 v2:把 whimread.dazhi.site 上所有后端路由统一指向 whimread-backend
 * (/admin 静态页路由保持 STATIC_STORE 不动)
 */
const { execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const OPS = 'D:/myspace/whimread-admin/scripts/cloudbase-ops/tcbr-api.js';
const TMP = __dirname;
const ENV_ID = 'whimread-dev-d0gm4oi0z3099082d';
const DOMAIN = 'whimread.dazhi.site';
const TARGET = 'whimread-backend';

function callApi(action, payload) {
  const f = path.join(TMP, 'req.json');
  fs.writeFileSync(f, JSON.stringify(payload));
  return JSON.parse(execFileSync('node', [OPS, action, f], {
    env: { ...process.env,
      TCB_API_HOST: 'tcb.tencentcloudapi.com',
      TCB_API_SERVICE: 'tcb',
      TCB_API_VERSION: '2018-06-08' },
    encoding: 'utf8', timeout: 60_000,
  }));
}

const data = callApi('DescribeHTTPServiceRoute', { EnvId: ENV_ID, Limit: 100 });
const domain = (data.Domains || []).find((d) => d.Domain === DOMAIN);
if (!domain) { console.error('找不到域名', DOMAIN); process.exit(1); }

for (const cur of domain.Routes || []) {
  if (cur.Path === '/admin' && cur.UpstreamResourceType === 'STATIC_STORE') {
    console.log(`保留 ${cur.Path}: STATIC_STORE(管理台前端)`);
    continue;
  }
  if (cur.UpstreamResourceType === 'CBR' && cur.UpstreamResourceName === TARGET) {
    console.log(`跳过 ${cur.Path}: 已指向 ${TARGET}`);
    continue;
  }
  callApi('ModifyHTTPServiceRoute', {
    EnvId: ENV_ID,
    Domain: { Domain: DOMAIN, Routes: [{
      Path: cur.Path,
      PathRewrite: cur.PathRewrite || {},
      UpstreamResourceType: 'CBR',
      UpstreamResourceName: TARGET,
      EnableAuth: !!cur.EnableAuth,
      // 关键:开启路径透传。Fastify 挂在完整前缀上(`/api/v1/devices/*`),
      // 网关若剥前缀会变成 `/challenge`,Fastify 路由全部失配。
      EnablePathTransmission: true,
      Enable: cur.Enable !== false,
    }] },
  });
  console.log(`已切换 ${cur.Path}: ${cur.UpstreamResourceType}:${cur.UpstreamResourceName} → CBR:${TARGET}`);
}

console.log('复核:');
const after = callApi('DescribeHTTPServiceRoute', { EnvId: ENV_ID, Limit: 100 });
const d2 = (after.Domains || []).find((d) => d.Domain === DOMAIN);
for (const rt of d2.Routes || []) {
  console.log(`  ${rt.Path.padEnd(24)} → ${(rt.UpstreamResourceType + ':' + rt.UpstreamResourceName).padEnd(28)} 启用:${rt.Enable}`);
}
