/**
 * feedback 云函数 — 入参校验 / 清洗 / 限流(纯函数,脱机可测)
 *
 * 全部常量与 feedback 云函数 index.js 的服务端硬上限对齐,
 * 客户端 FeedbackService 的 cap 需与此保持一致。
 */

'use strict';

export {};

// ===== 限制常量 =====
const MAX_BODY_BYTES = 512 * 1024;        // 整个请求 body 上限
const MAX_TITLE = 200;
const MAX_DESCRIPTION = 5000;
const MAX_STEPS = 5000;
const MAX_CONTACT = 200;
const MAX_APP_VERSION = 40;
const MAX_DEVICE_MODEL = 200;
const MAX_LOG_ENTRIES_PER_REPORT = 300;
const MAX_LOG_ENTRIES_PER_BATCH = 50;     // /upload 单次最多
const MAX_LOG_MESSAGE = 500;
const MAX_LOG_STACK = 4000;
const MAX_TAG_LEN = 100;
const MAX_TAGS_PER_ENTRY = 10;

// LLM 调用日志(反馈附带,独立表 feedback_llm_logs,与 feedback_logs.message
// 500 字符上限脱钩——LLM 响应单条可达 20K 字符)。
//
// 与 FeedbackService 客户端常量对齐:
//   maxAttachedLlmLogs = 30, maxLlmResponseChars = 20000, maxLlmTotalChars = 128KB
const MAX_LLM_ENTRIES_PER_REPORT = 30;
const MAX_LLM_RESPONSE_CHARS = 20000;
const MAX_LLM_TOTAL_CHARS = 128 * 1024;
const MAX_LLM_REQUEST_SUMMARY_CHARS = 2000;
const MAX_LLM_ENDPOINT_CHARS = 500;
const MAX_LLM_MODEL_CHARS = 200;
const MAX_LLM_ID_CHARS = 80;
const MAX_LLM_ERROR_CHARS = 2000;

const VALID_KINDS = new Set(['user_report', 'native_crash']);
const VALID_CATEGORIES = new Set(['bug', 'feature', 'usage']);
const VALID_LEVELS = new Set(['debug', 'info', 'warning', 'error']);

// ===== 限流(进程内 LRU,60s / 5 次 / device) =====
const RATE_LIMIT_MAX = 5;
const RATE_LIMIT_WINDOW_MS = 60_000;
const _rateMap = new Map(); // deviceId -> number[] timestamps

function checkRate(deviceId) {
    const now = Date.now();
    const arr = (_rateMap.get(deviceId) || []).filter((t) => now - t < RATE_LIMIT_WINDOW_MS);
    if (arr.length >= RATE_LIMIT_MAX) {
        _rateMap.set(deviceId, arr); // 保留窗口内历史
        return false;
    }
    arr.push(now);
    _rateMap.set(deviceId, arr);
    return true;
}

/** 测试专用:清空限流窗口 */
function resetRateLimit() {
    _rateMap.clear();
}

class ValidationError extends Error {
    constructor(msg) { super(msg); this.code = 'VALIDATION'; }
}

// ===== 入参清洗 / 截断 =====
function clampStr(v, max, { required = false, label = 'field' } = {}) {
    if (v === undefined || v === null || v === '') {
        if (required) throw new ValidationError(`${label} 不能为空`);
        return null;
    }
    if (typeof v !== 'string') throw new ValidationError(`${label} 必须是字符串`);
    if (v.length > max) v = v.slice(0, max);
    return v;
}

function boolOr(v, dft) {
    return typeof v === 'boolean' ? v : dft;
}

function inSetOr(v, set, dft) {
    return typeof v === 'string' && set.has(v) ? v : dft;
}

// ===== LogEntry 清洗(供 /submit 和 /upload 共用) =====
function sanitizeLogEntry(raw, idx) {
    if (!raw || typeof raw !== 'object') {
        throw new ValidationError(`logs[${idx}] 必须是对象`);
    }
    const level = inSetOr(raw.level, VALID_LEVELS, 'info');
    // ts 会以 ::timestamptz 直插;客户端时钟/脏数据给非法字符串时
    // 整批 INSERT 会因类型错误全部失败,这里统一兜底为服务端时间
    let ts = typeof raw.timestamp === 'string' && raw.timestamp
        ? raw.timestamp
        : new Date().toISOString();
    if (Number.isNaN(Date.parse(ts))) ts = new Date().toISOString();
    const message = clampStr(raw.message, MAX_LOG_MESSAGE, { required: true, label: `logs[${idx}].message` });
    const stack = raw.stack_trace || raw.stackTrace;
    const stackClean = stack ? clampStr(String(stack), MAX_LOG_STACK) : null;
    const category = typeof raw.category === 'string' ? raw.category.slice(0, 40) : null;
    const tags = Array.isArray(raw.tags)
        ? raw.tags.filter((t) => typeof t === 'string').slice(0, MAX_TAGS_PER_ENTRY)
            .map((t) => t.slice(0, MAX_TAG_LEN))
        : null;
    return {
        ts,
        level,
        message,
        stack_trace: stackClean,
        category,
        tags: tags && tags.length ? tags : null,
    };
}

// ===== LLM 调用记录清洗(供 /submit 使用,独立于 sanitizeLogEntry) =====
//
// 与客户端 FeedbackService._llmRecordToMap 的字段名对齐:
//   id / timestamp / endpoint / model / is_streaming /
//   request_summary / response_body / duration_ms /
//   is_success / error_message /
//   prompt_tokens / completion_tokens / total_tokens / truncated
function intOrNull(v) {
    const n = typeof v === 'number' ? v : parseInt(v, 10);
    return Number.isFinite(n) ? n : null;
}
function boolOrDefault(v, dft) {
    return typeof v === 'boolean' ? v : dft;
}
function sanitizeLlmLogEntry(raw, idx) {
    if (!raw || typeof raw !== 'object') {
        throw new ValidationError(`attached_llm_logs[${idx}] 必须是对象`);
    }
    const id = clampStr(raw.id, MAX_LLM_ID_CHARS, { required: true, label: `attached_llm_logs[${idx}].id` });
    let ts = typeof raw.timestamp === 'string' && raw.timestamp
        ? raw.timestamp
        : new Date().toISOString();
    if (Number.isNaN(Date.parse(ts))) ts = new Date().toISOString();
    return {
        id,
        ts,
        model: clampStr(raw.model, MAX_LLM_MODEL_CHARS),
        endpoint: clampStr(raw.endpoint, MAX_LLM_ENDPOINT_CHARS),
        is_streaming: boolOrDefault(raw.is_streaming, false),
        // request_summary 客户端 LlmLogger 已脱敏(不存 messages 正文),此处二次
        // 截断防绕过
        request_summary: clampStr(raw.request_summary, MAX_LLM_REQUEST_SUMMARY_CHARS),
        response_body: raw.response_body == null
            ? null
            : clampStr(String(raw.response_body), MAX_LLM_RESPONSE_CHARS),
        duration_ms: intOrNull(raw.duration_ms),
        is_success: boolOrDefault(raw.is_success, true),
        error_message: raw.error_message == null
            ? null
            : clampStr(String(raw.error_message), MAX_LLM_ERROR_CHARS),
        prompt_tokens: intOrNull(raw.prompt_tokens),
        completion_tokens: intOrNull(raw.completion_tokens),
        total_tokens: intOrNull(raw.total_tokens),
        truncated: boolOrDefault(raw.truncated, false),
    };
}

// 校验 LLM 日志总字符预算(防 body 越 MAX_BODY_BYTES 上限)。
// 策略:客户端已保证总字节,服务端这里做兜底:累加 response_body +
// request_summary 字符数,超过 MAX_LLM_TOTAL_CHARS 拒绝(整批拒收,
// 不做截断——客户端应该自己处理过)。
function checkLlmTotalBudget(entries) {
    let total = 0;
    for (const e of entries) {
        total += (e.response_body || '').length + (e.request_summary || '').length;
        if (total > MAX_LLM_TOTAL_CHARS) {
            throw new ValidationError(
                `attached_llm_logs 总字符数 ${total} 超过上限 ${MAX_LLM_TOTAL_CHARS}`,
            );
        }
    }
}

// ===== Body 大小硬上限 =====
function checkBodySize(event) {
    let size = 0;
    if (typeof event.body === 'string') size = event.body.length;
    else if (event.body) size = JSON.stringify(event.body).length;
    return size <= MAX_BODY_BYTES;
}

/**
 * 多行 INSERT 的字面量转义(direct SQL 用,绕过 db.js 的单 insert)。
 * 对象 / 数组不允许直接传入(调用方自行 JSON.stringify)。
 */
function pgLiteral(v) {
    if (v === null || v === undefined) return 'NULL';
    if (typeof v === 'number' && Number.isFinite(v)) return String(v);
    if (typeof v === 'boolean') return v ? 'TRUE' : 'FALSE';
    if (typeof v === 'string') return `'${v.replace(/'/g, "''")}'`;
    throw new Error(`pgLiteral unsupported type: ${typeof v}`);
}

/**
 * 批量构造 feedback_logs 多行 INSERT VALUES(direct SQL,绕过 db.js 单 insert)。
 * 返回 SQL 语句数组(每批 50 行)。
 */
function buildLogInsertSql(reportId, deviceId, logs) {
    const CHUNK = 50;
    const statements: any[] = [];
    for (let off = 0; off < logs.length; off += CHUNK) {
        const chunk = logs.slice(off, off + CHUNK);
        const tuples = chunk.map((r, i) => {
            const seq = reportId !== null ? off + i : 0;
            return `(${pgLiteral(reportId)}, ${pgLiteral(deviceId)}, ${pgLiteral(seq)}, ${pgLiteral(r.ts)}::timestamptz, ${pgLiteral(r.level)}, ${pgLiteral(r.category)}, ${pgLiteral(r.message)}, ${pgLiteral(r.stack_trace)}, ${r.tags ? pgLiteral(JSON.stringify(r.tags)) + '::jsonb' : 'NULL'}, NOW())`;
        }).join(',');
        statements.push(
            `INSERT INTO feedback_logs (report_id, device_id, seq, ts, level, category, message, stack_trace, tags, created_at) VALUES ${tuples}`,
        );
    }
    return statements;
}

/** 解析 event 上的 query(网关可能在 queryStringParameters 或 path?x=y)
 *  decodeURIComponent 对畸形 %ZZ 会抛 URIError → 500;这里兜底降级为原值 */
function safeDecode(s) {
    try {
        return decodeURIComponent(s);
    } catch {
        return s;
    }
}

function parseQuery(event) {
    const out = { ...(event.queryStringParameters || {}) };
    const q = (event.path || '').split('?')[1];
    if (q) {
        for (const pair of q.split('&')) {
            const [k, v] = pair.split('=');
            if (k && !(k in out)) out[safeDecode(k)] = safeDecode(v || '');
        }
    }
    return out;
}

function clampInt(v, lo, hi, dft) {
    const n = parseInt(v, 10);
    if (!Number.isFinite(n)) return dft;
    return Math.min(hi, Math.max(lo, n));
}

export {
    MAX_BODY_BYTES,
    MAX_TITLE,
    MAX_DESCRIPTION,
    MAX_STEPS,
    MAX_CONTACT,
    MAX_LOG_ENTRIES_PER_REPORT,
    MAX_LOG_ENTRIES_PER_BATCH,
    MAX_LOG_MESSAGE,
    MAX_LLM_ENTRIES_PER_REPORT,
    MAX_LLM_RESPONSE_CHARS,
    MAX_LLM_TOTAL_CHARS,
    VALID_KINDS,
    VALID_CATEGORIES,
    VALID_LEVELS,
    RATE_LIMIT_MAX,
    RATE_LIMIT_WINDOW_MS,
    checkRate,
    resetRateLimit,
    ValidationError,
    clampStr,
    boolOr,
    inSetOr,
    sanitizeLogEntry,
    sanitizeLlmLogEntry,
    checkLlmTotalBudget,
    checkBodySize,
    pgLiteral,
    buildLogInsertSql,
    parseQuery,
    clampInt,
};