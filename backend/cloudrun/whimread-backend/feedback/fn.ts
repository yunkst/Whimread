/**
 * Whimread feedback 反馈/日志服务(自云函数版逐行迁移)
 *
 * 路由(后缀匹配,网关剥不剥前缀都兼容):
 *   POST /api/v1/feedback/submit   用户反馈(可选附带日志)
 *   POST /api/logs/upload          LogReporterService 批量日志上报
 *   GET  /api/v1/feedback/list     管理端列出报告(X-API-TOKEN)
 *   GET  /api/v1/feedback/detail   管理端单条报告 + 附带日志(X-API-TOKEN)
 *   GET  /api/v1/feedback/logs     管理端按 device_id 拉流式日志(X-API-TOKEN)
 *
 * 鉴权:
 *   - submit / upload: verifyDeviceJwt(JWT sub = android_id)
 *   - list / detail / logs: X-API-TOKEN == process.env.PUBLISH_API_TOKEN
 *
 * 迁移说明(2026-09 云托管改造):原 buildLogInsertSql 多行 raw INSERT 改为
 * builder 数组 insert(数据面单请求批量写入,保留每 50 行一批的节奏)。
 */

'use strict';

export {};

const { ok, err, handleCors, parseBody, ErrorCodes } = require('../common/errors');
const { getDb } = require('../common/db');
const { verifyDeviceJwt } = require('../common/jwt');
const logger = require('../common/logger');
const v = require('./lib/validate');

// ===== 管理端鉴权 =====
function requireAdmin(event, context) {
    const expected = process.env.PUBLISH_API_TOKEN;
    if (!expected) {
        logger.error(context, 'feedback admin: PUBLISH_API_TOKEN not configured');
        return false;
    }
    const h = event.headers || {};
    const got = h['x-api-token'] || h['X-API-Token'] || h['X-Api-Token'] || '';
    return typeof got === 'string' && got === expected;
}

// ===== 批量写日志(数据面批量 insert,每批 50 行) =====
async function bulkInsertLogs(db, rows) {
    const CHUNK = 50;
    for (let off = 0; off < rows.length; off += CHUNK) {
        const { error } = await db.from('feedback_logs').insert(rows.slice(off, off + CHUNK));
        if (error) throw error;
    }
}

// ===== 批量写 LLM 调用日志(独立表 feedback_llm_logs,与 feedback_logs 脱钩) =====
async function bulkInsertLlmLogs(db, rows) {
    const CHUNK = 50;
    for (let off = 0; off < rows.length; off += CHUNK) {
        const { error } = await db.from('feedback_llm_logs').insert(rows.slice(off, off + CHUNK));
        if (error) throw error;
    }
}

// ===== 入口分发 =====
export const main = async (event, context) => {
    const corsResp = handleCors(event);
    if (corsResp) return corsResp;

    const method = event.httpMethod || 'POST';
    const rawPath = (event.path || '').split('?')[0].replace(/\/+$/, '');
    const route = rawPath.split('/').pop() || '';

    try {
        if (method === 'POST' && route === 'submit') return await handleSubmit(event, context);
        if (method === 'POST' && route === 'upload') return await handleUpload(event, context);
        if (method === 'GET'  && route === 'list')   return await handleList(event, context);
        if (method === 'GET'  && route === 'detail') return await handleDetail(event, context);
        if (method === 'GET'  && route === 'logs')   return await handleLogs(event, context);
        return err(404, ErrorCodes.NOT_FOUND, `Unknown route: ${method} ${event.path || ''}`);
    } catch (e) {
        if (e instanceof v.ValidationError) {
            return err(400, ErrorCodes.BAD_REQUEST, (e as Error).message);
        }
        logger.error(context, `feedback uncaught: ${(e as Error).message}`, { route, method });
        return err(500, ErrorCodes.INTERNAL, 'Internal error');
    }
};

// ===== POST /submit =====
async function handleSubmit(event, context) {
    if (!v.checkBodySize(event)) return err(413, 'PAYLOAD_TOO_LARGE', '请求体过大');

    let claims;
    try {
        claims = await verifyDeviceJwt(event.headers, context);
    } catch (e) {
        return err(401, (e as Error).code || ErrorCodes.JWT_INVALID, 'Invalid JWT');
    }
    const androidId = claims.sub;

    if (!v.checkRate(androidId)) return err(429, 'RATE_LIMITED', '提交过于频繁,请稍后再试');

    const body = parseBody(event);
    const kind = v.inSetOr(body.kind, v.VALID_KINDS, 'user_report');
    const category = v.VALID_CATEGORIES.has(body.category) ? body.category : null;
    const title = v.clampStr(body.title, v.MAX_TITLE, { required: true, label: 'title' });
    const description = v.clampStr(body.description, v.MAX_DESCRIPTION, { required: true, label: 'description' });
    const steps = v.clampStr(body.steps, v.MAX_STEPS);
    const contact = v.clampStr(body.contact, v.MAX_CONTACT);
    const appVersion = v.clampStr(body.app_version, v.MAX_APP_VERSION);
    const platform = v.clampStr(body.platform, 20);
    const deviceModel = v.clampStr(body.device_model, v.MAX_DEVICE_MODEL);

    const includeLogs = v.boolOr(body.include_logs, false);
    const rawLogs = Array.isArray(body.attached_logs) ? body.attached_logs : [];
    let cleanedLogs: any[] = [];
    if (includeLogs) {
        if (rawLogs.length === 0) throw new v.ValidationError('include_logs=true 时 attached_logs 不能为空');
        if (rawLogs.length > v.MAX_LOG_ENTRIES_PER_REPORT) {
            throw new v.ValidationError(`attached_logs 最多 ${v.MAX_LOG_ENTRIES_PER_REPORT} 条`);
        }
        cleanedLogs = rawLogs.map((e, i) => v.sanitizeLogEntry(e, i));
    }

    const includeLlmLogs = v.boolOr(body.include_llm_logs, false);
    const rawLlmLogs = Array.isArray(body.attached_llm_logs) ? body.attached_llm_logs : [];
    let cleanedLlmLogs: any[] = [];
    if (includeLlmLogs) {
        if (rawLlmLogs.length === 0) throw new v.ValidationError('include_llm_logs=true 时 attached_llm_logs 不能为空');
        if (rawLlmLogs.length > v.MAX_LLM_ENTRIES_PER_REPORT) {
            throw new v.ValidationError(`attached_llm_logs 最多 ${v.MAX_LLM_ENTRIES_PER_REPORT} 条`);
        }
        cleanedLlmLogs = rawLlmLogs.map((e, i) => v.sanitizeLlmLogEntry(e, i));
        v.checkLlmTotalBudget(cleanedLlmLogs);
    }

    const db = getDb(context);

    // RETURNING 语义:数据面 insert + return=representation 直接给出 id/created_at
    const insReport = await db.from('feedback_reports').insert({
        device_id: androidId,
        kind,
        category,
        title,
        description,
        steps,
        contact,
        app_version: appVersion,
        platform,
        device_model: deviceModel,
        log_count: cleanedLogs.length,
        llm_log_count: cleanedLlmLogs.length,
        status: 'open',
    }).select('id, created_at');
    if (insReport.error) {
        logger.error(context, `feedback submit: insert report failed: ${insReport.error.message}`);
        return err(500, ErrorCodes.INTERNAL, '写入失败');
    }
    const report = Array.isArray(insReport.data) ? insReport.data[0] : insReport.data;
    const reportId = report.id;

    let logsWritten = cleanedLogs.length;
    if (cleanedLogs.length > 0) {
        const rows = cleanedLogs.map((l, i) => ({
            report_id: reportId,
            device_id: androidId,
            seq: i,
            ts: l.ts,
            level: l.level,
            category: l.category,
            message: l.message,
            stack_trace: l.stack_trace,
            tags: l.tags,
        }));
        try {
            await bulkInsertLogs(db, rows);
        } catch (e) {
            logger.error(context, `feedback submit: insert logs failed: ${(e as Error).message || (e as Error).code}`);
            logsWritten = 0;
        }
    }

    let llmLogsWritten = cleanedLlmLogs.length;
    if (cleanedLlmLogs.length > 0) {
        const rows = cleanedLlmLogs.map((l, i) => ({
            report_id: reportId,
            device_id: androidId,
            seq: i,
            ts: l.ts,
            model: l.model,
            endpoint: l.endpoint,
            is_streaming: l.is_streaming,
            request_summary: l.request_summary,
            response_body: l.response_body,
            duration_ms: l.duration_ms,
            is_success: l.is_success,
            error_message: l.error_message,
            prompt_tokens: l.prompt_tokens,
            completion_tokens: l.completion_tokens,
            total_tokens: l.total_tokens,
            truncated: l.truncated,
        }));
        try {
            await bulkInsertLlmLogs(db, rows);
        } catch (e) {
            logger.error(context, `feedback submit: insert llm_logs failed: ${(e as Error).message || (e as Error).code}`);
            llmLogsWritten = 0;
        }
    }

    const warnings: any[] = [];
    if (cleanedLogs.length > 0 && logsWritten === 0) warnings.push('logs_insert_failed');
    if (cleanedLlmLogs.length > 0 && llmLogsWritten === 0) warnings.push('llm_logs_insert_failed');

    logger.info(context, 'feedback submit ok', {
        android: androidId.slice(0, 8),
        kind,
        report_id: reportId,
        log_count: logsWritten,
        llm_log_count: llmLogsWritten,
    });
    return ok({
        report_id: reportId,
        log_count: logsWritten,
        llm_log_count: llmLogsWritten,
        created_at: report.created_at,
        ...(warnings.length > 0 ? { warnings } : {}),
    });
}

// ===== POST /upload(LogReporterService 批量上报) =====
async function handleUpload(event, context) {
    if (!v.checkBodySize(event)) return err(413, 'PAYLOAD_TOO_LARGE', '请求体过大');

    let claims;
    try {
        claims = await verifyDeviceJwt(event.headers, context);
    } catch (e) {
        return err(401, (e as Error).code || ErrorCodes.JWT_INVALID, 'Invalid JWT');
    }
    const androidId = claims.sub;

    const body = parseBody(event);
    const rawLogs = Array.isArray(body.logs) ? body.logs : [];
    if (rawLogs.length === 0) {
        return err(400, ErrorCodes.BAD_REQUEST, 'logs 数组不能为空');
    }
    if (rawLogs.length > v.MAX_LOG_ENTRIES_PER_BATCH) {
        return err(400, ErrorCodes.BAD_REQUEST, 'logs 单批最多 ' + v.MAX_LOG_ENTRIES_PER_BATCH + ' 条');
    }
    const cleaned = rawLogs.map((e, i) => v.sanitizeLogEntry(e, i));

    const db = getDb(context);
    const rows = cleaned.map((l) => ({
        report_id: null,
        device_id: androidId,
        seq: 0,
        ts: l.ts,
        level: l.level,
        category: l.category,
        message: l.message,
        stack_trace: l.stack_trace,
        tags: l.tags,
    }));
    try {
        await bulkInsertLogs(db, rows);
    } catch (e) {
        logger.error(context, `feedback upload: insert failed: ${(e as Error).message || (e as Error).code}`);
        return err(500, ErrorCodes.INTERNAL, '写入失败');
    }
    logger.info(context, 'feedback upload ok', {
        android: androidId.slice(0, 8),
        count: cleaned.length,
    });
    return ok({ accepted: cleaned.length });
}

// ===== GET /list(管理端) =====
async function handleList(event, context) {
    if (!requireAdmin(event, context)) return err(401, 'UNAUTHORIZED', 'Invalid admin token');

    const q = v.parseQuery(event);
    const limit = v.clampInt(q.limit, 1, 100, 20);
    const offset = v.clampInt(q.offset, 0, 10000, 0);

    const db = getDb(context);
    let qb = db.from('feedback_reports').select(
        'id, device_id, kind, category, title, description, steps, contact, app_version, platform, device_model, log_count, llm_log_count, status, created_at'
    );
    if (q.kind && v.VALID_KINDS.has(q.kind)) qb = qb.eq('kind', q.kind);
    if (q.status) qb = qb.eq('status', q.status);
    if (q.since) qb = qb.gte('created_at', q.since);
    if (q.until) qb = qb.lte('created_at', q.until);
    qb = qb.order('created_at', { ascending: false }).limit(limit).offset(offset);

    const { data: rows, error } = await qb;
    if (error) {
        logger.error(context, `feedback list: ${error.message}`);
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }
    return ok({ reports: rows, limit, offset, count: (rows || []).length });
}

// ===== GET /detail?id=N(管理端) =====
async function handleDetail(event, context) {
    if (!requireAdmin(event, context)) return err(401, 'UNAUTHORIZED', 'Invalid admin token');
    const q = v.parseQuery(event);
    const id = parseInt(q.id, 10);
    if (!Number.isFinite(id) || id <= 0) {
        return err(400, ErrorCodes.BAD_REQUEST, 'id 必填且为正整数');
    }
    const db = getDb(context);
    const { data: report, error } = await db.from('feedback_reports').select(
        'id, device_id, kind, category, title, description, steps, contact, app_version, platform, device_model, log_count, llm_log_count, status, created_at'
    ).eq('id', id).single();
    if (error) {
        if (error.code === 'NOT_FOUND') return err(404, ErrorCodes.NOT_FOUND, '报告不存在');
        logger.error(context, `feedback detail: ${error.message}`);
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }

    const { data: logs, error: logErr } = await db.from('feedback_logs').select(
        'id, seq, ts, level, category, message, stack_trace, tags'
    ).eq('report_id', id).order('seq', { ascending: true }).limit(v.MAX_LOG_ENTRIES_PER_REPORT);
    if (logErr) {
        logger.error(context, `feedback detail logs: ${logErr.message}`);
        return err(500, ErrorCodes.INTERNAL, '日志查询失败');
    }

    // LLM 日志独立表(可能为空);按 seq 升序
    const { data: llmLogs, error: llmLogErr } = await db.from('feedback_llm_logs').select(
        'id, seq, ts, model, endpoint, is_streaming, request_summary, response_body, duration_ms, is_success, error_message, prompt_tokens, completion_tokens, total_tokens, truncated'
    ).eq('report_id', id).order('seq', { ascending: true }).limit(v.MAX_LLM_ENTRIES_PER_REPORT);
    if (llmLogErr) {
        logger.error(context, `feedback detail llm_logs: ${llmLogErr.message}`);
        return err(500, ErrorCodes.INTERNAL, 'LLM 日志查询失败');
    }
    return ok({ report, logs: logs || [], llm_logs: llmLogs || [] });
}

// ===== GET /logs?device_id=&since=&until=&level=(管理端,拉流式日志) =====
async function handleLogs(event, context) {
    if (!requireAdmin(event, context)) return err(401, 'UNAUTHORIZED', 'Invalid admin token');
    const q = v.parseQuery(event);
    const deviceId = q.device_id || q.deviceId;
    if (!deviceId) return err(400, ErrorCodes.BAD_REQUEST, 'device_id 必填');
    const limit = v.clampInt(q.limit, 1, 500, 100);

    const db = getDb(context);
    let qb = db.from('feedback_logs').select(
        'id, report_id, device_id, seq, ts, level, category, message, stack_trace, tags, created_at'
    ).eq('device_id', deviceId).is('report_id', null).order('ts', { ascending: false }).limit(limit);
    if (q.since) qb = qb.gte('ts', q.since);
    if (q.until) qb = qb.lte('ts', q.until);
    if (q.level && v.VALID_LEVELS.has(q.level)) qb = qb.eq('level', q.level);

    const { data: rows, error } = await qb;
    if (error) {
        logger.error(context, `feedback logs: ${error.message}`);
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }
    return ok({ logs: rows || [], count: (rows || []).length, limit });
}

// ============================================================
// Fastify 原生路由表(模块自声明,admin-console 范式)
//
// 挂载前缀:/api/v1/feedback(客户端)与 /api/logs(日志上传),由 routes.ts 调
// registerRoutes 两次;业务逻辑只有 main() 一份。
// ============================================================
const ROUTES: Array<{ method: string[]; url: string }> = [
    { method: ['POST'], url: '/submit' },
    { method: ['POST'], url: '/upload' },
    { method: ['GET'], url: '/list' },
    { method: ['GET'], url: '/detail' },
    { method: ['GET'], url: '/logs' },
];

/** 注册本模块全部路由;prefix 由调用方给出 */
export function registerRoutes(app: any, prefix: string): void {
    for (const r of ROUTES) {
        app.route({
            method: [...r.method, 'OPTIONS'] as any,
            url: prefix + r.url,
            handler: async (req: any, reply: any) => {
                const { readRawBody, buildEvent, writeResult } = require('../common/event-shim');
                const bodyBuf = await readRawBody(req);
                const result = await main(buildEvent(req, bodyBuf), {});
                writeResult(reply, result);
            },
        });
    }
}
