import { router } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/**
 * 路由小工具。原页面 router 从 API 18 起标记 deprecated，替代 API 是
 * UIContext.getRouter()；但 UIContext 只能由组件或窗口取得，这个静态类不能凭空创建。
 * 在调用方迁入 Navigation / 传入 UIContext 前，保留已声明的旧入口，不把迁移风险转给页面。
 */
export class Nav {
  private static fail(op: string, url: string, err: BusinessError): void {
    hilog.error(0x0000, 'STRATUM_NAV', `${op} ${url} failed: ${err.code} ${err.message}`);
  }

  /** 原调用方仍可忽略返回值；需要观测结果时 await，成功 true / 失败 false。 */
  static async to(url: string): Promise<boolean> {
    try {
      await router.pushUrl({ url: url });
      return true;
    } catch (e) {
      Nav.fail('push', url, e as BusinessError);
      return false;
    }
  }

  static async replace(url: string): Promise<boolean> {
    try {
      await router.replaceUrl({ url: url });
      return true;
    } catch (e) {
      Nav.fail('replace', url, e as BusinessError);
      return false;
    }
  }

  static back(): boolean {
    try {
      router.back();
      return true;
    } catch (e) {
      Nav.fail('back', '', e as BusinessError);
      return false;
    }
  }

  /** 不管当前压了几层，直接退回首页 */
  static home(): boolean {
    try {
      router.back({ url: 'pages/Home' });
      return true;
    } catch (e) {
      Nav.fail('home', 'pages/Home', e as BusinessError);
      return Nav.back();
    }
  }
}
