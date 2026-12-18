import { NodeState } from '../model/Types';
import { Store } from './Store';
import { Season } from './Season';

// 枝头坐标来自 986 × 1595 的透明树干。首页、单场结果、放大视图共用同一组挂点。
export class TreePainter {
  static readonly W: number = 300;
  static readonly H: number = 420;
  static readonly anchors: number[][] = [
    [629,100],[840,55],[304,301],[114,250],[626,432],[842,392],
    [295,569],[103,517],[626,733],[832,665],[293,884],[113,794],[630,1001],[832,949]
  ];
  // 细枝的附着点、向外偏转角和叶簇长度。保留果柄周围的负空间。
  private static readonly twigs: number[][] = [
    [536,166,-0.73,26],[560,136,0.12,18],[743,68,0.28,18],[937,34,0.93,25],
    [541,259,0.67,21],[206,280,-0.22,20],[63,259,-1.95,27],
    [721,410,0.14,28],[752,379,0.98,17],[939,388,1.45,19],
    [371,622,0.19,21],[66,520,-1.72,26],
    [709,691,0.33,20],[916,661,0.87,27],
    [339,905,0.02,17],[86,786,-1.49,23],[75,787,-2.14,16],
    [737,966,0.18,23],[920,932,1.23,18]
  ];
  private static floor: ImageBitmap = new ImageBitmap($r('app.media.orchard_floor'));
  private static trunk: ImageBitmap = new ImageBitmap($r('app.media.orchard'));
  private static parts: ImageBitmap = new ImageBitmap($r('app.media.orchard_parts'));
  private static readonly crops: number[][] = [
    [45,20,340,365],[458,20,340,365],[866,20,340,365],[93,446,244,350],
    [477,422,285,387],[884,422,324,387],[16,819,395,388],[416,819,395,388],[824,819,408,388]
  ];

  static scaleFor(w: number): number {
    return Math.min(1.35, (w - 12) / TreePainter.W);
  }

  static point(i: number): number[] {
    const p = TreePainter.anchors[i];
    return [18 + p[0] * 264 / 986, 30 + p[1] * 382 / 1595];
  }

  // 近景以果柄为原点，依次为叶柄偏移、角度、叶身中心偏移。远景只沿真实枝条修正挂点高度。
  private static readonly leafLayout: number[][] = [
    [-35,16,-0.85,-25,-41], [26,-9,0.04,13,-38], [83,-24,0.91,38,-16]
  ];
  private static readonly branchY: number[][] = [
    [115,98,82],[58,53,34],[302,304,324],[255,251,263],
    [450,432,420],[398,390,388],[566,578,606],[522,520,537],
    [745,728,709],[674,661,663],[873,891,910],[786,797,822],
    [1016,997,980],[957,946,935]
  ];

  private static leafRoot(i: number, slot: number): number[] {
    const pose = TreePainter.leafLayout[slot];
    if (i < 0) {
      return [111 + pose[0],113 + pose[1]];
    }
    return [TreePainter.point(i)[0] + pose[0] * 0.2,30 + TreePainter.branchY[i][slot] * 382 / 1595];
  }

  static leafCenter(i: number, slot: number): number[] {
    const root = TreePainter.leafRoot(i,slot);
    const pose = TreePainter.leafLayout[slot];
    const scale = i < 0 ? 1 : 0.2;
    return [root[0] + pose[3]*scale,root[1] + pose[4]*scale];
  }

  static drawLeaf(c: CanvasRenderer, i: number, slot: number, status: number,
    chosen: boolean = false, swing: number = 0, blend: number = 0): void {
    if (status === 0) {
      return;
    }
    const root = TreePainter.leafRoot(i,slot);
    if (i >= 0 && blend > 0) {
      const nearY = TreePainter.point(i)[1] + TreePainter.leafLayout[slot][1] * 0.2;
      root[1] += (nearY-root[1])*blend;
    }
    TreePainter.part(c,status === 1 ? 5 : 4,root[0],root[1],
      (chosen ? 80 : 74) * (i < 0 ? 1 : 0.2),TreePainter.leafLayout[slot][2]+swing);
  }

  static tapTargets(states: NodeState[], review: boolean = false, leafStates?: number[][]): number[][] {
    const leaves = review ? [] as number[][] : (leafStates ?? Store.leafStates());
    const out: number[][] = [];
    for (let i = 0; i < states.length; i++) {
      const p = TreePainter.point(i);
      out.push([p[0], p[1] + (states[i].reached ? 10 : -7), i]);
      if (states[i].reached && !review) {
        for (let j = 0; j < 3; j++) {
          if (leaves[i][j] === 0) {
            continue;
          }
          const center = TreePainter.leafCenter(i,j);
          out.push([center[0],center[1],i]);
        }
      }
    }
    return out;
  }

  static hitTest(x: number, y: number, states: NodeState[], review: boolean = false): number {
    let best: number = -1;
    let dist: number = 22;
    for (const t of TreePainter.tapTargets(states,review)) {
      const d = Math.hypot(x - t[0], y - t[1]);
      if (d < dist) {
        dist = d;
        best = t[2];
      }
    }
    return best;
  }

  // 图集的源矩形按 ImageBitmap 的实际逻辑尺寸换算。
  static part(c: CanvasRenderer, kind: number, x: number, y: number,
    size: number, angle: number = 0): void {
    const a = TreePainter.crops[kind];
    const img = TreePainter.parts;
    const ratio = img.width / 1254;
    const w = size * a[2] / a[3];
    const pivot: number[] = [0.54,0.52,0.51,0.47,0.46,0.26,0.47,0.46,0.47];
    c.save();
    c.translate(x,y);
    c.rotate(angle);
    c.drawImage(img, a[0]*ratio,a[1]*ratio,a[2]*ratio,a[3]*ratio,
      -w*pivot[kind], kind < 3 ? -size*0.04 : -size*0.96, w,size);
    if (kind < 3) {
      // 果肩的环境反光只改变局部冷暖，不覆盖成熟度的主色。
      const light = c.createRadialGradient(-w*0.14,size*0.36,0,-w*0.14,size*0.36,w*0.32);
      light.addColorStop(0,['#30FFE1AF','#1BE1F5C2','#38FFC173','#42D2EDFF'][Season.index()]);
      light.addColorStop(1,'#00FFFFFF');
      c.fillStyle = light;
      c.fillRect(-w*0.46,0,w*0.65,size*0.7);
    }
    c.restore();
  }

  private static scenery: ImageBitmap | null = null;
  private static scenerySeason: number = -1;

  static paint(c: CanvasRenderer, states: NodeState[], review: boolean, omit: number = -1,
    gust: number = 0, leafStates?: number[][]): void {
    c.clearRect(0,0,300,420);
    const season = Season.index();
    if (TreePainter.scenery === null || TreePainter.scenerySeason !== season) {
      const layer = new OffscreenCanvasRenderingContext2D(TreePainter.W,TreePainter.H,
        new RenderingContextSettings(true));
      TreePainter.paintScenery(layer,season);
      TreePainter.scenery?.close();
      TreePainter.scenery = layer.transferToImageBitmap();
      TreePainter.scenerySeason = season;
    }
    TreePainter.paintTwigs(c,season,gust);
    c.drawImage(TreePainter.scenery,0,0,TreePainter.W,TreePainter.H);
    const leaves = review ? [] as number[][] : (leafStates ?? Store.leafStates());
    for (let i = 0; i < states.length; i++) {
      const p = TreePainter.point(i);
      if (i === omit) {
        continue;
      }
      const st = states[i];
      if (!st.reached) {
        TreePainter.part(c,3,p[0],p[1],19);
        continue;
      }
      if (!review) {
        for (let k = 0; k < 3; k++) {
          TreePainter.drawLeaf(c,i,k,leaves[i][k],false,0.062*TreePainter.wind(gust,p[0]+k*14,p[1]));
        }
      }
      TreePainter.part(c,st.level,p[0],p[1],16+st.level*4,0.018*TreePainter.wind(gust,p[0],p[1]));
    }
  }

  // 阵风从左向右经过树冠，起止时都回到静止角度。
  private static wind(gust: number, x: number, y: number): number {
    if (gust === 0) {
      return 0;
    }
    const t = Math.max(0,Math.min(1,(gust - x/1100 - y/3000)/0.61));
    return Math.sin(t*Math.PI) * Math.sin(t*2.5*Math.PI);
  }

  private static paintTwigs(c: CanvasRenderer, season: number, gust: number): void {
    const foliage = TreePainter.twigs;
    for (let j = 0; j < foliage.length; j++) {
      const twig = foliage[j];
      if (season === 3 && twig[3] < 26) {
        continue;
      }
      const x = 18 + twig[0] * 264 / 986;
      const y = 30 + twig[1] * 382 / 1595;
      const scale = season === 1 ? 1 : (season === 3 ? 0.48 : 0.82);
      TreePainter.part(c,6+Math.min(season,2),x,y,twig[3]*scale,twig[2]+0.105*TreePainter.wind(gust,x,y));
    }
  }

  private static paintScenery(c: CanvasRenderer, season: number): void {
    c.drawImage(TreePainter.trunk,18,30,264,382);
    c.save();
    c.globalCompositeOperation = 'source-atop';
    c.fillStyle = ['#0EF4DD9C','#102C543A','#14E9903C','#20CBE3FD'][season];
    c.fillRect(0,0,300,420);
    c.restore();

    // 根颈保留树皮，侧根先入土，正面的主根多露出一段。
    c.save();
    c.beginPath();
    c.rect(0,362,300,58);
    c.clip();
    c.translate(133,361);
    c.scale(1,0.41);
    const roots = c.createRadialGradient(0,0,0,0,0,92);
    roots.addColorStop(0.55,'#FFFFFFFF');
    roots.addColorStop(0.72,'#ECFFFFFF');
    roots.addColorStop(0.90,'#33FFFFFF');
    roots.addColorStop(1,'#00FFFFFF');
    c.globalCompositeOperation = 'destination-in';
    c.fillStyle = roots;
    c.fillRect(-133,0,300,150);
    c.restore();

    // 土面向两侧渐隐，根下的接触阴影收紧在树干周围。
    const soil = new OffscreenCanvasRenderingContext2D(300,76,new RenderingContextSettings(true));
    const ground = TreePainter.floor;
    const row = ground.height/4;
    soil.drawImage(ground,0,row*season+row*0.02,ground.width,row*0.96,-36,0,354,76);
    soil.translate(135,41);
    soil.scale(1,0.21);
    const shade = soil.createRadialGradient(0,0,0,0,0,81);
    shade.addColorStop(0,'#ED29170D');
    shade.addColorStop(0.45,'#B73B2514');
    shade.addColorStop(1,'#003B2514');
    soil.fillStyle = shade;
    soil.fillRect(-81,-81,162,162);
    const edge = soil.createRadialGradient(0,0,0,0,0,135);
    edge.addColorStop(0.36,'#FFFFFFFF');
    edge.addColorStop(0.68,'#61FFFFFF');
    edge.addColorStop(0.88,'#12FFFFFF');
    edge.addColorStop(1,'#00FFFFFF');
    soil.globalCompositeOperation = 'destination-in';
    soil.fillStyle = edge;
    soil.fillRect(-135,-200,300,400);
    c.save();
    c.globalCompositeOperation = 'destination-over';
    c.drawImage(soil.transferToImageBitmap(),0,344,300,76);
    c.restore();
    if (season === 3) {
      c.save();
      c.lineCap = 'round';
      c.strokeStyle = '#E6F6FBFF';
      for (let i = 0; i < 14; i += 2) {
        const a = TreePainter.point(i);
        const b = TreePainter.point(i+1);
        c.lineWidth = 2;
        c.beginPath();
        c.moveTo(a[0],a[1]-2);
        c.quadraticCurveTo((a[0]+b[0])/2,(a[1]+b[1])/2-5,b[0],b[1]-1);
        c.stroke();
      }
      c.restore();
    }
  }

  static branch(c: CanvasRenderer): void {
    const img = TreePainter.trunk;
    c.drawImage(img,0.49*img.width,0.37*img.height,0.51*img.width,0.18*img.height,
      -42,34,390,187);
  }
}
