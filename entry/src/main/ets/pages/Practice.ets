import { C, FS, R, fs, LH, SP } from '../logic/Theme';
import { TREE } from '../model/TreeData';
import { PracticeGen, RoundResult, RefResult } from '../logic/PracticeGen';
import { Store, Session } from '../logic/Store';
import { Cloud } from '../logic/Cloud';
import { Voice } from '../logic/Voice';
import { Haptics } from '../logic/Haptics';
import { StatusPill, ModeTabs, AnswerInput, LinkText, LineButton, Tag } from '../components/UiKit';
import { PageBg } from '../components/PageBg';
import { common } from '@kit.AbilityKit';
import { Nav } from '../logic/Nav';

@Entry
@Component
struct Practice {
  @StorageProp('keyboardOpen') keyboardOpen: boolean = false;
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @State nodeIdx: number = 0;
  /** 面试里没答上来的那一句，全程不换 */
  @State nail: string = '';
  /** 这一轮要回答的话。说没清时会被收窄，但永远围着 nail */
  @State cur: string = '';
  @State variant: string = '';
  @State switching: boolean = false;
  @State aiReady: boolean = false;
  @State switchError: string = '';
  private seen: string[] = [];
  @State answer: string = '';
  @State judging: boolean = false;
  /** 说清了就停 */
  @State done: boolean = false;
  /** 答了几次 */
  @State asked: number = 0;
  @State transcript: string[] = [];

  /** 参考答案 */
  @State refOpen: boolean = false;
  @State refText: string = '';
  @State refErr: string = '';
  @State refLoading: boolean = false;
  @State refAsked: boolean = false;
  @State judgedA: string = '';

  /** 答题方式：默认语音，可以切到打字 */
  @State voiceMode: boolean = true;
  @State listening: boolean = false;
  @State voiceHint: string = '';
  /** 引擎正在启动：状态点说「启动中」，不让用户对着沉默猜 */
  @State starting: boolean = false;
  private voiceGen: number = 0;
  private requestGen: number = 0;
  @State private green: boolean = false;
  @State private volume: number = 0;
  private hidden: boolean = false;
  private gone: boolean = false;

  aboutToAppear(): void {
    this.hidden = false;
    this.gone = false;
    this.voiceMode = Store.str('voice_pref', 'voice') === 'voice';
    this.nodeIdx = Math.min(Math.max(Session.target.idx, 0), TREE.length - 1);
    this.nail = PracticeGen.nailQuestion(this.nodeIdx);
    this.cur = this.nail;
    this.variant = this.nail;
    this.seen = [this.nail];
  }

  onPageShow(): void {
    this.hidden = false;
    this.aiReady = Cloud.judgeReady();
    this.switchError = '';
  }

  onPageHide(): void {
    this.hidden = true;
    this.switching = false;
    this.requestGen += 1;
    if (this.judging) {
      this.asked -= 1;
      this.judging = false;
    }
    if (this.refLoading) {
      this.refLoading = false;
      this.refAsked = false;
      this.refOpen = false;
    }
    this.stopVoice();
  }

  aboutToDisappear(): void {
    this.gone = true;
    this.hidden = true;
    this.stopVoice();
    this.requestGen += 1;
  }

  private stopVoice(): void {
    Voice.setSoundListener(null);
    this.voiceGen += 1;
    // 启动中 listening 仍是 false，也必须 halt，作废权限/引擎/麦克风的晚成功。
    if (this.listening && !this.starting) {
      Voice.stop();
    } else {
      Voice.halt();
    }
    this.listening = false;
    this.starting = false;
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2200 });
    } catch (e) {
    }
  }

  /** 语音 / 打字：切到打字时把正在录的停掉 */
  private editDraft(): void {
    if (this.listening || this.starting) {
      this.stopVoice();
    }
  }

  private setMode(voice: boolean): void {
    Store.put('voice_pref', voice ? 'voice' : 'type');
    if (!voice) {
      this.stopVoice();
    }
    this.voiceMode = voice;
    this.voiceHint = '';
  }

  /** 点一下开始说，再点一下停，识别出来的字落在输入框里，可改 */
  private async toggleRec(): Promise<void> {
    if (this.switching || this.judging || this.done || this.gone || this.hidden || !this.voiceMode || this.starting) {
      return;
    }
    if (this.listening) {
      const gen: number = this.voiceGen + 1;
      this.voiceGen = gen;
      this.listening = false;
      Voice.setSoundListener(null);
      await Voice.stop();
      if (gen !== this.voiceGen || this.gone || this.hidden) {
        return;
      }
      if (this.answer.trim().length === 0) {
        this.voiceHint = '没听清，再说一次';
      }
      return;
    }
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const gen: number = this.voiceGen + 1;
    this.voiceGen = gen;
    this.starting = true;
    this.volume = 0;
    Voice.setSoundListener((loud: boolean, level: number) => {
      if (gen === this.voiceGen && !this.hidden && !this.gone) {
        this.volume = Math.min(16,Math.round(level/160));
      }
    });
    const draft = this.answer;
    const ok: boolean = await Voice.start(ctx,
      (t: string, isFinal: boolean) => {
        if (gen !== this.voiceGen || this.gone || this.hidden) {
          return;
        }
        this.answer = draft + t;
      },
      (err: string) => {
        if (gen !== this.voiceGen || this.gone || this.hidden) {
          return;
        }
        Voice.setSoundListener(null);
        this.listening = false;
        this.starting = false;
        if (err.length > 0) {
          this.voiceHint = err;
        }
      });
    if (gen !== this.voiceGen || this.gone || this.hidden) {
      return;
    }
    this.starting = false;
    if (!ok) {
      Voice.setSoundListener(null);
      this.listening = false;
      this.voiceHint = '这台设备起不了语音识别';
      return;
    }
    this.listening = true;
    this.voiceHint = '';
  }

  /** 状态点：在判 / 在听 / 启动 / 出错 / 等着开口 / 打字 */
  private pillState(): string {
    if (this.judging || this.switching) {
      return 'judge';
    }
    if (this.listening) {
      return 'listen';
    }
    if (this.voiceMode && this.voiceHint.length > 0) {
      return 'error';
    }
    if (this.starting) {
      return 'start';
    }
    return 'off';
  }

  private pillText(): string {
    if (this.switching) {
      return 'AI 正在出题…';
    }
    if (this.judging) {
      return '在对照要点…';
    }
    if (this.listening) {
      return '在听 · 说完点停';
    }
    if (this.voiceMode && this.voiceHint.length > 0) {
      return this.voiceHint;
    }
    if (this.starting) {
      return '引擎启动中…';
    }
    return this.voiceMode ? '点「开始说」再开口' : '打字模式';
  }

  private async submit(): Promise<void> {
    if (this.switching || this.judging || this.done || this.gone || this.hidden) {
      return;
    }
    const txt: string = this.answer.trim();
    if (txt.length === 0) {
      this.toast('写一句再交');
      return;
    }
    this.switchError = '';
    this.judging = true;
    this.resetRef();
    this.stopVoice();
    this.asked += 1;
    // 他这一次答的是屏幕上那句（cur），可能早被前几轮切小过，不是原题
    const atqt: string = this.cur;
    const gen: number = this.requestGen + 1;
    this.requestGen = gen;
    try {
      const r: RoundResult = await PracticeGen.round(this.nodeIdx, this.nail, atqt, txt, this.transcript, Session.target.gaps, this.variant);
      if (gen !== this.requestGen || this.gone || this.hidden) {
        return;
      }
      this.apply(r, txt, atqt);
    } finally {
      if (gen === this.requestGen && !this.gone && !this.hidden) {
        this.judging = false;
      }
    }
  }

  private resetRef(): void {
    this.refLoading = false;
    this.refAsked = false;
    this.refOpen = false;
    this.refText = '';
    this.refErr = '';
  }

  private async skip(): Promise<void> {
    if (this.switching || this.judging || this.done || this.gone || this.hidden) {
      return;
    }
    this.aiReady = Cloud.judgeReady();
    if (!this.aiReady) {
      this.switchError = '换题需要 AI，请先开启大模型并配置接口。';
      return;
    }
    this.switchError = '';
    this.switching = true;
    const gen = ++this.requestGen;
    this.stopVoice();
    this.resetRef();
    try {
      const next = await PracticeGen.another(this.nodeIdx, this.nail, this.seen);
      if (gen !== this.requestGen || this.gone || this.hidden) {
        return;
      }
      if (!next) {
        this.switchError = 'AI 没有返回有效的新题，请再试一次。';
        return;
      }
      this.seen.push(next);
      this.variant = next;
      this.cur = next;
      this.transcript = [];
      this.judgedA = '';
      this.answer = '';
      this.voiceHint = '';
    } catch (e) {
      if (gen === this.requestGen && !this.gone && !this.hidden) {
        this.switchError = 'AI 出题失败，请检查网络或模型配置。';
      }
    } finally {
      if (gen === this.requestGen) {
        this.switching = false;
      }
    }
  }

  private apply(r: RoundResult, a: string, q: string): void {
    if (this.gone || this.hidden) {
      return;
    }
    this.judgedA = a;
    // 问和答一起进历史：只存答，下一轮模型就不知道自己已经问过哪些角度，会在原地转
    this.transcript = this.transcript.concat(['第' + this.asked + '轮　问：' + q + '　答：' + a]);
    this.answer = '';
    this.resetRef();

    if (r.done) {
      this.done = true;
      Haptics.tap();
      this.stopVoice();
      const st = Session.states[this.nodeIdx];
      if (st !== undefined) {
        st.practiced = true;
      }
      // 练清了：这一句从弱题表里划掉，树上这一格长出一片叶子
      Store.markCleared(this.nail, this.nodeIdx);
      return;
    }
    this.cur = r.next.length > 0 ? r.next : this.cur;
    this.seen.push(this.cur);
  }

  private async toggleRef(): Promise<void> {
    if (this.gone || this.hidden || this.judging || this.switching) {
      return;
    }
    this.refOpen = !this.refOpen;
    if (!this.refOpen || this.refText !== '' || this.refAsked) {
      return;
    }
    this.refAsked = true;
    this.refLoading = true;
    this.refErr = '';
    const gen: number = this.requestGen + 1;
    this.requestGen = gen;
    const answer: string = this.judgedA;
    try {
      const r: RefResult = await PracticeGen.refAnswer(this.nodeIdx, this.nail, answer, this.variant);
      if (gen !== this.requestGen || this.gone || this.hidden || answer !== this.judgedA) {
        return;
      }
      this.refText = r.text;
      this.refErr = r.err;
    } finally {
      if (gen === this.requestGen && !this.gone && !this.hidden) {
        this.refLoading = false;
      }
    }
  }

  private async retryRef(): Promise<void> {
    this.refAsked = false;
    this.refText = '';
    this.refErr = '';
    this.refOpen = false;
    await this.toggleRef();
  }

  /** 中途离开：答过但没说清，句子留在待练里，只记一轮 */
  onBackPress(): boolean {
    this.leave();
    return true;
  }

  private leave(): void {
    this.stopVoice();
    this.requestGen += 1;
    if (!this.done && this.asked > 0) {
      Store.markTried(this.nail);
    }
    Nav.back();
  }

  @Builder Head() {
    Row() {
      Text('练习')
        .fontSize(FS.CAP)
        .fontColor(C.DIM2)
        .letterSpacing(1.2)
      Blank()
      Text('返回')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .padding({ left: SP.S12, top: 14, bottom: 14 })
        .onClick(() => {
          this.leave();
        })
    }
    .width('100%')
    // 与正文同一条左边线，别贴着屏幕边
    .padding({ left: SP.S26, right: SP.S26 })
    .margin({ top: 10 })
  }

  /** 参考答案默认收起，首次进入即可展开。 */
  @Builder RefBlock() {
    Row() {
      Row({ space: 5 }) {
        Text(this.refOpen ? '收起参考答案' : '查看参考答案')
          .fontSize(FS.CAP)
          .fontColor(C.DIM)
        Image($r('app.media.line_chevron'))
          .width(13).height(13)
          .rotate({ angle: this.refOpen ? -90 : 90 })
          .animation({ duration: 200, curve: Curve.EaseOut })
      }
        .padding({ top: 14, bottom: 14, right: SP.S12 })
        .onClick(() => {
          this.toggleRef();
        })
      Blank()
    }
    .width('100%')
    .margin({ top: 6 })

    if (this.refOpen) {
      Text(this.refLoading
        ? '正在写…'
        : (this.refText || this.refErr))
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .padding(SP.S12)
        .backgroundColor(C.FIELD)
        .borderRadius(R.L)
        .border({ width: 1, color: C.LINE })
        .margin({ top: SP.S4 })

      if (!this.refLoading && this.refText.length === 0) {
        LinkText({ label: '再试一次', warm: true, onTap: () => {
          this.retryRef();
        } })
      }
    }
  }

  @State private entered: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 全站统一背景：季节视频 + 重度毛玻璃 + 浓白纱（见 components/PageBg.ets）
      PageBg()

      Column() {
        this.Head()

      // 题面自己滚，操作栏固定在底部
      Scroll() {
        Column() {
          if (!this.done) {
            Text(this.cur)
              .fontSize(FS.Q)
              .fontColor(C.TEXT2)
              .lineHeight(fs(FS.Q, LH.Q))
              .width('100%')
              .margin({ top: SP.S20 })

            if (this.cur !== this.variant) {
              Text('题目 · ' + this.variant)
                .fontSize(FS.SUB)
                .fontColor(C.DIM)
                .lineHeight(fs(FS.SUB, LH.BODY))
                .margin({ top: SP.S16 })
            }

            if (this.switchError.length > 0) {
              Text(this.switchError).fontSize(FS.CAP).fontColor(C.DIM).margin({ top: SP.S12 })
              LinkText({ label: this.aiReady ? '重新出题' : '去设置', warm: true, onTap: () => {
                if (this.aiReady) {
                  this.skip();
                } else {
                  Nav.to('pages/Settings');
                }
              } })
            }
            if (!this.switching && !this.judging) {
              this.RefBlock()
            }
          } else {
            Stack() {
              Image($r('app.media.tree_leaf_orange')).opacity(this.green ? 0 : 1)
              Image($r('app.media.tree_leaf_green')).opacity(this.green ? 1 : 0)
            }
            .width(58).height(58).margin({ top: SP.S20 })
            .onAppear(() => {
              this.getUIContext().animateTo({ duration: 850, curve: Curve.EaseInOut }, () => {
                this.green = true;
              });
            })
            Text('这题你说清了')
              .fontSize(FS.DONE)
              .fontColor(C.TEXT)
              .width('100%')
              .margin({ top: SP.S26 })

            Text('面试里那一问：' + this.nail)
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.NOTE))
              .width('100%')
              .margin({ top: SP.S12 })

            Text('一共答了 ' + this.asked + ' 次。这一句已经从待练里划掉，对应的叶片已转绿。')
              .fontSize(FS.SUB)
              .fontColor(C.DIM)
              .lineHeight(fs(FS.SUB, LH.BODY))
              .width('100%')
              .margin({ top: 14 })

            this.RefBlock()
          }
        }
        .width('100%')
        .padding({ left: SP.S26, right: SP.S26, top: SP.S4, bottom: SP.S12 })
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.TopStart)

      if (!this.done) {
        Column() {
          if (this.switching || this.judging || this.starting || this.listening || this.voiceHint.length > 0) {
            StatusPill({ state: this.pillState(), text: this.pillText(), level: this.volume })
              .margin({ bottom: SP.S8 })
          }
          Row() {
            ModeTabs({ voice: this.voiceMode, onSwitch: (v: boolean) => {
              this.setMode(v);
            } })
            Blank()
            if (this.voiceMode) {
              Row() {
                Image($r('app.media.mic_line'))
                  .width(21).height(21)
                  .shadow({ radius: this.listening ? 12 : 0, color: '#FFFFBA48' })
                Text(this.listening ? '暂停' : '开始说')
                  .fontSize(FS.BODY)
                  .fontColor(C.AMBER_TX)
                  .margin({ left: SP.S8 })
              }
              .constraintSize({ minHeight: 44 })
              .enabled(!this.switching && !this.judging && !this.starting)
              .onClick(() => { this.toggleRec(); })
            }
          }
          .width('100%')
          .constraintSize({ minHeight: 44 })
          .visibility(this.keyboardOpen ? Visibility.None : Visibility.Visible)
          .margin({ bottom: SP.S12 })

          if (!this.keyboardOpen && this.voiceMode && this.voiceHint.length > 0) {
            Row() {
              LinkText({ label: '重听一次', warm: true, onTap: () => {
                this.toggleRec();
              } })
              LinkText({ label: '改用打字', onTap: () => {
                this.setMode(false);
              } })
              Blank()
            }
            .width('100%')
          }

          AnswerInput({
            text: this.answer,
            onEdit: () => { this.editDraft(); },
            placeholder: this.voiceMode ? '说出来的话落在这里，可以改' : (this.cur === this.variant ? '一句话就够' : '顺着上面那句说'),
            active: !this.judging && !this.switching,
            busy: this.judging,
            boxMax: 128,
            boxH: this.keyboardOpen ? 58 : 0,
            glass: true,
            onChange: (v: string) => {
              this.answer = v;
            },
            onSubmit: () => {
              this.submit();
            }
          })

          Row() {
            LinkText({ label: this.switching ? 'AI 出题中…' : '我不知道', onTap: () => {
              this.skip();
            } })
            Blank()
            if (this.asked > 0) {
              Text('已回答 ' + this.asked + ' 次')
                .fontSize(FS.MIN)
                .fontColor(C.DIM2)
            }
            Tag({
              label: this.aiReady ? 'AI 优先' : '本地判定',
              // 跟面试页同口径：这是「谁判」的状态说明，不是行动，不占琥珀
              warm: false,
              onTap: () => {
                if (!this.aiReady) {
                  Nav.to('pages/Settings');
                }
              }
            })
              .margin({ left: SP.S8 })
          }
          .width('100%')
          .margin({ top: SP.S8 })
        }
        .width('100%')
        .padding({ left: SP.S26, right: SP.S26, top: SP.S12, bottom: this.keyboardOpen ? 4 : SP.S12 + this.safeBottom })
        // 跟面试页作答栏同一种材质：26% 白 + 背景模糊，上沿一条高光、两个上圆角。
        // 原来这里是 SURFACE 死白，上半屏是「视频 + 薄纱」，中间一条硬接缝，像两个 App 拼的。
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .linearGradient({ angle: 130, colors: [['#87FFFDF2',0],['#45F9FAF3',1]] })
        .backdropBlur(38)
        .borderRadius({ topLeft: R.XL, topRight: R.XL })
        .border({ width: { top: 1 }, color: C.SHEET_EDGE })
        .shadow({ radius: 18, color: '#14243120', offsetX: 0, offsetY: -4 })
      } else {
        Column() {
          LineButton({ label: '返回', warm: false, glass: true, onTap: () => {
            this.leave();
          } })
        }
        .width('100%')
        .padding({ left: SP.S26, right: SP.S26, top: 10, bottom: this.keyboardOpen ? 4 : SP.S12 + this.safeBottom })
        // 练清之后的底栏跟答题时是同一块玻璃：状态换了材质不能跟着换，否则像另一个页面
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .linearGradient({ angle: 130, colors: [['#87FFFDF2',0],['#45F9FAF3',1]] })
        .backdropBlur(38)
        .borderRadius({ topLeft: R.XL, topRight: R.XL })
        .border({ width: { top: 1 }, color: C.SHEET_EDGE })
        .shadow({ radius: 18, color: '#14243120', offsetX: 0, offsetY: -4 })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.safeTop })
    .translate({ y: this.entered ? 0 : 9 })
    .onAppear(() => {
      this.getUIContext().animateTo({ duration: 360, curve: Curve.EaseOut }, () => {
        this.entered = true;
      });
    })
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
