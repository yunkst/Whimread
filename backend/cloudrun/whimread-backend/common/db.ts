/**
 * CloudBase PG 客户端(云托管版)
 *
 * 实现:链式 Builder 包装 sql-executor(PG 直连连接池 / TC3 ExecutePGSql 双模式,
 * 见 sql-executor.js)。SQL 构造逻辑与云函数版完全一致,便于 diff 审查。
 *
 * 调用方契约(与原 stub 一致):
 *   const { data, error } = await db.from('table').select('cols').eq('col', val).single();
 *   const { data, error } = await db.from('table').select('cols').eq('col', val).order('col', { ascending: false }).limit(1).single();
 *   const { error } = await db.from('table').insert({...});
 *   const { error } = await db.from('table').update({...}).eq('col', val);
 *
 * 错误码语义:
 *   - NOT_FOUND    .single() 查询无结果
 *   - PG_SQL_FAILED / PG_DIRECT_FAILED  PG 报错(列名错、约束冲突、权限拒绝 等)
 *   - NO_CREDS     运行时缺凭据(既无 PG_CONNECTION_STRING 也无 TENCENTCLOUD_* 密钥)
 *   - HTTP_ERROR   网络失败 / 控制面 5xx
 *
 * ⚠️ [Skill: cloudbase-code-review] 不在响应里 echo SQL / 凭据;db.from()
 *    返回的对象里 columns 都由调用方显式传入,避免 SELECT * 误伤 RLS / 性能。
 */

'use strict';

export {};

const { executeSql, executeOp, useRdbRest } = require('./sql-executor');

const OP_SELECT = 'select';
const OP_INS = 'insert';
const OP_UPD = 'update';
const OP_DEL = 'delete';

/** builder 过滤条件 */
interface DbFilter {
    op: 'eq' | 'neq' | 'gt' | 'gte' | 'lt' | 'lte' | 'is' | 'in' | 'like' | 'jsonText';
    col: string;
    val?: unknown;
    key?: string;
}
type DbRow = Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any

// op -> SQL 模板里的列占位符
function quoteIdent(name: string): string {
    // 简单白名单:字母/数字/下划线/点(支持 schema.table)
    if (!/^[a-zA-Z_][a-zA-Z0-9_.]*$/.test(name)) {
        throw new Error(`Invalid identifier: ${name}`);
    }
    return '"' + name.replace(/"/g, '""') + '"';
}

function buildSelect(qb: QueryBuilder): string {
    const cols = qb._select || '*';
    const where = buildWhere(qb._filters);
    const order = qb._order
        ? ` ORDER BY ${quoteIdent(qb._order.col)} ${qb._order.ascending ? 'ASC' : 'DESC'}`
        : '';
    const limit = qb._limit != null ? ` LIMIT ${qb._limit}` : '';
    const offset = qb._offset != null ? ` OFFSET ${qb._offset}` : '';
    return `SELECT ${cols} FROM ${quoteIdent(qb._table)}${where}${order}${limit}${offset}`;
}

/** countOnly 的 SQL 形态(数据面模式走 executeRdbRestCount,不经这里) */
function buildCount(qb: QueryBuilder) {
    const where = buildWhere(qb._filters);
    return {
        sql: `SELECT COUNT(*)::int AS total FROM ${quoteIdent(qb._table)}${where}`,
        values: collectValues(qb._filters, []),
    };
}

function buildInsert(qb: QueryBuilder) {
    const data = qb._insertData || {};
    const keys = Object.keys(data);
    if (keys.length === 0) throw new Error('insert() requires non-empty object');
    const cols = keys.map(quoteIdent).join(', ');
    const placeholders = keys.map((_, i) => `$${i + 1}`).join(', ');
    const values = keys.map((k) => data[k]);
    const returning = qb._select
        ? ` RETURNING ${qb._select.split(',').map((c) => quoteIdent(c.trim())).join(', ')}`
        : '';
    return {
        sql: `INSERT INTO ${quoteIdent(qb._table)} (${cols}) VALUES (${placeholders})${returning}`,
        values,
    };
}

function buildUpdate(qb: QueryBuilder) {
    const data = qb._updateData || {};
    const keys = Object.keys(data);
    if (keys.length === 0) throw new Error('update() requires non-empty object');
    const setClause = keys.map((k, i) => `${quoteIdent(k)} = $${i + 1}`).join(', ');
    const where = buildWhere(qb._filters, keys.length);
    const returning = qb._select ? ` RETURNING ${qb._select.split(',').map((c) => quoteIdent(c.trim())).join(', ')}` : '';
    const values = keys.map((k) => data[k]);
    return {
        sql: `UPDATE ${quoteIdent(qb._table)} SET ${setClause}${where}${returning}`,
        values,
    };
}

function buildDelete(qb: QueryBuilder): string {
    const where = buildWhere(qb._filters);
    const returning = qb._select ? ` RETURNING ${qb._select.split(',').map((c) => quoteIdent(c.trim())).join(', ')}` : '';
    return `DELETE FROM ${quoteIdent(qb._table)}${where}${returning}`;
}

function buildWhere(filters: DbFilter[] | null, valueOffset = 0): string {
    if (!filters || filters.length === 0) return '';
    // 第一遍:计算每个 filter 起始参数下标(累计前序 IN 的展开数)
    let cursor = 1 + valueOffset;
    const parts: string[] = [];
    for (const f of filters) {
        const col = quoteIdent(f.col);
        if (f.op === 'eq')  { parts.push(`${col} = $${cursor}`); cursor += 1; }
        else if (f.op === 'neq') { parts.push(`${col} <> $${cursor}`); cursor += 1; }
        else if (f.op === 'gt')  { parts.push(`${col} > $${cursor}`); cursor += 1; }
        else if (f.op === 'gte') { parts.push(`${col} >= $${cursor}`); cursor += 1; }
        else if (f.op === 'lt')  { parts.push(`${col} < $${cursor}`); cursor += 1; }
        else if (f.op === 'lte') { parts.push(`${col} <= $${cursor}`); cursor += 1; }
        else if (f.op === 'is')  { parts.push(`${col} IS $${cursor}`); cursor += 1; }
        else if (f.op === 'in') {
            const vals = Array.isArray(f.val) ? f.val : [f.val];
            if (vals.length === 0) throw new Error('IN requires non-empty array');
            const ph = vals.map((_, j) => `$${cursor + j}`).join(', ');
            parts.push(`${col} IN (${ph})`);
            cursor += vals.length;
        }
        else if (f.op === 'like') { parts.push(`${col} LIKE $${cursor}`); cursor += 1; }
        else if (f.op === 'jsonText') {
            parts.push(`${quoteIdent(f.col)}->>${quoteIdent(f.key || '')} = $${cursor}`);
            cursor += 1;
        }
        else throw new Error(`Unsupported op: ${f.op}`);
    }
    return ' WHERE ' + parts.join(' AND ');
}

function collectValues(filters: DbFilter[], baseValues: unknown[]): unknown[] {
    const values = [...baseValues];
    for (const f of filters) {
        if (f.op === 'in') {
            const vals = Array.isArray(f.val) ? f.val : [f.val];
            values.push(...vals);
        } else {
            values.push(f.val);
        }
    }
    return values;
}

class QueryBuilder {
    _table: string;
    _op: string | null;
    _select: string | null;
    _filters: DbFilter[];
    _order: { col: string; ascending: boolean } | null;
    _limit: number | null;
    _offset: number | null;
    _single: boolean;
    _countOnly: boolean;
    _insertData: DbRow | null;
    _updateData: DbRow | null;

    constructor(table: string) {
        this._table = table;
        this._op = null;
        this._select = null;
        this._filters = [];
        this._order = null;
        this._limit = null;
        this._offset = null;
        this._single = false;
        this._countOnly = false;
        this._insertData = null;
        this._updateData = null;
    }
    select(cols) {
        // select 可在 insert/update 后追加,等价为 RETURNING 子句
        this._op = this._op || OP_SELECT;
        this._select = cols || '*';
        return this;
    }
    eq(col, val) { this._filters.push({op:'eq', col, val}); return this; }
    neq(col, val) { this._filters.push({op:'neq', col, val}); return this; }
    gt(col, val) { this._filters.push({op:'gt', col, val}); return this; }
    gte(col, val) { this._filters.push({op:'gte', col, val}); return this; }
    lt(col, val) { this._filters.push({op:'lt', col, val}); return this; }
    lte(col, val) { this._filters.push({op:'lte', col, val}); return this; }
    is(col, val) { this._filters.push({op:'is', col, val}); return this; }
    in(col, val) { this._filters.push({op:'in', col, val}); return this; }
    /** PG 风格 LIKE 模式(% / _);数据面模式自动把 % 转成 postgREST 的 * */
    like(col, pattern) { this._filters.push({op:'like', col, val: pattern}); return this; }
    /** JSONB 文本域过滤:col->>'key' = val */
    jsonText(col, key, val) { this._filters.push({op:'jsonText', col, key, val}); return this; }
    order(col: string, opts: { ascending?: boolean } = {}) {
        this._order = { col, ascending: opts.ascending !== false };
        return this;
    }
    limit(n) { this._limit = n; return this; }
    offset(n) { this._offset = n; return this; }
    /** 只取总行数(count),返回 { data: [{ total }] };可与过滤链式组合 */
    countOnly() { this._countOnly = true; this._op = this._op || OP_SELECT; return this; }
    range(_from, _to) {
        // 简化:range(from, to) ≈ limit(to - from + 1) offset from
        // 当前调用方未使用 range,先抛错提示
        throw new Error('range() not implemented in this builder');
    }
    single() { this._single = true; return this; }
    insert(data) {
        this._op = OP_INS;
        this._insertData = data;
        return this;
    }
    update(data) {
        this._op = OP_UPD;
        this._updateData = data;
        return this;
    }
    delete() {
        this._op = OP_DEL;
        return this;
    }

    /**
     * 把 builder 状态编译成 SQL + values 数组
     * 暴露给测试用
     */
    _compile() {
        if (this._op === null) this._op = OP_SELECT;
        switch (this._op) {
            case OP_SELECT: {
                if (this._countOnly) {
                    return buildCount(this);
                }
                const sql = buildSelect(this);
                const values = collectValues(this._filters, []);
                return { sql, values };
            }
            case OP_INS: {
                const { sql, values } = buildInsert(this);
                const allValues = collectValues(this._filters, values);
                return { sql, values: allValues };
            }
            case OP_UPD: {
                const { sql, values } = buildUpdate(this);
                const allValues = collectValues(this._filters, values);
                return { sql, values: allValues };
            }
            case OP_DEL: {
                const sql = buildDelete(this);
                const values = collectValues(this._filters, []);
                return { sql, values };
            }
            default:
                throw new Error(`Unknown op: ${this._op}`);
        }
    }

    async _execute() {
        let result;
        if (useRdbRest()) {
            // rdb/rest 数据面:直接消费结构化 op,不走 SQL 文本(无注入面,原生 JSON 类型)
            try {
                result = await executeOp(this);
            } catch (e) {
                return { data: null, error: e };
            }
        } else {
            const { sql, values } = this._compile();
            const parameterized = values.length > 0
                ? sql.replace(/\$(\d+)/g, (_, n) => {
                    const i = parseInt(n, 10) - 1;
                    const v = values[i];
                    if (v === null || v === undefined) return 'NULL';
                    if (typeof v === 'number') return String(v);
                    if (typeof v === 'boolean') return v ? 'true' : 'false';
                    if (v instanceof Date) return `'${v.toISOString()}'`;
                    // 字符串 / 对象 → 转义单引号
                    return `'${String(v).replace(/'/g, "''")}'`;
                })
                : sql;
            try {
                // sql-executor 统一返回 rows:对象数组(PG 直连天然对象;TC3 路径已 rowsToObjects)
                result = await executeSql(parameterized);
            } catch (e) {
                return { data: null, error: e };
            }
        }

        const isWrite = this._op === OP_INS || this._op === OP_UPD || this._op === OP_DEL;
        const hasReturning = !!this._select && (this._op === OP_INS || this._op === OP_UPD || this._op === OP_DEL);

        if (isWrite && !hasReturning) {
            // UPDATE/DELETE/INSERT 不带 RETURNING:
            // - 0 affectedRows 表示 WHERE 没命中 / INSERT 冲突,语义上是合法的 no-op
            // - 真正报错会走 catch 抛 Error(已在上方处理)
            // 所以这里一律返回成功,不再合成 NO_AFFECTED_ROWS 错误
            return { data: null, error: null, raw: { affectedRows: result.affectedRows } };
        }

        const objects = result.rows;
        if (this._single) {
            if (objects.length === 0) {
                return { data: null, error: { code: 'NOT_FOUND', message: 'No rows' } };
            }
            return { data: objects[0], error: null, raw: { affectedRows: result.affectedRows } };
        }
        return { data: objects, error: null, raw: { affectedRows: result.affectedRows } };
    }

    // 让 await 链式调用正常工作
    then(resolve: (v: any) => void, reject?: (e: any) => void) { // eslint-disable-line @typescript-eslint/no-explicit-any
        return this._execute().then(resolve, reject);
    }
}

class DbFacade {
    from(table: string): QueryBuilder {
        return new QueryBuilder(table);
    }
    /**
     * 暴露 raw SQL 入口(测试 / 复杂查询用)
     * 业务代码请用 db.from(...) 链式 API
     */
    async raw(sql: string) {
        if (useRdbRest()) {
            // rdb/rest 是表级 CRUD API,不支持任意 SQL;llm-proxy 当前无 raw 调用
            return { data: null, error: { code: 'NOT_IMPLEMENTED',
                message: 'raw SQL 不支持于 rdb/rest 模式,请配置 PG_CONNECTION_STRING 或 TENCENTCLOUD_*' } };
        }
        try {
            const result = await executeSql(sql);
            return { data: result.rows, error: null, raw: result };
        } catch (e) {
            return { data: null, error: e };
        }
    }
}

function getDb(_context?: unknown): DbFacade {
    if (dbFactoryOverride) return dbFactoryOverride();
    return new DbFacade();
}

// 测试注入点:替代旧的 require.cache 路径 hack(跨模块加载器不稳定)。
// setDbFactory(() => fakeDb) 后所有 getDb() 调用返回 fake;传 null 还原。
let dbFactoryOverride: (() => DbFacade) | null = null;
function setDbFactory(fn: (() => DbFacade) | null): void {
    dbFactoryOverride = fn;
}

export {
    getDb,
    setDbFactory,
    // 暴露给单测
    QueryBuilder as _QueryBuilder,
};