/**
 * app-release(容器版)publish 写库契约测试
 *
 * 原云函数版是单条 CTE 多语句事务;数据面不支持,拆为带补偿的 4 步序列
 * (INSERT inactive → files 批插 → 激活 → 退役旧版)。本文件锁定:
 *   - 正常路径的步骤顺序与数据
 *   - files 插入失败 → 补偿删除版本行
 *   - latest 查询用 in+order+limit+single
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');

process.env.PUBLISH_API_TOKEN = 'test-token';

const path = require('node:path');
const dbModulePath = path.resolve(__dirname, '../common/db.ts');
const fakeDbHolder = { db: null };

// 正式注入点(替代旧 require.cache 路径 hack)
require('../common/db').setDbFactory(() => fakeDbHolder.db);

;

const fn = require('../app-release/fn');

function makeFakeDb({ filesInsertError = null, existingRows = [] } = {}) {
    const log = [];
    let releaseId = 100;
    const releases = [...existingRows];
    const db = {
        log,
        from(table) {
            const b = {
                _table: table,
                _select: null, _filters: [], _single: false, _countOnly: false,
                _limit: null, _offset: null, _order: null,
                _insertData: null, _updateData: null, _isDelete: false,
                select(c) { this._select = c; return this; },
                eq(col, val) { this._filters.push({ op: 'eq', col, val }); return this; },
                neq(col, val) { this._filters.push({ op: 'neq', col, val }); return this; },
                gt() { return this; }, gte() { return this; }, lt() { return this; }, lte() { return this; },
                is() { return this; },
                in(col, val) { this._filters.push({ op: 'in', col, val }); return this; },
                like() { return this; }, jsonText() { return this; },
                order(col, opts) { this._order = { col, ascending: (opts && opts.ascending) !== false }; return this; },
                limit(n) { this._limit = n; return this; },
                offset(n) { this._offset = n; return this; },
                countOnly() { this._countOnly = true; return this; },
                single() { this._single = true; return this; },
                insert(data) { this._insertData = data; return this; },
                update(data) { this._updateData = data; return this; },
                delete() { this._isDelete = true; return this; },
                async then(resolve) {
                    if (this._insertData) {
                        log.push({ kind: 'insert', table: this._table, row: this._insertData });
                        if (this._table === 'app_releases') {
                            const id = releaseId++;
                            releases.push({ id, ...this._insertData });
                            return resolve({ data: [{ id }], error: null });
                        }
                        if (filesInsertError && this._table === 'app_release_files') {
                            return resolve({ data: null, error: filesInsertError });
                        }
                        return resolve({ data: null, error: null });
                    }
                    if (this._updateData) {
                        log.push({ kind: 'update', table: this._table, row: this._updateData, filters: this._filters });
                        return resolve({ data: null, error: null, raw: { affectedRows: 1 } });
                    }
                    if (this._isDelete) {
                        log.push({ kind: 'delete', table: this._table });
                        return resolve({ data: null, error: null, raw: { affectedRows: 1 } });
                    }
                    if (this._countOnly) {
                        return resolve({ data: [{ total: releases.length }], error: null });
                    }
                    if (this._table === 'app_releases') {
                        // latest 查询:single → 返回最新 active 行
                        log.push({ kind: 'select', table, filters: this._filters,
                                   _order: this._order, _limit: this._limit });
                        return resolve({ data: releases[releases.length - 1] || null, error: null });
                    }
                    if (this._table === 'app_release_files') {
                        return resolve({ data: [], error: null });
                    }
                    return resolve({ data: null, error: null });
                },
            };
            return b;
        },
    };
    return db;
}

const PUB = {
    version: '3.0.0-preview.9',
    versionCode: 109,
    channel: 'preview',
    changelog: '迁移发布',
    forceUpdate: false,
    files: [{
        abi: 'arm64-v8a',
        filename: 'app-arm64.apk',
        size: 93100000,
        sha256: 'a'.repeat(64),
        storageKey: 'app-releases/3.0.0-preview.9/app-arm64.apk',
        storageUrl: 'https://bucket.cos.ap-shanghai.myqcloud.com/app-releases/3.0.0-preview.9/app-arm64.apk',
    }],
};

function publishEvent() {
    return {
        httpMethod: 'POST',
        path: '/api/admin/app/releases/publish',
        headers: { 'x-api-token': 'test-token', 'content-type': 'application/json' },
        body: JSON.stringify(PUB),
    };
}

test('publish:inactive 插入 → files 批插 → 激活 → 退役旧版,顺序正确', async () => {
    const db = makeFakeDb();
    fakeDbHolder.db = db;

    const r = await fn.main(publishEvent(), {});
    assert.equal(r.statusCode, 200, r.body);
    const body = JSON.parse(r.body);
    assert.equal(body.releaseId, 100);

    const kinds = db.log.map((w) => `${w.kind}:${w.table}`);
    assert.deepEqual(kinds, [
        'insert:app_releases',
        'insert:app_release_files',
        'update:app_releases',   // 激活新版本
        'update:app_releases',   // 退役旧版本
    ]);

    // 版本行以 inactive 落库,激活是独立一步
    assert.equal(db.log[0].row.is_active, false);
    assert.equal(db.log[0].row.channel, 'preview');
    // files 行带 release_id 外键
    assert.equal(db.log[1].row[0].release_id, 100);
    // 激活针对新 id;退役排除新 id
    const activate = db.log[2];
    assert.deepEqual(activate.row, { is_active: true });
    assert.ok(activate.filters.some((f) => f.op === 'eq' && f.col === 'id' && f.val === 100));
    const deactivate = db.log[3];
    assert.deepEqual(deactivate.row, { is_active: false });
    assert.ok(deactivate.filters.some((f) => f.op === 'neq' && f.col === 'id' && f.val === 100));
    assert.ok(deactivate.filters.some((f) => f.op === 'eq' && f.col === 'channel' && f.val === 'preview'));
});

test('publish:files 插入失败 → 补偿删除版本行 + 500', async () => {
    const db = makeFakeDb({ filesInsertError: new Error('insert failed') });
    fakeDbHolder.db = db;

    const r = await fn.main(publishEvent(), {});
    assert.equal(r.statusCode, 500);
    assert.ok(db.log.some((w) => w.kind === 'delete' && w.table === 'app_releases'),
        '应补偿删除 inactive 版本行');
});

test('publish:token 错误 → 401,零 DB 调用', async () => {
    const db = makeFakeDb();
    fakeDbHolder.db = db;

    const r = await fn.main({
        httpMethod: 'POST',
        path: '/api/admin/app/releases/publish',
        headers: { 'x-api-token': 'wrong' },
        body: JSON.stringify(PUB),
    }, {});
    assert.equal(r.statusCode, 401);
    assert.equal(db.log.length, 0);
});

test('latest:in(stable,preview) + order published_at desc + limit 1', async () => {
    const db = makeFakeDb();
    fakeDbHolder.db = db;

    const r = await fn.main({
        httpMethod: 'GET',
        path: '/api/v1/app/releases/latest',
        queryStringParameters: { channel: 'preview' },
    }, {});
    assert.equal(r.statusCode, 200);
    const sel = db.log.find((w) => w.kind === 'select');
    assert.ok(sel, '应有 app_releases 查询');
    const inFilter = sel.filters.find((f) => f.op === 'in');
    assert.deepEqual(inFilter.val, ['stable', 'preview']);
    assert.equal(sel._order.col, 'published_at');
    assert.equal(sel._limit, 1);
});
