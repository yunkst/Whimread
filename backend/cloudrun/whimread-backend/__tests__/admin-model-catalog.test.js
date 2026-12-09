/**
 * admin-console 模型目录(model_catalog)路由单测
 *
 * 覆盖:
 *   - 鉴权:无 access JWT → 401
 *   - GET /models 列表(ratio 升序,含 enabled=false)
 *   - POST /models 新增 + 审计;重复 id → 409;非法 ratio → 400
 *   - PUT /models/:id 更新;is_baseline 翻转两步(先清后置,全表仅一条 baseline)
 *   - DELETE baseline → 409 BASELINE_UNDELETABLE;非 baseline → 删除
 *   - POST /models/import merge/replace 两模式;格式校验;baseline 兜底
 *
 * fake db 为有状态 builder 形态(内存数组),只实现本路由用到的链。
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');

process.env.ADMIN_JWT_SECRET = 'test-secret-for-unit-tests-only';

const repo = require('../admin-console/lib/repo');
const session = require('../admin-console/lib/session');
const fn = require('../admin-console/fn');

/** 有状态内存 db:支持 model_catalog + admin_audit_logs + admins 的 builder 链 */
function makeCatalogDb(seedRows = []) {
    const ADMIN_ROW = { username: 'admin', session_version: '0', disabled: 'false', totp_enabled: 'false' };
    const state = {
        rows: seedRows.map((r) => ({ enabled: true, is_baseline: false, ...r })),
        audits: [],
    };

    function matches(row, filters) {
        return filters.every((f) => row[f.col] === f.val);
    }

    const db = {
        from(table) {
            const b = {
                _table: table,
                _select: null,
                _filters: [],
                _single: false,
                _order: null,
                _insertData: null,
                _updateData: null,
                _isDelete: false,
                select(c) { this._select = c; return this; },
                eq(col, val) { this._filters.push({ col, val }); return this; },
                gt() { return this; }, gte() { return this; },
                lt() { return this; }, lte() { return this; },
                is() { return this; }, in() { return this; }, like() { return this; },
                jsonText() { return this; }, neq() { return this; },
                order(col, opts) { this._order = { col, ascending: (opts && opts.ascending) !== false }; return this; },
                limit() { return this; }, offset() { return this; },
                countOnly() { return this; },
                single() { this._single = true; return this; },
                insert(data) { this._insertData = data; return this; },
                update(data) { this._updateData = data; return this; },
                delete() { this._isDelete = true; return this; },
                async then(resolve) {
                    if (this._table === 'admin_audit_logs') {
                        if (this._insertData) state.audits.push(this._insertData);
                        return resolve({ data: null, error: null });
                    }
                    if (this._table === 'admins') {
                        return this._single
                            ? resolve({ data: ADMIN_ROW, error: null })
                            : resolve({ data: [ADMIN_ROW], error: null });
                    }
                    if (this._table !== 'model_catalog') {
                        return resolve({ data: null, error: { code: 'UNKNOWN_TABLE' } });
                    }
                    if (this._insertData) {
                        const row = { ...this._insertData };
                        if (state.rows.some((r) => r.id === row.id)) {
                            return resolve({ data: null, error: { code: 'DUPLICATE_KEY' } });
                        }
                        state.rows.push(row);
                        return resolve({ data: [row], error: null });
                    }
                    if (this._updateData) {
                        const hits = state.rows.filter((r) => matches(r, this._filters));
                        for (const r of hits) Object.assign(r, this._updateData);
                        if (this._select) {
                            return resolve({ data: hits.map((r) => ({ ...r })), error: null });
                        }
                        return resolve({ data: null, error: null, raw: { affectedRows: hits.length } });
                    }
                    if (this._isDelete) {
                        const hits = state.rows.filter((r) => matches(r, this._filters));
                        state.rows = state.rows.filter((r) => !matches(r, this._filters));
                        if (this._select) return resolve({ data: hits.map((r) => ({ ...r })), error: null });
                        return resolve({ data: null, error: null });
                    }
                    let rows = state.rows.filter((r) => matches(r, this._filters)).map((r) => ({ ...r }));
                    if (this._order) {
                        const { col, ascending } = this._order;
                        rows.sort((x, y) => (ascending ? x[col] - y[col] : y[col] - x[col]));
                    }
                    if (this._single) {
                        return rows.length > 0
                            ? resolve({ data: rows[0], error: null })
                            : resolve({ data: null, error: { code: 'NOT_FOUND' } });
                    }
                    return resolve({ data: rows, error: null });
                },
            };
            return b;
        },
    };
    return { db, state };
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

const A = { id: 'm-flash', display_name: 'Flash', short_name: 'F', ratio: 1, is_baseline: true };
const B = { id: 'm-pro', display_name: 'Pro', short_name: 'P', ratio: 5 };

test('无 access JWT 访问 /models → 401', async () => {
    const { db } = makeCatalogDb([A, B]);
    fn.__setDeps({ db, repo });
    const r = await fn.main({ httpMethod: 'GET', path: '/admin/api/models', headers: {} }, {});
    assert.equal(r.statusCode, 401);
});

test('GET /models → ratio 升序,含 enabled=false 行', async () => {
    const { db, state } = makeCatalogDb([B, { ...A }, { ...B, id: 'm-off', ratio: 3, enabled: false }]);
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('GET', '/admin/api/models'), {});
    assert.equal(r.statusCode, 200, r.body);
    const { models } = JSON.parse(r.body);
    assert.deepEqual(models.map((m) => m.id), ['m-flash', 'm-off', 'm-pro']);
    assert.equal(models.find((m) => m.id === 'm-off').enabled, false);
    assert.equal(state.rows.length, 3);
});

test('POST /models 新增 + 审计;写后可查询', async () => {
    const { db, state } = makeCatalogDb([A]);
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('POST', '/admin/api/models', {
        body: JSON.stringify({ id: 'm-pro', display_name: 'Pro', short_name: 'P', ratio: 5 }),
    }), {});
    assert.equal(r.statusCode, 200, r.body);
    assert.equal(state.rows.length, 2);
    const audit = state.audits.find((a) => a.action === 'model_create');
    assert.ok(audit, '应写审计');
    assert.equal(audit.target_id, 'm-pro');
});

test('POST /models 重复 id → 409 MODEL_EXISTS;非法 ratio → 400', async () => {
    const { db } = makeCatalogDb([A]);
    fn.__setDeps({ db, repo });

    const dup = await fn.main(authedEvent('POST', '/admin/api/models', {
        body: JSON.stringify({ id: 'm-flash', ratio: 2 }),
    }), {});
    assert.equal(dup.statusCode, 409);
    assert.equal(JSON.parse(dup.body).code, 'MODEL_EXISTS');

    const bad = await fn.main(authedEvent('POST', '/admin/api/models', {
        body: JSON.stringify({ id: 'm-x', ratio: 0 }),
    }), {});
    assert.equal(bad.statusCode, 400);
    assert.equal(JSON.parse(bad.body).code, 'VALIDATION_FAILED');
});

test('PUT /models/:id 改倍率;is_baseline=true → 全表仅一条 baseline', async () => {
    const { db, state } = makeCatalogDb([A, B]);
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('PUT', '/admin/api/models/m-pro', {
        body: JSON.stringify({ ratio: 8, is_baseline: true }),
    }), {});
    assert.equal(r.statusCode, 200, r.body);
    const { model } = JSON.parse(r.body);
    assert.equal(model.ratio, 8);
    assert.equal(model.is_baseline, true);
    const baselines = state.rows.filter((m) => m.is_baseline === true);
    assert.equal(baselines.length, 1);
    assert.equal(baselines[0].id, 'm-pro');
    assert.equal(state.rows.find((m) => m.id === 'm-flash').is_baseline, false);
});

test('DELETE baseline → 409 BASELINE_UNDELETABLE;非 baseline → 删除成功', async () => {
    const { db, state } = makeCatalogDb([A, B]);
    fn.__setDeps({ db, repo });

    const delBaseline = await fn.main(authedEvent('DELETE', '/admin/api/models/m-flash'), {});
    assert.equal(delBaseline.statusCode, 409);
    assert.equal(JSON.parse(delBaseline.body).code, 'BASELINE_UNDELETABLE');

    const del = await fn.main(authedEvent('DELETE', '/admin/api/models/m-pro'), {});
    assert.equal(del.statusCode, 200, del.body);
    assert.equal(state.rows.length, 1);
    assert.equal(state.rows[0].id, 'm-flash');
});

test('POST /models/import merge → upsert 命中行,不删除集合外旧行', async () => {
    const { db, state } = makeCatalogDb([A, B]);
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('POST', '/admin/api/models/import', {
        body: JSON.stringify({
            mode: 'merge',
            config: {
                baseline: 'm-flash',
                models: [
                    { id: 'm-flash', display_name: 'Flash v2', ratio: 1 },
                    { id: 'm-new', display_name: 'New', ratio: 3 },
                ],
            },
        }),
    }), {});
    assert.equal(r.statusCode, 200, r.body);
    assert.deepEqual(state.rows.map((m) => m.id).sort(), ['m-flash', 'm-new', 'm-pro'], 'merge 不删 m-pro');
    assert.equal(state.rows.find((m) => m.id === 'm-flash').display_name, 'Flash v2');
    assert.equal(state.rows.filter((m) => m.is_baseline === true).length, 1);
});

test('POST /models/import replace → 删除集合外旧行', async () => {
    const { db, state } = makeCatalogDb([A, B]);
    fn.__setDeps({ db, repo });

    const r = await fn.main(authedEvent('POST', '/admin/api/models/import', {
        body: JSON.stringify({
            mode: 'replace',
            config: {
                baseline: 'm-x',
                models: [{ id: 'm-x', display_name: 'X', ratio: 1 }],
            },
        }),
    }), {});
    assert.equal(r.statusCode, 200, r.body);
    assert.deepEqual(state.rows.map((m) => m.id), ['m-x']);
    assert.equal(state.rows[0].is_baseline, true);
});

test('POST /models/import:baseline 未命中 → 兜底最便宜;空 models → 400', async () => {
    const { db } = makeCatalogDb([A]);
    fn.__setDeps({ db, repo });

    const fallback = await fn.main(authedEvent('POST', '/admin/api/models/import', {
        body: JSON.stringify({
            config: {
                baseline: 'nope',
                models: [{ id: 'm-b', ratio: 9 }, { id: 'm-a', ratio: 1 }],
            },
        }),
    }), {});
    assert.equal(fallback.statusCode, 200);
    assert.equal(JSON.parse(fallback.body).baseline, 'm-a', 'baseline 兜底为第一项');

    const empty = await fn.main(authedEvent('POST', '/admin/api/models/import', {
        body: JSON.stringify({ config: { baseline: 'x', models: [] } }),
    }), {});
    assert.equal(empty.statusCode, 400);
});
