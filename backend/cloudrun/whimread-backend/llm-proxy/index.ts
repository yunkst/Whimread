/**
 * Whimread llm-proxy(云托管版)
 *
 * 与云函数版的差异:
 *   - 入口从 exports.main(event) 改为 handleRequest(req, res)(node:http)
 *   - 流式响应从「读完整 SSE 文本再透传」改为真流式 pipe(首 token 延迟大幅降低);
 *     扣费在流结束/中止时基于已累计的 SSE 文本进行,计费语义不变
 *   - DB 走 sql-executor 双模式(PG 直连优先,TC3 控制面回落)
 *
 * 路由(网关剥不剥 /v1 前缀都兼容,后缀匹配):
 *   POST /v1/chat/completions  OpenAI 兼容 chat(鉴权 + 配额预检 + 倍率扣减)
 *   GET  /v1/models            公开模型目录(倍率、display_name、是否基准)
 *   GET  / | /healthz          健康检查(CloudRun 就绪探针)
 *
 * 工作流(chat):
 *   1. 验证设备 JWT → android_id
 *   2. 配额预检:balance >= 1 + 估算门闸(输入字符/2 + max_tokens|4096 → 最坏
 *      cost,余额不够 → 402;防「余额 1 白嫖」,2026-12-09)
 *   3. 读环境变量 LLM_BASE_URL / LLM_API_KEY(运营方持有)
 *   4. 解析请求 model → 在 model-catalog 白名单内 → 取出 ratio;
 *      不在白名单(空 / 未知) → 走 baseline(ratio=1),保证旧客户端 / 兜底可用
 *   5. 转发到上游 LLM,带 Authorization: Bearer LLM_API_KEY
 *   6. 非流式:读 usage.total_tokens → 算 cost = ceil(tokens/1000 * ratio) → 扣减
 *      (扣费失败(余额不足)→ 钳零余额兜底)
 *   7. 流式:边转发边累计 SSE 文本,流结束解析最后一个 usage → 按 ratio 扣减;
 *      客户端中途断开 → abort 上游,无 usage 时按保底扣(应用倍率);
 *      扣费失败(余额不足)→ 钳零余额兜底
 *
 * ⚠️ [Skill: sensitive-runtime-data-protection] 不能 echo process.env / 请求头
 */

'use strict';

export {};

const { PassThrough, Readable } = require('node:stream');
const { ok, err, sseHeaders, parseBody, ErrorCodes } = require('../common/errors');
const { getDb } = require('../common/db');
const { verifyDeviceJwt } = require('../common/jwt');
const { consumeQuota, clampQuotaToZero, getQuota, calcCost, getBillingStats } = require('../common/quota');
const {
    loadModelCatalog,
    fallbackCatalog,
    resolveModel,
    catalogToResponse,
    catalogFromRows,
} = require('./model-catalog');
const logger = require('../common/logger');
const { parseLastUsageFromSse } = require('./sse-parser');

// 模型目录按需加载 + 进程内 TTL 缓存:
//   1) 缓存新鲜(< TTL) → 直接返回,避免每请求打 DB
//   2) DB 读 model_catalog enabled 行,按 ratio 升序;非空 → catalogFromRows
//   3) DB 空 / 失败 → 旧 env 目录(loadModelCatalog / fallbackCatalog)兜底
//   4) 全失败 → null(由 handleListModels / chat 返回 503/走默认 model)
//
// 多容器部署下,同进程内的写操作会调 invalidateCatalogCache() 立即清掉本实例
// 缓存;其他实例依赖 TTL(默认 30s)收敛。完全实时需要共享缓存(例如把 updated_at
// 写入一张 bump 表 + 跨进程轮询),当前不做。
const CATALOG_TTL_MS = 30_000;
let _catalogCache: { catalog: any; at: number } | null = null; // { catalog, at }

const deps = {
    db: () => getDb(null),
    now: () => Date.now(),
};
function __setDeps(patch) { Object.assign(deps, patch); }

async function getCatalog() {
    const now = deps.now();
    if (_catalogCache && (now - _catalogCache.at) < CATALOG_TTL_MS) {
        return _catalogCache.catalog;
    }
    let catalog = null;
    try {
        const db = deps.db();
        const { data, error } = await db.from('model_catalog')
            .select('id, display_name, short_name, ratio, description, is_baseline')
            .eq('enabled', true)
            .order('ratio', { ascending: true });
        if (error) throw new Error(error.code || 'db_error');
        catalog = catalogFromRows(data || []);
    } catch (e) {
        logger.warn(null, 'model catalog DB read failed; falling back to env', { error: (e as Error).message });
    }
    if (!catalog) {
        catalog = loadModelCatalog(process.env) || fallbackCatalog(process.env);
    }
    _catalogCache = { catalog, at: now };
    return catalog;
}

function invalidateCatalogCache() {
    _catalogCache = null;
}

/**
 * node:http 请求入口(server.js 注册)
 * 返回 true 表示已写回响应;false 表示 404 由调用方兜底。
 */
async function handleRequest(req, res) {
    const context = { requestId: req.headers['x-request-id'] || `run-${Date.now()}` };
    const method = req.method || 'GET';
    const rawPath = (req.url || '').split('?')[0].replace(/\/+$/, '');
    const route = rawPath.split('/').pop() || '';

    // CORS 预检
    if (method === 'OPTIONS') {
        writeResponse(res, { statusCode: 204, headers: {
            'Access-Control-Allow-Origin': '*',
            'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
            'Access-Control-Allow-Headers': 'Content-Type, Authorization',
        }, body: '' });
        return true;
    }

    // 健康检查(CloudRun 就绪探针);billing = 扣费失败进程内计数,见 quota.ts
    if (method === 'GET' && (rawPath === '' || rawPath === '/healthz' || route === 'healthz')) {
        writeResponse(res, {
            statusCode: 200,
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({ ok: true, billing: getBillingStats() }),
        });
        return true;
    }

    try {
        if (method === 'POST' && route === 'completions') {
            const body = await readBody(req);
            const resp = await handleChatCompletions(body, req.headers, context, req, res);
            if (resp.stream) {
                // 真流式:handler 已直接写 res,这里只负责兜底收尾
                return true;
            }
            writeResponse(res, resp);
            return true;
        }
        if (method === 'GET' && route === 'models') {
            writeResponse(res, await handleListModels(context));
            return true;
        }
        writeResponse(res, err(404, ErrorCodes.NOT_FOUND, `Unknown route: ${method} ${rawPath}`));
        return true;
    } catch (e) {
        logger.error(context, `llm-proxy uncaught: ${(e as Error).message}`);
        if (!res.headersSent) {
            writeResponse(res, err(500, ErrorCodes.INTERNAL, 'Internal error'));
        } else {
            res.destroy();
        }
        return true;
    }
}

function writeResponse(res, resp) {
    res.writeHead(resp.statusCode, resp.headers);
    res.end(resp.body ?? '');
}

function readBody(req) {
    return new Promise((resolve, reject) => {
        const chunks: any[] = [];
        let size = 0;
        req.on('data', (c) => {
            size += c.length;
            chunks.push(c);
        });
        req.on('end', () => resolve(Buffer.concat(chunks).toString('utf8')));
        req.on('error', reject);
    });
}

/**
 * GET /v1/models — 公开目录(无鉴权,目录不涉密)
 *
 * 失败兜底:目录未配置(env 既无 LLM_MODELS_CONFIG 也无 LLM_DEFAULT_MODEL)
 * → 503 + MODEL_CATALOG_NOT_CONFIGURED,让 app 端走「未托管」降级而非空目录。
 */
async function handleListModels(context) {
    const catalog = await getCatalog();
    if (!catalog) {
        logger.error(context, 'model catalog not configured', {
            modelsConfigSet: !!process.env.LLM_MODELS_CONFIG,
            defaultModelSet: !!process.env.LLM_DEFAULT_MODEL,
        });
        return err(503, 'MODEL_CATALOG_NOT_CONFIGURED', 'Model catalog not configured');
    }
    logger.info(context, 'model catalog served', {
        models: catalog.models.length,
        baseline: catalog.baseline_id,
    });
    return ok(catalogToResponse(catalog));
}

/**
 * 按请求体估算 token 数(预检门闸用,宁严勿松):
 *   输入 = messages 字符数 / LLM_EST_CHARS_PER_TOKEN(默认 2,中文 ≈2 字符/token;
 *          英文会高估 → 门闸更严,可接受)。content 为 parts 数组时取 text 段,
 *          非文本块按 4 字符兜底。
 *   输出 = max_tokens(正数才认)否则 LLM_EST_COMPLETION_TOKENS(默认 4096)。
 * 真实扣费仍按上游 usage 实算;这里只决定「余额是否够得起本次最坏情况」。
 */
function estimateRequestTokens(body) {
    const envChars = Number(process.env.LLM_EST_CHARS_PER_TOKEN);
    const charsPerToken = Number.isFinite(envChars) && envChars > 0 ? envChars : 2;
    let chars = 0;
    const messages = Array.isArray(body?.messages) ? body.messages : [];
    for (const m of messages) {
        const c = m?.content;
        if (typeof c === 'string') {
            chars += c.length;
        } else if (Array.isArray(c)) {
            for (const part of c) {
                chars += typeof part?.text === 'string' ? part.text.length : 4;
            }
        }
    }
    const maxTokens = Number(body?.max_tokens);
    const envCompletion = Number(process.env.LLM_EST_COMPLETION_TOKENS);
    const completionCap = Number.isFinite(maxTokens) && maxTokens > 0
        ? maxTokens
        : (Number.isFinite(envCompletion) && envCompletion > 0 ? envCompletion : 4096);
    return Math.ceil(chars / charsPerToken) + completionCap;
}

/**
 * 扣费失败(余额不足)后的白嫖兜底:钳零残余余额。
 * 背景:预检只挡「余额 < 估算成本」,估算漏网 / 并发竞争时响应已送达、
 * 扣费落空且余额不动 → 同一设备可无限重试。钳零后下一次请求立刻 402。
 */
async function clampAfterFreeRide(androidId, cost, context) {
    try {
        const clamped = await clampQuotaToZero(androidId, cost, context);
        logger.warn(context, 'free ride detected: residual balance clamped to zero', {
            android: androidId.slice(0, 8),
            cost,
            clamped_rows: Array.isArray(clamped?.data) ? clamped.data.length : 0,
            clamp_error: clamped?.error ? (clamped.error.code || 'unknown') : null,
        });
    } catch (e) {
        logger.error(context, `clamp balance failed: ${(e as Error).message}`, {
            android: androidId.slice(0, 8),
        });
    }
}

// ============================================================
// POST /v1/chat/completions
// ============================================================
async function handleChatCompletions(rawBody, headers, context, req, res) {
    // 1. 鉴权
    let claims;
    try {
        claims = await verifyDeviceJwt(headers, context);
    } catch (e) {
        return err(401, (e as Error).code || ErrorCodes.JWT_INVALID, 'Invalid JWT');
    }
    const androidId = claims.sub;

    // 2. 配额预检
    const device = await getQuota(androidId, context);
    if (!device) {
        return err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found');
    }
    if (device.status === 'banned') {
        return err(403, ErrorCodes.DEVICE_BANNED, 'Device banned');
    }
    if (device.quota_balance < 1) {
        return err(402, ErrorCodes.QUOTA_EXHAUSTED, 'Quota exhausted');
    }

    // 3. 读环境变量
    const llmBaseUrl = process.env.LLM_BASE_URL;
    const llmApiKey = process.env.LLM_API_KEY;
    if (!llmBaseUrl || !llmApiKey) {
        logger.error(context, 'LLM env not configured', {
            baseUrlSet: !!llmBaseUrl,
            keySet: !!llmApiKey,
        });
        return err(503, ErrorCodes.LLM_API_KEY_NOT_CONFIGURED, 'LLM not configured');
    }

    // 4. 解析请求体,转发
    const body = parseBody(rawBody);
    const isStream = body.stream === true;
    // ⚠️ 不要把客户的 baseUrl / apiKey 字段传到上游
    const upstreamBody = sanitizeRequestBody(body);

    // 5. 解析 model + 算倍率:严格白名单(避免恶意/旧客户端乱发 model 偷便宜)
    const catalog = await getCatalog();
    let resolved: ReturnType<typeof resolveModel> = null;
    let modelRatio = 1;
    if (catalog) {
        resolved = resolveModel(upstreamBody.model || null, catalog);
        if (!resolved && upstreamBody.model) {
            logger.warn(context, 'rejected unknown model', {
                android: androidId.slice(0, 8),
                model: upstreamBody.model,
            });
            return err(400, 'MODEL_NOT_ALLOWED',
                `Model "${upstreamBody.model}" is not in the catalog`);
        }
        upstreamBody.model = resolved!.id;
        modelRatio = resolved!.ratio;
    } else if (!upstreamBody.model && process.env.LLM_DEFAULT_MODEL) {
        upstreamBody.model = process.env.LLM_DEFAULT_MODEL;
    }

    logger.info(context, 'llm request', {
        android: androidId.slice(0, 8),
        model: upstreamBody.model,
        model_ratio: modelRatio,
        stream: isStream,
    });

    // 2.5 预检升级:估算本次请求的最坏成本,余额必须覆盖得起再转发。
    // 旧逻辑只查 balance >= 1:余额 1 的设备每次真实对话都付不起,
    // 响应送达后扣费失败只记日志、余额永不变动 → 无限白嫖
    // (2026-12-09 生产确认:/healthz 累计 595 次 INSUFFICIENT_BALANCE 即此类请求)。
    const estTokens = estimateRequestTokens(upstreamBody);
    const estCost = calcCost(estTokens, modelRatio);
    if (device.quota_balance < estCost) {
        logger.info(context, 'llm request rejected by quota precheck', {
            android: androidId.slice(0, 8),
            balance: device.quota_balance,
            est_tokens: estTokens,
            est_cost: estCost,
            ratio: modelRatio,
        });
        return err(402, ErrorCodes.QUOTA_EXHAUSTED, 'Quota exhausted');
    }

    const abort = new AbortController();
    // 客户端提前断开 → 中止上游,别再为没人看的内容烧 token
    res.on('close', () => {
        if (!res.writableEnded) abort.abort();
    });

    let upstream;
    try {
        upstream = await fetch(`${llmBaseUrl.replace(/\/+$/, '')}/chat/completions`, {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                'Authorization': `Bearer ${llmApiKey}`,
            },
            body: JSON.stringify(upstreamBody),
            signal: abort.signal,
        });
    } catch (e) {
        logger.error(context, `LLM upstream fetch failed: ${(e as Error).message}`);
        // DNS/超时等网络原因对定位网关故障很关键,随响应体带给客户端反馈
        return err(502, ErrorCodes.LLM_UPSTREAM_ERROR, `Upstream fetch failed: ${(e as Error).message}`);
    }

    if (!upstream.ok) {
        const errText = await upstream.text().catch(() => '');
        // ⚠️ 不 echo errText 全文(可能含敏感信息),只截前 200 字符进日志
        logger.error(context, `LLM upstream status=${upstream.status}`, {
            preview: errText.slice(0, 200),
        });
        // 摘要随响应体返回:客户端反馈(feedback_llm_logs)会携带这条 message,
        // 排查上游 400 不再依赖服务端日志(2026-10-05 #15 反馈排查教训)。
        return err(upstream.status, ErrorCodes.LLM_UPSTREAM_ERROR,
            `Upstream returned ${upstream.status}${summarizeUpstreamError(errText)}`);
    }

    // 6. 非流式:读 JSON → 扣减
    if (!isStream) {
        const data = await upstream.json();
        const tokens = data.usage?.total_tokens ?? 0;
        const cost = calcCost(tokens, modelRatio);
        const quotaResult = await consumeQuota(androidId, cost, 'llm_call', {
            tokens_used: tokens,
            model: data.model,
            model_ratio: modelRatio,
        }, context);
        if (!quotaResult.ok) {
            logger.warn(context, `quota consume failed after LLM ok: ${quotaResult.reason}`, {
                android: androidId.slice(0, 8),
            });
            if (quotaResult.reason === 'INSUFFICIENT_BALANCE') {
                await clampAfterFreeRide(androidId, cost, context);
            }
        } else if (quotaResult.ledger_error) {
            // 余额已扣但台账没写上:对用户是成功,缺口靠 healthz 计数 + 对账发现
            logger.warn(context, `quota ledger insert failed (balance charged, ledger missing): ${quotaResult.ledger_error}`, {
                android: androidId.slice(0, 8),
            });
        }
        logger.info(context, 'llm response', {
            android: androidId.slice(0, 8),
            tokens,
            ratio: modelRatio,
            cost,
        });
        return ok(data);
    }

    // 7. 流式:真流式 pipe + 边收边累计,流结束(或中止)后按 usage 扣费
    return streamWithBilling(upstream, res, { androidId, modelRatio, requestedModel: upstreamBody.model }, context);
}

/**
 * 真流式转发:上游 body → 客户端 res,同时累计完整 SSE 文本;
 * 流正常结束 → 解析末尾 usage 扣费;客户端中途断开 → 上游已 abort,
 * 用已累计文本兜底扣费(无 usage 按保底,与云函数版语义一致)。
 */
function streamWithBilling(upstream, res, { androidId, modelRatio, requestedModel }, context) {
    const chunks: any[] = [];
    let charged = false;

    const chargeFromSse = async (reason) => {
        if (charged) return;
        charged = true;
        const sseText = Buffer.concat(chunks).toString('utf8');
        const lastUsage = parseLastUsageFromSse(sseText);
        try {
            if (lastUsage) {
                const tokens = lastUsage.total_tokens ?? 0;
                const cost = calcCost(tokens, modelRatio);
                const quotaResult = await consumeQuota(androidId, cost, 'llm_call', {
                    tokens_used: tokens,
                    model: lastUsage.model,
                    model_ratio: modelRatio,
                }, context);
                if (!quotaResult.ok) {
                    logger.warn(context, `quota consume failed after stream LLM: ${quotaResult.reason}`, {
                        android: androidId.slice(0, 8),
                    });
                    if (quotaResult.reason === 'INSUFFICIENT_BALANCE') {
                        await clampAfterFreeRide(androidId, cost, context);
                    }
                } else if (quotaResult.ledger_error) {
                    logger.warn(context, `quota ledger insert failed (balance charged, ledger missing): ${quotaResult.ledger_error}`, {
                        android: androidId.slice(0, 8),
                    });
                }
                logger.info(context, 'llm stream response', {
                    android: androidId.slice(0, 8),
                    tokens,
                    ratio: modelRatio,
                    cost,
                    reason,
                });
            } else {
                // 上游没返回 usage(不规范 / 中途中止),扣 1 额度保底(应用模型倍率)
                const flatCost = Math.max(1, Math.ceil(modelRatio));
                logger.warn(context, 'stream response missing usage, charging flat quota', {
                    android: androidId.slice(0, 8),
                    model_ratio: modelRatio,
                    reason,
                });
                const flatResult = await consumeQuota(androidId, flatCost, 'llm_call', {
                    tokens_used: null,
                    model: requestedModel,
                    model_ratio: modelRatio,
                }, context);
                if (!flatResult.ok) {
                    logger.warn(context, `flat quota consume failed: ${flatResult.reason}`, {
                        android: androidId.slice(0, 8),
                    });
                    if (flatResult.reason === 'INSUFFICIENT_BALANCE') {
                        await clampAfterFreeRide(androidId, flatCost, context);
                    }
                } else if (flatResult.ledger_error) {
                    logger.warn(context, `quota ledger insert failed (balance charged, ledger missing): ${flatResult.ledger_error}`, {
                        android: androidId.slice(0, 8),
                    });
                }
            }
        } catch (e) {
            // 扣费链路异常不能影响已转发的响应,只记日志兜底对账
            logger.error(context, `stream billing error: ${(e as Error).message}`, {
                android: androidId.slice(0, 8),
                reason,
            });
        }
    };

    const passThrough = new PassThrough();
    // undici fetch 的 body 是 Web ReadableStream,转 Node 流才能 .on()/.pipe()
    const upstreamStream = Readable.fromWeb(upstream.body);
    upstreamStream.on('data', (c) => chunks.push(c));

    res.writeHead(200, sseHeaders());
    upstreamStream.pipe(passThrough).pipe(res);

    upstreamStream.on('end', () => chargeFromSse('upstream_end'));
    upstreamStream.on('error', (e) => {
        logger.error(context, `upstream stream error: ${(e as Error).message}`);
        chargeFromSse('upstream_error');
        if (!res.writableEnded) passThrough.destroy(e);
    });
    res.on('close', () => chargeFromSse('client_closed'));

    // stream 形态:handleRequest 里识别后跳过 writeResponse(头已写、流已接)
    return { statusCode: 200, headers: sseHeaders(), stream: passThrough };
}

/**
 * 上游错误体摘要(单行、≤200 字符,带 ': ' 前缀;空体返回空串)。
 * 优先取 OpenAI/new-api 包装格式的 error.message;非 JSON 退化为原文截断。
 * 去掉换行/制表符防止日志与客户端反馈里的注入。
 */
function summarizeUpstreamError(errText) {
    if (!errText) return '';
    let detail = errText;
    try {
        const j = JSON.parse(errText);
        detail = j?.error?.message || j?.message || errText;
    } catch { /* 非 JSON 错误体,用原文截断 */ }
    const oneLine = String(detail).replace(/[\r\n\t]+/g, ' ').trim().slice(0, 200);
    return oneLine ? `: ${oneLine}` : '';
}

/**
 * 清洗请求体:移除可能来自客户端的敏感字段(baseUrl/apiKey 等)
 * 保留 OpenAI 标准字段
 */
function sanitizeRequestBody(body) {
    const {
        model,
        messages,
        temperature,
        top_p,
        n,
        stream,
        stop,
        max_tokens,
        presence_penalty,
        frequency_penalty,
        user,
        tools,
        tool_choice,
        response_format,
        seed,
    } = body;

    const cleaned: Record<string, any> = {};
    if (model !== undefined) cleaned.model = model;
    if (messages !== undefined) cleaned.messages = messages;
    if (temperature !== undefined) cleaned.temperature = temperature;
    if (top_p !== undefined) cleaned.top_p = top_p;
    if (n !== undefined) cleaned.n = n;
    if (stream !== undefined) cleaned.stream = stream;
    if (stop !== undefined) cleaned.stop = stop;
    if (max_tokens !== undefined) cleaned.max_tokens = max_tokens;
    if (presence_penalty !== undefined) cleaned.presence_penalty = presence_penalty;
    if (frequency_penalty !== undefined) cleaned.frequency_penalty = frequency_penalty;
    if (user !== undefined) cleaned.user = user;
    if (tools !== undefined) cleaned.tools = tools;
    if (tool_choice !== undefined) cleaned.tool_choice = tool_choice;
    if (response_format !== undefined) cleaned.response_format = response_format;
    if (seed !== undefined) cleaned.seed = seed;

    return cleaned;
}

export {
    handleRequest,
    //  admin-console 写入后同进程失效本实例缓存;跨实例走 TTL(30s)收敛
    invalidateCatalogCache,
    //  单测 / 特殊场景使用,默认无需调用
    __setDeps,
    getCatalog,
};
