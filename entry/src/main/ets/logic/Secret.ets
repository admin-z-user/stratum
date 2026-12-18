import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { Store } from './Store';

/** 模型密钥只在显式修改时写入系统资产库。旧值迁移成功后再清空偏好项。 */
export class Secret {
  private static cached: string | undefined = undefined;
  private static query(): asset.AssetMap {
    const q: asset.AssetMap = new Map();
    q.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('stratum.ai.key'));
    return q;
  }

  static unavailable: boolean = false;

  static key(): string {
    if (Secret.cached !== undefined) {
      return Secret.cached;
    }
    try {
      const q = Secret.query();
      q.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const rows = asset.querySync(q);
      if (rows.length > 0) {
        const bytes = rows[0].get(asset.Tag.SECRET) as Uint8Array;
        Secret.cached = util.TextDecoder.create('utf-8').decodeToString(bytes);
        return Secret.cached;
      }
    } catch (e) {
      if ((e as BusinessError).code !== 24000002) {
        Secret.unavailable = true;
        return '';
      }
    }
    Secret.unavailable = false;
    const old = Store.str('ai_key', '');
    if (old.length > 0) {
      if (!Secret.save(old)) {
        Secret.unavailable = true;
        return '';
      }
      return old;
    }
    Secret.cached = '';
    return '';
  }

  static save(key: string): boolean {
    try {
      const q = Secret.query();
      if (key.length > 0) {
        q.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(key));
        q.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
        q.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
        asset.addSync(q);
      } else {
        asset.removeSync(q);
      }
    } catch (e) {
      if (key.length > 0 || (e as BusinessError).code !== 24000002) {
        return false;
      }
    }
    Secret.unavailable = false;
    Secret.cached = key;
    Store.put('ai_key', '');
    return true;
  }
}
