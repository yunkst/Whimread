/**
 * Whimread 后端(单容器 Fastify 版)
 *
 * 把原 5 个云托管服务(device-auth / admin-console / app-release / feedback /
 * llm-proxy)收敛成一个 Fastify 应用,业务代码(fn.js)逐行沿用。
 *
 * CloudRun 就绪探针打 GET / 或 /healthz。
 */

'use strict';

export {};

const Fastify = require('fastify');
const { registerRoutes } = require('./routes');
const { closeDb, missingDbCreds, useDirectPg } = require('./common/sql-executor');
const { getBillingStats } = require('./common/quota');

const PORT = parseInt(process.env.PORT || '3000', 10);

const app = Fastify({
    // 请求体上限:LLM 长上下文 20MB(与旧 llm-proxy 一致);我们不用 body parser,
    // 自己在各 handler(common/event-shim)读原始流,这个限制作为兜底防线
    bodyLimit: 20 * 1024 * 1024,
    // 关闭内置日志的请求日志(我们的业务 logger 已打关键事件),保留错误日志
    logger: {
        level: process.env.LOG_LEVEL || 'warn',
    },
    disableRequestLogging: true,
});

// Fastify 默认的 application/json parser 会消费 req 流,而 llm-proxy 走
// reply.hijack() 直接拿原始 req/res。这里把内置 parser 全部替换为:
//   1. 缓存完整 body 到 req.raw._rawBody(llm-proxy 的 readBody / event-shim 都从这里读)
//   2. 不做任何 JSON 解析(各业务 fn.js 自己 parseBody)
// 'text/plain' 也要移除,否则会与 '*' 冲突。
app.removeAllContentTypeParsers();
app.addContentTypeParser('*', { parseAs: 'buffer', bodyLimit: 20 * 1024 * 1024 },
    (req, body, done) => {
        req.raw._rawBody = body;
        done(null, body);
    });

// 健康检查(CloudRun 探针)
// billing 字段:计费失败进程内计数(consumeQuota 失败对外唯一的观测口,
// 2026-10-05 静默漏计费 9 小时事故的教训);探针只看 ok 字段,不受影响。
app.get('/', async () => ({ ok: true, billing: getBillingStats() }));
app.get('/healthz', async () => ({ ok: true, billing: getBillingStats() }));

// 兜底 404(未被任何前缀匹配的路径)
app.setNotFoundHandler(async (req, reply) => {
    reply.code(404).send({ code: 'NOT_FOUND', message: `Unknown route: ${req.method} ${req.url}` });
});

// 全局错误兜底(handler 内部已各自兜底,这里是最后防线)
app.setErrorHandler(async (err, req, reply) => {
    req.log.error({ err }, 'unhandled error');
    if (!reply.sent) {
        reply.code(500).send({ code: 'INTERNAL', message: 'Internal error' });
    }
});

registerRoutes(app);

async function start() {
    await app.listen({ port: PORT, host: '0.0.0.0' });
    // eslint-disable-next-line no-console
    console.log(`[info] whimread-backend listening on :${PORT} (db=${useDirectPg() ? 'pg-direct' : 'rdb-rest/tc3'})`);
    const missing = missingDbCreds();
    if (missing.length > 0) {
        // eslint-disable-next-line no-console
        console.error(`[error] DB creds missing: ${missing.join(', ')} — 所有 DB 调用将失败`);
    }
}

// 优雅停机:CloudRun 缩容/发版发 SIGTERM,排空在途请求后关池退出
let shuttingDown = false;
async function shutdown(signal) {
    if (shuttingDown) return;
    shuttingDown = true;
    // eslint-disable-next-line no-console
    console.log(`[info] ${signal} received, draining...`);
    try {
        await app.close();
        await closeDb();
        process.exit(0);
    } catch (e) {
        // eslint-disable-next-line no-console
        console.error('[error] shutdown error:', (e as Error).message);
        process.exit(1);
    }
    // 兜底:排空超过 10s 强制退出,避免卡住平台回收
    setTimeout(() => process.exit(0), 10_000).unref();
}
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));

if (require.main === module) {
    start().catch((e) => {
        // eslint-disable-next-line no-console
        console.error('[error] failed to start:', (e as Error).message);
        process.exit(1);
    });
}

export { app, start };
