import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';

export type MihomoSecretName = 'subscription_url' | 'selected_node' | 'selected_profile';

function assetAlias(name: MihomoSecretName): string {
  if (name === 'selected_profile') {
    return 'clashbrowser.mihomo.selected-profile.v1';
  }
  return name === 'subscription_url' ?
    'clashbrowser.mihomo.subscription.v1' : 'clashbrowser.mihomo.selected-node.v1';
}

const MAX_ASSET_SECRET_BYTES: number = 1024;

export class MihomoSecureStorageService {
  private encoder: util.TextEncoder = new util.TextEncoder();

  async read(name: MihomoSecretName): Promise<string | undefined> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, this.encoder.encodeInto(assetAlias(name)));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const rows = await asset.query(query);
      if (rows.length === 0) {
        return undefined;
      }
      if (rows.length !== 1) {
        throw new Error('Secure storage record is ambiguous.');
      }
      const secret = rows[0].get(asset.Tag.SECRET) as Uint8Array;
      return util.TextDecoder.create('utf-8').decodeToString(secret, { stream: false });
    } catch (error) {
      if ((error as BusinessError).code === 24000002) {
        return undefined;
      }
      throw new Error('HarmonyOS secure storage is unavailable.');
    }
  }

  async write(name: MihomoSecretName, value: string): Promise<void> {
    const secret = this.encoder.encodeInto(value);
    if (secret.length <= 0 || secret.length > MAX_ASSET_SECRET_BYTES) {
      throw new Error('Value exceeds the HarmonyOS secure-storage limit of 1024 bytes.');
    }
    const record: asset.AssetMap = new Map();
    record.set(asset.Tag.ALIAS, this.encoder.encodeInto(assetAlias(name)));
    record.set(asset.Tag.SECRET, secret);
    record.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    record.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    record.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    try {
      await asset.add(record);
    } catch (_error) {
      throw new Error('Unable to save the value in HarmonyOS secure storage.');
    }
  }

  async remove(name: MihomoSecretName): Promise<void> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, this.encoder.encodeInto(assetAlias(name)));
    try {
      await asset.remove(query);
    } catch (error) {
      if ((error as BusinessError).code !== 24000002) {
        throw new Error('Unable to remove the value from HarmonyOS secure storage.');
      }
    }
  }
}
