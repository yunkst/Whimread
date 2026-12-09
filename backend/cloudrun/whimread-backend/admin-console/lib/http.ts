/**
 * 响应工厂 + CORS 白名单(规格 §7)
 * 不复用 common/errors.js 的 ok/err:它们硬编码 ACAO:*,对管理台过宽。
 * 无 cookie → 无需 credentials;Origin 不在白名单则不回 ACAO(浏览器侧即被拦),
 * 对 curl/CLI 无 Origin 的请求照常响应(管理台是「人 + 偶发脚本」,不做 UA 限制)。
 */

'use strict';

export {};

function allowedOrigins() {
    return (process.env.ADMIN_WEB_ORIGINS || '').split(',').map((s) => s.trim()).filter(Boolean);
}

function baseHeaders(event) {
    const h = { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', Vary: 'Origin' };
    const origin = event?.headers?.origin || event?.headers?.Origin;
    if (origin && allowedOrigins().includes(origin)) {
        h['Access-Control-Allow-Origin'] = origin;
        h['Access-Control-Allow-Methods'] = 'GET, POST, OPTIONS';
        h['Access-Control-Allow-Headers'] = 'Content-Type, Authorization';
    }
    return h;
}

function ok(data, event, statusCode = 200) {
    return { statusCode, headers: baseHeaders(event), body: JSON.stringify(data) };
}

function err(statusCode, code, message, event) {
    const body = { code, ...(message ? { message } : {}) };
    return { statusCode, headers: baseHeaders(event), body: JSON.stringify(body) };
}

function handleOptions(event) {
    return { statusCode: 204, headers: baseHeaders(event), body: '' };
}

/**
 * 兼容两种网关形态(计划 §0.1):
 *   /admin/api/auth/login → /auth/login(触发路径 /admin/api,透传)
 *   /admin/auth/login     → /auth/login(未透传或触发路径 /admin)
 */
function normalizePath(rawPath) {
    let p = String(rawPath || '').split('?')[0].replace(/\/+$/, '');
    p = p.replace(/^\/admin(\/api)?(?=\/|$)/, '');
    return p || '/';
}

function getIp(event) {
    const xf = event?.headers?.['x-forwarded-for'] || event?.headers?.['X-Forwarded-For'];
    if (xf) return String(xf).split(',')[0].trim();
    return event?.headers?.['x-real-ip'] || event?.headers?.['X-Real-Ip'] || '';
}

function parseBody(event) {
    if (!event?.body) return {};
    // Buffer(typeof 'object')不能走下面的分支原样返回,必须先转字符串再解析,
    // 否则 body.username 恒为 undefined(单容器期登录 401 的根因)
    if (Buffer.isBuffer(event.body)) {
        try { return JSON.parse(event.body.toString('utf8')); } catch { return {}; }
    }
    if (typeof event.body === 'object') return event.body;
    try { return JSON.parse(event.body); } catch { return {}; }
}

export { ok, err, handleOptions, normalizePath, getIp, parseBody, allowedOrigins };
