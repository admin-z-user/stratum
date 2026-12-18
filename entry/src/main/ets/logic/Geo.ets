/**
 * 树的几何。设计坐标系：宽 300，高 420，与画布一一对应（不做缩放）。
 *
 * 主干居中，主枝左右交替往上长 —— 一个模块一根枝，现在是七根。
 * 每根枝上有五个刻度位（L1..L5），模块里的两个问题各自落在自己那一格：
 * 位置越靠枝尖，说明这一问被推到越深的层级。
 * 枝本身走到底 = 这个模块最多能问到多深；铅笔虚线 = 还没走到那儿。
 */
export class Geo {
  static readonly TRUNK_X: number = 172;
  static readonly TOP_Y: number = 22;
  static readonly BOT_Y: number = 398;

  /** 主枝横向伸出距离 */
  static readonly LIMB_DX: number = 92;
  /** 主枝抬起高度 */
  static readonly LIMB_RISE: number = 33;
  /** 七个模块在主干上的位置（七根枝，间距比六根时略紧） */
  static readonly MOD_Y: number[] = [54, 106, 158, 210, 262, 314, 366];

  /** 主干带弯：往上先偏右再收回来，幅度看得见，不是一根直杆 */
  static trunkX(y: number): number {
    const t: number = (Geo.BOT_Y - y) / (Geo.BOT_Y - Geo.TOP_Y);
    return Geo.TRUNK_X + 16.0 * Math.sin(t * 1.75) - 6.0 * t;
  }

  /** 偶数模块往右，奇数往左 */
  static side(m: number): number {
    return m % 2 === 0 ? 1 : -1;
  }

  static rootY(m: number): number {
    return Geo.MOD_Y[m];
  }

  /** 枝上 t（0 在根部，1 在枝尖）处的坐标 */
  static limbPoint(m: number, t: number): number[] {
    const y0: number = Geo.MOD_Y[m];
    const x0: number = Geo.trunkX(y0);
    const s: number = Geo.side(m);
    const x1: number = x0 + s * Geo.LIMB_DX;
    const y1: number = y0 - Geo.LIMB_RISE;
    const cx: number = x0 + s * Geo.LIMB_DX * 0.45;
    // 控制点抬到枝尖之上，枝先向上扬，再往外伸
    const cy: number = y0 - Geo.LIMB_RISE * 1.42;
    const bx: number = (1 - t) * (1 - t) * x0 + 2 * (1 - t) * t * cx + t * t * x1;
    const by: number = (1 - t) * (1 - t) * y0 + 2 * (1 - t) * t * cy + t * t * y1;
    return [bx, by];
  }

  /**
   * 一根枝上第 k 个节点的落点：枝上随机一点，两格之间留够间距。
   * 随机数由枝序和格序算出，同一格每次画都落在同一处，不会跟着重绘跳。
   */
  static nodeT(m: number, k: number): number {
    const r: number = Geo.jitter(m * 11 + k * 37);
    return k === 0 ? 0.30 + r * 0.10 : 0.68 + r * 0.12;
  }

  private static jitter(n: number): number {
    let x: number = (n * 9301 + 49297) % 233280;
    if (x < 0) {
      x = -x;
    }
    return x / 233280;
  }

  /** 点到线段的距离，用于点击命中 */
  static distToSeg(px: number, py: number, x1: number, y1: number, x2: number, y2: number): number {
    const dx: number = x2 - x1;
    const dy: number = y2 - y1;
    const len2: number = dx * dx + dy * dy;
    if (len2 === 0) {
      return Math.sqrt((px - x1) * (px - x1) + (py - y1) * (py - y1));
    }
    let t: number = ((px - x1) * dx + (py - y1) * dy) / len2;
    if (t < 0) {
      t = 0;
    }
    if (t > 1) {
      t = 1;
    }
    const qx: number = x1 + t * dx;
    const qy: number = y1 + t * dy;
    return Math.sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy));
  }
}
