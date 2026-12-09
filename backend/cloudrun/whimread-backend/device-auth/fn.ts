export {};

/**
 * Whimread device-auth 容器版业务逻辑(自云函数版迁移)
 *
 * 路由(后缀匹配,网关剥不剥 /api/v1/devices 前缀都兼容):
 *   POST /api/v1/devices/challenge   申请一次性 challenge nonce(落库 device_challenges,
 *                                    120s TTL、单次有效,register 时原子领用)
 *   POST /api/v1/devices/register    提交 attestation,获取 JWT
 *   GET  /api/v1/devices/me          查询当前设备额度
 *   POST /api/v1/devices/star/redeem GitHub Star 兑换额度
 *
 * 迁移说明(2026-09 云托管改造):
 *   - DB 访问统一走 common/db.js(rdb/rest 数据面 / PG 直连双模式),
 *     原云函数版的 3 处 db.raw 改写为 builder 操作:
 *     ① challenge 领用:UPDATE...WHERE expires_at > NOW() → gt(expires_at, 客户端当前时刻)
 *     ② redeem 幂等查询:metadata->>'github_login' → jsonText 过滤
 *     ③ redeem 加钱:SQL 内 COALESCE 算术 → 读改写(并发由审计行部分唯一索引门闸兜底,
 *        语义与原"审计先行门闸"一致)
 *   - exports.main(event, context) 签名保持不变,index.js 的 HTTP shim 直接桥接,
 *     原云函数单测可继续复用。
 */

const crypto = require('crypto');
const { ok, err, handleCors, parseBody, ErrorCodes } = require('../common/errors');
const { getDb } = require('../common/db');
const { signDeviceJwt, verifyDeviceJwt } = require('../common/jwt');
const { REGISTER_BONUS } = require('../common/quota');
const logger = require('../common/logger');
const { verifyAttestation, enforcementDecision } = require('./lib/attestation');
const { checkStarred, isValidGithubLogin, rateLimitAllow, starCheckBudgetAllow } = require('./lib/github');
const { check: rateLimitCheck, extractIp } = require('./lib/rate-limit');

const CHALLENGE_TTL_SEC = 120;
// challenge nonce 仅接受服务端下发的 UUID 形态;其他输入直接按无效处理
const NONCE_UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// android_id 仅接受 16 位十六进制(Settings.Secure.ANDROID_ID 形态)。
// 强制格式校验的目的:
//   1) 拒绝垃圾输入,减少 devices 表污染;
//   2) 把客户端导向 SSAID 通道,标识空间熵与稳定性可预期(2^64,按 APP 签名+用户隔离);
//   3) 与下游限流/审计/去重逻辑的 key 形态对齐。
// 不在此兼容 Build.ID 之类历史格式——preview.6 之前的老设备在 JWT 过期或重装
// 时需升级 APP 才能继续使用(由 APP 内更新流程引导)。
const ANDROID_ID_RE = /^[0-9a-f]{16}$/i;

/**
 * challenge 一次性语义(强约束在 DB,内存 Map 多实例下不可靠):
 *   - challenge:nonce 先 INSERT device_challenges(expires_at = NOW() + 120s)再返回
 *   - register:UPDATE ... WHERE used_at IS NULL AND expires_at > 客户端当前时刻
 *     原子领用;命中行数 0 = 不存在/已过期/已被消费 → 401 CHALLENGE_INVALID
 *   - 领用即消费:register 后续步骤失败也不回收(一次性语义优先)
 */
async function claimChallenge(db, nonce) {
    if (typeof nonce !== 'string' || !NONCE_UUID_RE.test(nonce)) {
        return { claimed: false };
    }
    // 写语句命中判定用 affectedRows(数据面 PATCH representation 返回命中行)
    const { raw, error } = await db.from('device_challenges')
        .update({ used_at: new Date().toISOString() })
        .eq('nonce', nonce)
        .is('used_at', null)
        .gt('expires_at', new Date().toISOString());
    if (error) return { error };
    return { claimed: ((raw && raw.affectedRows) ?? 0) > 0 };
}

/**
 * attestation 执行模式(env ATTESTATION_ENFORCE,缺省 mark):
 *   off     灰度观察——真实验证照跑、结果记日志并落库,但不影响新设备额度
 *   mark    注册放行;untrusted 新设备发 0 额度,devices 行记 attestation_trusted=false
 *   enforce untrusted 直接 403,不建设备行
 * mode × trusted 的具体决策见 lib/attestation.js 的 enforcementDecision
 */
function getAttestationEnforceMode(context) {
    const raw = String(process.env.ATTESTATION_ENFORCE || 'mark').trim().toLowerCase();
    if (raw === 'off' || raw === 'mark' || raw === 'enforce') return raw;
    logger.warn(context, `invalid ATTESTATION_ENFORCE=${raw}, fallback to mark`);
    return 'mark';
}

/** 数据面 PG 数值列已是原生 number,此处仅兜底 SQL 直连路径的字符串形态 */
function toNum(v) {
    return v == null ? null : Number(v);
}

/** PG boolean 列的字符串形态归一("true"/"false" 均为 truthy,必须显式转换) */
function toBool(v) {
    return v === true || v === 'true';
}

export const main = async (event, context) => {
    const corsResp = handleCors(event);
    if (corsResp) return corsResp;

    const method = event.httpMethod || 'GET';
    const rawPath = (event.path || '').split('?')[0].replace(/\/+$/, '');
    const route = rawPath.split('/').pop() || '';

    try {
        if (method === 'POST' && route === 'challenge') {
            return await handleChallenge(event, context);
        }
        if (method === 'POST' && route === 'register') {
            return await handleRegister(event, context);
        }
        if (method === 'GET' && route === 'me') {
            return await handleMe(event, context);
        }
        if (method === 'POST' && route === 'redeem') {
            return await handleRedeem(event, context);
        }
        return err(404, ErrorCodes.NOT_FOUND, `Unknown route: ${method} ${rawPath}`);
    } catch (e) {
        logger.error(context, `device-auth uncaught: ${(e as Error).message}`, { code: (e as Error).code });
        return err(500, ErrorCodes.INTERNAL, 'Internal error');
    }
};

/**
 * POST /api/v1/devices/challenge
 * 生成一次性 nonce:先落库 device_challenges(120s TTL)再下发;
 * 落库失败 → 500(绝不发未登记的 nonce,否则该 nonce 无法通过 register 领用)
 */
async function handleChallenge(event, context) {
    // 反刷量:per-IP 严格 + global 兜底(实例内滑动窗口)
    const limited = rateLimitCheck('challenge', extractIp(event));
    if (!limited.allowed) {
        logger.warn(context, 'challenge rate limited', { reason: limited.reason });
        return err(429, 'RATE_LIMITED', '请求过于频繁,请稍后再试', { retry_after_ms: limited.retryAfterMs });
    }
    const nonce = crypto.randomUUID();
    const db = getDb(context);
    const expiresAt = new Date(Date.now() + CHALLENGE_TTL_SEC * 1000).toISOString();
    const { error: insertErr } = await db.from('device_challenges').insert({
        nonce,
        expires_at: expiresAt,
    });
    if (insertErr) {
        logger.error(context, `challenge insert failed: ${insertErr.message}`);
        return err(500, ErrorCodes.INTERNAL, 'Failed to issue challenge');
    }
    logger.info(context, 'challenge issued', { nonce_preview: nonce.slice(0, 8) });
    return ok({ nonce, expires_in: CHALLENGE_TTL_SEC });
}

async function handleRegister(event, context) {
    const body = parseBody(event);
    const { android_id, platform, app_version, challenge, certificate_chain_pem } = body;

    if (!android_id || typeof android_id !== 'string' || android_id.length > 64) {
        return err(400, ErrorCodes.BAD_REQUEST, 'android_id required (max 64 chars)');
    }
    if (!ANDROID_ID_RE.test(android_id)) {
        return err(400, 'INVALID_ANDROID_ID',
            'android_id 格式不正确(需为 16 位十六进制 SSAID,请升级 APP 后重试)');
    }
    // 反刷量:per-IP 严格 + global 兜底(实例内滑动窗口);
    // 置于输入校验之后,垃圾请求不打消耗额度的限流名额
    const limited = rateLimitCheck('register', extractIp(event));
    if (!limited.allowed) {
        logger.warn(context, 'register rate limited', { reason: limited.reason });
        return err(429, 'RATE_LIMITED', '请求过于频繁,请稍后再试', { retry_after_ms: limited.retryAfterMs });
    }
    if (platform !== 'android') {
        return err(400, ErrorCodes.BAD_REQUEST, 'platform must be "android"');
    }
    if (!challenge || typeof challenge !== 'string') {
        return err(400, ErrorCodes.BAD_REQUEST, 'challenge required');
    }
    if (!Array.isArray(certificate_chain_pem) || certificate_chain_pem.length === 0) {
        return err(400, ErrorCodes.ATTESTATION_FAILED, 'certificate_chain_pem required');
    }

    const db = getDb(context);

    // 一次性 challenge 原子领用:先于 attestation 验证与任何 devices/quota 写入;
    // 无效 / 已过期 / 已被消费 → 401(领用即消费,后续失败不回收)
    const claim = await claimChallenge(db, challenge);
    if (claim.error) {
        logger.error(context, `challenge claim failed: ${claim.error.message}`);
        return err(500, ErrorCodes.INTERNAL, 'Failed to verify challenge');
    }
    if (!claim.claimed) {
        logger.warn(context, 'challenge claim rejected', {
            nonce_preview: String(challenge).slice(0, 8),
        });
        return err(401, 'CHALLENGE_INVALID', 'challenge 无效或已过期');
    }

    const att = verifyAttestation(certificate_chain_pem, challenge);
    const attestationVerified = att.trusted;
    // 日志只记判定结果与 reason,不打印证书内容
    logger.info(context, 'attestation result', {
        trusted: att.trusted,
        reason: att.reason,
        security_level: att.securityLevel,
    });

    const mode = getAttestationEnforceMode(context);
    const decision = enforcementDecision(attestationVerified, mode);
    if (!decision.allowRegister) {
        return err(403, ErrorCodes.ATTESTATION_FAILED, att.reason || 'Attestation failed');
    }

    // 查设备是否已存在
    const { data: existing, error: selectErr } = await db.from('devices')
        .select('android_id, quota_balance, status')
        .eq('android_id', android_id)
        .single();

    if (selectErr && selectErr.code !== 'NOT_FOUND') {
        logger.error(context, `select device failed: ${selectErr.message}`);
        return err(500, ErrorCodes.INTERNAL, 'DB select failed');
    }

    let isNewDevice = false;
    let quotaBalance = 0;

    if (existing) {
        if (existing.status === 'banned') {
            return err(403, ErrorCodes.DEVICE_BANNED, 'Device banned');
        }
        quotaBalance = toNum(existing.quota_balance) || 0;
        logger.info(context, 'device re-register', { android_id_preview: android_id.slice(0, 8) });
    } else {
        isNewDevice = true;
        // 额度发放由 enforcementDecision 决策:off 一律发;mark 仅 trusted 发;
        // enforce 走到这里必然 trusted(untrusted 已 403)
        const grantBonus = decision.grantBonus;
        const bonus = grantBonus ? REGISTER_BONUS : 0;
        const { error: insertErr } = await db.from('devices').insert({
            android_id,
            attestation_cert: att.leafCert,
            attestation_trusted: attestationVerified,
            quota_balance: bonus,
        });
        if (insertErr) {
            logger.error(context, `insert device failed: ${insertErr.message}`);
            return err(500, ErrorCodes.INTERNAL, 'Failed to register device');
        }
        if (grantBonus) {
            await db.from('quota_changes').insert({
                android_id,
                change_amount: REGISTER_BONUS,
                reason: 'register_bonus',
                balance_after: REGISTER_BONUS,
            });
        }
        quotaBalance = bonus;
        logger.info(context, 'device registered', {
            android_id_preview: android_id.slice(0, 8),
            bonus,
            enforce_mode: mode,
        });
    }

    await db.from('devices')
        .update({ last_seen_at: new Date().toISOString(), attestation_trusted: attestationVerified })
        .eq('android_id', android_id);

    const { token, expires_at } = await signDeviceJwt(android_id, context);

    return ok({
        device_id: android_id,
        token,
        expires_at: expires_at.toISOString(),
        attestation_verified: attestationVerified,
        quota_balance: quotaBalance,
        is_new_device: isNewDevice,
    });
}

async function handleMe(event, context) {
    let claims;
    try {
        claims = await verifyDeviceJwt(event.headers, context);
    } catch (e) {
        return err(401, (e as Error).code || ErrorCodes.JWT_INVALID, 'Invalid JWT');
    }

    const db = getDb(context);
    const { data, error } = await db.from('devices')
        .select('android_id, quota_balance, status, attestation_trusted')
        .eq('android_id', claims.sub)
        .single();

    if (error) {
        if (error.code === 'NOT_FOUND' || !data) {
            return err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found');
        }
        // 与其他 handler 一致:详情只进日志,响应给固定文案(不 echo error.message)
        logger.error(context, `me query failed: ${error.message}`);
        return err(500, ErrorCodes.INTERNAL, 'Internal error');
    }
    return ok({
        device_id: data.android_id,
        quota_balance: toNum(data.quota_balance) || 0,
        status: data.status,
        attestation_verified: toBool(data.attestation_trusted),
    });
}

/**
 * POST /api/v1/devices/star/redeem(设备 JWT)
 * 错误码与客户端 mapRedeemDioError 一一对应,勿改名。
 */
const STAR_REDEEM_AMOUNT = parseInt(process.env.STAR_REDEEM_AMOUNT || '1000', 10);

async function handleRedeem(event, context) {
    let claims;
    try {
        claims = await verifyDeviceJwt(event.headers, context);
    } catch (e) {
        return err(401, (e as Error).code || ErrorCodes.JWT_INVALID, 'Invalid JWT');
    }

    const body = parseBody(event);
    const login = String(body.github_login || '').trim();
    if (!isValidGithubLogin(login)) {
        return err(400, 'INVALID_GITHUB_LOGIN', 'GitHub 用户名格式不正确');
    }
    if (!rateLimitAllow(claims.sub)) {
        return err(429, 'STAR_REDEEM_RATE_LIMITED', '兑换请求过于频繁');
    }

    const db = getDb(context);
    const { data: device, error: devErr } = await db.from('devices')
        .select('quota_balance, status')
        .eq('android_id', claims.sub).single();
    if (devErr || !device) return err(404, ErrorCodes.DEVICE_NOT_FOUND, 'Device not found');
    if (device.status === 'banned') return err(403, ErrorCodes.DEVICE_BANNED, 'Device banned');

    // 幂等:同一 GitHub 账号全库仅可兑一次(并发窗口由迁移里的
    // uq_quota_changes_star_login 部分唯一索引兜底)
    const { data: prev } = await db.from('quota_changes')
        .select('id')
        .eq('reason', 'star_redeem')
        .jsonText('metadata', 'github_login', login)
        .limit(1);
    if (prev && prev.length > 0) {
        return err(409, 'ALREADY_REDEEMED', '该 GitHub 账号已兑换过');
    }

    // 全局校验预算:保护 GitHub API 配额(默认 30 次/小时,STAR_CHECK_HOURLY_LIMIT 可调);
    // 放在幂等预检之后——已兑换用户的 409 不消耗预算
    if (!starCheckBudgetAllow()) {
        return err(429, 'STAR_CHECK_RATE_LIMITED', '当前时段兑换校验次数已满,请稍后再试');
    }

    // GitHub 校验:失败/未 star 一律不发放(§9 降级路径)
    const gh = await checkStarred(process.env.GITHUB_STAR_REPO, login, { token: process.env.GITHUB_TOKEN });
    if (!gh.ok) {
        logger.error(context, 'github check failed', { status: gh.status, error: gh.error });
        return err(503, 'GITHUB_CHECK_FAILED', 'GitHub 校验暂不可用,请稍后重试');
    }
    if (!gh.starred) {
        return err(400, 'NOT_STARRED', '未检测到 Star');
    }

    // 发额度(审计先行门闸,替代旧"先加余额后写审计"):
    //   1. 先 INSERT 审计行——部分唯一索引 uq_quota_changes_star_login 在此
    //      形成并发门闸,同账号第二次 INSERT 失败 → 409,且余额未被触碰;
    //   2. 再读改写加钱(原 SQL 内 COALESCE 算术改为 JS 计算;审计门闸保证
    //      同账号仅一次发放,读改写竞态不构成多发的口子);
    //   3. 回读余额回填审计行 balance_after(失败仅记日志,不影响发放)。
    //   代价:UPDATE 失败需补偿删除审计行,否则该 github_login 被永久锁死。
    const amount = STAR_REDEEM_AMOUNT;
    const { error: auditErr } = await db.from('quota_changes').insert({
        android_id: claims.sub,
        change_amount: amount,
        reason: 'star_redeem',
        balance_after: null,
        // jsonb 列直接传对象(rdb/rest 原生解析);传 JSON.stringify 字符串会被
        // 双编码成 JSON 字符串值,导致 metadata->>'github_login' 恒 null,
        // 幂等预检与 uq_quota_changes_star_login 门闸索引双双失效(2026-09-13 真库联调发现)
        metadata: { github_login: login },
    });
    if (auditErr) {
        // ⚠️ db.js Builder 对错误是返回 {error} 而非 throw,必须判返回值
        logger.error(context, 'redeem audit insert failed', { message: auditErr.message });
        if (String(auditErr.message || '').includes('duplicate key')) {
            return err(409, 'ALREADY_REDEEMED', '该 GitHub 账号已兑换过');
        }
        return err(500, ErrorCodes.INTERNAL, 'Failed to record redeem');
    }

    const creditAmount = Number(device.quota_balance) || 0;
    const newBalance = creditAmount + amount;
    const { raw: updRaw, error: updErr } = await db.from('devices')
        .update({ quota_balance: newBalance, updated_at: new Date().toISOString() })
        .eq('android_id', claims.sub)
        .neq('status', 'banned');
    const credited = !updErr && ((updRaw && updRaw.affectedRows) ?? 0) > 0;
    if (!credited) {
        // 补偿:删掉审计门闸行,让该 github_login 可重试;删除也失败则留下
        // 孤儿审计行(发放未发生但门闸在),记 error 供人工对账
        logger.error(context, `redeem credit failed, compensating audit row: ${updErr && updErr.message || '0 rows'}`);
        await db.from('quota_changes')
            .delete()
            .eq('android_id', claims.sub)
            .eq('reason', 'star_redeem')
            .eq('change_amount', amount)
            .is('balance_after', null);
        return err(500, ErrorCodes.INTERNAL, 'Failed to grant quota');
    }

    // 回填审计行 balance_after(行已在上方写出,直接回填,不再回读)
    await db.from('quota_changes')
        .update({ balance_after: newBalance })
        .eq('android_id', claims.sub)
        .eq('reason', 'star_redeem')
        .eq('change_amount', amount)
        .is('balance_after', null);

    logger.info(context, 'star redeemed', { github_login: login, amount });
    return ok({ granted: amount, quota_balance: newBalance, github_login: login, message: '兑换成功' });
}

// ============================================================
// Fastify 原生路由表(模块自声明,admin-console 范式)
//
// 业务逻辑只有 main() 一份(测试覆盖);路由显式罗列给 Fastify。
// 新增路由:先加 main 分支,再在 ROUTES 补一行。
// ============================================================
const ROUTES: Array<{ method: string[]; url: string }> = [
    { method: ['POST'], url: '/challenge' },
    { method: ['POST'], url: '/register' },
    { method: ['GET'], url: '/me' },
    { method: ['POST'], url: '/star/redeem' },   // 真实端点 /api/v1/devices/star/redeem(两级子路径,route 取尾段)
];

/** 注册本模块全部路由;prefix 由调用方给出(如 /api/v1/devices) */
export function registerRoutes(app: any, prefix: string): void {
    for (const r of ROUTES) {
        app.route({
            method: [...r.method, 'OPTIONS'] as any,
            url: prefix + r.url,
            handler: async (req: any, reply: any) => {
                const { readRawBody, buildEvent, writeResult } = require('../common/event-shim');
                const bodyBuf = await readRawBody(req);
                const result = await main(buildEvent(req, bodyBuf), {});
                writeResult(reply, result);
            },
        });
    }
}
