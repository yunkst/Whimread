-- 20260912140000_model_catalog.sql
--
-- 托管 LLM 模型目录表(管理台可视化配置,替代 LLM_MODELS_CONFIG 环境变量)
-- 语义与 llm-proxy/model-catalog.js 的 env JSON 一一对应:
--   - id:           上游模型名,chat 请求 model 白名单键,/App 端展示用
--   - ratio:        相对 baseline 的消耗倍率(>0,整数或小数)
--   - is_baseline:  目录基准(最便宜);全表至多一行 TRUE(partial unique index 兜底)
--   - enabled=false: 从 /v1/models 隐去且 chat 白名单拒绝(不删行,便于临时下架)
-- 兜底链:表无 enabled 行 → LLM_MODELS_CONFIG env → LLM_DEFAULT_MODEL 单条。
-- 详见 cloudrun/whimread-backend/llm-proxy/index.js getCatalog()。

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

-- 全表至多一行 is_baseline=TRUE(表达式常量索引 + partial)
CREATE UNIQUE INDEX IF NOT EXISTS uq_model_catalog_one_baseline
    ON model_catalog ((1)) WHERE is_baseline;

COMMENT ON TABLE model_catalog IS '托管 LLM 模型目录(管理台 CRUD;llm-proxy 30s TTL 读取,env 兜底)';
COMMENT ON COLUMN model_catalog.ratio IS '相对 baseline 的消耗倍率,baseline 恒为 1';

-- down migration(回滚用)
-- DROP TABLE IF EXISTS model_catalog;
