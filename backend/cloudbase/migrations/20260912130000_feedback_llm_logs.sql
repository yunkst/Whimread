-- 20260912130000_feedback_llm_logs.sql
--
-- LLM 调用日志附带存储,匹配 feedback 云函数 /submit 新增字段:
--   POST /api/v1/feedback/submit  body.include_llm_logs + body.attached_llm_logs[]
--
-- 设计:
--   - 与 feedback_logs 分表:LLM 记录单条 response 可达 20K 字符(客户端截断后),
--     远超 feedback_logs.message 的 500 字符上限,塞同一张表会破坏现有约束
--   - 客户端 LlmLogger 已把 SSE 流式响应聚合为单条 chat.completion 形态 JSON
--     (IoLlmHttpClient._reconstructStreamedJson),本表存的是聚合后结果
--   - request_summary 为脱敏摘要(仅 model/messages 条数/字节数),无用户 prompt 正文
--   - response_body 含 AI 生成内容(可能含小说正文片段),用户在反馈表单
--     勾选「一并提交 AI 调用记录」即授权附带
--   - report_id NOT NULL:仅报告附带,不支持 /upload 流式批量(LLM 记录体量大,
--     不适合持续上报)
--   - truncated=true 表示客户端/服务端任一侧做过截断,排查时注意看尾部 marker

-- ============================================================
-- 1. feedback_reports 增加计数列(与管理端列表展示对齐)
-- ============================================================

ALTER TABLE feedback_reports
    ADD COLUMN IF NOT EXISTS llm_log_count INTEGER NOT NULL DEFAULT 0;

-- ============================================================
-- 2. feedback_llm_logs(LLM 调用日志,报告附带)
-- ============================================================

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
