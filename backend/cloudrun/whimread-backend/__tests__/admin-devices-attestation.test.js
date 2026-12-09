/**
 * 设备列表/详情 Attestation 校验信息契约(2026-09 管理台需求)
 *
 * 契约:
 *   ① listDevices / getDevice 均返回 attestation_verified(boolean)与
 *      attestation_cert_present(boolean)→ 前端三态:已通过 / 未通过(提交了证书但
 *      校验失败,伪造或异常)/ 未提交(无证书,多为老版本客户端)
 *   ② 证书本体(attestation_cert,KB 级 PEM)不得出现在接口响应中
 *   ③ ExecutePGSql 字符串形态('true'/'false')经 repo 层归一为 boolean
 */

'use strict';
const test = require('node:test');
const assert = require('node:assert');

const repo = require('../admin-console/lib/repo');

const CERT_PEM = '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n';

const rows = [
    // 已通过:证书链锚定 Google 硬件根 + challenge 匹配 + TEE
    { android_id: 'trusted', status: 'active', attestation_trusted: 'true', attestation_cert: CERT_PEM,
      quota_balance: '6', total_consumed: '0', last_seen_at: null, created_at: '2026-01-01', updated_at: '2026-01-01' },
    // 未通过:提交了证书但校验失败(伪造链 / challenge 不匹配 / 非 TEE 等)
    { android_id: 'forged', status: 'active', attestation_trusted: 'false', attestation_cert: CERT_PEM,
      quota_balance: '0', total_consumed: '0', last_seen_at: null, created_at: '2026-01-02', updated_at: '2026-01-02' },
    // 未提交:无证书(老版本客户端)
    { android_id: 'legacy', status: 'active', attestation_trusted: 'false', attestation_cert: null,
      quota_balance: '0', total_consumed: '0', last_seen_at: null, created_at: '2026-01-03', updated_at: '2026-01-03' },
];

/** 最小 builder 形态 fake(listDevices/getDevice 用),数值列以字符串返回(ExecutePGSql 形态) */
function makeMinimalDb({ deviceRows }) {
    return {
        from() {
            const b = {
                _select: null, _filters: [], _single: false, _countOnly: false,
                select(c) { this._select = c; return this; },
                eq(col, val) { this._filters.push({ col, val }); return this; },
                gt() { return this; }, gte() { return this; }, lt() { return this; }, lte() { return this; },
                is() { return this; }, in() { return this; }, like() { return this; }, neq() { return this; },
                jsonText() { return this; }, order() { return this; }, limit() { return this; }, offset() { return this; },
                countOnly() { this._countOnly = true; return this; }, single() { this._single = true; return this; },
                insert() { return this; }, update() { return this; }, delete() { return this; },
                async then(resolve) {
                    if (this._countOnly) return resolve({ data: [{ total: String(deviceRows.length) }], error: null });
                    if (this._single) {
                        const hit = deviceRows.find((r) => this._filters.every((f) => r[f.col] === f.val));
                        // 逐行克隆:repo 层会 delete 字段,不能污染共享的源数据
                        return hit
                            ? resolve({ data: { ...hit }, error: null })
                            : resolve({ data: null, error: { code: 'NOT_FOUND' } });
                    }
                    return resolve({ data: deviceRows.map((r) => ({ ...r })), error: null });
                },
            };
            return b;
        },
    };
}

test('repo.listDevices:三态映射 + 证书本体不出接口', async () => {
    const r = await repo.listDevices(makeMinimalDb({ deviceRows: rows }), { page: 1, pageSize: 20 });
    assert.equal(r.total, 3);
    const byId = Object.fromEntries(r.items.map((it) => [it.android_id, it]));
    assert.deepEqual(
        [byId.trusted, byId.forged, byId.legacy].map((it) => [it.attestation_verified, it.attestation_cert_present]),
        [[true, true], [false, true], [false, false]],
    );
    for (const it of r.items) {
        assert.equal(typeof it.attestation_verified, 'boolean');
        assert.equal(it.attestation_cert, undefined, '证书 PEM 不得出现在列表响应');
        assert.equal(it.attestation_trusted, undefined, '原始列已收敛为 attestation_verified');
    }
});

test('repo.getDevice:同样的三态映射与证书剥离', async () => {
    const db = makeMinimalDb({ deviceRows: rows });
    const forged = await repo.getDevice(db, 'forged');
    assert.equal(forged.attestation_verified, false);
    assert.equal(forged.attestation_cert_present, true);
    assert.equal(forged.attestation_cert, undefined);

    const legacy = await repo.getDevice(db, 'legacy');
    assert.equal(legacy.attestation_verified, false);
    assert.equal(legacy.attestation_cert_present, false);

    const missing = await repo.getDevice(db, 'no-such-device');
    assert.equal(missing, null);
});
