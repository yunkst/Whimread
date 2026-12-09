/**
 * GitHub Star 校验 + 兑换防线(规格 §6.2)
 * - GET /users/{login}/starred 分页扫描,命中 repoFullName 即已 star
 *   (2026-09 修正:旧 /repos/{repo}/stars/{user} 子路径端点并不存在,恒 404,
 *    导致所有兑换被误判 NOT_STARRED;/repos/{repo}/stargazers 列表现要求认证。
 *    users/{login}/starred 匿名可读,返回用户 star 的公开仓库现名——仓库改名后
 *    按现名匹配,故 GITHUB_STAR_REPO 必须配置改名后的仓库全名)
 * - 带 GITHUB_TOKEN 提升速率限额;失败一律「不发放」,宁可让用户重试
 * - 匹配大小写不敏感;默认仅扫首页(per_page=100):GitHub 普通用户 star 数
 *   集中在 0-100 区间,首页命中覆盖绝大多数;>100 star 的用户可显式传
 *   maxPages 拉多页(每多一页 = 多一次 GitHub 匿名调用,撞限流风险随之上升)
 * - rateLimitAllow:实例内 LRU 兜底限流(device_id,60s),防刷 GitHub API
 */

const GITHUB_API = 'https://api.github.com';
const REDEEM_WINDOW_MS = 60_000;

/** GitHub 用户名规则:字母数字开头,可含单个连字符,≤39 位 */
function isValidGithubLogin(login) {
    return /^[a-zA-Z0-9](?:[a-zA-Z0-9]|-(?=[a-zA-Z0-9])){0,38}$/.test(String(login || ''));
}

async function checkStarred(repoFullName: string, login: string, { token, timeoutMs = 8000, maxPages = 1 }: { token?: string; timeoutMs?: number; maxPages?: number } = {}) {
    if (!repoFullName) return { ok: false, retryable: false, error: 'GITHUB_STAR_REPO not configured' };
    if (!isValidGithubLogin(login)) return { ok: true, starred: false };
    const target = String(repoFullName).trim().toLowerCase();
    const headers: any = {
        'User-Agent': 'whimread-device-auth',
        Accept: 'application/vnd.github+json',
    };
    if (token) headers.Authorization = `Bearer ${token}`;
    for (let page = 1; page <= maxPages; page++) {
        const ctrl = new AbortController();
        const timer = setTimeout(() => ctrl.abort(), timeoutMs);
        let res: Response;
        try {
            res = await fetch(`${GITHUB_API}/users/${encodeURIComponent(login)}/starred?per_page=100&page=${page}`,
                { headers, signal: ctrl.signal });
        } catch (e) {
            return { ok: false, retryable: true, error: (e as Error).message };
        } finally {
            clearTimeout(timer);
        }
        if (res.status === 404) return { ok: true, starred: false };   // 用户不存在
        if (res.status === 429 || res.status >= 500) return { ok: false, retryable: true, status: res.status };
        if (res.status === 403) return { ok: false, retryable: true, status: res.status };  // 可能是 secondary rate limit
        if (res.status !== 200) return { ok: false, retryable: false, status: res.status };
        const list = await res.json().catch(() => null);
        if (!Array.isArray(list)) return { ok: false, retryable: false, error: 'unexpected starred payload' };
        const hit = list.some((r: any) => r && typeof r.full_name === 'string'
            && r.full_name.toLowerCase() === target);
        if (hit) return { ok: true, starred: true };
        if (list.length < 100) return { ok: true, starred: false };   // 最后一页仍无
    }
    return { ok: true, starred: false };
}

// ---- GitHub 校验全局预算(实例内滑动窗口) ----
// 保护 GITHUB_TOKEN 的 API 配额:checkStarred 每次真实调用都消耗配额,
// 多设备合谋可在单设备限流(60s 防抖)之外把配额打满。默认每小时 30 次,
// 用环境变量 STAR_CHECK_HOURLY_LIMIT 调整。
// ⚠️ 实例内计数:多实例(MaxNum>1)部署下总预算 = 单实例上限 × 实例数;
//    需要精确全局限额时再上 DB/Redis 计数器。
const _starCheckTimes: number[] = [];

function starCheckBudgetAllow(now = Date.now()): boolean {
    const limit = parseInt(process.env.STAR_CHECK_HOURLY_LIMIT || '30', 10) || 30;
    while (_starCheckTimes.length > 0 && now - _starCheckTimes[0] >= 3_600_000) {
        _starCheckTimes.shift();
    }
    if (_starCheckTimes.length >= limit) return false;
    _starCheckTimes.push(now);
    return true;
}

function _resetStarCheckBudget(): void {
    _starCheckTimes.length = 0;
}

const _hits = new Map();   // key → last ts(实例内)
function rateLimitAllow(key, now = Date.now()) {
    if (_hits.size > 10_000) {
        for (const [k, t] of _hits) if (now - t > REDEEM_WINDOW_MS) _hits.delete(k);
    }
    const last = _hits.get(key) || 0;
    if (now - last < REDEEM_WINDOW_MS) return false;
    _hits.set(key, now);
    return true;
}

export { checkStarred, isValidGithubLogin, rateLimitAllow, starCheckBudgetAllow, _resetStarCheckBudget, GITHUB_API, REDEEM_WINDOW_MS };
