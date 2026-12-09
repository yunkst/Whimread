/**
 * device-auth(容器版)redeem 门闸 + 加钱契约测试
 *
 * 历史:
 *   ① 2026-09 拼接事故:ExecutePGSql int 列返回字符串,"6"+50="650"。
 *   ② 2026-09 审查发现:旧顺序"先加余额后写审计",并发下审计撞唯一索引
 *      返回 409,但余额已 +50——无记账的额度泄漏。
 * 修复:审计行先行(唯一索引作并发门闸,409 时余额未动),加钱在后。
 *      云托管迁移把加钱从"SQL 内 COALESCE 算术"改为"读改写"(数据面不支持
 *      列算术),并发安全仍由审计行部分唯一索引门闸保证——同账号第二次
 *      INSERT 必 409,余额分文未动。本文件锁定新契约,防回归。
 *
 * 通过 require.cache 注入 common/db stub,直接调用 fn.main(event)。
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');

// ============================================================
// 必须早于 require('../fn')
// ============================================================

const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', {
    modulusLength: 2048,
    publicKeyEncoding: { type: 'spki', format: 'pem' },
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
});
process.env.DEVICE_JWT_PUBLIC_KEY = publicKey;
process.env.DEVICE_JWT_PRIVATE_KEY = privateKey;
process.env.STAR_REDEEM_AMOUNT = '50';
process.env.GITHUB_STAR_REPO = 'test/repo';
process.env.GITHUB_TOKEN = 'test-token';

// ============================================================
// fake db(require.cache 在 require 前)
// ============================================================

function buildFakeDb({
    deviceRow = { quota_balance: 6, status: 'active' },
    auditInsertError = null,
    updateAffectedRows = 1,
    updateError = null,
} = {}) {
    const log = [];   // {kind:'insert'|'update'|'delete'|'select', table, row?}
    const fake = {
        log,
        from(table) {
            const b = {
                _table: table,
                _insertData: null,
                _updateData: null,
                _isDelete: false,
                select() { return this; },
                eq() { return this; },
                neq() { return this; },
                gt() { return this; },
                gte() { return this; },
                lt() { return this; },
                lte() { return this; },
                in() { return this; },
                is() { return this; },
                like() { return this; },
                jsonText() { return this; },
                order() { return this; },
                limit() { return this; },
                offset() { return this; },
                countOnly() { return this; },
                single() { return this; },
                insert(data) { this._insertData = data; return this; },
                update(data) { this._updateData = data; return this; },
                delete() { this._isDelete = true; return this; },
                async then(resolve) {
                    if (this._isDelete) {
                        log.push({ kind: 'delete', table: this._table });
                        return resolve({ data: null, error: null, raw: { affectedRows: 1 } });
                    }
                    if (this._insertData) {
                        log.push({ kind: 'insert', table: this._table, row: this._insertData });
                        if (auditInsertError && this._table === 'quota_changes') {
                            return resolve({ data: null, error: auditInsertError });
                        }
                        return resolve({ data: null, error: null, raw: { affectedRows: 1 } });
                    }
                    if (this._updateData) {
                        log.push({ kind: 'update', table: this._table, row: this._updateData });
                        if (updateError || updateAffectedRows === 0) {
                            return resolve({ data: null, error: updateError || null, raw: { affectedRows: updateAffectedRows } });
                        }
                        return resolve({ data: null, error: null, raw: { affectedRows: updateAffectedRows } });
                    }
                    log.push({ kind: 'select', table: this._table });
                    if (this._table === 'device_jwts') {
                        return resolve({ data: {
                            revoked_at: null,
                            expires_at: new Date(Date.now() + 86400000).toISOString(),
                        }, error: null });
                    }
                    if (this._table === 'devices') {
                        return resolve({ data: deviceRow, error: null });
                    }
                    // quota_changes 幂等预检 select → 无历史记录
                    return resolve({ data: null, error: null });
                },
            };
            return b;
        },
    };
    return fake;
}

const path = require('node:path');
const dbModulePath = path.resolve(__dirname, '../common/db.ts');
const fakeDbHolder = { db: null };

// 正式注入点(替代旧 require.cache 路径 hack)
require('../common/db').setDbFactory(() => fakeDbHolder.db);

;

const { signDeviceJwt } = require('../common/jwt');
const fn = require('../device-auth/fn');

// ============================================================
// 测试
// ============================================================

const ORIGINAL_FETCH = globalThis.fetch;

function buildEvent(token, body) {
    return {
        httpMethod: 'POST',
        path: '/api/v1/devices/star/redeem',
        headers: { authorization: `Bearer ${token}` },
        body,
    };
}

test('redeem:审计先行门闸 + JS 加钱,余额 6 → 56(数字)', async () => {
    const db = buildFakeDb({ deviceRow: { quota_balance: 6, status: 'active' } });
    fakeDbHolder.db = db;
    globalThis.fetch = async () => ({ status: 200, ok: true, json: async () => [{ full_name: 'test/repo' }] });

    const { token } = await signDeviceJwt('a1b2c3d4e5f60718', {});
    const r = await fn.main(buildEvent(token, { github_login: 'octocat' }), {});

    assert.equal(r.statusCode, 200, `响应非 200: ${r.body}`);
    const body = JSON.parse(r.body);
    assert.strictEqual(typeof body.quota_balance, 'number');
    assert.equal(body.quota_balance, 56);
    assert.equal(body.granted, 50);

    // 顺序契约:审计 INSERT 必须先于加钱 UPDATE(门闸语义)
    const insertIdx = db.log.findIndex((w) => w.kind === 'insert' && w.table === 'quota_changes');
    const updateIdx = db.log.findIndex((w) => w.kind === 'update' && w.table === 'devices');
    assert.ok(insertIdx >= 0, '应有审计 INSERT');
    assert.ok(updateIdx >= 0, '应有加钱 UPDATE');
    assert.ok(insertIdx < updateIdx, '审计必须先于加钱(409 时余额未动)');

    // 数值契约:6 + 50 = 56(数字),不再是字符串拼接
    assert.strictEqual(db.log[updateIdx].row.quota_balance, 56);

    // 审计行 balance_after 回填
    const patch = db.log.find((w) => w.kind === 'update' && w.table === 'quota_changes');
    assert.ok(patch, '应回填审计行 balance_after');
    assert.equal(patch.row.balance_after, 56);
});

test('redeem:审计撞唯一索引 → 409 且余额分文未动(泄漏修复)', async () => {
    const db = buildFakeDb({
        auditInsertError: new Error('duplicate key value violates unique constraint "uq_quota_changes_star_login"'),
    });
    fakeDbHolder.db = db;
    globalThis.fetch = async () => ({ status: 200, ok: true, json: async () => [{ full_name: 'test/repo' }] });
    const { token } = await signDeviceJwt('c1b2c3d4e5f60718', {});

    const r = await fn.main(buildEvent(token, { github_login: 'octocat' }), {});

    assert.equal(r.statusCode, 409);
    assert.equal(JSON.parse(r.body).code, 'ALREADY_REDEEMED');
    assert.equal(db.log.find((w) => w.kind === 'update' && w.table === 'devices'), undefined,
        '审计失败后绝不发 UPDATE 加钱');
});

test('redeem:加钱失败 → 补偿删除审计行 + 500(门闸可重试)', async () => {
    const db = buildFakeDb({ updateAffectedRows: 0 });
    fakeDbHolder.db = db;
    globalThis.fetch = async () => ({ status: 200, ok: true, json: async () => [{ full_name: 'test/repo' }] });
    const { token } = await signDeviceJwt('d1b2c3d4e5f60718', {});

    const r = await fn.main(buildEvent(token, { github_login: 'octocat' }), {});

    assert.equal(r.statusCode, 500);
    const del = db.log.find((w) => w.kind === 'delete' && w.table === 'quota_changes');
    assert.ok(del, '应补偿删除审计门闸行,使该 github_login 可重试');
});

test('redeem:幂等预检命中 jsonText 过滤 → 409', async () => {
    const db = buildFakeDb();
    // 让 quota_changes 的 select 返回一条历史记录
    const origFrom = db.from.bind(db);
    db.from = (table) => {
        const b = origFrom(table);
        if (table === 'quota_changes') {
            const origThen = b.then.bind(b);
            b.then = (resolve, reject) => {
                // 仅拦截 select(无 insert/update/delete 标记)的预检
                if (!b._insertData && !b._updateData && !b._isDelete) {
                    return resolve({ data: [{ id: 1 }], error: null });
                }
                return origThen(resolve, reject);
            };
        }
        return b;
    };
    fakeDbHolder.db = db;
    globalThis.fetch = async () => ({ status: 200, ok: true, json: async () => [{ full_name: 'test/repo' }] });
    const { token } = await signDeviceJwt('e1b2c3d4e5f60718', {});

    const r = await fn.main(buildEvent(token, { github_login: 'octocat' }), {});

    assert.equal(r.statusCode, 409);
    assert.equal(JSON.parse(r.body).code, 'ALREADY_REDEEMED');
});

// ===== 全局校验预算(STAR_CHECK_HOURLY_LIMIT,实例内滑动窗口) =====

test('预算耗尽:第 N+1 个不同 login → 429 STAR_CHECK_RATE_LIMITED,且不消耗 GitHub 调用', async () => {
    const gh = require('../device-auth/lib/github');
    const db = buildFakeDb();
    fakeDbHolder.db = db;
    process.env.STAR_CHECK_HOURLY_LIMIT = '1';
    gh._resetStarCheckBudget();
    globalThis.fetch = async () => ({ status: 200, ok: true, json: async () => [{ full_name: 'test/repo' }] });

    // login A:预算内 → 正常兑换,消耗 1/1
    const t1 = await signDeviceJwt('f1b2c3d4e5f60718', {});
    const r1 = await fn.main(buildEvent(t1.token, { github_login: 'budget-a' }), {});
    assert.equal(r1.statusCode, 200, r1.body);

    // login B:换一台设备(per-device 60s LRU 不拦),预算已耗尽 → 429,
    // 且 fetch 未被调用(预算门闸在 GitHub 调用之前)
    let fetchCalled = 0;
    globalThis.fetch = async () => { fetchCalled += 1; return { status: 200, ok: true, json: async () => [] }; };
    const t2 = await signDeviceJwt('f2b2c3d4e5f60718', {});
    const r2 = await fn.main(buildEvent(t2.token, { github_login: 'budget-b' }), {});
    assert.equal(r2.statusCode, 429, r2.body);
    assert.equal(JSON.parse(r2.body).code, 'STAR_CHECK_RATE_LIMITED');
    assert.equal(fetchCalled, 0, '预算拒绝必须发生在 GitHub 调用之前');

    delete process.env.STAR_CHECK_HOURLY_LIMIT;
    gh._resetStarCheckBudget();
});

test('预算门闸在幂等预检之后:已兑换 login 重试返回 409 而非 429', async () => {
    const gh = require('../device-auth/lib/github');
    const db = buildFakeDb();
    // 幂等预检直接命中历史记录 → 409 ALREADY_REDEEMED
    const origFrom = db.from.bind(db);
    db.from = (table) => {
        const b = origFrom(table);
        if (table === 'quota_changes') {
            const origThen = b.then.bind(b);
            b.then = (resolve, reject) => {
                if (!b._insertData && !b._updateData && !b._isDelete) {
                    return resolve({ data: [{ id: 1 }], error: null });
                }
                return origThen(resolve, reject);
            };
        }
        return b;
    };
    fakeDbHolder.db = db;
    process.env.STAR_CHECK_HOURLY_LIMIT = '1';
    gh._resetStarCheckBudget();
    globalThis.fetch = async () => { fetchCalls += 1; return { status: 200, ok: true, json: async () => [{ full_name: 'test/repo' }] }; };
    let fetchCalls = 0;

    const t3 = await signDeviceJwt('f3b2c3d4e5f60718', {});
    const r = await fn.main(buildEvent(t3.token, { github_login: 'budget-c' }), {});
    assert.equal(r.statusCode, 409);
    assert.equal(JSON.parse(r.body).code, 'ALREADY_REDEEMED');
    assert.equal(fetchCalls, 0, '幂等 409 不应走到 GitHub 调用');

    delete process.env.STAR_CHECK_HOURLY_LIMIT;
    gh._resetStarCheckBudget();
});

test.after(() => {
    globalThis.fetch = ORIGINAL_FETCH;
});
