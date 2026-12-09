-- quota_changes 补充 model_ratio 列
-- 用途:把每次 LLM 调用使用的模型倍率写入审计行,便于事后做「按 model × ratio」的成本归因
-- 写入时机:llm-proxy 在每次 consumeQuota 调用时(非流式、流式末帧、流式 flat-charge 三处)
-- 上游 commit: cloudfunctions/common/quota.js consumeQuota insert 行加 model_ratio 字段

ALTER TABLE quota_changes
    ADD COLUMN model_ratio NUMERIC(10, 4);

COMMENT ON COLUMN quota_changes.model_ratio IS
    '模型相对 baseline 的消耗倍率;NULL 表示 register_bonus / manual_grant 等不计倍率的场景';