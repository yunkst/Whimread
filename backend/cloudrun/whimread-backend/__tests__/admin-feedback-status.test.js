/**
 * admin-console 反馈状态修改(POST /feedback/:id/status)回归测试
 *
 * 锁定契约:
 *   - 合法状态(open|triaged|closed)→ 200,UPDATE 落 feedback_reports,审计 feedback_status(before→to)
 *   - 非法状态 → 400 VALIDATION_FAILED(zod 契约,契约与 feedback_reports CHECK 约束一致)
 *   - 报告不存在 → 404 NOT_FOUND(先查后改;UPDATE 零命中同样兜底 404)
 *   - 未登录 → 401(与其他业务路由一致,先 requireAdmin 再进业务分支)
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');

process.env.ADMIN_JWT_SECRET = 'test-secret-for-unit-tests-only';

const repo = require('../admin-console/lib/repo');
const session = require('../admin-console/lib/session');

const REPORT = {
    id: 7, device_id: 'a1b2c3d4e5f60718', kind: 'user_report', category: 'bug',
    title: '闪退', description: '打开就崩', steps: null, contact: null,
    app_version: '3.0.0+12', platform: 'android', device_model: 'Pixel 8',
    log_count: 0, status: 'open', created_at: '2026-09-12T00:00:00Z',
};
const ADMIN = { username: 'admin', session_version: '0', disabled: 'false' };

/**
 * builder 形态 fake:feedback_reports 的 single() 走报告行,update representation
 * 返回更新后的行;admin_audit_logs 捕获审计插入。updateHit=false 模拟零命中。
 */
function makeDb({ updateHit = true } = {}) {
    const updates = [];
    const inserts = [];
    const db = {
        from(table) {
            const b = {
                _table: table, _select: null, _filters: [], _single: false,
                _insertData: null, _updateData: null,
                select(c) { this._select = c; return this; },
                eq(col, val) { this._filters.push({ col, val }); return this; },
                gt() { return this; }, gte() { return this; }, lt() { return this; }, lte() { return this; },
                is() { return this; }, in() { return this; }, like() { return this; },
                jsonText() { return this; }, neq() { return this; },
                order() { return this; }, limit() { return this; }, offset() { return this; },
                countOnly() { return this; },
                single() { this._single = true; return this; },
                insert(data) { this._insertData = data; return this; },
                update(data) { this._updateData = data; return this; },
                delete() { return this; },
                async then(resolve) {
                    if (this._insertData) {
                        inserts.push({ table: this._table, data: this._insertData });
                        return resolve({ data: null, error: null });
                    }
                    if (this._updateData) {
                        updates.push({ table: this._table, row: this._updateData, filters: this._filters });
                        const rows = this._table === 'feedback_reports' && updateHit
                            ? [{ id: REPORT.id, status: this._updateData.status }]
                            : [];
                        return resolve({ data: rows, error: null, raw: { affectedRows: rows.length } });
                    }
                    if (this._single) {
                        if (this._table === 'admins') return resolve({ data: ADMIN, error: null });
                        if (this._table === 'feedback_reports') return resolve({ data: REPORT, error: null });
                        return resolve({ data: null, error: { code: 'NOT_FOUND' } });
                    }
                    return resolve({ data: [], error: null });
                },
            };
            return b;
        },
    };
    return { db, updates, inserts };
}

function authedEvent(body) {
    const token = session.signAccessToken('admin', 0);
    return {
        httpMethod: 'POST',
        path: '/admin/api/feedback/7/status',
        headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
        body: JSON.stringify(body),
    };
}

test('合法状态 triaged → 200,UPDATE status + 审计 feedback_status(before→to)', async () => {
    const fn = require('../admin-console/fn');
    const { db, updates, inserts } = makeDb();
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent({ status: 'triaged' }), {});
    assert.equal(r.statusCode, 200, `响应非 200: ${r.body}`);
    const body = JSON.parse(r.body);
    assert.deepEqual(body, { ok: true, id: 7, status: 'triaged' });

    const upd = updates.find((u) => u.table === 'feedback_reports');
    assert.ok(upd, '应发一次 feedback_reports UPDATE');
    assert.equal(upd.row.status, 'triaged');
    assert.ok(upd.filters.some((f) => f.col === 'id' && f.val === 7), 'UPDATE 应按 id=7 过滤');

    const audit = inserts.find((x) => x.table === 'admin_audit_logs');
    assert.ok(audit, '应写一条审计');
    assert.equal(audit.data.action, 'feedback_status');
    assert.equal(audit.data.target_type, 'feedback');
    assert.equal(audit.data.target_id, '7');
    const detail = JSON.parse(audit.data.detail);
    assert.equal(detail.before, 'open');
    assert.equal(detail.to, 'triaged');
});

test('非法状态 archived → 400 VALIDATION_FAILED,不触发 UPDATE / 审计', async () => {
    const fn = require('../admin-console/fn');
    const { db, updates, inserts } = makeDb();
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent({ status: 'archived' }), {});
    assert.equal(r.statusCode, 400);
    assert.equal(JSON.parse(r.body).code, 'VALIDATION_FAILED');
    assert.equal(updates.length, 0);
    assert.equal(inserts.length, 0);
});

test('报告不存在 → 404 NOT_FOUND,不触发 UPDATE', async () => {
    const fn = require('../admin-console/fn');
    const { db, updates } = makeDb();
    // single() 返回 NOT_FOUND → repo.getFeedback 返回 null
    db.from = ((orig) => (table) => {
        const b = orig(table);
        if (table === 'feedback_reports' && !b._updateData) {
            const origThen = b.then.bind(b);
            b.then = (resolve, reject) => origThen((res) => {
                if (res && res.data === REPORT) return resolve({ data: null, error: { code: 'NOT_FOUND' } });
                return resolve(res);
            }, reject);
        }
        return b;
    })(db.from.bind(db));
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent({ status: 'closed' }), {});
    assert.equal(r.statusCode, 404);
    assert.equal(JSON.parse(r.body).code, 'NOT_FOUND');
    assert.equal(updates.length, 0);
});

test('UPDATE 零命中(representation 空)→ 404 兜底', async () => {
    const fn = require('../admin-console/fn');
    const { db } = makeDb({ updateHit: false });
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent({ status: 'closed' }), {});
    assert.equal(r.statusCode, 404);
    assert.equal(JSON.parse(r.body).code, 'NOT_FOUND');
});

test('未登录 → 401(先于业务校验)', async () => {
    const fn = require('../admin-console/fn');
    const { db } = makeDb();
    fn.__setDeps({ db, repo });

    const r = await fn.main({
        httpMethod: 'POST', path: '/admin/api/feedback/7/status',
        headers: {}, body: JSON.stringify({ status: 'closed' }),
    }, {});
    assert.equal(r.statusCode, 401);
});
