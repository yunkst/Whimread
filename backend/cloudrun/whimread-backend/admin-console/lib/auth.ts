/**
 * 登录状态机(规格 §5.3 三段式)+ 会话管理
 * deps = { db, repo, password, totp, session } —— repo 可注入 FakeRepo 供测试
 */

'use strict';

export {};
const crypto = require('crypto');
const passwordModule = require('./password');

// 登录计时侧信道防护:用户不存在时短路跳过 scrypt(~100ms 差异)可探测账号存在性。
// 模块加载时预生成一次哑 hash,未命中时对它做一次等价 verifyPassword 再丢弃结果,
// 拉齐「无此用户」与「密码错」的响应时间,且避免每次 hashPassword 的双向抖动。
const DUMMY_HASH = passwordModule.hashPassword('dummy-password-timing');

class AuthError extends Error {
    override status: number;
    override code: string;
    constructor(status: number, code: string, message?: string) {
        super(message || code);
        this.status = status;
        this.code = code;
    }
}

const LOCK_POLICY = { maxPasswordAttempts: 5, maxTotpAttempts: 5, lockMinutes: 15 };

function lockedNow(admin) {
    return !!(admin?.locked_until && new Date(admin.locked_until) > new Date());
}

async function attemptLogin(deps, { username, password, ip }) {
    username = String(username || '').trim();
    const admin = await deps.repo.getAdmin(deps.db, username);
    const audit = (action: string, detail?: unknown) => deps.repo.insertAudit(deps.db, {
        adminUsername: username || '?', action, targetType: 'self', targetId: username, detail, ip,
    }).catch(() => { /* 登录审计尽力而为 */ });

    if (admin?.disabled) {
        await audit('login_failed', { reason: 'ACCOUNT_DISABLED' });
        throw new AuthError(401, 'ACCOUNT_DISABLED');
    }
    if (lockedNow(admin)) throw new AuthError(401, 'ACCOUNT_LOCKED');

    const pwOk = !!admin && deps.password.verifyPassword(String(password || ''), admin.pass_hash);
    if (!pwOk) {
        if (admin) {
            const { attempts } = await deps.repo.recordPasswordFailure(deps.db, username);
            if (attempts >= LOCK_POLICY.maxPasswordAttempts) {
                await deps.repo.lockAdmin(deps.db, username,
                    new Date(Date.now() + LOCK_POLICY.lockMinutes * 60_000));
                await audit('lockout', { reason: 'password' });
            }
        } else {
            // 用户不存在:哑验证拉齐计时,再走统一 LOGIN_FAILED
            deps.password.verifyPassword(String(password || ''), DUMMY_HASH);
        }
        await audit('login_failed', { reason: 'password' });
        throw new AuthError(401, 'LOGIN_FAILED');   // 统一文案,不区分「无此用户/密码错」
    }

    await deps.repo.clearAuthFailures(deps.db, username);
    await audit('login');
    if (admin.must_change_password) {
        return { next: 'change_password', change_token: deps.session.signLoginToken(username, 'change_password') };
    }
    if (!admin.totp_enabled) {
        return { next: 'totp_setup', login_token: deps.session.signLoginToken(username, 'totp_setup') };
    }
    return { next: 'totp', login_token: deps.session.signLoginToken(username, 'totp') };
}

async function changePassword(deps, { changeToken, newPassword, ip }) {
    const claims = deps.session.verifyLoginToken(changeToken, 'change_password');
    const policy = deps.password.validatePasswordPolicy(String(newPassword || ''));
    if (policy) throw new AuthError(400, 'VALIDATION_FAILED', `新密码不合规:${policy}`);
    await deps.repo.updateAdminPassword(deps.db, claims.sub, deps.password.hashPassword(newPassword));
    await deps.repo.insertAudit(deps.db, { adminUsername: claims.sub, action: 'change_password', targetType: 'self', targetId: claims.sub, ip });
    const admin = await deps.repo.getAdmin(deps.db, claims.sub);
    if (!admin.totp_enabled) {
        return { next: 'totp_setup', login_token: deps.session.signLoginToken(claims.sub, 'totp_setup') };
    }
    return { next: 'totp', login_token: deps.session.signLoginToken(claims.sub, 'totp') };
}

async function totpSetup(deps, { loginToken }) {
    const claims = deps.session.verifyLoginToken(loginToken, 'totp_setup');
    const secret = deps.totp.generateSecret();
    const codes = deps.password.generateBackupCodes(10);
    await deps.repo.setTotpSecret(deps.db, claims.sub, secret);
    await deps.repo.replaceBackupCodes(deps.db, claims.sub, codes.map((c) => deps.password.hashBackupCode(c)));
    await deps.repo.insertAudit(deps.db, { adminUsername: claims.sub, action: 'totp_setup', targetType: 'self', targetId: claims.sub });
    return { secret_base32: secret, otpauth_url: deps.totp.otpauthUrl(secret, claims.sub), backup_codes: codes };
}

/** 失败计数 + 超限锁定(密码/TOTP 各自独立) */
async function recordAuthFailureAndMaybeLock(deps, admin, kind, ip) {
    const { attempts } = kind === 'totp'
        ? await deps.repo.recordTotpFailure(deps.db, admin.username)
        : await deps.repo.recordPasswordFailure(deps.db, admin.username);
    const max = kind === 'totp' ? LOCK_POLICY.maxTotpAttempts : LOCK_POLICY.maxPasswordAttempts;
    if (attempts >= max) {
        await deps.repo.lockAdmin(deps.db, admin.username, new Date(Date.now() + LOCK_POLICY.lockMinutes * 60_000));
        await deps.repo.insertAudit(deps.db, { adminUsername: admin.username, action: 'lockout', targetType: 'self', targetId: admin.username, detail: { reason: kind }, ip });
    }
}

async function totpVerifySetup(deps, { loginToken, code, ip }) {
    const claims = deps.session.verifyLoginToken(loginToken, 'totp_setup');
    const admin = await deps.repo.getAdmin(deps.db, claims.sub);
    if (!admin?.totp_secret) throw new AuthError(400, 'TOTP_REQUIRED', '请先调用 totp/setup');
    if (lockedNow(admin)) throw new AuthError(401, 'ACCOUNT_LOCKED');
    if (!deps.totp.verifyTotp(admin.totp_secret, code)) {
        await recordAuthFailureAndMaybeLock(deps, admin, 'totp', ip);
        throw new AuthError(401, 'TOTP_INVALID');
    }
    await deps.repo.enableTotp(deps.db, claims.sub);
    await deps.repo.clearAuthFailures(deps.db, claims.sub);
    return await issueSession(deps, claims.sub);
}

async function totpLogin(deps, { loginToken, code, ip }) {
    const claims = deps.session.verifyLoginToken(loginToken, 'totp');
    const admin = await deps.repo.getAdmin(deps.db, claims.sub);
    if (!admin || admin.disabled) throw new AuthError(401, 'ACCOUNT_DISABLED');
    if (lockedNow(admin)) throw new AuthError(401, 'ACCOUNT_LOCKED');

    const c = String(code || '').replace(/\s+/g, '');
    if (/^\d{8}$/.test(c)) {
        // 备用码(8 位):逐条 scrypt 校验,命中即消费
        const rows = await deps.repo.listUnusedBackupCodes(deps.db, claims.sub);
        for (const row of rows) {
            if (deps.password.verifyBackupCode(c, row.code_hash)) {
                const consumed = await deps.repo.consumeBackupCode(deps.db, row.id);
                if (consumed) {
                    await deps.repo.clearAuthFailures(deps.db, claims.sub);
                    await deps.repo.insertAudit(deps.db, { adminUsername: claims.sub, action: 'login', targetType: 'self', targetId: claims.sub, detail: { via: 'backup_code' }, ip });
                    return await issueSession(deps, claims.sub);
                }
            }
        }
        // 备用码未命中同样计入 TOTP 失败计数:否则持有正确密码者可无限试 8 位码
        // (每次至多 10 次 scrypt 校验,存在 CPU 放大)且永不触发锁定
        await recordAuthFailureAndMaybeLock(deps, admin, 'totp', ip);
        throw new AuthError(401, 'TOTP_INVALID');
    }
    if (!admin.totp_secret || !deps.totp.verifyTotp(admin.totp_secret, c)) {
        await recordAuthFailureAndMaybeLock(deps, admin, 'totp', ip);
        throw new AuthError(401, 'TOTP_INVALID');
    }
    await deps.repo.clearAuthFailures(deps.db, claims.sub);
    return await issueSession(deps, claims.sub);
}

async function issueSession(deps, username) {
    const admin = await deps.repo.getAdmin(deps.db, username);
    if (!admin) throw new AuthError(401, 'ACCOUNT_DISABLED');
    const { raw, hash } = deps.session.newRefreshToken();
    await deps.repo.insertRefreshToken(deps.db, {
        username, hash, familyId: crypto.randomUUID(),
        expiresAt: new Date(Date.now() + deps.session.REFRESH_TTL_SEC * 1000),
    });
    return {
        access_token: deps.session.signAccessToken(username, admin.session_version),
        expires_in: deps.session.ACCESS_TTL_SEC,
        refresh_token: raw,
    };
}

async function refresh(deps, { refreshToken, ip }) {
    const hash = deps.session.hashToken(String(refreshToken || ''));
    const row = await deps.repo.getRefreshTokenByHash(deps.db, hash);
    if (!row) throw new AuthError(401, 'JWT_INVALID', 'refresh token 无效');
    if (row.revoked_at) {
        // 复用检测(规格 §5.2):旧 token 二次使用 → 撤销整个 family
        await deps.repo.revokeRefreshFamily(deps.db, row.family_id);
        await deps.repo.insertAudit(deps.db, { adminUsername: row.admin_username, action: 'revoke_tokens', targetType: 'self', targetId: row.admin_username, detail: { reason: 'refresh_reuse', family_id: row.family_id }, ip });
        throw new AuthError(401, 'JWT_INVALID', '检测到 refresh token 重放,会话已全部失效');
    }
    if (new Date(row.expires_at) < new Date()) throw new AuthError(401, 'JWT_EXPIRED');
    const admin = await deps.repo.getAdmin(deps.db, row.admin_username);
    if (!admin || admin.disabled) throw new AuthError(401, 'ACCOUNT_DISABLED');
    await deps.repo.revokeRefreshTokenById(deps.db, row.id);
    // 同 family 续签
    const { raw, hash: newHash } = deps.session.newRefreshToken();
    await deps.repo.insertRefreshToken(deps.db, {
        username: row.admin_username, hash: newHash, familyId: row.family_id,
        expiresAt: new Date(Date.now() + deps.session.REFRESH_TTL_SEC * 1000),
    });
    return {
        access_token: deps.session.signAccessToken(row.admin_username, admin.session_version),
        expires_in: deps.session.ACCESS_TTL_SEC,
        refresh_token: raw,
    };
}

async function logout(deps, { refreshToken, ip }) {
    const row = await deps.repo.getRefreshTokenByHash(deps.db, deps.session.hashToken(String(refreshToken || '')));
    if (row) {
        await deps.repo.revokeRefreshTokenById(deps.db, row.id);
        await deps.repo.insertAudit(deps.db, { adminUsername: row.admin_username, action: 'logout', targetType: 'self', targetId: row.admin_username, ip });
    }
    return { ok: true };
}

/** 业务路由守卫:verify + 回库比对 session_version/disabled(规格 §5.2) */
async function requireAdmin(deps, headers) {
    const header = headers?.authorization || headers?.Authorization || '';
    if (!header.startsWith('Bearer ')) throw new AuthError(401, 'NO_BEARER');
    const claims = deps.session.verifyAccessToken(header.slice(7));
    const admin = await deps.repo.getAdmin(deps.db, claims.sub);
    if (!admin || admin.disabled) throw new AuthError(401, 'ACCOUNT_DISABLED');
    if (Number(admin.session_version) !== Number(claims.ver)) {
        throw new AuthError(401, 'JWT_INVALID', '会话已失效,请重新登录');
    }
    return { username: admin.username };
}

export { AuthError, attemptLogin, changePassword, totpSetup, totpVerifySetup,
                   totpLogin, issueSession, refresh, logout, requireAdmin, LOCK_POLICY };
