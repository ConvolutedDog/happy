/** Strict, allocation-only byte/base64 validation; transport supplies the alphabet. */
const ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const URL_ALPHABET: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

function decodeDigit(ch: string, urlSafe: boolean): number {
  const code: number = ch.charCodeAt(0);
  if (code >= 65 && code <= 90) return code - 65;
  if (code >= 97 && code <= 122) return code - 71;
  if (code >= 48 && code <= 57) return code + 4;
  if (ch === (urlSafe ? '-' : '+')) return 62;
  if (ch === (urlSafe ? '_' : '/')) return 63;
  return -1;
}

/** Return decoded bytes, or null for an invalid alphabet, padding or non-zero unused bits. */
export function decodeBase64(text: string, urlSafe: boolean = false): Uint8Array | null {
  return decodeBytes(text, urlSafe, -1);
}

// -1 accepts either encoding; 0 requires no '=', 1 requires exact RFC 4648 padding.
function decodeBytes(text: string, urlSafe: boolean, paddingMode: number): Uint8Array | null {
  if (text.length % 4 === 1) return null;
  let padding: number = 0;
  if (text.endsWith('=')) {
    padding = 1;
    if (text.endsWith('==')) padding = 2;
  }
  const dataLength: number = text.length - padding;
  const remainder: number = dataLength % 4;
  if (remainder === 1) return null;
  const requiredPadding: number = (4 - remainder) % 4;
  if (padding > 0 && padding !== requiredPadding) return null;
  if (paddingMode === 0 && padding !== 0 || paddingMode === 1 && padding !== requiredPadding) return null;
  const out: Uint8Array = new Uint8Array(Math.floor(dataLength * 6 / 8));
  let accumulator: number = 0;
  let bits: number = 0;
  let count: number = 0;
  for (let i: number = 0; i < dataLength; i++) {
    const digit: number = decodeDigit(text.charAt(i), urlSafe);
    if (digit < 0) return null;
    accumulator = (accumulator << 6) | digit;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[count++] = (accumulator >> bits) & 255;
      accumulator &= (1 << bits) - 1;
    }
  }
  return accumulator === 0 && (bits === 0 || bits === 2 || bits === 4) ? out : null;
}

/** UTF-8 encoding without TextEncoder (no Web/Node runtime dependency). */
export function encodeUtf8(text: string): Uint8Array | null {
  const result: number[] = [];
  for (let i: number = 0; i < text.length; i++) {
    let code: number = text.charCodeAt(i);
    if (code >= 55296 && code <= 56319) {
      const low: number = text.charCodeAt(++i);
      if (!(low >= 56320 && low <= 57343)) return null;
      code = 65536 + ((code - 55296) << 10) + (low - 56320);
    }
    if (code >= 56320 && code <= 57343) return null;
    if (code < 128) result.push(code);
    else if (code < 2048) result.push(192 | (code >> 6), 128 | (code & 63));
    else if (code < 65536) result.push(224 | (code >> 12), 128 | ((code >> 6) & 63), 128 | (code & 63));
    else result.push(240 | (code >> 18), 128 | ((code >> 12) & 63), 128 | ((code >> 6) & 63), 128 | (code & 63));
  }
  return new Uint8Array(result);
}

/** UTF-8 decoding rejects malformed input and encoded surrogates (canonical round-trip). */
export function decodeUtf8(bytes: Uint8Array): string | null {
  let result: string = '';
  for (let i: number = 0; i < bytes.length;) {
    const a: number = bytes[i++];
    let code: number = 0;
    let length: number = 0;
    if (a < 128) { code = a; length = 1; }
    else if (a >= 194 && a <= 223) { code = a & 31; length = 2; }
    else if (a >= 224 && a <= 239) { code = a & 15; length = 3; }
    else if (a >= 240 && a <= 244) { code = a & 7; length = 4; }
    else return null;
    if (i + length - 1 > bytes.length) return null;
    for (let j: number = 1; j < length; j++) {
      const next: number = bytes[i++];
      if ((next & 192) !== 128) return null;
      code = (code << 6) | (next & 63);
    }
    if ((length === 3 && code < 2048) || (length === 4 && code < 65536) ||
      code > 1114111 || (code >= 55296 && code <= 57343)) return null;
    if (code < 65536) result += String.fromCharCode(code);
    else {
      code -= 65536;
      result += String.fromCharCode(55296 + (code >> 10), 56320 + (code & 1023));
    }
  }
  return result;
}

/** Android wire defaults: standard is padded and URL-safe is unpadded. */
export function encodeBase64(bytes: Uint8Array, urlSafe: boolean = false, padding: boolean = !urlSafe): string {
  const alphabet: string = urlSafe ? URL_ALPHABET : ALPHABET;
  let result: string = '';
  for (let i: number = 0; i < bytes.length; i += 3) {
    const a: number = bytes[i];
    const b: number = i + 1 < bytes.length ? bytes[i + 1] : 0;
    const c: number = i + 2 < bytes.length ? bytes[i + 2] : 0;
    result += alphabet.charAt(a >> 2) + alphabet.charAt(((a & 3) << 4) | (b >> 4));
    if (i + 1 < bytes.length) result += alphabet.charAt(((b & 15) << 2) | (c >> 6));
    else if (padding) result += '=';
    if (i + 2 < bytes.length) result += alphabet.charAt(c & 63);
    else if (padding) result += '=';
  }
  return result;
}

/** Decode a padded standard Base64 field (server payloads). */
export function decodeStandardBytes(text: string): Uint8Array | null {
  return decodeBytes(text, false, 1);
}

/** Decode canonical base64url; `padding: true` requires padding when the final quantum needs it. */
export function decodeBase64Url(text: string, padding: boolean = false): Uint8Array | null {
  return decodeBytes(text, true, padding ? 1 : 0);
}

/** Validation-only variants for metadata and URL query parameters, never cryptography. */
export function isCanonicalBase64(text: string, padding: boolean = true): boolean {
  return decodeBytes(text, false, padding ? 1 : 0) !== null;
}

export function isCanonicalBase64Url(text: string, padding: boolean = false): boolean {
  return decodeBase64Url(text, padding) !== null;
}

/** Normalize either valid base64url form to unpadded (padding bits must already be zero). */
export function normalizeBase64Url(text: string): string | null {
  if (decodeBase64(text, true) === null) return null;
  let end: number = text.length;
  while (end > 0 && text.charAt(end - 1) === '=') end--;
  return text.slice(0, end);
}
