/**
 * 滑动窗口双桶限流(per-IP + global,实例内)
 *
 * 用途:challenge / register 反脚本刷量(预览期低成本闸门;真正身份层见 §X)。
 * 限制:CloudBase 函数多实例部署,本地图仅是"尽力";
 *   但结合每次 register 至少一次 DB 写(challenge insert / claim update / devices upsert)
 *   + attestation verify + JWT 签发,仍把攻击成本从 0 抬到 DB 写速率级别。
 *
 * IP 提取顺序:
 *   1) event.headers['x-forwarded-for'] 第一段
 *   2) event.headers['x-real-ip']
 *   3) event.requestContext.sourceIp
 *   4) null
 * 取不到 IP 时,只走全局桶(避免识别失败导致正常用户被全局节流误伤)。
 *
 * 双桶:
 *   per-IP 严格(防单源刷量)
 *   global  兜底(防实例喷洒 / 分散 IP 绕开 per-IP)
 * 不区分路径:调用方传 label,不同标签独立计数。
 *
 * 内存:每个桶最多保留 ≤ limit 条 ts;map size > MAP_CAP 时触发过期清理。
 */

'use strict';

export {};

const DEFAULT_PER_IP_LIMIT = 10;     // 每个 IP 在 WINDOW_MS 内最多 10 次
const DEFAULT_GLOBAL_LIMIT = 300;    // 每个实例在 WINDOW_MS 内最多 300 次
const WINDOW_MS = 60_000;
const MAP_CAP = 10_000;

const _buckets = new Map(); // key → number[] (timestamps within window, ascending)

/**
 * 从事件提取客户端 IP;无来源时返回 null。
 */
function extractIp(event) {
    const h = event && event.headers;
    if (h) {
        // HTTP header 名大小写不敏感;腾讯网关通常下发小写,归一后再查
        const lower = {};
        for (const k of Object.keys(h)) lower[String(k).toLowerCase()] = h[k];
        const xff = lower['x-forwarded-for'];
        if (typeof xff === 'string' && xff) {
            const first = xff.split(',')[0].trim();
            if (first) return first;
        }
        const xri = lower['x-real-ip'];
        if (typeof xri === 'string' && xri) return xri.trim();
    }
    if (event && event.requestContext && event.requestContext.sourceIp) {
        return String(event.requestContext.sourceIp);
    }
    return null;
}

/**
 * 滑动窗口消费一个名额。
 * @returns {boolean} true=放行,false=超限
 */
function _tryConsume(key, since, now, limit) {
    const bucket = _buckets.get(key) || [];
    // GC 当前桶的过期项(就地更新)
    let i = 0;
    while (i < bucket.length && bucket[i] <= since) i++;
    if (i > 0) bucket.splice(0, i);

    // map size 超 cap 时触发全表 GC(摊销)
    if (_buckets.size > MAP_CAP) {
        for (const [k, arr] of _buckets) {
            let j = 0;
            while (j < arr.length && arr[j] <= since) j++;
            if (j === arr.length) {
                _buckets.delete(k);
            } else if (j > 0) {
                arr.splice(0, j);
            }
        }
        // 兜底:仍超 cap 直接清空(退化到无状态,起码不 OOM)
        if (_buckets.size > MAP_CAP) _buckets.clear();
    }

    if (bucket.length >= limit) {
        _buckets.set(key, bucket);
        return false;
    }
    bucket.push(now);
    _buckets.set(key, bucket);
    return true;
}

/**
 * @param {string} label 限流标签,不同标签独立计数
 * @param {string|null} ip 客户端 IP(可空)
 * @param {{now?: number, perIpLimit?: number, globalLimit?: number}} [opts]
 * @returns {{allowed: boolean, retryAfterMs?: number, reason?: 'per_ip'|'global'|'no_ip'}}
 */
function check(label: string, ip: string | null, opts: any = {}) {
    const now = opts.now ?? Date.now();
    const perIpLimit = opts.perIpLimit ?? DEFAULT_PER_IP_LIMIT;
    const globalLimit = opts.globalLimit ?? DEFAULT_GLOBAL_LIMIT;
    const since = now - WINDOW_MS;

    if (ip) {
        if (!_tryConsume(`${label}:ip:${ip}`, since, now, perIpLimit)) {
            return { allowed: false, reason: 'per_ip', retryAfterMs: WINDOW_MS };
        }
    }
    if (!_tryConsume(`${label}:global`, since, now, globalLimit)) {
        return { allowed: false, reason: 'global', retryAfterMs: WINDOW_MS };
    }
    return { allowed: true };
}

// 测试可见 hook
function _size() { return _buckets.size; }
function _reset() { _buckets.clear(); }

export {
    check, extractIp,
    _size, _reset,
    WINDOW_MS,
    DEFAULT_PER_IP_LIMIT, DEFAULT_GLOBAL_LIMIT,
};