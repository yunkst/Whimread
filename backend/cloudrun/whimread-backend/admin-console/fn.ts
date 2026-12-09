/**
 * Whimread admin-console 管理后台 API(自云函数版逐行迁移,规格 §5.3/§6.1)
 *
 * 路由由 index.js 的 HTTP shim 桥接进本模块;normalizePath 兼容透传与否。
 * 认证路由(无需 access JWT):login / change-password / totp×3 / refresh / logout
 * 业务路由(需 access JWT):overview / devices / feedback / audit / models(模型目录)
 */

'use strict';

import type { FastifyInstance } from 'fastify';
export {};
const { getDb } = require('../common/db');
const logger = require('../common/logger');
const { ErrorCodes } = require('../common/errors');
const repo = require('./lib/repo');
const password = require('./lib/password');
const totp = require('./lib/totp');
const session = require('./lib/session');
const auth = require('./lib/auth');
const http = require('./lib/http');
// 契约单一来源:请求体形状以 zod schema 校验,类型供演进使用
const {
    ModelCreateRequestSchema,
    ModelUpdateRequestSchema,
    ModelImportRequestSchema,
    FeedbackStatusUpdateRequestSchema,
} = require('@whimread/contracts');

const db = getDb(null);
const deps = { db, repo, password, totp, session };
export const __setDeps = (patch: Record<string, any>): void => { Object.assign(deps, patch); };   // 仅供测试注入

/** 写操作统一审计(经 deps,测试可注入)。AUDIT_BEFORE_CHANGE=true(探针证伪多语句事务)→ 先审计后变更。 */
async function audited(ctx, action, targetType, targetId, detail, mutation) {
    if (deps.repo.AUDIT_BEFORE_CHANGE) {
        await deps.repo.insertAudit(deps.db, { adminUsername: ctx.admin.username, action, targetType, targetId, detail, ip: ctx.ip });
        return await mutation();
    }
    const result = await mutation();
    await deps.repo.insertAudit(deps.db, { adminUsername: ctx.admin.username, action, targetType, targetId, detail, ip: ctx.ip });
    return result;
}

export const main = async (event, context) => {
    if (event.httpMethod === 'OPTIONS') return http.handleOptions(event);
    const method = event.httpMethod || 'GET';
    const path = http.normalizePath(event.path);
    const body = http.parseBody(event);
    const ip = http.getIp(event);
    try {
        if (method === 'POST' && path === '/auth/login') {
            return http.ok(await auth.attemptLogin(deps, { username: body.username, password: body.password, ip }), event);
        }
        if (method === 'POST' && path === '/auth/change-password') {
            return http.ok(await auth.changePassword(deps, { changeToken: body.change_token, newPassword: body.new_password, ip }), event);
        }
        if (method === 'POST' && path === '/auth/totp/setup') {
            return http.ok(await auth.totpSetup(deps, { loginToken: body.login_token }), event);
        }
        if (method === 'POST' && path === '/auth/totp/verify-setup') {
            return http.ok(await auth.totpVerifySetup(deps, { loginToken: body.login_token, code: body.code, ip }), event);
        }
        if (method === 'POST' && path === '/auth/totp') {
            return http.ok(await auth.totpLogin(deps, { loginToken: body.login_token, code: body.code, ip }), event);
        }
        if (method === 'POST' && path === '/auth/refresh') {
            return http.ok(await auth.refresh(deps, { refreshToken: body.refresh_token, ip }), event);
        }
        if (method === 'POST' && path === '/auth/logout') {
            return http.ok(await auth.logout(deps, { refreshToken: body.refresh_token, ip }), event);
        }

        // ---- 以下为业务路由,统一要求 access JWT ----
        const admin = await auth.requireAdmin(deps, event.headers);
        const ctx = { admin, ip };

        if (method === 'GET' && path === '/overview') {
            return http.ok(await deps.repo.overview(deps.db), event);
        }
        if (method === 'GET' && path === '/audit') {
            const q = event.queryStringParameters || {};
            return http.ok(await deps.repo.listAudit(deps.db, {
                action: q.action || '', page: q.page, pageSize: q.page_size,
            }), event);
        }

        const dm = path.match(/^\/devices\/([^/]+)(\/(quota|status|revoke-tokens))?$/);
        if (dm) {
            let androidId;
            try {
                androidId = decodeURIComponent(dm[1]);
            } catch (e) {
                return http.err(400, 'VALIDATION_FAILED', 'invalid device id encoding', event);   // 畸形 %ZZ 等 → 400 而非 500
            }
            if (method === 'GET') {
                const device = await deps.repo.getDevice(deps.db, androidId);
                if (!device) return http.err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found', event);
                const [quotaChanges, activeJwts] = await Promise.all([
                    deps.repo.listQuotaChanges(deps.db, androidId, 50),
                    deps.repo.countActiveJwts(deps.db, androidId),
                ]);
                return http.ok({ device, quota_changes: quotaChanges, active_jwts: activeJwts }, event);
            }
            if (method === 'POST' && dm[3] === 'quota') {
                const { action, amount, note, expected_updated_at } = body;
                if (!['grant', 'reset'].includes(action)) {
                    return http.err(400, 'VALIDATION_FAILED', 'action must be grant|reset', event);
                }
                if (action === 'grant' && (!Number.isInteger(amount) || amount <= 0 || amount > 1_000_000)) {
                    return http.err(400, 'VALIDATION_FAILED', 'amount must be positive integer', event);
                }
                if (action === 'reset' && !(note || '').trim()) {
                    return http.err(400, 'VALIDATION_FAILED', 'reset requires note', event);
                }
                if (!expected_updated_at) {
                    return http.err(400, 'VALIDATION_FAILED', 'expected_updated_at required(乐观锁)', event);
                }
                const device = await deps.repo.getDevice(deps.db, androidId);
                if (!device) return http.err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found', event);
                const newBalance = action === 'grant' ? device.quota_balance + amount : 0;
                const changeAmount = action === 'grant' ? amount : -device.quota_balance;
                const row = await audited(ctx, action === 'grant' ? 'quota_grant' : 'quota_reset',
                    'device', androidId,
                    { note: note || null, amount: action === 'grant' ? amount : -device.quota_balance, before: device.quota_balance, after: newBalance },
                    () => deps.repo.updateDeviceQuota(deps.db, androidId, newBalance, expected_updated_at));
                if (!row) return http.err(409, 'CONCURRENT_MODIFY', '设备信息已变更,请刷新后重试', event);
                try {
                    await deps.repo.insertQuotaChange(deps.db, { androidId, changeAmount, reason: action === 'grant' ? 'manual_grant' : 'manual_reset', balanceAfter: row.quota_balance });
                } catch (e) {
                    // 变更已生效、审计已落:台账缺行只兜底记日志,不改变响应
                    logger.error(context, 'quota_change ledger insert failed', { androidId, message: (e as Error).message });
                }
                return http.ok({ ok: true, quota_balance: row.quota_balance, updated_at: row.updated_at }, event);
            }
            if (method === 'POST' && dm[3] === 'status') {
                const { status, note, expected_updated_at } = body;
                if (!['banned', 'active'].includes(status)) {
                    return http.err(400, 'VALIDATION_FAILED', 'status must be banned|active', event);
                }
                if (!(note || '').trim() || !expected_updated_at) {
                    return http.err(400, 'VALIDATION_FAILED', 'status change requires note + expected_updated_at', event);
                }
                const device = await deps.repo.getDevice(deps.db, androidId);
                if (!device) return http.err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found', event);
                const row = await audited(ctx, status === 'banned' ? 'device_ban' : 'device_unban',
                    'device', androidId, { note, to: status },
                    () => deps.repo.updateDeviceStatus(deps.db, androidId, status, expected_updated_at));
                if (!row) return http.err(409, 'CONCURRENT_MODIFY', '设备信息已变更,请刷新后重试', event);
                return http.ok({ ok: true, status: row.status, updated_at: row.updated_at }, event);
            }
            if (method === 'POST' && dm[3] === 'revoke-tokens') {
                if (!(body.note || '').trim()) {
                    return http.err(400, 'VALIDATION_FAILED', 'revoke-tokens requires note', event);
                }
                const device = await deps.repo.getDevice(deps.db, androidId);
                if (!device) return http.err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found', event);
                const revoked = await audited(ctx, 'revoke_tokens', 'device', androidId, { note: body.note },
                    () => deps.repo.revokeDeviceTokens(deps.db, androidId));
                return http.ok({ ok: true, revoked }, event);
            }
        }

        if (method === 'GET' && path === '/devices') {
            const q = event.queryStringParameters || {};
            return http.ok(await deps.repo.listDevices(deps.db, {
                query: q.query || '', status: q.status || '', page: q.page, pageSize: q.page_size,
            }), event);
        }

        if (method === 'GET' && path === '/feedback') {
            const q = event.queryStringParameters || {};
            return http.ok(await deps.repo.listFeedback(deps.db, {
                status: q.status || '', kind: q.kind || '', page: q.page, pageSize: q.page_size,
            }), event);
        }
        const fm = path.match(/^\/feedback\/(\d+)$/);
        if (fm && method === 'GET') {
            const report = await deps.repo.getFeedback(deps.db, fm[1]);
            if (!report) return http.err(404, 'NOT_FOUND', '反馈不存在', event);
            const logs = await deps.repo.listFeedbackLogs(deps.db, fm[1]);
            return http.ok({ report, logs }, event);
        }
        if (method === 'POST' && /^\/feedback\/\d+\/status$/.test(path)) {
            const reportId = path.split('/')[2];
            const parsed = FeedbackStatusUpdateRequestSchema.safeParse(body);
            if (!parsed.success) {
                return http.err(400, 'VALIDATION_FAILED', parsed.error.issues[0]?.message || 'invalid body', event);
            }
            const report = await deps.repo.getFeedback(deps.db, reportId);
            if (!report) return http.err(404, 'NOT_FOUND', '反馈不存在', event);
            const row = await audited(ctx, 'feedback_status', 'feedback', reportId,
                { before: report.status, to: parsed.data.status },
                () => deps.repo.updateFeedbackStatus(deps.db, reportId, parsed.data.status));
            if (!row) return http.err(404, 'NOT_FOUND', '反馈不存在', event);
            return http.ok({ ok: true, id: row.id, status: row.status }, event);
        }

        // ---- model_catalog(托管 LLM 模型目录) ----
        // 写后同进程失效 llm-proxy 目录缓存(跨实例靠其 30s TTL 收敛)。
        const _invalidateCatalog = () => {
            try { require('../llm-proxy/index').invalidateCatalogCache(); }
            catch (e) { logger.error(context, 'invalidate catalog cache failed', { message: (e as Error).message }); }
        };
        // 单条模型入参校验:返回错误文案或 null
        const _validateModelEntry = (raw) => {
            if (!raw || typeof raw !== 'object') return 'entry must be an object';
            if (typeof raw.id !== 'string' || !raw.id.trim()) return 'id is required';
            const ratio = Number(raw.ratio);
            if (!Number.isFinite(ratio) || ratio <= 0) return 'ratio must be a positive number';
            return null;
        };
        const _normalizeEntry = (raw) => ({
            id: raw.id.trim(),
            display_name: (typeof raw.display_name === 'string' && raw.display_name.trim())
                ? raw.display_name.trim() : raw.id.trim(),
            short_name: (typeof raw.short_name === 'string' && raw.short_name.trim())
                ? raw.short_name.trim() : null,
            ratio: Number(raw.ratio),
            description: (typeof raw.description === 'string' && raw.description.trim())
                ? raw.description.trim() : null,
            enabled: raw.enabled !== false,
        });

        if (method === 'GET' && path === '/models') {
            return http.ok({ models: await deps.repo.listModelCatalog(deps.db) }, event);
        }

        if (method === 'POST' && path === '/models') {
            const parsed = ModelCreateRequestSchema.safeParse(body);
            if (!parsed.success) {
                return http.err(400, 'VALIDATION_FAILED', parsed.error.issues[0]?.message || 'invalid body', event);
            }
            const verr = _validateModelEntry(body);
            if (verr) return http.err(400, 'VALIDATION_FAILED', verr, event);
            const entry = _normalizeEntry(body);
            const existing = await deps.repo.getModelCatalogEntry(deps.db, entry.id);
            if (existing) {
                return http.err(409, 'MODEL_EXISTS', `Model "${entry.id}" already exists`, event);
            }
            const wantBaseline = body.is_baseline === true;
            const created = await audited(ctx, 'model_create', 'model_catalog', entry.id,
                { after: { ...entry, is_baseline: wantBaseline } },
                async () => {
                    const row = await deps.repo.insertModelCatalogEntry(deps.db, entry);
                    if (wantBaseline) {
                        // baseline 翻转两步:先清全表(此时含新行 false)再置位
                        await deps.repo.clearAllModelCatalogBaselines(deps.db);
                        await deps.repo.setModelCatalogBaseline(deps.db, entry.id);
                    }
                    return row;
                });
            _invalidateCatalog();
            return http.ok({ model: await deps.repo.getModelCatalogEntry(deps.db, entry.id) ?? created }, event);
        }

        if (method === 'POST' && path === '/models/import') {
            const parsed = ModelImportRequestSchema.safeParse(body);
            if (!parsed.success) {
                return http.err(400, 'VALIDATION_FAILED', parsed.error.issues[0]?.message || 'invalid body', event);
            }
            const config = body.config;
            const mode = body.mode === 'replace' ? 'replace' : 'merge';
            if (!config || typeof config !== 'object' || !Array.isArray(config.models) || config.models.length === 0) {
                return http.err(400, 'VALIDATION_FAILED', 'config.models must be a non-empty array', event);
            }
            const seen = new Set();
            const entries: any[] = [];
            for (const raw of config.models) {
                const verr = _validateModelEntry(raw);
                if (verr) return http.err(400, 'VALIDATION_FAILED', `${verr} (id=${raw && raw.id})`, event);
                const id = raw.id.trim();
                if (seen.has(id)) continue; // 重复 id 静默去重(与 model-catalog.js env 解析一致)
                seen.add(id);
                entries.push(_normalizeEntry(raw));
            }
            const baselineRaw = typeof config.baseline === 'string' ? config.baseline.trim() : '';
            // baseline 兜底取倍率最低者(便宜 = 基准,与目录语义一致)
            const baselineId = baselineRaw && seen.has(baselineRaw)
                ? baselineRaw
                : entries.reduce((min, e) => (e.ratio < min.ratio ? e : min), entries[0]).id;
            // 两阶段写(多语句事务不可靠,与 AUDIT_BEFORE_CHANGE 同源考量):
            //   1) 清全表 baseline → 逐条 upsert →(replace)删除集合外旧行
            //   2) 最后显式置 baseline(upsert 不带 is_baseline,见 repo 注释)
            //    中途失败重跑即收敛
            await audited(ctx, 'model_import', 'model_catalog', 'bulk',
                { mode, count: entries.length, baseline: baselineId, ids: [...seen] },
                async () => {
                    await deps.repo.clearAllModelCatalogBaselines(deps.db);
                    for (const e of entries) {
                        await deps.repo.upsertModelCatalogEntry(deps.db, e);
                    }
                    if (mode === 'replace') {
                        await deps.repo.deleteModelCatalogEntriesNotIn(deps.db, [...seen]);
                    }
                    await deps.repo.setModelCatalogBaseline(deps.db, baselineId);
                    return null;
                });
            _invalidateCatalog();
            return http.ok({ ok: true, mode, count: entries.length, baseline: baselineId }, event);
        }

        const mm = path.match(/^\/models\/([^/]+)$/);
        if (mm) {
            let modelId;
            try {
                modelId = decodeURIComponent(mm[1]);
            } catch (e) {
                return http.err(400, 'VALIDATION_FAILED', 'invalid model id encoding', event);
            }
            if (method === 'GET') {
                const model = await deps.repo.getModelCatalogEntry(deps.db, modelId);
                if (!model) return http.err(404, 'NOT_FOUND', 'Model not found', event);
                return http.ok({ model }, event);
            }
            if (method === 'PUT') {
                const parsed = ModelUpdateRequestSchema.safeParse(body);
                if (!parsed.success) {
                    return http.err(400, 'VALIDATION_FAILED', parsed.error.issues[0]?.message || 'invalid body', event);
                }
                const existing = await deps.repo.getModelCatalogEntry(deps.db, modelId);
                if (!existing) return http.err(404, 'NOT_FOUND', 'Model not found', event);
                const flipToBaseline = body.is_baseline === true && !existing.is_baseline;
                const row = await audited(ctx, 'model_update', 'model_catalog', modelId,
                    { before: existing, patch: body },
                    async () => {
                        if (flipToBaseline) {
                            await deps.repo.clearAllModelCatalogBaselines(deps.db);
                        }
                        const updated = await deps.repo.updateModelCatalogEntry(deps.db, modelId, body);
                        if (updated && flipToBaseline) {
                            await deps.repo.setModelCatalogBaseline(deps.db, modelId);
                        }
                        return updated;
                    });
                if (!row) return http.err(404, 'NOT_FOUND', 'Model not found', event);
                _invalidateCatalog();
                return http.ok({ model: await deps.repo.getModelCatalogEntry(deps.db, modelId) }, event);
            }
            if (method === 'DELETE') {
                const existing = await deps.repo.getModelCatalogEntry(deps.db, modelId);
                if (!existing) return http.err(404, 'NOT_FOUND', 'Model not found', event);
                if (existing.is_baseline) {
                    return http.err(409, 'BASELINE_UNDELETABLE',
                        'Cannot delete the baseline model; set another model as baseline first', event);
                }
                await audited(ctx, 'model_delete', 'model_catalog', modelId, { before: existing },
                    () => deps.repo.deleteModelCatalogEntry(deps.db, modelId));
                _invalidateCatalog();
                return http.ok({ ok: true }, event);
            }
        }

        return http.err(404, 'NOT_FOUND', `Unknown route: ${method} ${path}`, event);
    } catch (e) {
        if (e instanceof auth.AuthError) return http.err((e as Error).status, (e as Error).code, (e as Error).message, event);
        // lib/session.js 的 jwtError() 抛普通 Error(仅 .code),会逃过上面的 AuthError 判断:
        // 过期/非法 token 必须映射 401,前端静默续期以 401 为触发条件(否则 access 2h 过期后管理台僵死)
        if ((e as Error).code === 'JWT_EXPIRED' || (e as Error).code === 'JWT_INVALID') return http.err(401, (e as Error).code, undefined, event);
        logger.error(context, `admin-console uncaught: ${(e as Error).message}`, { path });
        return http.err(500, 'INTERNAL', 'Internal error', event);
    }
};

// ============================================================
// Fastify 原生路由表(模块自声明)
//
// 业务逻辑只有 main() 一份(92 项测试覆盖);本表把 admin-console 的每条
// URL/方法显式罗列给 Fastify——替代旧「/admin/api/* 全吞 + 内部后缀匹配」
// 的隐式桥接。请求仍翻译为 event 形状进 main,响应形状(CORS/错误码)逐字节
// 不变。新增路由:先加 main 分支,再在 ROUTES 补一行。
// ============================================================
const ROUTES: Array<{ method: string[]; url: string }> = [
    { method: ['POST'], url: '/auth/login' },
    { method: ['POST'], url: '/auth/change-password' },
    { method: ['POST'], url: '/auth/totp/setup' },
    { method: ['POST'], url: '/auth/totp/verify-setup' },
    { method: ['POST'], url: '/auth/totp' },
    { method: ['POST'], url: '/auth/refresh' },
    { method: ['POST'], url: '/auth/logout' },
    { method: ['GET'], url: '/overview' },
    { method: ['GET'], url: '/audit' },
    { method: ['GET'], url: '/devices' },
    { method: ['GET', 'POST'], url: '/devices/:androidId' },
    { method: ['POST'], url: '/devices/:androidId/quota' },
    { method: ['POST'], url: '/devices/:androidId/status' },
    { method: ['POST'], url: '/devices/:androidId/revoke-tokens' },
    { method: ['GET'], url: '/feedback' },
    { method: ['GET'], url: '/feedback/:reportId' },
    { method: ['POST'], url: '/feedback/:reportId/status' },
    { method: ['GET', 'POST'], url: '/models' },
    { method: ['POST'], url: '/models/import' },
    { method: ['GET', 'PUT', 'DELETE'], url: '/models/:modelId' },
];

/** 注册本模块全部路由;prefix 由调用方给出(/admin/api 或 /admin) */
export function registerRoutes(app: FastifyInstance, prefix: string): void {
    // Fastify 的 :param 与云函数时代路径双兼容:main 的 normalizePath 会把
    // /admin(/api) 前缀剥掉,params 段仍保持原样。
    for (const r of ROUTES) {
        app.route({
            method: [...r.method, 'OPTIONS'] as any,
            url: prefix + r.url,
            handler: async (req: any, reply: any) => {
                // event.body 必须是字符串/JSON 对象;content-type parser 缓存的
                // _rawBody 是 Buffer,直接塞进去 parseBody 会把它当已解析对象原样
                // 返回(body.username === undefined)。与其他模块统一走 event-shim。
                const { readRawBody, buildEvent, writeResult } = require('../common/event-shim');
                const bodyBuf = await readRawBody(req);
                const result = await main(buildEvent(req, bodyBuf), {});
                writeResult(reply, result);
            },
        });
    }
}
