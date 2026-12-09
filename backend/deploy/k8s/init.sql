-- cove schema 初始化（一次性；由业务仓迁移 SQL 合并生成，勿手改）
-- 用法: kubectl exec -i deploy/cove-db -n cove -- psql -U cove -d cove < init.sql
-- 注意: 非幂等，重复执行会报「已存在」——报已存在即初始化完成，属正常

CREATE TABLE devices (
    android_id VARCHAR(64) PRIMARY KEY,
    attestation_cert TEXT,
    quota_balance INTEGER NOT NULL DEFAULT 100,
    total_consumed INTEGER NOT NULL DEFAULT 0,
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    first_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    last_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT devices_status_check CHECK (status IN ('active', 'banned'))
);

CREATE INDEX idx_devices_status ON devices(status);
CREATE INDEX idx_devices_last_seen ON devices(last_seen_at);

CREATE TABLE device_jwts (
    jti VARCHAR(64) PRIMARY KEY,
    android_id VARCHAR(64) NOT NULL REFERENCES devices(android_id) ON DELETE CASCADE,
    issued_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL,
    revoked_at TIMESTAMPTZ,
    CONSTRAINT device_jwts_expiry_check CHECK (expires_at > issued_at)
);

CREATE INDEX idx_device_jwts_android_id ON device_jwts(android_id);

CREATE INDEX idx_device_jwts_active ON device_jwts(expires_at) WHERE revoked_at IS NULL;

CREATE TABLE quota_changes (
    id BIGSERIAL PRIMARY KEY,
    android_id VARCHAR(64) NOT NULL,
    change_amount INTEGER NOT NULL,
    reason VARCHAR(50) NOT NULL,
    balance_after INTEGER NOT NULL,
    tokens_used INTEGER,
    model VARCHAR(100),
    metadata JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT quota_changes_reason_check CHECK (
        reason IN ('register_bonus', 'llm_call', 'manual_grant', 'manual_reset', 'admin_revoke')
    )
);

CREATE INDEX idx_quota_changes_android_id ON quota_changes(android_id);
CREATE INDEX idx_quota_changes_created_at ON quota_changes(created_at);
CREATE INDEX idx_quota_changes_reason ON quota_changes(reason, created_at);

CREATE TABLE app_releases (
    id BIGSERIAL PRIMARY KEY,
    version VARCHAR(20) NOT NULL,
    build INTEGER NOT NULL,
    download_url TEXT NOT NULL,
    release_notes TEXT,
    force_update BOOLEAN NOT NULL DEFAULT FALSE,
    min_supported_version VARCHAR(20),
    published_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    CONSTRAINT app_releases_build_positive CHECK (build > 0)
);

CREATE INDEX idx_app_releases_active ON app_releases(is_active, published_at DESC);

CREATE UNIQUE INDEX idx_app_releases_version_build ON app_releases(version, build);

ALTER TABLE app_releases
    ADD COLUMN IF NOT EXISTS channel VARCHAR(10) NOT NULL DEFAULT 'stable';

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'app_releases_channel_check'
    ) THEN
        ALTER TABLE app_releases
            ADD CONSTRAINT app_releases_channel_check
            CHECK (channel IN ('stable', 'preview'));
    END IF;
END $$;

DROP INDEX IF EXISTS idx_app_releases_active;
CREATE INDEX idx_app_releases_active
    ON app_releases(is_active, channel, published_at DESC)
    WHERE is_active = TRUE;

CREATE TABLE IF NOT EXISTS app_release_files (
    id BIGSERIAL PRIMARY KEY,
    release_id BIGINT NOT NULL REFERENCES app_releases(id) ON DELETE CASCADE,
    abi VARCHAR(20) NOT NULL,                  -- arm64-v8a / armeabi-v7a / x86_64
    filename VARCHAR(255) NOT NULL,
    size_bytes BIGINT NOT NULL CHECK (size_bytes > 0),
    sha256 CHAR(64) NOT NULL,                  -- hex SHA-256
    storage_key TEXT NOT NULL,                 -- CloudBase Storage 内的 object key
    storage_url TEXT NOT NULL,                 -- 公开下载 URL(拼 COS 域名)
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),

    CONSTRAINT app_release_files_abi_unique UNIQUE (release_id, abi)
);

CREATE INDEX IF NOT EXISTS idx_app_release_files_release
    ON app_release_files(release_id);

COMMENT ON COLUMN app_releases.channel IS 'stable | preview,通道隔离,stable 不返回预览版';
COMMENT ON TABLE app_release_files IS '一个 release 行对应的多个 ABI APK 文件,存 CloudBase Storage';

CREATE TABLE IF NOT EXISTS feedback_reports (
    id BIGSERIAL PRIMARY KEY,
    device_id TEXT NOT NULL,                          -- android_id(JWT sub)
    kind VARCHAR(20) NOT NULL DEFAULT 'user_report',  -- user_report | native_crash
    category VARCHAR(20),                             -- bug | feature | usage(UI 分类,可空)
    title VARCHAR(200) NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    steps TEXT,                                       -- 复现步骤(可选)
    contact TEXT,                                     -- 联系方式(可选)
    app_version VARCHAR(40),                          -- x.y.z+build
    platform VARCHAR(20),                             -- android
    device_model TEXT,                                -- 厂商 型号 (Android x, SDK y)
    log_count INTEGER NOT NULL DEFAULT 0,
    status VARCHAR(20) NOT NULL DEFAULT 'open',       -- open | triaged | closed
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_feedback_reports_created_at
    ON feedback_reports(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_feedback_reports_device
    ON feedback_reports(device_id);

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'feedback_reports_kind_check'
    ) THEN
        ALTER TABLE feedback_reports
            ADD CONSTRAINT feedback_reports_kind_check
            CHECK (kind IN ('user_report', 'native_crash'));
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint WHERE conname = 'feedback_reports_status_check'
    ) THEN
        ALTER TABLE feedback_reports
            ADD CONSTRAINT feedback_reports_status_check
            CHECK (status IN ('open', 'triaged', 'closed'));
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS feedback_logs (
    id BIGSERIAL PRIMARY KEY,
    report_id BIGINT REFERENCES feedback_reports(id) ON DELETE CASCADE,
    device_id TEXT NOT NULL,
    seq INTEGER NOT NULL DEFAULT 0,                   -- 报告内顺序(0-based)
    ts TIMESTAMPTZ NOT NULL,
    level VARCHAR(10) NOT NULL,                       -- debug | info | warning | error
    category VARCHAR(40),
    message TEXT NOT NULL,
    stack_trace TEXT,
    tags JSONB,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_feedback_logs_report
    ON feedback_logs(report_id, seq);
CREATE INDEX IF NOT EXISTS idx_feedback_logs_device_ts
    ON feedback_logs(device_id, ts DESC);

COMMENT ON TABLE feedback_reports IS '用户问题报告(反馈表单提交 / native 崩溃上报)';
COMMENT ON TABLE feedback_logs IS '日志条目:report_id 非空 = 报告附带;为空 = LogReporterService 批量上报';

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

    target_type    VARCHAR(30),            -- device / feedback / self / system
    target_id      TEXT,
    detail         JSONB,
    ip             VARCHAR(64),
    created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_admin_audit_created ON admin_audit_logs(created_at DESC);
CREATE INDEX IF NOT EXISTS idx_admin_audit_action  ON admin_audit_logs(action, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS uq_quota_changes_star_login
    ON quota_changes ((metadata->>'github_login')) WHERE reason = 'star_redeem';

ALTER TABLE quota_changes DROP CONSTRAINT quota_changes_reason_check;
ALTER TABLE quota_changes ADD CONSTRAINT quota_changes_reason_check
    CHECK (reason IN ('register_bonus','llm_call','manual_grant',
                      'manual_reset','admin_revoke','star_redeem'));

COMMENT ON TABLE admins IS '管理后台账号(单管理员,seed-admin.mjs 插入)';
COMMENT ON TABLE admin_audit_logs IS '管理操作审计;detail 存 before/after、note、github_login 等';

ALTER TABLE quota_changes
    ADD COLUMN model_ratio NUMERIC(10, 4);

COMMENT ON COLUMN quota_changes.model_ratio IS
    '模型相对 baseline 的消耗倍率;NULL 表示 register_bonus / manual_grant 等不计倍率的场景';

ALTER TABLE devices
    ADD COLUMN IF NOT EXISTS attestation_trusted BOOLEAN NOT NULL DEFAULT FALSE;

COMMENT ON COLUMN devices.attestation_trusted IS
    '最近一次 register 的 Key Attestation 真实验证结果;FALSE 表示未通过或未验证(历史行不回填)';

CREATE TABLE IF NOT EXISTS device_challenges (
    nonce UUID PRIMARY KEY,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL,
    used_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_device_challenges_expires_at ON device_challenges(expires_at);

ALTER TABLE feedback_reports
    ADD COLUMN IF NOT EXISTS llm_log_count INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS feedback_llm_logs (
    id BIGSERIAL PRIMARY KEY,
    report_id BIGINT NOT NULL REFERENCES feedback_reports(id) ON DELETE CASCADE,
    device_id TEXT NOT NULL,                          -- android_id(JWT sub)
    seq INTEGER NOT NULL DEFAULT 0,                   -- 报告内顺序
    ts TIMESTAMPTZ,                                   -- LLM 调用发生时间(客户端时钟)
    model VARCHAR(200),                               -- deepseek-ai/DeepSeek-V4-Flash 等
    endpoint TEXT,                                    -- 请求 URL(托管模式为后端代理地址)
    is_streaming BOOLEAN NOT NULL DEFAULT FALSE,
    request_summary TEXT,                             -- 脱敏请求摘要(model/messages 条数/bytes)
    response_body TEXT,                               -- 聚合后的响应(单条 ≤20K 字符,截断有 marker)
    duration_ms INTEGER,
    is_success BOOLEAN NOT NULL DEFAULT TRUE,
    error_message TEXT,
    prompt_tokens INTEGER,
    completion_tokens INTEGER,
    total_tokens INTEGER,
    truncated BOOLEAN NOT NULL DEFAULT FALSE,         -- response_body 是否被截断
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_feedback_llm_logs_report
    ON feedback_llm_logs(report_id, seq);
CREATE INDEX IF NOT EXISTS idx_feedback_llm_logs_device
    ON feedback_llm_logs(device_id, created_at DESC);

CREATE TABLE IF NOT EXISTS model_catalog (
    id           TEXT PRIMARY KEY,                -- 上游模型名(白名单键)
    display_name TEXT NOT NULL,
    short_name   TEXT,                            -- App「消耗速度是 X 的 N 倍」短称
    ratio        NUMERIC NOT NULL CHECK (ratio > 0),
    description  TEXT,
    enabled      BOOLEAN NOT NULL DEFAULT TRUE,
    is_baseline  BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_model_catalog_one_baseline
    ON model_catalog ((1)) WHERE is_baseline;

COMMENT ON TABLE model_catalog IS '托管 LLM 模型目录(管理台 CRUD;llm-proxy 30s TTL 读取,env 兜底)';
COMMENT ON COLUMN model_catalog.ratio IS '相对 baseline 的消耗倍率,baseline 恒为 1';

ALTER TABLE quota_changes ALTER COLUMN balance_after DROP NOT NULL;

CREATE TABLE IF NOT EXISTS script_repo (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  domain              VARCHAR(255) NOT NULL,
  version             INT NOT NULL,
  display_name        VARCHAR(255) NOT NULL DEFAULT '',
  chapter_list_js     TEXT NOT NULL,
  chapter_content_js  TEXT NOT NULL,
  bookshelf_js        TEXT NOT NULL DEFAULT '',
  sample_url          TEXT NOT NULL DEFAULT '',
  url_pattern         TEXT NOT NULL DEFAULT '',
  chapter_list_ocr    BOOLEAN NOT NULL DEFAULT false,
  chapter_content_ocr BOOLEAN NOT NULL DEFAULT false,
  preferred_mode      INT NOT NULL DEFAULT 0,
  sha256              CHAR(64) NOT NULL,
  status              TEXT NOT NULL DEFAULT 'pending_review'
                      CHECK (status IN ('pending_review','approved','rejected','disabled')),
  author_device_id    VARCHAR(64) NOT NULL,
  reviewer_id         VARCHAR(64),
  approved_at         TIMESTAMPTZ,
  rejection_reason    VARCHAR(512),
  download_count      INT NOT NULL DEFAULT 0,
  last_downloaded_at  TIMESTAMPTZ,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS uk_script_repo_author_domain_version
  ON script_repo (author_device_id, domain, version);

CREATE INDEX IF NOT EXISTS idx_script_repo_domain_status
  ON script_repo (domain, status);

CREATE INDEX IF NOT EXISTS idx_script_repo_status_created
  ON script_repo (status, created_at DESC);
