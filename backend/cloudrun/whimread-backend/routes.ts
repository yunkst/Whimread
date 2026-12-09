/**
 * 路由挂载:各业务模块以显式路由表向 Fastify 原生注册
 *
 * 路径按云函数时代的网关路由一一对应:
 *   /api/v1/devices/{challenge,register,me,redeem}       → device-auth
 *   /admin/api/**                                        → admin-console(原生路由表)
 *   /api/v1/app/releases/latest                          → app-release
 *   /api/admin/app/releases/{publish,init,chunk,finalize} → app-release
 *   /api/v1/feedback/** 与 /api/logs/**                  → feedback
 *   /v1/chat/completions、/v1/models                     → llm-proxy(hijack 流式)
 *
 * 旧 event-bridge.ts 的「前缀全吞 + 内部后缀匹配」隐式桥接已移除:
 * 每个模块在自己的 fn.ts 里声明 ROUTES 表并导出 registerRoutes(范式见
 * admin-console/fn.ts),req→event 的翻译工具收敛在 common/event-shim.ts。
 */

'use strict';

import type { FastifyInstance } from 'fastify';

export {};

const adminConsole = require('./admin-console/fn');
const appRelease = require('./app-release/fn');
const deviceAuth = require('./device-auth/fn');
const feedback = require('./feedback/fn');
const llmProxy = require('./llm-proxy/index');
const scriptRepo = require('./script-repo/fn');

function registerRoutes(fastify: FastifyInstance): void {
    // ----- device-auth -----
    deviceAuth.registerRoutes(fastify, '/api/v1/devices');

    // ----- admin-console -----
    // 兼容两种触发形态:/admin/api(管理台 VITE_API_BASE)与 /admin(旧网关形态)
    adminConsole.registerRoutes(fastify, '/admin/api');
    adminConsole.registerRoutes(fastify, '/admin');

    // ----- app-release -----
    appRelease.registerRoutes(fastify);

    // ----- feedback -----
    feedback.registerRoutes(fastify, '/api/v1/feedback');
    feedback.registerRoutes(fastify, '/api/logs');

    // ----- script-repo -----
    // 设备侧挂在 /api/v1/scripts,管理侧挂在 /api/admin/scripts(同一模块,鉴权不同)
    scriptRepo.registerRoutes(fastify, '/api/v1/scripts', 'device');
    scriptRepo.registerRoutes(fastify, '/api/admin/scripts', 'admin');

    // ----- llm-proxy:流式不走 event 形状,直接 hijack 给 handleRequest -----
    // 注意:Fastify 的 body parser 已消费 req 流,这里把 req 包装成
    // 一个一次性 Readable,让 llm-proxy 的 readBody() 的 'end' 事件正常触发。
    fastify.route({
        method: ['GET', 'POST', 'OPTIONS'],
        url: '/v1/*',
        handler: async (req: any, reply: any) => {
            reply.hijack();
            const { Readable } = require('node:stream');
            const raw = req.raw;
            // ⚠️ Readable 构造器只读 Stream 选项,headers/method/url 必须构造后赋值
            const fakeReq = new Readable({ read() {} });
            fakeReq.headers = req.headers;
            fakeReq.method = raw.method;
            fakeReq.url = raw.url;
            fakeReq.socket = raw.socket;
            fakeReq.push(raw._rawBody || null);
            fakeReq.push(null);
            try {
                await llmProxy.handleRequest(fakeReq, reply.raw);
            } catch (e: any) {
                req.log.error({ err: e }, 'llm-proxy handler escaped');
                if (!reply.raw.headersSent) {
                    reply.raw.writeHead(500, { 'Content-Type': 'application/json' });
                    reply.raw.end(JSON.stringify({ code: 'INTERNAL', message: 'Internal error' }));
                } else {
                    reply.raw.destroy();
                }
            }
        },
    });
}

export { registerRoutes };
