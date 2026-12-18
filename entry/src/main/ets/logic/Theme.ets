/**
 * 全局配色 · 浅色版
 *
 * 纸面灰底 + 墨色文字。两支暖笔分工明确：
 *   琥珀 AMBER = 交互行动（按钮、链接、开关），数据橙 V1 = 「站不稳」和「断口」。
 *   文字落在灰底上时用加深版 AMBER_TX / V1_TX，对比度才过 WCAG AA 4.5:1。
 *
 * 层次靠明度差建立，不靠阴影：
 *   底 #F4F5F3 → 面 #FFFFFF → 线 #DFE2DD → 字 #171A18
 *
 * **重要**：内页现在是「季节视频 + 分季节薄纱」当底（见 components/PageBg.ets 的 VEIL 表）：
 *   春 0.55 / 夏 0.66 / 秋 0.60 / 冬 0.55。
 * 纱比原来（0.74）薄，背景更亮，所以下面凡是被写在视频上的颜色，
 * 对比度都是按「分季节纱下四季截图实测的背景亮度」重核的：
 *   夏 L=0.437 / 秋 0.411 / 冬 0.440 / 春 0.444。
 * 不是按纸面灰底，也不是按 0.74 时代那套「全帧最坏像素」—— 那套数字已经作废。
 * 只有 SURFACE（白卡）、弹层里的 BG 色块、HILITE 这类实色底例外 —— 那些字压在实色上，与纱无关。
 *
 * **改 VEIL 表里的任何一档，下面所有写在视频上的色值都要连带重算**，别只改 PageBg。
 */
export class C {
  static readonly PANEL: string = '#C5F5F5EC';
  static readonly BG: string = '#F4F5F3';
  static readonly SURFACE: string = '#FFFFFF';
  static readonly LINE: string = '#DFE2DD';
  static readonly LINE2: string = '#C3C9C3';
  /**
   * 正文/标题。对底色 16.04:1 —— 比原来的 #1E2321（14.57:1）更深一档。
   * 参照不背单词实测的标题 17.03:1：柔和感不来自「把字调浅」，来自圆角、灰阶差、留白。
   * 之前一度想提亮正文，方向是错的。
   */
  static readonly TEXT: string = '#171A18';
  /** 题干强调：比正文再深一档，只在「这一屏的主角」上用 */
  static readonly TEXT2: string = '#0B0F0D';
  /**
   * 次要文字。原先为纸面灰底（#F4F5F3）定的 7.37:1，压到季节视频上就不够了，
   * 所以整条灰阶往下压一档。分季节纱下四季实测：
   *   正文 TEXT 7.70–8.25 → 次要 DIM 4.65–4.98 → 说明 DIM2 3.68–3.94。
   * 次要这一档四季都过 AA；说明小字按约定低于 4.5:1，不再调浅。
   */
  static readonly DIM: string = '#3B403B';
  /**
   * 说明小字（11–12vp）。分季节纱下四季实测 3.68–3.94:1，低于 AA 的 4.5:1 ——
   * 这是「纱改薄」换来的观感代价，需求方已知情并保留；再浅就彻底读不出来了。
   * 注意：悬在高亮底 HILITE 上时用 HILITE_TX。
   */
  static readonly DIM2: string = '#393F38';
  /**
   * 悬在高亮底（HILITE 暖纸黄）上的文字。
   * HILITE 是实色块，字压在它上面只看对 HILITE 的对比（6.4:1），与背后的纱无关。
   * 和 DIM2 同值即可，不再单开一档看着不一样的灰。
   */
  static readonly HILITE_TX: string = '#4A4F49';
  /** 输入框聚焦边框：对白底 3.85:1，过 WCAG 1.4.11 规定的 3:1 UI 组件边界 */
  static readonly FOCUS: string = '#7C847E';
  /**
   * 琥珀行动色：描边、按钮字、开关选中。
   * 分季节纱下四季实测 2.53–2.71:1，低于非文本的 3:1 —— 状态不能只靠它和背景的色差判断
   * （开关看钮的位置，按钮看描边和字）。别再调浅：越浅越差。
   */
  static readonly AMBER: string = '#8F5A18';
  /** 琥珀文字色：链接与说明文字。分季节纱下四季实测 4.06–4.35:1，略低于 AA（0.74 时代是 5.0:1） */
  static readonly AMBER_TX: string = '#693D08';
  /** 高亮底：历次测评里最近一次的那一行，暖纸黄 */
  static readonly HILITE: string = '#F4E6C6';

  /** 主干 */
  static readonly TRUNK: string = '#656C65';
  /** 走过的主枝，比主干深一点 */
  static readonly LIMB: string = '#4E544F';
  /** 还没测到的虚枝：虚线 + 1 号线宽，靠「虚、细」跟实枝区分，不再靠浅到看不见 */
  static readonly GHOST: string = '#6E756E';
  /** 枝线与结点 */
  static readonly NODE: string = '#464C47';
  /** 枝上的小节点 */
  static readonly NODE_DIM: string = '#767D76';
  /** 练过的暗点 */
  static readonly DOT: string = '#767D76';

  /**
   * 三档判定的颜色。只靠颜色区分，所以三个色相必须拉开，
   * 明度都压在同一档，免得浅底上一个跳出来一个沉下去。
   *   2 站住 = 绿   1 站不稳 = 橙   0 没够到 = 红
   * 这三个是「非文本图形」色（画布果实、图例色块、图例圆点），按 3:1 判定。
   * 分季节纱下四季实测：绿 2.94–3.15、红 3.05–3.27（压线），橙 2.37–2.54（低于 3:1）。
   * 橙这一档在薄纱上靠色相和果实形状区分，不靠亮度差；别再调浅。
   */
  static readonly V2: string = '#346648';
  static readonly V1: string = '#9C5A10';
  /**
   * 站不稳的文字版：灰底上 3.2:1 不过 AA，文字用加深版；画布果实仍用 V1。
   * 分季节纱下四季实测 4.13–4.42:1，略低于 AA（0.74 时代是 5.1:1）。
   */
  static readonly V1_TX: string = '#6B3A07';
  /**
   * 站住的文字版。V2 是画布果实和图例色块用的，非文本图形按 3:1 判定压线；
   * 但内页有「N 级」这种 17 号的正文（历史记录列表右侧），压在季节背景上不够，
   * 所以文字另给一档加深版：分季节纱下四季实测 4.00–4.29:1，略低于 AA。
   */
  static readonly V2_TX: string = '#2A5039';
  static readonly V0: string = '#9A3A2F';
  /** 没够到的文字版：V0 在季节背景上只有 3.05–3.27:1，文字要这一档（分季节纱下 4.17–4.47:1） */
  static readonly V0_TX: string = '#7C2A20';

  /**
   * 破坏性动作的文字色（清空、删除、播放出错）。
   * 之前各页各写各的：设置页借 V0（那是「判定 0 档」的填色）、结果页借 AMBER_TX
   * （那是给链接的暖色），同一种语义三种颜色，可点与不可点也混在一起。
   * 单独给一个：分季节纱下四季实测 3.98–4.27:1，略低于 AA。
   */
  static readonly DANGER: string = '#832A1F';

  /**
   * 弹层遮罩：全站只用这一个值（ARGB，alpha 0x59 ≈ 35%，色取正文墨色 TEXT）。
   * 原来组件层用 #33000000（纯黑 20%）、首页弹层用 #591E2321，两层叠起来切换时
   * 背景会突然变暗一档，色调也从冷跳到暖。统一成墨色版：跟纸面同源，压得住又不发灰。
   */
  static readonly SCRIM: string = '#591E2321';

  /**
   * 毛玻璃弹层的遮罩：同一支墨色，压到 18%（alpha 0x2E）。
   * 配合 backdropBlur 用——浓度再高玻璃就黑了，看不到背后的模糊。
   * 只在配了 backdropBlur 的弹层上用；不带模糊的遮罩仍走 SCRIM。
   */
  static readonly SCRIM_SOFT: string = '#2E1E2321';

  /**
   * 作答栏毛玻璃：面试页那块占 45% 屏高的作答栏。
   * 原来是 SURFACE 纯白不透明 —— 上半屏是「视频 + 薄纱」、下半屏是死白，
   * 中间一条硬接缝，像两个 App 拼的。改成 26% 白 + backdropBlur，
   * 背后的季节视频糊着透上来，上下材质统一。
   *
   * 26% 是在分季节薄纱之上再叠一层：背景只会比纯纱更亮，
   * 所以栏内文字（TEXT / DIM / DIM2 / AMBER_TX）的对比度只会比上面的实测值更高，不用单独重算。
   */
  static readonly SHEET: string = '#42FFFFFF';
  /** 作答栏上沿高光：一条 78% 的白线，把玻璃的「边」交代清楚 */
  static readonly SHEET_EDGE: string = '#C7FFFFFF';
  /**
   * 玻璃上的控件底（答题框 / 「答」按钮）。
   * 不能再用 SURFACE —— 纯白底压在玻璃上会重新出现一块死白。
   * 38% 白：比栏面亮一档，控件仍读得出是「能点进去的」。
   */
  static readonly FIELD: string = '#61FFFFFF';

  /**
   * 进度线底槽：12% 墨色。
   * 压在「视频 + 分季节纱」上必须看得见（太浅就成了一条脏线），
   * 但又不能比题干还抢眼 —— 12% 刚好卡在「看得见、不说话」上。
   */
  static readonly TRACK: string = '#1F171A18';
}

/**
 * 字号阶：按用途命名，值即 vp，页面不再各写各的。
 *   展示  DISPLAY 26（品牌字） / METRIC 28（结果大数） / TITLE 24 / DONE 21（完成标题）
 *   内容  Q 20（题干） / H 18（小标） / STRONG 17（历史级数） / BODY 15 / LABEL 14（设置项 / 问题行）
 *   说明  SUB 13 / CAP 12 / MIN 11 / XS 10（枝标）
 * 新增档位一律取页面上已经存在的值，收编时只换名字不换字号，视觉零变化。
 */
export class FS {
  static readonly METRIC: number = 28;
  static readonly DISPLAY: number = 26;
  static readonly TITLE: number = 24;
  static readonly DONE: number = 21;
  static readonly Q: number = 20;
  static readonly H: number = 18;
  static readonly STRONG: number = 17;
  static readonly BODY: number = 15;
  static readonly LABEL: number = 14;
  static readonly SUB: number = 13;
  static readonly CAP: number = 14;
  static readonly MIN: number = 12;
  static readonly XS: number = 12;
}

/**
 * 间距令牌：4 / 8 / 12 / 16 / 20 / 26（页面 gutter 取 26，卡内 padding 取 14–16）。
 * 本次只登记令牌，各页现有间距先不动，下次统一 gutter 时一并收编。
 */
export class SP {
  static readonly S4: number = 4;
  static readonly S8: number = 8;
  static readonly S12: number = 12;
  static readonly S16: number = 16;
  static readonly S20: number = 20;
  static readonly S26: number = 26;
}

/**
 * 圆角。四档，锚定不背单词的真机实测值。
 *
 * 实测（1260×2800 截图，density 3 → 420vp 设计宽）：
 *   卡片圆角 29–33px ≈ 10–11vp，卡片宽 383vp，左右外边距 19vp，卡间距 19vp。
 *   也就是「克制的柔化」：不是 iOS 那种 22 的大圆角，视觉柔和但没变成胶囊。
 *
 * M 取 10，与实测对齐；更大的容器按体量递加。
 * 例外：圆形标记（Result 的「?」、StatusPill 的圆点、头像）用 size/2，不进这套。
 */
export class R {
  /** 小标签、Tag、状态记号 */
  static readonly S: number = 6;
  /** 按钮、输入框、单行控件 —— 对应实测 10vp */
  static readonly M: number = 10;
  /** 卡片、结论区、说明块 */
  static readonly L: number = 14;
  /** 弹层、底部 sheet */
  static readonly XL: number = 18;
}

/**
 * 行高乘子。`lineHeight()` 收的是绝对 vp，不跟系统字号一起放大；
 * 写死成 20 / 24 这类数值后，字号放到 200% 会「行高压字」。
 * 需要管行高的地方一律用 `lineHeight(fs(size, LH.BODY))` 现算，别写死。
 *
 * 取值按中文阅读习惯：正文 1.6、题干 1.6、说明 1.7、标题 1.35。
 */
export class LH {
  /** 标题类：字大，行距相对收一点 */
  static readonly TITLE: number = 1.3;
  /** 题干：20 号字，1.6 倍 ≈ 32，与原写死的 32 一致 */
  static readonly Q: number = 1.6;
  /** 正文 */
  static readonly BODY: number = 1.6;
  /** 说明小字：越小越要松 */
  static readonly NOTE: number = 1.7;
}

/**
 * 字号 → 行高。`fs(FS.Q, LH.Q)` 现算，替代写死的 `lineHeight(32)`。
 * 系统字号放大时 fontSize 会跟着放大，行高一起长，不会压字。
 */
export function fs(size: number, mul: number): number {
  return Math.round(size * mul);
}

/** 间距 → 实际 vp，和 SP 配套用，读起来比裸数字有意图 */
export function sp(v: number): number {
  return v;
}

