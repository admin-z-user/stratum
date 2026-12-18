import { C } from '../logic/Theme';
import { Season } from '../logic/Season';

// 路由各自拥有视频控制器，首次准备好和返回前台时对齐同一条循环时间轴。
const forestStart = Date.now();

@Component
export struct ForestVideo {
  @StorageProp('reduceMotion') @Watch('motionChanged') reduceMotion: boolean = false;

  private motionChanged(): void {
    if (this.reduceMotion) {
      this.controller.pause();
    } else {
      this.controller.start();
      this.alignTime();
    }
  }
  private controller: VideoController = new VideoController();
  private duration: number = 0;

  private alignTime(): void {
    if (!this.reduceMotion && this.duration > 0) {
      this.controller.setCurrentTime(((Date.now() - forestStart) / 1000) % this.duration, SeekMode.Accurate);
    }
  }

  build() {
    Video({ src: Season.src(), controller: this.controller })
      .width('100%')
      .height('100%')
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      .objectFit(ImageFit.Cover)
      .loop(true)
      .autoPlay(true)
      .muted(true)
      .controls(false)
      .onPrepared((info) => {
        this.duration = info.duration;
        this.motionChanged();
      })
      .onVisibleAreaChange([0], (visible: boolean) => {
        if (visible) {
          this.alignTime();
        }
      })
      .hitTestBehavior(HitTestMode.None)
  }
}

/**
 * 每个季节的纱浓度（`#AARRGGBB` 的 AA 字节）。顺序与 Season 的 SEASON_FILES 一致：春 / 夏 / 秋 / 冬。
 *
 * 纱的活儿是「把四支亮度差很多的视频拉到同一个可读区间」，所以不能一个值用到底：
 * 实测（面试页中段干净背景的最暗像素）四支视频在同一种纱下差得很远 ——
 * 夏季浓荫最暗，秋冬春本来就亮。折中版取值：
 *
 *   春 0.55（#8C）  夏 0.66（#A8）  秋 0.60（#99）  冬 0.55（#8C）
 *
 * 这个组合下：次要文字 DIM 四季都过 AA（4.7–4.9:1），题干与正文 7.8:1 以上；
 * 说明小字 DIM2 落在 3.7–3.9:1，低于 4.5 但比一刀切 0.55 时的 2.9:1 好很多。
 * 想让 DIM2 也过线，得再往厚里收一档（夏 0.72 / 秋 0.68 / 冬 0.63 / 春 0.62），
 * 代价是夏季几乎回到原来那层灰雾。
 */
export const VEIL: string[] = ['#A3FFFFFF', '#B8FFFFFF', '#AFFFFFFF', '#A3FFFFFF'];

/**
 * 内页的背景：季节视频 + 毛玻璃 + 一层薄纱。
 *
 * 纱原来是一个固定值 0.74（`#BDFFFFFF`）：那是「说明小字在夏季最暗帧上刚好过 AA」算出来的临界点，
 * 代价是背景被洗成一层灰白雾、季节色全没了。现在改成按季节分档（见上面 VEIL），
 * 亮的季节放透，暗的季节留住可读性。
 *
 * **改这张表要连带重算 Theme 里的灰阶**：整条灰阶（DIM / DIM2 / AMBER_TX / V1_TX / V2_TX / V0_TX / DANGER）
 * 是按「最坏帧 + 当时的纱」压出来的，纱变薄就得跟着压深，否则小字会在暗帧上跌破 AA。
 * 现在的取值就是按这个口径核过的（见 Theme.ets 顶部说明）。
 *
 * 用 backdropBlur 而不是 blur：背景是播放中的视频，blur() 对视频层不生效，
 * 只有 backdropBlur 能糊到下面的视频。
 */
@Component
export struct PageBg {
  build() {
    Stack() {
      ForestVideo()

      // 上层：模糊 + 薄纱。模糊半径给到 60：细节全糊，只剩大块的色与光，
      // 纱再薄也不会让文字踩着噪点。
      Column()
        .width('100%')
        .height('100%')
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .backdropBlur(60)
        .backgroundColor(VEIL[Season.index()])
        .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C.BG)
  }
}
