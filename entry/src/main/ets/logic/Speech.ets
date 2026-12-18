import { textToSpeech } from '@kit.CoreSpeechKit';
import { BusinessError } from '@kit.BasicServicesKit';

/** 语音合成：首次创建期间保留最近一句，初始化成功后补播。 */
export class Speech {
  private static eng: textToSpeech.TextToSpeechEngine | null = null;
  private static ready: boolean = false;
  private static creating: Promise<textToSpeech.TextToSpeechEngine | null> | null = null;
  private static createGen: number = 0;
  private static speakGen: number = 0;
  private static pending: string = '';

  static init(): void {
    Speech.ensure();
  }

  private static ensure(): Promise<textToSpeech.TextToSpeechEngine | null> {
    if (Speech.ready && Speech.eng !== null) {
      return Promise.resolve(Speech.eng);
    }
    if (Speech.creating !== null) {
      return Speech.creating;
    }
    const gen: number = Speech.createGen + 1;
    Speech.createGen = gen;
    Speech.creating = new Promise<textToSpeech.TextToSpeechEngine | null>(
      (resolve: (engine: textToSpeech.TextToSpeechEngine | null) => void) => {
        let settled: boolean = false;
        const done = (engine: textToSpeech.TextToSpeechEngine | null): void => {
          if (!settled) {
            settled = true;
            resolve(engine);
          }
        };
        const timer: number = setTimeout(() => {
          if (gen === Speech.createGen) {
            Speech.creating = null;
          }
          done(null);
        }, 5000);
        const finish = (engine: textToSpeech.TextToSpeechEngine | null): void => {
          clearTimeout(timer);
          done(engine);
        };
        try {
          textToSpeech.createEngine({ language: 'zh-CN', online: 1, person: 0 },
            (err: BusinessError, engine: textToSpeech.TextToSpeechEngine) => {
              Speech.creating = null;
              if (gen !== Speech.createGen) {
                // release 后晚创建成功的引擎不属于任何页面，立即销毁。
                if (!err && engine !== undefined) {
                  Speech.shutdown(engine);
                }
                finish(null);
                return;
              }
              if (err || engine === undefined) {
                Speech.ready = false;
                Speech.eng = null;
                Speech.pending = '';
                finish(null);
                return;
              }
              Speech.eng = engine;
              Speech.ready = true;
              finish(engine);
            });
        } catch (e) {
          clearTimeout(timer);
          if (gen === Speech.createGen) {
            Speech.creating = null;
          }
          done(null);
        }
      });
    return Speech.creating;
  }

  static speak(text: string): void {
    if (text.length === 0) {
      Speech.stop();
      return;
    }
    // 连点换题时只念最新题，不把已经过期的题干排队念一遍。
    Speech.pending = text;
    const gen: number = Speech.speakGen + 1;
    Speech.speakGen = gen;
    Speech.ensure().then((engine: textToSpeech.TextToSpeechEngine | null) => {
      if (gen !== Speech.speakGen || engine === null || Speech.eng !== engine
        || Speech.pending.length === 0) {
        return;
      }
      const words: string = Speech.pending;
      Speech.pending = '';
      try {
        const params: textToSpeech.SpeakParams = {
          requestId: 'q' + Date.now() + '_' + gen,
          extraParams: {
            'speed': 1.0,
            'volume': 1.0,
            'pitch': 1.0,
            'isWait': false
          }
        };
        engine.speak(words, params);
      } catch (e) {
        // 念不出来就算了
      }
    }).catch(() => {
    });
  }

  /** 停止当前朗读并丢弃尚未补播的文本；引擎保留，下一句可直接复用。 */
  static stop(): void {
    Speech.speakGen += 1;
    Speech.pending = '';
    if (Speech.eng !== null) {
      try {
        Speech.eng.stop();
      } catch (e) {
      }
    }
  }

  /** 销毁合成引擎；创建中的晚成功回调也会销毁自己。 */
  static release(): void {
    Speech.stop();
    Speech.createGen += 1;
    Speech.creating = null;
    const engine: textToSpeech.TextToSpeechEngine | null = Speech.eng;
    Speech.eng = null;
    Speech.ready = false;
    if (engine !== null) {
      Speech.shutdown(engine);
    }
  }

  private static shutdown(engine: textToSpeech.TextToSpeechEngine): void {
    try {
      engine.shutdown();
    } catch (e) {
    }
  }
}
