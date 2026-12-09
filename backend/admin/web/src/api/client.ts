/**
 * 管理 API fetch 封装(规格 §6.1/§8)
 * - Bearer 注入;401 → 用 refresh token 静默续期一次并重放;仍失败 → 清会话回登录页
 * - 错误统一抛 ApiError(code 为后端错误码;后端 AuthError 缺省 message=code,此时用 ERROR_TEXT 中文兜底,真实明细原样保留)
 * 路径都相对 VITE_API_BASE:生产由 deploy-admin.sh 注入 /admin/api;本地 dev 必须显式设
 * VITE_API_BASE=https://<dev 网关域名>/admin/api(完整 URL 同样可用,fetch 原生支持)
 */

const BASE: string = (import.meta as { env?: Record<string, string> }).env?.VITE_API_BASE || '';

const K_AT = 'whimread_admin_at';
const K_RT = 'whimread_admin_rt';

export function getAccessToken(): string | null { return localStorage.getItem(K_AT); }
export function getRefreshToken(): string | null { return localStorage.getItem(K_RT); }
export function setTokens(at: string, rt: string) { localStorage.setItem(K_AT, at); localStorage.setItem(K_RT, rt); }
export function clearTokens() { localStorage.removeItem(K_AT); localStorage.removeItem(K_RT); }

const ERROR_TEXT: Record<string, string> = {
  NO_BEARER: '请先登录',
  LOGIN_FAILED: '用户名或密码错误',
  TOTP_INVALID: '验证码错误',
  TOTP_REQUIRED: '请先完成 TOTP 绑定',
  JWT_INVALID: '登录已失效,请重新登录',
  JWT_EXPIRED: '登录已过期,请重新登录',
  ACCOUNT_DISABLED: '账号已停用',
  ACCOUNT_LOCKED: '尝试次数过多,账号已临时锁定(15 分钟)',
  CONCURRENT_MODIFY: '数据已被修改,请刷新后重试',
  VALIDATION_FAILED: '提交内容未通过校验',
  SESSION_EXPIRED: '会话已过期,请重新登录',
};

export class ApiError extends Error {
  constructor(readonly code: string, message: string, readonly status: number) {
    super(message);
  }
}

let refreshing: Promise<boolean> | null = null;

async function doRefresh(): Promise<boolean> {
  const rt = getRefreshToken();
  if (!rt) return false;
  try {
    const res = await fetch(`${BASE}/auth/refresh`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ refresh_token: rt }),
    });
    if (!res.ok) { clearTokens(); return false; }
    const data = await res.json();
    setTokens(data.access_token, data.refresh_token);
    return true;
  } catch {
    return false;
  }
}

async function raw(path: string, init: RequestInit): Promise<Response> {
  const at = getAccessToken();
  return fetch(`${BASE}${path}`, {
    ...init,
    headers: {
      'Content-Type': 'application/json',
      ...(at ? { Authorization: `Bearer ${at}` } : {}),
      ...(init.headers || {}),
    },
  });
}

export async function api<T = unknown>(path: string, init: RequestInit = {}): Promise<T> {
  let res = await raw(path, init);
  if (res.status === 401 && getRefreshToken() && !path.startsWith('/auth/')) {
    refreshing = refreshing || doRefresh();
    const ok = await refreshing;
    refreshing = null;
    if (ok) {
      res = await raw(path, init);
    } else {
      window.location.hash = '#/login';
      throw new ApiError('SESSION_EXPIRED', ERROR_TEXT.SESSION_EXPIRED, 401);
    }
  }
  const body = await res.json().catch(() => ({}));
  if (!res.ok) {
    const code = String((body as { code?: string }).code || `HTTP_${res.status}`);
    const msg = String((body as { message?: string }).message || '');
    // message 存在且 ≠ code 才是后端真实明细(如 VALIDATION_FAILED 的校验原因);
    // AuthError 缺省 message===code,直接透出会令中文映射失效 → 优先 ERROR_TEXT
    const text = msg && msg !== code ? msg : (ERROR_TEXT[code] || msg || `请求失败(${res.status})`);
    throw new ApiError(code, text, res.status);
  }
  return body as T;
}
