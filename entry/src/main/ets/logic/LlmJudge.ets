import { Composed, PointHit, Question, ScoreResult } from '../model/Types';
import { Chat } from './Chat';
import { Cloud } from './Cloud';
import { Engine } from './Engine';

interface RawPoint {
  i: number;
  h: number;
  q: string;
}

interface JudgeRaw {
  p: RawPoint[];
}

/**
 * 判定器。
 *
 * 「吻合度」在这里不是句子像不像，而是**要点对上几个**。
 * 题库每一问都拆成几组要点（TreeData 里的 keys，每组 '|' 是同义说法），
 * 模型逐点判「这个要点他有没有讲清」，不给总分；
 * 总分交给 Engine.compose —— 这样总分不会两次跑出两个数，漂移被结构消掉。
 *
 * 为什么要回查原话：
 *   模型给 2 分时常会顺手编一句「像回答」的原话。之前只查了 q 空不空，没查真不真，
 *   于是编出来的句子照样把 1 抬成 2。现在拿 q 回原文里找，找不到就不认这个 2 分。
 *
 * 每个要点还要交出支撑它的原话，结果页能看到「判它是因为这句」。
 * 没配 Key 或接口挂了，退回本地关键词规则 —— 合成规则同一份，口径不变。
 */
export class LlmJudge {
  private static readonly SYSTEM: string = '只输出JSON，不解释。';

  static async judge(q: Question, answer: string): Promise<ScoreResult> {
    if (!Cloud.judgeReady()) {
      return Engine.score(answer, q);
    }
    // 会思考的模型偶尔把额度全花在思考上，正文就空了；失败就抬一档额度再问
    const budget: number[] = [1600, 2400];
    for (let i = 0; i < budget.length; i++) {
      try {
        const raw: string = await Chat.complete(LlmJudge.SYSTEM, LlmJudge.userPrompt(q, answer), budget[i], 0);
        const out: ScoreResult | null = LlmJudge.parse(q, raw, answer);
        if (out !== null) {
          return out;
        }
      } catch (err) {
        // 网络和权限故障不重复提交。只对模型正文不足或格式错误加大额度。
        if (!(err instanceof Error) || (!err.message.startsWith('没有拿到正文') &&
          !err.message.startsWith('后端返回空正文'))) {
          break;
        }
      }
    }
    const fallback = Engine.score(answer, q);
    fallback.source = '本地回退';
    return fallback;
  }

  private static pointText(k: string): string {
    return k.split('|').join('/');
  }

  /** 抹掉空白和标点再比 —— 模型抄原话时常把逗号句号吃掉，不该因此判它编造 */
  private static flat(s: string): string {
    const keep: string[] = [];
    for (let i = 0; i < s.length; i++) {
      const c: string = s.charAt(i);
      if (c === ' ' || c === '\n' || c === '\t' || c === '\r' || c === '　') {
        continue;
      }
      if (c === '，' || c === '。' || c === '、' || c === '；' || c === '：' ||
        c === '！' || c === '？' || c === '“' || c === '”' || c === '「' || c === '」' ||
        c === ',' || c === '.' || c === ';' || c === ':' || c === '"' || c === '\'') {
        continue;
      }
      keep.push(c);
    }
    return keep.join('');
  }

  private static userPrompt(q: Question, answer: string): string {
    const n: number = q.keys.length;
    const must: number[] = q.must === undefined ? [] : q.must;
    const anyOf: number[] = q.anyOf === undefined ? [] : q.anyOf;
    const lines: string[] = [];
    for (let i = 0; i < n; i++) {
      const idx: number = i + 1;
      let tag: string = '';
      if (must.indexOf(idx) >= 0) {
        tag = '（题面点名必答）';
      } else if (anyOf.indexOf(idx) >= 0) {
        tag = '（择一即可）';
      } else {
        tag = '（加分面，答到不算错，不答不扣）';
      }
      lines.push(idx + '. ' + LlmJudge.pointText(q.keys[i]) + tag);
    }
    return '题目：' + q.q + '\n' +
      '这一问要考这几个要点。每个要点后面斜杠隔开的是**常见说法举例**，' +
      '只用来帮你理解这个要点指什么，**不是必须命中的关键词**：\n' +
      lines.join('\n') + '\n' +
      '他的回答：' + answer + '\n' +
      '\n' +
      '逐点判，各判各的，不要合成一个印象分。每个要点给一个值：\n' +
      '2 = 他讲清了这一点怎么起作用的（说原因、说怎么转、说结果，任一角度讲透都算）\n' +
      '1 = 提到了这个词或方向，但没讲清它怎么起作用\n' +
      '0 = 没碰到这一点\n' +
      '\n' +
      '判的时候只看**意思对不对得上机制**，不看字面像不像：\n' +
      '- 用大白话讲明白算 2，用术语也算 2；术语不加分，大白话不扣分。\n' +
      '- 他没用上上面列的任何说法，但意思讲对了，一样给 2。\n' +
      '- 用比喻、类比、举例子把机制讲明白了也算 2，只要这个比喻本身对得上机制。\n' +
      '- 说得长不算，说得短但讲到了点子上就算。\n' +
      '\n' +
      '举例：要点是「探针埋点」，他说「在文档开头中间结尾各藏一句只有读到那儿才知道的话，' +
      '然后问它这句话是什么」—— 一个术语都没用，但机制讲清了，判 2。\n' +
      '反例：要点是「最小权限」，他说「最小权限原则很重要」—— 只有名词没讲它怎么约束授权，判 1。\n' +
      '\n' +
      '每个点再给一句支撑它的原话 q，从上面「他的回答」里**原样复制**，一个字都不要改，' +
      '不要转述、不要润色、不要自己补；该点为 0 时 q 给空串。\n' +
      '只输出 {"p":[{"i":1,"h":2,"q":""}]}';
  }

  /** 模型只给逐点判断，结论交给 Engine.compose —— 和断网时的本地判分用同一套规则 */
  private static parse(q: Question, raw: string, answer: string): ScoreResult | null {
    const a: number = raw.indexOf('{');
    const b: number = raw.lastIndexOf('}');
    if (a < 0 || b <= a) {
      return null;
    }
    try {
      const o: JudgeRaw = JSON.parse(raw.substring(a, b + 1)) as JudgeRaw;
      const n: number = q.keys.length;
      if (!Array.isArray(o.p) || o.p.length !== n) {
        return null;
      }
      const seen = new Set<number>();
      for (const point of o.p) {
        if (!Number.isInteger(point.i) || point.i < 1 || point.i > n || seen.has(point.i) ||
          !Number.isInteger(point.h) || point.h < 0 || point.h > 2 || typeof point.q !== 'string') {
          return null;
        }
        seen.add(point.i);
      }
      const hits: PointHit[] = [];
      const lv: number[] = [];
      const src: string = LlmJudge.flat(answer);
      for (let i = 0; i < n; i++) {
        let h: number = 0;
        let qs: string = '';
        for (let j = 0; j < o.p.length; j++) {
          if (o.p[j].i === i + 1) {
            h = o.p[j].h >= 2 ? 2 : (o.p[j].h >= 1 ? 1 : 0);
            qs = o.p[j].q === undefined || o.p[j].q === null ? '' : String(o.p[j].q).trim();
            break;
          }
        }
        // 引用的原话必须真在回答里。空串、或对不上原文，都不认这个 2 分。
        const evidence: string = LlmJudge.flat(qs);
        if (h > 0 && (evidence.length === 0 || src.indexOf(evidence) < 0)) {
          h = 1;
          qs = '';
        }
        lv.push(h);
        const ph: PointHit = { i: i + 1, hit: h, quote: qs, l: Engine.label(q, i) };
        hits.push(ph);
      }

      const c: Composed = Engine.compose(q, lv);

      // 展示用的证据：优先取最长的一句，它最能说明问题
      let quote: string = '';
      for (let i = 0; i < hits.length; i++) {
        if (hits[i].quote.length > quote.length) {
          quote = hits[i].quote;
        }
      }

      const r: ScoreResult = {
        source: 'AI 判定',
        verdict: c.verdict,
        hits: c.solid,
        quote: quote,
        points: hits
      };
      return r;
    } catch (e) {
      return null;
    }
  }
}
