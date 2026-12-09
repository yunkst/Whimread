/**
 * 云托管迁移 E2E(默认域名直连,切网关前验证)
 *
 * 覆盖:
 *   device-auth  : challenge(真落库) + me(JWT 鉴权 + DB 读)
 *   admin-console: 登录错密码 401(getAdmin+recordPasswordFailure+audit 全链路) + 无 token 401
 *   app-release  : latest(DB 读) + publish 错 token 401
 *   feedback     : list(X-API-TOKEN + DB 读) + 错 token 401
 */
const crypto = require('crypto');
const fs = require('fs');
const https = require('https');

const ENV_ID = 'whimread-dev-d0gm4oi0z3099082d';
const JTI = '4b90eb13-2a3c-4de2-bcb3-734c16c12699';
const DEVICE = '3eb1766dd77dea91';
const envDev = JSON.parse(fs.readFileSync(__dirname + '/env-device-auth.json', 'utf8'));
const envRelease = JSON.parse(fs.readFileSync(__dirname + '/env-app-release.json', 'utf8'));

function b64url(buf) { return Buffer.from(buf).toString('base64url'); }

function signDeviceJwt() {
  const iat = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const payload = b64url(JSON.stringify({ sub: DEVICE, kind: 'device', jti: JTI, iat, exp: iat + 600 }));
  const signed = `${header}.${payload}`;
  const sig = crypto.createSign('RSA-SHA256').update(signed).sign(envDev.DEVICE_JWT_PRIVATE_KEY, 'base64url');
  return `${signed}.${sig}`;
}

function req(url, { method = 'GET', headers = {}, body = null } = {}) {
  return new Promise((resolve, reject) => {
    const r = https.request(url, { method, headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode,
        body: Buffer.concat(chunks).toString('utf8').slice(0, 300) }));
    });
    r.on('error', reject);
    if (body) r.write(body);
    r.end();
  });
}

const results = [];
function check(name, cond, detail) {
  results.push([cond ? '✓' : '✗', name, detail || '']);
}

async function main() {
  const token = signDeviceJwt();

  // ---------- device-auth ----------
  const dBase = `https://device-auth-311841-12-1256733196.sh.run.tcloudbase.com`;
  let r = await req(`${dBase}/healthz`);
  check('device-auth healthz', r.status === 200 && r.body.includes('"ok":true'), r.status);
  r = await req(`${dBase}/api/v1/devices/challenge`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' });
  check('device-auth challenge 落库', r.status === 200 && r.body.includes('nonce'), `status=${r.status} ${r.body.slice(0, 120)}`);
  r = await req(`${dBase}/api/v1/devices/me`, { headers: { authorization: `Bearer ${token}` } });
  check('device-auth me(JWT+DB)', r.status === 200 && r.body.includes('quota_balance'), `status=${r.status} ${r.body.slice(0, 160)}`);

  // ---------- admin-console ----------
  const aBase = `https://admin-console-311841-12-1256733196.sh.run.tcloudbase.com`;
  r = await req(`${aBase}/healthz`);
  check('admin-console healthz', r.status === 200, r.status);
  r = await req(`${aBase}/admin/api/auth/login`, { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ username: 'e2e-no-such-user', password: 'wrong-password' }) });
  check('admin-console 登录失败链路(DB 读+审计)', r.status === 401 && r.body.includes('LOGIN_FAILED'), `status=${r.status} ${r.body.slice(0, 120)}`);
  r = await req(`${aBase}/admin/api/overview`);
  check('admin-console 无 token → 401', r.status === 401, `status=${r.status} ${r.body.slice(0, 120)}`);

  // ---------- app-release ----------
  const pBase = `https://app-release-311841-12-1256733196.sh.run.tcloudbase.com`;
  r = await req(`${pBase}/healthz`);
  check('app-release healthz', r.status === 200, r.status);
  r = await req(`${pBase}/api/v1/app/releases/latest?channel=stable`);
  check('app-release latest(DB 读)', r.status === 200 && r.body.includes('version'), `status=${r.status} ${r.body.slice(0, 160)}`);
  r = await req(`${pBase}/api/admin/app/releases/publish`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-api-token': 'wrong' }, body: '{}' });
  check('app-release publish 错 token → 401', r.status === 401, `status=${r.status}`);

  // ---------- feedback ----------
  const fBase = `https://feedback-311841-12-1256733196.sh.run.tcloudbase.com`;
  r = await req(`${fBase}/healthz`);
  check('feedback healthz', r.status === 200, r.status);
  r = await req(`${fBase}/api/v1/feedback/list?limit=5`, { headers: { 'x-api-token': envRelease.PUBLISH_API_TOKEN } });
  check('feedback list(token+DB 读)', r.status === 200 && r.body.includes('reports'), `status=${r.status} ${r.body.slice(0, 120)}`);
  r = await req(`${fBase}/api/v1/feedback/list`, { headers: { 'x-api-token': 'wrong' } });
  check('feedback list 错 token → 401', r.status === 401, `status=${r.status}`);

  let fail = 0;
  for (const [mark, name, detail] of results) {
    if (mark === '✗') fail++;
    console.log(`${mark} ${name}${detail && mark === '✗' ? ' — ' + detail : ''}`);
  }
  console.log(fail === 0 ? `\n全部 ${results.length} 项通过` : `\n${fail}/${results.length} 项失败`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => { console.error('E2E 异常:', e.message); process.exit(1); });
