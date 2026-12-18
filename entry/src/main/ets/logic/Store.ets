import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { AudioRec, AudioSeg, NodeMemo, NodeState, Question, SessionRecord, WeakQ } from '../model/Types';
import { TREE } from '../model/TreeData';
import { DeleteMark, SyncGeneration, SyncPhase } from './SyncTypes';

/** 已练清题目的持久墓碑：旧 history 与新内存证据都不能把它复活。 */
interface WeakTombstone {
  qid?: string;
  tree: string;
  q: string;
  ts: number;
}

/** 本地删除标记；服务端删除失败也不能靠重新 pull 把它带回来。 */
interface HistoryMeta {
  /** uid 与 record.ts 对齐，不复用 ts 冲突作为身份。 */
  uids: string[];
  trees: string[];
  /** 已上传的 uid -> audio_key；音频不是新文件时不要重复上传。 */
  audio: AudioMeta[];
}

export interface HistorySnapshot {
  version: number;
  records: SessionRecord[];
  meta: HistoryMeta;
  deleted: DeleteMark[];
  clearBefore: number;
}

/** 只声明允许从 JSON 进入的字段，运行时由 field 做类型收窄。 */
class RawBox {
  ts?: Object;
  asked?: Object;
  deepest?: Object;
  cutName?: Object;
  levels?: Object;
  frags?: Object;
  weak?: Object;
  tested?: Object;
  sLv?: Object;
  sFr?: Object;
  audio?: Object;
  file?: Object;
  bytes?: Object;
  segs?: Object;
  node?: Object;
  q?: Object;
  qid?: Object;
  a?: Object;
  t0?: Object;
  t1?: Object;
  nodeIdx?: Object;
  nodeName?: Object;
  module?: Object;
  verdict?: Object;
  gaps?: Object;
  missN?: Object;
  atCut?: Object;
  tries?: Object;
  cleared?: Object;
  idx?: Object;
  level?: Object;
  fragility?: Object;
  reached?: Object;
  cut?: Object;
  practiced?: Object;
  uids?: Object;
  trees?: Object;
  deleted?: Object;
  uid?: Object;
  key?: Object;
  tree?: Object;
  records?: Object;
  meta?: Object;
  clearBefore?: Object;
  seq?: Object;
  phase?: Object;
  owner?: Object;
}

interface AudioMeta {
  uid: string;
  key: string;
}

interface IdentifiedRecord {
  rec: SessionRecord;
  uid: string;
  tree: string;
}

/**
 * 本地持久化。设置与业务数据分开：history / memo / weakbank 仍保留原 key，
 * 云同步使用的 history_snapshot 则一次性写入记录、身份、版本和删除标记。
 */
export class Store {
  private static p: preferences.Preferences | null = null;
  private static volatileUid: string = '';
  private static deleteHook: ((uid: string) => void) | null = null;
  private static clearHook: (() => void) | null = null;
  static readonly TREE_VERSION: string = 'v7';

  static init(ctx: common.Context): void {
    try {
      Store.p = preferences.getPreferencesSync(ctx, { name: 'boundary_store' });
    } catch (e) {
      Store.p = null;
    }
    if (Store.p !== null) {
      const ver: string = Store.str('tree_ver', '');
      if (ver !== Store.TREE_VERSION) {
        try {
          Store.p.putSync('tree_ver', Store.TREE_VERSION);
          Store.p.putSync('memo', '');
          Store.p.putSync('weakbank', '');
          Store.p.putSync('weak_cleared', '');
          Store.p.flush().catch(() => { console.error('Preferences 写入失败'); });
        } catch (e) {
          // 初次启动没有可写存储时退化为当次运行
        }
      }
      // 即使应用从未进入历史页，也尽早固定本机命名空间。
      Store.userId();
    }
  }

  static str(key: string, def: string): string {
    if (Store.p === null) {
      return def;
    }
    try {
      const v: preferences.ValueType = Store.p.getSync(key, def);
      return typeof v === 'string' ? v : def;
    } catch (e) {
      return def;
    }
  }

  static bool(key: string, def: boolean): boolean {
    if (Store.p === null) {
      return def;
    }
    try {
      const v: preferences.ValueType = Store.p.getSync(key, def);
      return typeof v === 'boolean' ? v : def;
    } catch (e) {
      return def;
    }
  }

  static put(key: string, value: string | boolean | number): void {
    if (Store.p === null) {
      return;
    }
    try {
      Store.p.putSync(key, value);
      Store.p.flush().catch(() => { console.error('Preferences 写入失败'); });
    } catch (e) {
      console.error('Preferences 更新失败');
    }
  }

  private static box(value: Object): RawBox | null {
    if (typeof value !== 'object' || value === null || Array.isArray(value)) {
      return null;
    }
    return value as RawBox;
  }

  private static field(o: RawBox, key: string): Object | undefined {
    switch (key) {
      case 'ts': return o.ts;
      case 'asked': return o.asked;
      case 'deepest': return o.deepest;
      case 'cutName': return o.cutName;
      case 'levels': return o.levels;
      case 'frags': return o.frags;
      case 'weak': return o.weak;
      case 'tested': return o.tested;
      case 'sLv': return o.sLv;
      case 'sFr': return o.sFr;
      case 'audio': return o.audio;
      case 'file': return o.file;
      case 'bytes': return o.bytes;
      case 'segs': return o.segs;
      case 'node': return o.node;
      case 'q': return o.q;
      case 'qid': return o.qid;
      case 'a': return o.a;
      case 't0': return o.t0;
      case 't1': return o.t1;
      case 'nodeIdx': return o.nodeIdx;
      case 'nodeName': return o.nodeName;
      case 'module': return o.module;
      case 'verdict': return o.verdict;
      case 'gaps': return o.gaps;
      case 'missN': return o.missN;
      case 'atCut': return o.atCut;
      case 'tries': return o.tries;
      case 'cleared': return o.cleared;
      case 'idx': return o.idx;
      case 'level': return o.level;
      case 'fragility': return o.fragility;
      case 'reached': return o.reached;
      case 'cut': return o.cut;
      case 'practiced': return o.practiced;
      case 'uids': return o.uids;
      case 'trees': return o.trees;
      case 'deleted': return o.deleted;
      case 'uid': return o.uid;
      case 'key': return o.key;
      case 'tree': return o.tree;
      case 'records': return o.records;
      case 'meta': return o.meta;
      case 'clearBefore': return o.clearBefore;
      case 'seq': return o.seq;
      case 'phase': return o.phase;
      case 'owner': return o.owner;
      default: return undefined;
    }
  }

  private static text(o: RawBox, key: string, def: string): string {
    const v: Object | undefined = Store.field(o, key);
    return typeof v === 'string' ? v : def;
  }

  private static num(o: RawBox, key: string, def: number, min: number = 0,
    max: number = Number.MAX_SAFE_INTEGER): number {
    const v: Object | undefined = Store.field(o, key);
    return typeof v === 'number' && Number.isFinite(v) && Number.isInteger(v) && v >= min && v <= max ? v : def;
  }

  private static boolOf(o: RawBox, key: string, def: boolean): boolean {
    const v: Object | undefined = Store.field(o, key);
    return typeof v === 'boolean' ? v : def;
  }

  private static array(o: RawBox, key: string): Object[] | null {
    const v: Object | undefined = Store.field(o, key);
    return Array.isArray(v) ? v : null;
  }

  private static numbers(o: RawBox, key: string, max: number): number[] | null {
    const arr: Object[] | null = Store.array(o, key);
    if (arr === null) {
      return null;
    }
    const out: number[] = [];
    for (let i = 0; i < arr.length; i++) {
      const v: Object = arr[i];
      if (typeof v !== 'number' || !Number.isFinite(v) || v < 0 || v > max) {
        return null;
      }
      out.push(v);
    }
    return out;
  }

  private static strings(o: RawBox, key: string): string[] | null {
    const arr: Object[] | null = Store.array(o, key);
    if (arr === null) {
      return null;
    }
    const out: string[] = [];
    for (let i = 0; i < arr.length; i++) {
      if (typeof arr[i] !== 'string') {
        return null;
      }
      out.push(arr[i] as string);
    }
    return out;
  }

  private static parseRecord(value: Object): SessionRecord | null {
    const o: RawBox | null = Store.box(value);
    if (o === null) {
      return null;
    }
    const ts: Object | undefined = Store.field(o, 'ts');
    const asked: Object | undefined = Store.field(o, 'asked');
    const deepest: Object | undefined = Store.field(o, 'deepest');
    if (typeof ts !== 'number' || !Number.isFinite(ts) || ts <= 0 ||
      typeof asked !== 'number' || !Number.isFinite(asked) || asked < 0 ||
      typeof deepest !== 'number' || !Number.isFinite(deepest) || deepest < 0 ||
      typeof Store.field(o, 'cutName') !== 'string') {
      return null;
    }
    const levels: number[] | null = Store.numbers(o, 'levels', 1000);
    const frags: string[] | null = Store.strings(o, 'frags');
    const weakRaw: Object[] | null = Store.array(o, 'weak');
    if (levels === null || frags === null || weakRaw === null) {
      return null;
    }
    const weak: WeakQ[] = [];
    for (let i = 0; i < weakRaw.length; i++) {
      const w: WeakQ | null = Store.parseWeak(weakRaw[i]);
      if (w === null) {
        return null;
      }
      weak.push(w);
    }
    const rec: SessionRecord = {
      ts: ts,
      deepest: deepest,
      cutName: Store.text(o, 'cutName', ''),
      asked: asked,
      levels: levels,
      frags: frags,
      weak: weak
    };
    const tested: Object[] | null = Store.array(o, 'tested');
    if (tested !== null) {
      const a: boolean[] = [];
      for (let i = 0; i < tested.length; i++) {
        if (typeof tested[i] !== 'boolean') {
          return null;
        }
        a.push(tested[i] as boolean);
      }
      rec.tested = a;
    }
    const sLv: number[] | null = Store.numbers(o, 'sLv', 1000);
    if (sLv !== null) {
      rec.sLv = sLv;
    }
    const sFr: string[] | null = Store.strings(o, 'sFr');
    if (sFr !== null) {
      rec.sFr = sFr;
    }
    const audio: Object | undefined = Store.field(o, 'audio');
    if (audio !== undefined && audio !== null) {
      const a: RawBox | null = Store.box(audio);
      if (a === null) {
        return null;
      }
      const file: string = Store.text(a, 'file', '');
      const bytes: number = Store.num(a, 'bytes', -1);
      const segsRaw: Object[] | null = Store.array(a, 'segs');
      if (file.length === 0 || file.indexOf('/') >= 0 || file.indexOf('\\') >= 0 ||
        file.indexOf('..') >= 0 || bytes < 0 || segsRaw === null) {
        return null;
      }
      const segs: AudioSeg[] = [];
      for (let i = 0; i < segsRaw.length; i++) {
        const s: RawBox | null = Store.box(segsRaw[i]);
        if (s === null) {
          return null;
        }
        segs.push({
          node: Store.num(s, 'node', -1, 0, TREE.length - 1),
          q: Store.text(s, 'q', ''),
          t0: Store.num(s, 't0', 0),
          t1: Store.num(s, 't1', 0)
        });
      }
      const ar: AudioRec = { file: file, bytes: bytes, segs: segs };
      rec.audio = ar;
    }
    return rec;
  }

  // 每个节点的机制、落地、验证各一题。题干改写不改变节点 ID 或侧面。
  private static questionId(idx: number, text: string): string {
    if (!Number.isInteger(idx) || idx < 0 || idx >= TREE.length) {
      return '';
    }
    const question = TREE[idx].questions.find((item: Question) => item.q === text);
    return question === undefined ? '' : TREE[idx].id + '.' + question.lv;
  }

  private static questionText(id: string, fallback: string): string {
    if (id.length > 0) {
      for (const node of TREE) {
        for (const question of node.questions) {
          if (node.id + '.' + question.lv === id) {
            return question.q;
          }
        }
      }
    }
    return fallback;
  }

  private static parseWeak(value: Object): WeakQ | null {
    const o: RawBox | null = Store.box(value);
    if (o === null || typeof Store.field(o, 'q') !== 'string' ||
      typeof Store.field(o, 'a') !== 'string') {
      return null;
    }
    const idx: number = Store.num(o, 'nodeIdx', -1, 0, TREE.length - 1);
    if (!Number.isInteger(idx) || idx < 0) {
      return null;
    }
    const original = Store.text(o, 'q', '');
    const id = Store.text(o, 'qid', Store.questionId(idx, original));
    const w: WeakQ = {
      qid: id,
      nodeIdx: idx,
      nodeName: Store.text(o, 'nodeName', TREE[idx].name),
      module: Store.text(o, 'module', TREE[idx].module),
      q: Store.questionText(id, original),
      a: Store.text(o, 'a', ''),
      verdict: Store.text(o, 'verdict', 'fail'),
      gaps: Store.strings(o, 'gaps') || [],
      missN: Store.num(o, 'missN', 0),
      atCut: Store.boolOf(o, 'atCut', false),
      tries: Store.num(o, 'tries', 0),
      cleared: Store.boolOf(o, 'cleared', false),
      ts: Store.num(o, 'ts', 0)
    };
    if (w.q.length === 0 || (w.verdict !== 'fail' && w.verdict !== 'edge')) {
      return null;
    }
    return w;
  }

  private static parseMemo(value: Object): NodeMemo | null {
    const o: RawBox | null = Store.box(value);
    if (o === null) {
      return null;
    }
    const idx: number = Store.num(o, 'idx', -1, 0, TREE.length - 1);
    const asked: number[] | null = Store.numbers(o, 'asked', 10000);
    if (!Number.isInteger(idx) || idx < 0 || asked === null) {
      return null;
    }
    return {
      idx: idx,
      level: Math.min(2, Store.num(o, 'level', 0)),
      fragility: Store.text(o, 'fragility', 'unmeasured'),
      reached: Store.boolOf(o, 'reached', false),
      cut: Store.boolOf(o, 'cut', false),
      practiced: Store.boolOf(o, 'practiced', false),
      asked: asked,
      cleared: Store.num(o, 'cleared', 0),
      ts: Store.num(o, 'ts', 0)
    };
  }

  private static emptyMeta(n: number): HistoryMeta {
    const audio: AudioMeta[] = [];
    return { uids: new Array<string>(n).fill(''), trees: new Array<string>(n).fill(''), audio: audio };
  }

  private static normalizeMeta(value: Object | undefined, indices: number[]): HistoryMeta {
    const out: HistoryMeta = Store.emptyMeta(indices.length);
    const o: RawBox | null = value === undefined ? null : Store.box(value);
    if (o === null) {
      return out;
    }
    const uids: Object[] | null = Store.array(o, 'uids');
    const trees: Object[] | null = Store.array(o, 'trees');
    for (let i = 0; i < indices.length; i++) {
      const pos: number = indices[i];
      if (uids !== null && pos < uids.length) {
        const id: Object = uids[pos];
        if (typeof id === 'string' && Store.validUid(id)) {
          out.uids[i] = id;
        } else if (typeof id === 'number' && Number.isSafeInteger(id) && id > 0) {
          out.uids[i] = String(id);
        }
      }
      if (trees !== null && pos < trees.length && typeof trees[pos] === 'string') {
        out.trees[i] = trees[pos] as string;
      }
    }
    const audioRaw: Object[] | null = Store.array(o, 'audio');
    if (audioRaw !== null) {
      for (let i = 0; i < audioRaw.length; i++) {
        const a: RawBox | null = Store.box(audioRaw[i]);
        if (a !== null) {
          const uid: string = Store.text(a, 'uid', '');
          const key: string = Store.text(a, 'key', '');
          if (uid.length > 0 && key.length > 0) {
            out.audio.push({ uid: uid, key: key });
          }
        }
      }
    }
    return out;
  }

  private static validUid(uid: string): boolean {
    return /^[A-Za-z0-9][A-Za-z0-9._:-]{2,63}$/.test(uid);
  }

  /** 仅作为本地/云命名空间，不代表服务端认证身份。 */
  static userId(): string {
    const old: string = Store.str('cloud_uid', '');
    if (old.length >= 4 && old.length <= 64) {
      return old;
    }
    if (Store.volatileUid.length === 0) {
      Store.volatileUid = util.generateRandomUUID(false);
    }
    Store.put('cloud_uid', Store.volatileUid);
    return Store.str('cloud_uid', Store.volatileUid);
  }

  static uidForTs(ts: number): string {
    const s: HistorySnapshot = Store.snapshot();
    for (let i = 0; i < s.records.length; i++) {
      if (s.records[i].ts === ts) {
        return Store.identity(s.records[i], s.meta.uids[i]);
      }
    }
    return String(ts);
  }

  static recordUid(rec: SessionRecord): string {
    return Store.uidForTs(rec.ts);
  }

  /** 仅在配置了云端时保留待同步的删除请求。 */
  private static cloudConfigured: () => boolean = () => false;

  static setHistoryHooks(onDelete: (uid: string) => void, onClear: () => void, configured: () => boolean): void {
    Store.cloudConfigured = configured;
    Store.deleteHook = onDelete;
    Store.clearHook = onClear;
  }

  static treeVersion(rec: SessionRecord): string {
    const s: HistorySnapshot = Store.snapshot();
    for (let i = 0; i < s.records.length; i++) {
      if (s.records[i].ts === rec.ts) {
        return s.meta.trees[i].length > 0 ? s.meta.trees[i] : Store.TREE_VERSION;
      }
    }
    return Store.TREE_VERSION;
  }

  private static identity(rec: SessionRecord, uid: string): string {
    if (uid.length > 0) {
      return uid;
    }
    // 老后端以 ts 作为 client_uid，先沿用以免一条记录变两条。
    return String(rec.ts);
  }

  private static parseSnapshot(value: Object): HistorySnapshot {
    const o: RawBox | null = Store.box(value);
    const records: SessionRecord[] = [];
    if (o === null) {
      return { version: 1, records: records, meta: Store.emptyMeta(0), deleted: [], clearBefore: 0 };
    }
    const indices: number[] = [];
    const arr: Object[] | null = Store.array(o, 'records');
    if (arr !== null) {
      for (let i = 0; i < arr.length; i++) {
        const rec: SessionRecord | null = Store.parseRecord(arr[i]);
        if (rec !== null) {
          indices.push(i);
          records.push(rec);
        }
      }
    }
    const deleted: DeleteMark[] = [];
    const del: Object[] | null = Store.array(o, 'deleted');
    if (del !== null) {
      for (let i = 0; i < del.length; i++) {
        const d: RawBox | null = Store.box(del[i]);
        if (d === null) {
          continue;
        }
        const uid: string = Store.text(d, 'uid', '');
        const ts: number = Store.num(d, 'ts', 0);
        if (uid.length > 0 && ts > 0) {
          deleted.push({ uid: uid, ts: ts });
        }
      }
    }
    return {
      version: 1,
      records: records,
      meta: Store.normalizeMeta(Store.field(o, 'meta'), indices),
      deleted: deleted,
      clearBefore: Store.num(o, 'clearBefore', 0)
    };
  }

  private static snapshot(): HistorySnapshot {
    const raw: string = Store.str('history_snapshot', '');
    if (raw.length > 0) {
      try {
        return Store.parseSnapshot(JSON.parse(raw) as Object);
      } catch (e) {
        // 新快照损坏时继续尝试旧 history，避免一次写坏丢掉全部可读记录。
      }
    }
    const records: SessionRecord[] = Store.legacyHistory();
    return { version: 1, records: records, meta: Store.emptyMeta(records.length), deleted: [], clearBefore: 0 };
  }

  private static legacyHistory(): SessionRecord[] {
    const raw: string = Store.str('history', '');
    if (raw.length === 0) {
      return [];
    }
    try {
      const value: Object = JSON.parse(raw) as Object;
      if (!Array.isArray(value)) {
        return [];
      }
      const out: SessionRecord[] = [];
      for (let i = 0; i < value.length; i++) {
        const rec: SessionRecord | null = Store.parseRecord(value[i]);
        if (rec !== null) {
          out.push(rec);
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  private static persistSnapshot(s: HistorySnapshot): boolean {
    // 记录和元数据必须按同一个下标排序。
    for (let i = 1; i < s.records.length; i++) {
      const rec: SessionRecord = s.records[i];
      const uid: string = s.meta.uids[i];
      const tree: string = s.meta.trees[i];
      let j: number = i - 1;
      while (j >= 0 && s.records[j].ts < rec.ts) {
        s.records[j + 1] = s.records[j];
        s.meta.uids[j + 1] = s.meta.uids[j];
        s.meta.trees[j + 1] = s.meta.trees[j];
        j -= 1;
      }
      s.records[j + 1] = rec;
      s.meta.uids[j + 1] = uid;
      s.meta.trees[j + 1] = tree;
    }
    const records: SessionRecord[] = [];
    const meta: HistoryMeta = Store.emptyMeta(0);
    for (let i = 0; i < s.records.length; i++) {
      const rec: SessionRecord | null = Store.parseRecord(s.records[i]);
      if (rec === null || Store.isDeleted(s, rec.ts, '')) {
        continue;
      }
      let duplicate: boolean = false;
      for (let j = 0; j < records.length; j++) {
        if (records[j].ts === rec.ts || Store.identity(records[j], meta.uids[j]) === Store.identity(rec, s.meta.uids[i])) {
          duplicate = true;
          break;
        }
      }
      if (!duplicate) {
        records.push(rec);
        meta.uids.push(s.meta.uids[i]);
        meta.trees.push(s.meta.trees[i].length > 0 ? s.meta.trees[i] : Store.TREE_VERSION);
      }
    }
    s.records = records.slice(0, 20);
    const keepMeta: HistoryMeta = Store.emptyMeta(s.records.length);
    for (let i = 0; i < s.records.length; i++) {
      keepMeta.uids[i] = Store.identity(s.records[i], meta.uids[i]);
      keepMeta.trees[i] = meta.trees[i];
    }
    keepMeta.audio = s.meta.audio.filter((item: AudioMeta) => keepMeta.uids.indexOf(item.uid) >= 0);
    s.meta = keepMeta;
    const prefs = Store.p;
    if (prefs === null) {
      return false;
    }
    const previous = Store.str('history_snapshot', '');
    const legacy = Store.str('history', '');
    try {
      prefs.putSync('history_snapshot', JSON.stringify(s));
      if (legacy.length > 0) {
        prefs.putSync('history', '');
      }
      prefs.flushSync();
      return true;
    } catch (e) {
      // flush 失败时恢复缓存，防止后续无关设置把失败的改动刷入磁盘。
      try {
        prefs.putSync('history_snapshot', previous);
        prefs.putSync('history', legacy);
      } catch (restoreError) {
        console.error('历史缓存恢复失败');
      }
      return false;
    }
  }

  static history(): SessionRecord[] {
    return Store.snapshot().records;
  }

  /** 远端列表必须先经此入口校验、按题库版本过滤并套用墓碑。 */
  static normalizeRemote(items: SessionRecord[], uids: string[], trees: string[],
    audioKeys: string[] = []): SessionRecord[] {
    const next: HistorySnapshot = Store.remoteSnapshot(items, uids, trees, audioKeys);
    return next.records;
  }

  /** 完整远端快照：UID 必须随记录一起进入合并，不能稍后再用 ts 反查。 */
  static remoteSnapshot(items: SessionRecord[], uids: string[], trees: string[],
    audioKeys: string[] = []): HistorySnapshot {
    const base: HistorySnapshot = Store.snapshot();
    const next: HistorySnapshot = {
      version: 1, records: [], meta: Store.emptyMeta(0),
      deleted: base.deleted.slice(), clearBefore: base.clearBefore
    };
    next.meta.audio = base.meta.audio;
    for (let i = 0; i < items.length; i++) {
      if (i < trees.length && trees[i] !== Store.TREE_VERSION) {
        continue;
      }
      const rec: SessionRecord | null = Store.parseRecord(items[i]);
      const uid: string = i < uids.length ? uids[i] : '';
      if (rec === null || !Store.validUid(uid) ||
        Store.isDeleted(next, rec.ts, uid)) {
        continue;
      }
      next.records.push(rec);
      next.meta.uids.push(uid);
      next.meta.trees.push(i < trees.length ? trees[i] : Store.TREE_VERSION);
      if (i < audioKeys.length && audioKeys[i].length === 0) {
        next.meta.audio = next.meta.audio.filter((entry: AudioMeta) => entry.uid !== uid);
      }
      if (i < audioKeys.length && audioKeys[i].length > 0) {
        const key: string = audioKeys[i];
        let found: boolean = false;
        for (let j = 0; j < next.meta.audio.length; j++) {
          if (next.meta.audio[j].uid === uid) {
            next.meta.audio[j].key = key;
            found = true;
          }
        }
        if (!found) {
          next.meta.audio.push({ uid: uid, key: key });
        }
      }
    }
    // 合并前由 mergeRemote 校验同步代次。
    return next;
  }

  /** 同步成功时一次性保存远端身份与记录；调用方已限制在有效同步代次内。 */
  static commitRemote(snapshot: HistorySnapshot, generation: SyncGeneration): boolean {
    if (!Store.generationCurrent(generation)) {
      return false;
    }
    return Store.persistSnapshot(snapshot);
  }

  /** 在同步代次内合并远端身份和本地已有记录，不再靠 ts 猜测远端 UID。 */
  static mergeRemote(remote: HistorySnapshot, generation: SyncGeneration): SessionRecord[] {
    const local: HistorySnapshot = Store.snapshot();
    if (!Store.generationCurrent(generation)) {
      return local.records;
    }
    const items: IdentifiedRecord[] = [];
    for (let i = 0; i < remote.records.length; i++) {
      const rec: SessionRecord = remote.records[i];
      if (!Store.isDeleted(local, rec.ts, String(remote.meta.uids[i]))) {
        items.push({ rec: rec, uid: remote.meta.uids[i], tree: remote.meta.trees[i] });
      }
    }
    for (let i = 0; i < local.records.length; i++) {
      const rec: SessionRecord = local.records[i];
      const uid: string = local.meta.uids[i];
      let duplicate: boolean = false;
      for (let j = 0; j < items.length; j++) {
        if (items[j].rec.ts === rec.ts || (uid.length > 0 && items[j].uid === uid)) {
          duplicate = true;
          break;
        }
      }
      if (!duplicate && !Store.isDeleted(local, rec.ts, String(uid))) {
        items.push({ rec: rec, uid: uid, tree: local.meta.trees[i] });
      }
    }
    // 排序时 UID/tree 必须跟着 record 一起移动。
    for (let i = 1; i < items.length; i++) {
      const item: IdentifiedRecord = items[i];
      let j: number = i - 1;
      while (j >= 0 && items[j].rec.ts < item.rec.ts) {
        items[j + 1] = items[j];
        j -= 1;
      }
      items[j + 1] = item;
    }
    const records: SessionRecord[] = [];
    const meta: HistoryMeta = Store.emptyMeta(0);
    meta.audio = remote.meta.audio;
    for (let i = 0; i < items.length && i < 20; i++) {
      records.push(items[i].rec);
      meta.uids.push(items[i].uid);
      meta.trees.push(items[i].tree.length > 0 ? items[i].tree : Store.TREE_VERSION);
    }
    const next: HistorySnapshot = { version: 1, records: records, meta: meta,
      deleted: local.deleted, clearBefore: local.clearBefore };
    if (!Store.persistSnapshot(next)) {
      throw new Error('本机存档写入失败');
    }
    Store.restoreMemos(next.records);
    for (let i = records.length - 1; i >= 0; i--) {
      const rec = records[i];
      if (!local.records.some((old: SessionRecord) => old.ts === rec.ts)) {
        Store.upsertWeak(rec.weak, rec.ts);
      }
    }
    return next.records;
  }

  private static isDeleted(s: HistorySnapshot, ts: number, uid: string): boolean {
    if (s.clearBefore > 0 && ts <= s.clearBefore) {
      return true;
    }
    for (let i = 0; i < s.deleted.length; i++) {
      if (s.deleted[i].ts === ts || (uid.length > 0 && s.deleted[i].uid === uid)) {
        return true;
      }
    }
    return false;
  }

  static save(rec: SessionRecord): boolean {
    const valid: SessionRecord | null = Store.parseRecord(rec);
    if (valid === null) {
      return false;
    }
    const s: HistorySnapshot = Store.snapshot();
    const records: SessionRecord[] = [valid];
    const meta: HistoryMeta = Store.emptyMeta(1);
    meta.uids[0] = util.generateRandomUUID(false);
    meta.trees[0] = Store.TREE_VERSION;
    for (let i = 0; i < s.records.length; i++) {
      if (s.records[i].ts !== valid.ts) {
        records.push(s.records[i]);
        meta.uids.push(s.meta.uids[i]);
        meta.trees.push(s.meta.trees[i]);
      }
    }
    meta.audio = s.meta.audio;
    const next: HistorySnapshot = { version: 1, records: records, meta: meta,
      deleted: s.deleted, clearBefore: s.clearBefore };
    if (Store.isDeleted(s, valid.ts, '') || !Store.persistSnapshot(next)) {
      return false;
    }
    Store.upsertWeak(valid.weak, valid.ts);
    return true;
  }

  static removeHistory(ts: number, notifyCloud: boolean = true): boolean {
    const s: HistorySnapshot = Store.snapshot();
    const uid: string = Store.uidForTs(ts);
    const records: SessionRecord[] = [];
    const meta: HistoryMeta = Store.emptyMeta(0);
    meta.audio = s.meta.audio;
    for (let i = 0; i < s.records.length; i++) {
      if (s.records[i].ts !== ts) {
        records.push(s.records[i]);
        meta.uids.push(s.meta.uids[i]);
        meta.trees.push(s.meta.trees[i]);
      }
    }
    if (records.length === s.records.length) {
      return true;
    }
    if (notifyCloud && Store.cloudConfigured() && !Store.isDeleted(s, ts, uid)) {
      s.deleted.push({ uid: uid, ts: ts });
    }
    const next: HistorySnapshot = { version: 1, records: records, meta: meta,
      deleted: s.deleted, clearBefore: s.clearBefore };
    if (!Store.persistSnapshot(next)) {
      return false;
    }
    Store.rebuildAfterDelete(s.records, records, ts);
    if (notifyCloud && Store.deleteHook !== null) {
      Store.deleteHook(uid);
    }
    return true;
  }

  // 历史按时间降序排列，每格只采用最近一次实测。保留窗口外未受本次删除影响的状态。
  private static restoreMemos(records: SessionRecord[], removed?: SessionRecord, plan?: number[]): void {
    if (records.length === 0) {
      Store.clearMemos();
      return;
    }
    const memos = Store.memos();
    for (let i = 0; i < TREE.length; i++) {
      const last = records.find((r: SessionRecord) => r.tested === undefined || r.tested[i]);
      let m = memos.find((item: NodeMemo) => item.idx === i);
      if (m === undefined) {
        m = { idx: i, level: 0, fragility: 'unmeasured', reached: false, cut: false,
          practiced: false, cleared: 0, asked: [], ts: 0 };
        memos.push(m);
      }
      if (last !== undefined) {
        if (plan && plan[i] !== undefined && m.asked.indexOf(plan[i]) < 0) {
          m.asked.push(plan[i]);
        }
        m.reached = true;
        m.level = (last.sLv ?? last.levels)[i] ?? 0;
        m.fragility = (last.sFr ?? last.frags)[i] ?? 'unmeasured';
        m.ts = last.ts;
      } else if (removed !== undefined && (removed.tested === undefined || removed.tested[i])) {
        m.reached = false;
        m.level = 0;
        m.fragility = 'unmeasured';
      }
      m.cut = records[0].cutName === TREE[i].name;
    }
    Store.put('memo', JSON.stringify(memos));
  }

  private static rebuildAfterDelete(before: SessionRecord[], left: SessionRecord[], ts: number): void {
    const removed = before.find((r: SessionRecord) => r.ts === ts);
    if (removed === undefined) {
      return;
    }
    Store.restoreMemos(left, removed);
    const bank = Store.weakBank();
    for (const w of removed.weak) {
      const idx = bank.findIndex((entry: WeakQ) => entry.q === w.q);
      if (idx < 0 || (bank[idx].ts !== ts && bank[idx].a !== w.a)) {
        continue;
      }
      const tries = bank[idx].tries;
      bank.splice(idx, 1);
      for (const r of left) {
        const old = r.weak.find((item: WeakQ) => item.q === w.q);
        if (old !== undefined) {
          old.ts = r.ts;
          old.tries = tries;
          bank.push(old);
          break;
        }
      }
    }
    Store.putBank(bank);
    Session.states = [];
    Session.review = null;
    Session.replay = null;
    Session.cutIdx = -1;
    Store.put('probe_done', left.length > 0);
  }

  static clearHistory(): boolean {
    const cloud = Store.cloudConfigured();
    const next: HistorySnapshot = { version: 1, records: [], meta: Store.emptyMeta(0),
      deleted: [], clearBefore: cloud ? Date.now() : 0 };
    if (!Store.persistSnapshot(next)) {
      return false;
    }
    Store.clearWeakBank();
    Store.put('weak_cleared', '');
    Store.clearMemos();
    Store.put('probe_done', false);
    Session.startInterview();
    if (cloud && Store.clearHook !== null) {
      Store.clearHook();
    }
    return true;
  }

  static syncGeneration(): number {
    return Store.readGeneration().seq;
  }

  static deletedMarks(): DeleteMark[] {
    return Store.snapshot().deleted.slice();
  }

  static clearSince(): number {
    return Store.snapshot().clearBefore;
  }

  static audioKey(uid: string): string {
    const a: AudioMeta[] = Store.snapshot().meta.audio;
    for (let i = 0; i < a.length; i++) {
      if (a[i].uid === uid) {
        return a[i].key;
      }
    }
    return '';
  }

  static noteAudio(ts: number, key: string): void {
    if (key.length === 0) {
      return;
    }
    const s: HistorySnapshot = Store.snapshot();
    const uid: string = Store.uidForTs(ts);
    let found: boolean = false;
    for (let i = 0; i < s.meta.audio.length; i++) {
      if (s.meta.audio[i].uid === uid) {
        s.meta.audio[i].key = key;
        found = true;
      }
    }
    if (!found) {
      s.meta.audio.push({ uid: uid, key: key });
    }
    Store.persistSnapshot(s);
  }

  private static readGeneration(): SyncGeneration {
    try {
      const o: RawBox | null = Store.box(JSON.parse(Store.str('sync_generation', '{}')) as Object);
      if (o !== null) {
        const phase: string = Store.text(o, 'phase', 'idle');
        return { seq: Store.num(o, 'seq', 0), phase: phase as SyncPhase,
          owner: Store.text(o, 'owner', '') };
      }
    } catch (e) {
      // 损坏的代次从 0 重建，不阻断本地历史。
    }
    return { seq: 0, phase: 'idle', owner: '' };
  }

  static beginSync(phase: SyncPhase): SyncGeneration {
    const old: SyncGeneration = Store.readGeneration();
    const next: SyncGeneration = { seq: old.seq + 1, phase: phase, owner: Store.userId() };
    Store.put('sync_generation', JSON.stringify(next));
    return next;
  }

  static generationCurrent(g: SyncGeneration): boolean {
    const now: SyncGeneration = Store.readGeneration();
    return now.seq === g.seq && now.owner === g.owner;
  }

  static finishSync(g: SyncGeneration): void {
    if (Store.generationCurrent(g)) {
      Store.put('sync_generation', JSON.stringify({ seq: g.seq, phase: 'idle', owner: g.owner }));
    }
  }

  static finishDelete(g: SyncGeneration, uid: string): boolean {
    if (!Store.generationCurrent(g)) {
      return false;
    }
    const s = Store.snapshot();
    s.deleted = s.deleted.filter((mark: DeleteMark) => mark.uid !== uid);
    return Store.persistSnapshot(s);
  }

  static finishClear(g: SyncGeneration): boolean {
    if (!Store.generationCurrent(g)) {
      return false;
    }
    const s: HistorySnapshot = Store.snapshot();
    const deleted: DeleteMark[] = [];
    for (let i = 0; i < s.deleted.length; i++) {
      if (s.deleted[i].ts > s.clearBefore) {
        deleted.push(s.deleted[i]);
      }
    }
    const next: HistorySnapshot = { version: 1, records: s.records, meta: s.meta,
      deleted: deleted, clearBefore: 0 };
    return Store.persistSnapshot(next);
  }

  /** 一次写回内存快照，供页面在 Cloud.sync 后保持旧接口。 */
  static replaceSynced(records: SessionRecord[], generation: SyncGeneration): boolean {
    if (!Store.generationCurrent(generation)) {
      return false;
    }
    const s: HistorySnapshot = Store.snapshot();
    const merged: SessionRecord[] = records.concat(s.records);
    const kept: SessionRecord[] = [];
    for (let i = 0; i < merged.length; i++) {
      if (Store.isDeleted(s, merged[i].ts, '')) {
        continue;
      }
      let dup: boolean = false;
      for (let j = 0; j < kept.length; j++) {
        if (kept[j].ts === merged[i].ts) {
          dup = true;
        }
      }
      if (!dup) {
        kept.push(merged[i]);
      }
    }
    const meta: HistoryMeta = Store.emptyMeta(kept.length);
    meta.audio = s.meta.audio;
    for (let i = 0; i < kept.length; i++) {
      meta.trees[i] = Store.treeVersion(kept[i]);
      const uid: string = Store.uidForTs(kept[i].ts);
      meta.uids[i] = uid;
    }
    const next: HistorySnapshot = { version: 1, records: kept, meta: meta,
      deleted: s.deleted, clearBefore: s.clearBefore };
    return Store.persistSnapshot(next);
  }

  // ==================== 弱题 ====================

  static weakList(): WeakQ[] {
    // 只在保存新场次时入库，旧 Session 和复盘不能重新写回已删回答。
    return Store.weakBank();
  }

  static weakBank(clearedItems?: WeakTombstone[]): WeakQ[] {
    const s: string = Store.str('weakbank', '');
    if (s === '') {
      return [];
    }
    try {
      const raw: Object[] = JSON.parse(s) as Object[];
      const arr: WeakQ[] = [];
      const cleared = new Set<string>();
      for (const t of clearedItems ?? Store.clearedTombs()) {
        if (t.tree === Store.TREE_VERSION) {
          cleared.add(t.q);
        }
      }
      if (!Array.isArray(raw)) {
        return [];
      }
      for (let i = 0; i < raw.length; i++) {
        const w: WeakQ | null = Store.parseWeak(raw[i]);
        if (w !== null && !cleared.has(w.q) && Store.questionId(w.nodeIdx, w.q).length > 0) {
          arr.push(w);
        }
      }
      return arr;
    } catch (e) {
      return [];
    }
  }

  private static putBank(list: WeakQ[]): void {
    Store.put('weakbank', JSON.stringify(list));
  }

  private static clearedTombs(): WeakTombstone[] {
    try {
      const raw: Object[] = JSON.parse(Store.str('weak_cleared', '[]')) as Object[];
      const out: WeakTombstone[] = [];
      if (!Array.isArray(raw)) {
        return out;
      }
      for (let i = 0; i < raw.length; i++) {
        const o: RawBox | null = Store.box(raw[i]);
        if (o !== null) {
          const qid = Store.text(o, 'qid', '');
          const q = Store.questionText(qid, Store.text(o, 'q', ''));
          if (q.length > 0) {
            out.push({ qid: qid, tree: Store.text(o, 'tree', Store.TREE_VERSION), q: q, ts: Store.num(o, 'ts', 0) });
          }
        }
      }
      return out;
    } catch (e) {
      return [];
    }
  }

  private static wasCleared(q: string): boolean {
    const all: WeakTombstone[] = Store.clearedTombs();
    for (let i = 0; i < all.length; i++) {
      if (all[i].tree === Store.TREE_VERSION && all[i].q === q) {
        return true;
      }
    }
    return false;
  }

  private static upsertWeak(items: WeakQ[], ts: number): void {
    if (items.length === 0) {
      return;
    }
    const bank: WeakQ[] = Store.weakBank();
    const tombs = Store.clearedTombs();
    const keep = tombs.filter((t: WeakTombstone) => t.tree !== Store.TREE_VERSION || t.ts >= ts ||
      !items.some((item: WeakQ) => item.q === t.q));
    if (keep.length !== tombs.length) {
      Store.put('weak_cleared', JSON.stringify(keep));
      const memos = Store.memos();
      for (const m of memos) {
        m.cleared = keep.filter((t: WeakTombstone) => t.tree === Store.TREE_VERSION &&
          TREE[m.idx].questions.some((item: Question) => item.q === t.q)).length;
        m.practiced = m.cleared > 0;
      }
      Store.put('memo', JSON.stringify(memos));
    }
    for (let i = 0; i < items.length; i++) {
      const it: WeakQ = items[i];
      if (keep.some((t: WeakTombstone) => t.tree === Store.TREE_VERSION && t.q === it.q)) {
        continue;
      }
      let hit: number = -1;
      for (let j = 0; j < bank.length; j++) {
        if (bank[j].q === it.q) {
          hit = j;
          break;
        }
      }
      let tries: number = 0;
      if (hit >= 0) {
        if ((bank[hit].ts ?? 0) > ts) {
          continue;
        }
        const oldTries: number | undefined = bank[hit].tries;
        if (oldTries !== undefined) {
          tries = oldTries;
        }
      }
      const rec: WeakQ = {
        nodeIdx: it.nodeIdx, nodeName: it.nodeName, module: it.module,
        qid: it.qid, q: it.q, a: it.a, verdict: it.verdict,
        gaps: it.gaps === undefined ? [] : it.gaps,
        missN: it.missN === undefined ? 0 : it.missN,
        atCut: it.atCut === true, tries: tries, cleared: false, ts: ts
      };
      if (hit >= 0) {
        bank[hit] = rec;
      } else {
        bank.push(rec);
      }
    }
    Store.putBank(bank);
  }

  static markTried(q: string): void {
    const bank: WeakQ[] = Store.weakBank();
    for (let i = 0; i < bank.length; i++) {
      if (bank[i].q !== q) {
        continue;
      }
      const rec: WeakQ = {
        nodeIdx: bank[i].nodeIdx, nodeName: bank[i].nodeName, module: bank[i].module,
        qid: bank[i].qid, q: bank[i].q, a: bank[i].a, verdict: bank[i].verdict,
        gaps: bank[i].gaps === undefined ? [] : bank[i].gaps,
        missN: bank[i].missN === undefined ? 0 : bank[i].missN,
        atCut: bank[i].atCut === true, tries: (bank[i].tries || 0) + 1,
        ts: bank[i].ts === undefined ? Date.now() : bank[i].ts
      };
      bank[i] = rec;
      Store.putBank(bank);
      return;
    }
  }

  // 0 未产生薄弱项，1 待练，2 已练清。旧题干只保留原记录，不猜测维度。
  static leafStates(): number[][] {
    const done = new Set<string>();
    const pending = new Set<string>();
    const clearedItems = Store.clearedTombs();
    for (const t of clearedItems) {
      if (t.tree === Store.TREE_VERSION) {
        done.add(t.q);
      }
    }
    for (const w of Store.weakBank(clearedItems)) {
      pending.add(w.q);
    }
    const result: number[][] = [];
    for (const node of TREE) {
      const row: number[] = [];
      for (const item of node.questions) {
        row.push(done.has(item.q) ? 2 : (pending.has(item.q) ? 1 : 0));
      }
      result.push(row);
    }
    return result;
  }

  static markCleared(q: string, nodeIdx: number): void {
    if (Store.wasCleared(q)) {
      return;
    }
    const tombs: WeakTombstone[] = Store.clearedTombs();
    tombs.push({ tree: Store.TREE_VERSION, qid: Store.questionId(nodeIdx, q), q: q, ts: Date.now() });
    Store.put('weak_cleared', JSON.stringify(tombs));
    const keep: WeakQ[] = [];
    const bank: WeakQ[] = Store.weakBank();
    for (let i = 0; i < bank.length; i++) {
      if (bank[i].q !== q) {
        keep.push(bank[i]);
      }
    }
    Store.putBank(keep);

    const old: NodeMemo | null = Store.memoOf(nodeIdx);
    if (old !== null) {
      old.practiced = true;
      old.cleared = (old.cleared || 0) + 1;
      Store.putMemo(old);
    }

    if (nodeIdx >= 0 && nodeIdx < Session.states.length) {
      const st: NodeState = Session.states[nodeIdx];
      st.practiced = true;
      st.cleared = (st.cleared === undefined ? 0 : st.cleared) + 1;
      st.pending = Store.pendingOf(nodeIdx);
    }
  }

  static clearWeakBank(): void {
    Store.put('weakbank', '');
  }

  static pendingCounts(): number[] {
    const counts = new Array<number>(TREE.length).fill(0);
    for (const w of Store.weakBank()) {
      counts[w.nodeIdx] += 1;
    }
    return counts;
  }

  static pendingOf(idx: number): number {
    const bank: WeakQ[] = Store.weakBank();
    let n: number = 0;
    for (let i = 0; i < bank.length; i++) {
      if (bank[i].nodeIdx === idx) {
        n += 1;
      }
    }
    return n;
  }

  // ==================== 跨次累积的掌握度 ====================

  static memos(): NodeMemo[] {
    const s: string = Store.str('memo', '');
    if (s === '') {
      return [];
    }
    try {
      const raw: Object[] = JSON.parse(s) as Object[];
      const arr: NodeMemo[] = [];
      if (!Array.isArray(raw)) {
        return [];
      }
      for (let i = 0; i < raw.length; i++) {
        const m: NodeMemo | null = Store.parseMemo(raw[i]);
        if (m !== null) {
          arr.push(m);
        }
      }
      return arr;
    } catch (e) {
      return [];
    }
  }

  static memoOf(idx: number): NodeMemo | null {
    const all: NodeMemo[] = Store.memos();
    for (let i = 0; i < all.length; i++) {
      if (all[i].idx === idx) {
        return all[i];
      }
    }
    return null;
  }

  static putMemo(m: NodeMemo): void {
    const valid: NodeMemo | null = Store.parseMemo(m);
    if (valid === null) {
      return;
    }
    const all: NodeMemo[] = Store.memos();
    let found: boolean = false;
    for (let i = 0; i < all.length; i++) {
      if (all[i].idx === valid.idx) {
        all[i] = valid;
        found = true;
        break;
      }
    }
    if (!found) {
      all.push(valid);
    }
    Store.put('memo', JSON.stringify(all));
  }

  static replaceMemos(rec: SessionRecord, plan?: number[]): void {
    Store.restoreMemos([rec], undefined, plan);
  }

  static clearMemos(): void {
    Store.put('memo', '');
  }
}

/** 测量过程与页面之间传数据。 */
interface PracticeTarget {
  idx: number;
  question: string;
  gaps: string[];
}

export class Session {
  static states: NodeState[] = [];
  static asked: number = 0;
  static deepest: number = 0;
  static cutIdx: number = -1;
  static target: PracticeTarget = { idx: 0, question: '', gaps: [] };

  static startInterview(): void {
    Session.states = [];
    Session.cutIdx = -1;
    Session.review = null;
    Session.replay = null;
    Session.target = { idx: 0, question: '', gaps: [] };
  }

  static choosePractice(idx: number, question: string = '', gaps?: string[]): void {
    const node = Math.max(0, Math.min(TREE.length - 1, idx));
    const item = Store.weakBank().find((w: WeakQ) => w.nodeIdx === node && (!question || question === w.q));
    const hints = (gaps ?? item?.gaps ?? []).map((g: string) => g.split('/')[0]).slice(0, 3);
    Session.target = { idx: node, question: question || item?.q || TREE[node].questions[0].q,
      gaps: hints };
  }
  static review: SessionRecord | null = null;
  static replay: SessionRecord | null = null;

  static put(states: NodeState[], asked: number, deepest: number, cutIdx: number): void {
    Session.states = states;
    Session.asked = asked;
    Session.deepest = deepest;
    Session.cutIdx = cutIdx;
  }
}
