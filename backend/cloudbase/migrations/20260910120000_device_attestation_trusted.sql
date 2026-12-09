-- devices 补充 attestation_trusted 列
-- 用途:register 时落库 Key Attestation 真实验证结果
--      (证书链锚定 Google Hardware Attestation Root + attestationChallenge 字节匹配
--       + attestationSecurityLevel ≥ TEE),取代旧「attestation_cert IS NOT NULL」的近似判断
-- 行为:device-auth 按 env ATTESTATION_ENFORCE = off | mark | enforce 三模式消费该结果
--      (off = 灰度观察仅落库;mark = untrusted 新设备 0 额度;enforce = untrusted 403)
-- 回填:既有设备行维持默认 FALSE,不做回填;设备重新 register 时会写入最新真实结果

ALTER TABLE devices
    ADD COLUMN IF NOT EXISTS attestation_trusted BOOLEAN NOT NULL DEFAULT FALSE;

COMMENT ON COLUMN devices.attestation_trusted IS
    '最近一次 register 的 Key Attestation 真实验证结果;FALSE 表示未通过或未验证(历史行不回填)';

-- down(如需回滚执行):
-- ALTER TABLE devices DROP COLUMN IF EXISTS attestation_trusted;
