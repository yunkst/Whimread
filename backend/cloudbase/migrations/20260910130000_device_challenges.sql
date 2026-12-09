-- device_challenges 一次性 nonce 表
-- 用途:devices/challenge 下发的 nonce 落库,register 时原子领用,
--      实现「单次有效 + 120s TTL」语义(仅比对证书内嵌值可被重放刷新设备额度)
-- 领用:UPDATE ... WHERE nonce = $n AND used_at IS NULL AND expires_at > NOW()
--      RETURNING nonce;0 行 = 无效/过期/已用;领用即消费,不回收
-- 清理:过期行由 idx_device_challenges_expires_at 辅助定期清理(运维侧)

CREATE TABLE IF NOT EXISTS device_challenges (
    nonce UUID PRIMARY KEY,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL,
    used_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_device_challenges_expires_at ON device_challenges(expires_at);

-- down(如需回滚执行):
-- DROP TABLE IF EXISTS device_challenges;
