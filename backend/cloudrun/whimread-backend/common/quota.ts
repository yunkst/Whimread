export {};

/**
 * 配额操作:扣减 / 查询 / 充值
 *
 * 核心规则:1 额度 = 1000 tokens(Math.ceil 向上取整,最少扣 1 额度)
 * 写入时机:
 *   - register_bonus:device-auth 注册成功 +100
 *   - llm_call:llm-proxy 按 token 扣减
 *   - manual_grant / manual_reset / admin_revoke:管理员后台
 *
 * 并发安全:[限制] 条件门闸更新(WHERE quota_balance >= cost)防住了负余额
 * 与「0 行未命中被当成功」;但 rdb/rest 模式 UPDATE 与台账 INSERT 两语句
 * 无事务,极端并发下仍有读改写覆盖窗(少记一次),由 billing-reconcile.mjs
 * 对账兜底。PG 直连部署可换 UPDATE..RETURNING CTE 单语句原子化(P2)。
 */

const { getDb } = require('./db');

const REGISTER_BONUS = 1000;      // 注册奖励额度
const TOKENS_PER_QUOTA = 1000;    // 1 额度 = 1000 tokens

// ── 计费失败进程内计数 ──
// consumeQuota 失败只返回 {ok:false},llm-proxy 侧只打 warn 日志即吞掉;
// 2026-10-05 事故中扣费写路径静默失败 9 小时(15:06→00:04 台账零记录),
// 无任何对外可观测信号。这里累计计数,经 /healthz 暴露给外部探活/巡检。
// 进程重启清零(有意:反映"当前实例"的健康度,历史对账走 quota_changes 台账)。
const billingStats = {
    consume_ok: 0,
    consume_failed: 0,
    last_failure_reason: '',
    last_failure_at: '',
};

function noteConsumeFailed(reason: string) {
    billingStats.consume_failed += 1;
    billingStats.last_failure_reason = reason;
    billingStats.last_failure_at = new Date().toISOString();
}

function getBillingStats() {
    return {
        ...billingStats,
        // 派生状态位:外部监控(cron/uptime)只需盯这一个字段
        status: billingStats.consume_failed > 0 ? 'degraded' : 'ok',
    };
}

/**
 * 按 token 数算扣减额度(向上取整,最少 1)。
 *
 * @param {number} totalTokens
 * @param {number} [ratio=1] 模型相对 baseline 的消耗倍率(>0)。
 *   llm-proxy 按 model 目录的 ratio 传入;其它调用方(register bonus / grant)
 *   不关心倍率,默认 1。倍率 < 0 / NaN 当作 1。
 * @returns {number}
 */
function calcCost(totalTokens, ratio = 1) {
    if (!totalTokens || totalTokens < 0) return 0;
    const r = Number.isFinite(ratio) && ratio > 0 ? ratio : 1;
    return Math.max(1, Math.ceil((totalTokens / TOKENS_PER_QUOTA) * r));
}

/**
 * 条件门闸扣减额度(余额不足 / 并发抢先 → 返回 false,不动 DB)
 *
 * @param {string} androidId
 * @param {number} cost 扣减量(正数)
 * @param {string} reason 'llm_call' / 'manual_revoke' 等
 * @param {object} [meta] {tokens_used, model, metadata}
 * @param {object} [context]
 * @returns {Promise<{ok: boolean, balance_after?: number|null, reason?: string}>}
 */
async function consumeQuota(androidId: unknown, cost: number, reason: string, meta: any = {}, context?: any) {
    if (cost <= 0) {
        return { ok: true, balance_after: null, reason: 'NO_COST' };
    }
    const db = getDb(context);

    // 原子扣减:读 current balance → 校验够扣 → UPDATE 写 newBalance → 插 quota_changes。
    // 该路径替代了早期占位写法(只 update {quota_balance: undefined} → SDK 序列化为 NULL,
    // 把用户余额清零)。失败时(如 SDK 暂时不可用)直接抛错让调用方决定是否走降级。
    // 注意必须同时取出 total_consumed:select 漏列会让下方读改写把累计消费
    // 覆写成当次 cost(历史缺陷,rdb/rest 与 SQL 路径行为一致)
    const { data: device, error: readErr } = await db.from('devices')
        .select('quota_balance, total_consumed')
        .eq('android_id', androidId)
        .single();
    if (readErr || !device) {
        noteConsumeFailed(readErr ? 'READ_FAILED' : 'DEVICE_NOT_FOUND');
        return { ok: false, reason: readErr ? 'READ_FAILED' : 'DEVICE_NOT_FOUND' };
    }
    const currentBalance = device.quota_balance;
    if (currentBalance < cost) {
        noteConsumeFailed('INSUFFICIENT_BALANCE');
        return { ok: false, reason: 'INSUFFICIENT_BALANCE', balance_after: currentBalance };
    }
    const newBalance = currentBalance - cost;
    // 条件门闸更新:WHERE 追加 quota_balance >= cost(并发下防扣成负数),
    // .select() 走 return=representation / RETURNING 拿真实命中行数——
    // 旧路径把「UPDATE 未命中 0 行」当成功吞掉(db.ts 对无 RETURNING 写操作
    // 一律返回成功),2026-10-05 事故里扣费写路径静默失败 9 小时与此有关。
    // [限制] rdb/rest 模式 UPDATE 与台账 INSERT 是两条语句,无法合成单事务,
    // 极端并发下仍有读改写覆盖窗(少记一次,对账脚本兜底);PG 直连部署可
    // 后续换 UPDATE..RETURNING CTE 做到单语句原子。
    const guarded = await db.from('devices')
        .update({
            quota_balance: newBalance,
            total_consumed: (device.total_consumed || 0) + cost,
            updated_at: new Date().toISOString(),
        })
        .eq('android_id', androidId)
        .gte('quota_balance', cost)
        .select('quota_balance');
    if (guarded.error) {
        noteConsumeFailed('UPDATE_FAILED');
        return { ok: false, reason: 'UPDATE_FAILED' };
    }
    const affectedRows = Array.isArray(guarded.data) ? guarded.data.length : 0;
    if (affectedRows === 0) {
        // 门闸未命中:写时余额已被并发扣减到不足,按余额不足处理(保守,
        // 宁少记不多扣),计数供巡检识别并发竞争频率
        noteConsumeFailed('INSUFFICIENT_BALANCE_AT_WRITE');
        return { ok: false, reason: 'INSUFFICIENT_BALANCE', balance_after: null };
    }

    const row: any = {
        android_id: androidId,
        change_amount: -cost,
        reason,
        balance_after: newBalance,
        tokens_used: meta.tokens_used ?? null,
        model: meta.model ?? null,
        model_ratio: meta.model_ratio ?? null,
        metadata: meta.metadata ?? null,
    };
    // 台账 INSERT:builder 对写操作失败返回 {error} 而非抛出,必须显式检查。
    // 此时余额已扣、charge 已生效 → 对用户仍是 ok;缺口留给 healthz 计数
    // + billing-reconcile.mjs 对账,绝不因记账问题重试或报错给调用方。
    const ins = await db.from('quota_changes').insert(row);
    if (ins.error) {
        noteConsumeFailed('LEDGER_INSERT_FAILED');
        return { ok: true, balance_after: newBalance, ledger_error: 'LEDGER_INSERT_FAILED' };
    }
    billingStats.consume_ok += 1;
    return { ok: true, balance_after: newBalance };
}

/**
 * 白嫖兜底:LLM 响应已送达但扣费失败(INSUFFICIENT_BALANCE)时,把残余余额清零,
 * 让下一次请求立刻被预检拦截。仅 llm-proxy 响应后路径调用。
 * WHERE quota_balance < cost 把误伤窗口限定到「本来就付不起本次请求」的余额
 * (并发下其他请求刚扣剩的残额也会被清,损失上限为残额,可接受)。
 *
 * @returns builder 结果;data = RETURNING 命中行(0 行 = 并发中余额已被别人动过,不动)
 */
async function clampQuotaToZero(androidId: unknown, cost: number, context?: any) {
    const db = getDb(context);
    return await db.from('devices')
        .update({ quota_balance: 0, updated_at: new Date().toISOString() })
        .eq('android_id', androidId)
        .lt('quota_balance', cost)
        .select('quota_balance');
}

/**
 * 充值 / 加额度(管理员操作)
 */
async function grantQuota(androidId, amount, reason = 'manual_grant', context) {
    const db = getDb(context);
    const { data: device } = await db.from('devices')
        .select('quota_balance')
        .eq('android_id', androidId)
        .single();
    if (!device) return { ok: false, reason: 'DEVICE_NOT_FOUND' };

    const newBalance = device.quota_balance + amount;
    const { error } = await db.from('devices')
        .update({ quota_balance: newBalance, updated_at: new Date().toISOString() })
        .eq('android_id', androidId);
    if (error) return { ok: false, reason: 'UPDATE_FAILED' };

    await db.from('quota_changes').insert({
        android_id: androidId,
        change_amount: amount,
        reason,
        balance_after: newBalance,
    });
    return { ok: true, balance_after: newBalance };
}

/**
 * 查询设备额度
 */
async function getQuota(androidId, context) {
    const db = getDb(context);
    const { data } = await db.from('devices')
        .select('quota_balance, total_consumed, status')
        .eq('android_id', androidId)
        .single();
    return data || null;
}

export { consumeQuota, clampQuotaToZero, grantQuota, getQuota, calcCost, getBillingStats, REGISTER_BONUS, TOKENS_PER_QUOTA };
