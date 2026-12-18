// Account key tree and byte layouts ported from happy-android/crypto/.../{KeyDerivation,AccountEncryption,Bundles,SecretKeyBackup}.kt (MIT).
import { NativeCryptoPrimitives, NativeKeyPair, decodeBase64, encodeBase64, isRecord, readBase64Url } from './host';
import { encodeUtf8 as encodeUtf8Bytes } from '@happy/wire';
import { parse, stringify } from './JsonAdapter';

export function encodeWireBase64(value: Uint8Array): string { return encodeBase64(value); }
export function decodeWireBase64(value: string): Uint8Array | null { return decodeBase64(value); }
export class SecretKeyBackup {
  static normalize(value: string): Uint8Array {
    const raw = value.trim().replace(/=+$/, '');
    if (raw.length === 43) {
      const bytes = readBase64Url(raw.replace(/\+/g, '-').replace(/\//g, '_'));
      if (bytes !== null && bytes.length === 32) { return bytes; }
    }
    let clean = value.toUpperCase().replace(/0/g, 'O').replace(/1/g, 'I').replace(/8/g, 'B').replace(/9/g, 'G').replace(/[^A-Z2-7]/g, '');
    if (clean.length === 0) throw new Error('invalid_secret');
    const out: number[] = []; let buffer = 0; let bits = 0;
    for (let i = 0; i < clean.length; i++) {
      buffer = ((buffer << 5) | 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.indexOf(clean.charAt(i))) & 0xffff; bits += 5;
      if (bits >= 8) { bits -= 8; out.push((buffer >> bits) & 255); }
    }
    if (out.length !== 32) throw new Error('invalid_secret');
    return new Uint8Array(out);
  }
  static format(bytes: Uint8Array): string {
    let encoded: string = ''; let buffer = 0; let bits = 0;
    for (let i = 0; i < bytes.length; i++) {
      buffer = ((buffer << 8) | bytes[i]) & 0xffff; bits += 8;
      while (bits >= 5) { bits -= 5; encoded += 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.charAt((buffer >> bits) & 31); }
    }
    if (bits > 0) encoded += 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'.charAt((buffer << (5 - bits)) & 31);
    const groups: string[] = []; while (encoded.length > 0) { groups.push(encoded.substring(0, 5)); encoded = encoded.substring(5); }
    return groups.join('-');
  }
  static rawKey(bytes: Uint8Array): string { return encodeBase64(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); }
}
export function toHex(bytes: Uint8Array): string {
  let out: string = ''; for (let i = 0; i < bytes.length; i++) out += bytes[i].toString(16).padStart(2, '0'); return out;
}
export function strictUtf8(bytes: Uint8Array): string | null {
  // Decode UTF-8 and verify canonical round-trip, including noncharacters as valid Unicode.
  let st: string = ''; let idx: number = 0;
  while (idx < bytes.length) { const c = bytes[idx]; const width = c < 128 ? 1 : c >= 194 && c <= 223 ? 2 : c >= 224 && c <= 239 ? 3 : c >= 240 && c <= 244 ? 4 : 0;
    if (width === 0 || idx + width > bytes.length) return null;
    let cp = width === 1 ? c : width === 2 ? c & 31 : width === 3 ? c & 15 : c & 7;
    for (let i = 1; i < width; i++) { const cc = bytes[idx + i]; if ((cc & 192) !== 128) return null; cp = (cp << 6) | (cc & 63); }
    if ((width === 3 && (cp < 2048 || (cp >= 55296 && cp <= 57343))) || (width === 4 && (cp < 65536 || cp > 1114111))) return null;
    st += cp < 65536 ? String.fromCharCode(cp) : String.fromCharCode(55296 + ((cp - 65536) >> 10), 56320 + ((cp - 65536) & 1023));
    idx += width;
  }
  return st;
}
export function fromUtf8(value: string): Uint8Array {
  const native: Uint8Array | null = encodeUtf8Bytes(value); if (native !== null) return native;
  const out: number[] = [];
  for (let cp = 0; cp < value.length; cp++) {
    let c = value.charCodeAt(cp); if (c >= 55296 && c <= 56319) {
      if (cp + 1 >= value.length) throw new Error('invalid_unicode'); const s = value.charCodeAt(cp + 1);
      if (s < 56320 || s > 57343) throw new Error('invalid_unicode'); c = 65536 + ((c - 55296) << 10) + (s - 56320); cp++;
    } else if (c >= 56320 && c <= 57343) throw new Error('invalid_unicode');
    if (c < 128) out.push(c); else if (c < 2048) out.push(192 | (c >> 6), 128 | (c & 63));
    else if (c < 65536) out.push(224 | (c >> 12), 128 | ((c >> 6) & 63), 128 | (c & 63));
    else out.push(240 | (c >> 18), 128 | ((c >> 12) & 63), 128 | ((c >> 6) & 63), 128 | (c & 63));
  }
  return new Uint8Array(out);
}
export class PortableCrypto {
  static derive(seed: Uint8Array, usage: string, path: string[], crypto: NativeCryptoPrimitives): Uint8Array {
    let derived: Uint8Array = crypto.hmacSha512(fromUtf8(usage + ' Master Seed'), seed);
    try {
      for (const item of path) {
        if (derived.length !== 64) throw new Error('crypto_primitives');
        const index: Uint8Array = fromUtf8(item);
        const child: Uint8Array = new Uint8Array(1 + index.length);
        child.set(index, 1);
        const chain: Uint8Array = derived.slice(32);
        try {
          derived.fill(0);
          derived = crypto.hmacSha512(chain, child);
        } finally { chain.fill(0); }
      }
      if (derived.length !== 64) throw new Error('crypto_primitives');
      return derived.slice(0, 32);
    } finally { derived.fill(0); }
  }
  static sealPayload(key: Uint8Array, plain: Uint8Array, crypto: NativeCryptoPrimitives): string {
    if (key.length !== 32) throw new Error('invalid_key'); const nonce = crypto.random(12);
    if (nonce.length !== 12) throw new Error('crypto_primitives');
    const body = crypto.aesSeal(key, nonce, plain); if (body === null || body.length !== plain.length + 16) throw new Error('seal_failed');
    const out = new Uint8Array(13 + body.length); out[0] = 0; out.set(nonce, 1); out.set(body, 13); return encodeBase64(out);
  }
  static openPayload(key: Uint8Array, wire: string, crypto: NativeCryptoPrimitives): Uint8Array | null {
    if (key.length !== 32) return null; const bytes = decodeBase64(wire); if (bytes === null || bytes.length < 29 || bytes[0] !== 0) return null;
    return crypto.aesOpen(key, bytes.slice(1, 13), bytes.slice(13));
  }
  static encryptBox(plain: Uint8Array, recipientPk: Uint8Array, crypto: NativeCryptoPrimitives): Uint8Array {
    if (recipientPk.length !== 32) throw new Error('invalid_key'); const ephemeral = crypto.boxKeypair(); const nonce = crypto.random(24);
    if (ephemeral.publicKey.length !== 32 || ephemeral.secretKey.length !== 32 || nonce.length !== 24) throw new Error('crypto_primitives');
    try {
      const secure = crypto.boxEasy(plain, nonce, recipientPk, ephemeral.secretKey);
      if (secure === null || secure.length !== plain.length + 16) throw new Error('seal_failed');
      const bundle = new Uint8Array(56 + secure.length); bundle.set(ephemeral.publicKey); bundle.set(nonce, 32); bundle.set(secure, 56); return bundle;
    } finally { ephemeral.secretKey.fill(0); }
  }
  static decryptBox(bundle: Uint8Array, recipientSk: Uint8Array, crypto: NativeCryptoPrimitives): Uint8Array | null {
    if (bundle.length < 72 || recipientSk.length !== 32) return null;
    return crypto.boxOpenEasy(bundle.slice(56), bundle.slice(32, 56), bundle.slice(0, 32), recipientSk);
  }
}
export class AccountKeys {
  readonly contentPk: Uint8Array;
  private readonly secretKey: Uint8Array;
  private readonly keys: Map<string, Uint8Array> = new Map();
  private readonly master: Uint8Array;
  private readonly crypto: NativeCryptoPrimitives;
  constructor(secret: Uint8Array, crypto: NativeCryptoPrimitives) {
    this.crypto = crypto;
    if (secret.length !== 32) throw new Error('invalid_key'); this.master = secret.slice();
    const pair: NativeKeyPair = crypto.boxSeedKeypair(PortableCrypto.derive(secret, 'Happy EnCoder', ['content'], crypto));
    if (pair.publicKey.length !== 32 || pair.secretKey.length !== 32) throw new Error('crypto_primitives');
    this.contentPk = pair.publicKey; this.secretKey = pair.secretKey;
  }
  unwrap(sessionId: string, wire: string): Uint8Array | null {
    const wrapped = decodeBase64(wire); if (wrapped === null || wrapped.length < 73 || wrapped[0] !== 0) return null;
    const key = PortableCrypto.decryptBox(wrapped.slice(1), this.secretKey, this.crypto);
    if (key === null || key.length !== 32) return null; this.keys.set(sessionId, key); return key;
  }
  forgetMaster(): void { this.master.fill(0); }
  /** Explicit disclosure only: backup secret is not retained after credentials are handed to the Asset store. */
  secretSnapshotForApproval(): Uint8Array | null { return this.master.some((b: number) => b !== 0) ? this.master.slice() : null; }
  utf8(bytes: Uint8Array): string | null { return strictUtf8(bytes); }
  forget(sessionId: string): void { this.keys.delete(sessionId); }
  forgetAll(): void { this.keys.clear(); }
  seal(plain: Uint8Array): string { return PortableCrypto.sealPayload(this.master, plain, this.crypto); }
  open(wire: string): Uint8Array | null { return PortableCrypto.openPayload(this.master, wire, this.crypto); }
  clear(): void { this.keys.clear(); }
}
/** JSON helpers for the ArkTS adapters; @ohos.util.json.parse output always passes through validatedJson. */
export class AppJson {
  static utf8(bytes: Uint8Array): string | null { return strictUtf8(bytes); }
  static async validate(text: string): Promise<Object> {
    const checked = parse(text); if (checked === null || !isRecord(checked)) throw new Error('invalid_json'); return checked as Object;
  }
  static async parse(text: string): Promise<Object> { return AppJson.validate(text); }
  static async stringify(value: Object): Promise<string> { return stringify(value); }
}
