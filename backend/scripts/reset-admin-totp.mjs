#!/usr/bin/env node
/**
 * reset-admin-totp.mjs — TOTP 双因子全丢的应急恢复(规格 §10 runbook ①)
 *
 * 动作:清空 totp_secret/totp_enabled/totp_failed_attempts、清备用码、
 *       session_version+1 作废全部 access JWT、写一条 system 审计。
 * 登录将回到「密码 → 重新绑定 TOTP」的三段式流程。
 *
 * 用法: node scripts/reset-admin-totp.mjs <username>
 */

import crypto from 'node:crypto';

const username = process.argv[2];
if (!username) {
    console.error('用法: node scripts/reset-admin-totp.mjs <username>');
    process.exit(1);
}

const sql = `BEGIN;
UPDATE admins SET totp_secret = NULL, totp_enabled = FALSE, totp_failed_attempts = 0,
    failed_attempts = 0, locked_until = NULL, session_version = session_version + 1
WHERE username = '${username.replace(/'/g, "''")}';
DELETE FROM admin_backup_codes WHERE admin_username = '${username.replace(/'/g, "''")}';
INSERT INTO admin_audit_logs (admin_username, action, target_type, target_id, detail)
VALUES ('system', 'system_reset_totp', 'self', '${username.replace(/'/g, "''")}', '{"via":"reset-admin-totp.mjs"}');
COMMIT;`;

console.log('-- 在对应环境 CloudBase 控制台 SQL 编辑器执行:\n');
console.log(sql);
console.log('\n-- 之后用「用户名 + 密码」登录,前端会引导重新绑定 TOTP。');
console.log(`-- 校验指纹: ${crypto.createHash('sha256').update(username).digest('hex').slice(0, 16)}`);
