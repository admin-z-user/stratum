import { TREE } from '../model/TreeData';
import { NodeState } from '../model/Types';
import { C, FS, R, SP } from '../logic/Theme';

@Component
export struct NodeList {
  nodes: NodeState[] = [];
  onPick: (idx: number) => void = () => {};

  build() {
    Scroll() {
      Column() {
        ForEach(this.nodes, (state: NodeState, i: number) => {
          Row({ space: SP.S8 }) {
            Column({ space: 3 }) {
              Text(TREE[i].module).fontSize(FS.MIN).fontColor(C.DIM)
              Text(TREE[i].name).fontSize(FS.BODY).fontColor(C.TEXT)
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Text(state.reached ? ['待提升', '部分说清', '已说清'][state.level] : '未测')
              .fontSize(FS.SUB).fontColor(C.DIM)
            Image($r('app.media.line_chevron')).width(14).height(14)
          }.width('100%').padding({ top: 10, bottom: 10 })
          .accessibilityGroup(true).onClick(() => { this.onPick(i); })
          Divider().color(C.LINE)
        }, (state: NodeState) => state.id + '_' + state.reached + '_' + state.level)
      }.width('100%').padding({ left: SP.S16, right: SP.S16 })
    }
    .align(Alignment.Top).backgroundColor('#F5FFFDF5').borderRadius(R.XL)
  }
}
