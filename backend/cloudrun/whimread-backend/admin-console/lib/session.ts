/**
 * 会话令牌(规格 §5.2)
 * - access JWT:HS256 + ADMIN_JWT_SECRET,payload {sub, kind:'admin', ver:session_version},2h
 *   与设备 JWT(RS256/DEVICE_JWT_*、kind:'device')完全隔离:不同算法 + 不同密钥 + kind 区分
 * - login/change token:不透明化的短签名 JWT(5min,purpose 区分)——修正规格 §5.2 的
 *   「内存 Map」:多实例间不共享内存,三段式跨请求会丢 token(计划 §0.2)
 * - refresh token:32B 随机串,sha256 入库,轮换与复用检测的 DB 逻辑在 lib/auth.js
 */

'use strict';

export {};
const crypto = require('crypto');
const jwt = require('jsonwebtoken');

const ACCESS_TTL_SEC = 2 * 3600;
const LOGIN_TTL_SEC = 5 * 60;
const REFRESH_TTL_SEC = 7 * 24 * 3600;

function requireSecret() {
    const s = process.env.ADMIN_JWT_SECRET;
    if (!s) {
        const e = new Error('ADMIN_JWT_SECRET not configured');
        (e as Error).code = 'SERVER_NO_SECRET';
        throw e;
    }
    return s;
}

function jwtError(e) {
    const err = new Error(e.name === 'TokenExpiredError' ? 'JWT_EXPIRED' : 'JWT_INVALID');
    err.code = err.message;
    return err;
}

function signAccessToken(username, sessionVersion) {
    return jwt.sign({ sub: username, kind: 'admin', ver: sessionVersion },
        requireSecret(), { algorithm: 'HS256', expiresIn: ACCESS_TTL_SEC, jwtid: crypto.randomUUID() });
}

function verifyAccessToken(token) {
    let claims;
    try {
        claims = jwt.verify(token, requireSecret(), { algorithms: ['HS256'] });
    } catch (e) { throw jwtError(e); }
    if (claims.kind !== 'admin') {
        const e = new Error('JWT_INVALID'); (e as Error).code = 'JWT_INVALID'; throw e;
    }
    return claims;
}

function signLoginToken(username, purpose) {   // purpose: 'change_password' | 'totp' | 'totp_setup'
    return jwt.sign({ sub: username, kind: 'admin-login', purpose },
        requireSecret(), { algorithm: 'HS256', expiresIn: LOGIN_TTL_SEC, jwtid: crypto.randomUUID() });
}

function verifyLoginToken(token, expectedPurpose) {
    let claims;
    try {
        claims = jwt.verify(token, requireSecret(), { algorithms: ['HS256'] });
    } catch (e) { throw jwtError(e); }
    if (claims.kind !== 'admin-login' || claims.purpose !== expectedPurpose) {
        const e = new Error('JWT_INVALID'); (e as Error).code = 'JWT_INVALID'; throw e;
    }
    return claims;
}

function newRefreshToken() {
    const raw = crypto.randomBytes(32).toString('base64url');
    return { raw, hash: hashToken(raw) };
}

function hashToken(raw) {
    return crypto.createHash('sha256').update(String(raw), 'utf8').digest('hex');
}

export { signAccessToken, verifyAccessToken, signLoginToken, verifyLoginToken,
                   newRefreshToken, hashToken,
                   ACCESS_TTL_SEC, LOGIN_TTL_SEC, REFRESH_TTL_SEC };
