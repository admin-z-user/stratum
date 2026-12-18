import { Question, TreeNode } from '../model/Types';
import { TREE } from '../model/TreeData';
import { Chat } from './Chat';
import { Cloud } from './Cloud';
import { Engine } from './Engine';
import { Session } from './Store';

interface RoundRaw {
  done: boolean;
  next: string;
}

/**
 * 一轮的结果。这里没有「过 / 不过」，只有「说清了没有」。
 * 也没有 note —— 模型只交一件东西：还要不要接着问，以及接着问哪一句。
 * 诊断语（「他缺的是哪一环」）一律不产出：它写出来就是把机制组名念给用户听。
 */
export interface RoundResult {
  done: boolean;
  next: string;
  fresh: boolean;
}

/** 参考答案的结果。err 非空时页面把原因摆出来，不再假装写好了 */
export interface RefResult {
  text: string;
  err: string;
}

/** 练习围绕同一道题追问。离线时在本地判定，用户主动查看时才取参考答案。 */
export class PracticeGen {
  private static readonly SYS_ROUND: string =
    '你是引导者。目标只有一个：让这个人自己把这一道题说清楚 —— 不许替他说。\n' +
    '判这一答：\n' +
    '- 机制是他自己说出来的（说原因、说怎么转、说会导出什么），不是复述题面、不是只给结论、不是堆名词 → done 为 true\n' +
    '- 含糊、笼统、沾边就收、答对一半 → 都算没过。宁可判没过，也别放过没讲清的。\n' +
    '\n' +
    'done 为 false 时，给一句问题，让他往前推一步：\n' +
    '- 问题落在他「已经说出来的那半句」的下一步上 —— 不是把答案拆碎喂给他，也别一路问到「是不是这样」\n' +
    '- 优先让他自己撞矛盾：拿他刚才的原话去撞一个反例，或者换一个新场景问他这套说法还成不成立\n' +
    '- 别问「是不是」「对不对」「请列举」这种不需要推理的问题\n' +
    '- 他答过的角度换一个问，别在原地转\n' +
    '\n' +
    '死死咬住原来那道题，不许换题，不许引入新的考点。\n' +
    '不许说"对""错""过了""没过"，不许打分，不许夸，不许给答案，不许解释，不许一次问两问。\n' +
    '练习重点和遗漏项只供内部判断，禁止在问题里点明这些内容或提示关键词。\n' +
    'next 不超过 40 个字，可以引用他刚才的原话。\n' +
    '只输出这个 JSON，别的什么都不要写：\n' +
    '{"done":false,"next":"一句往前提一步的问题"}';

  private static readonly SYS_REF: string =
    '你要写一段参考答案，给刚答错或答不全的人对照。\n' +
    '规矩：只讲机制，不夸人，不给学习建议，不用"你应该"；' +
    '必须用上给定的机制词；不超过 90 个字；不分点，不编号，不要 markdown。\n' +
    '直接输出这段文字，不要 JSON，不要引号。';

  private static nodeOf(idx: number): TreeNode {
    return TREE[Math.min(Math.max(idx, 0), TREE.length - 1)];
  }

  /**
   * 这一次咬住的那道题本身。
   * 一个考点带三问，机制词表必须按「哪一问」取 —— 拿整个节点的组会混进另外两问的词，
   * 判「这条说清没有」时就变成用别的题的答案卡这一题。
   */
  private static questionOf(nodeIdx: number, q: string): Question | undefined {
    const node: TreeNode = PracticeGen.nodeOf(nodeIdx);
    for (let i = 0; i < node.questions.length; i++) {
      if (node.questions[i].q === q) {
        return node.questions[i];
      }
    }
    return undefined;
  }

  static keysText(nodeIdx: number, q: string): string {
    return PracticeGen.questionOf(nodeIdx, q)?.hints.join('、') ?? '';
  }

  static nailQuestion(nodeIdx: number): string {
    const node: TreeNode = PracticeGen.nodeOf(nodeIdx);
    if (Session.target.question.length > 0) {
      return Session.target.question;
    }
    if (Session.states.length > nodeIdx) {
      const ev = Session.states[nodeIdx].evidence;
      if (ev.length > 0) {
        let fail: string = '';
        let edge: string = '';
        for (let i = 0; i < ev.length; i++) {
          if (ev[i].verdict === 'fail' && fail.length === 0) {
            fail = ev[i].q;
          } else if (ev[i].verdict === 'edge' && edge.length === 0) {
            edge = ev[i].q;
          }
        }
        if (fail.length > 0) {
          return fail;
        }
        if (edge.length > 0) {
          return edge;
        }
      }
    }
    return node.questions[0].q;
  }

  private static normalized(q: string): string {
    return q.replace(/[\s，。！？、：；,.!?:;“”「」]/g, '').toLowerCase();
  }

  /** 保留原题的判定标准，换一个能独立作答的场景。 */
  static async another(nodeIdx: number, nail: string, seen: string[]): Promise<string> {
    const system = '用户暂时答不上来。围绕原题考查的同一问题，换个具体场景出一道更容易入手的独立问题。' +
      '新问题要能按原题标准作答，不能换知识点，也不要只改几个词。避开已问场景。' +
      '不提示重点、关键词、思路或答案。只返回一行中文疑问句，以问号结尾，不超过100字。';
    const user = '原题：' + nail + '\n内部判定标准：' + PracticeGen.keysText(nodeIdx, nail) +
      '\n最近问过：' + seen.slice(-10).join('\n');
    const next = PracticeGen.clean(await Chat.complete(system, user, 800, 0.8));
    const key = PracticeGen.normalized(next);
    if (!/^[^？?\n]{6,100}[？?]$/.test(next) || /参考答案|重点练习|提示[：:]/.test(next) ||
      key === PracticeGen.normalized(nail) || seen.some(q => PracticeGen.normalized(q) === key)) {
      return '';
    }
    return next;
  }

  // ==================== 一轮 ====================

  /**
   * 一轮对话。判「说清没有」和给「下一句往前提一步的问题」都由模型来做。
   * 没配 Key 时退回本地规则，不卡流程。
   *
   * nail 是这一练咬住的原题，cur 是这一次他实际在答的那句（可能已经被前几轮切小过）。
   * 两个都要给：只给 nail，模型会拿他的回答去对原题，等于判错了对象。
   */
  static async round(nodeIdx: number, nail: string, cur: string, a: string,
                    transcript: string[], gaps: string[] = [], variant: string = nail): Promise<RoundResult> {
    const fb: RoundResult = PracticeGen.local(nodeIdx, nail, a, transcript.length);
    if (!Cloud.judgeReady()) {
      return fb;
    }
    try {
      const node: TreeNode = PracticeGen.nodeOf(nodeIdx);
      let hist: string = '';
      if (transcript.length > 0) {
        hist = '前面几轮问过、他答过的（只用来避免重复问同一个角度）：\n'
          + transcript.join('\n') + '\n';
      }
      let gapLine: string = '';
      if (gaps.length > 0) {
        gapLine = '面试时他没说清的就在这几点上：' + gaps.join('、') + '\n' +
          '这一练只往这几点上使劲，别处不用管。\n';
      }
      const askLine: string = (cur === variant)
        ? '这一次他答的是这道题。\n'
        : ('你上一轮问的是：' + cur + '\n他这一次答的是这一句，不是原题。\n');
      const user: string = '节点：' + node.name + '\n'
        + '原来那道题：' + variant + '\n'
        + askLine
        + '这一题要碰到的机制（他自己得说到，别照着念给他）：' + PracticeGen.keysText(nodeIdx, nail) + '\n'
        + gapLine
        + hist
        + '他这一次的回答：' + a + '\n'
        + '判他说清了没有；没说清就给一句往前提一步的问题。';
      const raw: string = await Chat.complete(PracticeGen.SYS_ROUND, user, 1400);
      const r: RoundResult | null = PracticeGen.parseRound(raw);
      if (r === null) {
        return fb;
      }
      if (!r.done && r.next.length < 6) {
        r.next = fb.next;
      }
      const out: RoundResult = { done: r.done, next: r.done ? '' : r.next, fresh: true };
      return out;
    } catch (e) {
      return fb;
    }
  }

  /** 用户展开后，针对当前场景生成参考答案。 */
  static async refAnswer(nodeIdx: number, q: string, a: string, variant: string = q): Promise<RefResult> {
    if (!Cloud.judgeReady()) {
      return PracticeGen.reference(nodeIdx, q, variant);
    }
    const node: TreeNode = PracticeGen.nodeOf(nodeIdx);
    const said: string = a.length > 0 ? a : '（尚未作答）';
    const user: string = '节点：' + node.name + '\n'
      + '题目：' + variant + '\n'
      + '他的回答：' + said + '\n'
      + '必须讲清的机制：' + PracticeGen.keysText(nodeIdx, q) + '\n'
      + '写一段参考答案。';

    try {
      const text = PracticeGen.clean(await Chat.complete(PracticeGen.SYS_REF, user, 1200));
      if (text.length > 0) {
        return { text: text.slice(0, 260), err: '' };
      }
    } catch (e) {
      // 模型超时也保留题库里的参考答案。
    }
    return PracticeGen.reference(nodeIdx, q, variant);
  }

  static reference(nodeIdx: number, q: string, variant: string = q): RefResult {
    if (variant !== q) {
      return { text: '', err: '这道题由 AI 生成，请检查模型连接后重试。' };
    }
    const text = PracticeGen.questionOf(nodeIdx, q)?.ref ?? '';
    return { text: text, err: text ? '' : '这道题暂无参考答案' };
  }

  // ==================== 内部 ====================

  /** 只用评分要点判断回答，不把要点写进追问。 */
  private static local(nodeIdx: number, q: string, a: string, attempt: number = 0): RoundResult {
    const src = PracticeGen.questionOf(nodeIdx, q);
    if (src === undefined) {
      return { done: false, next: q, fresh: false };
    }
    const done = Engine.score(a, src).verdict === 2;
    const prompts = ['你是怎么得出这个结论的？', '能用一个具体例子解释你的想法吗？', '再试一次，用自己的话完整回答原题。'];
    return { done: done, next: done ? '' : prompts[attempt % prompts.length], fresh: false };
  }

  private static parseRound(raw: string): RoundResult | null {
    const a: number = raw.indexOf('{');
    const b: number = raw.lastIndexOf('}');
    if (a < 0 || b <= a) {
      return null;
    }
    try {
      const o: RoundRaw = JSON.parse(raw.substring(a, b + 1)) as RoundRaw;
      const done: boolean = o.done === true;
      const next: string = o.next === undefined || o.next === null ? '' : String(o.next).trim();
      const out: RoundResult = { done: done, next: next, fresh: true };
      return out;
    } catch (e) {
      return null;
    }
  }

  private static clean(raw: string): string {
    let t: string = raw.trim();
    t = t.split('```').join('');
    if (t.startsWith('"') && t.endsWith('"') && t.length > 2) {
      t = t.substring(1, t.length - 1);
    }
    return t.trim();
  }
}
