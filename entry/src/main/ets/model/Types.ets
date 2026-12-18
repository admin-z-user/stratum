/**
 * 能力边界测量 · 数据模型
 * 这里只放结构，不放内容。内容在 TreeData.ets。
 */

/** 一道追问。keys 是「这一问的关键点」，命中靠关键词；trap 是逃避话术。 */
export interface Question {
  q: string;
  keys: string[];
  hints: string[];
  trap: string[];
  /**
   * 这一问考的是哪个侧面：2 = 机制、3 = 落地、4 = 验证。
   * 三面地位等价 —— 任何一面答透，这一格就站住，数值只当标签，不参与层级计算。
   */
  lv: number;
  /**
   * 必答组（keys 下标，从 1 开始）：每一组都要讲透，缺一组不过。
   * 题面点名要答两件事的（比如「凭什么敢放开 + 真删错了怎么收场」），这两组都写在这里。
   */
  must?: number[];
  /**
   * 择一组：讲透其中任意一组就算过。
   * 手段不唯一的地方用它（点哪个缓存、按什么隔离都行）—— 否则题面承诺一件、判准要四件。
   * 和 must 叠用表示「必答这些 + 另外至少讲透一个」。
   */
  anyOf?: number[];
  /**
   * 标准答案。题库里每题都配一段：只讲机制，不评价人。
   * 用于结果页对照和练习页离线参考。
   */
  ref?: string;
}

/** 技能树上的一个节点。位置由 Geo 按模块下标算，数据里不存坐标。 */
export interface TreeNode {
  id: string;
  module: string;
  name: string;
  questions: Question[];
}

/** 一次问答留下的证据。 */
export interface EvidenceRec {
  source?: string;
  q: string;
  a: string;
  /** pass / edge / fail / na（追问没判成） */
  verdict: string;
  /** 判定时从他回答里摘出来的那句原话 —— 判它是因为这句 */
  quote: string;
  /** 毫秒 */
  used: number;
  /**
   * 开口间隔：题干出来到他第一次出声，多少毫秒。
   * 全程收音才测得出来；-1 表示这一问他一直没开口（或者用打字答的）。
   * 它不进层级判定，只进证据——犹豫本身不是错，但和「没说清」叠在一起就有话说。
   */
  hesit?: number;
  /**
   * 这条证据是不是模型临场追问。
   * 面试现在不追问了，新记录一律 false；字段留着是为了读老存档时仍能把追问那几条标出来。
   */
  follow: boolean;
  /**
   * 说到一半停住过几次（只认语音作答）。
   * 口径：开口之后，声音断掉 3 秒以上又重新出声，记一次。
   * -1 = 打字作答或这一问没开麦，不适用；0 = 一口气说完。
   */
  stalls?: number;
  /** 逐点覆盖：这一答在哪些要点上满了、哪些漏了。练习就照着这个坐标找人 */
  points?: PointHit[];
}

/** 一个节点的测量状态。observed 只由行为证据推进，不来自自我陈述。 */
export interface NodeState {
  id: string;
  /** 实测站到第几层：0 未站住 / 1 站住 / 2 到顶（Store 里钳位到 2） */
  level: number;
  /** solid / fragile / unmeasured */
  fragility: string;
  reached: boolean;
  /** 是否已经断在这儿 */
  cut: boolean;
  practiced: boolean;
  /** 练习里三题过了几题 */
  practicePass: number;
  /** 这一格练清过几句。树上按这个数长绿叶 —— 练清一句长一片 */
  cleared?: number;
  /** 这一格还有几句没练清。树上按这个数长黄叶 —— 欠账看得见 */
  pending?: number;
  evidence: EvidenceRec[];
}

/** 一个要点上的判定。题库把每问拆成 2~3 个要点，逐点判，不整段判 */
export interface PointHit {
  /** 第几个要点，从 1 开始 */
  i: number;
  /** 2 说清了 / 1 提到但没讲清 / 0 没碰到 */
  hit: number;
  /** 支撑这一点判定的原话 */
  quote: string;
  /** 这一点的名字（同义组展开后的样子），练习照着它找题 */
  l?: string;
}

/** 引擎给的判定结果 */
export interface ScoreResult {
  source?: string;
  /** 0 fail / 1 edge / 2 pass */
  verdict: number;
  /** 讲透了的要点组数（不是「碰到了几组」），用来区分「差一点」和「差很远」 */
  hits: number;
  /** 判这一答时引用的原话片段。空串表示没找到实质内容 */
  quote: string;
  /** 逐点覆盖情况，用来算出吻合度，也用来指出漏在哪一点 */
  points?: PointHit[];
}

/** 逐点判定合成本题结论的中间结果。sum 是唯一判定入口，两种判分器都走它 */
export interface Composed {
  /** 0 fail / 1 edge / 2 pass */
  verdict: number;
  /** 缺了哪几组（调试用，不上屏） */
  miss: string[];
  /** 讲透了的组数 */
  solid: number;
}

/** 一个节点跨多次面试累积下来的掌握度。树就是靠这张表长起来的。 */
export interface NodeMemo {
  idx: number;
  level: number;
  fragility: string;
  reached: boolean;
  cut: boolean;
  practiced: boolean;
  /** 这个节点已经问过哪几道题（下标），下次抽题优先避开 */
  asked: number[];
  /** 这一格练清过几句，跨次累积；树就按这个数长叶子 */
  cleared?: number;
  ts: number;
}

/** 一句没答好的题。面试时存下来，练习时点哪句练哪句。 */
export interface WeakQ {
  /** 节点 ID 和题目侧面组成稳定标识，旧记录按原题干匹配。 */
  qid?: string;
  /** 它属于哪个节点（TREE 下标） */
  nodeIdx: number;
  nodeName: string;
  module: string;
  q: string;
  a: string;
  /** fail / edge */
  verdict: string;
  /** 漏掉或只说了一半的要点标签，练习就照着这几条问 */
  gaps?: string[];
  /** 漏了几点，用来排练习顺序：漏得多的先练 */
  missN?: number;
  /** 这一句所在的节点是不是这次面试的断口 */
  atCut?: boolean;
  /** 练过几次。长期弱题表里才有，用来区分「一次没练」和「练了三轮」 */
  tries?: number;
  /** 练到过说清没有。练清了排到后面，不打勾就是还没练透 */
  cleared?: boolean;
  /** 最后一次被问到的时间（毫秒） */
  ts?: number;
}

/** 一题在整场录音里的位置。偏移按「已经写进文件的音频字节」算，16k/16bit 单声道 = 32000 B/s */
export interface AudioSeg {
  /** 这一题挂在树的哪一格 */
  node: number;
  /** 题干。回听时靠它认出这是哪一题 */
  q: string;
  /** 起止字节 */
  t0: number;
  t1: number;
}

/** 一场面试的录音。文件就存在应用沙箱里，不出这台设备 */
export interface AudioRec {
  /** 文件名，在沙箱 rec 目录下 */
  file: string;
  /** 总字节数 */
  bytes: number;
  segs: AudioSeg[];
}

/** 一次测量的存档，用于历史列表和复测对比 */
export interface SessionRecord {
  /** 时间戳 */
  ts: number;
  /** 最深站到第几层 */
  deepest: number;
  /** 断点节点名，没有断口则为空 */
  cutName: string;
  /** 一共问了多少问 */
  asked: number;
  /** 每个节点的层级，按 TREE 的顺序 */
  levels: number[];
  /** 每个节点的状态：solid / fragile / unmeasured */
  frags: string[];
  /** 这次面试里没说清的每一句，积累下来等练习 */
  weak: WeakQ[];
  /** 这次面试真正问过主问的格子。老存档没有，按整场都问过回退 */
  tested?: boolean[];
  /** 这次面试站到的层级：没问或没站住为 0。树用累积表，历史用这一份 */
  sLv?: number[];
  /** 这次面试虚实：没问为 unmeasured；没站住为 fragile */
  sFr?: string[];
  /** 这次面试的录音和每题的落点。用户没同意录音、或者全用打字答的，就没有这个字段 */
  audio?: AudioRec;
}

