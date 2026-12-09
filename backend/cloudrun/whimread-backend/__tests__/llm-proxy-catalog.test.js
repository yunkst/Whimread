/**
 * llm-proxy 模型目录 DB 读取(getCatalog)单测
 *
 * 锁定兜底链契约:
 *   DB model_catalog enabled 行 → 空/出错回退 LLM_MODELS_CONFIG → 再回退 LLM_DEFAULT_MODEL
 * 以及 30s TTL 缓存与 invalidateCatalogCache 主动失效。
 *
 * fake db 只实现 getCatalog 用的链:from('model_catalog').select().eq('enabled',true).order()
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');

process.env.ADMIN_JWT_SECRET ||= 'test-secret-for-unit-tests-only';

const llmProxy = require('../llm-proxy/index');

/** 可编程 fake:rows 返回内存行;throwError=true 时查询抛错 */
function makeCatalogSourceDb({ rows = [], throwError = false } = {}) {
    let readCount = 0;
    const db = {
        from(table) {
            assert.equal(table, 'model_catalog');
            const b = {
                select() { return this; },
                eq() { return this; },
                order() { return this; },
                async then(resolve) {
                    readCount += 1;
                    if (throwError) return resolve({ data: null, error: { code: 'DB_DOWN' } });
                    return resolve({ data: rows.map((r) => ({ ...r })), error: null });
                },
            };
            return b;
        },
    };
    return { db, getReadCount: () => readCount };
}

/** catalogFromRows 契约:ratio 字符串归一 / baseline 解析 / 排序 */
test('catalogFromRows:ratio 字符串归一为数字,baseline 唯一,按 ratio 升序', () => {
    const { catalogFromRows } = require('../llm-proxy/model-catalog');
    const catalog = catalogFromRows([
        { id: 'pro', display_name: 'Pro', ratio: '5', is_baseline: false },
        { id: 'flash', display_name: 'Flash', ratio: '1', is_baseline: 't' },
        { id: 'bad', display_name: 'Bad', ratio: '0' },       // 非法 → 剔除
        { id: 'mid', display_name: 'Mid', ratio: 3 },
    ]);
    assert.ok(catalog);
    assert.deepEqual(catalog.models.map((m) => m.id), ['flash', 'mid', 'pro']);
    assert.equal(catalog.baseline_id, 'flash');
    assert.equal(catalog.models[0].ratio, 1);
    assert.equal(typeof catalog.models[0].ratio, 'number');
    assert.equal(catalog.models.find((m) => m.id === 'pro').baseline, false);
});

test('catalogFromRows:无显式 baseline → 兜底最便宜;空行 → null', () => {
    const { catalogFromRows } = require('../llm-proxy/model-catalog');
    const c = catalogFromRows([
        { id: 'a', display_name: 'A', ratio: 2 },
        { id: 'b', display_name: 'B', ratio: 1 },
    ]);
    assert.equal(c.baseline_id, 'b');
    assert.equal(catalogFromRows([]), null);
});

test('DB 目录优先:有行 → 用 DB(忽略 env)', async () => {
    llmProxy.invalidateCatalogCache();
    process.env.LLM_MODELS_CONFIG = JSON.stringify({
        baseline: 'env-model',
        models: [{ id: 'env-model', display_name: 'Env', ratio: 1 }],
    });
    const { db, getReadCount } = makeCatalogSourceDb({
        rows: [{ id: 'db-model', display_name: 'DB', short_name: 'D', ratio: 1, description: null, is_baseline: true }],
    });
    llmProxy.__setDeps({ db: () => db, now: () => Date.now() });

    const catalog = await llmProxy.getCatalog();
    assert.equal(catalog.baseline_id, 'db-model');
    assert.equal(catalog.models.length, 1);
    assert.equal(getReadCount(), 1);
    delete process.env.LLM_MODELS_CONFIG;
});

test('TTL:30s 内命中缓存不再读 DB;invalidate 后重读', async () => {
    llmProxy.invalidateCatalogCache();
    let clock = 1_000_000;
    const { db, getReadCount } = makeCatalogSourceDb({
        rows: [{ id: 'm', display_name: 'M', ratio: 1, is_baseline: true }],
    });
    llmProxy.__setDeps({ db: () => db, now: () => clock });

    await llmProxy.getCatalog();
    clock += 29_000;
    await llmProxy.getCatalog();
    assert.equal(getReadCount(), 1, '30s 内应命中缓存');

    clock += 2_000; // 累计 31s,过期
    await llmProxy.getCatalog();
    assert.equal(getReadCount(), 2, 'TTL 过期后应重读 DB');

    llmProxy.invalidateCatalogCache();
    await llmProxy.getCatalog();
    assert.equal(getReadCount(), 3, 'invalidate 后应立即重读 DB');
});

test('DB 空 → 回退 LLM_MODELS_CONFIG env;env 也无 → 回退 LLM_DEFAULT_MODEL 单条', async () => {
    llmProxy.invalidateCatalogCache();
    const { db } = makeCatalogSourceDb({ rows: [] });
    llmProxy.__setDeps({ db: () => db, now: () => Date.now() });

    process.env.LLM_MODELS_CONFIG = JSON.stringify({
        baseline: 'env-model',
        models: [{ id: 'env-model', display_name: 'Env', ratio: 1 }],
    });
    const viaEnv = await llmProxy.getCatalog();
    assert.equal(viaEnv.baseline_id, 'env-model');
    delete process.env.LLM_MODELS_CONFIG;

    llmProxy.invalidateCatalogCache();
    process.env.LLM_DEFAULT_MODEL = 'solo-model';
    const viaDefault = await llmProxy.getCatalog();
    assert.equal(viaDefault.baseline_id, 'solo-model');
    assert.equal(viaDefault.models.length, 1);
    delete process.env.LLM_DEFAULT_MODEL;
});

test('DB 出错 → 回退 env,不抛异常', async () => {
    llmProxy.invalidateCatalogCache();
    process.env.LLM_DEFAULT_MODEL = 'fallback-model';
    const { db } = makeCatalogSourceDb({ throwError: true });
    llmProxy.__setDeps({ db: () => db, now: () => Date.now() });

    const catalog = await llmProxy.getCatalog();
    assert.equal(catalog.baseline_id, 'fallback-model');
    delete process.env.LLM_DEFAULT_MODEL;
});
