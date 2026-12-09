'use strict';

export {};
// RFC 4648 base32(A-Z2-5,带 = padding),TOTP secret 专用
const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

function base32Encode(buf) {
    let bits = 0, value = 0, out = '';
    for (const byte of buf) {
        value = (value << 8) | byte; bits += 8;
        while (bits >= 5) { out += ALPHABET[(value >>> (bits - 5)) & 31]; bits -= 5; }
    }
    if (bits > 0) out += ALPHABET[(value << (5 - bits)) & 31];
    return out + '='.repeat((8 - (out.length % 8)) % 8);
}

function base32Decode(str) {
    const clean = String(str).replace(/=+$/, '').toUpperCase();
    let bits = 0, value = 0;
    const bytes: any[] = [];
    for (const ch of clean) {
        const idx = ALPHABET.indexOf(ch);
        if (idx === -1) throw new Error('invalid base32 char');
        value = (value << 5) | idx; bits += 5;
        if (bits >= 8) { bytes.push((value >>> (bits - 8)) & 0xff); bits -= 8; }
    }
    return Buffer.from(bytes);
}

export { base32Encode, base32Decode };
