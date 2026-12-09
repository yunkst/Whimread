#!/usr/bin/env node
/**
 * seed-admin.mjs — 生成管理员初始账号 SQL(单管理员,规格 §10)
 *
 * 用法: node scripts/seed-admin.mjs <username>
 *
 * 输出:
 *   1. 初始密码(仅打印一次,提示立即保存;首登强制改密)
 *   2. INSERT SQL — 复制到 CloudBase 控制台 SQL 编辑器执行
 *
 * 不落任何明文到文件;--quiet 只打印 SQL(用于 CI 场景,慎用)
 */

import crypto from 'node:crypto';

const argv = process.argv.slice(2);
// flag 只接受末尾位置:若 --quiet 出现在其他位置(含前置)一律按用法错误退出,
// 防止出现"密码被抑制却照常产出 SQL"的无人知晓密码账号
const quiet = argv.length > 0 && argv[argv.length - 1] === '--quiet';
const rest = quiet ? argv.slice(0, -1) : argv;
const username = rest[0];
if (rest.length !== 1 || username.startsWith('--') || !/^[a-zA-Z0-9_-]{3,50}$/.test(username)) {
    console.error('用法: node scripts/seed-admin.mjs <username>(3-50 位字母数字_-)');
    process.exit(1);
}

// scrypt 参数必须与 cloudfunctions/admin-console/lib/password.js 一致
const N = 1 << 15, r = 8, p = 1;

function hashPassword(password) {
    const salt = crypto.randomBytes(16).toString('hex');
    // maxmem 必须显式调高:N=2^15, r=8 需 128*N*r=32MB,恰等于 Node 默认 maxmem 会直接抛错;
    // maxmem 不参与哈希计算,不影响与 lib/password.js 的互操作(其验密需同样设置)
    const hash = crypto.scryptSync(password, salt, 64, { N, r, p, maxmem: 64 * 1024 * 1024 }).toString('hex');
    return `scrypt$${N}$${r}$${p}$${salt}$${hash}`;
}

const password = crypto.randomBytes(18).toString('base64url'); // 24 字符,含大小写数字-_
const passHash = hashPassword(password);

const sql = `INSERT INTO admins (username, pass_hash, must_change_password)
VALUES ('${username}', '${passHash}', TRUE)
ON CONFLICT (username) DO UPDATE
    SET pass_hash = EXCLUDED.pass_hash,
        must_change_password = TRUE,
        totp_enabled = FALSE,
        totp_secret = NULL,
        totp_failed_attempts = 0,
        failed_attempts = 0,
        locked_until = NULL,
        disabled = FALSE,
        session_version = admins.session_version + 1;`;

if (!quiet) {
    console.log('======================================================');
    console.log('初始密码(仅此一次,请立即保存到密码管理器):');
    console.log('  ' + password);
    console.log('======================================================');
}
console.log('\n-- 在 CloudBase 控制台 SQL 编辑器(对应环境)执行:\n');
console.log(sql);
console.log('\n-- 首次登录将强制改密并绑定 TOTP。重跑本脚本即重置该账号。');
