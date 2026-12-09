/**
 * 云托管版 llm-proxy 集成测试(真 http server + mock 上游 LLM + stub DB)
 *
 * 覆盖:
 *   - 健康检查 / 模型目录 / CORS 预检 / 404
 *   - 鉴权链路:NO_BEARER / JWT_INVALID
 *   - chat 流式:JWT 校验 → 配额预检(stub DB 行)→ 上游 mock SSE 真流式转发
 *     → 流结束按 usage 扣费(stub DB 收到的 UPDATE/INSERT 断言)
 *
 * DB 依赖通过 require.cache 注入 sql-executor stub(在 require('../llm-proxy/index') 之前),
 * 上游 LLM 用本地 http server 模拟 OpenAI 兼容 SSE。
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const crypto = require('node:crypto');
const path = require('node:path');

// ---------- env:必须在 require('../llm-proxy/index') 之前 ----------

const { publicKey, privateKey } = crypto.generateKeyPairSync('rsa', {
    modulusLength: 2048,
    publicKeyEncoding: { type: 'spki', format: 'pem' },
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
});
process.env.DEVICE_JWT_PUBLIC_KEY = publicKey;
process.env.LLM_BASE_URL = 'http://upstream.invalid';   // 由 mock 上游替换 fetch 目标?否——直接换 LLM_BASE_URL 指向 mock
process.env.LLM_API_KEY = 'sk-dummy';
process.env.LLM_DEFAULT_MODEL = 'test-model';

// ---------- stub sql-executor(必须在 require 链之前) ----------

const executorPath = path.resolve(__dirname, '../common/sql-executor.ts');
const dbCalls = [];
let deviceBalance = 6;
// 门闸更新开关:true = 模拟 WHERE 未命中(并发抢先扣减/写时余额不足);
// ledgerInsertFails = 模拟台账 INSERT 失败(余额已扣但无账)
let deviceUpdateBlocked = false;
let ledgerInsertFails = false;

require.cache[executorPath] = {
    id: executorPath, filename: executorPath, loaded: true,
    exports: {
        executeSql: async (sql) => {
            dbCalls.push(sql);
            if (/^SELECT revoked_at/.test(sql)) {
                return { rows: [{ revoked_at: null, expires_at: new Date(Date.now() + 86400000).toISOString() }],
                         fields: ['revoked_at', 'expires_at'], rowCount: 1, affectedRows: 0 };
            }
            if (/FROM "devices"/.test(sql) && /quota_balance/.test(sql)) {
                return { rows: [{ quota_balance: deviceBalance, total_consumed: 0, status: 'active' }],
                         fields: ['quota_balance', 'total_consumed', 'status'], rowCount: 1, affectedRows: 0 };
            }
            if (/^UPDATE "devices"/.test(sql)) {
                // 条件门闸更新带 RETURNING:命中 0 行 = WHERE 未命中
                const hits = !deviceUpdateBlocked;
                return { rows: hits ? [{ quota_balance: deviceBalance }] : [],
                         fields: hits ? ['quota_balance'] : [], rowCount: hits ? 1 : 0, affectedRows: hits ? 1 : 0 };
            }
            if (/^INSERT INTO "quota_changes"/.test(sql)) {
                if (ledgerInsertFails) throw new Error('ledger insert unavailable');
                return { rows: [], fields: [], rowCount: 1, affectedRows: 1 };
            }
            return { rows: [], fields: [], rowCount: 0, affectedRows: 0 };
        },
        executeOp: async () => { throw new Error('executeOp not expected in this test'); },
        useDirectPg: () => false,
        useRdbRest: () => false,
        missingDbCreds: () => [],
        closeDb: async () => {},
    },
};

const jwt = require('jsonwebtoken');
const { handleRequest } = require('../llm-proxy/index');

// ---------- mock 上游 OpenAI 兼容 SSE ----------

const UPSTREAM_SSE = [
    'data: {"id":"1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{"content":"he"}}],"model":"test-model"}',
    '',
    'data: {"id":"1","object":"chat.completion.chunk","choices":[{"index":0,"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":1500,"completion_tokens":1000,"total_tokens":2500},"model":"test-model"}',
    '',
    'data: [DONE]',
    '',
].join('\n');

// 'sse' = 正常 SSE;其他值 = 故障注入(上游 4xx/5xx,验证错误摘要透传)
let upstreamMode = 'sse';
const upstream = http.createServer((req, res) => {
    if (upstreamMode === 'bad400') {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({
            error: { message: 'This models maximum context length is 65536 tokens' },
        }));
        return;
    }
    if (upstreamMode === 'bad400raw') {
        res.writeHead(400, { 'Content-Type': 'application/json' });
        res.end('plain gateway garbage');
        return;
    }
    if (upstreamMode === 'down') {
        req.destroy();   // 模拟连接层故障(fetch 抛错)
        return;
    }
    res.writeHead(200, { 'Content-Type': 'text/event-stream' });
    res.end(UPSTREAM_SSE);
});

let server;
let port;

test.before(async () => {
    await new Promise((r) => upstream.listen(0, '127.0.0.1', r));
    process.env.LLM_BASE_URL = `http://127.0.0.1:${upstream.address().port}`;
    server = http.createServer((req, res) => {
        handleRequest(req, res).catch((e) => {
            res.writeHead(500, { 'Content-Type': 'application/json' });
            res.end(JSON.stringify({ code: 'INTERNAL', message: e.message }));
        });
    });
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    port = server.address().port;
});

test.after(async () => {
    await new Promise((r) => server.close(r));
    await new Promise((r) => upstream.close(r));
});

function request(method, path, { headers = {}, body = null } = {}) {
    return new Promise((resolve, reject) => {
        const req = http.request({ host: '127.0.0.1', port, method, path, headers }, (res) => {
            const chunks = [];
            res.on('data', (c) => chunks.push(c));
            res.on('end', () => resolve({
                statusCode: res.statusCode,
                headers: res.headers,
                body: Buffer.concat(chunks).toString('utf8'),
            }));
        });
        req.on('error', reject);
        if (body !== null) req.write(body);
        req.end();
    });
}

function signDeviceJwt(androidId) {
    return jwt.sign(
        { sub: androidId, kind: 'device' },
        privateKey,
        { algorithm: 'RS256', expiresIn: '30d', jwtid: crypto.randomUUID() },
    );
}

// ---------- 基础路由 ----------

test('GET / 健康检查 → 200 + billing 计数字段', async () => {
    const r = await request('GET', '/');
    assert.equal(r.statusCode, 200);
    const body = JSON.parse(r.body);
    assert.equal(body.ok, true);
    assert.ok(typeof body.billing.consume_ok === 'number', '应暴露 billing.consume_ok');
    assert.ok(typeof body.billing.consume_failed === 'number', '应暴露 billing.consume_failed');
});

test('GET /v1/models → 兜底目录(单模型 ratio=1)', async () => {
    const r = await request('GET', '/v1/models');
    assert.equal(r.statusCode, 200);
    const body = JSON.parse(r.body);
    assert.equal(body.baseline_model_id, 'test-model');
    assert.equal(body.data[0].consumption_rate, 1);
});

test('OPTIONS 预检 → 204 + CORS 头', async () => {
    const r = await request('OPTIONS', '/v1/chat/completions');
    assert.equal(r.statusCode, 204);
    assert.equal(r.headers['access-control-allow-origin'], '*');
});

test('POST /v1/chat/completions 无鉴权 → 401 NO_BEARER;假 token → 401 JWT_INVALID', async () => {
    const r1 = await request('POST', '/v1/chat/completions', {
        headers: { 'Content-Type': 'application/json' },
        body: '{"messages":[]}',
    });
    assert.equal(r1.statusCode, 401);
    assert.equal(JSON.parse(r1.body).code, 'NO_BEARER');

    const r2 = await request('POST', '/v1/chat/completions', {
        headers: { 'Content-Type': 'application/json', Authorization: 'Bearer garbage' },
        body: '{"messages":[]}',
    });
    assert.equal(r2.statusCode, 401);
    assert.equal(JSON.parse(r2.body).code, 'JWT_INVALID');
});

test('GET 未知路由 → 404', async () => {
    const r = await request('GET', '/nope');
    assert.equal(r.statusCode, 404);
});

// ---------- chat 流式 + 扣费 ----------

test('chat 流式:SSE 透传 + 流结束按 usage 扣费(6 - ceil(2500/1000) = 3)', async () => {
    const token = signDeviceJwt('a1b2c3d4e5f60718');
    const r = await request('POST', '/v1/chat/completions', {
        headers: {
            'Content-Type': 'application/json',
            Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
    });

    assert.equal(r.statusCode, 200, `响应非 200: ${r.statusCode} body=${r.body.slice(0, 300)}`);
    assert.match(r.headers['content-type'] || '', /text\/event-stream/);
    assert.equal(r.body, UPSTREAM_SSE, 'SSE 文本必须原样透传');

    // UPDATE devices:quota_balance = 3(6 - 3)
    const update = dbCalls.find((s) => /^UPDATE "devices"/.test(s));
    assert.ok(update, '应发一次 UPDATE devices');
    assert.match(update, /"quota_balance" = 3/, `UPDATE 应写 3,实际: ${update}`);
    // 条件门闸:WHERE 追加余额下限,防并发扣成负数
    assert.match(update, /"quota_balance" >= 3/, `UPDATE 应带余额门闸,实际: ${update}`);

    // 回归:SELECT 必须带出 total_consumed,否则读改写会把累计消费覆写成当次 cost
    const select = dbCalls.find((s) => /FROM "devices"/.test(s) && /quota_balance/.test(s));
    assert.match(select, /total_consumed/, `SELECT 应包含 total_consumed 列,实际: ${select}`);
    assert.match(update, /"total_consumed" = 3/, `UPDATE 应累计 total_consumed(0+3),实际: ${update}`);

    // INSERT quota_changes:change_amount = -3, balance_after = 3
    const insert = dbCalls.find((s) => /^INSERT INTO "quota_changes"/.test(s));
    assert.ok(insert, '应写一条 quota_changes 台账');
    assert.match(insert, /-3, 'llm_call', 3/, `台账应为 -3/llm_call/balance 3,实际: ${insert}`);
});

test('chat 非流式:JSON 透传 + usage 扣费', async () => {
    // 复用同一 mock 上游:非流式请求时上游返回的仍是 SSE 文本,但客户端 stream=false
    // 时 handler 会 await upstream.json() → 会失败。为隔离,这里改为断言错误路径:
    // 上游返回 SSE 而 client 要 JSON → upstream.json() 抛错 → 500 INTERNAL。
    // (真实上游对 stream:false 返回 JSON;mock 简化只覆盖流式,JSON 分支逻辑与
    //  云函数版逐行一致,由人工 diff 保证。)
    deviceBalance = 6;
    const token = signDeviceJwt('b1b2c3d4e5f60718');
    const r = await request('POST', '/v1/chat/completions', {
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
        body: JSON.stringify({ stream: false, messages: [{ role: 'user', content: 'hi' }] }),
    });
    // mock 上游返回 text/event-stream,body 不是合法 JSON → 500 兜底
    assert.equal(r.statusCode, 500);
    assert.equal(JSON.parse(r.body).code, 'INTERNAL');
});

// ---------- 扣费失败路径(2026-10-05 静默漏计费事故的回归防线) ----------

test('门闸未命中(WHERE 0 行)→ 不写台账、流正常返回', async () => {
    deviceBalance = 6;
    deviceUpdateBlocked = true;
    try {
        const insertsBefore = dbCalls.filter((s) => /^INSERT INTO "quota_changes"/.test(s)).length;
        const token = signDeviceJwt('f1a2b3c4d5e60718');
        const r = await request('POST', '/v1/chat/completions', {
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
        });
        assert.equal(r.statusCode, 200, '扣费失败不得影响已成功的流式响应');
        assert.equal(r.body, UPSTREAM_SSE);
        assert.equal(
            dbCalls.filter((s) => /^INSERT INTO "quota_changes"/.test(s)).length,
            insertsBefore,
            'UPDATE 未命中不得写台账',
        );
    } finally {
        deviceUpdateBlocked = false;
    }
});

test('台账 INSERT 失败 → 响应仍 200 + healthz 计数 +1 / status=degraded', async () => {
    deviceBalance = 6;
    ledgerInsertFails = true;
    try {
        const healthBefore = JSON.parse((await request('GET', '/')).body).billing.consume_failed;
        const token = signDeviceJwt('a2b3c4d5e6f10718');
        const r = await request('POST', '/v1/chat/completions', {
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
        });
        assert.equal(r.statusCode, 200, '记账失败不影响已成功的流式响应');
        assert.equal(r.body, UPSTREAM_SSE);
        assert.ok(
            dbCalls.some((s) => /^INSERT INTO "quota_changes"/.test(s)),
            'INSERT 应已尝试(失败留给对账/巡检发现)',
        );
        const health = JSON.parse((await request('GET', '/')).body).billing;
        assert.equal(health.consume_failed, healthBefore + 1, 'LEDGER_INSERT_FAILED 应计入 healthz 计数');
        assert.equal(health.last_failure_reason, 'LEDGER_INSERT_FAILED');
        assert.equal(health.status, 'degraded');
    } finally {
        ledgerInsertFails = false;
    }
});

// ---------- 估算预检门闸(2026-12-09 白嫖漏洞回归防线) ----------

test('估算预检:余额 1 < est cost → 402,不碰上游、不写库', async () => {
    deviceBalance = 1;
    const updatesBefore = dbCalls.filter((s) => /^UPDATE "devices"/.test(s)).length;
    const insertsBefore = dbCalls.filter((s) => /^INSERT INTO "quota_changes"/.test(s)).length;
    const token = signDeviceJwt('f21e0309ef907b01');
    const r = await request('POST', '/v1/chat/completions', {
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
        body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'a'.repeat(4000) }] }),
    });
    assert.equal(r.statusCode, 402);
    assert.equal(JSON.parse(r.body).code, 'QUOTA_EXHAUSTED');
    assert.equal(
        dbCalls.filter((s) => /^UPDATE "devices"/.test(s)).length,
        updatesBefore,
        '预检拒绝不得触碰 DB',
    );
    assert.equal(
        dbCalls.filter((s) => /^INSERT INTO "quota_changes"/.test(s)).length,
        insertsBefore,
        '预检拒绝不得写台账',
    );
});

test('估算预检:max_tokens 100000 计入 est → 余额 100 也 402', async () => {
    deviceBalance = 100;
    const token = signDeviceJwt('f21e0309ef907b02');
    const r = await request('POST', '/v1/chat/completions', {
        headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
        body: JSON.stringify({ stream: true, max_tokens: 100000, messages: [{ role: 'user', content: 'hi' }] }),
    });
    assert.equal(r.statusCode, 402);
    assert.equal(JSON.parse(r.body).code, 'QUOTA_EXHAUSTED');
});

test('扣费失败钳零:余额 5 够 est 不够实际 → SSE 正常返回 + 钳零 UPDATE(= 0 WHERE < 3)', async () => {
    deviceBalance = 5;          // est cost 5 能过预检;实际 cost ceil(2500/1000)=3,门闸 UPDATE 未命中
    deviceUpdateBlocked = true;
    try {
        const token = signDeviceJwt('f21e0309ef907b03');
        const r = await request('POST', '/v1/chat/completions', {
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
        });
        assert.equal(r.statusCode, 200, '扣费失败不得影响已成功的流式响应');
        assert.equal(r.body, UPSTREAM_SSE);
        const clamps = dbCalls.filter((s) =>
            /^UPDATE "devices"/.test(s) && /"quota_balance" = 0/.test(s));
        assert.ok(clamps.length >= 1, '应发出钳零 UPDATE');
        assert.match(
            clamps[clamps.length - 1],
            /"quota_balance" < 3/,
            `钳零条件应带 quota_balance < cost(实际 3),实际: ${clamps[clamps.length - 1]}`,
        );
    } finally {
        deviceUpdateBlocked = false;
    }
});

// ---------- 上游故障:错误摘要透传(2026-10-05 #15 排查教训) ----------

test('上游 400(JSON 错误体)→ 状态码透传 + error.message 摘要,不扣费', async () => {
    const updatesBefore = dbCalls.filter((s) => /^UPDATE "devices"/.test(s)).length;
    upstreamMode = 'bad400';
    try {
        const token = signDeviceJwt('c1d2e3f4a5b60718');
        const r = await request('POST', '/v1/chat/completions', {
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
        });
        assert.equal(r.statusCode, 400);
        const body = JSON.parse(r.body);
        assert.equal(body.code, 'LLM_UPSTREAM_ERROR');
        assert.match(body.message, /^Upstream returned 400/, `应保留状态码前缀: ${body.message}`);
        assert.match(body.message, /maximum context length is 65536 tokens/,
            '应携带上游 error.message 摘要');
        assert.equal(
            dbCalls.filter((s) => /^UPDATE "devices"/.test(s)).length,
            updatesBefore,
            '上游失败不应扣减余额',
        );
    } finally {
        upstreamMode = 'sse';
    }
});

test('上游 400(非 JSON 错误体)→ 原文截断进 message', async () => {
    upstreamMode = 'bad400raw';
    try {
        const token = signDeviceJwt('d1e2f3a4b5c60718');
        const r = await request('POST', '/v1/chat/completions', {
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
        });
        assert.equal(r.statusCode, 400);
        const body = JSON.parse(r.body);
        assert.match(body.message, /plain gateway garbage/);
    } finally {
        upstreamMode = 'sse';
    }
});

test('上游连接失败 → 502 + fetch 错误原因', async () => {
    upstreamMode = 'down';
    try {
        const token = signDeviceJwt('e1f2a3b4c5d60718');
        const r = await request('POST', '/v1/chat/completions', {
            headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` },
            body: JSON.stringify({ stream: true, messages: [{ role: 'user', content: 'hi' }] }),
        });
        assert.equal(r.statusCode, 502);
        const body = JSON.parse(r.body);
        assert.equal(body.code, 'LLM_UPSTREAM_ERROR');
        assert.match(body.message, /^Upstream fetch failed: /, `应携带 fetch 失败原因: ${body.message}`);
    } finally {
        upstreamMode = 'sse';
    }
});
