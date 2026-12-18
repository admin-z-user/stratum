/**
 * 全站共用的季节背景视频。
 *
 * 以前只有首页铺视频、每次进首页重新随机一张；其它六页是纸面灰。
 * 现在全站统一用首页那套背景，所以季节必须**整个进程只挑一次** ——
 * 否则从首页跳进面试页，背景会突然换一个季节，像跳了台。
 */

/** 四张视频，顺序与 rawfile 里的文件名对应 */
const SEASON_FILES: string[] = ['bg_spring.mp4', 'bg_summer.mp4', 'bg_autumn.mp4', 'bg_winter.mp4'];

export class Season {
  /** -1 = 还没挑过 */
  private static idx: number = -1;

  /** 本进程用哪个季节。第一次调用时随机定下来，之后不再变 */
  static index(): number {
    if (Season.idx < 0) {
      Season.idx = Math.floor(Math.random() * SEASON_FILES.length);
    }
    return Season.idx;
  }

  /** 当前季节的视频资源 */
  static src(): Resource {
    return $rawfile(SEASON_FILES[Season.index()]);
  }
}
