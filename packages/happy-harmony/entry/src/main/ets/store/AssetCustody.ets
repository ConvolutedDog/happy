// API 15 AssetStoreKit. The Asset secret is a small binary value, never a cache snapshot.
import { asset } from '@kit.AssetStoreKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { AssetCustody } from './KeyVault';

export const MAX_ASSET_SECRET_BYTES: number = 1024;
const MAX_ALIAS_BYTES: number = 256;
const PAGE_SIZE: number = 64;

function isMissing(error: Object): boolean {
  return (error as BusinessError)?.code === asset.ErrorCode.NOT_FOUND;
}

export class HarmonyAssetCustody implements AssetCustody {
  private selector(alias: string): asset.AssetMap {
    const bytes: Uint8Array = new util.TextEncoder().encodeInto(alias);
    if (bytes.length === 0 || bytes.length > MAX_ALIAS_BYTES) throw new Error('secure_storage_invalid_alias');
    const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
    query.set(asset.Tag.ALIAS, bytes);
    return query;
  }

  private async query(query: asset.AssetMap): Promise<asset.AssetMap[]> {
    try {
      return await asset.query(query);
    } catch (error) {
      if (isMissing(error as BusinessError)) return [];
      throw new Error('secure_storage_unavailable');
    }
  }

  private async find(alias: string, type: asset.ReturnType): Promise<asset.AssetMap | null> {
    const query: asset.AssetMap = this.selector(alias);
    query.set(asset.Tag.RETURN_TYPE, type);
    const found: asset.AssetMap[] = await this.query(query);
    if (found.length > 1) throw new Error('secure_storage_ambiguous');
    return found.length === 0 ? null : found[0];
  }

  async read(alias: string): Promise<Uint8Array | null> {
    const found: asset.AssetMap | null = await this.find(alias, asset.ReturnType.ALL);
    if (found === null) return null;
    const blob: asset.Value | undefined = found.get(asset.Tag.SECRET);
    if (!(blob instanceof Uint8Array) || blob.length === 0 || blob.length > MAX_ASSET_SECRET_BYTES) {
      throw new Error('secure_storage_malformed');
    }
    return blob;
  }

  async write(alias: string, value: Uint8Array): Promise<void> {
    if (value.length === 0 || value.length > MAX_ASSET_SECRET_BYTES) throw new Error('secure_storage_size');
    const found: asset.AssetMap | null = await this.find(alias, asset.ReturnType.ATTRIBUTES);
    try {
      if (found === null) {
        const fields: asset.AssetMap = this.selector(alias);
        fields.set(asset.Tag.SECRET, value);
        fields.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
        fields.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
        // IS_PERSISTENT is intentionally unset: it means survive *uninstall*, not app restart.
        fields.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.THROW_ERROR);
        await asset.add(fields);
      } else {
        const changes: asset.AssetMap = new Map<asset.Tag, asset.Value>();
        changes.set(asset.Tag.SECRET, value);
        await asset.update(this.selector(alias), changes);
      }
    } catch (_error) { throw new Error('secure_storage_write_failed'); }

    // A failed readback has an unknown outcome. Never delete what may be the previous good value.
    const verified: Uint8Array | null = await this.read(alias);
    if (verified === null) throw new Error('secure_storage_verify_failed');
    try {
      if (verified.length !== value.length || verified.some((byte: number, i: number): boolean => byte !== value[i])) {
        throw new Error('secure_storage_verify_failed');
      }
    } finally { verified.fill(0); }
  }

  async remove(alias: string): Promise<void> {
    try { await asset.remove(this.selector(alias)); } catch (error) {
      if (!isMissing(error as BusinessError)) throw new Error('secure_storage_delete_failed');
    }
    if (await this.find(alias, asset.ReturnType.ATTRIBUTES) !== null) throw new Error('secure_storage_delete_failed');
  }

  async listAliases(): Promise<string[]> {
    const result: string[] = [];
    for (let offset: number = 0;; offset += PAGE_SIZE) {
      const query: asset.AssetMap = new Map<asset.Tag, asset.Value>();
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ATTRIBUTES);
      query.set(asset.Tag.RETURN_LIMIT, PAGE_SIZE);
      query.set(asset.Tag.RETURN_OFFSET, offset);
      const page: asset.AssetMap[] = await this.query(query);
      for (const row of page) {
        const alias: asset.Value | undefined = row.get(asset.Tag.ALIAS);
        if (!(alias instanceof Uint8Array)) throw new Error('secure_storage_malformed');
        // Other consumers can use binary aliases; our namespaces are strictly ASCII.
        if (alias.every((byte: number): boolean => byte < 128)) {
          result.push(new util.TextDecoder('utf-8', { fatal: true }).decodeToString(alias));
        }
      }
      if (page.length < PAGE_SIZE) return result;
    }
  }
}
