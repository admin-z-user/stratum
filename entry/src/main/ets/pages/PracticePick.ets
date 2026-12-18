import { LengthMetrics } from '@kit.ArkUI';
import { C, FS, fs, LH, SP } from '../logic/Theme';
import { TREE } from '../model/TreeData';
import { WeakQ } from '../model/Types';
import { Store, Session } from '../logic/Store';
import { Nav } from '../logic/Nav';
import { LineButton, TopAction } from '../components/UiKit';
import { PageBg } from '../components/PageBg';

/** 一个节点底下的缺口汇总：这个节点还欠几句没练清 */
interface NodeGap {
  idx: number;
  name: string;
  module: string;
  count: number;
  /** 其中落在断口上的几句 */
  onCut: number;
}

/**
 * 选题页：把还没练清的句子按节点分组摊开。
 *
 * 第一层回答「我这个节点还欠几句」——跟结果页的树是同一套坐标；
 * 第二层回答「具体该练哪一句」——点了就只练那一句。
 *
 * 练清的句子不在这一页出现：它被直接从弱题表里划掉，
 * 换来的东西长在树上 —— 那一格多一片叶子。
 */
@Entry
@Component
struct PracticePick {
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @State weak: WeakQ[] = [];
  /** 展开的是哪个节点，-1 表示都收着 */
  @State openIdx: number = -1;

  aboutToAppear(): void {
    this.weak = Store.weakList();
    // 进页面先全收着：先看清自己欠了几句，再决定咬哪一句
    this.openIdx = -1;
  }

  onPageShow(): void {
    this.weak = Store.weakList();
  }

  /** 按节点归组。欠得多的排前面 */
  private groups(): NodeGap[] {
    const out: NodeGap[] = [];
    for (let i = 0; i < this.weak.length; i++) {
      const w: WeakQ = this.weak[i];
      let hit: number = -1;
      for (let j = 0; j < out.length; j++) {
        if (out[j].idx === w.nodeIdx) {
          hit = j;
          break;
        }
      }
      const cut: boolean = w.atCut === true;
      if (hit < 0) {
        const g: NodeGap = {
          idx: w.nodeIdx,
          name: w.nodeName,
          module: w.module,
          count: 1,
          onCut: cut ? 1 : 0
        };
        out.push(g);
      } else {
        out[hit].count += 1;
        if (cut) {
          out[hit].onCut += 1;
        }
      }
    }
    for (let i = 1; i < out.length; i++) {
      const cur: NodeGap = out[i];
      let j: number = i - 1;
      while (j >= 0 && PracticePick.groupBefore(cur, out[j])) {
        out[j + 1] = out[j];
        j -= 1;
      }
      out[j + 1] = cur;
    }
    return out;
  }

  private static groupBefore(a: NodeGap, b: NodeGap): boolean {
    if (a.count !== b.count) {
      return a.count > b.count;
    }
    if (a.onCut !== b.onCut) {
      return a.onCut > b.onCut;
    }
    return a.idx < b.idx;
  }

  /** 这个节点里的句子：断口与漏得多的优先 */
  private itemsOf(idx: number): WeakQ[] {
    const list: WeakQ[] = [];
    for (let i = 0; i < this.weak.length; i++) {
      if (this.weak[i].nodeIdx === idx) {
        list.push(this.weak[i]);
      }
    }
    for (let i = 1; i < list.length; i++) {
      const cur: WeakQ = list[i];
      let j: number = i - 1;
      while (j >= 0 && PracticePick.itemBefore(cur, list[j])) {
        list[j + 1] = list[j];
        j -= 1;
      }
      list[j + 1] = cur;
    }
    return list;
  }

  private static itemBefore(a: WeakQ, b: WeakQ): boolean {
    const aCut: boolean = a.atCut === true;
    const bCut: boolean = b.atCut === true;
    if (aCut !== bCut) {
      return aCut;
    }
    return (a.missN === undefined ? 0 : a.missN) > (b.missN === undefined ? 0 : b.missN);
  }

  private pick(w: WeakQ): void {
    Session.choosePractice(w.nodeIdx, w.q, w.gaps);
    Nav.to('pages/Practice');
  }

  @Builder Head() {
    Row() {
      Text('练习')
        .fontSize(FS.CAP)
        .fontColor(C.DIM2)
        .letterSpacing(1.2)
      Blank()
      TopAction({ label: '返回', onTap: () => { Nav.back(); } })
    }
    .width('100%')
    .margin({ top: SP.S8 })
  }

  @Builder QuestionRow(w: WeakQ) {
    Column() {
      Row() {
        Text(['机制', '落地', '验证'][TREE[w.nodeIdx].questions.findIndex(item => item.q === w.q)])
          .fontSize(FS.SUB).fontColor(C.DIM).margin({ right: SP.S8 })
        Blank()
        Image($r('app.media.line_chevron')).width(16).height(16)
        if (w.tries !== undefined && w.tries > 0) {
          Text('试过 ' + w.tries + ' 轮')
            .fontSize(FS.MIN)
            .fontColor(C.DIM2)
        }
      }
      .width('100%')

      Text(w.q)
        .fontSize(FS.LABEL)
        .fontColor(C.TEXT)
        .lineHeight(fs(FS.LABEL, LH.BODY))
        .width('100%')
        .margin({ top: SP.S4 })

      Text('你当时说：' + (w.a.length > 24 ? w.a.substring(0, 24) + '…' : w.a))
        .fontSize(FS.CAP)
        .fontColor(C.DIM2)
        .lineHeight(fs(FS.CAP, LH.NOTE))
        .width('100%')
        .margin({ top: SP.S4 })
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ top: 10, bottom: 10, left: SP.S12, right: SP.S12 })
    .border({ width: { left: 1 }, color: C.LINE })
    .onClick(() => {
      this.pick(w);
    })
  }

  @State private entered: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 全站统一背景：季节视频 + 重度毛玻璃 + 浓白纱（见 components/PageBg.ets）
      PageBg()

      Column() {
        this.Head()

      Text('待练题目')
        .fontSize(FS.TITLE)
        .fontColor(C.TEXT)
        .lineHeight(fs(FS.TITLE, LH.TITLE))
        .width('100%')
        .margin({ top: SP.S8 })

      Text(this.weak.length > 0
        ? '选一个考点，接着练上次没说清的题。'
        : '暂时没有待练题目。可以开始一次新的面试。')
        .fontSize(FS.CAP)
        .fontColor(C.DIM2)
        .lineHeight(fs(FS.CAP, LH.BODY))
        .width('100%')
        .margin({ top: SP.S4 })

      if (this.weak.length === 0) {
        Blank()
        LineButton({ label: '去面试', glass: true, h: 44, onTap: () => {
          Session.startInterview();
          Nav.to('pages/Measure');
        } })
          .margin({ bottom: 24 })
      } else {
        Scroll() {
          Column() {
            if (this.weak.length > 0) {
              LineButton({ label: '开始练习', onTap: () => {
                this.pick(this.itemsOf(this.groups()[0].idx)[0]);
              } }).margin({ bottom: SP.S12 })
            }
            ForEach(this.groups(), (g: NodeGap, gi: number) => {
              Column() {
                Row() {
                  Column() {
                    Text(g.name)
                      .fontSize(FS.H)
                      .fontColor(C.TEXT)
                    Text(g.module + ' · 第 ' + (g.idx + 1) + ' 格')
                      .fontSize(FS.CAP)
                      .fontColor(C.DIM2)
                      .margin({ top: SP.S4 })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Column() {
                    Text('待练 ' + g.count + ' 题')
                      .fontFeature('tnum 1')
                      .fontSize(FS.CAP)
                      .fontColor(C.DIM2)
                  }
                  .alignItems(HorizontalAlign.End)

                  Image($r('app.media.line_chevron'))
                    .width(14).height(14)
                    .rotate({ angle: this.openIdx === g.idx ? -90 : 90 })
                    .margin({ left: 10 })
                }
                .width('100%')
                .padding({ top: 10, bottom: 10 })
                .onClick(() => {
                  this.getUIContext().animateTo({ duration: 270, curve: Curve.EaseOut }, () => {
                    this.openIdx = this.openIdx === g.idx ? -1 : g.idx;
                  });
                })

                if (this.openIdx === g.idx) {
                  Column() {
                    ForEach(this.itemsOf(g.idx), (w: WeakQ, i: number) => {
                      this.QuestionRow(w)
                    }, (w: WeakQ, i: number) => 'q' + g.idx + '_' + i + '_' + w.q)
                  }
                  .width('100%')
                  .padding({ bottom: SP.S4 })
                  .transition(TransitionEffect.OPACITY)
                }
              }
              .width('100%')
              .border({ width: { bottom: 0.6 }, color: '#302D3C30' })
            }, (g: NodeGap, gi: number) => 'g' + g.idx + '_' + gi)
          }
          .width('100%')
          .padding({ bottom: SP.S12 })
        }
        .layoutWeight(1)
        .align(Alignment.Top).scrollBar(BarState.Off)
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(14) })
        .margin({ top: SP.S8 })
      }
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
