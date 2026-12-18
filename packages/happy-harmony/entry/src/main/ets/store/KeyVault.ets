// HarmonyOS native vault contracts. This file contains no fake storage and no plaintext fallback.
// AssetStoreKit holds the credentials and the independent key for encrypted account snapshots.
export interface SecureWipe { wipe(): void }
export interface SecurePreferences {
  get(key: string): Promise<string | null>;
  put(key: string, value: string): Promise<void>;
  remove(key: string): Promise<void>;
  list(prefix: string): Promise<string[]>;
}
export interface NativeVaultKey {
  seal(iv: Uint8Array, value: Uint8Array, aad: Uint8Array): Promise<Uint8Array>;
  open(iv: Uint8Array, sealed: Uint8Array, aad: Uint8Array): Promise<Uint8Array | null>;
  /** Removes an installation key from HUKS. Must fail if key removal fails, not swallow security errors. */
  destroy(): Promise<void>;
}
/** Byte-oriented custody; aliases and migration enumeration never carry credential values. */
export interface AssetCustody {
  read(alias: string): Promise<Uint8Array | null>;
  write(alias: string, value: Uint8Array): Promise<void>;
  remove(alias: string): Promise<void>;
  listAliases(): Promise<string[]>;
}
export interface RandomSource { random(length: number): Uint8Array }
export interface VaultEnvelope { readonly v: number; readonly iv: Uint8Array; readonly c: Uint8Array }
export interface VaultCodec { seal(key: NativeVaultKey, scope: string, id: string, value: Uint8Array, generation: number): Promise<VaultEnvelope>; open(key: NativeVaultKey, scope: string, id: string, envelope: VaultEnvelope, generation: number): Promise<Uint8Array | null> }
export interface VaultEnvelopeFields { readonly version: number; readonly generation: number; readonly nonce: string; readonly ciphertext: string; readonly aad: string }
export function validateEnvelopeFields(value: Object | null): VaultEnvelopeFields | null {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return null;
  const row: Record<string, Object> = value as Record<string, Object>;
  if (row['v'] !== 1 || typeof row['g'] !== 'number' || !Number.isSafeInteger(row['g']) || typeof row['iv'] !== 'string' || typeof row['c'] !== 'string' || typeof row['aad'] !== 'string') return null;
  return { version: 1, generation: row['g'] as number, nonce: row['iv'], ciphertext: row['c'], aad: row['aad'] };
}
