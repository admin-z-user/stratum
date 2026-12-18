import { Store } from '../logic/Store';
import { Review, LEVELS } from '../logic/Review';
import { FS, C, SP, R } from '../logic/Theme';

@Component
export struct NodeHistory {
  idx: number = 0;
  @State rows: string[] = [];

  aboutToAppear(): void {
    for (const record of Store.history()) {
      if (Review.tested(record, this.idx)) {
        this.rows.push(Review.fmtTs(record.ts) + ' · ' + LEVELS[Review.level(record, this.idx)]);
        if (this.rows.length === 5) {
          break;
        }
      }
    }
  }

  build() {
    Column({ space: SP.S8 }) {
      Text('历次测评').fontSize(FS.SUB).fontColor(C.DIM)
      if (!this.rows.length) {
        Text('暂无测评记录').fontSize(FS.CAP).fontColor(C.DIM)
      }
      ForEach(this.rows, (row: string, i: number) => {
        Text(row).fontSize(FS.CAP).fontColor(C.TEXT).width('100%')
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .backgroundColor(i === 0 ? C.HILITE : Color.Transparent).borderRadius(R.S)
      }, (row: string, i: number) => row + i)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}
