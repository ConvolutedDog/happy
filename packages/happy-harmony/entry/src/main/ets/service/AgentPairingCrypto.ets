// Happy Protocol V2, contact confirmation; matched against the official Android/daemon vectors.
import { utf8Bytes } from './JsonAdapter';

const Label: string = 'happy-mobile-pair-v1';
const EmojiTableSize: number = 333;

export interface AgentPairingPrimitives {
  random(length: number): Uint8Array;
  scalarMult(secret: Uint8Array, publicKey: Uint8Array): Uint8Array;
  scalarMultBase(secret: Uint8Array): Uint8Array;
  sha256(data: Uint8Array): Uint8Array;
  hmacSha256(key: Uint8Array, data: Uint8Array): Uint8Array;
}

function combine(fields: Uint8Array[]): Uint8Array {
  const size: number = fields.reduce((total: number, field: Uint8Array): number => total + field.length, 0);
  const joined: Uint8Array = new Uint8Array(size);
  let at: number = 0;
  for (const field of fields) { joined.set(field, at); at += field.length; }
  return joined;
}

function lengthPrefix(size: number): Uint8Array {
  return new Uint8Array([size >>> 24, size >>> 16, size >>> 8, size]);
}

export function pairingEmojiIndices(hash: Uint8Array): number[] {
  if (hash.length !== 32) return [];
  const indices: number[] = [];
  for (let offset: number = 0; offset < 32; offset += 8) {
    let value: number = hash[offset] & 127;
    for (let i: number = 1; i < 8; i++) value = (value * 256 + hash[offset + i]) % EmojiTableSize;
    indices.push(value);
  }
  return indices;
}

export class AgentPairingSecrets {
  private cleared: boolean = false;
  private readonly primitives: AgentPairingPrimitives;
  readonly transcriptHash: Uint8Array;
  private readonly emojiKey: Uint8Array;
  private readonly confirmKey: Uint8Array;
  private readonly deviceKey: Uint8Array;

  constructor(primitives: AgentPairingPrimitives, transcriptHash: Uint8Array,
    emojiKey: Uint8Array, confirmKey: Uint8Array, deviceKey: Uint8Array) {
    this.primitives = primitives;
    this.transcriptHash = transcriptHash;
    this.emojiKey = emojiKey;
    this.confirmKey = confirmKey;
    this.deviceKey = deviceKey;
  }

  indices(): number[] {
    this.requireActive();
    const hash: Uint8Array = this.primitives.sha256(this.emojiKey);
    try { return pairingEmojiIndices(hash); } finally { hash.fill(0); }
  }

  mobileProof(): Uint8Array { this.requireActive(); return this.mac('mobile'); }

  acceptDaemonProof(proof: Uint8Array): Uint8Array | null {
    this.requireActive();
    if (proof.length !== 32) return null;
    const expected: Uint8Array = this.mac('daemon');
    let mismatch: number = 0;
    for (let i: number = 0; i < expected.length; i++) mismatch |= expected[i] ^ proof[i];
    expected.fill(0);
    return mismatch === 0 ? this.deviceKey.slice() : null;
  }

  clear(): void {
    this.cleared = true;
    this.transcriptHash.fill(0);
    this.emojiKey.fill(0);
    this.confirmKey.fill(0);
    this.deviceKey.fill(0);
  }

  private requireActive(): void { if (this.cleared) throw new Error('agent_pair_cancelled'); }

  private mac(role: string): Uint8Array {
    const input: Uint8Array = combine([utf8Bytes(role), this.transcriptHash]);
    try { return this.primitives.hmacSha256(this.confirmKey, input); }
    finally { input.fill(0); }
  }
}

export class AgentPairingExchange {
  private readonly primitives: AgentPairingPrimitives;
  private readonly secret: Uint8Array;
  private consumed: boolean = false;
  readonly publicKey: Uint8Array;
  readonly nonce: Uint8Array;
  readonly commitment: Uint8Array;

  constructor(primitives: AgentPairingPrimitives, secret?: Uint8Array, nonce?: Uint8Array) {
    this.primitives = primitives;
    this.secret = secret?.slice() ?? primitives.random(32);
    this.nonce = nonce?.slice() ?? primitives.random(32);
    if (this.secret.length !== 32 || this.nonce.length !== 32) {
      this.secret.fill(0);
      throw new Error('agent_pair_invalid_material');
    }
    try {
      this.publicKey = primitives.scalarMultBase(this.secret);
      this.commitment = primitives.sha256(combine([utf8Bytes(Label + '/commit'), this.publicKey, this.nonce]));
    } catch (error) {
      this.secret.fill(0);
      throw error as Error;
    }
  }

  derive(daemonKey: Uint8Array, daemonNonce: Uint8Array, token: Uint8Array, address: string, port: number): AgentPairingSecrets | null {
    if (this.consumed || daemonKey.length !== 32 || daemonNonce.length !== 32 || token.length !== 32 ||
      !Number.isInteger(port) || port < 1 || port > 65535) return null;
    const shared: Uint8Array = this.primitives.scalarMult(this.secret, daemonKey);
    this.clear();
    let extracted: Uint8Array | null = null;
    try {
      if (shared.length !== 32 || !shared.some((byte: number): boolean => byte !== 0)) return null;
      const fields: Uint8Array[] = [token, this.commitment, this.publicKey, daemonKey, this.nonce, daemonNonce,
        utf8Bytes(address), new Uint8Array([port >>> 8, port])];
      const frame: Uint8Array[] = [utf8Bytes(Label)];
      for (const field of fields) frame.push(lengthPrefix(field.length), field);
      const transcript: Uint8Array = combine(frame);
      let hash: Uint8Array;
      try { hash = this.primitives.sha256(transcript); }
      finally { transcript.fill(0); }
      extracted = this.primitives.hmacSha256(hash, shared);
      return new AgentPairingSecrets(this.primitives, hash, this.expand(extracted, 'emoji'),
        this.expand(extracted, 'confirm'), this.expand(extracted, 'device-token'));
    } finally { shared.fill(0); extracted?.fill(0); }
  }

  clear(): void { this.consumed = true; this.secret.fill(0); }

  private expand(key: Uint8Array, purpose: string): Uint8Array {
    return this.primitives.hmacSha256(key, combine([utf8Bytes(Label + ' ' + purpose), new Uint8Array([1])]));
  }
}
