import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window, ColorMetrics, KeyboardAvoidMode } from '@kit.ArkUI';
import { Season } from '../logic/Season';
import { Store } from '../logic/Store';
import { Voice } from '../logic/Voice';
import { Recorder } from '../logic/Recorder';
import { Take } from '../logic/Take';
import { Speech } from '../logic/Speech';

const DOMAIN = 0x0000;

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onCreate');
    // 首选项在这里初始化，全局只初始化一次
    Store.init(this.context);
    AppStorage.setOrCreate('reduceMotion', Store.bool('reduce_motion', false));

    // 模型配置一律由用户在设置页填写（地址 / 模型 / Key 都存在 Preferences）。
    // 源码与安装包不预置任何 Key：发布版判定经自建后端 /api/chat 转发，Key 只存在服务端环境变量。
  }

  onDestroy(): void {//保存用户配置
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onDestroy');
    this.stopCapture();
    Take.release();
    Speech.release();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    // Main window is created, set main page for this ability
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageCreate');

    // 必须先定色再挂界面：原来这段排在 loadContent 后面，界面已经按系统深色渲染过一帧
    // 才被改回浅色，深色设备上启动会闪一下。app.json5 已声明 colorMode=light 做系统层兜底，
    // 这里再设一次是运行时兜底（改系统设置、恢复实例等场景仍可能漂）。
    try {
      this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
    } catch (err) {
      hilog.error(DOMAIN, 'testTag', 'Failed to set colorMode. Cause: %{public}s', JSON.stringify(err));
    }

    windowStage.loadContent('pages/Home', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to load the content. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      hilog.info(DOMAIN, 'testTag', 'Succeeded in loading the content.');
    });

    // 视频铺满窗口，交互内容单独避让系统栏和挖孔。
    windowStage.getMainWindow((err, win) => {
      if (err.code) {
        hilog.error(DOMAIN, 'testTag', 'Failed to get main window. Cause: %{public}s', JSON.stringify(err));
        return;
      }
      try {
        win.getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
        win.on('keyboardHeightChange', (height: number) => {
          AppStorage.setOrCreate('keyboardOpen', height > 0);
        });
        const updateInsets = (): void => {
          const ui = win.getUIContext();
          const bars = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
          const camera = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
          const gesture = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
          AppStorage.setOrCreate('safeTop', ui.px2vp(Math.max(bars.topRect.height, camera.topRect.height)));
          AppStorage.setOrCreate('safeBottom', ui.px2vp(Math.max(bars.bottomRect.height, gesture.bottomRect.height)));
        };
        win.on('avoidAreaChange', updateInsets);
        win.setWindowLayoutFullScreen(true).then(updateInsets).catch((e: Error) => {
          hilog.error(DOMAIN, 'testTag', 'Full screen failed: %{public}s', e.message);
        });
        // 顶部有浅色遮罩，夏季树影更深，图标用更深的墨色。
        win.setStatusBarColor(ColorMetrics.resourceColor(Season.index() === 1 ? '#080F0A' : '#19251D'))
          .catch((e: Error) => {
            hilog.error(DOMAIN, 'testTag', 'Status bar failed: %{public}s', e.message);
          });
      } catch (e) {
        hilog.error(DOMAIN, 'testTag', 'Failed to set system bar. Cause: %{public}s', JSON.stringify(e));
      }
    });
  }

  onWindowStageDestroy(): void {
    // Main window is destroyed, release UI related resources
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onWindowStageDestroy');
    this.stopCapture();
    Take.release();
    Speech.release();
  }

  onForeground(): void {
    // Ability has brought to foreground
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onForeground');
  }

  /**
   * 用户拨了系统深浅色开关：立刻扳回浅色。
   * Stage 模型下配置变化不销毁重建 Ability，只派发这个回调（不需要在 module.json5 里声明
   * configChanges —— 那是 FA 模型 config.json 的字段，这里加上会被 schema 拒掉），
   * 所以界面是平滑过渡的，不会闪。
   * 不处理的话，页面资源仍是浅色纸面，但状态栏、Toast、输入光标会跟随系统变深，
   * 出现「浅界面 + 深控件」的割裂。
   */
  onConfigurationUpdate(newConfig: Configuration): void {
    if (newConfig.colorMode !== ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT) {
      hilog.info(DOMAIN, 'testTag', '%{public}s', 'colorMode drifted, forcing light back');
      try {
        this.context.getApplicationContext().setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } catch (err) {
        hilog.error(DOMAIN, 'testTag', 'Failed to reset colorMode. Cause: %{public}s', JSON.stringify(err));
      }
    }
  }

  onBackground(): void {
    // Ability has back to background
    hilog.info(DOMAIN, 'testTag', '%{public}s', 'Ability onBackground');
    // 页面生命周期之外的兜底：不能让启动中的权限/引擎回调把后台麦克风重新打开。
    // 只停采集，已有 PCM 与题目分段由面试页持有，返回后继续追加。
    Voice.setSoundListener(null);
    Voice.halt();
    Take.release();
    Speech.stop();
  }

  private stopCapture(): void {
    Voice.setSoundListener(null);
    Voice.halt();
    if (Recorder.isOn()) {
      Recorder.discard();
    }
  }
}
