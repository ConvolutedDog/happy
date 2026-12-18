// Host-verified storage envelope. This file is NOT shipped by the Harmony build: it uses node:crypto's AES-GCM/HKDF.
// Android/upstream cipher layout reference happy-android/crypto/.../Aes256Gcm.kt (MIT); this envelope is app storage, not wire protocol.
import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from 'node:crypto';

export interface StoreCrypto {
  random(length: number): Uint8Array;
  hkdf(key: Uint8Array, info: string): Uint8Array;
  utf8(value: string): Uint8Array;
  fromUtf8(value: Uint8Array): string | null;
  aesSeal(key: Uint8Array, nonce: Uint8Array, value: Uint8Array, aad: Uint8Array): Uint8Array;
  aesOpen(key: Uint8Array, nonce: Uint8Array, value: Uint8Array, aad: Uint8Array): Uint8Array | null;
}
export class Pool { static encode(bytes: Uint8Array): string { return Buffer.from(bytes).toString('base64'); } }
export class HostVaultCrypto implements StoreCrypto {
  readonly master: Uint8Array;
  constructor(master: Uint8Array) { if (master.length !== 32) throw new RangeError('invalid_vault_key'); this.master = master.slice(); }
  random(length: number): Uint8Array { return randomBytes(length); }
  hkdf(key: Uint8Array, info: string): Uint8Array { return new Uint8Array(hkdfSync('sha256', key, Buffer.alloc(0), Buffer.from(info), 32)); }
  utf8(value: string): Uint8Array { return Buffer.from(value, 'utf8'); }
  fromUtf8(value: Uint8Array): string | null {
    try { const text = new TextDecoder('utf-8', { fatal: true }).decode(value); return Buffer.from(text, 'utf8').equals(value) ? text : null; }
    catch (_e: unknown) { return null; }
  }
  aesSeal(key: Uint8Array, nonce: Uint8Array, value: Uint8Array, aad: Uint8Array): Uint8Array {
    if (key.length !== 32 || nonce.length !== 12) throw new RangeError('invalid_key_length'); const c = createCipheriv('aes-256-gcm', key, nonce); c.setAAD(aad);
    return new Uint8Array(Buffer.concat([c.update(value), c.final(), c.getAuthTag()]));
  }
  aesOpen(key: Uint8Array, nonce: Uint8Array, value: Uint8Array, aad: Uint8Array): Uint8Array | null {
    if (key.length !== 32 || nonce.length !== 12 || value.length < 16) return null;
    try { const d = createDecipheriv('aes-256-gcm', key, nonce); d.setAAD(aad); d.setAuthTag(value.subarray(value.length - 16));
      return new Uint8Array(Buffer.concat([d.update(value.subarray(0, value.length - 16)), d.final()])); } catch (_e: unknown) { return null; }
  }
}
export class VaultEnvelope {
  constructor(private readonly pool: StoreCrypto) { }
  encrypt(scope: string, id: string, value: string, generation: number): string {
    const key = this.pool.hkdf(this.pool.master, `${scope}/${id}/${generation}`); const iv = this.pool.random(12); if (iv.length !== 12) throw new Error('invalid_iv');
    const pt = this.pool.utf8(value); const sealed = this.pool.aesSeal(key, iv, pt, this.pool.utf8(`happy-harmony/${scope}/${id}/${generation}`)); pt.fill(0); key.fill(0);
    return JSON.stringify({ v: 1, g: generation, iv: Pool.encode(iv), c: Pool.encode(sealed) });
  }
  decrypt(scope: string, id: string, raw: string | null): string | null {
    if (raw === null || raw.length === 0 || raw.length > 16777216) return null;
    let parsed: unknown; try { parsed = JSON.parse(raw); } catch (_e: unknown) { return null; }
    if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) return null;
    const row = parsed as Record<string, unknown>;
    if (row.v !== 1 || typeof row.g !== 'number' || !Number.isSafeInteger(row.g) || row.g < 0 || typeof row.iv !== 'string' || typeof row.c !== 'string') return null;
    const iv = Buffer.from(row.iv, 'base64'); const c = Buffer.from(row.c, 'base64'); if (iv.toString('base64') !== row.iv || c.toString('base64') !== row.c || iv.length !== 12 || c.length < 16) return null;
    const key = this.pool.hkdf(this.pool.master, `${scope}/${id}/${row.g}`); const plain = this.pool.aesOpen(key, iv, new Uint8Array(c), this.pool.utf8(`happy-harmony/${scope}/${id}/${row.g}`)); key.fill(0);
    return plain === null ? null : this.pool.fromUtf8(plain);
  }
}
/** Single safe whole-value cell: native platform owns synchronous atomic write/rename and stable HMAC binding. */
export class EncryptedCell {
  private context: string = '';
  constructor(private readonly readBacking: (key: string) => string | null, private readonly writeBacking: (key: string, value: string) => void, private readonly removeBacking: (key: string) => void,
    private readonly scope: string, private readonly id: string, private readonly envelope: VaultEnvelope) { }
  private readContext(): string | null {
    const tag = this.readBacking(this.id + '/context'); if (tag === null) return null;
    if (this.envelope.decrypt(this.scope, 'context', tag) !== this.id) throw new Error('vault_binding_changed'); return tag;
  }
  read(): string | null { const tag = this.readContext(); if (tag === null) { if (this.readBacking(this.id) !== null) throw new Error('unreadable_vault'); return null; } return this.envelope.decrypt(this.scope, this.id + '/' + tag, this.readBacking(this.id)); }
  write(value: string): void {
    const previous = this.readBacking(this.id); const tag = this.readContext(); if (previous !== null || tag !== null) {
      if (tag === null) throw new Error('vault_binding_changed');
      if (previous !== null && this.envelope.decrypt(this.scope, this.id + '/' + tag, previous) === null) throw new Error('unreadable_vault');
    }
    const context = previous === null ? this.envelope.encrypt(this.scope, 'context', this.id, 0) : tag as string;
    // `context` is independently authenticated; no plaintext account key is persisted alongside this item.
    const sealed = this.envelope.encrypt(this.scope, this.id + '/' + context, value, 0);
    if (previous === null) this.writeBacking(this.id + '/context', context);
    this.writeBacking(this.id, sealed); this.context = context;
  }
  clear(): void { this.removeBacking(this.id); this.removeBacking(this.id + '/context'); this.context = ''; }
}
