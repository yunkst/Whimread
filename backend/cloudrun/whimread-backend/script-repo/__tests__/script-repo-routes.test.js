/**
 * script-repo 路由单测(node --test,脱机可跑)
 *
 * 覆盖:
 *   - 设备侧:search 空库 → [];缺 JWT → 401;share 入参校验 → 400;
 *     share 合法提交 → 落库 pending_review;同 sha256 再提交 → deduplicated;
 *     get 未审核 id → 404
 *   - 管理侧:无 token → 401;approve 把同 domain 旧 approved 标 disabled;
 *     reject 写 rejection_reason;disable 任意状态可下架
 *   - 未知路径 → 404
 *
 * 运行:cd cloudrun/whimread-backend && node --test __tests__/
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');

// ---------- env(必须在 require 业务模块之前) ----------
const keypair = crypto.generateKeyPairSync('rsa', {
    modulusLength: 2048,
    publicKeyEncoding: { type: 'spki', format: 'pem' },
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
});
process.env.DEVICE_JWT_PUBLIC_KEY = keypair.publicKey;
process.env.DEVICE_JWT_PRIVATE_KEY = keypair.privateKey;
process.env.ADMIN_JWT_SECRET = 'script-repo-test-secret';
process.env.LLM_DEFAULT_MODEL = 'test-model';
process.env.LLM_BASE_URL = 'http://upstream.invalid';
process.env.LLM_API_KEY = 'sk-dummy';

// ---------- fake db(内存 builder,同 routes.test.js 的 setDbFactory 注入) ----------
const tables = {};
require('../../common/db').setDbFactory(() => ({
    from(table) {
        if (!tables[table]) tables[table] = [];
        const rows = tables[table];
        const b = {
            _filters: [], _single: false,
            _insertData: null, _updateData: null, _isDelete: false,
            _selectCols: '',
            select(cols) { this._selectCols = cols; return this; },
            eq(col, val) { this._filters.push({ col, val }); return this; },
            neq() { return this; }, gt() { return this; }, gte() { return this; },
            lt() { return this; }, lte() { return this; }, is() { return this; },
            in() { return this; }, like() { return this; }, jsonText() { return this; },
            order() { return this; }, limit() { return this; }, offset() { return this; },
            single() { this._single = true; return this; },
            countOnly() { return this; },
            insert(data) { this._insertData = data; return this; },
            update(data) { this._updateData = data; return this; },
            delete() { this._isDelete = true; return this; },
            async then(resolve) {
                if (this._insertData) {
                    const rowsIn = Array.isArray(this._insertData) ? this._insertData : [this._insertData];
                    for (const row of rowsIn) {
                        const full = { id: crypto.randomUUID(), created_at: new Date().toISOString(), ...row };
                        rows.push(full);
                    }
                    return resolve({ data: rowsIn.map((r) => ({ id: rows[rows.length - 1].id, version: r.version })), error: null });
                }
                const hits = rows.filter((r) => this._filters.every((f) => r[f.col] === f.val));
                // device_jwts 按 jti 查 revoked/expires:fake 返回未撤销未过期(同 routes.test.js)
                if (table === 'device_jwts' && this._single) {
                    return resolve({
                        data: { revoked_at: null, expires_at: new Date(Date.now() + 86400000).toISOString() },
                        error: null,
                    });
                }
                if (this._isDelete) {
                    for (const h of hits) {
                        const i = rows.indexOf(h);
                        if (i >= 0) rows.splice(i, 1);
                    }
                    return resolve({ data: hits.map((r) => ({ id: r.id })), error: null });
                }
                if (this._updateData) {
                    for (const h of hits) Object.assign(h, this._updateData);
                    return resolve({ data: hits.map((r) => ({ id: r.id })), error: null });
                }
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

const jwt = require('jsonwebtoken');
const { app } = require('../../server');

test.after(async () => { await app.close(); });

function signDeviceJwt(androidId) {
    return jwt.sign({ sub: androidId, kind: 'device' }, keypair.privateKey,
        { algorithm: 'RS256', expiresIn: '30d', jwtid: crypto.randomUUID() });
}

const AUTH = { authorization: `Bearer ${signDeviceJwt('a1b2c3d4e5f60718')}` };
const SHA = 'a'.repeat(64);

function shareBody(domain = 'www.example.com') {
    return {
        domain,
        display_name: '示例站',
        chapter_list_js: '// list js',
        chapter_content_js: '// content js',
        bookshelf_js: '',
        sample_url: 'https://www.example.com/',
        url_pattern: '',
        chapter_list_ocr: false,
        chapter_content_ocr: false,
        preferred_mode: 1,
        sha256: SHA,
    };
}

// ============ 设备侧 ============

test('search:空库 → 200 空数组', async () => {
    const r = await app.inject({ method: 'GET', url: '/api/v1/scripts/search?host=nosuch.com', headers: AUTH });
    assert.equal(r.statusCode, 200, r.body);
    assert.deepEqual(r.json(), []);
});

test('search:缺 JWT → 401', async () => {
    const r = await app.inject({ method: 'GET', url: '/api/v1/scripts/search?host=x.com' });
    assert.equal(r.statusCode, 401);
});

test('share:字段校验失败(sha256 长度) → 400', async () => {
    const body = { ...shareBody(), sha256: 'short' };
    const r = await app.inject({ method: 'POST', url: '/api/v1/scripts', headers: AUTH, payload: body });
    assert.equal(r.statusCode, 400, r.body);
});

test('share:合法提交 → 落库 pending_review,version=1', async () => {
    tables.script_repo = [];
    const r = await app.inject({ method: 'POST', url: '/api/v1/scripts', headers: AUTH, payload: shareBody() });
    assert.equal(r.statusCode, 200, r.body);
    const body = r.json();
    assert.equal(body.version, 1);
    assert.equal(body.deduplicated, false);
    assert.equal(tables.script_repo.length, 1);
    assert.equal(tables.script_repo[0].status, 'pending_review');
    assert.equal(tables.script_repo[0].author_device_id, 'a1b2c3d4e5f60718');
});

test('share:同 author+domain+sha256 再提交 → deduplicated=true 不新增', async () => {
    const before = tables.script_repo.length;
    const r = await app.inject({ method: 'POST', url: '/api/v1/scripts', headers: AUTH, payload: shareBody() });
    assert.equal(r.statusCode, 200, r.body);
    assert.equal(r.json().deduplicated, true);
    assert.equal(tables.script_repo.length, before, 'dedup 不应新增行');
});

test('get:未审核 id → 404', async () => {
    const id = tables.script_repo[0].id;
    const r = await app.inject({ method: 'GET', url: `/api/v1/scripts/${id}`, headers: AUTH });
    assert.equal(r.statusCode, 404, r.body);
});

test('get:id 格式非法 → 404(主路由不识别)', async () => {
    const r = await app.inject({ method: 'GET', url: '/api/v1/scripts/not-a-uuid', headers: AUTH });
    assert.equal(r.statusCode, 404);
});

test('updates:items 为空数组 → 200 空更新', async () => {
    const r = await app.inject({ method: 'POST', url: '/api/v1/scripts/updates', headers: AUTH, payload: { items: [] } });
    assert.equal(r.statusCode, 200, r.body);
    assert.deepEqual(r.json(), { updates: [] });
});

// ============ 管理侧 ============

test('admin list:无 token → 401', async () => {
    const r = await app.inject({ method: 'GET', url: '/api/admin/scripts' });
    assert.equal(r.statusCode, 401);
});

// 通过 admin-console 的 __setAdminDeps 注入 fake admin,绕过真实登录
const scriptRepoMod = require('../../script-repo/fn');
const ADMIN = { username: 'tester', session_version: 1, disabled: false };

test('admin review approve:同 domain 旧 approved 被标 disabled,目标变 approved', async () => {
    scriptRepoMod.__setAdminDeps({
        repo: {
            getAdmin: async () => ({ username: 'tester', disabled: false, session_version: 1 }),
            insertAudit: async () => { },
        },
        session: {
            verifyAccessToken: () => ({ sub: 'tester', ver: 1 }),
        },
    });
    // Authorization Bearer 任意非空即可(fake session 直接放行)
    const H = { authorization: 'Bearer whatever' };

    // 造两条 approved 候选:第一条先 approve,第二条再 approve → 第一条应被 disable
    tables.script_repo = [];
    const r1 = await app.inject({ method: 'POST', url: '/api/v1/scripts',
        headers: AUTH, payload: shareBody('www.dupe.com') });
    const id1 = r1.json().remote_id;
    // 第二位作者的提交(同 domain)
    const auth2 = { authorization: `Bearer ${signDeviceJwt('ffffffffffff0718')}` };
    const r2 = await app.inject({ method: 'POST', url: '/api/v1/scripts',
        headers: auth2, payload: shareBody('www.dupe.com') });
    const id2 = r2.json().remote_id;

    const a1 = await app.inject({ method: 'POST', url: `/api/admin/scripts/${id1}/review`,
        headers: H, payload: { action: 'approve' } });
    assert.equal(a1.statusCode, 200, a1.body);
    assert.equal(tables.script_repo.find((s) => s.id === id1).status, 'approved');

    const a2 = await app.inject({ method: 'POST', url: `/api/admin/scripts/${id2}/review`,
        headers: H, payload: { action: 'approve' } });
    assert.equal(a2.statusCode, 200, a2.body);
    // 同 domain 唯一 approved:旧的被 disabled
    assert.equal(tables.script_repo.find((s) => s.id === id1).status, 'disabled');
    assert.equal(tables.script_repo.find((s) => s.id === id2).status, 'approved');
});

test('admin review reject:写 rejection_reason;仅 pending_review 可拒', async () => {
    tables.script_repo = [];
    const r = await app.inject({ method: 'POST', url: '/api/v1/scripts',
        headers: AUTH, payload: shareBody('www.reject.com') });
    const id = r.json().remote_id;

    const H = { authorization: 'Bearer whatever' };
    const rej = await app.inject({ method: 'POST', url: `/api/admin/scripts/${id}/review`,
        headers: H, payload: { action: 'reject', rejection_reason: '脚本包含可疑 eval' } });
    assert.equal(rej.statusCode, 200, rej.body);
    assert.equal(tables.script_repo[0].status, 'rejected');
    assert.equal(tables.script_repo[0].rejection_reason, '脚本包含可疑 eval');

    // 已 rejected 的再 reject → 404(状态不允许)
    const rej2 = await app.inject({ method: 'POST', url: `/api/admin/scripts/${id}/review`,
        headers: H, payload: { action: 'reject' } });
    assert.equal(rej2.statusCode, 404);
});

test('admin review disable:任意状态可下架', async () => {
    tables.script_repo = [];
    const r = await app.inject({ method: 'POST', url: '/api/v1/scripts',
        headers: AUTH, payload: shareBody('www.off.com') });
    const id = r.json().remote_id;
    const H = { authorization: 'Bearer whatever' };
    const d = await app.inject({ method: 'POST', url: `/api/admin/scripts/${id}/review`,
        headers: H, payload: { action: 'disable' } });
    assert.equal(d.statusCode, 200, d.body);
    assert.equal(tables.script_repo[0].status, 'disabled');
});

test('未知路径 → 404', async () => {
    const r = await app.inject({ method: 'GET', url: '/api/v1/scripts/unknown', headers: AUTH });
    assert.equal(r.statusCode, 404);
});
