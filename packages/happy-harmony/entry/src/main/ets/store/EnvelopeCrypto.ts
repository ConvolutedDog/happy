// Host-only seam for EncryptedStore; NOT shipped in the Harmony build.
export interface CryptoPrimitives {
  random(length: number): Uint8Array;
  hkdf(key: Uint8Array, info: string): Uint8Array;
  utf8(value: string): Uint8Array;
  fromUtf8(value: Uint8Array): string | null;
  aesSeal(key: Uint8Array, nonce: Uint8Array, value: Uint8Array, aad: Uint8Array): Uint8Array;
  aesOpen(key: Uint8Array, nonce: Uint8Array, value: Uint8Array, aad: Uint8Array): Uint8Array | null;
}
export class Pool { static encode(bytes: Uint8Array): string { return Buffer.from(bytes).toString('base64'); } }

