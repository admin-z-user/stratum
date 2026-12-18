import { media } from '@kit.MediaKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';

/** 回听：直接播沙箱里那支 wav；异步 open/play 都受 generation 约束。 */
export class Take {
  private static p: media.AVPlayer | null = null;
  private static fd: number = -1;
  private static file: string = '';
  private static generation: number = 0;
  private static playGen: number = 0;
  /** 这一段的终点（毫秒）。播到这儿就停，不越到下一题 */
  private static endMs: number = 0;
  private static ended: boolean = false;
  private static onTick: ((ms: number) => void) | null = null;
  private static onEnd: (() => void) | null = null;

  /** 16k/16bit 单声道：一毫秒 32 字节 */
  static readonly BPM: number = 32;

  static isOpen(): boolean {
    return Take.p !== null;
  }

  static setHooks(onTick: ((ms: number) => void) | null, onEnd: (() => void) | null): void {
    Take.onTick = onTick;
    Take.onEnd = onEnd;
  }

  /** 打开一个 wav。同一个文件已开着就直接复用，切题时不重建播放器 */
  static async open(path: string): Promise<boolean> {
    if (Take.p !== null && Take.file === path) {
      return true;
    }
    Take.release();
    const gen: number = Take.generation;
    Take.file = path;
    let fd: number = -1;
    let player: media.AVPlayer | null = null;
    try {
      const size: number = fs.statSync(path).size;
      const f: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
      fd = f.fd;
      Take.fd = fd;
      player = await media.createAVPlayer();
      if (gen !== Take.generation || Take.fd !== fd) {
        // release 可能已经发生：这只晚创建成功的播放器不能再挂回全局。
        Take.releasePlayer(player);
        // 同代异常才由这里收尾；旧代 fd 已在 release 中关闭，避免数字复用误关新文件。
        if (gen === Take.generation) {
          Take.closeFd(fd);
        }
        return false;
      }
      const current: media.AVPlayer = player;
      Take.p = current;
      const ready: Promise<boolean> = new Promise<boolean>((resolve: (v: boolean) => void) => {
        let settled: boolean = false;
        const timer: number = setTimeout(() => {
          done(false);
        }, 6000);
        const done = (ok: boolean): void => {
          if (!settled) {
            settled = true;
            clearTimeout(timer);
            resolve(ok);
          }
        };
        current.on('stateChange', (state: string) => {
          if (gen !== Take.generation || Take.p !== current) {
            return;
          }
          if (state === 'initialized') {
            try {
              current.prepare().then(() => {
                if (gen !== Take.generation || Take.p !== current) {
                  Take.releasePlayer(current);
                }
              }).catch(() => {
                if (gen === Take.generation && Take.p === current) {
                  Take.releasePlayer(current);
                  Take.p = null;
                }
                done(false);
              });
            } catch (e) {
              if (gen === Take.generation && Take.p === current) {
                Take.releasePlayer(current);
                Take.p = null;
              }
              done(false);
            }
          } else if (state === 'prepared') {
            done(true);
          } else if (state === 'error') {
            done(false);
          }
        });
        current.on('timeUpdate', (ms: number) => {
          Take.tick(ms, gen);
        });
        current.on('error', (err: BusinessError) => {
          if (gen === Take.generation && Take.p === current) {
            done(false);
          }
        });
        try {
          current.fdSrc = { fd: fd, offset: 0, length: size };
        } catch (e) {
          done(false);
        }
      });
      const ok: boolean = await ready;
      if (gen !== Take.generation || Take.p !== current) {
        Take.releasePlayer(current);
        if (gen === Take.generation) {
          Take.closeFd(fd);
        }
        return false;
      }
      if (!ok) {
        Take.release();
        return false;
      }
      return true;
    } catch (e) {
      if (player !== null) {
        Take.releasePlayer(player);
      }
      Take.closeFd(fd);
      if (gen === Take.generation) {
        Take.release();
      }
      return false;
    }
  }

  /** 从 startMs 播到 endMs。先 seek 再播，跨题就是同一支文件挪个位置 */
  static async playFrom(startMs: number, endMs: number): Promise<boolean> {
    const player: media.AVPlayer | null = Take.p;
    if (player === null) {
      return false;
    }
    const gen: number = Take.generation;
    const play: number = Take.playGen + 1;
    Take.playGen = play;
    Take.endMs = endMs;
    Take.ended = false;
    try {
      await player.seek(Math.max(0, Math.floor(startMs)), media.SeekMode.SEEK_CLOSEST);
      if (gen !== Take.generation || Take.p !== player || play !== Take.playGen) {
        return false;
      }
      await player.play();
      if (gen !== Take.generation || Take.p !== player) {
        Take.releasePlayer(player);
        return false;
      }
      return play === Take.playGen;
    } catch (e) {
      // 只有当前播放请求的失败才释放当前播放器，不能误杀新一代。
      if (gen === Take.generation && Take.p === player && play === Take.playGen) {
        Take.release();
      }
      return false;
    }
  }

  static pause(): void {
    Take.playGen += 1;
    const player: media.AVPlayer | null = Take.p;
    if (player === null) {
      return;
    }
    try {
      player.pause().catch(() => {
      });
    } catch (e) {
    }
  }

  static release(): void {
    // 即使当前没有播放器也要使创建中的 open、seek、play 和页面 hooks 失效。
    Take.generation += 1;
    Take.playGen += 1;
    const player: media.AVPlayer | null = Take.p;
    const fd: number = Take.fd;
    Take.p = null;
    Take.fd = -1;
    Take.file = '';
    Take.endMs = 0;
    Take.ended = false;
    Take.onTick = null;
    Take.onEnd = null;
    if (player !== null) {
      Take.releasePlayer(player);
    }
    if (fd >= 0) {
      Take.closeFd(fd);
    }
  }

  private static releasePlayer(player: media.AVPlayer): void {
    try {
      player.off('stateChange');
      player.off('timeUpdate');
      player.off('error');
    } catch (e) {
    }
    try {
      player.release().catch(() => {
      });
    } catch (e) {
    }
  }

  private static closeFd(fd: number): void {
    if (fd < 0) {
      return;
    }
    if (Take.fd === fd) {
      Take.fd = -1;
    }
    try {
      fs.closeSync(fd);
    } catch (e) {
    }
  }

  private static tick(ms: number, gen: number): void {
    if (gen !== Take.generation) {
      return;
    }
    if (Take.endMs > 0 && ms >= Take.endMs) {
      if (!Take.ended) {
        Take.ended = true;
        Take.pause();
        const cb: (() => void) | null = Take.onEnd;
        if (cb !== null) {
          cb();
        }
      }
      return;
    }
    const cb: ((ms: number) => void) | null = Take.onTick;
    if (cb !== null) {
      cb(ms);
    }
  }
}
