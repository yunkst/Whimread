/**
 * 口令哈希与策略(规格 §5.1)
 * 格式:scrypt$N$r$p$salthex$hashhex — 与 scripts/seed-admin.mjs 保持一致
 * scrypt 为 node:crypto 内置,无 native 依赖
 */

'use strict';

export {};
const crypto = require('crypto');
const { COMMON_PASSWORDS } = require('./password-blacklist');

const SCRYPT_N = 1 << 15;   // 32768
const SCRYPT_R = 8;
const SCRYPT_P = 1;
const KEYLEN = 64;
// ⚠️ Node 默认 maxmem=32MB,而 128*N*r 恰好=32MB 会抛 ERR_CRYPTO_INVALID_SCRYPT_PARAMS
//    (任务 2 的 seed-admin.mjs 已实测);必须显式放宽,hash 与 verify 两处都要带
const MAXMEM = 64 * 1024 * 1024;

function hashPassword(password) {
    const salt = crypto.randomBytes(16).toString('hex');
    const hash = crypto.scryptSync(password, salt, KEYLEN,
        { N: SCRYPT_N, r: SCRYPT_R, p: SCRYPT_P, maxmem: MAXMEM }).toString('hex');
    return `scrypt$${SCRYPT_N}$${SCRYPT_R}$${SCRYPT_P}$${salt}$${hash}`;
}

function verifyPassword(password, stored) {
    const parts = String(stored || '').split('$');
    if (parts.length !== 6 || parts[0] !== 'scrypt') return false;
    const [, n, r, p, salt, expected] = parts;
    // 6 段但参数非法时 scryptSync 会 throw(N=NaN / 超出 maxmem 预算 / 奇长 hex →
    // ERR_OUT_OF_RANGE 等)——与「非 6 段 → false」语义一致,统一捕获返回 false
    try {
        const actual = crypto.scryptSync(password, salt, expected.length / 2,
            { N: parseInt(n, 10), r: parseInt(r, 10), p: parseInt(p, 10), maxmem: MAXMEM });
        const expectedBuf = Buffer.from(expected, 'hex');
        return actual.length === expectedBuf.length && crypto.timingSafeEqual(actual, expectedBuf);
    } catch {
        return false;
    }
}

/** 返回 null 表示通过,否则为错误码(TOO_SHORT/TOO_LONG/COMMON/WEAK)
 *  注:COMMON 先于 WEAK 判定 — 命中黑名单的高频口令即使字符类别齐全/不全,
 *  都应上报更精确的 COMMON,而非笼统的 WEAK */
function validatePasswordPolicy(password) {
    if (typeof password !== 'string' || password.length < 12) return 'TOO_SHORT';
    if (password.length > 128) return 'TOO_LONG';
    if (COMMON_PASSWORDS.has(password.toLowerCase())) return 'COMMON';
    if (!/[a-z]/.test(password) || !/[A-Z]/.test(password) || !/[0-9]/.test(password)) return 'WEAK';
    return null;
}

/** 备用恢复码:8 位数字,库存 scrypt hash(规格 §5.1) */
function generateBackupCodes(count = 10) {
    return Array.from({ length: count }, () => String(crypto.randomInt(0, 1e8)).padStart(8, '0'));
}

const hashBackupCode = hashPassword;
const verifyBackupCode = verifyPassword;

export { hashPassword, verifyPassword, validatePasswordPolicy,
                   generateBackupCodes, hashBackupCode, verifyBackupCode,
                   SCRYPT_N, SCRYPT_R, SCRYPT_P, MAXMEM };
