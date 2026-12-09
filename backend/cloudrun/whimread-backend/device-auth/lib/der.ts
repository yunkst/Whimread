'use strict';

export {};

/**
 * 最小 DER 解析器(纯函数,零依赖,仅用 node:buffer)
 *
 * 用途:解析 Android Key Attestation leaf 证书的 Keymaster Attestation 扩展
 *       (OID 1.3.6.1.4.1.11129.2.1.17):
 *
 *   KeyDescription ::= SEQUENCE {
 *       attestationVersion       INTEGER,
 *       attestationSecurityLevel ENUMERATED (0=Software, 1=TEE, 2=StrongBox),
 *       keymasterVersion         INTEGER,
 *       keymasterSecurityLevel   ENUMERATED,
 *       attestationChallenge     OCTET STRING,
 *       uniqueId                 OCTET STRING,
 *       softwareEnforced         AuthorizationList,  -- [0] EXPLICIT
 *       teeEnforced              AuthorizationList,  -- [1] EXPLICIT
 *   }
 *
 *   AuthorizationList 不逐字段解析,由通用 skipTLV 整体跳过
 *   (字段全部是 context-tagged,任意未知 tag 都能跳过)。
 *
 * 错误约定:全部抛 DerError,携带 reason:
 *   DER_TRUNCATED     输入在 TLV 中途结束
 *   DER_MALFORMED     违反 DER(不定长、非最小编码、整数过大、类型不符)
 *   DER_TRAILING_DATA 顶层结构解析完后仍有剩余字节
 *
 * 参考:Android Key Attestation 规格 CertificateSpec
 *   https://source.android.com/docs/security/features/keystore/attestation
 */

const KEYMASTER_ATTESTATION_OID = '1.3.6.1.4.1.11129.2.1.17';

class DerError extends Error {
    reason: string;
    offset: number | null;
    /**
     * @param {string} reason DER_TRUNCATED / DER_MALFORMED / DER_TRAILING_DATA
     * @param {string} message
     * @param {number} [offset]
     */
    constructor(reason: string, message: string, offset?: number | null) {
        super(offset != null ? `${message} (at offset ${offset})` : message);
        this.name = 'DerError';
        this.reason = reason;
        this.offset = offset ?? null;
    }
}

/**
 * 读一个 TLV 头 + 内容视图。
 * 严格 DER:仅接受定长编码且长度必须是最小编码。
 *
 * @param {Buffer} buf
 * @param {number} offset
 * @returns {{tag: number, isConstructed: boolean, content: Buffer, next: number}}
 *          tag 对多字节 tag number 返回完整数值;content 是原 buffer 的子视图。
 */
function readTLV(buf: Buffer, offset: number): any {
    if (!Buffer.isBuffer(buf)) throw new DerError('DER_MALFORMED', 'input is not a Buffer');
    let pos = offset;
    if (pos + 2 > buf.length) throw new DerError('DER_TRUNCATED', 'tag/length header incomplete', pos);

    // --- tag ---
    const first = buf[pos];
    const classBits = first & 0xc0;
    const constructed = (first & 0x20) !== 0;
    let tagNum = first & 0x1f;
    pos += 1;
    let multiByteTag = false;
    if (tagNum === 0x1f) {
        // 高位 tag number 形式:后续字节 bit7=0 结束
        multiByteTag = true;
        tagNum = 0;
        for (;;) {
            if (pos >= buf.length) throw new DerError('DER_TRUNCATED', 'multi-byte tag incomplete', pos);
            const b = buf[pos];
            pos += 1;
            if (tagNum > (0x7fffffff >> 7)) throw new DerError('DER_MALFORMED', 'tag number too large', pos);
            tagNum = (tagNum << 7) | (b & 0x7f);
            if ((b & 0x80) === 0) break;
        }
    }
    // 短形式时 tag 即首字节;多字节 tag 形式时 tag 为 null,完整编号在 tagNumber
    const tag = multiByteTag ? null : first;

    // --- length(严格 DER:定长 + 最小编码)---
    if (pos >= buf.length) throw new DerError('DER_TRUNCATED', 'length byte missing', pos);
    const lenByte = buf[pos];
    pos += 1;
    let contentLen;
    if (lenByte < 0x80) {
        contentLen = lenByte;
    } else if (lenByte === 0x80) {
        throw new DerError('DER_MALFORMED', 'indefinite length not allowed in DER', pos - 1);
    } else {
        const n = lenByte & 0x7f;
        if (n > 6) throw new DerError('DER_MALFORMED', 'length too large', pos - 1);
        if (pos + n > buf.length) throw new DerError('DER_TRUNCATED', 'long-form length incomplete', pos);
        contentLen = 0;
        for (let i = 0; i < n; i++) {
            contentLen = contentLen * 256 + buf[pos + i];
        }
        // 非最小编码:前导 0x00,或值本可用短形式表达(< 0x80)
        if (buf[pos] === 0x00 || contentLen < 0x80) {
            throw new DerError('DER_MALFORMED', 'non-minimal length encoding', pos);
        }
        pos += n;
    }
    if (pos + contentLen > buf.length) {
        throw new DerError('DER_TRUNCATED', `declared content ${contentLen} exceeds buffer`, pos);
    }

    return {
        tag,
        tagNumber: tagNum,
        tagClass: (classBits >> 6), // 0=universal 1=application 2=context 3=private
        isConstructed: constructed,
        content: buf.subarray(pos, pos + contentLen),
        next: pos + contentLen,
    };
}

/**
 * 跳过 offset 处的一个 TLV,返回下一元素偏移(通用「跳过 TLV」)。
 */
function skipTLV(buf, offset) {
    return readTLV(buf, offset).next;
}

function expectTag(tlv, tag, what) {
    if (tlv.tag !== tag) {
        throw new DerError('DER_MALFORMED',
            `expected tag 0x${tag.toString(16)} for ${what}, got 0x${tlv.tag.toString(16)}`);
    }
}

/** INTEGER(仅支持安全整数范围,足够覆盖 version 字段) */
function readInteger(buf, offset, what) {
    const tlv = readTLV(buf, offset);
    expectTag(tlv, 0x02, what);
    if (tlv.content.length === 0 || tlv.content.length > 6) {
        throw new DerError('DER_MALFORMED', `${what}: integer too large`, offset);
    }
    let value = 0;
    for (const b of tlv.content) value = value * 256 + b;
    return { value, next: tlv.next };
}

/** ENUMERATED(编码同 INTEGER,tag 0x0A) */
function readEnumerated(buf, offset, what) {
    const tlv = readTLV(buf, offset);
    expectTag(tlv, 0x0a, what);
    if (tlv.content.length !== 1) {
        throw new DerError('DER_MALFORMED', `${what}: enumerated must be 1 byte`, offset);
    }
    return { value: tlv.content[0], next: tlv.next };
}

/** OCTET STRING */
function readOctetString(buf, offset, what) {
    const tlv = readTLV(buf, offset);
    expectTag(tlv, 0x04, what);
    return { value: Buffer.from(tlv.content), next: tlv.next };
}

/**
 * 解析 KeyDescription(可为 KeyDescription DER 本身,或多包一层 OCTET STRING 的兼容形态)。
 * AuthorizationList 不逐字段解析,只保留原始字节视图。
 *
 * @param {Buffer} der
 * @returns {{
 *   attestationVersion: number,
 *   attestationSecurityLevel: number,   // 0=Software 1=TEE 2=StrongBox
 *   keymasterVersion: number,
 *   keymasterSecurityLevel: number,
 *   attestationChallenge: Buffer,
 *   uniqueId: Buffer,
 *   softwareEnforced: Buffer,           // 原始 [0] TLV 内容(未逐字段解析)
 *   teeEnforced: Buffer,
 * }}
 */
function parseKeyDescription(der) {
    let buf = der;
    // 兼容部分实现把 KeyDescription 再包一层 OCTET STRING 的形态
    if (buf.length > 0 && buf[0] === 0x04) {
        buf = readOctetString(buf, 0, 'wrapped KeyDescription').value;
    }
    const seq = readTLV(buf, 0);
    if (seq.tag !== 0x30) {
        throw new DerError('DER_MALFORMED', 'KeyDescription must be a SEQUENCE', 0);
    }
    if (seq.next !== buf.length) {
        throw new DerError('DER_TRAILING_DATA', 'trailing data after KeyDescription SEQUENCE', seq.next);
    }

    const body = seq.content;
    let pos = 0;

    const version = readInteger(body, pos, 'attestationVersion'); pos = version.next;
    const attSec = readEnumerated(body, pos, 'attestationSecurityLevel'); pos = attSec.next;
    const kmVer = readInteger(body, pos, 'keymasterVersion'); pos = kmVer.next;
    const kmSec = readEnumerated(body, pos, 'keymasterSecurityLevel'); pos = kmSec.next;
    const challenge = readOctetString(body, pos, 'attestationChallenge'); pos = challenge.next;
    const uniqueId = readOctetString(body, pos, 'uniqueId'); pos = uniqueId.next;

    // softwareEnforced / teeEnforced 在 AOSP Keymaster 规范里是普通 SEQUENCE;
    // 但部分实现(包括 Google 自家 Java 工具生成的早期 cert)用 [0]/[1] 显式
    // 上下文标签包裹。两种 tag 都接受,内容都视为 AuthorizationList。
    const sw = readTLV(body, pos);
    if (sw.tag! !== 0x30 && sw.tag! !== 0xa0) {
        throw new DerError('DER_MALFORMED', `softwareEnforced must be SEQUENCE (0x30) or [0] (0xa0), got 0x${sw.tag!.toString(16)}`, pos);
    }
    pos = sw.next;
    const tee = readTLV(body, pos);
    if (tee.tag! !== 0x30 && tee.tag! !== 0xa1) {
        throw new DerError('DER_MALFORMED', `teeEnforced must be SEQUENCE (0x30) or [1] (0xa1), got 0x${tee.tag!.toString(16)}`, pos);
    }
    pos = tee.next;
    if (pos !== body.length) {
        throw new DerError('DER_TRAILING_DATA', 'KeyDescription SEQUENCE has trailing bytes', pos);
    }

    return {
        attestationVersion: version.value,
        attestationSecurityLevel: attSec.value,
        keymasterVersion: kmVer.value,
        keymasterSecurityLevel: kmSec.value,
        attestationChallenge: challenge.value,
        uniqueId: uniqueId.value,
        softwareEnforced: Buffer.from(sw.content),
        teeEnforced: Buffer.from(tee.content),
    };
}

/** 点分 OID → DER 内容字节(不含 06 tag/length),供 findExtensionValue 匹配用 */
function encodeOid(dotted) {
    const parts = String(dotted).split('.').map((n) => parseInt(n, 10));
    if (parts.length < 2 || Number.isNaN(parts[0]) || Number.isNaN(parts[1])) {
        throw new DerError('DER_MALFORMED', `invalid OID: ${dotted}`);
    }
    const out = [parts[0] * 40 + parts[1]];
    for (let i = 2; i < parts.length; i++) {
        let v = parts[i];
        if (v < 0x80) {
            out.push(v);
            continue;
        }
        const stack: any[] = [];
        while (v > 0) {
            stack.unshift(v & 0x7f);
            v >>= 7;
        }
        for (let j = 0; j < stack.length; j++) {
            out.push(j === stack.length - 1 ? stack[j] : stack[j] | 0x80);
        }
    }
    return Buffer.from(out);
}

/**
 * 在证书 DER 中按 X.509 结构定位指定 OID 扩展,返回 extnValue OCTET STRING 的内容。
 * 结构走查:tbsCertificate 的可选 [3] EXPLICIT → SEQUENCE OF Extension →
 *   Extension ::= SEQUENCE { extnID OID, critical BOOLEAN OPTIONAL, extnValue OCTET STRING }
 *
 * @param {Buffer} certDer 完整 X.509 证书 DER
 * @param {string} oid 点分 OID
 * @returns {Buffer|null} 找不到返回 null
 */
function findExtensionValue(certDer, oid) {
    const target = encodeOid(oid);
    const cert = readTLV(certDer, 0);
    if (cert.tag !== 0x30) throw new DerError('DER_MALFORMED', 'Certificate must be a SEQUENCE', 0);
    const tbs = readTLV(cert.content, 0);
    if (tbs.tag !== 0x30) throw new DerError('DER_MALFORMED', 'tbsCertificate must be a SEQUENCE', 0);

    // 逐字段走查 tbs:跳过必填字段(必填字段非 context tag),关注可选 [3]
    const body = tbs.content;
    let pos = 0;
    while (pos < body.length) {
        const tlv = readTLV(body, pos);
        if (tlv.tag === 0xa3) {
            // [3] EXPLICIT Extensions
            const extsSeq = readTLV(tlv.content, 0);
            if (extsSeq.tag !== 0x30) {
                throw new DerError('DER_MALFORMED', 'extensions must be a SEQUENCE');
            }
            let epos = 0;
            while (epos < extsSeq.content.length) {
                const ext = readTLV(extsSeq.content, epos);
                if (ext.tag !== 0x30) {
                    throw new DerError('DER_MALFORMED', 'extension must be a SEQUENCE');
                }
                let xpos = 0;
                const id = readTLV(ext.content, xpos);
                if (id.tag !== 0x06) {
                    throw new DerError('DER_MALFORMED', 'extension extnID must be OID');
                }
                xpos = id.next;
                if (xpos < ext.content.length && ext.content[xpos] === 0x01) {
                    // optional critical BOOLEAN
                    xpos = skipTLV(ext.content, xpos);
                }
                const value = readTLV(ext.content, xpos);
                if (value.tag !== 0x04) {
                    throw new DerError('DER_MALFORMED', 'extnValue must be OCTET STRING');
                }
                if (id.content.equals(target)) {
                    return Buffer.from(value.content);
                }
                epos = ext.next;
            }
            return null; // [3] 已处理完,后面不应再有字段
        }
        if (tlv.tag >= 0xa0 && tlv.tag <= 0xa2) {
            // [0] version / [1] issuerUniqueID / [2] subjectUniqueID → 跳过
            pos = tlv.next;
            continue;
        }
        // 必填字段(serial/signature/issuer/validity/subject/SPKI)直接跳过
        if ((tlv.tag & 0xc0) !== 0) {
            throw new DerError('DER_MALFORMED', `unexpected context tag 0x${tlv.tag.toString(16)} in tbsCertificate`);
        }
        pos = tlv.next;
    }
    return null;
}

export {
    DerError,
    readTLV,
    skipTLV,
    parseKeyDescription,
    findExtensionValue,
    encodeOid,
    KEYMASTER_ATTESTATION_OID,
};
