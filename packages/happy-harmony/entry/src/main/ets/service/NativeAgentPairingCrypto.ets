import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { nacl, NaclApi } from '@happy/nacl';
import { AgentPairingPrimitives } from './AgentPairingCrypto';
import { OAuthCrypto } from './OAuthWire';

export class NativeAgentPairingCrypto implements AgentPairingPrimitives, OAuthCrypto {
  private readonly api: NaclApi;
  constructor(api: NaclApi = nacl) { this.api = api; }

  random(length: number): Uint8Array { return this.api.random(length); }
  scalarMult(secret: Uint8Array, publicKey: Uint8Array): Uint8Array {
    return this.api.scalarMult(secret, publicKey);
  }
  scalarMultBase(secret: Uint8Array): Uint8Array { return this.api.scalarMultBase(secret); }

  sha256(data: Uint8Array): Uint8Array {
    const digest: cryptoFramework.Md = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data });
    return digest.digestSync().data;
  }

  hmacSha256(key: Uint8Array, data: Uint8Array): Uint8Array {
    // Both protocol HKDF stages and role MACs use exactly 32-byte keys.
    const sym: cryptoFramework.SymKey = cryptoFramework.createSymKeyGenerator('HMAC')
      .convertKeySync({ data: key });
    try {
      const mac: cryptoFramework.Mac = cryptoFramework.createMac('SHA256');
      mac.initSync(sym);
      mac.updateSync({ data });
      return mac.doFinalSync().data;
    } finally { sym.clearMem(); }
  }
}
