import { speechRecognizer } from '@kit.CoreSpeechKit';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Recorder } from './Recorder';

/**
 * 语音层：麦克风录音 → 实时转成文字，另外报「有没有人在出声」。
 * 所有启动步骤都带 generation；离页或重新启动后，晚到的成功结果也必须释放。
 */
export class Voice {
  private static asr: speechRecognizer.SpeechRecognitionEngine | null = null;
  private static cap: audio.AudioCapturer | null = null;
  private static session: string = '';
  private static active: boolean = false;
  private static generation: number = 0;
  /** 上一次申请有没有真的拿到麦克风权限：出错时用来区分「没授权」和「引擎起不来」 */
  static permOk: boolean = false;
  /** 全时收音：一段收尾了立刻续一段，麦克风不断 */
  private static cont: boolean = false;
  /** 主动收摊中，这段收尾的回报要丢掉 */
  private static halting: boolean = true;
  private static buf: string = '';
  private static base: string = '';
  private static seg: string = '';
  /** 引擎只收 640 或 1280 字节一块，这里把录音块的零头攒起来 */
  private static pending: Uint8Array = new Uint8Array(0);
  private static onText: ((text: string, isFinal: boolean) => void) | null = null;
  private static onDone: ((err: string) => void) | null = null;
  private static onSound: ((loud: boolean, level: number) => void) | null = null;
  private static stopPromise: Promise<void> | null = null;
  private static stopResolve: (() => void) | null = null;
  private static stopTimer: number = -1;

  /** 说话的音量门槛。安静房间的本底噪声大概在 100~400。 */
  static readonly LOUD: number = 900;
  /** 送进引擎一块的字节数：16k 单声道 16bit 的 20ms 正好 640 字节 */
  static readonly CHUNK: number = 640;

  static isActive(): boolean {
    return Voice.active;
  }

  static isMicOn(): boolean {
    return Voice.cap !== null;
  }

  static setSoundListener(cb: ((loud: boolean, level: number) => void) | null): void {
    Voice.onSound = cb;
  }

  /** 换题时把上一句的残字清掉，别串到下一题里 */
  static clearBuf(): void {
    Voice.buf = '';
    Voice.base = '';
    Voice.seg = '';
  }

  /** 申请麦克风权限。拒绝或出错都返回 false。 */
  static async askPermission(ctx: common.UIAbilityContext): Promise<boolean> {
    const perms: Permissions[] = ['ohos.permission.MICROPHONE'];
    try {
      const at: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const res = await at.requestPermissionsFromUser(ctx, perms);
      return res.authResults.length > 0 && res.authResults[0] === 0;
    } catch (e) {
      return false;
    }
  }

  /** 建引擎是回调异步的：必须等回调落地再回答，否则首次进面试必被判成「起不了识别」 */
  private static ensureEngine(): Promise<boolean> {
    if (Voice.asr !== null) {
      return Promise.resolve(true);
    }
    return new Promise<boolean>((resolve: (v: boolean) => void) => {
      let settled: boolean = false;
      const finish = (ok: boolean): void => {
        if (!settled) {
          settled = true;
          resolve(ok);
        }
      };
      // 引擎回调万一不回来，三秒后按失败处理，页面退回打字，不吊死在这儿
      setTimeout(() => {
        finish(false);
      }, 3000);
      try {
        const extra: Record<string, Object> = {
          'locate': 'CN',
          'recognizerMode': 'short'
        };
        const params: speechRecognizer.CreateEngineParams = {
          language: 'zh-CN',
          online: 1,
          extraParams: extra
        };
        speechRecognizer.createEngine(params,
          (err: BusinessError, engine: speechRecognizer.SpeechRecognitionEngine) => {
            if (!err && engine !== undefined) {
              Voice.asr = engine;
              Voice.bind(engine);
              finish(true);
            } else {
              finish(false);
            }
          });
      } catch (e) {
        finish(false);
      }
    });
  }

  private static current(sessionId: string, activeOnly: boolean): boolean {
    return !Voice.halting && sessionId.length > 0 && sessionId === Voice.session
      && (!activeOnly || Voice.active);
  }

  private static bind(engine: speechRecognizer.SpeechRecognitionEngine): void {
    const listener: speechRecognizer.RecognitionListener = {
      onStart: (sessionId: string, eventMessage: string) => {
      },
      onEvent: (sessionId: string, eventCode: number, eventMessage: string) => {
      },
      onResult: (sessionId: string, result: speechRecognizer.SpeechRecognitionResult) => {
        // finish 等待最终文本时 active 仍为 true；旧 session 即使晚到也不能写进新答案。
        if (!Voice.current(sessionId, true) || result === undefined || result === null) {
          return;
        }
        const piece: string = result.result === undefined ? '' : result.result;
        if (piece.length > 0) {
          Voice.seg = piece;
          Voice.buf = Voice.base + Voice.seg;
        }
        const cb: ((text: string, isFinal: boolean) => void) | null = Voice.onText;
        if (cb !== null) {
          cb(Voice.buf, result.isFinal === true);
        }
      },
      onComplete: (sessionId: string, eventMessage: string) => {
        if (Voice.current(sessionId, false)) {
          Voice.endSegment('');
        }
      },
      onError: (sessionId: string, errorCode: number, errorMessage: string) => {
        if (Voice.current(sessionId, false)) {
          Voice.endSegment('识别失败（' + errorCode + '）');
        }
      }
    };
    try {
      engine.setListener(listener);
    } catch (e) {
    }
  }

  /** 全时收音。成功后麦克风一直开着，直到 halt()。 */
  static async begin(ctx: common.UIAbilityContext,
                     onText: (text: string, isFinal: boolean) => void,
                     onDone: (err: string) => void): Promise<boolean> {
    return Voice.launch(ctx, onText, onDone, true);
  }

  /** 练习页那边：一次一开，停下时把最后一段交回来 */
  static async start(ctx: common.UIAbilityContext,
                     onText: (text: string, isFinal: boolean) => void,
                     onDone: (err: string) => void): Promise<boolean> {
    return Voice.launch(ctx, onText, onDone, false);
  }

  private static async launch(ctx: common.UIAbilityContext,
                              onText: (text: string, isFinal: boolean) => void,
                              onDone: (err: string) => void, continuous: boolean): Promise<boolean> {
    // 先作废旧启动和旧会话，再记下本次 token。重复点开始时旧资源不会漏到新会话。
    Voice.halt();
    const gen: number = Voice.generation;
    Voice.halting = false;
    Voice.onText = onText;
    Voice.onDone = onDone;
    Voice.cont = continuous;
    Voice.clearBuf();

    const ok: boolean = await Voice.askPermission(ctx);
    if (gen !== Voice.generation || Voice.halting) {
      return false;
    }
    Voice.permOk = ok;
    if (!ok) {
      Voice.failStart(gen);
      return false;
    }

    const eng: boolean = await Voice.ensureEngine();
    if (gen !== Voice.generation || Voice.halting) {
      return false;
    }
    if (!eng || Voice.asr === null) {
      Voice.failStart(gen);
      return false;
    }

    const mic: boolean = await Voice.openMic(gen);
    if (gen !== Voice.generation || Voice.halting) {
      return false;
    }
    if (!mic || !Voice.openSegment(gen)) {
      Voice.failStart(gen);
      return false;
    }
    return true;
  }

  private static failStart(gen: number): void {
    if (gen !== Voice.generation) {
      return;
    }
    Voice.active = false;
    Voice.cont = false;
    Voice.session = '';
    Voice.pending = new Uint8Array(0);
    Voice.onText = null;
    Voice.onDone = null;
    Voice.closeMic();
  }

  /** 开一小段识别会话。麦克风已经在跑，这里只是把音频接上去 */
  private static openSegment(gen: number): boolean {
    if (gen !== Voice.generation || Voice.halting || Voice.asr === null || Voice.cap === null) {
      return false;
    }
    const sid: string = 's' + Date.now() + '_' + gen + '_' + Math.floor(Math.random() * 1000);
    Voice.session = sid;
    Voice.seg = '';
    Voice.pending = new Uint8Array(0);
    const startParams: speechRecognizer.StartParams = {
      sessionId: sid,
      audioInfo: {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16
      },
      extraParams: {
        'vadBegin': 3000,
        'vadEnd': 5000,
        'maxAudioDuration': 60000
      }
    };
    try {
      Voice.asr.startListening(startParams);
      Voice.active = true;
      return true;
    } catch (e) {
      Voice.active = false;
      if (Voice.session === sid) {
        Voice.session = '';
      }
      return false;
    }
  }

  /** 一段结束（静音收尾 / 出错）：全时收音就续下一段，否则收摊 */
  private static endSegment(err: string): void {
    Voice.active = false;
    if (Voice.halting) {
      Voice.settleStop();
      return;
    }
    Voice.base = Voice.buf;
    Voice.seg = '';
    const gen: number = Voice.generation;
    if (Voice.cont && err.length === 0 && Voice.openSegment(gen)) {
      return;
    }
    if (Voice.cont && err.length === 0) {
      err = '识别服务没能重新启动';
    }
    Voice.cont = false;
    Voice.session = '';
    Voice.closeMic();
    const cb: ((err: string) => void) | null = Voice.onDone;
    Voice.onText = null;
    Voice.onDone = null;
    if (cb !== null) {
      cb(err.length > 0 ? err : (Voice.buf.length > 0 ? '' : '没听清，再说一次'));
    }
    Voice.settleStop();
  }

  /** 录音：16k / 单声道 / 16bit，每块都喂给识别引擎，同时报一次电平 */
  private static openMic(gen: number): Promise<boolean> {
    if (Voice.cap !== null) {
      return Promise.resolve(gen === Voice.generation && !Voice.halting);
    }
    return new Promise<boolean>((resolve: (v: boolean) => void) => {
      let settled: boolean = false;
      const done = (ok: boolean): void => {
        if (!settled) {
          settled = true;
          resolve(ok);
        }
      };
      const stream: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const info: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      };
      try {
        audio.createAudioCapturer({ streamInfo: stream, capturerInfo: info },
          (err: BusinessError, cap: audio.AudioCapturer) => {
            if (err || cap === undefined) {
              if (cap !== undefined) {
                Voice.closeCap(cap);
              }
              done(false);
              return;
            }
            if (gen !== Voice.generation || Voice.halting) {
              // halt 可能发生在 createAudioCapturer 回调之前：晚成功也必须关掉这只麦克风。
              Voice.closeCap(cap);
              done(false);
              return;
            }
            Voice.cap = cap;
            try {
              cap.on('readData', (buffer: ArrayBuffer) => {
                if (gen === Voice.generation && !Voice.halting && Voice.cap === cap) {
                  Voice.feed(buffer);
                }
              });
            } catch (e) {
              Voice.closeCap(cap);
              if (Voice.cap === cap) {
                Voice.cap = null;
              }
              done(false);
              return;
            }
            cap.start().then(() => {
              if (gen !== Voice.generation || Voice.halting || Voice.cap !== cap) {
                Voice.closeCap(cap);
                done(false);
                return;
              }
              done(true);
            }).catch((e: BusinessError) => {
              Voice.closeCap(cap);
              if (Voice.cap === cap) {
                Voice.cap = null;
              }
              done(false);
            });
          });
      } catch (e) {
        done(false);
      }
    });
  }

  /** 每块音频：报电平（给页面抓开口时刻），正在收的那段就喂进去 */
  private static feed(buffer: ArrayBuffer): void {
    if (Recorder.isOn()) {
      Recorder.push(new Uint8Array(buffer));
    }
    const level: number = Voice.loudness(buffer);
    const sound: ((loud: boolean, level: number) => void) | null = Voice.onSound;
    if (sound !== null) {
      sound(level >= Voice.LOUD, level);
    }
    if (!Voice.active || Voice.asr === null || Voice.halting) {
      return;
    }
    Voice.pending = Voice.merge(Voice.pending, new Uint8Array(buffer));
    while (Voice.pending.length >= Voice.CHUNK) {
      const piece: Uint8Array = Voice.pending.slice(0, Voice.CHUNK);
      Voice.pending = Voice.pending.slice(Voice.CHUNK);
      try {
        Voice.asr.writeAudio(Voice.session, piece);
      } catch (e) {
      }
    }
  }

  private static merge(a: Uint8Array, b: Uint8Array): Uint8Array {
    const out: Uint8Array = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }

  /** 平均幅度。每 16 个采样取一个，够判「有人说话」也不费 CPU。 */
  private static loudness(buffer: ArrayBuffer): number {
    let sum: number = 0;
    let n: number = 0;
    try {
      const pcm: Int16Array = new Int16Array(buffer);
      for (let i = 0; i < pcm.length; i += 16) {
        const v: number = pcm[i];
        sum += v < 0 ? -v : v;
        n += 1;
      }
    } catch (e) {
      return 0;
    }
    return n > 0 ? Math.floor(sum / n) : 0;
  }

  private static closeCap(cap: audio.AudioCapturer): void {
    try {
      cap.off('readData');
    } catch (e) {
    }
    try {
      cap.stop();
    } catch (e) {
    }
    try {
      cap.release();
    } catch (e) {
    }
  }

  private static closeMic(): void {
    const cap: audio.AudioCapturer | null = Voice.cap;
    // 先摘全局引用，再停硬件：同步回调也不能把旧录音喂给新会话。
    Voice.cap = null;
    if (cap !== null) {
      Voice.closeCap(cap);
    }
  }

  /** 练习页的停：掐掉麦克风，等引擎把最后半句吐回来；1.5 秒无回调也必定返回。 */
  static async stop(): Promise<void> {
    if (Voice.stopPromise !== null) {
      return Voice.stopPromise;
    }
    Voice.generation += 1;
    Voice.halting = false;
    Voice.cont = false;
    Voice.closeMic();
    if (Voice.asr !== null && Voice.session.length > 0 && Voice.active) {
      const gen: number = Voice.generation;
      Voice.stopPromise = new Promise<void>((resolve: () => void) => {
        Voice.stopResolve = resolve;
        Voice.stopTimer = setTimeout(() => {
          if (gen !== Voice.generation) {
            return;
          }
          const cb: ((err: string) => void) | null = Voice.onDone;
          const text: string = Voice.buf;
          const sid: string = Voice.session;
          // 超时会话直接取消，之后到的 onComplete/onError 都因 token/session 失效被丢弃。
          Voice.halt();
          if (cb !== null) {
            cb(text.length > 0 ? '' : '没听清，再说一次');
          }
        }, 1500);
        try {
          if (Voice.asr !== null) {
            Voice.asr.finish(Voice.session);
          }
        } catch (e) {
          Voice.endSegment('');
        }
      });
      return Voice.stopPromise;
    }
    Voice.endSegment('');
  }

  private static settleStop(): void {
    if (Voice.stopTimer >= 0) {
      clearTimeout(Voice.stopTimer);
      Voice.stopTimer = -1;
    }
    const resolve: (() => void) | null = Voice.stopResolve;
    Voice.stopResolve = null;
    Voice.stopPromise = null;
    if (resolve !== null) {
      resolve();
    }
  }

  /** 彻底收摊：关麦克风、丢会话、丢回调。重复调用安全，也会取消启动中的异步步骤。 */
  static halt(): void {
    Voice.generation += 1;
    Voice.halting = true;
    Voice.cont = false;
    Voice.active = false;
    const engine: speechRecognizer.SpeechRecognitionEngine | null = Voice.asr;
    const sid: string = Voice.session;
    // 先清 session，cancel 若同步触发回调，也无法再进入 endSegment。
    Voice.session = '';
    if (engine !== null && sid.length > 0) {
      try {
        engine.cancel(sid);
      } catch (e) {
      }
    }
    Voice.closeMic();
    Voice.onText = null;
    Voice.onDone = null;
    Voice.pending = new Uint8Array(0);
    Voice.clearBuf();
    Voice.settleStop();
  }
}
