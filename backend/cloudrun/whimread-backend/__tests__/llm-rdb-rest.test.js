/**
 * rdb/rest 数据面执行器单元测试
 *
 * stub globalThis.fetch 捕获请求,通过 db facade 完整链路断言:
 *   - select:postgREST URL 构造(select 列表 / eq 过滤 / single 语义)
 *   - 过滤算子:eq 与 is.null
 *   - insert:POST + JSON body
 *   - update:PATCH + 过滤 query
 *   - 网关 4xx → 错误对象带 pgCode
 *   - 0 行 + single → NOT_FOUND
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');
const path = require('node:path');

process.env.TCB_API_KEY = 'test-api-key';
process.env.TCB_ENV_ID = 'test-env';
delete process.env.PG_CONNECTION_STRING;
delete process.env.TENCENTCLOUD_SECRETID;

// ---------- stub fetch ----------

const captured = [];
let responder = () => ({ ok: true, status: 200, json: async () => [], text: async () => '' });

const executorPath = path.resolve(__dirname, '../common/sql-executor.ts');
require.cache[executorPath] = {
    id: executorPath, filename: executorPath, loaded: true,
    exports: (() => {
        // 真模块的 executeRdbRestOp 逻辑需要 fetch;这里加载真源码但替换 fetch
        const Module = require('node:module');
        const real = new Module(executorPath, null);
        real.filename = executorPath;
        real.paths = Module._nodeModulePaths(path.resolve(__dirname, '..'));
        real.load(executorPath);
        return real.exports;
    })(),
};
globalThis.fetch = async (url, opts = {}) => {
    captured.push({ url: String(url), method: opts.method || 'GET', headers: opts.headers || {},
                    body: opts.body ? JSON.parse(opts.body) : null });
    return responder();
};

const { executeOp, useRdbRest } = require('../common/sql-executor');
const { getDb } = require('../common/db');
const db = getDb(null);

const BASE = 'https://test-env.api.tcloudbasegateway.com/v1/rdb/rest';

test.before(() => { assert.equal(useRdbRest(), true); });

test('select + eq 过滤:URL 构造正确', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 200, json: async () => [
        { quota_balance: 6, total_consumed: 0, status: 'active' },
    ] });
    const { data, error } = await db.from('devices')
        .select('quota_balance, total_consumed, status')
        .eq('android_id', 'a1b2c3d4e5f60718')
        .single();
    assert.equal(error, null);
    assert.deepEqual(data, { quota_balance: 6, total_consumed: 0, status: 'active' });
    assert.equal(captured.length, 1);
    const url = new URL(captured[0].url);
    assert.equal(`${url.origin}${url.pathname}`, `${BASE}/devices`);
    assert.equal(url.searchParams.get('select'), 'quota_balance,total_consumed,status');
    assert.equal(url.searchParams.get('android_id'), 'eq.a1b2c3d4e5f60718');
    assert.equal(captured[0].headers.Authorization, 'Bearer test-api-key');
});

test('select 0 行 + single → NOT_FOUND', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 200, json: async () => [] });
    const { data, error } = await db.from('devices').select('quota_balance').single();
    assert.equal(data, null);
    assert.equal(error.code, 'NOT_FOUND');
});

test('insert:POST + JSON body', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 201, json: async () => ({}) });
    const { error } = await db.from('quota_changes').insert({
        android_id: 'a1', change_amount: -3, reason: 'llm_call', balance_after: 3,
    });
    assert.equal(error, null);
    assert.equal(captured[0].method, 'POST');
    assert.equal(captured[0].body.change_amount, -3);
    assert.equal(captured[0].body.reason, 'llm_call');
});

test('update + is null 过滤:PATCH URL 正确', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 204, json: async () => ({}) });
    const { error } = await db.from('device_jwts')
        .update({ revoked_at: '2026-09-11T00:00:00.000Z' })
        .eq('jti', 'jwt-123')
        .is('revoked_at', null);
    assert.equal(error, null);
    assert.equal(captured[0].method, 'PATCH');
    const url = new URL(captured[0].url);
    assert.equal(`${url.origin}${url.pathname}`, `${BASE}/device_jwts`);
    assert.equal(url.searchParams.get('jti'), 'eq.jwt-123');
    assert.equal(url.searchParams.get('revoked_at'), 'is.null');
    assert.equal(captured[0].body.revoked_at, '2026-09-11T00:00:00.000Z');
});

test('网关 4xx → 错误对象带 pgCode,db 返回 error 而非抛出', async () => {
    captured.length = 0;
    responder = () => ({ ok: false, status: 401,
        json: async () => ({ code: 'INVALID_CREDENTIALS', message: 'Credentials are invalid.' }),
        text: async () => JSON.stringify({ code: 'INVALID_CREDENTIALS', message: 'Credentials are invalid.' }) });
    const { data, error } = await db.from('devices').select('quota_balance').single();
    assert.equal(data, null);
    assert.equal(error.code, 'PG_SQL_FAILED');
    assert.equal(error.pgCode, 'INVALID_CREDENTIALS');
});

test('executeOp 不支持的算子 → 明确报错', async () => {
    const b = db.from('devices');
    b.select('*');
    b._filters.push({ op: 'bogus', col: 'x', val: 1 });
    await assert.rejects(() => executeOp(b), /不支持过滤算子: bogus/);
});

test('范围/包含/模糊/JSONB 过滤 + 排序分页:URL 构造正确', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 200, json: async () => [] });
    const { error } = await db.from('feedback_reports')
        .select('id, title')
        .eq('kind', 'user_report')
        .in('status', ['open', 'closed'])
        .gte('created_at', '2026-09-01T00:00:00Z')
        .like('title', '%崩溃%')
        .jsonText('metadata', 'github_login', 'octocat')
        .order('created_at', { ascending: false })
        .limit(20)
        .offset(40);
    assert.equal(error, null);
    const url = new URL(captured[0].url);
    assert.equal(url.searchParams.get('kind'), 'eq.user_report');
    assert.equal(url.searchParams.get('status'), 'in.(open,closed)');
    assert.equal(url.searchParams.get('created_at'), 'gte.2026-09-01T00:00:00Z');
    assert.equal(url.searchParams.get('title'), 'like.%崩溃%'.replace(/%/g, '*'));
    assert.equal(url.searchParams.get('metadata->>github_login'), 'eq.octocat');
    assert.equal(url.searchParams.get('order'), 'created_at.desc');
    assert.equal(url.searchParams.get('limit'), '20');
    assert.equal(url.searchParams.get('offset'), '40');
});

test('update 带 select → Prefer representation + select 列,rowCount 取命中行数', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 200, json: async () => [{ quota_balance: 3 }] });
    const { data, error, raw } = await db.from('devices')
        .update({ quota_balance: 3 })
        .eq('android_id', 'a1')
        .select('quota_balance');
    assert.equal(error, null);
    assert.deepEqual(data, [{ quota_balance: 3 }]);
    assert.equal(raw.affectedRows, 1);
    assert.equal(captured[0].headers.Prefer, 'return=representation');
    const url = new URL(captured[0].url);
    assert.equal(url.searchParams.get('select'), 'quota_balance');
});

test('update 无命中 → representation 空数组,affectedRows=0', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 200, json: async () => [] });
    const { data, raw } = await db.from('devices')
        .update({ status: 'banned' })
        .eq('android_id', 'no-such-device');
    assert.deepEqual(data, null);
    assert.equal(raw.affectedRows, 0);
});

test('countOnly → Prefer count=exact,Content-Range 解析总数', async () => {
    captured.length = 0;
    responder = () => ({
        ok: true, status: 200,
        headers: { get: (k) => (k.toLowerCase() === 'content-range' ? '0-0/27' : null) },
        json: async () => [{ android_id: 'a1' }],
    });
    const { data, error } = await db.from('devices').eq('status', 'banned').countOnly();
    assert.equal(error, null);
    assert.deepEqual(data, [{ total: 27 }]);
    assert.equal(captured[0].headers.Prefer, 'count=exact');
    const url = new URL(captured[0].url);
    assert.equal(url.searchParams.get('status'), 'eq.banned');
    assert.equal(url.searchParams.get('limit'), '1');
});

test('countOnly 无 Content-Range → 退化为返回行数(近似)', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 200, json: async () => [] });
    const { data } = await db.from('devices').countOnly();
    assert.deepEqual(data, [{ total: 0 }]);
});

test('insert 返回 representation 行(写后 RETURNING 语义)', async () => {
    captured.length = 0;
    responder = () => ({ ok: true, status: 201, json: async () => [{ id: 7, created_at: '2026-09-12T00:00:00Z' }] });
    const { data, error } = await db.from('feedback_reports')
        .insert({ title: 't', status: 'open' })
        .select('id, created_at');
    assert.equal(error, null);
    assert.deepEqual(data, [{ id: 7, created_at: '2026-09-12T00:00:00Z' }]);
});
