// Credentials stay in Asset. Ordinary storage sees only the server origin and authenticated cache ciphertext.
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { url, util } from '@kit.ArkTS';
import { CachedAccount, NativeAccountPersistence, NativeCredentials } from './NativeAccountAccess';
import { AssetCustody } from '../store/KeyVault';
import { HarmonyAssetCustody, MAX_ASSET_SECRET_BYTES } from '../store/AssetCustody';
import { AccountCacheFile } from '../store/AccountCacheFile';
import { parse, stringify } from './JsonAdapter';
import { JsonRecord, JsonValue } from '@happy/wire';

const SERVER_KEY: string = 'happy.server';
const CREDENTIAL_PREFIX: string = 'happy-harmony.credentials.v1.';
const ACTIVE: string = CREDENTIAL_PREFIX + 'active';
const LEGACY_CACHE: string = 'happy-harmony.cache.v1.';
const STORE_VERSION: number = 1;
const CREDENTIAL_HEADER: string = 'happy-credentials-v1:';

// Every instance (including a recreated Ability) uses the same process-local queue for these fixed aliases/files.
let tail: Promise<void> = Promise.resolve();
function serial<T>(work: () => Promise<T>): Promise<T> {
  const result: Promise<T> = tail.then(work);
  tail = result.then((): void => {}, (): void => {});
  return result;
}

function readRecord(text: string, error: string): JsonRecord {
  // JSON parser/validator errors can quote the input; never expose them at the storage boundary.
  try {
    const value: JsonValue = parse(text);
    if (value !== null && typeof value === 'object' && !Array.isArray(value)) return value as JsonRecord;
  } catch (_error) {}
  throw new Error(error);
}
function encodeRecord(value: Object, error: string): string {
  try { return stringify(value); } catch (_error) { throw new Error(error); }
}
function checkAccount(accountId: string): void {
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(accountId)) throw new Error('invalid_account');
}
function checkServer(server: string): void {
  try {
    const parsed: url.URL = url.URL.parseURL(server);
    const loopback: boolean = parsed.hostname === 'localhost' || parsed.hostname === '127.0.0.1' || parsed.hostname === '[::1]';
    // Preferences may only contain an origin, never URL userinfo, paths or query/fragment data.
    if ((parsed.protocol === 'https:' || (parsed.protocol === 'http:' && loopback)) && parsed.origin === server) return;
  } catch (_error) {}
  throw new Error('invalid_server');
}
function parseCache(raw: string, accountId: string): CachedAccount {
  const row: JsonRecord = readRecord(raw, 'cache_corrupt');
  if (row['version'] !== STORE_VERSION || row['accountId'] !== accountId || !Array.isArray(row['sessions']) || !Array.isArray(row['chats']) ||
    !Array.isArray(row['activity']) || !Array.isArray(row['outbox']) || typeof row['lastSeq'] !== 'number' ||
    !Number.isSafeInteger(row['lastSeq']) || row['lastSeq'] < 0) throw new Error('cache_corrupt');
  return row as Object as CachedAccount;
}

export class HarmonyPreferences {
  static async open(context: common.Context): Promise<preferences.Preferences> {
    return await preferences.getPreferences(context, 'happy-server');
  }
  static async getServer(store: preferences.Preferences): Promise<string | null> {
    const value: preferences.ValueType = await store.get(SERVER_KEY, '');
    if (typeof value !== 'string') throw new Error('preferences_corrupt');
    if (value === '') return null;
    checkServer(value);
    return value;
  }
  static async saveServer(store: preferences.Preferences, value: string): Promise<void> {
    checkServer(value);
    try {
      await store.put(SERVER_KEY, value);
      await store.flush();
      if (await store.get(SERVER_KEY, '') === value) return;
    } catch (_error) {}
    throw new Error('preferences_write_failed');
  }
}

export class NativeAccountStore implements NativeAccountPersistence {
  private legacyCleaned: boolean = false;
  private readonly server: preferences.Preferences;
  private readonly custody: AssetCustody;
  private readonly cache: AccountCacheFile;
  private constructor(server: preferences.Preferences, custody: AssetCustody, cache: AccountCacheFile) {
    this.server = server;
    this.custody = custody;
    this.cache = cache;
  }

  static async open(context: common.Context): Promise<NativeAccountStore> {
    const server: preferences.Preferences = await HarmonyPreferences.open(context);
    const custody: AssetCustody = new HarmonyAssetCustody();
    return new NativeAccountStore(server, custody, new AccountCacheFile(context.filesDir, custody));
  }

  private async readAssetText(alias: string): Promise<string | null> {
    const raw: Uint8Array | null = await this.custody.read(alias);
    if (raw === null) return null;
    try { return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(raw); }
    catch (_error) { throw new Error('secure_storage_malformed'); }
    finally { raw.fill(0); }
  }

  private async lookupCredentials(): Promise<NativeCredentials | null> {
    const raw: string | null = await this.readAssetText(ACTIVE);
    if (raw === null) return null;
    if (!raw.startsWith(CREDENTIAL_HEADER)) throw new Error('credentials_corrupt');
    const row: JsonRecord = readRecord(raw.slice(CREDENTIAL_HEADER.length), 'credentials_corrupt');
    const accountId: JsonValue | undefined = row['accountId'];
    const serverUrl: JsonValue | undefined = row['serverUrl'];
    const token: JsonValue | undefined = row['token'];
    const secret: JsonValue | undefined = row['secret'];
    if (row['v'] !== STORE_VERSION || typeof accountId !== 'string' || typeof serverUrl !== 'string' ||
      typeof token !== 'string' || token.length === 0 || typeof secret !== 'string' || secret.length === 0) {
      throw new Error('credentials_corrupt');
    }
    checkAccount(accountId);
    checkServer(serverUrl);
    return { accountId: accountId, serverUrl: serverUrl, token: token, secret: secret };
  }

  // v1 wrote duplicate credentials and could strand unpublished cache generations. Enumerate attributes
  // only so logout can clean those aliases without trusting or decoding an index. Never remove other app assets.
  private async cleanupLegacy(): Promise<void> {
    if (this.legacyCleaned) return;
    let failed: boolean = false;
    const aliases: string[] = await this.custody.listAliases();
    for (const alias of aliases) {
      if (alias === 'happy-harmony.account.v1' || (alias.startsWith(CREDENTIAL_PREFIX) && alias !== ACTIVE) ||
        alias.startsWith(LEGACY_CACHE)) {
        try { await this.custody.remove(alias); } catch (_error) { failed = true; }
      }
    }
    if (failed) throw new Error('legacy_storage_cleanup_failed');
    this.legacyCleaned = true;
  }

  private async retire(): Promise<void> {
    // Remove the resume pointer first; if interrupted, a missing pointer must not make any cache reusable.
    let failed: boolean = false;
    try { await this.custody.remove(ACTIVE); } catch (_error) { failed = true; }
    try { await this.cache.clear(); } catch (_error) { failed = true; }
    try { await this.cleanupLegacy(); } catch (_error) { failed = true; }
    if (failed) throw new Error('account_delete_failed');
  }

  saveCredentials(accountId: string, serverUrl: string, token: string, secret: string): Promise<void> {
    return serial(async (): Promise<void> => {
      checkAccount(accountId);
      checkServer(serverUrl);
      if (token.length === 0 || secret.length === 0) throw new Error('invalid_credentials');
      const fields: JsonRecord = { 'v': STORE_VERSION, 'accountId': accountId, 'serverUrl': serverUrl, 'token': token, 'secret': secret };
      const bytes: Uint8Array = new util.TextEncoder().encodeInto(CREDENTIAL_HEADER + encodeRecord(fields as Object, 'invalid_credentials'));
      try {
        if (bytes.length > MAX_ASSET_SECRET_BYTES) throw new Error('credentials_too_large');
        const current: NativeCredentials | null = await this.lookupCredentials();
        if (current === null || current.accountId !== accountId || current.serverUrl !== serverUrl) await this.retire();
        await this.custody.write(ACTIVE, bytes);
      } finally { bytes.fill(0); }
    });
  }

  loadCredentials(): Promise<NativeCredentials | null> {
    return serial(async (): Promise<NativeCredentials | null> => {
      const current: NativeCredentials | null = await this.lookupCredentials();
      if (current === null) await this.retire(); // finish a logout interrupted after dropping ACTIVE
      return current;
    });
  }
  clearCredentials(): Promise<void> { return serial((): Promise<void> => this.retire()); }

  saveServer(serverUrl: string): Promise<void> {
    return serial(async (): Promise<void> => {
      checkServer(serverUrl);
      const current: NativeCredentials | null = await this.lookupCredentials();
      if (current !== null && current.serverUrl !== serverUrl) await this.retire();
      await HarmonyPreferences.saveServer(this.server, serverUrl);
    });
  }
  loadServer(): Promise<string | null> { return serial((): Promise<string | null> => HarmonyPreferences.getServer(this.server)); }

  saveCache(accountId: string, value: CachedAccount): Promise<void> {
    return serial(async (): Promise<void> => {
      checkAccount(accountId);
      if (value.accountId !== accountId || value.version !== STORE_VERSION) throw new Error('cache_account_mismatch');
      const current: NativeCredentials | null = await this.lookupCredentials();
      if (current === null || current.accountId !== accountId) throw new Error('cache_account_inactive');
      const raw: string = encodeRecord(value as Object, 'invalid_cache');
      parseCache(raw, accountId);
      try {
        await this.cache.save(accountId, current.serverUrl, raw);
      } catch (error) {
        if (!(error instanceof Error) || error.message !== 'cache_too_large' || value.chats.length === 0) throw error as Error;
        // History can be fetched again. A long conversation must not crowd pending sends out of durable storage.
        const recoverable: CachedAccount = {
          version: value.version, accountId: value.accountId, lastSeq: value.lastSeq,
          sessionsUpdatedAt: value.sessionsUpdatedAt, sessionsFullAt: value.sessionsFullAt,
          sessions: value.sessions, chats: [], activity: value.activity, outbox: value.outbox
        };
        await this.cache.save(accountId, current.serverUrl, encodeRecord(recoverable, 'invalid_cache'));
      }
      await this.cleanupLegacy();
    });
  }

  loadCache(accountId: string): Promise<CachedAccount | null> {
    return serial(async (): Promise<CachedAccount | null> => {
      if (accountId === '') return null;
      checkAccount(accountId);
      const current: NativeCredentials | null = await this.lookupCredentials();
      if (current === null || current.accountId !== accountId) return null;
      // v1 snapshots (including outbox) had no server binding. Refetch rather than attribute them to
      // the active server after an account ID is reused on another server. The v1 credential remains usable.
      await this.cleanupLegacy();
      const raw: string | null = await this.cache.load(accountId, current.serverUrl);
      return raw === null ? null : parseCache(raw, accountId);
    });
  }

  clearAccount(accountId: string, keepServer: string): Promise<void> {
    return serial(async (): Promise<void> => {
      // Empty means there is no in-memory identity to match. It must also work before first login
      // and can clear corrupt credentials without reading them.
      if (accountId !== '') {
        checkAccount(accountId);
        const current: NativeCredentials | null = await this.lookupCredentials();
        if (current !== null && current.accountId !== accountId) return;
      }
      await this.retire();
      if (keepServer !== '') await HarmonyPreferences.saveServer(this.server, keepServer);
    });
  }
}

/** Entry point for the app's context owner. No module-scope context or logging of protected values. */
export async function createNativeAccountStore(context: common.Context): Promise<NativeAccountStore> {
  return await NativeAccountStore.open(context);
}
