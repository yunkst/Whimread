'use strict';

export {};

/**
 * Android Key Attestation 证书链真实验证(替换 2026-09-10 之前的占位实现)
 *
 * 验证链路:
 *   1. PEM 解析 → X509Certificate(node:crypto)
 *   2. 链验证(_verifyChain):从 leaf 逐级 cert.verify(issuer.publicKey) 验签
 *      且 issuer/subject 匹配;链末端证书必须由钉扎的 Google Hardware
 *      Attestation Root 直接签发(或末端本身即钉扎根);全链 notBefore/notAfter
 *      覆盖当前时间。允许无中间证书。
 *   3. leaf 的 keymaster attestation 扩展(OID 1.3.6.1.4.1.11129.2.1.17)
 *      用最小 DER 解析器(lib/der.js)解出 KeyDescription,
 *      attestationChallenge 与服务端下发 nonce 做字节级比对。
 *   4. attestationSecurityLevel ∈ {TEE(1), StrongBox(2)}(Software(0) 拒绝)。
 *
 * 安全属性:
 *   - 伪造链:链必须锚定指纹钉扎的 Google 根,自签/自配 CA 链 → CHAIN_UNTRUSTED
 *   - 重放:仅由本模块比对证书内嵌 challenge 与请求参数是否字节相等
 *     (CHALLENGE_MISMATCH)。「一次性 + 120s TTL」语义由 device-auth 在 DB 层
 *     强制(device_challenges 表原子领用,见 index.js claimChallenge),
 *     本模块不校验 TTL / 已用状态。
 *   - 降级:软件密钥(attestationSecurityLevel=0)→ NOT_TEE
 *
 * 导出:
 *   verifyAttestation(chain, challenge [, {roots, now}]) — 主入口,
 *     返回 { trusted, reason, leafCert, securityLevel }(兼容旧签名)
 *   enforcementDecision(trusted, mode) — ATTESTATION_ENFORCE 三模式纯函数决策
 *   _verifyChain(chainPems, roots, now) — 链验证内部函数,测试可注入根/时间
 */

const crypto = require('crypto');
const { parseKeyDescription, findExtensionValue, KEYMASTER_ATTESTATION_OID, DerError } = require('./der');
const PINNED_ROOTS = require('./attestation-roots');

const BEGIN_CERT = '-----BEGIN CERTIFICATE-----';

// 链规模上限(防御异常/恶意超长输入):证书张数 ≤ 10,PEM 总字节 ≤ 64KB
const MAX_CHAIN_LEN = 10;
const MAX_CHAIN_BYTES = 64 * 1024;

// attestationSecurityLevel 枚举(Android Key Attestation 规格)
const SECURITY_LEVEL = {
    SOFTWARE: 0,
    TRUSTED_ENVIRONMENT: 1,
    STRONGBOX: 2,
};

/**
 * 验证 attestation 证书链(主入口)
 *
 * @param {string[]} chain PEM 格式证书链数组 [leaf, ...inter, (root)]
 * @param {string} challenge 之前下发的 challenge nonce
 * @param {{roots?: string[], now?: Date}} [options] roots:PEM 数组(默认钉扎根);now:当前时间(测试注入)
 * @returns {{trusted: boolean, reason: string, leafCert: string|null, securityLevel: number|null}}
 */
function verifyAttestation(chain, challenge, options) {
    const opts = options || {};
    const roots = opts.roots || PINNED_ROOTS.map((r) => r.pem);
    const now = opts.now || new Date();

    const chainResult = _verifyChain(chain, roots, now);
    if (!chainResult.ok) {
        return {
            trusted: false,
            reason: chainResult.reason,
            // 仅在证书成功解析时回传 leaf PEM,避免把不可信输入原样 echo 出去
            leafCert: chainResult.certs.length > 0 ? firstPem(chain) : null,
            securityLevel: null,
        };
    }

    const leaf = chainResult.certs[0];
    const leafPem = firstPem(chain);

    // --- keymaster attestation 扩展 ---
    let keyDescription;
    try {
        const extDer = findExtensionValue(leaf.raw, KEYMASTER_ATTESTATION_OID);
        if (!extDer) {
            return { trusted: false, reason: 'MISSING_ATTESTATION_EXT', leafCert: leafPem, securityLevel: null };
        }
        keyDescription = parseKeyDescription(extDer);
    } catch (e) {
        const reason = e instanceof DerError ? 'ATTESTATION_EXT_MALFORMED' : 'ATTESTATION_EXT_MALFORMED';
        return { trusted: false, reason, leafCert: leafPem, securityLevel: null };
    }

    // --- challenge 字节级比对 ---
    const expected = Buffer.from(String(challenge), 'utf8');
    if (!keyDescription.attestationChallenge.equals(expected)) {
        return { trusted: false, reason: 'CHALLENGE_MISMATCH', leafCert: leafPem, securityLevel: null };
    }

    // --- 安全级别(降级攻击防线)---
    const level = keyDescription.attestationSecurityLevel;
    if (level !== SECURITY_LEVEL.TRUSTED_ENVIRONMENT && level !== SECURITY_LEVEL.STRONGBOX) {
        return { trusted: false, reason: 'NOT_TEE', leafCert: leafPem, securityLevel: level };
    }

    return { trusted: true, reason: 'OK', leafCert: leafPem, securityLevel: level };
}

/**
 * 链验证(内部函数,根证书与时间可注入,供测试)
 *
 * @param {string[]} chainPems PEM 数组
 * @param {string[]} roots 钉扎根 PEM 数组(trust anchors)
 * @param {Date} now 当前时间
 * @returns {{ok: boolean, reason: string|null, certs: crypto.X509Certificate[]}}
 *
 * reason 语义:
 *   EMPTY_CHAIN        链为空 / 非数组
 *   CHAIN_INVALID      超出链规模上限(张数 > 10 或 PEM 总字节 > 64KB)
 *   INVALID_PEM        任一元素无法解析为证书
 *   SIGNATURE_INVALID  上一级对下一级的签名验证失败 / issuer-subject 不匹配
 *   CHAIN_UNTRUSTED    链末端未锚定任何钉扎根
 *   EXPIRED            任一证书 notBefore/notAfter 不覆盖 now
 */
function _verifyChain(chainPems, roots, now) {
    if (!Array.isArray(chainPems) || chainPems.length === 0) {
        return { ok: false, reason: 'EMPTY_CHAIN', certs: [] };
    }

    // 链规模上限(在解析前拦截,超限 → CHAIN_INVALID)
    if (chainPems.length > MAX_CHAIN_LEN) {
        return { ok: false, reason: 'CHAIN_INVALID', certs: [] };
    }
    const totalBytes = chainPems.reduce(
        (n, p) => n + (typeof p === 'string' ? Buffer.byteLength(p, 'utf8') : 0), 0);
    if (totalBytes > MAX_CHAIN_BYTES) {
        return { ok: false, reason: 'CHAIN_INVALID', certs: [] };
    }

    let certs;
    try {
        certs = chainPems.map((pem) => {
            if (typeof pem !== 'string' || !pem.includes(BEGIN_CERT)) {
                throw new Error('not a PEM certificate');
            }
            return new crypto.X509Certificate(pem);
        });
    } catch (e) {
        return { ok: false, reason: 'INVALID_PEM', certs: [] };
    }

    // 1) 逐级验签 + issuer/subject 匹配(leaf → ... → 链末端)
    //    cert.verify 对极端构造的证书可能 throw(OpenSSL 内部错误),一律视为签名无效
    for (let i = 0; i + 1 < certs.length; i++) {
        const child = certs[i];
        const issuer = certs[i + 1];
        let verified = false;
        try {
            verified = child.issuer === issuer.subject && child.verify(issuer.publicKey);
        } catch (e) {
            verified = false;
        }
        if (!verified) {
            return { ok: false, reason: 'SIGNATURE_INVALID', certs };
        }
    }

    // 2) 锚定:链末端由钉扎根直接签发,或末端本身即钉扎根(指纹比对)
    const anchor = certs[certs.length - 1];
    const anchored = roots.some((rootPem) => {
        const root = toCert(rootPem);
        try {
            if (anchor.raw.equals(root.raw)) return true; // 末端即钉扎根
            return anchor.issuer === root.subject && anchor.verify(root.publicKey);
        } catch (e) {
            return false;
        }
    });
    if (!anchored) {
        return { ok: false, reason: 'CHAIN_UNTRUSTED', certs };
    }

    // 3) 全链有效期覆盖 now
    const t = now instanceof Date ? now : new Date(now);
    for (const cert of certs) {
        if (t < cert.validFromDate || t > cert.validToDate) {
            return { ok: false, reason: 'EXPIRED', certs };
        }
    }

    return { ok: true, reason: null, certs };
}

const certCache = new Map();
function toCert(pem) {
    let cert = certCache.get(pem);
    if (!cert) {
        cert = new crypto.X509Certificate(pem);
        certCache.set(pem, cert);
    }
    return cert;
}

/**
 * ATTESTATION_ENFORCE 三模式决策(纯函数,handleRegister 消费)
 *
 * @param {boolean} trusted attestation 真实验证结果
 * @param {string} mode off | mark | enforce(非法值缺省按 mark,与
 *                      getAttestationEnforceMode 的兜底一致)
 * @returns {{allowRegister: boolean, grantBonus: boolean}}
 *   off:     均允许注册且发注册奖励(灰度观察,验证结果仍落库/记日志)
 *   mark:    均允许注册;仅 trusted 发奖励(untrusted 新设备 0 额度)
 *   enforce: 仅 trusted 允许注册(此时必然发奖励);untrusted → 403 不建设备行
 */
function enforcementDecision(trusted, mode) {
    const m = mode === 'off' || mode === 'enforce' ? mode : 'mark';
    if (m === 'off') return { allowRegister: true, grantBonus: true };
    if (m === 'enforce') return { allowRegister: !!trusted, grantBonus: !!trusted };
    return { allowRegister: true, grantBonus: !!trusted };
}

function firstPem(chain) {
    if (!Array.isArray(chain) || chain.length === 0) return null;
    const first = chain[0];
    return typeof first === 'string' && first.includes(BEGIN_CERT) ? first : null;
}

export {
    verifyAttestation,
    enforcementDecision,
    _verifyChain,
    SECURITY_LEVEL,
};
