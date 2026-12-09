/**
 * Fastify 路由挂载测试(各模块显式路由表冒烟)
 *
 * 用 app.inject 直接打 server.js 构建的 Fastify 实例,验证:
 *   - 各业务前缀正确路由到对应 fn.main(/healthz / 404 兜底)
 *   - req→event 翻译正确(method/path/headers/query/body,common/event-shim)
 *   - OPTIONS 预检走 CORS
 *
 * DB 全部走 require.cache fake(device_challenges 假落库 / devices 假读)。
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const path = require('node:path');

// ---------- env(必须在 require 业务模块之前) ----------
const keypair = crypto.generateKeyPairSync('rsa', {
    modulusLength: 2048,
    publicKeyEncoding: { type: 'spki', format: 'pem' },
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
});
process.env.DEVICE_JWT_PUBLIC_KEY = keypair.publicKey;
process.env.DEVICE_JWT_PRIVATE_KEY = keypair.privateKey;
process.env.ADMIN_JWT_SECRET = 'test-secret-for-route-tests';
process.env.PUBLISH_API_TOKEN = 'route-test-token';
process.env.LLM_DEFAULT_MODEL = 'test-model';
process.env.LLM_BASE_URL = 'http://upstream.invalid';
process.env.LLM_API_KEY = 'sk-dummy';

// ---------- fake db(通用内存 builder,经正式注入点替代旧 require.cache hack) ----------
const inserted = [];
const devices = { 'a1b2c3d4e5f60718': { android_id: 'a1b2c3d4e5f60718', quota_balance: 100, total_consumed: 0, status: 'active', attestation_trusted: true } };
const tables = {
    devices: Object.values(devices),
    admins: [],             // 空 → login 走 LOGIN_FAILED 401
    app_releases: [],       // 空 → latest 返回空版本结构
    feedback_reports: [],
};
require('../common/db').setDbFactory(() => ({
    from(table) {
        if (!tables[table]) tables[table] = [];
        const rows = tables[table];
        const b = {
            _filters: [], _single: false, _countOnly: false,
            _insertData: null, _updateData: null, _isDelete: false,
            select() { return this; },
            eq(col, val) { this._filters.push({ col, val }); return this; },
            neq() { return this; }, gt() { return this; }, gte() { return this; },
            lt() { return this; }, lte() { return this; }, is() { return this; },
            in() { return this; }, like() { return this; }, jsonText() { return this; },
            order() { return this; }, limit() { return this; }, offset() { return this; },
            single() { this._single = true; return this; },
            countOnly() { this._countOnly = true; return this; },
            insert(data) { this._insertData = data; return this; },
            update() { return this; }, delete() { this._isDelete = true; return this; },
            async then(resolve) {
                if (this._insertData) {
                    const row = Array.isArray(this._insertData) ? this._insertData[0] : this._insertData;
                    inserted.push({ table, row });
                    rows.push(row);
                    return resolve({ data: null, error: null });
                }
                if (this._countOnly) {
                    return resolve({ data: [{ total: '0' }], error: null });
                }
                // device_jwts 按 jti 查 revoked/expires:全部返回有效未撤销(原 fake 同款行为)
                if (table === 'device_jwts' && this._single) {
                    return resolve({
                        data: { revoked_at: null, expires_at: new Date(Date.now() + 86400000).toISOString() },
                        error: null,
                    });
                }
                const hits = rows.filter((r) => this._filters.every((f) => r[f.col] === f.val));
                if (this._single) {
                    return hits.length > 0
                        ? resolve({ data: hits[0], error: null })
                        : resolve({ data: null, error: { code: 'NOT_FOUND' } });
                }
                return resolve({ data: hits.map((r) => ({ ...r })), error: null });
            },
        };
        return b;
    },
}));

// ---------- 构建被测 app ----------
const jwt = require('jsonwebtoken');
const { app } = require('../server');

test.after(async () => { await app.close(); });

function signDeviceJwt(androidId) {
    return jwt.sign({ sub: androidId, kind: 'device' }, keypair.privateKey,
        { algorithm: 'RS256', expiresIn: '30d', jwtid: crypto.randomUUID() });
}

test('GET /healthz → 200 + billing 计数字段', async () => {
    const r = await app.inject({ method: 'GET', url: '/healthz' });
    assert.equal(r.statusCode, 200);
    const body = r.json();
    assert.equal(body.ok, true);
    assert.ok(typeof body.billing?.consume_ok === 'number', '应暴露 billing.consume_ok');
    assert.ok(typeof body.billing?.consume_failed === 'number', '应暴露 billing.consume_failed');
});

test('device-auth 前缀:/challenge 落库并返回 nonce', async () => {
    inserted.length = 0;
    const r = await app.inject({ method: 'POST', url: '/api/v1/devices/challenge', payload: {} });
    assert.equal(r.statusCode, 200, r.body);
    assert.match(r.json().nonce, /^[0-9a-f-]{36}$/);
    assert.equal(inserted.length, 1, 'nonce 必须先落库');
});

test('device-auth me:JWT 鉴权 + req→event 翻译的 headers 小写化', async () => {
    const token = signDeviceJwt('a1b2c3d4e5f60718');
    const r = await app.inject({ method: 'GET', url: '/api/v1/devices/me',
        headers: { authorization: `Bearer ${token}` } });
    assert.equal(r.statusCode, 200, r.body);
    const body = r.json();
    assert.equal(body.device_id, 'a1b2c3d4e5f60718');
    assert.equal(body.quota_balance, 100);
});

test('admin-console 前缀:/auth/login 无此用户 → 401 LOGIN_FAILED;overview 无 token → 401', async () => {
    const r1 = await app.inject({ method: 'POST', url: '/admin/api/auth/login',
        payload: { username: 'nobody', password: 'x'.repeat(20) } });
    assert.equal(r1.statusCode, 401);
    assert.equal(r1.json().code, 'LOGIN_FAILED');

    const r2 = await app.inject({ method: 'GET', url: '/admin/api/overview' });
    assert.equal(r2.statusCode, 401);
});

test('admin-console 回归:登录 body 必须被解析(真实哈希 + 正确密码 → 200 change_password)', async () => {
    // 单容器期事故:_rawBody(Buffer)被原样塞进 event.body,parseBody 把它当
    // 已解析对象返回 → username 恒为 undefined → 一切登录 401。
    // 本测试要求 HTTP 层把 JSON body 真正送到 attemptLogin 并通过验密。
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync('correct-horse-battery-123', salt, 64,
        { N: 32768, r: 8, p: 1, maxmem: 64 * 1024 * 1024 }).toString('hex');
    tables.admins.push({
        username: 'root', pass_hash: `scrypt$32768$8$1$${salt}$${hash}`,
        disabled: false, locked_until: null, must_change_password: true,
        totp_enabled: false, session_version: 1,
    });
    const r = await app.inject({ method: 'POST', url: '/admin/api/auth/login',
        payload: { username: 'root', password: 'correct-horse-battery-123' } });
    assert.equal(r.statusCode, 200, r.body);
    const body = r.json();
    assert.equal(body.next, 'change_password');
    assert.ok(body.change_token, 'change_token 必须签发(证明请求体已正确解析且验密通过)');
});

test('app-release 前缀:latest 返回空版本结构;publish 错 token → 401', async () => {
    const r1 = await app.inject({ method: 'GET', url: '/api/v1/app/releases/latest?channel=stable' });
    assert.equal(r1.statusCode, 200);
    assert.equal(r1.json().channel, 'stable');

    const r2 = await app.inject({ method: 'POST', url: '/api/admin/app/releases/publish',
        headers: { 'x-api-token': 'wrong' }, payload: {} });
    assert.equal(r2.statusCode, 401);
});

test('feedback 前缀:list 正确 token → 200;错 token → 401', async () => {
    const r1 = await app.inject({ method: 'GET', url: '/api/v1/feedback/list?limit=5',
        headers: { 'x-api-token': 'route-test-token' } });
    assert.equal(r1.statusCode, 200, r1.body);
    assert.ok('reports' in r1.json());

    const r2 = await app.inject({ method: 'GET', url: '/api/v1/feedback/list',
        headers: { 'x-api-token': 'wrong' } });
    assert.equal(r2.statusCode, 401);
});

test('query 翻译:/api/v1/app/releases/latest?channel=preview 的 queryStringParameters 正确', async () => {
    const r = await app.inject({ method: 'GET', url: '/api/v1/app/releases/latest?channel=preview' });
    assert.equal(r.statusCode, 200);
    assert.equal(r.json().channel, 'preview');
});

test('未知前缀 → 404 兜底', async () => {
    const r = await app.inject({ method: 'GET', url: '/no/such/route' });
    assert.equal(r.statusCode, 404);
    assert.equal(r.json().code, 'NOT_FOUND');
});
