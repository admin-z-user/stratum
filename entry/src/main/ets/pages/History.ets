import { Review } from '../logic/Review';
import { LengthMetrics } from '@kit.ArkUI';
import { C, FS, fs, LH, SP } from '../logic/Theme';
import { Store, Session } from '../logic/Store';
import { Cloud } from '../logic/Cloud';
import { Nav } from '../logic/Nav';
import { SessionRecord } from '../model/Types';
import { TREE } from '../model/TreeData';
import { LineButton, LinkText, TopAction } from '../components/UiKit';
import { PageBg } from '../components/PageBg';
import { Recorder } from '../logic/Recorder';
import { common } from '@kit.AbilityKit';

function pad2(n: number): string {
  return n < 10 ? ('0' + n) : ('' + n);
}

interface HistoryDay {
  date: string;
  records: SessionRecord[];
}

function timeOf(ts: number): string {
  const d: Date = new Date(ts);
  return pad2(d.getHours()) + ':' + pad2(d.getMinutes());
}

function groupDays(records: SessionRecord[]): HistoryDay[] {
  const days: HistoryDay[] = [];
  const year = new Date().getFullYear();
  for (const record of records) {
    const d = new Date(record.ts);
    const date = (d.getFullYear() === year ? '' : d.getFullYear() + '年') +
      (d.getMonth() + 1) + '月' + d.getDate() + '日';
    const day = days.find((item: HistoryDay) => item.date === date);
    if (day) {
      day.records.push(record);
    } else {
      days.push({ date: date, records: [record] });
    }
  }
  return days;
}

@Entry
@Component
struct History {
  @StorageProp('safeTop') safeTop: number = 40;
  @StorageProp('safeBottom') safeBottom: number = 28;
  @State days: HistoryDay[] = [];
  @State openDate: string = '';
  @State syncHint: string = '';
  @State managing: boolean = false;
  @State moves: string[] = [];
  @State hasTwo: boolean = false;
  private firstLoad: boolean = true;

  aboutToAppear(): void {
    const h: SessionRecord[] = Store.history();
    this.apply(h);
    // 先拿本地数据把界面填上，云端回来再覆盖 —— 断网时用户看到的东西不变
    if (Cloud.on()) {
      this.syncHint = '正在同步';
      Cloud.sync(h, this.recDir()).then((merged: SessionRecord[]) => {
        this.apply(merged);
        this.syncHint = '';
        return this.pushAudio(merged);
      }).catch(() => {
        this.refresh();
        this.syncHint = '云端同步未完成，重新进入历史页可重试';
      });
    }
  }

  private refresh(): void {
    this.apply(Store.history());
  }

  /** 从复盘页回来（删了一条 / 补了录音）时，列表要立刻跟着变，不用等下次进页面 */
  onPageShow(): void {
    this.refresh();
  }

  /** 本地录音目录：filesDir/rec，和 Recorder 开录时用的是同一个 */
  private recDir(): string {
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    return ctx.filesDir + '/rec';
  }

  private async pushAudio(h: SessionRecord[]): Promise<void> {
    if (h.length === 0 || !Store.bool('cloud_audio_consent', false)) {
      return;
    }
    const seq = Store.syncGeneration();
    const dir = this.recDir();
    for (let i = 0; i < h.length; i++) {
      if (seq !== Store.syncGeneration() || !Store.bool('cloud_audio_consent', false)) {
        return;
      }
      const rec: SessionRecord = h[i];
      if (rec.audio === undefined || rec.audio === null || Store.audioKey(Store.recordUid(rec)).length > 0) {
        continue;
      }
      if (!await Cloud.uploadAudio(dir, rec.audio.file, rec.ts)) {
        this.syncHint = '部分录音未同步，请检查本地文件、网络或 16 MiB 大小限制';
      }
    }
  }

  private apply(h: SessionRecord[]): void {
    this.days = groupDays(h);
    if (this.firstLoad || (this.openDate && !this.days.some((day: HistoryDay) => day.date === this.openDate))) {
      this.openDate = this.days.length > 0 ? this.days[0].date : '';
      this.firstLoad = this.days.length === 0;
    }
    const valid = h.filter((r: SessionRecord) => Review.count(r) > 0);
    this.hasTwo = valid.length >= 2;
    this.moves = this.hasTwo ? Review.changes(valid[0], valid[1]) : [];
  }

  @Builder RecordRow(record: SessionRecord) {
    Row() {
      Column({ space: SP.S4 }) {
        Text(timeOf(record.ts) + '    已答 ' + Review.count(record) + ' / ' + TREE.length +
          (record.audio ? '    有录音记录' : '')).fontSize(FS.BODY).fontColor(C.TEXT)
        Text(Review.summary(record)).fontSize(FS.SUB).fontColor(C.DIM)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).padding({ top: SP.S12, bottom: SP.S12 })
      Image($r('app.media.line_chevron'))
        .width(14).height(14)
        .margin({ left: SP.S12 })
    }
    .width('100%')
    .constraintSize({ minHeight: 50 })
    .border({ width: { bottom: 0.6 }, color: '#302D3C30' })
    .onClick(() => {
      Session.review = record;
      Nav.to('pages/Result');
    })
  }

  @Builder DayRow(day: HistoryDay) {
    Column() {
      Row() {
        Text(day.date)
          .fontSize(FS.H)
          .fontColor(C.TEXT)
        Blank()
        Text(day.records.length + ' 次面试')
          .fontFeature('tnum 1')
          .fontSize(FS.SUB)
          .fontColor(C.DIM)
        Image($r('app.media.line_chevron'))
          .width(14).height(14)
          .rotate({ angle: this.openDate === day.date ? -90 : 90 })
          .margin({ left: SP.S12 })
      }
      .width('100%')
      .constraintSize({ minHeight: 54 })
      .onClick(() => {
        this.getUIContext().animateTo({ duration: 270, curve: Curve.EaseOut }, () => {
          this.openDate = this.openDate === day.date ? '' : day.date;
        });
      })
      if (this.openDate === day.date) {
        Column() {
          ForEach(day.records, (record: SessionRecord) => {
            this.RecordRow(record)
          }, (record: SessionRecord) => Store.recordUid(record))
        }
        .padding({ left: SP.S16 })
        .border({ width: { left: 1 }, color: C.SHEET_EDGE })
        .transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%')
    .border({ width: { bottom: this.openDate === day.date ? 0 : 0.6 }, color: '#302D3C30' })
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 全站统一背景：季节视频 + 重度毛玻璃 + 浓白纱（见 components/PageBg.ets）
      PageBg()

      Column() {
        Row() {
          Text('历史')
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

      if (this.syncHint.length > 0) {
        Text(this.syncHint).fontSize(FS.CAP).fontColor(C.DIM).width('100%')
      }
      if (this.days.length === 0) {
        Text('还没有记录。测一次就会存在这儿。')
          .fontSize(FS.SUB)
          .fontColor(C.DIM2)
          .width('100%')
          .margin({ top: SP.S16 })
        Blank()
        LineButton({ label: '去测一次', glass: true, h: 44, onTap: () => {
          Session.startInterview();
          Nav.to('pages/Measure');
        } })
          .margin({ bottom: 24 })
      } else {
        Scroll() {
          Column() {
            Text(this.hasTwo ? '最近两次有效面试' : '面试回顾')
              .fontSize(FS.TITLE)
              .fontColor(C.TEXT)
              .lineHeight(fs(FS.TITLE, LH.TITLE))
              .width('100%')
              .margin({ top: SP.S8 })
            if (this.hasTwo && this.moves.length > 0) {
              ForEach(this.moves, (m: string, i: number) => {
                Text(m)
                  .fontSize(FS.SUB)
                  .fontColor(C.TEXT)
                  .lineHeight(fs(FS.SUB, LH.BODY))
                  .width('100%')
                  .margin({ top: SP.S4 })
              }, (m: string) => m)
            } else {
              Text('再面试一次，就能对比相同考点的变化。')
                .fontSize(FS.CAP)
                .fontColor(C.DIM2)
                .lineHeight(fs(FS.CAP, LH.NOTE))
                .width('100%')
                .margin({ top: SP.S8 })
            }

            Text('全部记录')
              .fontSize(FS.CAP)
              .fontColor(C.DIM2)
              .letterSpacing(1)
              .width('100%')
              .margin({ top: SP.S26 })
            ForEach(this.days, (day: HistoryDay) => {
              this.DayRow(day)
            }, (day: HistoryDay) => day.date + JSON.stringify(day.records.map((r: SessionRecord) => Store.recordUid(r))))
          }
          .width('100%')
        }
        .layoutWeight(1)
        // Scroll 在内容不满一屏时默认把内容居中，记录少的时候会被推到页面中间；钉到顶部
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(14) })
      }

      if (this.days.length > 0) {
        Row() {
          LinkText({ label: this.managing ? '完成' : '管理记录', onTap: () => {
            this.managing = !this.managing;
          } })
          if (this.managing) {
            Blank()

            LinkText({ label: '清空记录', danger: true, onTap: () => {
              this.getUIContext().showAlertDialog({
                title: '清空全部面试记录？',
                message: '会删除本机的面试、录音、能力树进度和练习记录。' +
                  (Cloud.on() ? '同时会请求删除云端记录和录音。' : '') + '此操作无法撤销。',
                primaryButton: { value: '取消', action: () => {} },
                secondaryButton: { value: '确认清空', fontColor: C.DANGER, action: () => {
                  if (!Store.clearHistory()) {
                    this.getUIContext().getPromptAction().showToast({ message: '清空失败，请检查存储空间后重试' });
                    return;
                  }
                  Recorder.clearExcept(this.recDir(), '');
                  this.managing = false;
                  this.apply([]);
                  // Store 回调负责云端清空；失败时 clearBefore 留给下次同步重试。
                  try {
                    this.getUIContext().getPromptAction().showToast({ message: Cloud.on() ? '本机已清空，云端清理待确认' : '已清空本机记录', duration: 2000 });
                  } catch (e) {
                  }
                } }
              });
            } })
          }
        }
        .width('100%')
        .margin({ top: SP.S8, bottom: SP.S16 })
      }
    }
    .width('100%')
    .height('100%')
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
