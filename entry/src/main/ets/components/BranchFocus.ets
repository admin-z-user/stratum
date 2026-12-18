import { FrameCallback } from '@kit.ArkUI';
import { NodeState } from '../model/Types';
import { TREE } from '../model/TreeData';
import { Store, Session } from '../logic/Store';
import { Nav } from '../logic/Nav';
import { TreePainter } from '../logic/TreePainter';
import { C, FS, R, SP, fs, LH } from '../logic/Theme';
import { LineButton } from './UiKit';

function smooth(value: number): number {
  const t = Math.min(1,Math.max(0,value));
  return t*t*(3-2*t);
}

class DollyFrame extends FrameCallback {
  private step: (stamp: number) => void;
  constructor(step: (stamp: number) => void) {
    super();
    this.step = step;
  }
  onFrame(time: number): void {
    this.step(time/1000000);
  }
}

@Component
export struct BranchFocus {
  @StorageProp('reduceMotion') reduceMotion: boolean = false;
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  idx: number = 0;
  nodes: NodeState[] = [];
  originX: number = 0;
  originY: number = 0;
  startScale: number = 1;
  @Prop @Watch('fly') returning: boolean = false;
  @Prop detailsOpen: boolean = false;
  onReadyScene: () => void = () => {};
  onReturn: () => void = () => {};
  @State private phase: number = 0;
  private wide: ImageBitmap | null = null;
  private ready: boolean = false;
  private run: number = 0;
  level: number = 0;
  review: boolean = false;
  onClose: () => void = () => {};
  onPractice: (slot: number) => void = () => {};
  initialSlot: number = -1;
  onDetails: () => void = () => {};
  @State private selected: number = -1;
  @State private leaves: number[] = [];
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private timer: number = -1;
  private centers: number[][] = [0,1,2].map((slot: number) => TreePainter.leafCenter(-1,slot));

  aboutToAppear(): void {
    this.phase = this.initialSlot >= 0 ? 1 : 0;
    this.selected = this.initialSlot;
    this.leaves = Store.leafStates()[this.idx];
  }

  aboutToDisappear(): void {
    clearInterval(this.timer);
    this.ready = false;
    this.run++;
    this.wide?.close();
    this.wide = null;
  }

  private prepare(): void {
    if (this.ready) {
      this.draw();
      return;
    }
    const scene = new OffscreenCanvasRenderingContext2D(TreePainter.W,TreePainter.H,
      new RenderingContextSettings(true));
    TreePainter.paint(scene,this.nodes,this.review,this.idx);
    this.wide = scene.transferToImageBitmap();
    this.ready = true;
    this.draw();
    this.onReadyScene();
    if (this.returning || this.phase < 1) {
      this.fly();
    }
  }

  private fly(): void {
    if (!this.ready) {
      return;
    }
    clearInterval(this.timer);
    const generation = ++this.run;
    const start = this.phase;
    const end = this.returning ? 0 : 1;
    const duration = Math.max(1,Math.abs(end-start)*(this.reduceMotion ? 0 : (this.returning ? 340 : 620)));
    let previous = -1;
    let elapsed = 0;
    const callback = new DollyFrame((stamp: number) => {
      if (generation !== this.run || !this.ready) {
        return;
      }
      // 首帧合成或模拟器掉帧时，延长镜头时间，避免追赶时钟跳过推进段。
      if (previous >= 0) {
        elapsed += Math.min(32,Math.max(0,stamp-previous));
      }
      previous = stamp;
      const t = Math.min(1,elapsed/duration);
      this.phase = start+(end-start)*t;
      this.draw();
      if (t < 1) {
        this.getUIContext().postFrameCallback(callback);
      } else if (end === 0) {
        this.onClose();
      }
    });
    this.getUIContext().postFrameCallback(callback);
  }

  // 以果柄为跟踪点。先横移构图，再沿光轴推进，末段才让出信息区。
  private draw(angle: number = 0): void {
    const c = this.ctx;
    const k = Math.min(c.width/300,c.height*0.60/260);
    const p = TreePainter.point(this.idx);
    const travel = smooth(this.phase*1.12);
    const zoom = smooth(this.phase);
    const blend = smooth((this.phase-0.36)/0.34);
    const size = this.startScale*Math.pow(5*k/this.startScale,zoom);
    const arc = Math.sin(travel*Math.PI);
    const x = this.originX+(c.width/2-39*k-this.originX)*travel
      + (this.originY-c.height*0.30)*0.058*arc;
    const y = this.originY+(c.height*0.30-17*k-this.originY)*travel-11*k*arc;
    c.setTransform(1,0,0,1,0,0);
    c.clearRect(0,0,c.width,c.height);
    c.save();
    c.translate(x,y);
    c.rotate((this.originX > c.width/2 ? 1 : -1)*0.024*arc);
    c.scale(size,size);
    c.translate(-p[0],-p[1]);
    if (this.wide !== null && blend < 1) {
      c.globalAlpha = 1-blend;
      c.drawImage(this.wide,0,0,TreePainter.W,TreePainter.H);
    }
    if (blend > 0) {
      c.save();
      c.globalAlpha = blend;
      c.translate(p[0],p[1]);
      c.scale(0.2,0.2);
      c.translate(-111,-113);
      TreePainter.branch(c);
      c.restore();
    }
    c.globalAlpha = 1;
    TreePainter.part(c,this.level,p[0],p[1],16+this.level*4+(6-this.level*4)*blend);
    if (!this.review) {
      for (let j = 0; j < 3; j++) {
        const chosen = this.selected === j && !this.returning;
        if (chosen && this.leaves[j] !== 0) {
          const cx = p[0]+(this.centers[j][0]-111)*0.2;
          const cy = p[1]+(this.centers[j][1]-113)*0.2;
          const glow = c.createRadialGradient(cx,cy,1,cx,cy,8);
          glow.addColorStop(0,'#C0FFEDB3');
          glow.addColorStop(0.53,'#72FFDB76');
          glow.addColorStop(1,'#00FFDC89');
          c.fillStyle = glow;
          c.fillRect(cx-11,cy-11,22,22);
        }
        TreePainter.drawLeaf(c,this.idx,j,this.leaves[j],chosen,chosen ? angle : 0,blend);
      }
    }
    c.restore();
  }

  private select(x: number,y: number): void {
    if (this.returning || this.phase < 0.76) {
      return;
    }
    const k = Math.min(this.ctx.width / 300,this.ctx.height * 0.60 / 260);
    const px = (x-this.ctx.width/2)/k+150;
    const py = (y-this.ctx.height*0.30)/k+130;
    for (let j = 0; j < 3 && !this.review; j++) {
      if (this.leaves[j] !== 0 && Math.hypot(px-this.centers[j][0],py-this.centers[j][1]) < 45) {
        this.selected = j;
        clearInterval(this.timer);
        const start = Date.now();
        this.timer = setInterval(() => {
          const t = Math.min(1,(Date.now()-start)/540);
          this.draw(0.09*Math.sin(t*11.3)*(1-t)*(1-t));
          if (t >= 1) {
            clearInterval(this.timer);
          }
        },16);
        return;
      }
    }
    if (Math.hypot(px-110,py-177) < 58) {
      this.onDetails();
    } else {
      this.onReturn();
    }
  }

  private practice(): void {
    const q = TREE[this.idx].questions[this.selected].q;
    Session.choosePractice(this.idx, q);
    this.onPractice(this.selected);
    Nav.to('pages/Practice');
  }

  build() {
    Stack({alignContent: Alignment.TopStart}) {
      Column().width('100%').height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .backdropBlur(18*smooth(this.phase))
        .backgroundColor('#26FFFFFF').opacity(smooth(this.phase)).onClick(this.onReturn)
      Stack({alignContent: Alignment.Bottom}) {
        Canvas(this.ctx)
          .width('100%').height('100%')
          .onReady(() => { this.prepare(); })
          .onClick((e: ClickEvent) => { this.select(e.x,e.y); })
        Column({space: SP.S12}) {
          Row() {
            Text(TREE[this.idx].name).fontColor(C.TEXT).fontSize(FS.Q).layoutWeight(1)
            if (!this.review) {
              Text('测评详情').fontColor(C.AMBER_TX).fontSize(FS.CAP)
                .padding(8).onClick(this.onDetails)
            }
          }.width('100%')
          Text(TREE[this.idx].module + ' · ' + ['待提升','部分说清','已说清'][this.level])
            .fontColor(C.DIM).fontSize(FS.CAP)
          if (!this.review) {
          Row({ space: 8 }) {
            ForEach(['机制', '落地', '验证'], (label: string, i: number) => {
              Button(label).type(ButtonType.Normal).height(44).layoutWeight(1)
                .fontSize(FS.LABEL).borderRadius(R.M)
                .backgroundColor(this.selected === i ? '#704725' : C.FIELD)
                .fontColor(this.selected === i ? Color.White : C.TEXT)
                .accessibilityText(label + '，' + ['暂无练习记录', '待练', '已练清'][this.leaves[i]])
                .onClick(() => { this.selected = i; this.draw(); })
            })
          }.width('100%')
        }
        if (this.selected >= 0) {
            Text(['机制','落地','验证'][this.selected] + ' · ' +
              ['暂无练习记录','待练','已练清'][this.leaves[this.selected]])
              .fontColor(C.TEXT).fontSize(FS.SUB)
            Scroll() {
              Text(TREE[this.idx].questions[this.selected].q).fontColor(C.TEXT).fontSize(FS.BODY)
                .lineHeight(fs(FS.BODY,LH.BODY))
                .width('100%')
            }.constraintSize({maxHeight: 96})
            LineButton({label: this.leaves[this.selected] === 2 ? '再练这道题' : '练习这道题',
              glass: true, h: 44, onTap: () => { this.practice(); }})
          } else if (this.review) {
            Text('本次面试记录').fontSize(FS.CAP).fontColor(C.DIM)
            LineButton({label:'查看测评记录',glass:true,h:44,onTap:this.onDetails})
          } else {
            Text('选择题型查看题目').fontSize(FS.SUB).fontColor(C.TEXT)
            Text('绿叶已练清 · 黄叶待练').fontSize(FS.MIN).fontColor(C.DIM)
          }
        }
        .alignItems(HorizontalAlign.Start).width('100%').padding({ top: SP.S20, left: SP.S26, right: SP.S26, bottom: this.safeBottom + SP.S16 })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .borderRadius({topLeft:R.XL,topRight:R.XL}).backdropBlur(60)
        .linearGradient({ angle: 125, colors: [['#C7FCFCF2',0],['#92F9F8ED',1]] })
        .border({ width: { top: 1 }, color: C.SHEET_EDGE })
        .shadow({ radius: 18, color: '#14243120', offsetY: -4 })
        .onClick(() => {})
        .visibility(this.detailsOpen ? Visibility.Hidden : Visibility.Visible)
        .opacity(smooth((this.phase-0.69)/0.31))
        .translate({ y: 44*(1-smooth((this.phase-0.69)/0.31)) })
        .enabled(this.phase >= 0.76 && !this.returning)
      }.width('100%').height('100%')
      Button() {
        Row({ space: 6 }) {
          Image($r('app.media.line_chevron')).width(14).height(14).rotate({ angle: 180 })
          Text('返回').fontSize(FS.SUB).fontColor(C.TEXT)
        }
      }
        .visibility(this.detailsOpen ? Visibility.Hidden : Visibility.Visible)
        .padding({ left: 14, right: 16 })
        .height(40)
        .backgroundColor(C.FIELD)
        .border({ width: 1, color: C.SHEET_EDGE, radius: 20 })
        .margin({ top: this.safeTop + 12, left: SP.S20 }).opacity(smooth((this.phase-0.62)/0.3)).onClick(this.onReturn)
    }.width('100%').height('100%')
  }
}
