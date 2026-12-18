import { NodeHistory } from '../components/NodeHistory';
import { NodeList } from '../components/NodeList';
import { Review, LEVELS } from '../logic/Review';
import { BranchFocus } from '../components/BranchFocus';
import { VEIL } from '../components/PageBg';
import { Season } from '../logic/Season';
import { C, FS, R, fs, LH, SP } from '../logic/Theme';
import { TREE, MODULE_LABELS } from '../model/TreeData';
import { NodeState, EvidenceRec, NodeMemo, SessionRecord, AudioRec, AudioSeg } from '../model/Types';
import { TreePainter } from '../logic/TreePainter';
import { Session, Store } from '../logic/Store';
import { Nav } from '../logic/Nav';
import { LinkText, LineButton, MaskCard, SheetMask, CloseDot } from '../components/UiKit';
import { PageBg } from '../components/PageBg';
import { display } from '@kit.ArkUI';
import { Take } from '../logic/Take';
import { Recorder } from '../logic/Recorder';
import { common } from '@kit.AbilityKit';
import { fileIo as fileFs } from '@kit.CoreFileKit';
import { Cloud } from '../logic/Cloud';

@Entry
@Component
struct Result {
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @State states: NodeState[] = [];
  @State private focus: number = -1;

  @State private returning: boolean = false;
  @State private sceneReady: boolean = false;
  private practiceNode: number = -1;
  private practiceSlot: number = -1;
  private originX: number = 0;
  private originY: number = 0;

  onBackPress(): boolean {
    if (this.refOpen) {
      this.refOpen = false;
      return true;
    }
    if (this.legendOpen) {
      this.legendOpen = false;
      return true;
    }
    if (this.listenOpen) {
      this.closeListen();
      return true;
    }
    if (this.sheetIdx >= 0) {
      this.closeSheet();
      return true;
    }
    if (this.focus >= 0) {
      this.zoom(-1);
      return true;
    }
    return false;
  }

  private zoom(idx: number): void {
    if (idx < 0) {
      this.returning = true;
      return;
    }
    this.practiceSlot = -1;
    this.sceneReady = false;
    this.returning = false;
    this.focus = idx;
  }

  @State sheetIdx: number = -1;
  @State listOpen: boolean = false;
  @State recommended: number = -1;
  @State hasData: boolean = false;
  /** 首屏结论：这次面试问到几格、最深站在哪、断口在哪，纯数据拼不走模型 */
  @State lead: string = '';
  @State deltaLine: string = '';
  /** 空态提示：一次都没测到时的说明句，非空才渲染 */
  @State emptyHint: string = '';
  /** 图例收进「？」弹层，首屏让给树和结论 */
  @State legendOpen: boolean = false;
  /** 参考答案弹窗：点证据里的那一行才弹，不占版面 */
  @State refOpen: boolean = false;
  @State refQ: string = '';
  @State refRef: string = '';
  /** 复盘：这张脸讲的是历史里的某一次面试，不是刚刚这次面试 */
  @State reviewing: boolean = false;
  @State reviewWhen: string = '';
  private reviewRec: SessionRecord | null = null;
  /**
   * 首页「查看面试树」进来的：树按最近一次存档画，但当结束页用 —— 果实能点、能练。
   * 从练习页回来时不拿 Session.states 覆盖（那是内存里另一场的东西），只刷欠账重绘。
   */
  private replaying: boolean = false;
  /** 回听面板：点哪一题，从哪一题开头放 */
  @State listenOpen: boolean = false;
  @State playSeg: number = -1;
  @State playing: boolean = false;
  @State playPos: number = 0;
  @State private peaks: number[] = [];
  @State private playEnded: boolean = false;
  private waveScale: number = 32768;
  private waveStart: number = 0;
  private waveLength: number = 1;
  @State playHint: string = '';
  /** 这次面试录音只解一次 JSON，build 里会反复问 */
  private audioCache: AudioRec | null = null;
  private audioLoaded: boolean = false;
  /** 从更多菜单选择删除后，三秒内再次确认才删除。 */
  private audioOp: number = 0;
  private audioBusy: boolean = false;
  private downloadingPath: string = '';
  private hidden: boolean = false;
  private gone: boolean = false;

  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  /** 屏宽自适应系数：逻辑坐标 300×420 乘它落到屏幕上 */
  private s: number = 1;

  /** 从练习页回来时，把练过的结果同步上来并重绘 */
  onPageShow(): void {
    if (this.practiceNode >= 0) {
      this.returning = false;
      this.sceneReady = false;
      this.focus = this.practiceNode;
      this.practiceNode = -1;
    }
    this.hidden = false;
    // 复盘只看存档，别让当前累积的叶子盖到那次面试的树上
    if (this.reviewing) {
      return;
    }
    if (this.replaying) {
      this.refreshPending();
      if (this.ready) {
        this.draw();
      }
      return;
    }
    if (Session.states.length === 0) {
      return;
    }
    this.states = Session.states.slice();
    this.refreshPending();
    if (this.ready) {
      this.draw();
    }
  }

  aboutToAppear(): void {
    this.hidden = false;
    this.gone = false;
    const d: display.Display = display.getDefaultDisplaySync();
    // 结果页把首屏留给更多树；绘制、标签和触摸命中仍共用同一系数
    this.s = Math.min(TreePainter.scaleFor(d.width / d.densityPixels) * 0.86, (d.width / d.densityPixels - 52) / TreePainter.W);
    const rv: SessionRecord | null = Session.review;
    if (rv !== null) {
      this.buildReview(rv);
      return;
    }
    // 首页「查看面试树」：先把最近一次存档摆成那场的脸，再翻回结束页的身份 —— 能点能练
    const rp: SessionRecord | null = Session.replay;
    if (rp !== null) {
      Session.replay = null;
      this.buildReview(rp);
      this.reviewing = false;
      this.replaying = true;
      this.refreshPending();
      return;
    }
    if (Session.states.length === 0) {
      this.hasData = false;
      return;
    }
    this.hasData = true;
    this.states = Session.states;
    this.refreshPending();

    // 走到这儿就算摸过底了：下次回首页，入口分成面试和练习两块
    Store.put('probe_done', true);

    const recent = Store.history();
    if (recent.length > 0) {
      this.describe(recent[0], recent);
    }
  }

  private describe(rec: SessionRecord, history: SessionRecord[]): void {
    const n = Review.count(rec);
    this.lead = Review.summary(rec);
    this.emptyHint = n === 0 ? '这次没有提交回答，不参与面试对比。' : '';
    const previous = history.find((r: SessionRecord) => r.ts < rec.ts && Review.count(r) > 0);
    this.deltaLine = n && previous ? Review.changes(rec, previous)[0] : '';

  }

  private buildReview(rec: SessionRecord): void {
    this.reviewing = true;
    this.reviewRec = rec;
    this.reviewWhen = '复盘 · ' + Review.fmtTs(rec.ts) + '    已答 ' + Review.count(rec) + ' / ' + TREE.length;
    this.hasData = true;
    const states: NodeState[] = [];
    for (let i = 0; i < TREE.length; i++) {
      const tested = Review.tested(rec, i);
      const level = tested ? Review.level(rec, i) : 0;
      const evidence: EvidenceRec[] = [];
      for (const w of rec.weak) {
        if (tested && w.nodeIdx === i) {
          evidence.push({ q: w.q, a: w.a, verdict: w.verdict, quote: '', used: 0, follow: false });
        }
      }
      states.push({ id: TREE[i].id, level: level, reached: tested,
        fragility: !tested ? 'unmeasured' : (level === 2 ? 'solid' : 'fragile'),
        practiced: false, practicePass: 0, cut: false, evidence: evidence });
    }
    this.states = states;
    this.describe(rec, Store.history());
  }

  private draw(): void {
    this.ctx.setTransform(this.s, 0, 0, this.s, 0, 0);
    TreePainter.paint(this.ctx, this.states, this.reviewing);
  }

  /**
   * 判定那一行。措辞统一成测量档位，不用「通过/没过」这种算分说法：
   * 说清了 / 擦边 / 没说清。
   * 老存档里可能有模型追问的那几条，仍按追问的说法显示，新记录不会再出现。
   */
  private verdictLine(ev: EvidenceRec): string {
    if (ev.follow) {
      if (ev.verdict === 'pass') {
        return '追问 · 接住了';
      }
      if (ev.verdict === 'edge') {
        return '追问 · 只沾到边';
      }
      if (ev.verdict === 'na') {
        return '追问 · 没判出来';
      }
      return '追问 · 没接住';
    }
    if (ev.verdict === 'pass') {
      return '说清了';
    }
    if (ev.verdict === 'edge') {
      return '擦边';
    }
    if (ev.verdict === 'na') {
      return '未判定';
    }
    return '没说清';
  }

  private hesitLine(ev: EvidenceRec): string {
    let h: number = -2;
    const raw: number | undefined = ev.hesit;
    if (raw !== undefined) {
      h = raw;
    }
    if (h >= 0) {
      const s: number = h / 1000;
      // 只报事实（静了几秒），不补评判句 —— 跟「停住几次」那行保持一致
      const digits: number = s >= 20 ? 0 : 1;
      return '题干出来静了 ' + s.toFixed(digits) + ' 秒才开口';
    }
    if (h === -1) {
      return '这一问从头到尾没开口';
    }
    return '';
  }

  /**
   * 流利性那一行：开口之后说到一半停住过几次。
   * 只有语音作答才有这栏；打字作答（-1）、这一问没开口，都不写。
   */
  private pauseLine(ev: EvidenceRec): string {
    const n: number | undefined = ev.stalls;
    if (n === undefined || n < 0) {
      return '';
    }
    if (n === 0) {
      return '一口气说完，中间没停';
    }
    if (n <= 2) {
      return '说到一半停住 ' + n + ' 次';
    }
    return '说到一半停住 ' + n + ' 次';
  }

  /** 时间戳写成 11/23 18:02 这种给人看的样子 */
  /** 这次面试有没有录音可听：复盘读那次面试，正常读最近存下的那条。取一次就缓存，别在 build 里反复解 JSON */
  private audioOf(): AudioRec | null {
    if (!this.audioLoaded) {
      this.audioLoaded = true;
      if (this.reviewing) {
        this.audioCache = (this.reviewRec !== null && this.reviewRec.audio !== undefined)
          ? this.reviewRec.audio : null;
      } else {
        const h: SessionRecord[] = Store.history();
        this.audioCache = (h.length > 0 && h[0].audio !== undefined) ? h[0].audio : null;
      }
    }
    return this.audioCache;
  }

  private segsOf(): AudioSeg[] {
    const a: AudioRec | null = this.audioOf();
    return a === null ? [] : a.segs;
  }

  private takePath(a: AudioRec): string {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return ctx.filesDir + '/rec/' + a.file;
  }

  private durOf(seg: AudioSeg): number {
    return Math.max(0, Math.round((seg.t1 - seg.t0) / Take.BPM / 1000));
  }

  private mmss(sec: number): string {
    const m: number = Math.floor(sec / 60);
    const s: number = sec % 60;
    return m + ':' + (s < 10 ? ('0' + s) : ('' + s));
  }

  /** 入口旁边一行：几题、一共多长 */
  private listenLine(): string {
    const a: AudioRec | null = this.audioOf();
    if (a === null) {
      return '';
    }
    const sec: number = Math.round(a.bytes / Take.BPM / 1000);
    return a.segs.length + ' 题 · ' + Math.floor(sec / 60) + ' 分 ' + (sec % 60) + ' 秒';
  }

  private openListen(): void {
    this.stopPlay();
    this.listenOpen = true;
    this.playHint = '';
  }

  private closeListen(): void {
    this.audioOp += 1;
    this.listenOpen = false;
    this.playing = false;
    this.playSeg = -1;
    this.playPos = 0;
    this.playHint = '';
    Take.release();
  }

  private audioValid(op: number): boolean {
    return op === this.audioOp && !this.gone && !this.hidden && (this.listenOpen || this.sheetIdx >= 0);
  }

  /** 本地文件被清理或换设备恢复记录时，用记录 UID 拉回云端 WAV。 */
  private async ensureAudio(op: number, path: string, ts: number): Promise<boolean> {
    let ok: boolean = await Take.open(path);
    if (!this.audioValid(op)) {
      return false;
    }
    if (ok) {
      return true;
    }
    const uid: string = Store.uidForTs(ts);
    if (Store.audioKey(uid).length === 0 || this.audioBusy) {
      return false;
    }
    this.audioBusy = true;
    try {
      const dir: string = path.substring(0, path.lastIndexOf('/'));
      try {
        if (!fileFs.accessSync(dir)) {
          fileFs.mkdirSync(dir, true);
        }
      } catch (e) {
        return false;
      }
      this.downloadingPath = path;
      ok = await Cloud.downloadAudio(uid, path);
      if (!this.audioValid(op)) {
        // 仅自己仍持有下载目标时清理；同路径新 op 已接手时不能误删新文件。
        if (this.downloadingPath === path) {
          this.cleanupDownload(path);
        }
        return false;
      }
      if (!ok) {
        return false;
      }
      return await Take.open(path);
    } finally {
      this.audioBusy = false;
      if (this.downloadingPath === path) {
        this.downloadingPath = '';
      }
    }
  }

  private cleanupDownload(path: string = ''): void {
    let target: string = path;
    if (target.length === 0) {
      target = this.downloadingPath;
    }
    if (this.downloadingPath === target) {
      this.downloadingPath = '';
    }
    if (target.length > 0) {
      // 取消/隐藏只清临时文件。正式 WAV 只能由明确的删除记录或清空录音操作删除。
      Recorder.remove(target + '.download');
    }
  }

  // Recorder 写入 44 字节 WAV 头，分段偏移相对 PCM。分块读，切换题目时丢弃旧结果。
  private async loadWave(path: string, seg: AudioSeg, op: number): Promise<void> {
    const size = seg.t1 - seg.t0;
    if (seg.t0 < 0 || size < 2) {
      return;
    }
    const peaks: number[] = new Array<number>(48).fill(0);
    const buffer = new ArrayBuffer(65536);
    let fd = -1;
    try {
      const file = await fileFs.open(path, fileFs.OpenMode.READ_ONLY);
      fd = file.fd;
      fileFs.lseek(fd, 44 + seg.t0);
      let pos = 0;
      while (pos < size && this.audioValid(op)) {
        const count = await fileFs.read(fd, buffer, {
          length: Math.min(buffer.byteLength, size - pos)
        });
        if (count < 2) {
          return;
        }
        const pcm = new Int16Array(buffer, 0, Math.floor(count / 2));
        for (let j = 0; j < pcm.length; j++) {
          const k = Math.floor((pos + j * 2) * peaks.length / size);
          peaks[k] = Math.max(peaks[k], Math.abs(pcm[j]));
        }
        pos += count;
      }
      if (this.audioValid(op)) {
        this.waveStart = seg.t0 / Take.BPM;
        this.waveLength = size / Take.BPM;
        // 低音量片段按相对峰值显示，给底噪保留余量。
        this.waveScale = Math.max(600, peaks.reduce((a: number, b: number) => Math.max(a, b), 0));
        this.peaks = peaks;
      }
    } catch (e) {
      if (this.audioValid(op)) {
        this.peaks = [];
      }
    } finally {
      if (fd >= 0) {
        try {
          fileFs.closeSync(fd);
        } catch (e) {
          console.warn('波形文件已关闭或不可用');
        }
      }
    }
  }

  @Builder Wave() {
    if (this.peaks.length > 0 && this.playSeg >= 0) {
      Row({ space: 2 }) {
        ForEach(this.peaks, (peak: number, index: number) => {
          Column()
            .layoutWeight(1)
            .height(2 + 30 * Math.sqrt(peak / this.waveScale))
            .borderRadius(3)
            .backgroundColor(index * this.waveLength < (this.playPos - this.waveStart) * this.peaks.length
              ? C.AMBER : '#68455144')
        }, (peak: number, index: number) => index + '_' + peak)
      }
      .height(36)
      .width('100%')
      .margin({ top: SP.S8 })
    }
  }

  /** 点某一题：seek 到这一题的头，播到这一题的尾 */
  private async playAt(i: number): Promise<void> {
    const a: AudioRec | null = this.audioOf();
    if (a === null || i < 0 || i >= a.segs.length) {
      return;
    }
    const seg: AudioSeg = a.segs[i];
    const op: number = this.audioOp + 1;
    this.audioOp = op;
    this.playHint = '';
    this.playEnded = false;
    const hist: SessionRecord[] = Store.history();
    const ts: number = this.reviewRec !== null ? this.reviewRec.ts : (hist.length > 0 ? hist[0].ts : 0);
    const ok: boolean = await this.ensureAudio(op, this.takePath(a), ts);
    if (!this.audioValid(op)) {
      return;
    }
    if (!ok) {
      this.playHint = '这段录音打不开了 —— 可能已经被清掉了';
      this.stopPlay();
      this.toast('这段录音打不开了 —— 可能已经被清掉了');
      return;
    }
    if (!this.audioValid(op)) {
      return;
    }
    Take.setHooks((ms: number) => {
      if (this.audioValid(op)) {
        this.playPos = ms;
      }
    }, () => {
      if (this.audioValid(op)) {
        this.playPos = Math.ceil(seg.t1 / Take.BPM);
        this.playEnded = true;
        this.playing = false;
      }
    });
    this.peaks = [];
    this.loadWave(this.takePath(a), seg, op).catch(() => {
      // 波形读取失败不打断回听。
    });
    this.playSeg = i;
    this.playing = true;
    this.playPos = Math.floor(seg.t0 / Take.BPM);
    const played: boolean = await Take.playFrom(Math.floor(seg.t0 / Take.BPM), Math.floor(seg.t1 / Take.BPM));
    if (this.audioValid(op) && !played) {
      this.playing = false;
      this.playHint = '这段录音没能播放';
    }
  }

  private async togglePlay(): Promise<void> {
    if (this.playSeg < 0) {
      return;
    }
    const a: AudioRec | null = this.audioOf();
    if (a === null || this.playSeg >= a.segs.length) {
      return;
    }
    if (this.playing) {
      Take.pause();
      this.playing = false;
      return;
    }
    if (this.playEnded) {
      await this.playAt(this.playSeg);
      return;
    }
    const seg: AudioSeg = a.segs[this.playSeg];
    const op: number = this.audioOp;
    this.playing = true;
    const played: boolean = await Take.playFrom(this.playPos, Math.floor(seg.t1 / Take.BPM));
    if (this.audioValid(op) && !played) {
      this.playing = false;
    }
  }

  /** 这一题放到第几秒 / 共几秒 */
  private segClock(i: number): string {
    const a: AudioRec | null = this.audioOf();
    if (a === null || i < 0 || i >= a.segs.length) {
      return '';
    }
    const seg: AudioSeg = a.segs[i];
    if (this.playSeg !== i) {
      return this.mmss(this.durOf(seg));
    }
    const cur: number = Math.max(0, Math.round((this.playPos - seg.t0 / Take.BPM) / 1000));
    return this.mmss(Math.min(cur, this.durOf(seg))) + ' / ' + this.mmss(this.durOf(seg));
  }

  /** 这道题的录音在哪一段。没录到返回 -1 */
  private segOfQ(q: string): number {
    const a: AudioRec | null = this.audioOf();
    if (a === null) {
      return -1;
    }
    for (let i = 0; i < a.segs.length; i++) {
      if (a.segs[i].q === q) {
        return i;
      }
    }
    return -1;
  }

  /** 这一格录到的所有段。复盘时没有逐题原话，就靠它把当时问过的题列出来 */
  private segsIdxOfNode(n: number): number[] {
    const out: number[] = [];
    const a: AudioRec | null = this.audioOf();
    if (a === null) {
      return out;
    }
    for (let i = 0; i < a.segs.length; i++) {
      if (a.segs[i].node === n) {
        out.push(i);
      }
    }
    return out;
  }

  private segText(k: number): string {
    const a: AudioRec | null = this.audioOf();
    if (a === null || k < 0 || k >= a.segs.length) {
      return '';
    }
    return a.segs[k].q;
  }

  private segButton(k: number): string {
    const a: AudioRec | null = this.audioOf();
    if (a === null || k < 0 || k >= a.segs.length) {
      return '';
    }
    if (this.playSeg === k) {
      return this.playing ? '在放 · 点一下停' : (this.playEnded ? '再听一次' : '已停 · 点一下接着听');
    }
    return '听这一段 · ' + this.mmss(this.durOf(a.segs[k]));
  }

  private tapSeg(k: number): void {
    if (k < 0) {
      return;
    }
    if (this.playSeg === k && this.playing) {
      Take.pause();
      this.playing = false;
      return;
    }
    if (this.playSeg === k) {
      this.togglePlay();
      return;
    }
    this.playAt(k);
  }

  private stopPlay(): void {
    this.audioOp += 1;
    Take.pause();
    Take.setHooks(null, null);
    this.playing = false;
    this.playSeg = -1;
    this.playPos = 0;
  }

  /** 关弹层顺手把声音停掉：别让它跟着页面走 */
  private closeSheet(): void {
    this.sheetIdx = -1;
    // 回听面板也可以盖住这个 sheet；关闭底层 sheet 不应打断上层的回听。
    if (this.listenOpen) {
      return;
    }
    this.stopPlay();
  }

  private tapDelete(): void {
    this.getUIContext().showAlertDialog({
      title: '删除本次面试？',
      message: '本次回答和录音将被删除。' + (Cloud.on() ? '同时删除对应云端记录。' : '') + '此操作无法撤销。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', fontColor: C.DANGER, action: () => { this.deleteRecord(); } }
    });
  }

  private deleteRecord(): void {
    if (this.reviewRec === null) {
      return;
    }
    this.audioOp += 1;
    const ts: number = this.reviewRec.ts;
    const a: AudioRec | null = this.audioOf();
    if (!Store.removeHistory(ts)) {
      this.toast('删除失败，请检查存储空间后重试');
      return;
    }
    if (a !== null) {
      const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      Recorder.remove(ctx.filesDir + '/rec/' + a.file);
    }
    Session.review = null;
    Take.release();
    this.cleanupDownload();
    Nav.back();
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 2500 });
    } catch (e) {
    }
  }

  /** 这道题在题库里配的参考答案。追问题不在题库里，返回空串 */
  private refOf(qText: string): string {
    for (let i = 0; i < TREE.length; i++) {
      const qs = TREE[i].questions;
      for (let j = 0; j < qs.length; j++) {
        if (qs[j].q === qText) {
          const r: string | undefined = qs[j].ref;
          return r === undefined ? '' : r;
        }
      }
    }
    return '';
  }

  /** 这一格练清过几句。undefined 当成 0，老存档不会因为缺字段而报错 */
  private clearedOf(i: number): number {
    const v: number | undefined = this.states[i].cleared;
    return v === undefined ? 0 : v;
  }

  /** 这一格还没练清几句（黄叶数） */
  private pendingOf(i: number): number {
    const v: number | undefined = this.states[i].pending;
    return v === undefined ? 0 : v;
  }

  /** 黄叶数从欠账表现读：进页、从练习回来都刷一次，写回 state 触发重绘 */
  private refreshPending(): void {
    const bank = Store.weakBank();
    const first = bank.find(w => w.nodeIdx === Session.cutIdx) ??
      bank.find(w => this.states[w.nodeIdx]?.reached) ?? bank[0];
    this.recommended = first ? first.nodeIdx : -1;
    const counts = Store.pendingCounts();
    for (let i = 0; i < this.states.length; i++) {
      this.states[i].pending = counts[i];
    }
    this.states = this.states.slice();
  }

  private fragLabel(f: string, lv: number): string {
    return f === 'unmeasured' ? '未测' : LEVELS[lv];
  }

  @Builder LegendRow(mark: string, mean: string, kind: number) {
    Row() {
      LegendIcon({ kind: kind })
        .margin({ right: SP.S8 })
      Text(mark)
        .fontSize(FS.CAP)
        .fontColor(C.TEXT)
        .width(116)
      Text(mean)
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .layoutWeight(1)
        .lineHeight(fs(FS.CAP, LH.NOTE))
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .margin({ top: SP.S8 })
  }

  @Builder SheetBody(idx: number) {
    Column() {
      Row() {
        Column() {
          Text(TREE[idx].name)
            .fontSize(FS.H)
            .fontColor(C.TEXT)
          Text(TREE[idx].module + ' · '
            + this.fragLabel(this.states[idx].fragility, this.states[idx].level))
            .fontSize(FS.CAP)
            .fontColor(this.states[idx].fragility === 'fragile' ? C.V1_TX : C.DIM2)
            .margin({ top: 6 })
          // 练过、练清、累积这三样都是「现在」的事，复盘只看那次面试，不混进来
          if (!this.reviewing) {
            if (this.states[idx].practiced) {
              Text('这一句后来练过')
                .fontSize(FS.CAP)
                .fontColor(C.DIM2)
                .margin({ top: SP.S4 })
            }
          }
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        CloseDot({ onTap: () => {
          this.closeSheet();
        } })
      }
      .width('100%')

      Divider().color(C.LINE).margin({ top: 14, bottom: SP.S4 })

      Scroll() {
        Column() {
          NodeHistory({ idx: idx })

          Divider().color(C.LINE).margin({ top: 14, bottom: 10 })

          Text('本次回答')
            .fontSize(FS.MIN)
            .fontColor(C.DIM2)
            .letterSpacing(1)
            .width('100%')
            .margin({ bottom: 2 })

          if (this.reviewing || this.replaying) {
            Text(!this.states[idx].reached ? '本次未测' :
              (this.states[idx].evidence.length > 0 ? '已保存的回答' : '本次没有保存文字回答'))
              .fontSize(FS.MIN)
              .fontColor(C.DIM2)
              .width('100%')
              .lineHeight(fs(FS.MIN, LH.NOTE))
              .margin({ top: SP.S4 })
            ForEach(this.segsIdxOfNode(idx), (k: number, i: number) => {
              Column() {
                Text(this.segText(k))
                  .fontSize(FS.CAP)
                  .fontColor(C.DIM)
                  .lineHeight(fs(FS.CAP, LH.NOTE))
                  .width('100%')
                if (this.playSeg === k) {
                  this.Wave()
                }
                LinkText({ label: this.segButton(k), warm: this.playSeg === k, onTap: () => {
                  this.tapSeg(k);
                } })
              }
              .alignItems(HorizontalAlign.Start)
              .width('100%')
              .padding({ top: 10, bottom: 10 })
              .border({ width: { bottom: 1 }, color: C.LINE })
            }, (k: number, i: number) => 'rv_' + k)
          }

          ForEach(this.states[idx].evidence, (ev: EvidenceRec, i: number) => {
            Column() {
              Text((ev.follow ? '追问 · ' : '') + ev.q)
                .fontSize(FS.CAP)
                .fontColor(ev.follow ? C.V1_TX : C.DIM)
                .lineHeight(fs(FS.CAP, LH.NOTE))
              Text('你的回答 · ' + ev.a)
                .fontSize(FS.SUB)
                .fontColor(C.TEXT)
                .lineHeight(fs(FS.SUB, LH.BODY))
                .margin({ top: SP.S8 })
              if (ev.quote !== undefined && ev.quote.length > 0) {
                Text('判它是因为这句：' + ev.quote)
                  .fontSize(FS.MIN)
                  // 说明文字不是链接：AMBER_TX 只留给可点的 LinkText
                  .fontColor(C.DIM)
                  .lineHeight(fs(FS.MIN, LH.NOTE))
                  .margin({ top: 6 })
              }
              if (this.hesitLine(ev).length > 0) {
                Text(this.hesitLine(ev))
                  .fontSize(FS.MIN)
                  .fontColor(C.DIM2)
                  .lineHeight(fs(FS.MIN, LH.NOTE))
                  .margin({ top: 6 })
              }
              // 只留结论和耗时。判定说明（「还没到：…要点 0/6 说清，漏了…」）
              // 逐条列的就是本题的要点组名，等于把答案摊开给人看，不上屏。
              Text(this.verdictLine(ev)
                + (ev.source ? ' · ' + ev.source : '')
                + (this.reviewing ? '' : ' · 用时 ' + ev.used.toFixed(0) + ' 秒'))
                .fontSize(FS.MIN)
                .fontColor(ev.verdict === 'pass' ? C.DIM2 : C.V1_TX)
                .margin({ top: 7 })
              if (this.pauseLine(ev).length > 0) {
                Text(this.pauseLine(ev))
                  .fontSize(FS.MIN)
                  .fontColor(C.DIM2)
                  .lineHeight(fs(FS.MIN, LH.NOTE))
                  .margin({ top: SP.S4 })
              }
              // 这一题的录音：点一下就从这一题开头放，播到题尾自己停
              if (!this.reviewing && this.segOfQ(ev.q) >= 0) {
                LinkText({ label: this.segButton(this.segOfQ(ev.q)),
                  warm: this.playSeg === this.segOfQ(ev.q), onTap: () => {
                  this.tapSeg(this.segOfQ(ev.q));
                } })
              }
              if (this.refOf(ev.q).length > 0) {
                LinkText({ label: '参考答案 ▸', onTap: () => {
                  this.refQ = ev.q;
                  this.refRef = this.refOf(ev.q);
                  this.refOpen = true;
                } })
              }
              if (this.reviewing && (ev.verdict === 'fail' || ev.verdict === 'edge')) {
                LinkText({ label: '练这一句', warm: true, onTap: () => {
                    Session.choosePractice(idx, ev.q);
                    this.closeSheet();
                    Take.release();
                    Nav.to('pages/Practice');
                } })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding({ top: SP.S12, bottom: SP.S12 })
            .border({ width: { bottom: 1 }, color: C.LINE })
          }, (ev: EvidenceRec, i: number) => idx + '_' + i)
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      if (!this.reviewing) {
        Row() {
          LineButton({ glass: true, label: this.states[idx].reached ? '练习这一题' : '练习这个考点', h: 44, onTap: () => {
            Session.choosePractice(idx, this.states[idx].evidence[0]?.q ?? '');
            this.closeSheet();
            Take.release();
            Nav.to('pages/Practice');
          } })
            .layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 10 })
      }
    }
    .width('100%')
    // 弹层顶边抬到屏幕三成高处，长一点的证据链一屏能看完，不用一进来就滚
    .height('68%')
    .backdropBlur(60)
    .backgroundColor(VEIL[Season.index()])
    .padding({ top: SP.S16, left: SP.S20, right: SP.S20, bottom: this.safeBottom + SP.S16 })
    // 底部 sheet 只圆上两角：下沿贴屏幕，圆了也看不见
    .borderRadius({ topLeft: R.XL, topRight: R.XL })
    .border({ width: { top: 1 }, color: C.SHEET_EDGE })
    // 卡片自己吞点击：点正文不该关，点遮罩才关
    .onClick(() => {
    })
  }

  /** 回听面板：一题一行，点哪题就从哪题开头放，播到题尾自己停 */
  @Builder ListenCard() {
    Column() {
      Row() {
        Column() {
          Text('回听这次面试')
            .fontSize(FS.H)
            .fontColor(C.TEXT)
          if (this.reviewing) {
            Text(this.reviewWhen)
              .fontSize(FS.MIN)
              .fontColor(C.DIM2)
              .margin({ top: 6 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        CloseDot({ onTap: () => {
          this.closeListen();
        } })
      }
      .width('100%')

      Text('点哪一题，就从那一题的开头放；播到题尾自己停，不会串到下一题。')
        .fontSize(FS.MIN)
        .fontColor(C.DIM2)
        .lineHeight(fs(FS.MIN, LH.NOTE))
        .width('100%')
        .margin({ top: SP.S8 })

      Divider().color(C.LINE).margin({ top: SP.S12, bottom: SP.S4 })

      Scroll() {
        Column() {
          if (this.segsOf().length === 0) {
            Text('这次面试没有可听的题：要么全程用打字答的，要么录音没起来。')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .lineHeight(fs(FS.CAP, LH.NOTE))
              .width('100%')
              .margin({ top: 10 })
          }
          ForEach(this.segsOf(), (seg: AudioSeg, i: number) => {
            Row() {
              Column() {
                Text('第 ' + (i + 1) + ' 题 · ' + TREE[seg.node].module)
                  .fontSize(FS.MIN)
                  .fontColor(this.playSeg === i ? C.V1_TX : C.DIM2)
                Text(seg.q)
                  .fontSize(FS.CAP)
                  .fontColor(C.TEXT)
                  .lineHeight(fs(FS.MIN, LH.NOTE))
                  .maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .margin({ top: SP.S4 })
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)

              Column() {
                Text(this.segClock(i))
                  .fontFeature('tnum 1')
                  .fontSize(FS.MIN)
                  .fontColor(C.DIM2)
                Text(this.playSeg === i ? (this.playing ? '在放' : (this.playEnded ? '已播完' : '已停')) : '播放')
                  .fontSize(FS.MIN)
                  .fontColor(this.playSeg === i ? C.V1_TX : C.DIM)
                  .margin({ top: SP.S4 })
              }
              .alignItems(HorizontalAlign.End)
              .margin({ left: 10 })
            }
            .width('100%')
            .padding({ top: SP.S12, bottom: SP.S12, left: 6, right: 6 })
            .borderRadius(R.M)
            .backgroundColor(this.playSeg === i ? '#75F7DFAD' : Color.Transparent)
            .border({ width: { bottom: 1 }, color: C.LINE })
            .onClick(() => {
              this.playAt(i);
            })
          }, (seg: AudioSeg, i: number) => 'tk_' + i)
        }
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      this.Wave()
      if (this.playHint.length > 0) {
        Text(this.playHint)
          .fontSize(FS.MIN)
          // 播放出错是错误语义，与 StatusPill 的 error、清空/删除统一走 DANGER
          .fontColor(C.DANGER)
          .width('100%')
          .margin({ top: 6 })
      }

      Row() {
        if (this.playSeg >= 0) {
          Image(this.playing ? $r('app.media.line_pause') : $r('app.media.line_play'))
            .width(16).height(16).margin({ right: 5 })
            .onClick(() => { this.togglePlay(); })
          LinkText({ label: this.playing ? '暂停' : (this.playEnded ? '再听一次' : '继续播放'), onTap: () => {
            this.togglePlay();
          } })
        }
        Blank()
        Text(this.playSeg >= 0
          ? ('第 ' + (this.playSeg + 1) + ' 题 · ' + this.segClock(this.playSeg))
          : ('共 ' + this.segsOf().length + ' 题'))
          .fontSize(FS.MIN)
          .fontColor(C.DIM2)
      }
      .width('100%')
      .margin({ top: 10 })
    }
    .width('100%')
    .height('68%')
    .backgroundColor(C.PANEL)
    .padding({ top: SP.S16, left: SP.S20, right: SP.S20, bottom: this.safeBottom + SP.S16 })
    // 底部 sheet 只圆上两角：下沿贴屏幕，圆了也看不见
    .borderRadius({ topLeft: R.XL, topRight: R.XL })
    .border({ width: { top: 1 }, color: C.SHEET_EDGE })
    .onClick(() => {
    })
  }

  /** 图例弹层：颜色、叶子、虚线枝、点果实能干什么，一次说清 */
  @Builder LegendCard() {
    Column() {
      Row() {
        Text('怎么看这棵树')
          .fontSize(FS.H)
          .fontColor(C.TEXT)
        Blank()
        CloseDot({ onTap: () => {
          this.legendOpen = false;
        } })
      }
      .width('100%')

      Column() {
        this.LegendRow('熟果 · 已说清', '本题达到要求', 2)
        this.LegendRow('转色 · 部分说清', '还有要点遗漏', 1)
        this.LegendRow('青果 · 待提升', '还没说到要点', 0)
        this.LegendRow('花苞 · 未测', '本次面试未问到', 3)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .margin({ top: 10 })

      Text('绿叶已练清，黄叶待练。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM)
        .lineHeight(fs(FS.SUB, LH.NOTE))
        .width('100%')
        .margin({ top: SP.S12 })
    }
    .width('86%')
    .padding(SP.S16)
    .backgroundColor(C.PANEL)
    .backdropBlur(36)
    .borderRadius(R.XL)
    .border({ width: 1, color: C.SHEET_EDGE })
    .onClick(() => {
    })
  }

  /** 参考答案的弹窗：一条题干 + 一段标准说法，盖在证据层上面 */
  @Builder RefCard() {
    Column() {
      Row() {
        Text('参考答案')
          .fontSize(FS.MIN)
          .fontColor(C.DIM2)
          .letterSpacing(1)
        Blank()
        CloseDot({ onTap: () => {
          this.refOpen = false;
        } })
      }
      .width('100%')

      // 答案长的一题 300 多字，原来既没有滚动也没有高度上限，直接顶出屏幕还划不动。
      // 现在正文区自己滚，卡片整体让出上限，标题与免责句留在外面不跟着滚。
      Scroll() {
        Column() {
          Text(this.refQ)
            .fontSize(FS.SUB)
            .fontColor(C.DIM)
            .lineHeight(fs(FS.SUB, LH.BODY))
            .width('100%')
            .margin({ top: SP.S12 })

          Text(this.refRef)
            .fontSize(FS.LABEL)
            .fontColor(C.TEXT)
            .lineHeight(fs(FS.LABEL, 1.75))
            .width('100%')
            .margin({ top: SP.S8 })

          Text('这是题库中的一种答法，也可以用自己的话解释。')
            .fontSize(FS.MIN)
            .fontColor(C.DIM2)
            .lineHeight(fs(FS.MIN, LH.NOTE))
            .width('100%')
            .margin({ top: 14 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .constraintSize({ maxHeight: '56vh' })
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('86%')
    .padding(SP.S16)
    .backgroundColor(C.PANEL)
    .backdropBlur(36)
    .borderRadius(R.XL)
    .border({ width: 1, color: C.SHEET_EDGE })
    // 卡片自己吞掉点击：点正文不该关，点遮罩才关
    .onClick(() => {
    })
  }

  @State private entered: boolean = false;

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      // 全站统一背景：季节视频 + 重度毛玻璃 + 浓白纱（见 components/PageBg.ets）
      PageBg()

      Scroll() {
        Column() {
          Row() {
            if (this.reviewing) {
              Image($r('app.media.line_more'))
                .width(44).height(44).padding(10)
                .accessibilityText('更多操作')
                .bindMenu([{ value: '删除本次记录', action: () => { this.tapDelete(); } }],
                  { showInSubWindow: false, backgroundColor: C.PANEL, backgroundBlurStyle: BlurStyle.COMPONENT_THICK })
            } else {
              Text('再测一次')
                .fontSize(FS.CAP)
                .fontColor(C.DIM)
                .padding({ right: SP.S12, top: 10, bottom: 10 })
                .onClick(() => {
                  Session.startInterview();
                  Nav.replace('pages/Measure');
                })
            }
            Blank()
            // 「?」视觉仍是 26 的小圆，命中区外扩到 44：Row 壳子接住点击
            Row() {
              Text('?')
                .fontSize(FS.SUB)
                .fontWeight(FontWeight.Medium)
                .fontColor(C.DIM)
                // 视觉仍是 26 的圆点，尺寸走 min 约束：字号放大时不被切
                .constraintSize({ minWidth: 26, minHeight: 26 })
                .textAlign(TextAlign.Center)
                .border({ width: 1, color: C.LINE2 })
                // 圆形标记是圆角体系的例外：取 size/2，不纳入 R 令牌
                .borderRadius(13)
                .padding({ bottom: 1 })
            }
            .constraintSize({ minWidth: 44, minHeight: 44 })
            .justifyContent(FlexAlign.Center)
            .margin({ right: 1 })
            .onClick(() => {
              this.legendOpen = true;
            })
            Text('返回')
              .fontSize(FS.CAP)
              .fontColor(C.DIM)
              .padding({ left: SP.S12, top: 10, bottom: 10 })
              .onClick(() => {
                // 复盘是从历史点进来的，退回历史；正常收摊还是回首页
                if (this.reviewing) {
                  Session.review = null;
                  Nav.back();
                  return;
                }
                Nav.home();
              })
          }
          // 文字块走满内边距：左边线跟其它页一样是 26。
          // 原来跟着树宽走（TreePainter.W * s），窄于可用宽度又被居中，实际左边距约 65，
          // 跟历史 / 设置 / 面试页对不上。
          .width('100%')
          .margin({ top: 6 })

          // 复盘身份：这张脸讲的是哪一次面试，写在结论上面，免得跟刚测完的混了
          if (this.reviewing) {
            Text(this.reviewWhen)
              .fontSize(FS.MIN)
              .fontColor(C.DIM2)
              .letterSpacing(0.5)
              .width('100%')
              .margin({ top: 6 })
          }

          // 有录音就摆一个入口：回听自己怎么答的，比看文字更能看出卡在哪
          if (this.audioOf() !== null) {
            Row() {
              Image($r('app.media.line_play')).width(16).height(16).margin({ right: 5 })
                .onClick(() => { this.openListen(); })
              LinkText({ label: '回听这次面试', warm: true, onTap: () => {
                this.openListen();
              } })
              Blank()
              Text(this.listenLine())
                .fontSize(FS.MIN)
                .fontColor(C.DIM2)
            }
            .width('100%')
            .margin({ top: 6 })
          }

          // 先结论：这次面试走到哪、断在哪，一眼读完再看树
          if (this.lead.length > 0) {
            Column() {
              Text(this.lead)
                .fontSize(FS.STRONG).fontWeight(FontWeight.Medium)
                .fontColor(C.TEXT)
                .lineHeight(fs(FS.H, LH.BODY))
                .width('100%')
              if (this.emptyHint.length > 0) {
                Text(this.emptyHint)
                  .fontSize(FS.MIN)
                  .fontColor(C.DIM2)
                  .lineHeight(fs(FS.MIN, LH.NOTE))
                  .width('100%')
                  .margin({ top: 4 })
              }
              if (this.deltaLine.length > 0) {
                Text(this.deltaLine)
                  .fontSize(FS.MIN)
                  .fontColor(C.DIM2)
                  .width('100%')
                  .margin({ top: 4 })
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
            .padding({ top: 4, bottom: 4 })
            .margin({ top: SP.S8 })
          }

          if (!this.reviewing && this.recommended >= 0) {
            LineButton({ label: '开始练习', onTap: () => {
              Session.choosePractice(this.recommended);
              Nav.to('pages/Practice');
            } }).margin({ top: SP.S12 })
          }
          if (this.hasData) {
            Row() {
              Text('能力树').fontSize(FS.H).fontColor(C.TEXT)
              Blank()
              if (!this.reviewing) {
                LinkText({ label: '全部练习', onTap: () => { Nav.to('pages/PracticePick'); } })
              }
              LinkText({ label: this.listOpen ? '看树' : '考点列表', onTap: () => { this.listOpen = !this.listOpen; } })
            }.width('100%')
            if (this.listOpen) {
              NodeList({ nodes: this.states, onPick: (i: number) => { this.sheetIdx = i; } })
                .width('100%').height(368)
            } else {
              Stack({ alignContent: Alignment.TopStart }) {
                Canvas(this.ctx)
                  .width(TreePainter.W * this.s)
                  .height(TreePainter.H * this.s)
                  .onReady(() => {
                    this.ready = true;
                    this.draw();
                  })
                  .onClick((e: ClickEvent) => {
                    if (this.hasData) {
                      const x: number = e.x / this.s;
                      const y: number = e.y / this.s;
                      // 复盘出来的树没有逐题原话（evidence 为空），只有 replay 才放开会点不动，
                      // 所以复盘态也要认：这一棵图上每一格都有「那次面试站没站住」可讲
                      const idx: number = TreePainter.hitTest(x, y, this.states, this.reviewing);
                      if (idx >= 0) {
                        if (this.states[idx].reached) {
                          const anchor = TreePainter.point(idx);
                          this.originX = e.windowX-e.x+anchor[0]*this.s;
                          this.originY = e.windowY-e.y+anchor[1]*this.s;
                          this.zoom(idx);
                        } else {
                          this.sheetIdx = idx;
                        }
                      }
                    }
                  })
  
                ForEach(MODULE_LABELS, (label: string, i: number) => {
                  Text(label)
                    .fontSize(FS.XS)
                    .fontColor(C.DIM2)
                    .position({ x: (i % 2 === 0 ? 231 : 36) * this.s, y: (TreePainter.point(i * 2 + 1)[1] + 25) * this.s })
                }, (label: string) => label)
              }
              .width(TreePainter.W * this.s)
              .height(TreePainter.H * this.s)
              .margin({ top: SP.S8 })
            }
          }

        }
        .width('100%')
        .padding({ left: SP.S26, right: SP.S26, bottom: SP.S20 })
        .alignItems(HorizontalAlign.Center)
      }
      .layoutWeight(1)
      .width('100%')
      .height('100%')
      .padding({ top: this.safeTop, bottom: this.safeBottom })
      .translate({ y: this.entered ? 0 : 9 })
      .onAppear(() => {
        this.getUIContext().animateTo({ duration: 360, curve: Curve.EaseOut }, () => {
          this.entered = true;
        });
      })
      .scrollBar(BarState.Off)
      .align(Alignment.TopStart)
      .opacity(this.focus >= 0 && this.sceneReady ? 0 : 1)

      if (this.focus >= 0) {
        BranchFocus({idx:this.focus,level:this.states[this.focus].level,review:this.reviewing,
          detailsOpen: this.sheetIdx >= 0, initialSlot: this.practiceSlot, nodes: this.states,
          originX: this.originX, originY: this.originY, startScale: this.s,
          returning: this.returning, onReadyScene: () => { this.sceneReady = true; },
          onReturn: () => { this.zoom(-1); },
          onPractice: (slot: number) => {
            this.practiceNode = this.focus;
            this.practiceSlot = slot;
            this.focus = -1;
          },
          onClose: () => { this.focus = -1; },
          onDetails: () => {
            this.sheetIdx = this.focus;
          }
        })
      }
      if (this.sheetIdx >= 0 && this.sheetIdx < this.states.length && this.sheetIdx < TREE.length) {
        SheetMask({ onClose: () => {
          this.closeSheet();
        } }) {
          this.SheetBody(this.sheetIdx)
        }
      }

      if (this.refOpen) {
        MaskCard({ onClose: () => {
          this.refOpen = false;
        } }) {
          this.RefCard()
        }
      }

      if (this.legendOpen) {
        MaskCard({ onClose: () => {
          this.legendOpen = false;
        } }) {
          this.LegendCard()
        }
      }

      if (this.listenOpen) {
        SheetMask({ onClose: () => {
          this.closeListen();
        } }) {
          this.ListenCard()
        }
      }
    }
    .width('100%')
    .height('100%')
    // 底色由 PageBg 负责铺满；这里留 C.BG 只会盖住视频
  }

  /** 离开这一页就放掉播放器：不留后台播放，也不占着文件句柄 */
  aboutToDisappear(): void {
    this.gone = true;
    this.hidden = true;
    this.audioOp += 1;
    Take.setHooks(null, null);
    Take.release();
    this.cleanupDownload();
  }

  onPageHide(): void {
    this.hidden = true;
    this.audioOp += 1;
    this.playing = false;
    Take.setHooks(null, null);
    Take.release();
    this.cleanupDownload();
  }

  pageTransition() {
    PageTransitionEnter({ duration: 370, curve: Curve.EaseOut }).opacity(0)
    PageTransitionExit({ duration: 240, curve: Curve.EaseIn }).opacity(0)
  }
}

@Component
struct LegendIcon {
  kind: number = 0;
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  build() {
    Canvas(this.ctx)
      .width(30)
      .height(30)
      .onReady(() => {
        // 树上果实从果柄向下画，花苞从花柄向上画。
        TreePainter.part(this.ctx, this.kind, 15, this.kind === 3 ? 27 : 3, 26);
      })
  }
}
