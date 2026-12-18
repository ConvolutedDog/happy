export interface NaclKeyPair {
  readonly publicKey: Uint8Array;
  readonly secretKey: Uint8Array;
}

export interface NaclApi {
  random(length: number): Uint8Array;
  sha512(message: Uint8Array): Uint8Array;
  hmacSha512(key: Uint8Array, message: Uint8Array): Uint8Array;

  /** 32-byte seed; secretKey is the first 32 SHA-512 bytes, before clamping. */
  boxSeedKeypair(seed: Uint8Array): NaclKeyPair;
  boxKeypair(): NaclKeyPair;
  scalarMult(secretKey: Uint8Array, peerPublicKey: Uint8Array): Uint8Array;
  scalarMultBase(secretKey: Uint8Array): Uint8Array;

  /** Returns MAC (16 bytes) || ciphertext. */
  boxEasy(message: Uint8Array, nonce: Uint8Array, peerPublicKey: Uint8Array, secretKey: Uint8Array): Uint8Array;
  /** Throws ERR_CRYPTO_INVALID if authentication/key agreement fails. */
  boxOpen(sealed: Uint8Array, nonce: Uint8Array, peerPublicKey: Uint8Array, secretKey: Uint8Array): Uint8Array;
  secretboxEasy(message: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array;
  /** Throws ERR_CRYPTO_INVALID if authentication fails. */
  secretboxOpen(sealed: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array;

  /** 32-byte seed; secretKey is seed || publicKey (64 bytes). */
  signSeedKeypair(seed: Uint8Array): NaclKeyPair;
  signDetached(message: Uint8Array, secretKey: Uint8Array): Uint8Array;
  signVerify(message: Uint8Array, signature: Uint8Array, publicKey: Uint8Array): boolean;
}

declare const nacl: NaclApi;
export default nacl;
