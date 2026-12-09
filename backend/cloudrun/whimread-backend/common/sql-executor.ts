/**
 * SQL 执行器(云托管版):rdb/rest HTTP API / PG 直连 / TC3 控制面 三模式
 *
 * 选择逻辑(env 决定,启动时固定,优先级从高到低):
 *   1. PG_CONNECTION_STRING 存在 → node-postgres 连接池直连 CloudBase PG
 *   2. TCB_API_KEY + TCB_ENV_ID 存在 → CloudBase 官方数据面 rdb/rest HTTP API
 *      (Authorization: Bearer <服务端 API Key> 映射 service_role 绕过 RLS;
 *       结构化 op 映射 postgREST 语法,返回原生 JSON 类型,无 SQL 注入面)
 *   3. 都没有 → 回落 tcb-admin.js 的 TC3 签名 ExecutePGSql
 *      (需要 TENCENTCLOUD_SECRETID/SECRETKEY 长期密钥,云托管不会像 SCF
 *       那样自动注入运行时凭据)
 *
 * 统一返回形状:
 *   { rows: object[], fields: string[], rowCount, affectedRows, executionTimeMs }
 *
 * rdb/rest 支持的 builder 形态(2026-09 全函数迁移扩展):
 *   - 过滤:eq / neq / gt / gte / lt / lte / is(null) / in / like(PG % 风格,自动转 *) /
 *     jsonText(col, key, val)(JSONB col->>'key' 过滤)
 *   - select:order / limit / offset / single
 *   - insert / update / delete:一律 Prefer return=representation,
 *     rowCount = 实际命中行数(乐观锁 / 一次性门闸语义依赖它);带 .select() 时只回传指定列
 *   - countOnly():Prefer count=exact,Content-Range 解析总行数
 *
 * ⚠️ [Skill: sensitive-runtime-data-protection] 不 echo 连接串 / 凭据到日志。
 */

'use strict';

export {};

let _pgPool: any = null;

function pgPool() {
    if (_pgPool) return _pgPool;
    // 延迟 require:未配置 PG_CONNECTION_STRING 的部署不加载 pg
    const { Pool } = require('pg');
    const connectionString = process.env.PG_CONNECTION_STRING;
    const ssl = process.env.PG_SSL === 'true'
        ? { rejectUnauthorized: false }
        : undefined;
    // 共享租户 PG 连接数有限;单实例池上限压到 5,配合 MaxNum 扩容
    _pgPool = new Pool({
        connectionString,
        ssl,
        max: parseInt(process.env.PG_POOL_MAX || '5', 10),
        idleTimeoutMillis: 30_000,
        connectionTimeoutMillis: 10_000,
    });
    _pgPool.on('error', (e) => {
        // eslint-disable-next-line no-console
        console.error(`[error] pg pool idle client error: ${(e as Error).message}`);
    });
    return _pgPool;
}

async function executeSqlViaPg(sql) {
    const started = Date.now();
    const result = await pgPool().query(sql);
    return {
        rows: result.rows || [],
        fields: (result.fields || []).map((f) => f.name),
        rowCount: result.rowCount || 0,
        // UPDATE/DELETE 的命中行数在 pg 里也是 rowCount
        affectedRows: result.rowCount || 0,
        executionTimeMs: Date.now() - started,
    };
}

async function executeSqlViaTc3(sql) {
    const { executePGSql, rowsToObjects } = require('./tcb-admin');
    const raw = await executePGSql(sql);
    return {
        rows: rowsToObjects(raw),
        fields: raw.fields,
        rowCount: raw.rowCount,
        affectedRows: raw.affectedRows,
        executionTimeMs: raw.executionTimeMs,
        raw: raw.raw,
    };
}

/** 是否已配置 PG 直连 */
function useDirectPg() {
    return !!process.env.PG_CONNECTION_STRING;
}

/** 是否走 rdb/rest 数据面(有效服务端 API Key 存在且未配 PG 直连) */
function useRdbRest() {
    return !useDirectPg() && !!process.env.TCB_API_KEY && !!process.env.TCB_ENV_ID;
}

/** 缺凭据诊断(只报缺哪些名字,不含值) */
function missingDbCreds() {
    if (useDirectPg()) return [];
    if (useRdbRest()) return [];
    const missing: any[] = [];
    if (!process.env.TENCENTCLOUD_SECRETID) missing.push('TENCENTCLOUD_SECRETID');
    if (!process.env.TENCENTCLOUD_SECRETKEY) missing.push('TENCENTCLOUD_SECRETKEY');
    if (!process.env.TCB_ENV_ID) missing.push('TCB_ENV_ID');
    return missing;
}

/**
 * 执行 SQL,统一返回 { rows: object[], fields, rowCount, affectedRows }
 * @throws {Error} code: NO_CREDS / PG_SQL_FAILED / HTTP_ERROR / PG_DIRECT_FAILED
 */

// 测试注入点:替代旧的 require.cache 路径 hack(跨模块加载器不稳定)。
// setSqlExecutorOverride(async (sql) => ({...})) 后 executeSql 直接走它;传 null 还原。
let sqlExecutorOverride: null | ((sql: string) => Promise<any>) = null;
function setSqlExecutorOverride(fn) {
    sqlExecutorOverride = fn;
}

async function executeSql(sql) {
    if (sqlExecutorOverride) return sqlExecutorOverride(sql);
    if (useDirectPg()) {
        try {
            return await executeSqlViaPg(sql);
        } catch (e) {
            const err = new Error(`PG direct query failed: ${(e as Error).message}`);
            err.code = 'PG_DIRECT_FAILED';
            err.pgCode = (e as Error).code;
            throw err;
        }
    }
    return executeSqlViaTc3(sql);
}

// ---------- rdb/rest 数据面 ----------

/** postgREST in.(a,b) 值的引用规则:含保留字符的字符串加双引号 */
function inListValue(v) {
    if (typeof v === 'number' || typeof v === 'boolean') return String(v);
    const s = String(v);
    return /^[\w.:\-]*$/.test(s) ? s : `"${s.replace(/"/g, '\\"')}"`;
}

/** builder 过滤 → postgREST query 参数 */
function filterToParam(f) {
    const val = f.val;
    switch (f.op) {
        case 'eq': return [f.col, `eq.${String(val)}`];
        case 'neq': return [f.col, `neq.${String(val)}`];
        case 'gt': return [f.col, `gt.${String(val)}`];
        case 'gte': return [f.col, `gte.${String(val)}`];
        case 'lt': return [f.col, `lt.${String(val)}`];
        case 'lte': return [f.col, `lte.${String(val)}`];
        case 'is': return [f.col, `is.${val === null ? 'null' : String(val)}`];
        case 'in': {
            const vals = Array.isArray(val) ? val : [val];
            if (vals.length === 0) throw new Error('IN requires non-empty array');
            return [f.col, `in.(${vals.map(inListValue).join(',')})`];
        }
        case 'like': return [f.col, `like.${String(val).replace(/%/g, '*')}`];
        case 'jsonText': return [`${f.col}->>${f.key}`, `eq.${String(val)}`];
        default:
            throw new Error(`rdb/rest 不支持过滤算子: ${f.op}`);
    }
}

function buildFilterQs(qb) {
    const qs = new URLSearchParams();
    for (const f of qb._filters) {
        const [k, v] = filterToParam(f);
        qs.set(k, v);
    }
    return qs;
}

/** 写操作统一走 return=representation,拿真实命中行数(乐观锁 / 门闸语义) */
function representationHeaders(qb) {
    const h: any = { Prefer: 'return=representation' };
    if (qb._select && qb._select !== '*') {
        h.select = qb._select.split(',').map((c) => c.trim()).join(',');
    }
    return h;
}

function toRowsArray(body) {
    const list = Array.isArray(body) ? body : (body == null ? [] : [body]);
    return {
        rows: list,
        fields: list.length > 0 ? Object.keys(list[0]) : [],
        rowCount: list.length,
    };
}

async function throwGatewayError(res) {
    const text = await res.text().catch(() => '');
    let body: any = {};
    try { body = JSON.parse(text); } catch { /* 保持空对象 */ }
    const e = new Error(`rdb/rest ${res.status}: ${body.code || 'UNKNOWN'} ${body.message || text.slice(0, 200)}`);
    (e as any).code = 'PG_SQL_FAILED';
    (e as any).pgCode = body.code;
    (e as any).httpStatus = res.status;
    throw e;
}

/**
 * rdb/rest 数据面执行:直接消费 QueryBuilder 的结构化状态,不走 SQL 文本。
 */
async function executeRdbRestOp(qb) {
    const envId = process.env.TCB_ENV_ID;
    const base = `https://${envId}.api.tcloudbasegateway.com/v1/rdb/rest/${qb._table}`;
    const started = Date.now();

    if (qb._op === 'select') {
        const qs = buildFilterQs(qb);
        const cols = (qb._select && qb._select !== '*')
            ? qb._select.split(',').map((c) => c.trim()).join(',')
            : '*';
        qs.set('select', cols);
        if (qb._order) {
            qs.set('order', `${qb._order.col}.${qb._order.ascending ? 'asc' : 'desc'}`);
        }
        if (qb._limit != null) qs.set('limit', String(parseInt(qb._limit, 10)));
        if (qb._offset != null) qs.set('offset', String(parseInt(qb._offset, 10)));
        const res = await fetch(`${base}?${qs.toString()}`, {
            headers: { Authorization: `Bearer ${process.env.TCB_API_KEY}` },
        });
        if (!res.ok) await throwGatewayError(res);
        const payload = toRowsArray(await res.json());
        return { ...payload, affectedRows: 0, executionTimeMs: Date.now() - started };
    }

    if (qb._op === 'insert') {
        const qs = buildFilterQs(qb);
        const repr = representationHeaders(qb);
        const headers = {
            Authorization: `Bearer ${process.env.TCB_API_KEY}`,
            'Content-Type': 'application/json',
            Prefer: repr.Prefer,
        };
        if (repr.select) qs.set('select', repr.select);
        const res = await fetch(`${base}?${qs.toString()}`, {
            method: 'POST',
            headers,
            body: JSON.stringify(qb._insertData),
        });
        if (!res.ok) await throwGatewayError(res);
        const payload = toRowsArray(await res.json().catch(() => []));
        return { ...payload, affectedRows: payload.rowCount, executionTimeMs: Date.now() - started };
    }

    if (qb._op === 'update' || qb._op === 'delete') {
        const qs = buildFilterQs(qb);
        const repr = representationHeaders(qb);
        const headers = {
            Authorization: `Bearer ${process.env.TCB_API_KEY}`,
            'Content-Type': 'application/json',
            Prefer: repr.Prefer,
        };
        if (repr.select) qs.set('select', repr.select);
        const res = await fetch(`${base}?${qs.toString()}`, {
            method: qb._op === 'update' ? 'PATCH' : 'DELETE',
            headers,
            body: qb._op === 'update' ? JSON.stringify(qb._updateData) : undefined,
        });
        if (!res.ok) await throwGatewayError(res);
        const payload = toRowsArray(await res.json().catch(() => []));
        return { ...payload, affectedRows: payload.rowCount, executionTimeMs: Date.now() - started };
    }

    const e = new Error(`rdb/rest 不支持操作: ${qb._op}`);
    (e as Error).code = 'PG_SQL_FAILED';
    throw e;
}

/**
 * 计数(qb.countOnly() 时由 db.js 调用):Prefer count=exact,解析 Content-Range。
 * Content-Range 形如 "0-0/27" 或星号斜杠 27(网关不给 count 时退化为返回行数,注明近似)。
 */
async function executeRdbRestCount(qb) {
    const envId = process.env.TCB_ENV_ID;
    const base = `https://${envId}.api.tcloudbasegateway.com/v1/rdb/rest/${qb._table}`;
    const started = Date.now();
    const qs = buildFilterQs(qb);
    const cols = (qb._select && qb._select !== '*' && qb._select !== 'count(*)')
        ? qb._select.split(',').map((c) => c.trim())[0]
        : '*';
    qs.set('select', cols);
    qs.set('limit', '1');
    const res = await fetch(`${base}?${qs.toString()}`, {
        headers: {
            Authorization: `Bearer ${process.env.TCB_API_KEY}`,
            Prefer: 'count=exact',
        },
    });
    if (!res.ok) await throwGatewayError(res);
    const range = res.headers && typeof res.headers.get === 'function'
        ? res.headers.get('content-range') : null;
    let total: number | null = null;
    if (range && range.includes('/')) {
        const tail = range.split('/').pop();
        if (tail !== '*' && tail !== undefined) total = parseInt(tail, 10);
    }
    const list = await res.json().catch(() => []);
    const rows = Array.isArray(list) ? list : [list];
    if (total == null) total = rows.length; // 近似:网关未回 count
    return {
        rows: [{ total }],
        fields: ['total'],
        rowCount: 1,
        affectedRows: 0,
        executionTimeMs: Date.now() - started,
    };
}

/**
 * 结构化执行入口(db.js 在 rdb-rest 模式下调用,传 QueryBuilder 实例)
 */
async function executeOp(qb) {
    if (!useRdbRest()) {
        const e = new Error('executeOp 仅在 rdb/rest 模式可用');
        (e as Error).code = 'NO_CREDS';
        throw e;
    }
    if (qb._countOnly) return executeRdbRestCount(qb);
    return executeRdbRestOp(qb);
}

/** 优雅停机:关连接池(server.js 的 SIGTERM 处理里调用) */
async function closeDb() {
    if (_pgPool) {
        await _pgPool.end();
        _pgPool = null;
    }
}

export { executeSql, executeOp, useDirectPg, useRdbRest, missingDbCreds, closeDb, setSqlExecutorOverride };
