-- ============================================================
-- 001_init.sql: 脚本仓库表 script_repo
--
-- 由云托管容器 whimread-backend 的 script-repo 模块加载。
-- 通过 sql-executor (node-postgres 直连) 一次性执行,后续迁移同目录编号追加。
--
-- 设计要点:
--   - id 用 gen_random_uuid() (PG 13+ 内置;若环境为 12 见 002_uuid_extension.sql)
--   - status CHECK 约束枚举与客户端 ScriptStatus / 后端 ScriptStatus 对齐
--   - author_device_id + domain + version 三元唯一,防同一作者重复提交同版本
--   - 同 domain 业务层只允许一条 'approved'(approve 时把旧 approved 标 disabled)
--   - download_count / last_downloaded_at 由后端在 GET payload 时累加
--   - 索引:
--       idx_domain_status   客户端 search(host=?) 走 domain 命中 + status 过滤
--       idx_status_created  管理台 GET /api/admin/scripts 按 status + created_at 排序
-- ============================================================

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
