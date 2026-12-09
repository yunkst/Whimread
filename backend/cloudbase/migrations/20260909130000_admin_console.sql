-- 20260909130000_admin_console.sql
--
-- 管理后台(admin-console)四张表 + quota_changes reason 约束放宽
-- 规格:docs/specs/2026-09-09-admin-console-design.md §4
--   - admins:单行,seed-admin.mjs 插入;scrypt 口令哈希,TOTP 双因素
--   - admin_backup_codes:明文只在 totp/setup 响应出现一次,库存 scrypt hash
--   - admin_refresh_tokens:sha256 入库,family_id 轮换 + 复用检测撤全家
--   - admin_audit_logs:管理操作审计(规格 §6.1 约束:不落口令/TOTP 码)

CREATE TABLE IF NOT EXISTS admins (
    username             VARCHAR(50) PRIMARY KEY,
    pass_hash            TEXT NOT NULL,               -- scrypt$N$r$p$salthex$hashhex(N=2^15,r=8,p=1)
    totp_secret          TEXT,                        -- base32,绑定后非空
    totp_enabled         BOOLEAN NOT NULL DEFAULT FALSE,
    must_change_password BOOLEAN NOT NULL DEFAULT TRUE,
    session_version      INTEGER NOT NULL DEFAULT 0,  -- +1 即作废全部 access JWT
    failed_attempts      INTEGER NOT NULL DEFAULT 0,  -- 密码错误计数
    totp_failed_attempts INTEGER NOT NULL DEFAULT 0,  -- TOTP 错误计数(独立)
    locked_until         TIMESTAMPTZ,
    disabled             BOOLEAN NOT NULL DEFAULT FALSE,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_login_at        TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS admin_backup_codes (
    id             BIGSERIAL PRIMARY KEY,
    admin_username VARCHAR(50) NOT NULL REFERENCES admins(username) ON DELETE CASCADE,
    code_hash      TEXT NOT NULL,
    used_at        TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS idx_admin_backup_codes_admin
    ON admin_backup_codes(admin_username) WHERE used_at IS NULL;

CREATE TABLE IF NOT EXISTS admin_refresh_tokens (
    id             BIGSERIAL PRIMARY KEY,
    admin_username VARCHAR(50) NOT NULL REFERENCES admins(username) ON DELETE CASCADE,
    token_hash     TEXT NOT NULL UNIQUE,
    family_id      UUID NOT NULL,
    expires_at     TIMESTAMPTZ NOT NULL,
    revoked_at     TIMESTAMPTZ,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_admin_refresh_family ON admin_refresh_tokens(family_id);

CREATE TABLE IF NOT EXISTS admin_audit_logs (
    id             BIGSERIAL PRIMARY KEY,
    admin_username VARCHAR(50) NOT NULL,
    action         VARCHAR(50) NOT NULL,   -- login/login_failed/lockout/quota_grant/quota_reset/
                                           -- device_ban/device_unban/revoke_tokens/totp_setup/
                                           -- change_password/system_reset_totp
    target_type    VARCHAR(30),            -- device / feedback / self / system
    target_id      TEXT,
    detail         JSONB,
    ip             VARCHAR(64),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_admin_audit_created ON admin_audit_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_audit_action  ON admin_audit_logs(action, created_at DESC);

-- Star 兑换并发防重:同一 github_login 全库仅一条 star_redeem 流水
-- (redeem 幂等检查是先查后插,并发窗口靠此索引兜底,插入冲突 → ALREADY_REDEEMED)
CREATE UNIQUE INDEX IF NOT EXISTS uq_quota_changes_star_login
    ON quota_changes ((metadata->>'github_login')) WHERE reason = 'star_redeem';

-- quota_changes 补 'star_redeem'(Star 兑换此前无审计记录)
-- ⚠️ 实际约束名以 dev 环境 \d quota_changes 为准,不同则改下面两行
ALTER TABLE quota_changes DROP CONSTRAINT quota_changes_reason_check;
ALTER TABLE quota_changes ADD CONSTRAINT quota_changes_reason_check
    CHECK (reason IN ('register_bonus','llm_call','manual_grant',
                      'manual_reset','admin_revoke','star_redeem'));

COMMENT ON TABLE admins IS '管理后台账号(单管理员,seed-admin.mjs 插入)';
COMMENT ON TABLE admin_audit_logs IS '管理操作审计;detail 存 before/after、note、github_login 等';

-- down migration(回滚用)
-- ALTER TABLE quota_changes DROP CONSTRAINT quota_changes_reason_check;
-- ALTER TABLE quota_changes ADD CONSTRAINT quota_changes_reason_check
--     CHECK (reason IN ('register_bonus','llm_call','manual_grant','manual_reset','admin_revoke'));
-- DROP TABLE IF EXISTS admin_audit_logs;
-- DROP TABLE IF EXISTS admin_refresh_tokens;
-- DROP TABLE IF EXISTS admin_backup_codes;
-- DROP TABLE IF EXISTS admins;
