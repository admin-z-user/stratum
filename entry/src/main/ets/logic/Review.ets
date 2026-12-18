import { TREE } from '../model/TreeData';
import { SessionRecord } from '../model/Types';

export const LEVELS: string[] = ['待提升', '部分说清', '已说清'];

export class Review {
  static fmtTs(ts: number): string {
    const d: Date = new Date(ts);
    const hh: string = d.getHours() < 10 ? '0' + d.getHours() : '' + d.getHours();
    const mm: string = d.getMinutes() < 10 ? '0' + d.getMinutes() : '' + d.getMinutes();
    return (d.getMonth() + 1) + '/' + d.getDate() + ' ' + hh + ':' + mm;
  }

  static tested(r: SessionRecord, i: number): boolean {
    return r.tested === undefined ? i < r.levels.length : r.tested[i] === true;
  }

  static count(r: SessionRecord): number {
    return r.tested === undefined ? Math.min(r.levels.length, TREE.length) :
      r.tested.slice(0, TREE.length).filter((v: boolean) => v).length;
  }

  static level(r: SessionRecord, i: number): number {
    const n = r.sLv?.[i] ?? r.levels[i] ?? 0;
    return n === 2 || n === 1 ? n : 0;
  }

  static summary(r: SessionRecord): string {
    const counts = [0, 0, 0];
    for (let i = 0; i < TREE.length; i++) {
      if (Review.tested(r, i)) {
        counts[Review.level(r, i)]++;
      }
    }
    return Review.count(r) === 0 ? '未提交回答' :
      '已说清 ' + counts[2] + '   部分说清 ' + counts[1] + '   待提升 ' + counts[0];
  }

  static changes(now: SessionRecord, prev: SessionRecord): string[] {
    let common = 0;
    const changes: string[] = [];
    for (let i = 0; i < TREE.length; i++) {
      if (!Review.tested(now, i) || !Review.tested(prev, i)) {
        continue;
      }
      common++;
      const a = Review.level(now, i);
      const b = Review.level(prev, i);
      if (a !== b) {
        changes.push(TREE[i].name + ' · ' + LEVELS[b] + ' → ' + LEVELS[a]);
      }
    }
    if (common === 0) {
      return ['两次没有共同考点，暂时无法比较。'];
    }
    return ['共同考点 ' + common + ' 个，' + (changes.length ? changes.length + ' 个有变化' : '表现相同')].concat(changes);
  }
}
