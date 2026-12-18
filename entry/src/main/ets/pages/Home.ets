import { LEVELS } from '../logic/Review';
import { NodeHistory } from '../components/NodeHistory';
import { NodeList } from '../components/NodeList';
import { BranchFocus } from '../components/BranchFocus';
import { VEIL, ForestVideo } from '../components/PageBg';
import { C, FS, R, fs, LH, SP } from '../logic/Theme';
import { Store, Session } from '../logic/Store';
import { Cloud } from '../logic/Cloud';
import { Nav } from '../logic/Nav';
import { SessionRecord, NodeMemo, NodeState } from '../model/Types';
import { TREE, MODULE_LABELS } from '../model/TreeData';
import { TreePainter } from '../logic/TreePainter';
import { Season } from '../logic/Season';
import { LineButton, LinkText, SheetMask, CloseDot } from '../components/UiKit';
import { display } from '@kit.ArkUI';

/** 未测的树：只留铅笔虚线，当成首页的背景水印 */
function ghostStates(): NodeState[] {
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

/**
 * 首页。分两种形态：
 *   第一次来 —— 只有一个入口「开始摸底」，先把真实位置量出来；
 *   摸过底 —— 分成「面试」和「练习」两块，练习从没答上来的那句接着补。
 *
 * 进场是一段动效：先是「层理」两个字，层和理各自挪进句子里的位置，
 * 括号和其余的字再浮出来，整行向上归位，最后背景的知识树慢慢显出来。
 */
@Entry
@Component
struct Home {
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @State probeDone: boolean = false;
  /** 首启说明卡看过没有：落盘，只弹一次 */
  @State introSeen: boolean = false;
  @State listOpen: boolean = false;
  @StorageProp('reduceMotion') reduceMotion: boolean = false;

  private dismissGuide(): void {
    if (!this.introSeen) {
      this.introSeen = true;
      Store.put('home_guide_seen', true);
    }
  }

  private expandTree(): void {
    this.dismissGuide();
    this.anim(this.reduceMotion ? 0 : 280, () => { this.rise = 1; });
  }

  @Builder GuideRow(label: string, hint: string, down: boolean) {
    Row({ space: SP.S12 }) {
      Image($r('app.media.line_chevron')).width(20).height(20)
        .rotate({ angle: down ? 90 : -90 })
      Column({ space: SP.S4 }) {
        Text(label).fontSize(FS.BODY).fontColor(C.TEXT).fontWeight(FontWeight.Medium)
        Text(hint).fontSize(FS.SUB).fontColor(C.DIM)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }
    .width('100%').constraintSize({ minHeight: 56 })
    .onClick(() => {
      if (down) {
        this.expandTree();
      } else {
        this.openHistory();
      }
    })
  }

  @Builder Guide() {
    Column() {
      Row() {
        Text('认识层理').fontColor(C.TEXT).fontSize(FS.H).fontWeight(FontWeight.Medium)
        Blank()
        LinkText({ label: '跳过', onTap: () => { this.dismissGuide(); } })
      }.width('100%')
      Text('用 14 道题，找到 AI 应用开发中值得再练的地方。')
        .fontSize(FS.LABEL).fontColor(C.DIM).lineHeight(fs(FS.LABEL, LH.BODY)).width('100%')
      Divider().color(C.LINE).margin({ top: SP.S12, bottom: SP.S4 })
      this.GuideRow('下滑看能力树', '点果实看考点，选一道题练习', true)
      this.GuideRow('上滑看面试记录', '回顾回答，对比两次面试的变化', false)
    }
    .padding({ left: SP.S20, right: SP.S20, top: SP.S4, bottom: SP.S12 })
    .width('100%').constraintSize({ maxWidth: 370 })
    .borderRadius(R.XL).backdropBlur(32).backgroundColor('#EFFFFDF4')
    .border({ width: 1, color: '#BBFFFFFF', radius: R.XL })
    .shadow({ radius: 24, color: '#24132E21', offsetY: 6 })
  }

  // ===== 进场动效的几何与状态 =====
  /** 每个字一格，格宽 34，句子共八格 */
  private readonly CW: number = 34;
  /** 层的 x：名字态 102，句子态 170（层数里的「层」） */
  @State cengX: number = 102;
  /** 理的 x：名字态 170，句子态 34（「理」的位置） */
  @State liX: number = 170;
  /** 中途上下错开，避免两个字撞在一起 */
  @State cengY: number = 0;
  @State liY: number = 0;
  @State nameScale: number = 1.38;
  /** 括号 */
  @State frameOp: number = 0;
  /** 是 有 数 的 */
  @State restOp: number = 0;
  /** 整行上移的距离 */
  @State tailY: number = 96;
  /** 头部与按钮 */
  @State ctrlOp: number = 0;
  /**
   * 展开进度 0..1。0 = 只显示背景视频与标题；1 = 树完全展开。
   * 树不再是背景水印，改成下滑才出来的第二层内容。
   */
  @State @Watch('syncWind') rise: number = 0;
  private windTimer: number = -1;
  private visiblePage: boolean = false;
  private leafStates: number[][] = [];
  /** 点中树上某一格时弹出它的信息卡；-1 表示没弹 */
  @State @Watch('syncWind') private focus: number = -1;

  @State private returning: boolean = false;
  @State private sceneReady: boolean = false;
  private practiceNode: number = -1;
  private practiceSlot: number = -1;
  private originX: number = 0;
  private originY: number = 0;

  onBackPress(): boolean {
    if (this.sheetIdx >= 0) {
      this.sheetIdx = -1;
      return true;
    }
    if (this.focus >= 0) {
      this.zoom(-1);
      return true;
    }
    if (this.rise > 0.5) {
      this.listOpen = false;
      this.rise = 0;
      return true;
    }
    if (!this.introSeen) {
      this.dismissGuide();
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

  @State @Watch('syncWind') sheetIdx: number = -1;
  private sheetQuestion: string = '';

  private openNodeSheet(idx: number): void {
    this.sheetQuestion = Store.weakBank().find(w => w.nodeIdx === idx)?.q ?? TREE[idx].questions[0].q;
    this.sheetIdx = idx;
  }

  /**
   * 树上的可点落点（设计坐标 x, y, 节点下标），画完树后由 TreePainter.tapTargets 给出。
   * 根 Stack 的 onTouch 拿它做最近邻判定，不依赖 Canvas 的触摸事件（那层在 translate/opacity 下不稳）。
   */
  @State targets: number[][] = [];

  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ghost: NodeState[] = ghostStates();
  private ctxReady: boolean = false;
  /** 屏宽自适应系数与屏宽（vp）：背景树按它缩放和居中 */
  private s: number = 1;
  private vpW: number = 360;
  private vpH: number = 800;
  /**
   * 首页实际可用高度（vp），由根 Stack 的 onAreaChange 量出来。
   * 不能用 vpH 代替：vpH 是整屏高，含状态栏和底部手势条，
   * 页面自身区域比它矮约 67vp。之前树偏下 100px 就是这个差。
   */
  @State areaH: number = 0;

  /**
   * 首页展开树的缩放系数（在 `s` 之外再乘一档）。
   * 走过三档：0.68（树在屏中央占不到六成高，像一张贴纸）→ 0.86（够大了，
   * 但屏幕上下各剩一大片空）→ 现在 1.04：树高约占可用高度的 91%，
   * 主干、枝、果实都跟着放大，「树要更大 / 枝干要更大、别那么拥挤」一次解掉。
   * 上限由 `0.96 * contentH() / (H * s)` 兜着（contentH 已扣掉底部「收起」按钮的空间），
   * 矮屏上自动退，不会顶出屏幕、也不会压到按钮。
   */
  private treeK(): number {
    const maxK: number = 0.96 * this.contentH() / (TreePainter.H * this.s);
    return Math.max(0.6, Math.min(1, maxK));
  }

  /** 首页树影的实际高度（画布按 s*treeK 缩放） */
  private treeH(): number {
    return TreePainter.H * this.s * this.treeK();
  }

  /** 量到的可用高度；第一帧还没量到就用整屏高兜底 */
  private boxH(): number {
    return this.areaH > 0 ? this.areaH : this.vpH;
  }

  /** 树可用的竖向空间：扣掉底部按钮区 */
  private contentH(): number {
    return Math.max(TreePainter.H * this.s * 0.6, this.boxH() - this.safeTop - this.safeBottom - 65);
  }

  /** 树竖直居中时的上边距：在「按钮之上」那块空间里居中 */
  private treeTop(): number {
    return this.safeTop + Math.max(0, (this.contentH() - this.treeH()) / 2);
  }

  /** 画布在整页里的横向起点（vp）：与 Canvas 的 position 同一条公式 */
  private canvasX(): number {
    const k: number = this.s * this.treeK();
    return (this.vpW - TreePainter.W * k) / 2;
  }
  aboutToAppear(): void {
    const d: display.Display = display.getDefaultDisplaySync();
    this.vpW = d.width / d.densityPixels;
    this.vpH = d.height / d.densityPixels;
    this.s = TreePainter.scaleFor(this.vpW);
    this.rise = 0;
    this.load();
    // 等第一帧画出来再启动，aboutToAppear 阶段还没有可用的 UI 上下文
    setTimeout(() => {
      this.playIntro();
    }, 150);
  }

  onPageShow(): void {
    this.visiblePage = true;
    if (this.practiceNode >= 0) {
      this.returning = false;
      this.sceneReady = false;
      this.focus = this.practiceNode;
      this.practiceNode = -1;
    }
    this.load();
    this.syncWind();
  }

  onPageHide(): void {
    this.visiblePage = false;
    clearTimeout(this.windTimer);
  }

  aboutToDisappear(): void {
    clearTimeout(this.windTimer);
  }

  private syncWind(): void {
    clearTimeout(this.windTimer);
    if (!this.visiblePage || this.reduceMotion || this.rise < 1 || this.focus >= 0 || this.sheetIdx >= 0) {
      if (this.visiblePage && this.ctxReady) {
        this.paintGhost();
      }
      return;
    }
    this.windTimer = setTimeout(() => this.breeze(Date.now()), 2400);
  }

  private breeze(start: number): void {
    const phase = (Date.now() - start) / 3200;
    if (this.ctxReady) {
      this.paintGhost(phase >= 1 ? 0 : phase);
    }
    this.windTimer = phase >= 1 ? setTimeout(() => this.breeze(Date.now()), 6800)
      : setTimeout(() => this.breeze(start), 40);
  }

  private load(): void {
    // 安装删除/清空同步回调；默认 Cloud.BASE 为空，不产生网络请求。
    Cloud.judgeReady();
    const h: SessionRecord[] = Store.history();
    this.probeDone = h.some((r: SessionRecord) => r.tested === undefined || r.tested.some((t: boolean) => t));
    this.introSeen = Store.bool('home_guide_seen', false);
    this.sheetIdx = -1;
    this.loadGhost();
    this.targets = TreePainter.tapTargets(this.ghost, false, this.leafStates);
    if (this.ctxReady) {
      this.paintGhost();
    }
  }

  private paintGhost(gust: number = 0): void {
    // 画布按 s*treeK 给的尺寸，绘制变换必须跟着缩，否则树会画出画布外。
    // 第三参 false：首页树压在视频上，不铺纸面底，否则会看到一块灰方块。
    const k: number = this.s * this.treeK();
    this.ctx.setTransform(k, 0, 0, k, 0, 0);
    TreePainter.paint(this.ctx, this.ghost, false, -1, gust, this.leafStates);
  }

  /** 首页背景那棵树不是空的：把跨次累积的掌握度和练清攒下的叶子都摆上去 */
  private loadGhost(): void {
    const list: NodeState[] = ghostStates();
    const memos = Store.memos();
    for (let i = 0; i < TREE.length && i < list.length; i++) {
      const m = memos.find((memo: NodeMemo) => memo.idx === i) ?? null;
      if (m === null) {
        continue;
      }
      list[i].level = m.level;
      list[i].fragility = m.fragility;
      list[i].reached = m.reached;
      list[i].cut = m.cut;
      list[i].practiced = m.practiced;
      list[i].cleared = m.cleared === undefined ? 0 : m.cleared;
    }
    this.leafStates = Store.leafStates();
    for (let i = 0; i < TREE.length; i++) {
      list[i].pending = this.leafStates[i].filter((v: number) => v === 1).length;
      list[i].cleared = this.leafStates[i].filter((v: number) => v === 2).length;
    }
    this.ghost = list;
  }

  private anim(dur: number, fn: () => void): void {
    try {
      this.getUIContext().animateTo({ duration: dur, curve: Curve.EaseInOut }, fn);
    } catch (e) {
      fn();
    }
  }

  private playIntro(): void {
    const duration = this.reduceMotion ? 0 : (this.introSeen ? 420 : 950);
    this.anim(duration, () => {
      this.cengX = this.CW * 5;
      this.liX = this.CW;
      this.nameScale = 1;
      this.frameOp = 1;
      this.restOp = 1;
      this.tailY = 0;
      this.ctrlOp = 1;
    });
  }

  private startInterview(): void {
    this.dismissGuide();
    Session.startInterview();
    Nav.to('pages/Measure');
  }

  private startPractice(): void {
    this.dismissGuide();
    Nav.to('pages/PracticePick');
  }

  private openHistory(): void {
    this.dismissGuide();
    Nav.to('pages/History');
  }

  // ==================== 点果实 / 叶子看这一格 ====================
  // 首页这棵树是跨次累积出来的（Store.memoOf / pendingOf），不是某一场面试的。
  // 所以信息卡只答两件事：这一格现在什么成色、历次测到几级 —— 再补一句叶子怎么算。

  /** 这一格练清过几句（绿叶数） */
  private clearedOf(i: number): number {
    const v: number | undefined = this.ghost[i].cleared;
    return v === undefined ? 0 : v;
  }

  /** 这一格还没练清几句（黄叶数） */
  private pendingOf(i: number): number {
    const v: number | undefined = this.ghost[i].pending;
    return v === undefined ? 0 : v;
  }

  /** 这一格的信息卡：成色 + 历次测评 + 叶子怎么算。底部 sheet，点遮罩关 */
  @Builder NodeSheet(idx: number) {
    Column() {
      Row() {
        Column() {
          Text(TREE[idx].name)
            .fontSize(FS.H)
            .fontColor(C.TEXT)
          Text(TREE[idx].module + ' · '
            + (this.ghost[idx].reached ? LEVELS[this.ghost[idx].level] : '未测'))
            .fontSize(FS.CAP)
            .fontColor(this.ghost[idx].fragility === 'fragile' ? C.V1_TX : C.DIM2)
            .margin({ top: 6 })
        }
        .alignItems(HorizontalAlign.Start)
        Blank()
        CloseDot({ onTap: () => {
          this.sheetIdx = -1;
        } })
      }
      .width('100%')

      Divider().color(C.LINE).margin({ top: 14, bottom: SP.S4 })

      Scroll() {
        Column() {
          NodeHistory({ idx: idx })

          Divider().color(C.LINE).margin({ top: 14, bottom: 10 })

          Text('练习进度')
            .fontSize(FS.MIN)
            .fontColor(C.DIM2)
            .letterSpacing(1)
            .width('100%')
            .margin({ bottom: 2 })
          Row() {
            Image($r('app.media.tree_leaf_green'))
              .width(15)
              .height(15)
              .objectFit(ImageFit.Contain)
              .margin({ right: 4 })
            Text('已练清 ' + this.clearedOf(idx) + ' 题')
              .fontSize(FS.CAP)
              .fontColor(C.DIM)
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: SP.S8 })
          Row() {
            Image($r('app.media.tree_leaf_orange'))
              .width(15)
              .height(15)
              .objectFit(ImageFit.Contain)
              .margin({ right: 4 })
            Text('待练 ' + this.pendingOf(idx) + ' 题')
              .fontSize(FS.CAP)
              .fontColor(C.DIM)
              .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: SP.S4 })
          Text('每片叶子对应一道题。绿叶已练清，黄叶待练。')
            .fontSize(FS.MIN)
            .fontColor(C.DIM2)
            .lineHeight(fs(FS.MIN, LH.NOTE))
            .width('100%')
            .margin({ top: SP.S8 })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      if (this.focus >= 0) {
        LineButton({ label: '返回选题', glass: true, h: 44, onTap: () => {
          this.sheetIdx = -1;
        } }).margin({ top: SP.S12 })
      } else {
        Divider().color(C.LINE).margin({ top: SP.S12, bottom: SP.S8 })
        Text('练习题目').fontSize(FS.CAP).fontColor(C.DIM).width('100%')
        Scroll() {
          Text(this.sheetQuestion).width('100%').fontSize(FS.BODY).fontColor(C.TEXT)
            .lineHeight(fs(FS.BODY, LH.BODY))
        }.constraintSize({ maxHeight: 96 }).margin({ top: SP.S4 })
        LineButton({ label: '练习这道题', glass: true, h: 44, onTap: () => {
          Session.choosePractice(idx, this.sheetQuestion);
          this.sheetIdx = -1;
          Nav.to('pages/Practice');
        } }).margin({ top: SP.S12 })
      }
    }
    .width('100%')
    .height(this.focus >= 0 ? '58%' : '72%')
    .backdropBlur(60)
    .backgroundColor(VEIL[Season.index()])
    .padding({ top: SP.S20, left: SP.S20, right: SP.S20, bottom: this.safeBottom + SP.S20 })
    .borderRadius({ topLeft: R.XL, topRight: R.XL })
    .border({ width: { top: 1 }, color: C.SHEET_EDGE })
    .onClick(() => {
    })
  }

  @Builder Head() {
    Stack() {
      // 顶部只留「层理」两个字，居中。英文「STRATUM」已按需求去掉。
      Row() {
        Text('层理')
          .fontSize(FS.Q)
          .fontColor(C.TEXT)
          .letterSpacing(4)
          .fontWeight(FontWeight.Medium)
          .textShadow({ radius: 12, color: '#F2FFFFFF', offsetX: 0, offsetY: 0 })
      }
      .width('100%')
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Bottom)

      Row() {
        Text('设置')
          .fontSize(FS.SUB)
          .fontColor(C.DIM)
      }
      .width('100%')
      .constraintSize({ minWidth: 44, minHeight: 44 })
      .justifyContent(FlexAlign.End)
      .alignItems(VerticalAlign.Center)
      .onClick(() => {
        Nav.to('pages/Settings');
      })
    }
    .width('100%')
    .padding({ top: SP.S12 })
    .opacity(this.ctrlOp)
  }

  /** 八个格子：层和理是活的，其余靠透明度浮出来 */
  @Builder Title() {
    Stack() {
      Text('「')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: 0, y: 0 })
        .opacity(this.frameOp)

      Text('理')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.liX, y: this.liY })
        .scale({ x: this.nameScale, y: this.nameScale })

      Text('」')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.CW * 2, y: 0 })
        .opacity(this.frameOp)

      Text('是')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.CW * 3, y: 0 })
        .opacity(this.restOp)

      Text('有')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.CW * 4, y: 0 })
        .opacity(this.restOp)

      Text('层')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.cengX, y: this.cengY })
        .scale({ x: this.nameScale, y: this.nameScale })

      Text('数')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.CW * 6, y: 0 })
        .opacity(this.restOp)

      Text('的')
        .fontSize(FS.DISPLAY)
        .fontColor(C.TEXT)
        // 大字压在视频上，光晕把笔画从明暗交错的树影里托起来；
        // 只跟着字走，字缝间的画面照样透。
        .textShadow({ radius: 14, color: '#F5FFFFFF', offsetX: 0, offsetY: 0 })
        .width(this.CW)
        .textAlign(TextAlign.Center)
        .position({ x: this.CW * 7, y: 0 })
        .opacity(this.restOp)

    }
    .width(this.CW * 8)
    .height(48)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // ===== 最底层：季节视频，铺满整屏 =====
      ForestVideo()
        .scale({ x: this.focus >= 0 && !this.returning ? 1.13 : 1,
          y: this.focus >= 0 && !this.returning ? 1.13 : 1,
          centerX: this.originX, centerY: this.originY })
        .animation({ duration: this.reduceMotion ? 0 : (this.returning ? 340 : 620), curve: Curve.EaseInOut })
        .hitTestBehavior(HitTestMode.None)

      // ===== 顶部白纱 + 上方两角暗角（只罩上方，不整屏）=====
      // 【第 13 轮】需求方明确要回这两层：白纱托住头部三行字，暗角压住上方左右两角，
      // 让纱读成「中间亮、角上沉」，而不是一整片平雾。第 12 轮删掉的那版是「上下两片整屏渐变」，
      // 这次只留上方一段，42% 高度处就收干净 —— 中段树影和底部两颗按钮完全不受影响。
      //
      // 【关键】这两层必须夹在视频和内容层之间。盖在文字上面的话，74% 的白会把
      // 深色字冲成浅灰，等于白做 —— 文字必须压在纱之上。
      //
      // 纱的浓度是按「字压在纱上」核过的：标题处约 83% 白、题干处约 57% 白，
      // 背景亮度远高于 0.74 薄纱下的最坏帧，所以 Theme 里那条灰阶不用动。
      Column()
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
        .linearGradient({
          angle: 180,
          colors: [['#D9FFFFFF', 0], ['#99FFFFFF', 0.14], ['#66FFFFFF', 0.24], ['#1FFFFFFF', 0.34], ['#00FFFFFF', 0.42]]
        })
        .hitTestBehavior(HitTestMode.None)

      // 暗角分两层：ArkUI 一个组件只能挂一条径向渐变，左右两角各一层。
      // 半径 240vp ≈ 效果图里 52%×38% 的椭圆；中心 34% 墨色，55% 处降到 15%，边缘收干净。
      Column()
        .width('100%')
        .height('100%')
        .radialGradient({
          center: [0, 0],
          radius: 240,
          colors: [['#570C120E', 0], ['#260C120E', 0.55], ['#000C120E', 1]]
        })
        .hitTestBehavior(HitTestMode.None)

      Column()
        .width('100%')
        .height('100%')
        .radialGradient({
          center: [1, 0],
          radius: 240,
          colors: [['#570C120E', 0], ['#260C120E', 0.55], ['#000C120E', 1]]
        })
        .hitTestBehavior(HitTestMode.None)

      // 状态栏单独托亮，避免角落的暗色渐变压住时钟。
      Column()
        .width('100%')
        .height(this.safeTop + 14)
        .linearGradient({ angle: 180, colors: [['#60FFFDF2', 0], ['#00FFFDF2', 1]] })
        .hitTestBehavior(HitTestMode.None)

      // ===== 展开时的背景虚化 =====
      // 树展开后背景必须让位。视频是流动的、明暗乱跳的，树那几十条细枝压在上面
      // 会被树干和光斑抢走注意力——「能看清树」比「能看见视频」更要紧。
      // 这里在视频之上、树之下垫一层毛玻璃：模糊 + 一层薄墨色，
      // 视频的色调和光感还在（不是变成一块死灰），但细节全部糊掉，树就跳出来了。
      //
      // 强度跟着 rise 走，展开的过程是一次「背景虚焦」，不是突然切换；
      // 收起时同样平滑退回去。只在 rise>0 时才挂，收起态零开销。
      if (this.rise > 0.001) {
        Column()
          .width('100%')
          .height('100%')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .backdropBlur(13 * this.rise)
          .backgroundColor('#52FFFFFF')
          .opacity(this.rise)
          .hitTestBehavior(HitTestMode.None)
      }

      // ===== 第二层：能力树，下滑才展开 =====
      // 视频直接铺满，不压纱；树滑下来时落在屏幕正中。
      Stack({ alignContent: Alignment.TopStart }) {
        Canvas(this.ctx)
          .width(TreePainter.W * this.s * this.treeK())
          .height(this.treeH())
          .position({ x: this.canvasX(), y: 0 })
          .hitTestBehavior(HitTestMode.None)
          .onReady(() => {
            this.ctxReady = true;
            this.paintGhost();
          })

      }
      .width('100%')
      .height(this.treeH())
      // rise=0：整块落到屏外看不见；rise=1：竖直居中（treeTop）
      .translate({ y: this.treeTop() + (1 - this.rise) * (this.vpH + this.treeH()) })
      // 展开时拉到全实色：背后已经是虚化底，树再半透就白虚一次了
      .opacity(this.focus >= 0 && this.sceneReady ? 0 : 0.35 + this.rise * 0.65)
      // 树本身不接触摸；点果实/叶子由根 Stack 的 onTouch 统一判定（它不受 translate 影响）。
      .hitTestBehavior(HitTestMode.None)

      // 内容层。树展开时整层让位（淡出 + 失效），免得标题压在树冠上
      Column() {
        this.Head()

        Row() {
          this.Title()
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .margin({ top: 40 })
        // 整组适度下移，不改变字号、字距和原有动画。
        .translate({ y: this.tailY + 32 })

        Blank().layoutWeight(1).hitTestBehavior(HitTestMode.None)
        if (!this.introSeen) {
          Scroll() {
            this.Guide()
          }
          .width('100%')
          .constraintSize({ maxHeight: Math.max(130, this.boxH() - this.safeTop - this.safeBottom - 300) })
          .margin({ top: 48, bottom: 16 })
          .opacity(this.ctrlOp)
        }

        if (!this.probeDone) {
          LineButton({ forest: true, label: '开始摸底', h: 54, onTap: () => {
            this.startInterview();
          } })
            .width('100%').constraintSize({ maxWidth: 370 }).alignSelf(ItemAlign.Center)
            .opacity(this.ctrlOp)
            .margin({ bottom: 28 })
        } else {
          Row() {
            LineButton({ forest: true, label: '面试', h: 48, radius: R.L, onTap: () => {
              this.startInterview();
            } })
              .layoutWeight(1)

            LineButton({ forest: true, label: '练习', warm: false, h: 48, radius: R.L, onTap: () => {
              this.startPractice();
            } })
              .layoutWeight(1)
              .margin({ left: 12 })
          }
          .width('100%').constraintSize({ maxWidth: 304 }).alignSelf(ItemAlign.Center)
          .margin({ bottom: 28 })
          .opacity(this.ctrlOp)
        }

        if (this.introSeen) {
          Blank().layoutWeight(0.48).hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: SP.S26, right: SP.S26, top: this.safeTop, bottom: this.safeBottom })
      .alignItems(HorizontalAlign.Start)
      // 整层手势（原有的两个提示药丸都删了，全靠手势）：
      //   下滑 → 展开能力树；上滑 → 进历史记录。
      // 只在 onActionEnd 判定，不在 onActionUpdate 里跟手改 rise ——
      // 因为这一层的 hitTestBehavior 跟着 rise 变（展开后让位给树），
      // 拖动中途改 rise 会把 hitTest 切到 None、把这次手势打断。
      .parallelGesture(PanGesture({ direction: PanDirection.Vertical })
        .onActionEnd((e: GestureEvent) => {
          if (this.rise < 0.35) {
            if (e.offsetY < -80) {
              this.openHistory();
            } else if (e.offsetY > 60) {
              this.expandTree();
            }
          }
        }))
      // 树展开时这一层让位：淡出并让树吃掉触摸，标题不会再压在树冠上
      .opacity(1 - this.rise)
      .hitTestBehavior(this.rise > 0.5 ? HitTestMode.None : HitTestMode.Default)
      .animation({ duration: 220, curve: Curve.EaseOut })

      if (this.rise > 0.5 && this.focus < 0) {
        if (this.listOpen) {
          NodeList({ nodes: this.ghost, onPick: (i: number) => { this.openNodeSheet(i); } })
            .margin({ top: this.safeTop + 8, left: 20 })
            .width(this.vpW - 40).height(this.boxH() - this.safeTop - this.safeBottom - 106)
        } else {
          ForEach(MODULE_LABELS, (name: string, i: number) => {
            Text(name).fontColor(C.TEXT).fontSize(FS.XS).textShadow({ radius: 5, color: '#FFFFFFFF' })
              .position({ x: this.canvasX() + (i % 2 === 0 ? 217 : 36) * this.s * this.treeK(),
                y: this.treeTop() + (TreePainter.point(i * 2 + 1)[1] + 25) * this.s * this.treeK() })
              .hitTestBehavior(HitTestMode.None)
          })
        }
      }
      // 树展开后的「收起」。
      // 原来它在 (vpW-90, 150) 冒出来 —— 那是屏上三分之一的树冠，
      // 深灰字压在亮叶子上等于隐形，还会跟展开提示各管一段。
      // 现在固定在底部同一条线上（提示药丸消失的位置），
      // 同样垫一层：树展开后背后换成整片视频，雪地/浓荫都压不住灰字。
      if (this.rise > 0.5 && this.focus < 0) {
        Row({ space: 12 }) {
          Button(this.listOpen ? '看树' : '考点列表')
            .fontSize(FS.CAP).fontColor(C.TEXT).height(44).backgroundColor('#EDFFFDF4')
            .onClick(() => { this.listOpen = !this.listOpen; })
          Row() {
            Text('收起')
              .fontSize(FS.MIN)
              .fontColor(C.DIM)
            Image($r('app.media.line_chevron')).width(12).height(12)
              .rotate({ angle: -90 }).margin({ left: 4 })
          }
          .padding({ left: 20, right: 20, top: 11, bottom: 11 }).constraintSize({ minHeight: 44 })
          .borderRadius(22)
          .backdropBlur(18)
          .backgroundColor('#D9FFFFFF')
          .border({ width: 1, color: '#66FFFFFF', radius: 22 })
          .onClick(() => {
            this.getUIContext().animateTo({ duration: 260, curve: Curve.EaseOut }, () => {
              this.rise = 0;
            });
            this.listOpen = false;
            // 收起时把信息卡一并关掉：树都退下去了，卡片不该还挂在半空
            this.sheetIdx = -1;
          })
        }
        // 外侧负责「撑满 + 居中」，内侧按内容自适应。
        // 直接把 width('100%') 写在有 padding 的药丸上，会被拉成一整条横幅。
        .width('100%')
        .justifyContent(FlexAlign.Center)
        // 需求方要求「收起胶囊往下」：从原来的 boxH()-120 一路沉到贴近底部安全区上沿。
        // 药丸高约 37vp，再留 44vp 落在手势条上方，视觉上就是「压在最底下」。
        .position({ x: 0, y: this.boxH() - this.safeBottom - 44 - 37 })
      }

      // 点「面试」不再弹中间选择层，直接进面试流程（Measure）。

      // 点果实 / 叶子弹出的信息卡：底部 sheet，盖住整屏，点遮罩关。
      // 果实进入枝条特写，花苞直接展示未测信息。
      if (this.focus >= 0) {
        BranchFocus({idx:this.focus,level:this.ghost[this.focus].level,
          detailsOpen: this.sheetIdx >= 0, initialSlot: this.practiceSlot, nodes: this.ghost,
          originX: this.originX, originY: this.originY, startScale: this.s * this.treeK(),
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
      if (this.sheetIdx >= 0 && this.sheetIdx < TREE.length) {
        SheetMask({ onClose: () => {
          this.sheetIdx = -1;
        } }) {
          this.NodeSheet(this.sheetIdx)
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.BG)
    // 量真实可用高度。整屏高 vpH 含状态栏和手势条，比这里矮 60 多 vp，
    // 拿它算居中会让树整体偏下。
    .onAreaChange((_o: Area, n: Area) => {
      const h: number = Number(n.height);
      if (h > 0 && Math.abs(h - this.areaH) > 0.5) {
        this.areaH = h;
      }
    })
    // 点击树上的果实/叶子：根 Stack 的 onTouch 一定收得到（不受 translate/子层 hitTest 影响）。
    // 用页面绝对坐标判定 —— 落点的绝对位置就是 overlay 里用的 (canvasX + x*k, treeTop + y*k)。
    .onTouch((e: TouchEvent) => {
      if (e.type !== TouchType.Down || this.listOpen || this.focus >= 0 || this.sheetIdx >= 0 || this.rise < 0.5 || this.targets.length === 0) {
        return;
      }
      const k: number = this.s * this.treeK();
      const px: number = e.touches[0].x;
      const py: number = e.touches[0].y;
      const cx: number = this.canvasX();
      const cy: number = this.treeTop();
      let best: number = -1;
      let bestD: number = 9999;
      for (let i = 0; i < this.targets.length; i++) {
        const t: number[] = this.targets[i];
        const ax: number = cx + t[0] * k;
        const ay: number = cy + t[1] * k;
        const d: number = Math.sqrt((px - ax) * (px - ax) + (py - ay) * (py - ay));
        if (d < 24 && d < bestD) {
          bestD = d;
          best = t[2];
        }
      }
      if (best >= 0 && best < this.ghost.length) {
        if (this.ghost[best].reached) {
          const anchor = TreePainter.point(best);
          this.originX = cx + anchor[0]*k;
          this.originY = cy + anchor[1]*k;
          this.zoom(best);
        } else {
          this.openNodeSheet(best);
        }
      }
    })
  }

  pageTransition() {
    PageTransitionEnter({ duration: 370, curve: Curve.EaseOut }).opacity(0)
    PageTransitionExit({ duration: 240, curve: Curve.EaseIn }).opacity(0)
  }
}
