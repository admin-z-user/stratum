import { Composed, PointHit, Question, ScoreResult } from '../model/Types';

/**
 * 判定引擎 —— 本地规则版，也是**唯一的合成口径**。
 *
 * 分两件事，别混：
 *   1. 判每个要点（这里靠关键词，联网时靠模型）；
 *   2. 把逐点判定合成本题结论（compose，两种判分器共用这一份）。
 *
 * 为什么合成必须只有一份：
 *   以前联网走 must + oneSolid、断网走 hits >= 2，两边尺子不一样 ——
 *   同一段回答，联网判 2 分、断网判 1 分，用户看到的树就会凭网络状态变色。
 *   合成规则挪到这里之后，Engine 和 LlmJudge 只在「逐点的值」上有差别（粗 / 细），
 *   判定语义完全一致。
 *
 * 合成规则按顺序过四关（Composed）：
 *   ① must 每一组都要 >= 2        —— 题面点名要答的，缺一不过
 *   ② anyOf 里至少一组 >= 2        —— 手段不唯一的地方，答对一个就算
 *   ③ 至少有一组 >= 2              —— 保底，防止 ①② 都没配时没有门槛
 *   ④ ①②③ 都过 → 2；否则只要碰到过东西 → 1；什么都没碰到 → 0
 *
 * 以前这里写的是「命中数 >= 2」，那个数字在所有题上含义不同：
 * 三组题要命中 67%、六组题只要 33%，最难的那几道反而最松。现在按题面定义，
 * 不再有「一道题几个组」和「该多严」之间的错位。
 */
export class Engine {
  /** 答案短于这个字数，直接判负 */
  private static readonly MIN_LEN: number = 6;
  /** 长于这个字数就不按逃避话术处理（真的展开讲了） */
  private static readonly TRAP_LEN: number = 40;
  /**
   * 到这个字数才算「展开讲了」。
   * 本地规则分不清「讲透」和「提到」，只能拿长度当代理：
   * 短于这条线，命中的组最多记 1 分（擦边）；够长才可能记 2 分。
   * 取 24 而不是 40 —— 24 字在中文里已经是一句完整的机制解释了。
   */
  private static readonly EXPAND_LEN: number = 24;
  /**
   * 堆词检测：答案里命中词表键的字数占比超过 STUFF_RATIO，说明整段话几乎全是抄词表。
   * 开放式列举题（「说一个原因」「还有哪些条件」）没有 must 兜底，
   * 把词表键抄成一句话就能同时命中好几组拿到满分 —— 这条线专门挡它。
   *
   * 阈值怎么定的（实测分布；占比 = 每组首个命中键的字数 / 答案总字数）：
   *   塞词回答：      26% ~ 33%（Q01 39字/4组、Q02 39字/6组、Q04 26字/3组）
   *   讲透的真答：     9% ~ 24%（Q01 42字/3组、Q31 50字/3组）
   *   42 题参考答案：   3% ~ 12%（全部必须判 2）
   * 阈值扫描结果：24%~25% 是唯一同时满足「塞词全挡 + 真答全过 + 参考答案全过」的区间。
   * 取 0.25 —— 贴着塞词下限（26%）的可行区间上沿，真答一侧余量最大。
   * 同时要求命中 ≥3 组：只命中一两组时占比天然偏高（短答案），不该按堆词处理。
   * 2026-12-05 第 2 轮独立审阅 P-01。
   */
  private static readonly STUFF_GROUPS: number = 3;
  private static readonly STUFF_RATIO: number = 0.25;

  static score(answer: string, q: Question): ScoreResult {
    const a: string = answer.trim();
    const low: string = a.toLowerCase();

    if (a.length < Engine.MIN_LEN) {
      return Engine.result(q, new Array<number>(q.keys.length).fill(0));
    }

    if (a.length < Engine.TRAP_LEN) {
      for (let i = 0; i < q.trap.length; i++) {
        if (low.indexOf(q.trap[i]) >= 0) {
          return Engine.result(q, new Array<number>(q.keys.length).fill(0));
        }
      }
    }

    // 逐点粗判：命中关键词 = 碰到了；答案够长才可能算讲透
    const n: number = q.keys.length;
    const lv: number[] = [];
    const expand: boolean = a.length >= Engine.EXPAND_LEN;
    let hitCount: number = 0;
    let keyChars: number = 0;
    for (let i = 0; i < n; i++) {
      let hit: boolean = false;
      const alts: string[] = q.keys[i].split('|');
      for (let j = 0; j < alts.length; j++) {
        const term = alts[j].toLowerCase();
        const pos = low.indexOf(term);
        if (pos < 0) {
          continue;
        }
        const before = low.slice(Math.max(0, pos - 8), pos);
        const after = low.slice(pos + term.length, pos + term.length + 10);
        if (/(?:不涉及|无关乎|不依赖|不需要|并非因为|不是因为|不考虑|排除)$/.test(before) ||
          /^(?:完全|毫|根本|并|都|也|是)*(?:无关|没关系|没有关系|不相关|没有关联|不重要)/.test(after)) {
          continue;
        }
        if (term.length > 0) {
          hit = true;
          keyChars += alts[j].length;
          break;
        }
      }
      if (hit) {
        hitCount++;
      }
      lv.push(hit ? (expand ? 2 : 1) : 0);
    }

    // 堆词检测：命中组数够多、且答案里几乎全是词表键 → 是在抄词表，不是在讲机制。
    // 命中几组却每组只摊到几个字，说明每组都只有个词、没有解释。这种回答整体降一档。
    const stuffed: boolean = hitCount >= Engine.STUFF_GROUPS &&
      (keyChars / a.length) >= Engine.STUFF_RATIO;
    if (stuffed) {
      for (let i = 0; i < n; i++) {
        if (lv[i] > 1) {
          lv[i] = 1;
        }
      }
    }

    return Engine.result(q, lv);
  }

  private static result(q: Question, lv: number[]): ScoreResult {
    const c: Composed = Engine.compose(q, lv);
    const points: PointHit[] = [];
    for (let i = 0; i < lv.length; i++) {
      points.push({ i: i + 1, hit: lv[i], quote: '', l: Engine.label(q, i) });
    }
    return { source: '本地规则', verdict: c.verdict, hits: c.solid, quote: '', points: points };
  }

  /**
   * 唯一的合成入口。lv 是逐点判定，长度等于 keys.length，值只能是 0 / 1 / 2。
   * 联网判分传模型给的 2/1/0，本地判分传自己粗判的 2/1/0 —— 后面这套规则不分来源。
   */
  static compose(q: Question, lv: number[]): Composed {
    const n: number = q.keys.length;
    const miss: string[] = [];
    let solid: number = 0;
    let touched: number = 0;
    for (let i = 0; i < n; i++) {
      const h: number = i < lv.length ? lv[i] : 0;
      if (h >= 2) {
        solid++;
      }
      if (h >= 1) {
        touched++;
      }
    }

    const must: number[] = q.must === undefined ? [] : q.must;
    const anyOf: number[] = q.anyOf === undefined ? [] : q.anyOf;
    let ok: boolean = true;

    // ① 必答组：题面点名要答的，每一组都要讲透
    for (let i = 0; i < must.length; i++) {
      const k: number = must[i] - 1;
      if (k < 0 || k >= n || (k < lv.length ? lv[k] : 0) < 2) {
        ok = false;
        if (k >= 0 && k < n) {
          miss.push(Engine.label(q, k));
        }
      }
    }

    // ② 择一组：手段不唯一，讲透任意一个就算过
    if (ok && anyOf.length > 0) {
      let one: boolean = false;
      const names: string[] = [];
      for (let i = 0; i < anyOf.length; i++) {
        const k: number = anyOf[i] - 1;
        if (k >= 0 && k < n) {
          names.push(Engine.label(q, k));
          if ((k < lv.length ? lv[k] : 0) >= 2) {
            one = true;
          }
        }
      }
      if (!one) {
        ok = false;
        miss.push('任一（' + names.join(' / ') + '）');
      }
    }

    // ③ 保底：至少一组讲透。也防 must / anyOf 都没配时白送分
    if (ok && solid === 0) {
      ok = false;
      miss.push('没有一个要点讲透');
    }

    const out: Composed = {
      verdict: ok ? 2 : (touched > 0 ? 1 : 0),
      miss: miss,
      solid: solid
    };
    return out;
  }

  /** 组名，同义说法用 / 连起来 */
  static label(q: Question, k: number): string {
    return q.hints[k];
  }
}
