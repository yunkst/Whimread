/**
 * RFC 6238 TOTP(HMAC-SHA1,30s 步长,默认 6 位)
 * 手写而非 otplib 的理由见计划 §0.3:可用 RFC 官方向量测试,±1 窗口可精确验证。
 * SHA-1 是主流验证器 App(Google/Microsoft Authenticator)的兼容基线。
 */

'use strict';

export {};
const crypto = require('crypto');
const { base32Encode, base32Decode } = require('./base32');

const STEP_SEC = 30;
const DEFAULT_DIGITS = 6;
const DRIFT_WINDOWS = 1;

function generateSecret() {
    return base32Encode(crypto.randomBytes(20));
}

/** HOTP(RFC 4226):HMAC-SHA1 动态截断 */
function hotp(secretBuf, counter, digits) {
    const msg = Buffer.alloc(8);
    msg.writeBigUInt64BE(BigInt(counter));
    const h = crypto.createHmac('sha1', secretBuf).update(msg).digest();
    const off = h[h.length - 1] & 0x0f;
    const bin = ((h[off] & 0x7f) << 24) | (h[off + 1] << 16) | (h[off + 2] << 8) | h[off + 3];
    return String(bin % 10 ** digits).padStart(digits, '0');
}

/** 指定时刻的 TOTP 码(timeMs 毫秒;digits 参数仅供测试) */
function totpAt(secret, timeMs, digits = DEFAULT_DIGITS) {
    return hotp(base32Decode(secret), Math.floor(timeMs / 1000 / STEP_SEC), digits);
}

/** 校验:±1 窗口容错,常数时间比较 */
function verifyTotp(secret, code, nowMs = Date.now(), drift = DRIFT_WINDOWS) {
    const c = String(code || '').replace(/\s+/g, '');
    if (!/^\d{6}$/.test(c)) return false;
    const counter = Math.floor(nowMs / 1000 / STEP_SEC);
    let key;
    try { key = base32Decode(secret); } catch { return false; }
    for (let i = -drift; i <= drift; i++) {
        const expected = Buffer.from(hotp(key, counter + i, DEFAULT_DIGITS));
        if (crypto.timingSafeEqual(expected, Buffer.from(c))) return true;
    }
    return false;
}

/** 规格 §5.1:otpauth 绑定链接(qrcode 由前端渲染) */
function otpauthUrl(secret, username) {
    const label = encodeURIComponent(`Whimread:${username}`);
    return `otpauth://totp/${label}?secret=${secret}&issuer=Whimread&algorithm=SHA1&digits=6&period=30`;
}

export { generateSecret, totpAt, verifyTotp, otpauthUrl, STEP_SEC, DEFAULT_DIGITS };
