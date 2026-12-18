// Wire validation and native persistence contracts used by AppServices. Pure primitive cryptography is imported separately.
import { parse, isRecord, jsonObject, loadRecord, encodeBytesHex, boolRecord, strRecord, numberRecord } from './JsonAdapter';
import { decodeBase64 } from './host';
import { JsonValue, JsonRecord, parseSession, parseSessionPage, parseMessage, parseMessagePage, parseStoredMessages, parseMessageContent, parseUpdate, parseActivity, parseRpcAck } from '@happy/wire';

import { PortableCrypto } from './PortableCrypto';
import type { CryptoPrimitives as HostCrypto, Pair } from './Boundaries';

export function triples(wire: JsonValue): JsonRecord | null { return isRecord(wire) ? wire as JsonRecord : null; }
export class HostAccountAccess {
  constructor() {}
  unwrap(keys: HostKeyStore | null, id: string, wrapped: string): boolean { return keys !== null && keys.unwrap(id, wrapped) !== null; }
  parseSession(value: Object): boolean { const wire: JsonRecord | null = jsonObject(value); if (wire === null) return false; try { return parseSession(wire).id.length > 0; } catch (_e) { return false; } }
  parsePage(value: Object): boolean { const wire: JsonRecord | null = jsonObject(value); if (wire === null) return false; try { return parseSessionPage(wire).sessions.length >= 0; } catch (_e) { return false; } }
  parseMessage(value: Object): boolean { const wire: JsonRecord | null = jsonObject(value); if (wire === null) return false; try { return parseMessage(wire).id.length > 0; } catch (_e) { return false; } }
  parseMessagePage(value: Object): boolean { const wire: JsonRecord | null = jsonObject(value); if (wire === null) return false; try { return parseMessagePage(wire).messages.length >= 0; } catch (_e) { return false; } }
  parseStoredMessages(value: Object): boolean { const wire: JsonRecord | null = jsonObject(value); if (wire === null) return false; try { return parseStoredMessages(wire).messages.length >= 0; } catch (_e) { return false; } }
  parseUpdateRoot(value: Object): JsonRecord | null { const wire: JsonRecord | null = jsonObject(value); if (wire === null) return null; try { parseUpdate(wire); return wire; } catch (_e) { return null; } }
  parseActivity(value: Object | null): boolean { if (value === null) return false; const wire = jsonObject(value); if (wire === null) return false; try { parseActivity(wire); return true; } catch (_e) { return false; } }
  parseMessageContent(value: Object): boolean { const wire = jsonObject(value); if (wire === null) return false; try { parseMessageContent(wire); return true; } catch (_e) { return false; } }
  parseRpcAck(value: Object): boolean { const wire = jsonObject(value); if (wire === null) return false; try { return typeof parseRpcAck(wire).ok === 'boolean'; } catch (_e) { return false; } }
}
export class HostKeyStore {
  readonly contentPk: Uint8Array;
  private readonly secretKey: Uint8Array;
  private master: Uint8Array | null;
  private readonly crypto: HostCrypto;
  constructor(master: Uint8Array, crypto: HostCrypto) {
    this.crypto = crypto;
    if (master.length !== 32) throw new Error('invalid_key'); this.master = master.slice();
    const seed: Uint8Array = PortableCrypto.derive(master, 'Happy EnCoder', ['content'], crypto);
    let pair: Pair;
    try { pair = crypto.boxSeedKeypair(seed); } finally { seed.fill(0); }
    if (pair.publicKey.length !== 32 || pair.secretKey.length !== 32) throw new Error('crypto_primitives');
    this.contentPk = pair.publicKey; this.secretKey = pair.secretKey;
  }
  unwrap(sessionId: string, wire: string): Uint8Array | null {
    const wrapped: Uint8Array | null = decodeBase64(wire); if (wrapped === null || wrapped.length < 73 || wrapped[0] !== 0) return null;
    const key: Uint8Array | null = PortableCrypto.decryptBox(wrapped.slice(1), this.secretKey, this.crypto);
    if (key === null || key.length !== 32) return null; return key;
  }
  secretSnapshotForApproval(): Uint8Array | null { return this.master?.slice() ?? null; }
  clear(): void { this.master?.fill(0); this.master = null; this.secretKey.fill(0); }
}
export interface NativeCredentials { readonly token: string; readonly secret: string; readonly serverUrl: string; readonly accountId: string }
export interface CachedOutbox { localId: string; original: string; sessionId: string; cipher: string; state: string; attempts: number; nextAt: number; error: string; createdAt: number; serverId: string; serverSeq: number }
export interface DurableChat { readonly sessionId: string; readonly messages: ChatMessage[]; readonly hasMoreOlder: boolean; readonly loaded: boolean }
export interface ChatMessage { readonly id: string; readonly seq: number; readonly localId: string; readonly createdAt: number; readonly updatedAt: number; readonly ciphertext: string; plain: string; messageId: string; metadata: string }
export interface ActivityView { readonly id: string; readonly active: boolean; readonly activeAt: number; readonly thinking: boolean }
export interface CachedSession { readonly id: string; seq: number; metadataVersion: number; agentStateVersion: number; updatedAt: number; active: boolean; activeAt: number; metadata: string; agentState: string | null; wrappedKey: string | null; archiveAcceptedAt?: number; createdAt?: number }
export interface CachedChat { readonly sessionId: string; readonly messages: ChatMessage[]; readonly hasMoreOlder: boolean; readonly loaded: boolean }
export interface CachedAccount { readonly version: number; readonly accountId: string; readonly sessions: CachedSession[]; readonly chats: CachedChat[]; readonly activity: ActivityView[]; readonly lastSeq: number; readonly sessionsUpdatedAt?: number; readonly sessionsFullAt?: number; readonly outbox: CachedOutbox[] }
/** All records are authentication/encryption at rest; thrown errors must fail closed (never return plaintext fallback). */
export interface NativeAccountPersistence {
  saveCredentials(accountId: string, serverUrl: string, token: string, secret: string): Promise<void>;
  loadCredentials(): Promise<NativeCredentials | null>;
  clearCredentials(): Promise<void>;
  saveServer(serverUrl: string): Promise<void>;
  loadServer(): Promise<string | null>;
  saveCache(accountId: string, value: CachedAccount): Promise<void>;
  loadCache(accountId: string): Promise<CachedAccount | null>;
  clearAccount(accountId: string, keepServer: string): Promise<void>;
}
export const DefaultServerUrl: string = 'https://api.cluster-fluster.com';
