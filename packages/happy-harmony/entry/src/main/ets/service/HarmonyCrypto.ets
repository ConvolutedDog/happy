import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { nacl, NaclApi } from '@happy/nacl';
import { CryptoPrimitives, Pair } from './Boundaries';
import { RelayAttachmentCrypto } from './RelayAttachments';

const TAG_SIZE: number = 16;
const IV_SIZE: number = 12;

/** NaCl/HMAC through the HAR; AES-GCM through the system cipher, with Happy's ciphertext || tag layout. */
export class HarmonyCrypto implements CryptoPrimitives, RelayAttachmentCrypto {
  private readonly api: NaclApi;
  constructor(api: NaclApi = nacl) { this.api = api; }

  random(length: number): Uint8Array { return this.api.random(length); }
  boxSeedKeypair(seed: Uint8Array): Pair { return this.api.boxSeedKeypair(seed); }
  boxKeypair(): Pair { return this.api.boxKeypair(); }
  boxEasy(message: Uint8Array, nonce: Uint8Array, pk: Uint8Array, sk: Uint8Array): Uint8Array {
    return this.api.boxEasy(message, nonce, pk, sk);
  }
  boxOpenEasy(sealed: Uint8Array, nonce: Uint8Array, pk: Uint8Array, sk: Uint8Array): Uint8Array | null {
    try { return this.api.boxOpen(sealed, nonce, pk, sk); } catch (_e) { return null; }
  }
  signSeedKeypair(seed: Uint8Array): Pair { return this.api.signSeedKeypair(seed); }
  signDetached(message: Uint8Array, sk: Uint8Array): Uint8Array { return this.api.signDetached(message, sk); }
  hmacSha512(key: Uint8Array, message: Uint8Array): Uint8Array { return this.api.hmacSha512(key, message); }
  secretboxEasy(message: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array {
    return this.api.secretboxEasy(message, nonce, key);
  }
  secretboxOpen(sealed: Uint8Array, nonce: Uint8Array, key: Uint8Array): Uint8Array {
    return this.api.secretboxOpen(sealed, nonce, key);
  }

  aesSeal(key: Uint8Array, nonce: Uint8Array, plaintext: Uint8Array): Uint8Array | null {
    return this.aes(key, nonce, plaintext, null);
  }

  aesOpen(key: Uint8Array, nonce: Uint8Array, sealed: Uint8Array): Uint8Array | null {
    if (sealed.length < TAG_SIZE) return null;
    const tagOffset: number = sealed.length - TAG_SIZE;
    return this.aes(key, nonce, sealed.subarray(0, tagOffset), sealed.subarray(tagOffset));
  }

  private aes(key: Uint8Array, nonce: Uint8Array, input: Uint8Array, tag: Uint8Array | null): Uint8Array | null {
    if (key.length !== 32 || nonce.length !== IV_SIZE) return null;
    let sym: cryptoFramework.SymKey | null = null;
    try {
      sym = cryptoFramework.createSymKeyGenerator('AES256').convertKeySync({ data: key });
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      const parameters: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: nonce },
        aad: { data: new Uint8Array(0) },
        authTag: { data: tag ?? new Uint8Array(TAG_SIZE) }
      };
      cipher.initSync(tag === null ? cryptoFramework.CryptoMode.ENCRYPT_MODE : cryptoFramework.CryptoMode.DECRYPT_MODE,
        sym, parameters);
      // An empty ciphertext must still authenticate its tag via doFinalSync.
      const blob: cryptoFramework.DataBlob | null = cipher.doFinalSync(input.length === 0 ? null : { data: input });
      const expected: number = input.length + (tag === null ? TAG_SIZE : 0);
      if (blob === null) return expected === 0 ? new Uint8Array(0) : null;
      return blob.data.length === expected ? blob.data : null;
    } catch (_e) {
      return null;
    } finally { sym?.clearMem(); }
  }
}
