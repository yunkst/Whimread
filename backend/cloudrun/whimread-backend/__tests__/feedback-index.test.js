/**
 * feedback 云函数单元测试
 *
 * 策略:Node 内置 test runner(node --test),脱机可跑:
 *   - lib/validate 纯函数(clampStr / sanitizeLogEntry / pgLiteral /
 *     buildLogInsertSql / checkBodySize / 限流)
 *   - 路由分发(OPTIONS → 204,未知路径 → 404,缺 admin token → 401)
 *   - submit 入参校验(缺字段 → 400,超大 body → 413)
 *
 * 集成测试(真 PG + 真 JWT)走 deploy 后 curl / feedback-fetch.mjs 验证,
 * 与 device-auth 的测试策略一致。
 *
 * 运行:
 *   cd cloudrun/whimread-backend && node --test __tests__/
 */

const { test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');

const v = require('../feedback/lib/validate');
const mod = require('../feedback/fn');

// 注意:index.js 顶层 require 了 ./common/*(部署时由 sync-common 注入),
// 本地跑测试前先执行 node scripts/cloudbase/sync-common.mjs。
// require 失败会在下方 import 时抛错,提示先同步 common。

// ============================================
// validate.clampStr
// ============================================
test('clampStr:必填缺失 → ValidationError', () => {
    assert.throws(() => v.clampStr(undefined, 10, { required: true, label: 'title' }), v.ValidationError);
    assert.throws(() => v.clampStr('', 10, { required: true, label: 'title' }), v.ValidationError);
});

test('clampStr:可选缺失 → null', () => {
    assert.equal(v.clampStr(undefined, 10), null);
    assert.equal(v.clampStr(null, 10), null);
});

test('clampStr:超长截断', () => {
    assert.equal(v.clampStr('a'.repeat(300), 200).length, 200);
});

test('clampStr:非字符串 → ValidationError', () => {
    assert.throws(() => v.clampStr(123, 10), v.ValidationError);
});

// ============================================
// validate.sanitizeLogEntry
// ============================================
test('sanitizeLogEntry:正常条目通过,level 非法回落 info', () => {
    const r = v.sanitizeLogEntry({
        timestamp: '2026-09-09T02:00:00.000Z',
        level: 'FATAL',
        message: 'hello',
        category: 'ai',
        tags: ['agent', 'tool'],
    }, 0);
    assert.equal(r.level, 'info');
    assert.equal(r.message, 'hello');
    assert.equal(r.ts, '2026-09-09T02:00:00.000Z');
    assert.deepEqual(r.tags, ['agent', 'tool']);
});

test('sanitizeLogEntry:message 缺失 → ValidationError', () => {
    assert.throws(() => v.sanitizeLogEntry({ level: 'info' }, 0), v.ValidationError);
});

test('sanitizeLogEntry:message 超长截断到 500', () => {
    const r = v.sanitizeLogEntry({ message: 'x'.repeat(800) }, 0);
    assert.equal(r.message.length, 500);
});

test('sanitizeLogEntry:stack_trace 超长截断到 4000', () => {
    const r = v.sanitizeLogEntry({ message: 'm', stack_trace: 's'.repeat(5000) }, 0);
    assert.equal(r.stack_trace.length, 4000);
});

test('sanitizeLogEntry:tags 非字符串项被过滤,超过 10 个被截断', () => {
    const r = v.sanitizeLogEntry({
        message: 'm',
        tags: ['a', 42, null, 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k'],
    }, 0);
    assert.deepEqual(r.tags, ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j']);
});

test('sanitizeLogEntry:非对象 → ValidationError', () => {
    assert.throws(() => v.sanitizeLogEntry('not an object', 3), v.ValidationError);
    assert.throws(() => v.sanitizeLogEntry(null, 3), v.ValidationError);
});

test('sanitizeLogEntry:缺 timestamp → 补当前时间(ISO 字符串)', () => {
    const r = v.sanitizeLogEntry({ message: 'm' }, 0);
    assert.equal(typeof r.ts, 'string');
    assert.ok(!Number.isNaN(Date.parse(r.ts)));
});

// ============================================
// validate.sanitizeLlmLogEntry(LLM 调用日志)
// ============================================
test('sanitizeLlmLogEntry:正常记录通过,字段类型与脱敏一致', () => {
    const r = v.sanitizeLlmLogEntry({
        id: 'llm_1700000000000_1234',
        timestamp: '2026-09-12T21:19:04.000Z',
        endpoint: 'https://llm-proxy.example.com/chat/completions',
        model: 'deepseek-ai/DeepSeek-V4-Flash',
        is_streaming: true,
        request_summary: '{"_redacted":"请求正文不落盘（含用户内容）","model":"deepseek-ai/DeepSeek-V4-Flash","messages":7,"bytes":12345}',
        response_body: '{"object":"chat.completion","choices":[{"message":{"content":"已替换"}}]}',
        duration_ms: 1800,
        is_success: true,
        error_message: null,
        prompt_tokens: 4500,
        completion_tokens: 1200,
        total_tokens: 5700,
        truncated: false,
    }, 0);
    assert.equal(r.id, 'llm_1700000000000_1234');
    assert.equal(r.model, 'deepseek-ai/DeepSeek-V4-Flash');
    assert.equal(r.is_streaming, true);
    assert.equal(r.duration_ms, 1800);
    assert.equal(r.total_tokens, 5700);
    assert.equal(r.truncated, false);
});

test('sanitizeLlmLogEntry:id 缺失 → ValidationError', () => {
    assert.throws(() => v.sanitizeLlmLogEntry({
        model: 'deepseek', response_body: 'x', is_streaming: false,
    }, 0), v.ValidationError);
});

test('sanitizeLlmLogEntry:response_body 超长截断到 MAX_LLM_RESPONSE_CHARS', () => {
    const big = 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS + 500);
    const r = v.sanitizeLlmLogEntry({ id: 'a', response_body: big }, 0);
    assert.equal(r.response_body.length, v.MAX_LLM_RESPONSE_CHARS);
});

test('sanitizeLlmLogEntry:response_body 缺失 → 允许 null', () => {
    const r = v.sanitizeLlmLogEntry({ id: 'a', is_success: false, error_message: 'timeout' }, 0);
    assert.equal(r.response_body, null);
    assert.equal(r.error_message, 'timeout');
});

test('sanitizeLlmLogEntry:duration_ms 非数字 → null', () => {
    const r = v.sanitizeLlmLogEntry({
        id: 'a', response_body: 'x', duration_ms: 'not-a-number', total_tokens: null,
    }, 0);
    assert.equal(r.duration_ms, null);
});

test('sanitizeLlmLogEntry:is_streaming 非布尔 → 默认 false', () => {
    const r = v.sanitizeLlmLogEntry({ id: 'a', response_body: 'x', is_streaming: 'yes' }, 0);
    assert.equal(r.is_streaming, false);
});

// ============================================
// validate.checkLlmTotalBudget(总字符预算)
// ============================================
test('checkLlmTotalBudget:总字符未超 → 通过', () => {
    const ok = [
        { response_body: 'x'.repeat(1000), request_summary: 'y'.repeat(100) },
        { response_body: 'x'.repeat(1000), request_summary: 'y'.repeat(100) },
    ];
    assert.doesNotThrow(() => v.checkLlmTotalBudget(ok));
});

test('checkLlmTotalBudget:总字符超 → ValidationError(整批拒收,客户端自负责)', () => {
    const tooMany = [
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
        { response_body: 'x'.repeat(v.MAX_LLM_RESPONSE_CHARS), request_summary: 'y' },
    ];
    assert.throws(() => v.checkLlmTotalBudget(tooMany), v.ValidationError);
});

// ============================================
// validate.pgLiteral / buildLogInsertSql
// ============================================
test('pgLiteral:基本类型', () => {
    assert.equal(v.pgLiteral(null), 'NULL');
    assert.equal(v.pgLiteral(undefined), 'NULL');
    assert.equal(v.pgLiteral(42), '42');
    assert.equal(v.pgLiteral(true), 'TRUE');
    assert.equal(v.pgLiteral(false), 'FALSE');
    assert.equal(v.pgLiteral("it's"), `'it''s'`);
});

test('pgLiteral:对象/数组不允许 → 抛错(防 [object Object] 注入)', () => {
    assert.throws(() => v.pgLiteral({ a: 1 }));
    assert.throws(() => v.pgLiteral([1, 2]));
});

test('pgLiteral:NaN/Infinity 拒绝', () => {
    assert.throws(() => v.pgLiteral(NaN));
    assert.throws(() => v.pgLiteral(Infinity));
});

test('buildLogInsertSql:报告附带日志(report_id 非空)', () => {
    const logs = [
        { ts: '2026-09-09T02:00:00.000Z', level: 'error', message: "boom 'quoted'", category: 'ai', stack_trace: null, tags: ['a', "b'c"] },
        { ts: '2026-09-09T02:00:01.000Z', level: 'info', message: 'ok', category: null, stack_trace: null, tags: null },
    ];
    const sqls = v.buildLogInsertSql(7, 'device-abc', logs);
    assert.equal(sqls.length, 1);
    assert.ok(sqls[0].includes("'boom ''quoted'''"), '单引号需转义');
    assert.ok(sqls[0].includes('device-abc'));
    assert.ok(sqls[0].includes(`'["a","b''c"]'::jsonb`), 'tags JSON 序列化 + jsonb cast');
    assert.ok(sqls[0].includes('NOW()'));
});

test('buildLogInsertSql:流式日志(report_id=null)seq 全 0', () => {
    const logs = [
        { ts: '2026-09-09T02:00:00.000Z', level: 'info', message: 'a', category: null, stack_trace: null, tags: null },
        { ts: '2026-09-09T02:00:01.000Z', level: 'info', message: 'b', category: null, stack_trace: null, tags: null },
    ];
    const sqls = v.buildLogInsertSql(null, 'dev', logs);
    assert.equal(sqls.length, 1);
    assert.ok(sqls[0].startsWith('INSERT INTO feedback_logs'));
    assert.ok(sqls[0].includes('NULL'), 'report_id 为 NULL');
});

test('buildLogInsertSql:50 条一批分片', () => {
    const logs = Array.from({ length: 120 }, (_, i) => ({
        ts: '2026-09-09T02:00:00.000Z', level: 'info', message: `m${i}`, category: null, stack_trace: null, tags: null,
    }));
    const sqls = v.buildLogInsertSql(1, 'dev', logs);
    assert.equal(sqls.length, 3); // 50 + 50 + 20
});

// ============================================
// validate.checkBodySize
// ============================================
test('checkBodySize:小 body 通过,超大拒绝', () => {
    assert.equal(v.checkBodySize({ body: '{"a":1}' }), true);
    const big = 'x'.repeat(v.MAX_BODY_BYTES + 1);
    assert.equal(v.checkBodySize({ body: big }), false);
});

// ============================================
// validate.checkRate(限流)
// ============================================
beforeEach(() => v.resetRateLimit());

test('checkRate:60s 内最多 5 次', () => {
    for (let i = 0; i < v.RATE_LIMIT_MAX; i++) {
        assert.equal(v.checkRate('dev-1'), true, `第 ${i + 1} 次应放行`);
    }
    assert.equal(v.checkRate('dev-1'), false, '第 6 次应拒绝');
    // 不同设备互不影响
    assert.equal(v.checkRate('dev-2'), true);
});

// ============================================
// validate.parseQuery / clampInt
// ============================================
test('parseQuery:queryStringParameters 与 path?x=y 双通道', () => {
    const q1 = v.parseQuery({ queryStringParameters: { limit: '5' }, path: '/list' });
    assert.equal(q1.limit, '5');
    const q2 = v.parseQuery({ path: '/list?kind=native_crash&since=2026-09-01' });
    assert.equal(q2.kind, 'native_crash');
    assert.equal(q2.since, '2026-09-01');
});

test('clampInt:越界钳制 + 非法回默认', () => {
    assert.equal(v.clampInt('500', 1, 100, 20), 100);
    assert.equal(v.clampInt('0', 1, 100, 20), 1);
    assert.equal(v.clampInt('abc', 1, 100, 20), 20);
});

// ============================================
// index.js 路由分发
// ============================================
test('main:OPTIONS 预检 → 204', async () => {
    const r = await mod.main({ httpMethod: 'OPTIONS' }, {});
    assert.equal(r.statusCode, 204);
});

test('main:未知路由 → 404', async () => {
    const r = await mod.main({ httpMethod: 'POST', path: '/api/v1/feedback/nope' }, {});
    assert.equal(r.statusCode, 404);
    const body = JSON.parse(r.body);
    assert.equal(body.code, 'NOT_FOUND');
});

test('main:submit body 超大 → 413(在鉴权之前)', async () => {
    const big = 'x'.repeat(v.MAX_BODY_BYTES + 1);
    const r = await mod.main({ httpMethod: 'POST', path: '/api/v1/feedback/submit', body: big }, {});
    assert.equal(r.statusCode, 413);
    const body = JSON.parse(r.body);
    assert.equal(body.code, 'PAYLOAD_TOO_LARGE');
});

test('main:upload body 超大 → 413', async () => {
    const big = 'x'.repeat(v.MAX_BODY_BYTES + 1);
    const r = await mod.main({ httpMethod: 'POST', path: '/api/logs/upload', body: big }, {});
    assert.equal(r.statusCode, 413);
});

test('main:list 无 admin token → 401', async () => {
    const r = await mod.main({ httpMethod: 'GET', path: '/api/v1/feedback/list' }, {});
    assert.equal(r.statusCode, 401);
    const body = JSON.parse(r.body);
    assert.equal(body.code, 'UNAUTHORIZED');
});

test('main:detail 缺 id → 400', async () => {
    // 临时注入 admin token 走过鉴权
    process.env.PUBLISH_API_TOKEN = 'test-token';
    try {
        const r = await mod.main({
            httpMethod: 'GET',
            path: '/api/v1/feedback/detail',
            headers: { 'x-api-token': 'test-token' },
        }, {});
        assert.equal(r.statusCode, 400);
        const body = JSON.parse(r.body);
        assert.equal(body.code, 'BAD_REQUEST');
    } finally {
        delete process.env.PUBLISH_API_TOKEN;
    }
});

test('main:logs 缺 device_id → 400', async () => {
    process.env.PUBLISH_API_TOKEN = 'test-token';
    try {
        const r = await mod.main({
            httpMethod: 'GET',
            path: '/api/v1/feedback/logs',
            headers: { 'x-api-token': 'test-token' },
        }, {});
        assert.equal(r.statusCode, 400);
    } finally {
        delete process.env.PUBLISH_API_TOKEN;
    }
});
