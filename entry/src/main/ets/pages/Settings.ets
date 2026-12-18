import { Chat } from '../logic/Chat';
import { Secret } from '../logic/Secret';
import { LengthMetrics } from '@kit.ArkUI';
import { C, FS, R, fs, LH, SP } from '../logic/Theme';
import { LineInput, TopAction } from '../components/UiKit';
import { PageBg } from '../components/PageBg';
import { Store } from '../logic/Store';
import { ApiConfig } from '../logic/ApiConfig';
import { Nav } from '../logic/Nav';
import { Cloud } from '../logic/Cloud';
import { Recorder } from '../logic/Recorder';
import { common } from '@kit.AbilityKit';

@Entry
@Component
struct Settings {
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @State advanced: boolean = false;
  @State checking: boolean = false;
  @State checkResult: string = '';
  @State aiOn: boolean = false;
  @State ttsOn: boolean = true;
  @State hapticOn: boolean = true;
  @State url: string = '';
  @State model: string = '';
  @State apiKey: string = '';
  /** 面试时录下来，方便事后回听 */
  @State recOn: boolean = true;
  /** 录之前先问我：关掉就直接录，不再弹那张卡 */
  @State recAskEach: boolean = true;
  /** 独立的云音频授权；录音开关本身从不代表同意上传。 */
  @State cloudAudioOn: boolean = false;
  /** 录音占了多少空间（MB），用来提醒「该清了」 */
  @State recMB: number = 0;
  aboutToAppear(): void {
    this.aiOn = Store.bool('ai_on', false);
    this.ttsOn = Store.bool('tts_on', true);
    this.hapticOn = Store.bool('haptic_on', true);
    // 地址与模型回落到 ApiConfig 的默认值（已指向华为云 MaaS v2），否则输入框会是空的
    this.url = ApiConfig.baseUrl();
    this.model = ApiConfig.model();
    this.apiKey = ApiConfig.key();
    if (Secret.unavailable) {
      this.checkResult = '无法读取本机密钥，请检查设备解锁状态。';
    }
    this.recOn = Store.bool('rec_on', true);
    this.recAskEach = Store.bool('rec_ask', true);
    this.cloudAudioOn = Store.bool('cloud_audio_consent', false);
    this.refreshRecSize();
  }

  private recDir(): string {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return ctx.filesDir;
  }

  private refreshRecSize(): void {
    const bytes: number = Recorder.usage(this.recDir());
    this.recMB = Math.round(bytes / (1024 * 1024) * 10) / 10;
  }

  private saveConfig(): boolean {
    if (this.apiKey.trim().length && (!ApiConfig.validUrl(this.url.trim()) || !this.model.trim().length)) {
      this.checkResult = '请填写 HTTPS 地址和模型名。';
      return false;
    }
    if (this.apiKey.trim() !== ApiConfig.key() && !Secret.save(this.apiKey.trim())) {
      this.checkResult = '密钥保存失败，请检查设备是否已解锁。';
      return false;
    }
    Store.put('ai_url', this.url.trim());
    Store.put('ai_model', this.model.trim());
    this.checkResult = '配置已保存';
    return true;
  }

  private async checkConnection(): Promise<void> {
    if (this.checking || !this.saveConfig()) {
      return;
    }
    if (!Cloud.judgeReady()) {
      this.checkResult = '请先开启大模型并配置直连接口或后端。';
      return;
    }
    this.checking = true;
    this.checkResult = '正在连接…';
    try {
      await Chat.complete('', '只回复 OK', 64, 0);
      this.checkResult = '连接成功 · ' + (ApiConfig.on() ? '直连模型' : '后端代理');
    } catch (e) {
      this.checkResult = '连接失败，请检查地址、模型名、密钥和网络。';
    } finally {
      this.checking = false;
    }
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2200 });
    } catch (e) {
    }
  }

  private tapClearRec(): void {
    if (Recorder.isOn()) {
      this.toast('面试录音进行中，请结束面试后再清理。');
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '清理本机录音？',
      message: '本机未同步的录音将永久丢失。面试记录和云端副本保留，回听时可能重新下载。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '清理本机录音', fontColor: C.DANGER, action: () => {
        Recorder.clearAll(this.recDir());
        this.refreshRecSize();
        this.toast(this.recMB > 0 ? '部分录音未能清理' : '本机录音已清理');
      } }
    });
  }

  @Builder Field(label: string, hint: string, value: string, onChange: (v: string) => void, secret: boolean) {
    Column() {
      Text(label)
        .fontSize(FS.MIN)
        .fontColor(C.DIM2)
        .letterSpacing(0.8)
      LineInput({ text: value, placeholder: hint, secret: secret, onChange: onChange })
        .height(44)
        .margin({ top: SP.S4 })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .margin({ top: 10 })
  }

  @State private entered: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 全站统一背景：季节视频 + 重度毛玻璃 + 浓白纱（见 components/PageBg.ets）
      PageBg()

      Column() {
        Row() {
          Text('设置')
          .fontSize(FS.CAP)
          .fontColor(C.DIM2)
          .letterSpacing(1.2)
        Blank()
        TopAction({ label: '返回', onTap: () => {
          Nav.back();
        } })
      }
      .width('100%')
      .margin({ top: SP.S8 })

      Scroll() {
        Column() {
          Text('判定方式')
            .fontSize(FS.H)
            .fontColor(C.TEXT)
            .lineHeight(fs(FS.DONE, LH.TITLE))
            .width('100%')
            .margin({ top: SP.S4 })

          Text('默认在本机判定。练习时点击「我不知道」需要连接大模型，由 AI 围绕原题出新题。')
            .fontSize(FS.CAP)
            .fontColor(C.DIM)
            .lineHeight(fs(FS.CAP, LH.BODY))
            .width('100%')
            .margin({ top: 6 })

          Column() {
            Row() {
              Text('用大模型判定和出题')
                .fontSize(FS.LABEL)
                .fontColor(C.TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.aiOn })
                .selectedColor(C.AMBER)
                .onChange((v: boolean) => {
                  this.aiOn = v;
                  Store.put('ai_on', v);
                })
            }
            .width('100%')
            .margin({ top: SP.S12 })

            Text(this.aiOn ? '启用后会发送题目和回答。判定失败时使用本地规则，出题失败时保留当前题。' : '本地判定 · 回答不会发送给大模型')
              .fontSize(FS.SUB).fontColor(C.DIM)
            Button(this.advanced ? '收起高级设置' : '高级设置与连接测试')
              .type(ButtonType.Normal).backgroundColor(Color.Transparent).fontColor(C.AMBER_TX)
              .height(44).fontSize(FS.LABEL).onClick(() => { this.advanced = !this.advanced; })
            if (this.advanced) {
              this.Field('接口地址', 'https://api.modelarts-maas.com/v2', this.url, (v: string) => {
                this.url = v;
                this.checkResult = '';
              }, false)
  
              this.Field('模型名', 'deepseek-v4.1-flash-1017', this.model, (v: string) => {
                this.model = v;
                this.checkResult = '';
              }, false)
  
              this.Field('API Key', '只存在本机', this.apiKey, (v: string) => {
                this.apiKey = v;
                this.checkResult = '';
              }, true)
  
              Text('保存并测试会向当前服务发送一条简短测试消息，可能产生用量。')
                .fontSize(FS.SUB).fontColor(C.DIM).margin({ top: SP.S12 })
              Row({ space: SP.S8 }) {
                Button('保存配置').layoutWeight(1).height(44).backgroundColor('#704725')
                  .onClick(() => { this.saveConfig(); })
                Button('保存并测试').layoutWeight(1).height(44).backgroundColor(C.FIELD).fontColor(C.TEXT)
                  .onClick(() => { this.checkConnection(); })
              }.width('100%').margin({ top: SP.S12 }).enabled(!this.checking)
              Text(this.checkResult).fontSize(FS.SUB).fontColor(C.DIM).margin({ top: SP.S8 })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 14, right: 14, bottom: 14 })
          .backgroundColor(C.SHEET)
          .borderRadius(R.L)
          .border({ width: 1, color: C.SHEET_EDGE })
          .margin({ top: SP.S16, bottom: SP.S8 })

          Text('语音与震动')
            .fontSize(FS.H)
            .fontColor(C.TEXT)
            .margin({ top: SP.S20, bottom: SP.S12 })

          Column() {
            Row() {
              Text('念出问题')
                .fontSize(FS.LABEL)
                .fontColor(C.TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.ttsOn })
                .selectedColor(C.AMBER)
                .onChange((v: boolean) => {
                  this.ttsOn = v;
                  Store.put('tts_on', v);
                })
            }
            .width('100%')
            .margin({ top: SP.S8 })

            Text('打字模式下使用系统语音读题。持续监听时暂停朗读，避免录入题干。')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.BODY))
              .width('100%')
              .margin({ top: SP.S4 })

            Row() {
              Text('判定落地轻震动')
                .fontSize(FS.LABEL)
                .fontColor(C.TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.hapticOn })
                .selectedColor(C.AMBER)
                .onChange((v: boolean) => {
                  this.hapticOn = v;
                  Store.put('haptic_on', v);
                })
            }
            .width('100%')
            .margin({ top: SP.S12 })

            Text('每答完一格震一下，表示「这一格记下了」。设备不支持时静默跳过。')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.BODY))
              .width('100%')
              .margin({ top: SP.S4 })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 14, right: 14, bottom: 14 })
          .backgroundColor(C.SHEET)
          .borderRadius(R.L)
          .border({ width: 1, color: C.SHEET_EDGE })

          Text('录音与隐私')
            .fontSize(FS.H)
            .fontColor(C.TEXT)
            .margin({ top: SP.S20, bottom: SP.S12 })

          Column() {
            Row() {
              Text('面试时录下来')
                .fontSize(FS.LABEL)
                .fontColor(C.TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.recOn })
                .selectedColor(C.AMBER)
                .onChange((v: boolean) => {
                  this.recOn = v;
                  Store.put('rec_on', v);
                })
            }
            .width('100%')
            .margin({ top: SP.S12 })

            Text('把整场面试录成音频存在这台手机上，结果页能按题回听：哪一题卡了、哪句绕了、停下来那几秒值不值。'
              + '默认只存本机；只有下面明确开启云录音且配置后端后才会上传。最近 8 场之外的本地文件会自动清掉。')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.BODY))
              .width('100%')
              .margin({ top: SP.S4 })

            Row() {
              Text('允许录音同步到云端')
                .fontSize(FS.LABEL)
                .fontColor(C.TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.cloudAudioOn })
                .enabled(Cloud.on() || this.cloudAudioOn)
                .selectedColor(C.AMBER)
                .onChange((v: boolean) => {
                  this.cloudAudioOn = v;
                  Store.put('cloud_audio_consent', v);
                })
            }
            .width('100%')
            .margin({ top: SP.S12 })

            Text(Cloud.on() ? '开启后将同步历史录音，单个文件上限为 16 MiB。关闭后不再上传。' : '当前为本地模式，未连接云端，录音仅保存在本机。')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.BODY))
              .width('100%')
              .margin({ top: SP.S4 })

            Row() {
              Text('录之前先问我')
                .fontSize(FS.LABEL)
                .fontColor(C.TEXT)
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.recAskEach })
                .selectedColor(C.AMBER)
                .onChange((v: boolean) => {
                  this.recAskEach = v;
                  Store.put('rec_ask', v);
                })
            }
            .width('100%')
            .margin({ top: SP.S12 })

            Text('开着就每次面试先弹一句「要不要录下来」；关掉就直接录，不再问。'
              + '两个开关都关着，就一场也不录。')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.BODY))
              .width('100%')
              .margin({ top: SP.S4 })

            Row() {
              Text('已占 ' + this.recMB.toFixed(1) + ' MB')
                .fontSize(FS.CAP)
                .fontColor(C.DIM2)
              Blank()
              if (this.recMB > 0) {
                Text('清理本机录音')
                  .fontSize(FS.CAP)
                  .fontColor(C.DANGER)
                  .padding({ left: 10, top: 14, bottom: 14 })
                  .onClick(() => {
                    this.tapClearRec();
                  })
              }
            }
            .width('100%')
            .margin({ top: SP.S8 })
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding({ left: 14, right: 14, bottom: 14 })
          .backgroundColor(C.SHEET)
          .borderRadius(R.L)
          .border({ width: 1, color: C.SHEET_EDGE })

          Text('使用偏好').fontSize(FS.H).fontColor(C.TEXT).margin({ top: SP.S20 })
          Row() {
            Text('减少动态效果').fontSize(FS.BODY).fontColor(C.TEXT)
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.reduceMotion })
              .selectedColor(C.AMBER).onChange((v: boolean) => {
                AppStorage.setOrCreate('reduceMotion', v);
                Store.put('reduce_motion', v);
              })
          }.width('100%').constraintSize({ minHeight: 52 })
          Button('重新查看首页引导').height(44).fontColor(C.AMBER_TX).backgroundColor(C.FIELD)
            .onClick(() => {
              Store.put('home_guide_seen', false);
              Nav.home();
            })
          Text('关于层理').fontSize(FS.H).fontColor(C.TEXT).margin({ top: SP.S20, bottom: SP.S12 })
          Text('一场 AI 应用开发面试覆盖 7 个模块、14 个考点。每个考点抽取一道题，随时结束，只记录已提交的回答。')
            .fontSize(FS.LABEL).lineHeight(fs(FS.LABEL, LH.BODY)).fontColor(C.DIM).width('100%')
          Text('下滑看能力树，上滑看历史。果实展示每个考点最近一次作答表现，花苞表示未测。每片叶子对应一道题，黄叶待练，绿叶已练清。')
            .fontSize(FS.LABEL).lineHeight(fs(FS.LABEL, LH.BODY)).fontColor(C.DIM).width('100%')
            .margin({ top: SP.S12, bottom: SP.S26 })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(12) })
    }
    .width('100%')
    .height('100%')
    .translate({ y: this.entered ? 0 : 9 })
    .onAppear(() => {
      this.getUIContext().animateTo({ duration: 360, curve: Curve.EaseOut }, () => {
        this.entered = true;
      });
    })
    .padding({ left: SP.S26, right: SP.S26, top: this.safeTop, bottom: this.safeBottom })
    .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
  }

  pageTransition() {
    PageTransitionEnter({ duration: 370, curve: Curve.EaseOut }).opacity(0)
    PageTransitionExit({ duration: 240, curve: Curve.EaseIn }).opacity(0)
  }
}
