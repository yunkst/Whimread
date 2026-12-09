/**
 * E2E 验证:云托管 llm-proxy 真实流式 chat + 扣额度
 *
 * 流程:
 *   1. 用 device-auth 私钥(临时提取)给测试设备签 RS256 JWT(jti 复用 device_jwts 表中有效记录)
 *   2. 记录当前余额 → 发小额 stream chat(max_tokens=16)
 *   3. 输出 SSE 收流结果 → 复查余额与 quota_changes 流水
 */
const crypto = require('crypto');
const fs = require('fs');
const https = require('https');

const BASE = process.env.E2E_BASE || 'https://llm-proxy-311841-12-1256733196.sh.run.tcloudbase.com';
const GATEWAY = 'https://whimread-dev-d0gm4oi0z3099082d.api.tcloudbasegateway.com';
const DEVICE = '3eb1766dd77dea91';
const JTI = '4b90eb13-2a3c-4de2-bcb3-734c16c12699';
const MODEL = 'deepseek-ai/DeepSeek-V4-Flash';

function readEnvKey(name) {
  const env = fs.readFileSync('D:/myspace/whimread-admin/.env', 'utf8');
  const line = env.split(/\r?\n/).find((l) => l.startsWith(name + '='));
  return line.slice(name.length + 1).replace(/^"|"$/g, '').trim();
}

function b64url(buf) {
  return Buffer.from(buf).toString('base64url');
}

function signDeviceJwt() {
  const privateKey = fs.readFileSync(__dirname + '/device_private.pem', 'utf8');
  const iat = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const payload = b64url(JSON.stringify({ sub: DEVICE, kind: 'device', jti: JTI, iat, exp: iat + 600 }));
  const signed = `${header}.${payload}`;
  const sig = crypto.createSign('RSA-SHA256').update(signed).sign(privateKey, 'base64url');
  return `${signed}.${sig}`;
}

function httpsJson(url, options) {
  return new Promise((resolve, reject) => {
    const req = https.request(url, options, (res) => {
      let data = '';
      res.on('data', (c) => (data += c));
      res.on('end', () => resolve({ status: res.statusCode, body: data }));
    });
    req.on('error', reject);
    if (options.body) req.write(options.body);
    req.end();
  });
}

async function main() {
  const token = signDeviceJwt();
  console.log('[1] JWT 已签发, 长度:', token.length);

  const before = await httpsJson(
    `${GATEWAY}/v1/rdb/rest/devices?android_id=eq.${DEVICE}&select=quota_balance,total_consumed`,
    { headers: { Authorization: 'Bearer ' + readEnvKey('TCB_API_KEY') } }
  );
  console.log('[2] 调用前:', before.body.trim());

  const body = JSON.stringify({
    model: MODEL,
    stream: true,
    max_tokens: 16,
    messages: [{ role: 'user', content: '只回复两个字:收到' }],
  });

  const sseLines = [];
  const result = await new Promise((resolve, reject) => {
    const req = https.request(
      `${BASE}/v1/chat/completions`,
      {
        method: 'POST',
        headers: {
          authorization: 'Bearer ' + token,
          'content-type': 'application/json',
          'content-length': Buffer.byteLength(body),
        },
      },
      (res) => {
        console.log('[3] HTTP', res.statusCode, '| content-type:', res.headers['content-type']);
        let buf = '';
        res.on('data', (c) => {
          buf += c.toString('utf8');
          let idx;
          while ((idx = buf.indexOf('\n')) !== -1) {
            const line = buf.slice(0, idx).trim();
            buf = buf.slice(idx + 1);
            if (line) sseLines.push(line);
          }
        });
        res.on('end', () => resolve(res.statusCode));
        res.on('error', reject);
      }
    );
    req.on('error', reject);
    req.write(body);
    req.end();
  });
  console.log('[4] SSE 行数:', sseLines.length, '| 首行:', sseLines[0] && sseLines[0].slice(0, 120));
  console.log('    末行:', sseLines[sseLines.length - 1] && sseLines[sseLines.length - 1].slice(0, 200));

  await new Promise((r) => setTimeout(r, 2000));

  const after = await httpsJson(
    `${GATEWAY}/v1/rdb/rest/devices?android_id=eq.${DEVICE}&select=quota_balance,total_consumed`,
    { headers: { Authorization: 'Bearer ' + readEnvKey('TCB_API_KEY') } }
  );
  console.log('[5] 调用后:', after.body.trim());

  const ledger = await httpsJson(
    `${GATEWAY}/v1/rdb/rest/quota_changes?android_id=eq.${DEVICE}&order=created_at.desc&limit=2&select=id,kind,amount,balance_after,created_at`,
    { headers: { Authorization: 'Bearer ' + readEnvKey('TCB_API_KEY') } }
  );
  console.log('[6] 最近流水:', ledger.body.trim());

  if (result === 200 && sseLines.length > 0) console.log('[✓] E2E 流式调用成功');
  else console.log('[✗] E2E 失败: status=' + result);
}

main().catch((e) => {
  console.error('E2E 异常:', e.message);
  process.exit(1);
});
