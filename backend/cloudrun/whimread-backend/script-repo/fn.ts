/**
 * Whimread 脚本仓库 API
 *
 * 路由(挂载前缀由 routes.ts 决定,本模块分两次注册):
 *
 *   设备侧(鉴权:设备 JWT):
 *     GET  /api/v1/scripts/search?host=       按 host 搜已审核脚本
 *     GET  /api/v1/scripts/:id                拉取完整载荷(approved only)
 *     POST /api/v1/scripts                    共享提交(pending_review)
 *     DELETE /api/v1/scripts/:id              取消共享(作者本人)
 *     POST /api/v1/scripts/updates            批量检查更新
 *
 *   管理侧(鉴权:管理员 session JWT,复用 admin-console 的 requireAdmin):
 *     GET  /api/admin/scripts?status=&limit=&offset=   列表
 *     POST /api/admin/scripts/:id/review   { action: 'approve'|'reject'|'disable', rejection_reason? }
 *
 * 鉴权:设备侧 verifyDeviceJwt(同 feedback 模块);管理侧 requireAdmin
 * 与 admin-console/lib/auth.ts 共用(同 db 实例与 session/repo 依赖)。
 */

'use strict';

import type { FastifyInstance } from 'fastify';
export {};

const { ok, err, ErrorCodes } = require('../common/errors');
const { getDb } = require('../common/db');
const { verifyDeviceJwt } = require('../common/jwt');
const logger = require('../common/logger');
const adminAuth = require('../admin-console/lib/auth');
const adminRepo = require('../admin-console/lib/repo');
const adminSession = require('../admin-console/lib/session');
const adminPassword = require('../admin-console/lib/password');
const adminTotp = require('../admin-console/lib/totp');
const scriptRepo = require('./lib/repo');
const {
    ScriptSummarySchema,
    ScriptPayloadSchema,
    ScriptShareRequestSchema,
    ScriptUpdatesRequestSchema,
    AdminScriptRowSchema,
    ScriptReviewRequestSchema,
} = require('@whimread/contracts');

// admin-console 范式:db + 依赖项(供 requireAdmin 验证 session_version)
const db = getDb(null);
const adminDeps = { db, repo: adminRepo, password: adminPassword, totp: adminTotp, session: adminSession };
export const __setAdminDeps = (patch) => Object.assign(adminDeps, patch);   // 测试注入

// ===== 设备侧鉴权 =====
async function requireDevice(event) {
    let claims;
    try {
        claims = await verifyDeviceJwt(event.headers, {});
    } catch (e) {
        return { ok: false, resp: err(401, (e.code) || ErrorCodes.JWT_INVALID, 'Invalid device JWT') };
    }
    return { ok: true, deviceId: claims.sub };
}

// ===== 工具 =====
function clampInt(v, min, max, def) {
    const n = parseInt(v, 10);
    if (!Number.isFinite(n)) return def;
    if (n < min) return min;
    if (n > max) return max;
    return n;
}

function badRequest(event, msg) {
    return err(400, ErrorCodes.BAD_REQUEST, msg);
}

// ===== 设备侧 handler =====
async function handleSearch(event) {
    const device = await requireDevice(event);
    if (!device.ok) return device.resp;
    const q = event.queryStringParameters || {};
    const host = (q.host || q.domain || '').trim().toLowerCase();
    if (!host) return badRequest(event, 'host 必填');
    let summaries;
    try {
        summaries = await scriptRepo.searchApproved(db, host);
    } catch (e) {
        logger.error({}, 'script-repo search: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }
    // 契约校验(zod)后再下发;失败 500(契约漂移)
    const out: any[] = [];
    for (const s of summaries) {
        const r = ScriptSummarySchema.safeParse(s);
        if (!r.success) {
            logger.error({}, 'script-repo search: contract violation ' + r.error.message);
            return err(500, ErrorCodes.INTERNAL, '契约校验失败');
        }
        out.push(r.data);
    }
    return ok(out, 200);
}

async function handleGet(event, scriptId) {
    if (!/^[0-9a-f-]{36}$/i.test(scriptId || '')) return badRequest(event, 'id 格式错');
    let payload;
    try {
        payload = await scriptRepo.getApprovedById(db, scriptId);
    } catch (e) {
        logger.error({}, 'script-repo get: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }
    if (!payload) return err(404, ErrorCodes.NOT_FOUND, '脚本不存在或未审核通过');
    const r = ScriptPayloadSchema.safeParse(payload);
    if (!r.success) {
        logger.error({}, 'script-repo get: contract violation ' + r.error.message);
        return err(500, ErrorCodes.INTERNAL, '契约校验失败');
    }
    return ok(r.data, 200);
}

async function handleShare(event) {
    let body;
    try {
        body = JSON.parse(event.body || '{}');
    } catch {
        return badRequest(event, 'body 必须是 JSON');
    }
    const parsed = ScriptShareRequestSchema.safeParse(body);
    if (!parsed.success) return badRequest(event, '字段校验失败: ' + parsed.error.issues.map((i) => i.path.join('.') + ' ' + i.message).join('; '));
    const device = await requireDevice(event);
    if (!device.ok) return device.resp;
    let result;
    try {
        result = await scriptRepo.shareScript(db, { authorDeviceId: device.deviceId, body: parsed.data });
    } catch (e) {
        logger.error({}, 'script-repo share: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '写入失败');
    }
    logger.info({}, 'script-repo share', {
        device: device.deviceId.slice(0, 8),
        domain: parsed.data.domain,
        version: result.version,
        deduplicated: result.deduplicated,
    });
    return ok(result, 200);
}

async function handleUnshare(event, scriptId) {
    if (!/^[0-9a-f-]{36}$/i.test(scriptId || '')) return badRequest(event, 'id 格式错');
    const device = await requireDevice(event);
    if (!device.ok) return device.resp;
    let removed;
    try {
        removed = await scriptRepo.unshareOwn(db, { authorDeviceId: device.deviceId, remoteId: scriptId });
    } catch (e) {
        logger.error({}, 'script-repo unshare: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '删除失败');
    }
    if (!removed) return err(404, ErrorCodes.NOT_FOUND, '脚本不存在或不是你的提交');
    return ok({ ok: true }, 200);
}

async function handleUpdates(event) {
    let body;
    try {
        body = JSON.parse(event.body || '{}');
    } catch {
        return badRequest(event, 'body 必须是 JSON');
    }
    const parsed = ScriptUpdatesRequestSchema.safeParse(body);
    if (!parsed.success) return badRequest(event, '字段校验失败');
    if (parsed.data.items.length === 0) return ok({ updates: [] }, 200);
    let updates;
    try {
        updates = await scriptRepo.checkUpdates(db, parsed.data.items);
    } catch (e) {
        logger.error({}, 'script-repo updates: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }
    return ok({ updates }, 200);
}

// ===== 管理侧 handler =====
async function requireAdminAuth(event) {
    try {
        const admin = await adminAuth.requireAdmin(adminDeps, event.headers);
        return { ok: true, admin };
    } catch (e) {
        return { ok: false, resp: err(e.status || 401, e.code || 'NO_BEARER', e.message || 'Unauthorized') };
    }
}

async function handleAdminList(event) {
    const admin = await requireAdminAuth(event);
    if (!admin.ok) return admin.resp;
    const q = event.queryStringParameters || {};
    const status = q.status;
    if (status && !['pending_review', 'approved', 'rejected', 'disabled'].includes(status)) {
        return badRequest(event, 'status 取值非法');
    }
    const limit = clampInt(q.limit, 1, 100, 50);
    const offset = clampInt(q.offset, 0, 10000, 0);
    let rows;
    try {
        rows = await scriptRepo.adminList(db, { status, limit, offset });
    } catch (e) {
        logger.error({}, 'script-repo admin list: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '查询失败');
    }
    const out: any[] = [];
    for (const r of rows) {
        const v = AdminScriptRowSchema.safeParse(r);
        if (!v.success) {
            logger.error({}, 'script-repo admin list: contract violation ' + v.error.message);
            return err(500, ErrorCodes.INTERNAL, '契约校验失败');
        }
        out.push(v.data);
    }
    return ok({ scripts: out, limit, offset, count: out.length }, 200);
}

async function handleAdminReview(event, scriptId, rawBody) {
    const admin = await requireAdminAuth(event);
    if (!admin.ok) return admin.resp;
    if (!/^[0-9a-f-]{36}$/i.test(scriptId || '')) return badRequest(event, 'id 格式错');
    let body;
    try {
        body = JSON.parse(rawBody || '{}');
    } catch {
        return badRequest(event, 'body 必须是 JSON');
    }
    const parsed = ScriptReviewRequestSchema.safeParse(body);
    if (!parsed.success) return badRequest(event, '字段校验失败');
    let result;
    try {
        result = await scriptRepo.adminReview(db, {
            remoteId: scriptId,
            reviewerId: admin.admin.username,
            action: parsed.data.action,
            rejectionReason: parsed.data.rejection_reason,
        });
    } catch (e) {
        logger.error({}, 'script-repo admin review: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, '审核失败');
    }
    if (!result.ok && result.code === 'NOT_FOUND') {
        return err(404, ErrorCodes.NOT_FOUND, '脚本不存在或状态不允许该操作');
    }
    logger.info({}, 'script-repo admin review', {
        admin: admin.admin.username,
        id: scriptId,
        action: parsed.data.action,
    });
    return ok({ ok: true }, 200);
}

// ===== 入口 =====
export const main = async (event, context) => {
    const method = event.httpMethod || 'GET';
    const path = (event.path || '').split('?')[0].replace(/\/+$/, '');
    try {
        // 设备侧(/api/v1/scripts/*)
        if (path === '/api/v1/scripts/search' && method === 'GET') return await handleSearch(event);
        if (path === '/api/v1/scripts/updates' && method === 'POST') return await handleUpdates(event);
        if (path === '/api/v1/scripts' && method === 'POST') return await handleShare(event);
        const getMatch = path.match(/^\/api\/v1\/scripts\/([0-9a-f-]{36})$/i);
        if (getMatch && method === 'GET') return await handleGet(event, getMatch[1]);
        if (getMatch && method === 'DELETE') return await handleUnshare(event, getMatch[1]);

        // 管理侧(/api/admin/scripts/*)
        if (path === '/api/admin/scripts' && method === 'GET') return await handleAdminList(event);
        const reviewMatch = path.match(/^\/api\/admin\/scripts\/([0-9a-f-]{36})\/review$/i);
        if (reviewMatch && method === 'POST') return await handleAdminReview(event, reviewMatch[1], event.body);

        return err(404, ErrorCodes.NOT_FOUND, `Unknown route: ${method} ${event.path || ''}`);
    } catch (e) {
        logger.error({}, 'script-repo uncaught: ' + (e.message || e.code));
        return err(500, ErrorCodes.INTERNAL, 'Internal error');
    }
};

// ============================================================
// Fastify 原生路由表(feedback/admin-console 范式)
// ============================================================
const ROUTES = [
    // 设备侧:挂载前缀 /api/v1/scripts 时,url 直接是子路径
    { method: ['GET'], url: '/search', deviceOnly: true },
    { method: ['POST'], url: '/updates', deviceOnly: true },
    { method: ['POST'], url: '/', deviceOnly: true },
    { method: ['GET', 'DELETE'], url: '/:scriptId', deviceOnly: true },
];

const ADMIN_ROUTES = [
    { method: ['GET'], url: '/' },
    { method: ['POST'], url: '/:scriptId/review' },
];

/**
 * 路由注册(feedback 范式):event-shim 的 buildEvent 用 req.raw.url 还原完整
 * 路径(含前缀与 param),main() 内按完整路径正则分发,无需手动展开 params。
 *
 * [kind]: 'device'(默认,注册设备侧路由)/ 'admin'(注册管理侧路由)。
 * routes.ts 对本模块调用两次,同一前缀只注册对应侧,避免 Fastify 重复路由。
 */
export function registerRoutes(app: any, prefix: string, kind: 'device' | 'admin' = 'device'): void {
    const list = kind === 'admin' ? ADMIN_ROUTES : ROUTES;
    for (const r of list) {
        app.route({
            method: [...r.method, 'OPTIONS'] as any,
            url: r.url === '/' ? prefix : prefix + r.url,
            handler: async (req: any, reply: any) => {
                const { readRawBody, buildEvent, writeResult } = require('../common/event-shim');
                const bodyBuf = await readRawBody(req);
                const result = await main(buildEvent(req, bodyBuf), {});
                writeResult(reply, result);
            },
        });
    }
}
