import { vibrator } from '@kit.SensorServiceKit';
import { Store } from './Store';

/**
 * 判定落地时的一次轻震动：让「这一格记下了」这件事在身上也有反馈。
 * 设置页可关；设备不支持或没权限时静默跳过，绝不打断答题。
 */
export class Haptics {
  static tap(): void {
    if (!Store.bool('haptic_on', true)) {
      return;
    }
    try {
      vibrator.startVibration({ type: 'time', duration: 45 }, { id: 0, usage: 'touch' })
        .then(() => {
        })
        .catch(() => {
        });
    } catch (e) {
    }
  }
}
