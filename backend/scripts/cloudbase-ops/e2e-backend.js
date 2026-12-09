/**
 * whimread-backend(单容器)生产域名全链路 E2E
 */
const crypto = require('crypto');
const fs = require('fs');
const https = require('https');

const BASE = 'https://whimread.dazhi.site';
const DEVICE = '3eb1766dd77dea91';
const JTI = '4b90eb13-2a3c-4de2-bcb3-734c16c12699';
const env = JSON.parse(fs.readFileSync(__dirname + '/env-all.json', 'utf8'));

function signDeviceJwt() {
  const iat = Math.floor(Date.now() / 1000);
  const header = Buffer.from(JSON.stringify({ alg: 'RS256', typ: 'JWT' })).toString('base64url');
  const payload = Buffer.from(JSON.stringify({ sub: DEVICE, kind: 'device', jti: JTI, iat, exp: iat + 600 })).toString('base64url');
  const sig = crypto.createSign('RSA-SHA256').update(`${header}.${payload}`)
    .sign(env.DEVICE_JWT_PRIVATE_KEY, 'base64url');
  return `${header}.${payload}.${sig}`;
}

function req(url, { method = 'GET', headers = {}, body = null } = {}) {
  return new Promise((resolve, reject) => {
    const r = https.request(url, { method, headers }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode, contentType: res.headers['content-type'] || '',
        body: Buffer.concat(chunks).toString('utf8').slice(0, 300) }));
    });
    r.on('error', reject);
    if (body) r.write(body);
    r.end();
  });
}

const results = [];
function check(name, cond, detail) {
  results.push([cond ? '✓' : '✗', name, cond ? '' : detail || '']);
}

async function main() {
  const token = signDeviceJwt();

  let r = await req(`${BASE}/api/v1/devices/challenge`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{}' });
  check('device-auth challenge 落库', r.status === 200 && r.body.includes('nonce'), `status=${r.status} ${r.body.slice(0, 120)}`);

  r = await req(`${BASE}/api/v1/devices/me`, { headers: { authorization: `Bearer ${token}` } });
  check('device-auth me(JWT+DB)', r.status === 200 && r.body.includes('quota_balance'), `status=${r.status} ${r.body.slice(0, 120)}`);

  r = await req(`${BASE}/admin/api/auth/login`, { method: 'POST', headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ username: 'e2e-nobody', password: 'wrong-password' }) });
  check('admin 登录失败链路(DB+审计)', r.status === 401 && r.body.includes('LOGIN_FAILED'), `status=${r.status} ${r.body.slice(0, 120)}`);

  r = await req(`${BASE}/admin/api/overview`);
  check('admin overview 无 token → 401', r.status === 401, `status=${r.status}`);

  r = await req(`${BASE}/api/v1/app/releases/latest?channel=stable`);
  check('app-release latest(DB 读)', r.status === 200 && r.body.includes('version'), `status=${r.status} ${r.body.slice(0, 120)}`);

  r = await req(`${BASE}/api/admin/app/releases/publish`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-api-token': 'wrong' }, body: '{}' });
  check('publish 错 token → 401', r.status === 401, `status=${r.status}`);

  r = await req(`${BASE}/api/v1/feedback/list?limit=5`, { headers: { 'x-api-token': env.PUBLISH_API_TOKEN } });
  check('feedback list(token+DB 读)', r.status === 200 && r.body.includes('reports'), `status=${r.status} ${r.body.slice(0, 120)}`);

  r = await req(`${BASE}/v1/models`);
  check('llm-proxy models', r.status === 200 && r.body.includes('baseline_model_id'), `status=${r.status} ${r.body.slice(0, 120)}`);

  // 流式 chat(小额,验证 llm-proxy 真流式经网关仍然工作)
  const chatBody = JSON.stringify({ model: env.LLM_DEFAULT_MODEL, stream: true, max_tokens: 16,
    messages: [{ role: 'user', content: '只回复两个字:收到' }] });
  r = await new Promise((resolve, reject) => {
    const rq = https.request(`${BASE}/v1/chat/completions`, { method: 'POST',
      headers: { authorization: 'Bearer ' + token, 'content-type': 'application/json',
                 'content-length': Buffer.byteLength(chatBody) } }, (res) => {
      const chunks = [];
      res.on('data', (c) => chunks.push(c));
      res.on('end', () => resolve({ status: res.statusCode,
        contentType: res.headers['content-type'] || '',
        text: Buffer.concat(chunks).toString('utf8') }));
    });
    rq.on('error', reject);
    rq.write(chatBody);
    rq.end();
  });
  check('llm-proxy 流式 chat(SSE 经网关)', r.status === 200 && /text\/event-stream/.test(r.contentType)
    && r.text.includes('[DONE]'), `status=${r.status} ct=${r.contentType} tail=${r.text.slice(-80)}`);

  let fail = 0;
  for (const [mark, name, detail] of results) {
    if (mark === '✗') fail++;
    console.log(`${mark} ${name}${detail ? ' — ' + detail : ''}`);
  }
  console.log(fail === 0 ? `\n全部 ${results.length} 项通过` : `\n${fail}/${results.length} 项失败`);
  process.exit(fail === 0 ? 0 : 1);
}

main().catch((e) => { console.error('E2E 异常:', e.message); process.exit(1); });
