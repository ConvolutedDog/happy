import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { AssetCustody } from './KeyVault';

const KEY_ALIAS: string = 'happy-harmony.cache.v2.key';
const FILE_NAME: string = 'happy-account-cache-v2';
const KEY_BYTES: number = 32;
const IV_BYTES: number = 12;
const TAG_BYTES: number = 16;
const FORMAT_VERSION: number = 2;
const HEADER_BYTES: number = 1 + IV_BYTES + TAG_BYTES;
const SNAPSHOT_BYTES: number = 4 * 1024 * 1024;
const MISSING_FILE: number = 13900002;

function utf8(value: string): Uint8Array { return new util.TextEncoder().encodeInto(value); }
function blob(value: Uint8Array): cryptoFramework.DataBlob { return { data: value }; }

export interface EncryptedFileNamespace {
  readonly fileName: string;
  readonly keyAlias: string;
}

// One private file plus staging, with the key held only in Asset. Calls run under the account store queue.
export class AccountCacheFile {
  private readonly path: string;
  private readonly staging: string;
  private readonly directory: string;
  private readonly custody: AssetCustody;
  private readonly namespace: EncryptedFileNamespace;
  constructor(directory: string, custody: AssetCustody,
    namespace: EncryptedFileNamespace = { fileName: FILE_NAME, keyAlias: KEY_ALIAS }) {
    this.directory = directory;
    this.custody = custody;
    this.namespace = namespace;
    this.path = directory + '/' + namespace.fileName;
    this.staging = this.path + '.pending';
  }

  private params(account: string, server: string, iv: Uint8Array, tag: Uint8Array): cryptoFramework.GcmParamsSpec {
    return {
      algName: 'GcmParamsSpec',
      iv: blob(iv),
      aad: blob(utf8(JSON.stringify([this.namespace.fileName, account, server]))),
      authTag: blob(tag)
    };
  }

  private async openKey(create: boolean): Promise<cryptoFramework.SymKey> {
    const stored: Uint8Array | null = await this.custody.read(this.namespace.keyAlias);
    if (stored === null && !create) throw new Error('cache_key_missing');
    const raw: Uint8Array = stored === null ? (await cryptoFramework.createRandom().generateRandom(KEY_BYTES)).data : stored;
    try {
      if (raw.length !== KEY_BYTES) throw new Error('cache_key_invalid');
      if (stored === null) await this.custody.write(this.namespace.keyAlias, raw);
      return await cryptoFramework.createSymKeyGenerator('AES256').convertKey(blob(raw));
    } finally { raw.fill(0); }
  }

  async save(account: string, server: string, snapshot: string): Promise<void> {
    const plain: Uint8Array = utf8(snapshot);
    let key: cryptoFramework.SymKey | null = null;
    let sealed: Uint8Array;
    try {
      if (plain.length === 0 || plain.length > SNAPSHOT_BYTES) throw new Error('cache_too_large');
      key = await this.openKey(true);
      const iv: Uint8Array = (await cryptoFramework.createRandom().generateRandom(IV_BYTES)).data;
      if (iv.length !== IV_BYTES) throw new Error('cache_iv_invalid');
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key,
        this.params(account, server, iv, new Uint8Array(TAG_BYTES)));
      const encrypted: cryptoFramework.DataBlob = await cipher.update(blob(plain));
      const tag: cryptoFramework.DataBlob = await cipher.doFinal(null);
      if (encrypted === null || encrypted.data.length !== plain.length || tag === null || tag.data.length !== TAG_BYTES) {
        throw new Error('cache_seal_failed');
      }
      sealed = new Uint8Array(HEADER_BYTES + encrypted.data.length);
      sealed[0] = FORMAT_VERSION;
      sealed.set(iv, 1);
      sealed.set(tag.data, 1 + IV_BYTES);
      sealed.set(encrypted.data, HEADER_BYTES);
    } finally {
      plain.fill(0);
      if (key !== null) key.clearMem();
    }
    await this.replace(sealed);
  }

  async load(account: string, server: string): Promise<string | null> {
    const sealed: Uint8Array | null = await this.read();
    if (sealed === null) return null;
    if (sealed[0] !== FORMAT_VERSION) throw new Error('cache_envelope_invalid');
    const key: cryptoFramework.SymKey = await this.openKey(false);
    let plain: cryptoFramework.DataBlob | null = null;
    try {
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM|NoPadding');
      await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key,
        this.params(account, server, sealed.slice(1, 1 + IV_BYTES), sealed.slice(1 + IV_BYTES, HEADER_BYTES)));
      plain = await cipher.update(blob(sealed.subarray(HEADER_BYTES)));
      // Do not decode/use unauthenticated output returned by update.
      const remainder: cryptoFramework.DataBlob | null = await cipher.doFinal(null);
      if ((remainder !== null && remainder.data.length !== 0) || plain === null ||
        plain.data.length !== sealed.length - HEADER_BYTES) throw new Error('cache_open_failed');
      return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(plain.data);
    } catch (_error) {
      throw new Error('cache_open_failed');
    } finally {
      if (plain !== null) plain.data.fill(0);
      key.clearMem();
    }
  }

  private async read(): Promise<Uint8Array | null> {
    let file: fileIo.File;
    try { file = await fileIo.open(this.path, fileIo.OpenMode.READ_ONLY); }
    catch (error) {
      if ((error as BusinessError)?.code === MISSING_FILE) return null;
      throw new Error('cache_read_failed');
    }
    try {
      const info: fileIo.Stat = await fileIo.stat(file.fd);
      if (!info.isFile() || info.size <= HEADER_BYTES || info.size > HEADER_BYTES + SNAPSHOT_BYTES) {
        throw new Error('cache_envelope_invalid');
      }
      const value: Uint8Array = new Uint8Array(info.size);
      let offset: number = 0;
      while (offset < value.length) {
        const segment: ArrayBuffer = new ArrayBuffer(value.length - offset);
        const count: number = await fileIo.read(file.fd, segment, { offset: offset });
        if (count <= 0) throw new Error('cache_read_failed');
        value.set(new Uint8Array(segment, 0, count), offset);
        offset += count;
      }
      return value;
    } finally { await fileIo.close(file); }
  }

  private async syncDirectory(): Promise<void> {
    const directory: fileIo.File = await fileIo.open(this.directory, fileIo.OpenMode.READ_ONLY);
    try { await fileIo.fsync(directory.fd); } finally { await fileIo.close(directory); }
  }

  private async replace(value: Uint8Array): Promise<void> {
    try {
      const file: fileIo.File = await fileIo.open(this.staging,
        fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        let offset: number = 0;
        while (offset < value.length) {
          const count: number = await fileIo.write(file.fd, value.slice(offset).buffer, { offset: offset });
          if (count <= 0) throw new Error('cache_write_failed');
          offset += count;
        }
        await fileIo.fsync(file.fd);
      } finally { await fileIo.close(file); }
      await fileIo.rename(this.staging, this.path);
      await this.syncDirectory();
    } catch (_error) {
      // On failure or process death the staging file is ciphertext and never a read candidate.
      throw new Error('cache_write_failed');
    }
  }

  private async unlink(path: string): Promise<void> {
    try { await fileIo.unlink(path); }
    catch (error) {
      if ((error as BusinessError)?.code !== MISSING_FILE) throw new Error('cache_delete_failed');
    }
  }

  async clear(): Promise<void> {
    let failed: boolean = false;
    try { await this.custody.remove(this.namespace.keyAlias); } catch (_error) { failed = true; }
    try { await this.unlink(this.path); } catch (_error) { failed = true; }
    try { await this.unlink(this.staging); } catch (_error) { failed = true; }
    // Sync even if a previous attempt unlinked both files but failed to sync the directory.
    try { await this.syncDirectory(); } catch (_error) { failed = true; }
    if (failed) throw new Error('cache_delete_failed');
  }
}
