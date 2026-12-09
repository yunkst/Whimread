/**
 * 云函数 event 形状兼容 shim
 *
 * 历史背景:各业务 main(event, context) 从云函数时代逐行迁移,期望
 *   { httpMethod, path, headers(全小写), queryStringParameters, body, isBase64Encoded }
 * 各模块现在以显式 ROUTES 表 + registerRoutes(app, prefix) 向 Fastify 原生注册
 * 路由(见 admin-console/fn.ts 范式);本模块只保留 req→event 的翻译工具,
 * 旧的「前缀全吞 + 内部后缀匹配」mountFn 桥接已随 event-bridge.ts 移除。
 *
 * 二进制请求(chunk 上传等)以 base64 承载,与云函数网关行为一致。
 */

'use strict';

import type { FastifyReply, FastifyRequest } from 'fastify';

export {};

export const BINARY_TYPES = /^(application\/octet-stream|application\/pdf|image\/|audio\/|video\/|multipart\/)/i;

/** 收集完整请求体:优先用 Fastify content-type-parser 已缓存的 _rawBody,否则读原始流 */
export async function readRawBody(req: FastifyRequest): Promise<Buffer> {
    const raw = req.raw as any;
    if (raw._rawBody !== undefined) return raw._rawBody;
    const chunks: Buffer[] = [];
    for await (const c of req.raw) chunks.push(c as Buffer);
    return Buffer.concat(chunks);
}

export function lowerKeys(headers: Record<string, unknown> | undefined): Record<string, string> {
    const out: Record<string, string> = {};
    for (const [k, v] of Object.entries(headers || {})) {
        out[k.toLowerCase()] = Array.isArray(v) ? v.join(',') : String(v);
    }
    return out;
}

/** Fastify request + 原始 body → 云函数 event 形状 */
export function buildEvent(req: FastifyRequest, bodyBuf: Buffer) {
    const contentType = String(req.headers['content-type'] || '');
    const isBinary = BINARY_TYPES.test(contentType) && !/json|text|urlencoded/i.test(contentType);
    const url = (req.raw as any).url || req.url || '/';
    return {
        httpMethod: req.method,
        path: url,
        headers: lowerKeys(req.headers as Record<string, unknown>),
        queryStringParameters: Object.fromEntries(new URL(url, 'http://localhost').searchParams),
        body: isBinary ? bodyBuf.toString('base64') : bodyBuf.toString('utf8'),
        isBase64Encoded: isBinary,
    };
}

/** 把 main 返回的 {statusCode, headers, body} 写回 Fastify reply */
export function writeResult(reply: FastifyReply, result: any): void {
    const statusCode = (result && result.statusCode) || 200;
    const headers = (result && result.headers) || { 'Content-Type': 'application/json' };
    reply.code(statusCode).headers(headers);
    reply.send((result && result.body) || '');
}
