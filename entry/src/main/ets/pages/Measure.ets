import { C, FS, R, fs, LH, SP } from '../logic/Theme';
import { TREE } from '../model/TreeData';
import { NodeState, EvidenceRec, NodeMemo, Question, ScoreResult, SessionRecord, WeakQ, AudioSeg, AudioRec } from '../model/Types';
import { Engine } from '../logic/Engine';
import { Store, Session } from '../logic/Store';
import { ApiConfig } from '../logic/ApiConfig';
import { Cloud } from '../logic/Cloud';
import { LlmJudge } from '../logic/LlmJudge';
import { Speech } from '../logic/Speech';
import { Voice } from '../logic/Voice';
import { Recorder, AudioRecLike } from '../logic/Recorder';
import { Haptics } from '../logic/Haptics';
import { StatusPill, ModeTabs, AnswerInput, LinkText, Tag, LineButton, MaskCard } from '../components/UiKit';
import { PageBg } from '../components/PageBg';
import { common } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { Nav } from '../logic/Nav';

/**
 * 一道答完、等着后台判的题。
 * 判定不再挡着下一题，所以推进之前必须把判定要用的东西全快照下来 ——
 * 等结果回来时 curIdx / qIdx 早就换人了。
 */
interface JudgeTask {
  idx: number;
  qIdx: number;
  q: Question;
  a: string;
  seconds: number;
  hesit: number;
  stalls: number;
}

function emptyStates(): NodeState[] {
  const arr: NodeState[] = [];
  for (let i = 0; i < TREE.length; i++) {
    const s: NodeState = {
      id: TREE[i].id,
      level: 0,
      fragility: 'unmeasured',
      reached: false,
      cut: false,
      practiced: false,
      practicePass: 0,
      evidence: []
    };
    arr.push(s);
  }
  return arr;
}

@Entry
@Component
struct Measure {
  @StorageProp('keyboardOpen') keyboardOpen: boolean = false;
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @State states: NodeState[] = emptyStates();
  /** 当前这一格在 TREE 里的下标（起点随机，所以不等于走动步数） */
  @State curIdx: number = 0;
  /** 已经走到这次路线的第几步 */
  @State step: number = 0;
  @State qIdx: number = 0;
  @State asked: number = 0;
  @State answer: string = '';
  @State judging: boolean = false;
  /** 判定通路是否就绪。在生命周期里算一次，别放进 build()（每次重渲染读 4 次偏好） */
  @State aiReady: boolean = false;
  /** 判定说明不再上屏：它逐条列的就是本题的要点组名，等于把答案念给考生听 */
  /** 答题方式：默认语音，可以切到打字 */
  @State voiceMode: boolean = true;
  /** 全时收音开着的标志：进面试就开，直到离开这一页才关 */
  @State micOn: boolean = false;
  /** 从最后一次出声到现在静了几秒，让「他在想」这件事看得见 */
  @State quiet: number = 0;
  /** 录音出错的提示，只有出错时才写 */
  @State voiceHint: string = '';
  /** 麦克风走到哪一步：start 启动 / listen 在听 / error 出错 / off 打字 */
  @State micState: string = 'start';
  /** 麦克风说明卡：第一次进面试先讲清为什么要录音，再交给系统权限框 */
  @State micAsk: boolean = false;
  /** 录音同意卡：开麦之后、真正往里写文件之前，先问一句 */
  @State recAsk: boolean = false;
  private recordingDecided: boolean = false;
  @State paused: boolean = false;

  onBackPress(): boolean {
    if (this.saveFailed) {
      this.quitAsk = !this.quitAsk;
    } else if (!this.judging && !this.ended) {
      if (this.recAsk) {
        this.decideRecording(false);
      } else if (this.micAsk) {
        this.useType();
      } else {
        this.quitAsk = !this.quitAsk;
      }
    }
    return true;
  }

  private editDraft(): void {
    if (this.voiceMode) {
      this.paused = true;
      this.haltCapture(false);
      this.micState = 'off';
    }
  }

  private decideRecording(record: boolean): void {
    this.recAsk = false;
    this.recordingDecided = true;
    this.armTimer();
    this.qStart = this.qShow;
    if (record) {
      this.beginRec();
    }
  }
  /**
   * 结束确认卡：顶栏「结束」以前一点就收摊并存档，误触一下这场面试就没了。
   * 现在先弹确认，点遮罩或「继续答」都只是收起。
   */
  @State quitAsk: boolean = false;
  /** 卡上那个「以后不再问」的勾，勾上才把这次的选择记住 */
  @State recNever: boolean = false;
  /** 这次面试正在往沙箱里写录音 */
  @State recOn: boolean = false;
  /**
   * 作答栏占整屏的比例。输入框与提交按钮改为上下排布后，需要给两个控件
   * 和状态行、底行留出空间；栏高取 45%，题干仍占余下空间并可滚动。
   */
  private static readonly BAR_RATIO: number = 0.45;
  /** 整屏高（vp），aboutToAppear 里取一次 */
  private vpH: number = 744;
  private qStart: number = 0;
  /** 这一问是什么时候出来的。开口间隔从这一刻算 */
  private qShow: number = 0;
  /** 这一问他开过口没有 */
  private spoke: boolean = false;
  /** 开口间隔（毫秒），没开口就是 -1 */
  private hesit: number = -1;
  /** 最后一次听见他出声的时刻，用来算「静了几秒」 */
  private lastLoud: number = 0;
  /** 这一问说到一半停住过几次。开口之前那段静默不算，那是犹豫不是卡顿 */
  private stalls: number = 0;
  /** 停住还没被判成一次卡顿（静默够久才记，接着出声才收尾） */
  private pausing: boolean = false;
  private tickId: number = -1;
  /** 这次面试每个节点抽到的那道题（下标） */
  private plan: number[] = [];
  /** 这次面试的格子顺序（随机起点 + 环形） */
  private order: number[] = [];
  /** 后台判定队列：答题不等判定，答完立刻推进，结果回来再往树上落 */
  private queue: JudgeTask[] = [];
  private running: number = 0;
  /** 同时最多几路判定。请求不大，2 路足够把 14 题压在最后一题的判定之后 */
  private CONC: number = 2;
  /** 谁在等「全部判完」（收摊时用） */
  private drained: (() => void) | null = null;
  /** 这几格有在途判定：别急着把它们判成「未测」 */
  private pending: JudgeTask[] = [];
  @State private saveFailed: boolean = false;
  private pendingTake: AudioRec | null = null;
  /** 页面已经走了：回来的结果不再往 UI 上写 */
  private gone: boolean = false;
  private hidden: boolean = false;
  private voiceGen: number = 0;
  private voiceStarting: boolean = false;
  /** 已经收过摊：连点两次「结束」不会存两份档 */
  private ended: boolean = false;
  /** 这次面试的题段落点：每答完一题压一段，收摊时跟录音一起存档 */
  private segs: AudioSeg[] = [];
  /** 当前这一题的起点（录音字节）。-1 表示这一题没录 */
  @State private volume: number = 0;
  private segT0: number = -1;
  private segQ: string = '';
  private segNode: number = -1;

  onPageShow(): void {
    // 从设置页回来可能刚填了地址/Key，重新算一次
    this.aiReady = Cloud.judgeReady();
    if (this.gone || this.ended || this.qShow <= 0) {
      return;
    }
    this.hidden = false;
    if (this.voiceMode && !this.paused && !this.micAsk && !this.micOn && !this.voiceStarting) {
      this.startVoice();
    } else if (this.micOn) {
      this.startTick();
    }
  }

  aboutToAppear(): void {
    this.gone = false;
    this.hidden = false;
    this.aiReady = Cloud.judgeReady();
    const d: display.Display = display.getDefaultDisplaySync();
    this.vpH = d.height / d.densityPixels;
    const list: NodeState[] = emptyStates();
    const memos = Store.memos();
    // 先吃进跨次累积的掌握度：上次问过的节点，这次照样看得见
    for (let i = 0; i < TREE.length; i++) {
      const m = memos.find((memo: NodeMemo) => memo.idx === i) ?? null;
      if (m !== null) {
        list[i].level = m.level;
        list[i].fragility = m.fragility;
        list[i].reached = m.reached;
        list[i].cut = m.cut;
        list[i].practiced = m.practiced;
        // 跨次累积的叶子要跟着一起来，否则一进面试树就秃了
        list[i].cleared = m.cleared === undefined ? 0 : m.cleared;
      }
    }
    // 黄叶的欠账数跟树一起进页面：没练清几句，果实旁就挂几片黄叶
    const counts = Store.pendingCounts();
    for (let i = 0; i < TREE.length; i++) {
      list[i].pending = counts[i];
    }
    // 这次面试每个节点只抽 1 道题，优先抽没问过的
    this.plan = this.planQuestions(memos);
    this.order = this.planOrder();
    this.step = 0;
    this.curIdx = this.order[0];
    list[this.curIdx].reached = true;
    this.states = list;
    this.qIdx = this.plan.length > this.curIdx ? this.plan[this.curIdx] : 0;
    this.asked = 0;
    this.answer = '';
    this.qStart = Date.now();
    this.qShow = Date.now();
    this.lastLoud = Date.now();
    // 第一次进来先讲清为什么用麦克风；讲过就直接开
    this.voiceMode = Store.str('voice_pref', 'voice') === 'voice';
    if (this.voiceMode) {
      if (Store.bool('mic_ack', false)) {
        this.startVoice();
      } else {
        this.micAsk = true;
      }
    } else {
      this.micState = 'off';
      this.speakCur();
    }
  }

  /** 页面被覆盖或切后台：停止采集；回到 onPageShow 后按当前模式恢复。 */
  onPageHide(): void {
    this.hidden = true;
    Speech.stop();
    this.haltCapture(false);
  }

  /** 离开这一页（返回、被杀、跳结果页）一律关麦，不在后台偷听 */
  aboutToDisappear(): void {
    // 中途走人：在途判定直接丢掉，回来的结果不再往这页写
    this.gone = true;
    this.hidden = true;
    Speech.stop();
    this.haltCapture(!this.ended);
    this.queue = [];
    this.pending = [];
    if (this.drained !== null) {
      this.drained();
      this.drained = null;
    }
    if (this.saveFailed && this.pendingTake !== null) {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      Recorder.remove(ctx.filesDir + '/rec/' + this.pendingTake.file);
    }
  }

  /** 页面级统一停采集。临时隐藏时保留文件，退出页面才丢弃，正常结算保留文件。 */
  private haltCapture(discardAudio: boolean): void {
    this.voiceGen += 1;
    this.voiceStarting = false;
    Voice.setSoundListener(null);
    Voice.halt();
    this.micOn = false;
    this.stopTick();
    if (discardAudio) {
      if (Recorder.isOn() || this.recOn) {
        Recorder.discard();
      }
      this.recOn = false;
      this.segs = [];
      this.segT0 = -1;
    }
    // 正常结算不在此处 stop：takeAudio 会立即封口并取出文件名。
  }

  /**
   * 这次面试的走法：随机挑一格起手，然后沿模块顺序环形走完 14 格。
   *
   * 不整体打乱 —— 模块顺序本身是「模型 → 指令 → 知识 → 记忆 → 工具 → 编排 → 评估」的递进，
   * 打乱会把这条路径打散。但起点必须随机：固定从第 0 格起手时，
   * 点右上角「结束」的人每次都只走到前几格，编排和评估这两根枝永远问不到。
   */
  private planOrder(): number[] {
    const start: number = Math.floor(Math.random() * TREE.length);
    const out: number[] = [];
    for (let k = 0; k < TREE.length; k++) {
      out.push((start + k) % TREE.length);
    }
    return out;
  }

  /** 每个节点抽一道：没问过的优先，都问过就在三题里随机 */
  private planQuestions(memos: NodeMemo[]): number[] {
    const out: number[] = [];
    for (let i = 0; i < TREE.length; i++) {
      const n: number = TREE[i].questions.length;
      const m = memos.find((memo: NodeMemo) => memo.idx === i) ?? null;
      const done: number[] = m === null ? [] : m.asked;
      const rest: number[] = [];
      for (let j = 0; j < n; j++) {
        let seen: boolean = false;
        for (let k = 0; k < done.length; k++) {
          if (done[k] === j) {
            seen = true;
            break;
          }
        }
        if (!seen) {
          rest.push(j);
        }
      }
      const pool: number[] = rest.length > 0 ? rest : [0, 1, 2].slice(0, n);
      const pick: number = pool.length > 0 ? pool[Math.floor(Math.random() * pool.length)] : 0;
      out.push(pick);
    }
    return out;
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2500 });
    } catch (e) {
    }
  }

  private curNode(): TreeNodeLike {
    const i: number = Math.min(this.curIdx, TREE.length - 1);
    const r: TreeNodeLike = { name: TREE[i].name, module: TREE[i].module, count: TREE[i].questions.length };
    return r;
  }

  private curQ(): Question {
    const i: number = Math.min(this.curIdx, TREE.length - 1);
    const j: number = Math.min(this.qIdx, TREE[i].questions.length - 1);
    return TREE[i].questions[j];
  }

  /** 这句题干在题库里属于哪一面。查不到返回 0 */
  private lvOf(qText: string): number {
    for (let i = 0; i < TREE.length; i++) {
      const qs = TREE[i].questions;
      for (let j = 0; j < qs.length; j++) {
        if (qs[j].q === qText) {
          return qs[j].lv;
        }
      }
    }
    return 0;
  }

  /** 说明卡里点「开启麦克风」：记下已看过，再走系统权限框 */
  private askMic(): void {
    Store.put('mic_ack', true);
    Store.put('voice_pref', 'voice');
    this.micAsk = false;
    this.voiceMode = true;
    this.micState = 'start';
    this.startVoice();
  }

  /** 说明卡里点「改用打字」：不再开麦，下次进来也直接是打字 */
  private useType(): void {
    Store.put('mic_ack', true);
    Store.put('voice_pref', 'type');
    this.micAsk = false;
    this.setMode(false);
  }

  /** 开录。麦没开就不存在录音：录音是麦克风那条流的副产物 */
  private beginRec(): void {
    if (this.recOn || !this.voiceMode) {
      return;
    }
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ok: boolean = Recorder.start(ctx.filesDir);
    this.recOn = ok;
    if (ok) {
      this.markQ();
    } else {
      this.toast('这台设备没能开录音，这次面试就不回听了');
    }
  }

  /** 记下这一题的起点。按「已经写进文件的字节」，不按墙上时间 */
  private markQ(): void {
    if (!this.recOn) {
      return;
    }
    this.segT0 = Recorder.mark();
    const q: Question = this.curQ();
    this.segQ = q.q;
    this.segNode = this.curIdx;
  }

  /** 收这一题的一段。判完就压栈，换题前清指针 */
  private closeSeg(): void {
    if (!this.recOn || this.segT0 < 0) {
      return;
    }
    const t1: number = Recorder.mark();
    if (t1 > this.segT0) {
      this.segs.push({ node: this.segNode, q: this.segQ, t0: this.segT0, t1: t1 });
    }
    this.segT0 = -1;
  }

  /** 收摊：把录音关掉，凑成存档要的形状。没有可听的内容就返回 null */
  private takeAudio(): AudioRec | null {
    this.closeSeg();
    if (!this.recOn) {
      return null;
    }
    const r: AudioRecLike = Recorder.stop();
    this.recOn = false;
    if (r.bytes <= 0) {
      return null;
    }
    return { file: r.file, bytes: r.bytes, segs: this.segs };
  }

  @Builder RecCard() {
    Column() {
      Text('这次面试要不要录下来')
        .fontSize(FS.H)
        .fontColor(C.TEXT)
        .width('100%')

      Text('录的是声音本身，存成一段音频放在这台手机上，方便你事后回听：哪一题卡住了、哪句绕了、停下来那几秒在不在点上。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: 10 })

      Text('默认仅保存在本机。已授权云录音同步且配置后端时会上传。不录也可以继续面试。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: SP.S8 })

      // 勾上才记住这次的选择；不勾就是「只对这次面试有效」
      Row() {
        Text(this.recNever ? '✓' : '○')
          .fontSize(FS.LABEL)
          .fontColor(this.recNever ? C.AMBER_TX : C.DIM2)
        Text('以后不再问')
          .fontSize(FS.CAP)
          .fontColor(C.DIM2)
          .margin({ left: SP.S8 })
        Blank()
        Text('下次按这次的选择直接来')
          .fontSize(FS.XS)
          .fontColor(C.DIM2)
      }
      .width('100%')
      .padding({ top: 14, bottom: 2 })
      .onClick(() => {
        this.recNever = !this.recNever;
      })

      Row() {
        Column() {
          LineButton({ glass: true, label: '录这次面试', h: 44, onTap: () => {
            if (this.recNever) {
              Store.put('rec_ask', false);
              Store.put('rec_on', true);
            }
            this.decideRecording(true);
          } })
        }
        .layoutWeight(1)

        Column()
          .width(10)

        Column() {
          LineButton({ glass: true, label: '不录', warm: false, h: 44, onTap: () => {
            this.decideRecording(false);
            if (this.recNever) {
              Store.put('rec_ask', false);
              Store.put('rec_on', false);
            }
          } })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 14 })
    }
    .width(300)
    .padding(18)
    .backgroundColor(C.PANEL)
    .backdropBlur(36)
    .borderRadius(R.XL)
    .border({ width: 1, color: C.SHEET_EDGE })
    .onClick(() => {
    })
  }

  @Builder MicCard() {
    Column() {
      Text('选择回答方式')
        .fontSize(FS.H)
        .fontColor(C.TEXT)
        .width('100%')

      Text('语音模式会持续听取回答，并记录开口前的等待和停顿。你可以随时暂停或改用打字。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: 10 })

      Text('手机语音服务将声音转成文字。启用大模型后会发送回答进行判定。录音保存与云同步分别由设置中的授权控制。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: SP.S8 })

      Text('使用打字无需麦克风权限。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: SP.S8 })

      Row() {
        Column() {
          LineButton({ glass: true, label: '开启麦克风', h: 44, onTap: () => {
            this.askMic();
          } })
        }
        .layoutWeight(1)

        Column()
          .width(10)

        Column() {
          LineButton({ glass: true, label: '改用打字', warm: false, h: 44, onTap: () => {
            this.useType();
          } })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 18 })
    }
    .width(300)
    .padding(18)
    .backgroundColor(C.PANEL)
    .backdropBlur(36)
    .borderRadius(R.XL)
    .border({ width: 1, color: C.SHEET_EDGE })
    .onClick(() => {
    })
  }

  /**
   * 结束确认卡。跟 MicCard / RecCard 同一套规格（300 宽、18 内边距、SURFACE、R.XL、1px 描边），
   * 三个弹层摆在一起才像同一家的。
   * 主行动是「结束面试」（琥珀），「继续答」是灰的次行动 —— 但点遮罩也是继续答。
   */
  @Builder QuitCard() {
    Column() {
      Text('就测到这儿？')
        .fontSize(FS.H)
        .fontColor(C.TEXT)
        .width('100%')

      Text(this.saveFailed ? '本场尚未保存。离开会丢失本次回答和录音。' :
        (this.asked === 0 ? '还没有提交回答。退出后不会保存本场记录或录音。' :
        '已提交 ' + this.asked + ' 题。结束后只保存已提交的回答，不能继续本场面试。'))
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: 10 })

      Row() {
        Column() {
          LineButton({ glass: true, label: this.saveFailed ? '返回重试' : '继续答', warm: false, h: 44, onTap: () => {
            this.quitAsk = false;
          } })
        }
        .layoutWeight(1)

        Column()
          .width(10)

        Column() {
          LineButton({ glass: true, label: this.saveFailed ? '放弃保存' : (this.asked === 0 ? '退出面试' : '结束面试'), h: 44, onTap: () => {
            this.quitAsk = false;
            if (this.saveFailed || this.asked === 0) {
              this.haltCapture(true);
              Nav.back();
            } else {
              this.endSession();
            }
          } })
        }
        .layoutWeight(1)
      }
      .width('100%')
      .margin({ top: 18 })
    }
    .width(300)
    .padding(18)
    .backgroundColor(C.PANEL)
    .backdropBlur(36)
    .borderRadius(R.XL)
    .border({ width: 1, color: C.SHEET_EDGE })
    // 卡片自己吞点击：点正文不该关，点遮罩才关
    .onClick(() => {
    })
  }

  private speakCur(): void {
    // 全时收音时一律不念题：麦克风开着，读题声会被当成他的回答录进去
    if (this.voiceMode) {
      return;
    }
    if (Store.bool('tts_on', true)) {
      Speech.speak(this.curQ().q);
    }
  }

  /** 进面试就把麦克风开到底，直到离开这一页。中间换题不关。 */
  private async startVoice(): Promise<void> {
    if (this.micOn || this.voiceStarting || this.gone || this.hidden || this.ended || !this.voiceMode) {
      return;
    }
    const gen: number = this.voiceGen + 1;
    this.voiceGen = gen;
    this.voiceStarting = true;
    this.micState = 'start';
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // 电平回调：认「第一次开口」，同时抓「说话中间断了几次」
    this.volume = 0;
    Voice.setSoundListener((loud: boolean, level: number) => {
      if (gen !== this.voiceGen || this.gone || this.hidden || this.ended) {
        return;
      }
      this.volume = Math.min(16,Math.round(level/160));
      if (!loud) {
        return;
      }
      const now: number = Date.now();
      this.lastLoud = now;
      if (!this.spoke && this.qShow > 0) {
        this.spoke = true;
        this.hesit = now - this.qShow;
        this.pausing = false;
        return;
      }
      // 停够了又出声：这是一次卡顿，收口；不够算换气，不记
      if (this.pausing) {
        this.pausing = false;
      }
    });
    const draft: string = this.answer;
    const question: number = this.curIdx;
    const ok: boolean = await Voice.begin(ctx,
      (t: string, isFinal: boolean) => {
        if (gen !== this.voiceGen || this.gone || this.hidden || this.ended) {
          return;
        }
        // 判定期间不收字：那是上一问的收尾，别写进下一问的框里
        if (this.judging || this.recAsk || this.quitAsk) {
          return;
        }
        this.answer = (question === this.curIdx ? draft : '') + t;
      },
      (err: string) => {
        if (gen !== this.voiceGen || this.gone || this.hidden || this.ended) {
          return;
        }
        this.micOn = false;
        this.stopTick();
        // 出错不偷偷切打字：摆出「重听 / 改用打字」两个出口，让他自己选
        this.micState = 'error';
        if (err.length > 0) {
          this.voiceHint = err;
        }
      });
    if (gen !== this.voiceGen || this.gone || this.hidden || this.ended) {
      // Voice 自己的 generation 已负责释放 late success，这里不能 halt 其他页面的新会话。
      return;
    }
    this.voiceStarting = false;
    if (!ok) {
      this.micOn = false;
      this.micState = 'error';
      this.voiceHint = Voice.permOk ? '这台设备起不了语音识别' : '没拿到麦克风权限，改用打字也能测';
      return;
    }
    this.micOn = true;
    this.micState = 'listen';
    this.voiceMode = true;
    // 权限弹窗、引擎启动不算进他的犹豫里，从这一问真正可答的时候起表
    if (this.answer.length === 0 && this.segT0 < 0) {
      this.armTimer();
    } else {
      this.lastLoud = Date.now();
      this.pausing = false;
    }
    this.startTick();
    // 录音：总开关关着就静默不录；开着且「先问我」开着就弹一次，否则直接录
    if (!this.recordingDecided && !this.recOn && Store.bool('rec_on', true)) {
      if (Store.bool('rec_ask', true)) {
        this.recNever = false;
        this.recAsk = true;
      } else {
        this.decideRecording(true);
      }
    }
  }

  private startTick(): void {
    this.stopTick();
    // 500ms 一次：既够把「静了几秒」显示出来，也够把停顿抓准
    this.tickId = setInterval(() => {
      const now: number = Date.now();
      this.quiet = Math.floor((now - this.lastLoud) / 1000);
      // 开口之后声音断掉 3 秒以上：记一次卡顿，同一段停顿只记一次。
      // 阈值取 3 秒是为了放过换气：中文长句换气常常一秒多。
      if (this.spoke && !this.pausing && this.micOn && !this.judging && now - this.lastLoud >= 3000) {
        this.pausing = true;
        this.stalls += 1;
      }
    }, 500);
  }

  private stopTick(): void {
    if (this.tickId >= 0) {
      clearInterval(this.tickId);
      this.tickId = -1;
    }
  }

  /** 换一问：重新起表，把上一句的残字清掉，等他开口 */
  private armTimer(): void {
    this.qShow = Date.now();
    this.spoke = false;
    this.hesit = -1;
    this.lastLoud = Date.now();
    this.quiet = 0;
    this.stalls = 0;
    this.pausing = false;
    Voice.clearBuf();
    // 换题即换段：这一题的起点落在录音的当前位置上
    this.markQ();
  }

  /** 语音 / 打字：语音=全程收音不念题，打字=关麦、念题 */
  private setMode(voice: boolean): void {
    if (this.gone || this.hidden || this.ended || (voice && this.micOn)) {
      return;
    }
    this.voiceHint = '';
    this.paused = false;
    Store.put('voice_pref', voice ? 'voice' : 'type');
    if (voice) {
      Speech.stop();
      this.voiceMode = true;
      this.micState = 'start';
      this.startVoice();
      return;
    }
    this.voiceGen += 1;
    this.voiceStarting = false;
    Voice.halt();
    this.micOn = false;
    this.stopTick();
    this.voiceMode = false;
    this.micState = 'off';
    this.speakCur();
  }

  /** 状态点说什么：判定 / 在听 / 启动 / 出错 / 打字，一眼看见 */
  private pillState(): string {
    if (this.judging) {
      return 'judge';
    }
    if (this.micState === 'error') {
      return 'error';
    }
    if (this.micOn) {
      return 'listen';
    }
    return this.micState === 'start' ? 'start' : 'off';
  }

  private pillText(): string {
    if (this.judging) {
      return '在对照要点…';
    }
    if (this.micState === 'error') {
      return this.voiceHint.length > 0 ? this.voiceHint : '语音没起来';
    }
    if (this.micOn) {
      const s: string = this.quiet >= 3 ? ('在听 · 已静 ' + this.quiet + ' 秒') : '在听';
      return this.recOn ? (s + ' · 正在录') : s;
    }
    if (this.micState === 'start') {
      return '引擎启动中…';
    }
    return this.paused ? '已暂停' : '打字模式';
  }

  /**
   * 交这一答。
   *
   * 判定不再挡着下一题：答完立刻推进到下一问，判定丢后台队列，回来再往树上落。
   * 每道题独立、判定是纯函数（题 + 答 → 结论），并行不会串。
   * 唯一的硬约束是收摊时必须等在途的判完 —— 存档要读每一格的证据。
   */
  private async submit(unknown: boolean): Promise<void> {
    if (this.judging || this.ended || this.gone || this.hidden) {
      return;
    }
    const q: Question = this.curQ();
    const txt: string = this.answer.trim();
    if (!unknown && txt.length === 0) {
      this.toast('先写一句，或者点「我不知道」');
      return;
    }

    this.judging = true;
    try {
      // 判定要用的东西先快照：推进之后 curIdx / qIdx 都换人了，回不去
      const task: JudgeTask = {
        idx: this.curIdx,
        qIdx: this.qIdx,
        q: q,
        a: unknown ? '（我不知道）' : txt,
        seconds: this.qStart > 0 ? (Date.now() - this.qStart) / 1000 : 0,
        hesit: this.micOn ? this.hesit : -2,
        stalls: (this.micOn && this.spoke) ? this.stalls : -1
      };

      // 录音段按题切：必须在推进之前封口，否则这一题会跟下一题录成一段
      this.closeSeg();
      // 提交的手感放在这儿，不放在判定回来时 —— 那时人已经在答下一题
      Haptics.tap();

      if (unknown || !Cloud.judgeReady()) {
        // 不出网的两种：本地规则不到一毫秒，当场结掉，不进队列
        const res: ScoreResult = Engine.score(unknown ? '' : txt, q);
        this.settle(task, res);
        await this.finishNode();
        return;
      }

      // 出网的丢后台：并发上限 2，答得快也不会堆成一条长队
      this.enqueue(task);
      await this.finishNode();
    } finally {
      this.judging = false;
    }
  }

  /** 判定结果落地：写证据、改这一格的颜色、记进掌握度 */
  private settle(t: JudgeTask, res: ScoreResult): void {
    // 结算后隐藏页面只是停止采集；drain 中已排队的结果仍必须落到存档。
    if (this.gone) {
      return;
    }
    const vname: string = res.verdict === 2 ? 'pass' : (res.verdict === 1 ? 'edge' : 'fail');
    const ev: EvidenceRec = {
      q: t.q.q,
      a: t.a,
      verdict: vname,
      source: res.source,
      quote: res.quote,
      points: res.points,
      used: t.seconds,
      follow: false,
      hesit: t.hesit,
      stalls: t.stalls
    };
    const list: NodeState[] = this.states.slice();
    const st: NodeState = list[t.idx];
    st.evidence = st.evidence.concat([ev]);
    if (res.verdict === 2) {
      // 说清了：这一格算站住，树上转绿。三面等价的题，任一面讲透都算
      st.level = Math.max(st.level, 2);
      st.fragility = 'solid';
    } else if (res.verdict === 1) {
      // 擦边：碰到了，但没讲透 —— 树上落在 1 级，标站不稳
      st.level = Math.max(st.level, 1);
      st.fragility = 'fragile';
    }
    list[t.idx] = st;
    this.states = list;
    // 一题一次机会，不追问：擦边就记擦边，边界本来就该定在原地

  }

  // ==================== 后台判定队列 ====================

  private enqueue(t: JudgeTask): void {
    this.queue.push(t);
    this.pending.push(t);
    this.pump();
  }

  /** 拉起能起的请求；空转到底就叫醒等 drain 的人 */
  private pump(): void {
    while (this.running < this.CONC && this.queue.length > 0) {
      const t: JudgeTask = this.queue[0];
      this.queue = this.queue.slice(1);
      this.running += 1;
      this.runOne(t);
    }
    if (this.running === 0 && this.queue.length === 0 && this.drained !== null) {
      const done: () => void = this.drained;
      this.drained = null;
      done();
    }
  }

  private async runOne(t: JudgeTask): Promise<void> {
    let res: ScoreResult;
    try {
      res = await LlmJudge.judge(t.q, t.a);
    } catch (e) {
      res = Engine.score(t.a, t.q);
      res.source = '本地回退';
    }
    if (!this.gone && this.isPending(t.idx)) {
      this.pending = this.pending.filter((item: JudgeTask) => item.idx !== t.idx);
      this.settle(t, res);
    }
    this.running -= 1;
    this.pump();
  }

  private isPending(idx: number): boolean {
    return this.pending.some((t: JudgeTask) => t.idx === idx);
  }

  /** 结算最多再等 20 秒。未完成的题统一走本地判定，迟到的响应不得重复结算。 */
  private drain(): Promise<void> {
    if (this.pending.length === 0) {
      return Promise.resolve();
    }
    return new Promise<void>((resolve) => {
      const timer = setTimeout(() => {
        this.drained = null;
        this.queue = [];
        for (const task of this.pending) {
          const local = Engine.score(task.a, task.q);
          local.source = '本地回退';
          this.settle(task, local);
        }
        this.pending = [];
        resolve();
      }, 20000);
      this.drained = (): void => {
        clearTimeout(timer);
        resolve();
      };
    });
  }

  private async finishNode(): Promise<void> {
    // 换题不关麦克风：全时收音就是为了整个面试都能测到他什么时候开口
    // 上一问的残留一律清掉：他的话和判定理由都不能带进下一问
    this.answer = '';
    this.asked += 1;
    const list: NodeState[] = this.states.slice();
    // 这一题还在后台判就先别判成「未测」：等判定回来它自己定颜色，免得闪一下红
    if (list[this.curIdx].evidence.length === 0 && !this.isPending(this.curIdx)) {
      list[this.curIdx].fragility = 'unmeasured';
    }
    this.states = list;

    if (this.step + 1 >= TREE.length) {
      await this.endSession();
      return;
    }
    this.step += 1;
    this.curIdx = this.order[this.step];
    this.qIdx = this.curIdx < this.plan.length ? this.plan[this.curIdx] : 0;
    this.armTimer();
    this.qStart = Date.now();

    const l2: NodeState[] = this.states.slice();
    l2[this.curIdx].reached = true;
    this.states = l2;
    if (this.micOn) {
      this.micState = 'listen';
    }
    this.speakCur();
  }

  /** 收摊：麦克风到这一步才关 */
  private async endSession(): Promise<void> {
    if ((this.ended && !this.saveFailed) || this.gone) {
      return;
    }
    this.ended = true;
    this.judging = true;
    Speech.stop();
    // 先停麦、封口录音，再 drain：等待模型期间不允许新音频或新提交混进来。
    this.haltCapture(false);
    const take: AudioRec | null = this.saveFailed ? this.pendingTake : this.takeAudio();
    this.saveFailed = false;
    await this.drain();
    if (this.gone) {
      // 等待期间用户已离开：不保存半份结果、不跳页，本地文件随后由生命周期清掉。
      if (take !== null) {
        const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
        Recorder.remove(ctx.filesDir + '/rec/' + take.file);
      }
      return;
    }
    Session.review = null;
    // 这次面试真结果：只认真正问过主问的格子，不混累积表的种子值。
    // 结果页和存档共用本次主问的结果。
    const tested: boolean[] = [];
    const sLv: number[] = [];
    const sFr: string[] = [];
    for (let i = 0; i < TREE.length; i++) {
      const st: NodeState = this.states[i];
      let main: EvidenceRec | null = null;
      for (let j = 0; j < st.evidence.length; j++) {
        if (!st.evidence[j].follow) {
          main = st.evidence[j];
          break;
        }
      }
      if (main === null) {
        tested.push(false);
        sLv.push(0);
        sFr.push('unmeasured');
        continue;
      }
      tested.push(true);
      let lv: number = 0;
      if (main.verdict === 'pass') {
        // 这一格答透了就是熟果
        lv = 2;
      } else if (main.verdict === 'edge') {
        // 擦边只到 1 级：碰到了点，但没站住
        lv = 1;
      }
      sLv.push(lv);
      sFr.push(main.verdict === 'fail' ? 'fragile' : st.fragility);
    }
    let deepest: number = 0;
    for (let i = 0; i < TREE.length; i++) {
      if (sLv[i] > deepest) {
        deepest = sLv[i];
      }
    }
    let cut: number = -1;
    // 断口 = 这次面试问过、但一级都没站住（0 级）的树序第一格。擦边落在黄，不算断口。
    for (let i = 0; i < TREE.length; i++) {
      if (tested[i] && sLv[i] <= 0) {
        cut = i;
        break;
      }
    }

    const levels: number[] = [];
    const frags: string[] = [];
    for (let i = 0; i < TREE.length; i++) {
      levels.push(this.states[i].level);
      frags.push(this.states[i].fragility);
    }
    // 把每一句没说清的题攒下来，练习就从这里面挑
    const weak: WeakQ[] = [];
    for (let i = 0; i < TREE.length; i++) {
      const st: NodeState = this.states[i];
      for (let j = 0; j < st.evidence.length; j++) {
        const e = st.evidence[j];
        if (e.verdict !== 'fail' && e.verdict !== 'edge') {
          continue;
        }
        let dup: boolean = false;
        for (let k = 0; k < weak.length; k++) {
          if (weak[k].q === e.q) {
            dup = true;
            break;
          }
        }
        if (!dup) {
          // 漏了哪几点要一起存 —— 练习不是重答整题，是照着漏的那一点问
          const gaps: string[] = [];
          let missN: number = 0;
          if (e.points !== undefined) {
            for (let k = 0; k < e.points.length; k++) {
              const ph = e.points[k];
              const source = TREE[i].questions[this.plan[i]];
              const needed = source.must?.includes(ph.i) || source.anyOf?.includes(ph.i) ||
                (!source.must && !source.anyOf);
              if (needed && ph.hit < 2) {
                const lbl: string = ph.l !== undefined && ph.l.length > 0 ? ph.l : ('要点' + ph.i);
                gaps.push(lbl);
                missN += ph.hit === 0 ? 2 : 1;
              }
            }
          }
          const w: WeakQ = {
            nodeIdx: i,
            nodeName: TREE[i].name,
            module: TREE[i].module,
            q: e.q,
            a: e.a,
            verdict: e.verdict,
            gaps: gaps,
            missN: missN,
            atCut: i === cut
          };
          weak.push(w);
        }
      }
    }
    const rec: SessionRecord = {
      ts: Date.now(),
      deepest: deepest,
      cutName: cut >= 0 ? TREE[cut].name : '',
      asked: this.asked,
      levels: levels,
      frags: frags,
      weak: weak,
      tested: tested,
      sLv: sLv,
      sFr: sFr
    };
    if (take !== null) {
      rec.audio = take;
    }
    if (!Store.save(rec)) {
      this.toast('未能保存本场，请检查存储空间后重试');
      this.saveFailed = true;
      this.pendingTake = take;
      this.judging = false;
      return;
    }
    // 整场收摊：把这棵树的形态换成这次的面
    Store.replaceMemos(rec, this.plan);
    this.trimTakes();
    for (let i = 0; i < this.states.length; i++) {
      this.states[i].reached = tested[i];
      this.states[i].level = sLv[i];
      this.states[i].fragility = sFr[i];
    }
    Session.put(this.states, this.asked, deepest, cut);
    Nav.replace('pages/Result');
  }

  /** 录音留最近 8 场。档案能留 20 条，音频一秒 32KB，留不了那么多 */
  private trimTakes(): void {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    Recorder.keepLatest(ctx.filesDir, 8);
  }

  @State private entered: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 全站统一背景：季节视频 + 重度毛玻璃 + 浓白纱（见 components/PageBg.ets）
      PageBg()

      // 面试不显示能力树，也没有可拖动的题卡层：整页就是「题干（可滚）+ 作答栏」，
      // 和练习页、结果页一样是一层铺满的常规页面。
      Column() {
        // 行头：第几格 · 模块 + 结束。与练习页同一条左边线、同一处命中区做法。
        Row() {
          Text('第 ' + (this.step + 1) + ' / ' + TREE.length + ' 题 · ' + this.curNode().module)
            .fontSize(FS.CAP)
            .fontColor(C.DIM2)
            .letterSpacing(1.2)
          Blank()
          Row() {
            Text(this.saveFailed ? '重试保存' : '结束')
              .fontSize(FS.CAP)
              .fontColor(this.judging ? C.DIM2 : C.DIM)
          }
          .constraintSize({ minWidth: 44, minHeight: 44 })
          .justifyContent(FlexAlign.End)
          .alignItems(VerticalAlign.Center)
          .onClick(() => {
            if (this.saveFailed) {
              this.endSession();
            } else if (!this.judging) {
              // 结束要二次确认：收摊是存档动作，误触一次这场就回不来了
              this.quitAsk = true;
            }
          })
        }
        .width('100%')
        .padding({ left: SP.S26, right: SP.S26 })
        .margin({ top: 10 })

        // 进度线：把「第 n / 14 格」那行小字变成看得见的长度。
        // 线跟着顶栏走，不占中间那段空白，也不抢题干的戏；
        // 琥珀只填「已经走到的那一格」，答一题长一截（Progress 自带平滑过渡）。
        Row() {
          Progress({
            value: this.step + 1,
            total: TREE.length,
            type: ProgressType.Linear
          })
            .color(C.AMBER)
            .backgroundColor(C.TRACK)
            .style({ strokeWidth: 3 })
            .width('100%')
        }
        .width('100%')
        .padding({ left: SP.S26, right: SP.S26 })
        .margin({ top: 2 })

        // 题干：题长了自己滚，不再靠拖动题卡层来腾地方
        Scroll() {
          Column() {
            Text(this.curQ().q)
              .fontSize(FS.Q)
              .fontColor(C.TEXT2)
              .lineHeight(fs(FS.Q, LH.Q))
              .width('100%')
          }
          .width('100%')
          .padding({ left: SP.S26, right: SP.S26, top: SP.S20, bottom: SP.S12 })
          .alignItems(HorizontalAlign.Start)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .align(Alignment.TopStart)

        // 作答栏固定在底部，占可用高度的 45%。
        // 栏内纵向排布：状态行 / 输入框与提交按钮 / 底行，
        // 用 Blank 撑开，别把按钮挤出屏幕、别压掉 44/48 的最小命中区。
        Column() {
          Row() {
            StatusPill({ state: this.pillState(), text: this.pillText(), level: this.volume })
              .layoutWeight(1)
            if (this.voiceMode && (this.micOn || this.paused)) {
              LinkText({ label: this.paused ? '继续说' : '暂停', warm: true, onTap: () => {
                if (this.paused) {
                  this.setMode(true);
                } else {
                  this.editDraft();
                }
              } })
            }
            ModeTabs({ voice: this.voiceMode, onSwitch: (v: boolean) => {
              this.setMode(v);
            } })
          }
          .width('100%')
          .visibility(this.keyboardOpen ? Visibility.None : Visibility.Visible)

          if (!this.keyboardOpen && this.micState === 'error') {
            Row() {
              LinkText({ label: '重听一次', warm: true, onTap: () => {
                this.setMode(true);
              } })
              LinkText({ label: '改用打字', onTap: () => {
                this.setMode(false);
              } })
              Blank()
            }
            .width('100%')
          }

          // 输入框按算出来的余量定高，多出来的空间真正落在能写字的地方
          AnswerInput({
            text: this.answer,
            onEdit: () => { this.editDraft(); },
            placeholder: this.voiceMode ? '说出来的话落在这里，可以改' : '一句话就够',
            active: !this.judging && !this.saveFailed,
            busy: this.judging,
            boxH: this.inputH(),
            glass: true,
            onChange: (v: string) => {
              this.answer = v;
            },
            onSubmit: () => {
              this.submit(false);
            }
          })

          Blank()

          Row() {
            LinkText({ label: '我不知道', onTap: () => {
              this.submit(true);
            } })
            Blank()
            Tag({
              label: this.aiReady ? 'AI 优先' : '本地判定',
              // 这是「这场谁判」的状态说明，不是行动：琥珀描边会和「答」抢同一个层级。
              // 琥珀在这一屏只留给能点的主行动，状态记号一律灰描边。
              warm: false,
              onTap: () => {
                if (this.aiReady) {
                  this.toast('模型不可用时按本地规则判定，结果页会标明来源');
                } else {
                  Nav.to('pages/Settings');
                }
              }
            })
          }
          .width('100%')
        }
        .width('100%')
        // 用 minHeight 而不是 height：平时就是 45% 屏高；
        // 系统字号放大到 200% 时栏内文字撑高，栏可以自己长、不会把字切掉，
        // 让出的空间由上面 layoutWeight(1) 的题干 Scroll 收（题目本来就能滚）。
        .constraintSize({ minHeight: this.barH() })
        .justifyContent(FlexAlign.Start)
        .padding({ left: SP.S26, right: SP.S26, top: SP.S8, bottom: this.keyboardOpen ? 4 : SP.S12 + this.safeBottom })
        // 毛玻璃作答栏：26% 白 + 背景模糊，上沿一条高光、两个上圆角，
        // 让它和上半屏的「视频 + 薄纱」是同一种材质，不再是死白一块。
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .linearGradient({ angle: 130, colors: [['#87FFFDF2',0],['#45F9FAF3',1]] })
        .backdropBlur(38)
        .borderRadius({ topLeft: R.XL, topRight: R.XL })
        .border({ width: { top: 1 }, color: C.SHEET_EDGE })
        .shadow({ radius: 18, color: '#14243120', offsetX: 0, offsetY: -4 })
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

      // 麦克风说明：先讲用途，再交给系统权限框
      if (this.micAsk) {
        MaskCard({ onClose: () => {
          this.useType();
        } }) {
          this.MicCard()
        }
      }

      // 录音同意：开麦之后单独问一句，不录也能接着测
      if (this.recAsk) {
        MaskCard({ onClose: () => {
          this.decideRecording(false);
        } }) {
          this.RecCard()
        }
      }

      // 结束确认：点遮罩等于「继续答」，不收摊
      if (this.quitAsk) {
        MaskCard({ onClose: () => {
          this.quitAsk = false;
        } }) {
          this.QuitCard()
        }
      }
    }
    .width('100%')
    .height('100%')
  }

  /**
   * 作答栏目标高度：整屏高度的 45%（题干吃掉剩下 55%）。
   * 口径按物理整屏（vpH）算，而不是扣掉状态栏/手势条后的可用高 ——
   * 口径按物理整屏计算，不再扣除状态栏和手势条。
   */
  private barH(): number {
    return this.keyboardOpen ? 0 : this.vpH * Measure.BAR_RATIO;
  }

  /**
   * 作答栏里给输入框留的高度 = 栏高 − 其它固定件。
   * 20 上下内边距 + 48 状态行 + 48 提交按钮 + 10 输入区间距
   * + 46 底行（Tag 44 + margin 2）+ 出错时多一行 44。
   * 下限 56：极矮屏上作答栏再挤也得让输入框能看清一行多。
   */
  private inputH(): number {
    const extra: number = this.micState === 'error' ? 44 : 0;
    const fixed: number = 20 + 48 + 48 + 10 + 46 + extra;
    return Math.max(56, this.barH() - fixed);
  }

  pageTransition() {
    PageTransitionEnter({ duration: 370, curve: Curve.EaseOut }).opacity(0)
    PageTransitionExit({ duration: 240, curve: Curve.EaseIn }).opacity(0)
  }
}

/** 只取用得到的字段，减少模板里的取值层级 */
interface TreeNodeLike {
  name: string;
  module: string;
  count: number;
}
