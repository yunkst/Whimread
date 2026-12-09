/**
 * 2026-09 admin 余额加额度事故回归测试(容器版)
 *
 * 事故根因:CloudBase PG 控制面 ExecutePGSql 对数值列也以字符串返回,
 * admin-console repo 层透传 quota_balance,路由层 "6" + 1000 → "61000"。
 * 本文件锁定修复契约:
 *   ① repo 层归一(数值列 Number,布尔列 boolean)
 *   ② 真 repo + 字符串形态 fake db 的端到端 grant 算术正确
 * 容器迁移后 repo 的 raw SQL 已全部改为 builder 操作;fake db 同步改为
 * builder 形态,并断言 update 走 representation(命中行数 / 乐观锁语义)。
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');

process.env.ADMIN_JWT_SECRET = 'test-secret-for-unit-tests-only';

const repo = require('../admin-console/lib/repo');
const session = require('../admin-console/lib/session');

// ============================================================
// repo 层归一(防回归第一道闸)
// ============================================================

test('repo.getDevice:数值列从字符串归一为 number,布尔列归一为 boolean', async () => {
    const db = {
        from() {
            const obj = {
                select() { return obj; },
                eq() { return obj; },
                async single() {
                    return {
                        data: {
                            android_id: 'a1b2c3d4e5f60718',
                            quota_balance: '6',          // ExecutePGSql 实际形态
                            total_consumed: '3',
                            status: 'active',
                            attestation_trusted: 'true',  // ExecutePGSql 实际形态
                            last_seen_at: null,
                            created_at: '2026-01-01T00:00:00Z',
                            updated_at: '2026-09-09T00:00:00Z',
                        },
                        error: null,
                    };
                },
            };
            return obj;
        },
    };
    const d = await repo.getDevice(db, 'a1b2c3d4e5f60718');
    assert.equal(d.quota_balance, 6);
    assert.equal(typeof d.quota_balance, 'number');
    assert.equal(d.total_consumed, 3);
    assert.equal(d.attestation_verified, true);
    assert.equal(typeof d.attestation_verified, 'boolean');
});

test('repo.listDevices:items 中的数值列归一为 number(count 走 countOnly)', async () => {
    const db = makeMinimalDb({
        deviceRows: [
            { android_id: 'a', quota_balance: '6', total_consumed: '0', status: 'active',
              last_seen_at: null, created_at: '2026-01-01', updated_at: '2026-01-01' },
            { android_id: 'b', quota_balance: '106', total_consumed: '50', status: 'active',
              last_seen_at: null, created_at: '2026-01-01', updated_at: '2026-01-01' },
        ],
        countTotal: '2',
    });
    const r = await repo.listDevices(db, { page: 1, pageSize: 20 });
    assert.equal(r.total, 2);
    assert.strictEqual(r.items[0].quota_balance, 6);   // 必须 number,字符串 '6' 不行(松散等会漏)
    assert.strictEqual(typeof r.items[0].quota_balance, 'number');
    assert.strictEqual(r.items[1].total_consumed, 50);
});

test('repo.toNum/toBool 直接契约', () => {
    assert.equal(repo.toNum('6'), 6);
    assert.equal(repo.toNum(null), null);
    assert.equal(repo.toNum(undefined), null);
    assert.equal(repo.toNum(0), 0);
    assert.equal(repo.toBool('true'), true);
    assert.equal(repo.toBool('false'), false);
    assert.equal(repo.toBool(true), true);
    assert.equal(repo.toBool(false), false);
});

// ============================================================
// 端到端 grant:复刻事故现场 余额=6(字符串) + grant 1000
// ============================================================

/** 最小 builder 形态 fake(getDevice/listDevices 用) */
function makeMinimalDb({ deviceRows, countTotal }) {
    return {
        from(table) {
            const b = {
                _table: table, _select: null, _filters: [], _single: false,
                _countOnly: false, _limit: null, _offset: null, _order: null,
                select(c) { this._select = c; return this; },
                eq(col, val) { this._filters.push({ op: 'eq', col, val }); return this; },
                gt() { return this; }, gte() { return this; },
                lt() { return this; }, lte() { return this; },
                is() { return this; }, in() { return this; }, like() { return this; },
                jsonText() { return this; }, neq() { return this; },
                order(col, opts) { this._order = { col, ascending: (opts && opts.ascending) !== false }; return this; },
                limit(n) { this._limit = n; return this; },
                offset(n) { this._offset = n; return this; },
                countOnly() { this._countOnly = true; return this; },
                single() { this._single = true; return this; },
                insert() { return this; }, update() { return this; }, delete() { return this; },
                async then(resolve) {
                    if (this._countOnly) {
                        return resolve({ data: [{ total: countTotal }], error: null });
                    }
                    if (this._single) {
                        return resolve({ data: deviceRows[0], error: null });
                    }
                    return resolve({ data: deviceRows, error: null });
                },
            };
            return b;
        },
    };
}

/**
 * 端到端 grant 用 fake:builder 形态,数值列全部以字符串返回(ExecutePGSql 事故形态)。
 * update 命中判定与 representation 行为对齐数据面实现。
 */
function makePgLikeDb(deviceRow, adminRow) {
    const updates = [];   // {table, row}
    const inserts = [];   // {table, data}
    let granted = false;
    const newUpdatedAt = '2026-09-09T01:00:00Z';
    const db = {
        from(table) {
            const b = {
                _table: table,
                _select: null,
                _filters: [],
                _single: false,
                _countOnly: false,
                _limit: null, _offset: null, _order: null,
                _insertData: null,
                _updateData: null,
                select(c) { this._select = c; return this; },
                eq(col, val) { this._filters.push({ op: 'eq', col, val }); return this; },
                gt() { return this; }, gte() { return this; },
                lt() { return this; }, lte() { return this; },
                is() { return this; }, in() { return this; }, like() { return this; },
                jsonText() { return this; }, neq() { return this; },
                order(col, opts) { this._order = { col, ascending: (opts && opts.ascending) !== false }; return this; },
                limit(n) { this._limit = n; return this; },
                offset(n) { this._offset = n; return this; },
                countOnly() { this._countOnly = true; return this; },
                single() { this._single = true; return this; },
                insert(data) { this._insertData = data; return this; },
                update(data) { this._updateData = data; return this; },
                delete() { return this; },
                async then(resolve, reject) {
                    if (this._insertData) {
                        inserts.push({ table: this._table, data: this._insertData });
                        return resolve({ data: null, error: null });
                    }
                    if (this._updateData) {
                        updates.push({ table: this._table, row: this._updateData });
                        if (this._table === 'devices') granted = true;
                        // representation:devices 返回更新后的行;其余表返回 1 行占位
                        const rows = this._table === 'devices'
                            ? [{ quota_balance: granted ? 1006 : deviceRow.quota_balance,
                                 updated_at: newUpdatedAt, status: 'active' }]
                            : [{}];
                        return resolve({ data: rows, error: null, raw: { affectedRows: rows.length } });
                    }
                    if (this._countOnly) {
                        return resolve({ data: [{ total: '1' }], error: null });
                    }
                    if (this._table === 'device_jwts') {
                        return resolve({ data: [{ total: '0' }], error: null });
                    }
                    if (this._single) {
                        const row = this._table === 'admins' ? adminRow : deviceRow;
                        return resolve({ data: row, error: null });
                    }
                    const row = this._table === 'admins' ? adminRow : deviceRow;
                    return resolve({ data: [row], error: null });
                },
            };
            return b;
        },
    };
    return { db, updates, inserts };
}

function authedEvent(method, pathWithPrefix, extra = {}) {
    const token = session.signAccessToken('admin', 0);
    return {
        httpMethod: method,
        path: pathWithPrefix,
        headers: { authorization: `Bearer ${token}` },
        ...extra,
    };
}

test('grant amount=1000 + DB 返回余额="6"(字符串)→ 落库 1006,不是 61000', async () => {
    const fn = require('../admin-console/fn');
    const { db, updates, inserts } = makePgLikeDb(
        {
            android_id: 'a1b2c3d4e5f60718',
            quota_balance: '6',
            total_consumed: '0',
            status: 'active',
            attestation_trusted: 'true',
            last_seen_at: null,
            created_at: '2026-09-01T00:00:00Z',
            updated_at: '2026-09-09T00:00:00Z',
        },
        { username: 'admin', session_version: '0', disabled: 'false' },
    );
    fn.__setDeps({ db, repo });   // 真 repo + 字符串形态 fake db

    const r = await fn.main(authedEvent('POST', '/admin/api/devices/a1b2c3d4e5f60718/quota', {
        body: JSON.stringify({
            action: 'grant', amount: 1000, note: '回归测试',
            expected_updated_at: '2026-09-09T00:00:00Z',
        }),
    }), {});

    assert.equal(r.statusCode, 200, `响应非 200: ${r.body}`);
    const body = JSON.parse(r.body);
    assert.equal(body.quota_balance, 1006, '响应余额应为 1006,事故现场是 61000');
    const deviceUpdate = updates.find((u) => u.table === 'devices');
    assert.ok(deviceUpdate, '应发一次 devices UPDATE');
    assert.strictEqual(deviceUpdate.row.quota_balance, 1006, 'UPDATE quota_balance 应为数字 1006');

    const audit = inserts.find((x) => x.table === 'admin_audit_logs');
    const change = inserts.find((x) => x.table === 'quota_changes');
    assert.equal(audit.data.action, 'quota_grant');
    const detail = JSON.parse(audit.data.detail);
    assert.equal(detail.before, 6);          // 归一后的数字,不是 "6"
    assert.equal(detail.after, 1006);
    assert.equal(detail.amount, 1000);
    assert.equal(change.data.change_amount, 1000);
    assert.equal(change.data.balance_after, 1006);
});

test('grant amount=1000 + DB 返回余额=6(已经是数字)→ 结果一致', async () => {
    const fn = require('../admin-console/fn');
    const { db, updates } = makePgLikeDb(
        {
            android_id: 'a1b2c3d4e5f60718',
            quota_balance: 6,           // 防御性测试:即便 DB 已经归一,结果仍正确
            total_consumed: 0,
            status: 'active',
            attestation_trusted: true,
            last_seen_at: null,
            created_at: '2026-09-01T00:00:00Z',
            updated_at: '2026-09-09T00:00:00Z',
        },
        { username: 'admin', session_version: '0', disabled: 'false' },
    );
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('POST', '/admin/api/devices/a1b2c3d4e5f60718/quota', {
        body: JSON.stringify({
            action: 'grant', amount: 1000,
            expected_updated_at: '2026-09-09T00:00:00Z',
        }),
    }), {});
    assert.equal(r.statusCode, 200);
    assert.strictEqual(updates.find((u) => u.table === 'devices').row.quota_balance, 1006);
});

test('grant 乐观锁失配(expected_updated_at 不匹配)→ 409 CONCURRENT_MODIFY', async () => {
    const fn = require('../admin-console/fn');
    const { db } = makePgLikeDb(
        {
            android_id: 'a1b2c3d4e5f60718',
            quota_balance: 6, total_consumed: 0, status: 'active', attestation_trusted: true,
            last_seen_at: null, created_at: '2026-09-01T00:00:00Z',
            updated_at: '2026-09-09T00:00:00Z',
        },
        { username: 'admin', session_version: '0', disabled: 'false' },
    );
    // 让 update 零命中(representation 空数组)——模拟乐观锁失配
    const origFrom = db.from.bind(db);
    db.from = (table) => {
        const b = origFrom(table);
        if (table === 'devices') {
            const origThen = b.then.bind(b);
            b.then = (resolve, reject) => {
                if (b._updateData) {
                    return resolve({ data: [], error: null, raw: { affectedRows: 0 } });
                }
                return origThen(resolve, reject);
            };
        }
        return b;
    };
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('POST', '/admin/api/devices/a1b2c3d4e5f60718/quota', {
        body: JSON.stringify({
            action: 'grant', amount: 1000,
            expected_updated_at: '2020-01-01T00:00:00Z',   // 过期时间戳 → 失配
        }),
    }), {});
    assert.equal(r.statusCode, 409);
    assert.equal(JSON.parse(r.body).code, 'CONCURRENT_MODIFY');
});
