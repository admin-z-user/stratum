import { fileIo as fs } from '@kit.CoreFileKit';

/**
 * 面试录音：把麦克风那块 PCM 原样堆成一个 wav，存进应用沙箱。
 *
 * 只做三件事：开文件写头、边收边追加、收摊回填长度。
 * 题与题的落点不用时间戳，用「已经写进去的字节」——中间关过麦、切过打字，
 * 时间会断，字节不会断，按字节 seek 永远落在那一句开头。
 *
 * 每场 16k/16bit 单声道约 1.9MB/分钟，二十分钟三十来兆，只在本机，不出设备。
 */
export class Recorder {
  private static fd: number = -1;
  private static fname: string = '';
  private static dir: string = '';
  /** 已经落盘的音频字节（不含 44 字节头） */
  private static wrote: number = 0;
  /** 攒着还没写的零头：每 20ms 来一块，太碎，攒够 64KB 写一次 */
  private static pend: Uint8Array = new Uint8Array(0);
  private static on: boolean = false;

  /** 16k / 16bit / 单声道：一秒钟 32000 字节 */
  static readonly BPS: number = 32000;
  private static readonly FLUSH: number = 65536;

  static isOn(): boolean {
    return Recorder.on;
  }

  static fileName(): string {
    return Recorder.fname;
  }

  static path(): string {
    return Recorder.dir.length > 0 ? (Recorder.dir + '/' + Recorder.fname) : '';
  }

  /**
   * 开录。dir 传 filesDir 或 filesDir/rec。返回是否真的开起来了。
   * 同一时刻只有一场：上一场没停就先停掉，免得两个句柄写一个文件。
   */
  static start(dir: string): boolean {
    Recorder.stop();
    if (dir.length === 0) {
      return false;
    }
    Recorder.reset();
    const sub: string = Recorder.recRoot(dir);
    Recorder.dir = sub;
    try {
      if (!fs.accessSync(sub)) {
        fs.mkdirSync(sub, true);
      }
    } catch (e) {
      // 目录建不出来就别往下走：宁可这次面试不录，也不能让录音把面试拖崩
    }
    Recorder.fname = 'take_' + Date.now() + '.wav';
    try {
      const f: fs.File = fs.openSync(Recorder.path(),
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      Recorder.fd = f.fd;
      Recorder.on = true;
      // 先占住 44 字节头，收摊时回填真实长度
      fs.writeSync(Recorder.fd, Recorder.head(0).buffer);
      Recorder.wrote = 0;
      Recorder.pend = new Uint8Array(0);
      return true;
    } catch (e) {
      // open 已成功、写头失败时同样要关句柄并删掉空文件。
      Recorder.discard();
      return false;
    }
  }

  /** 来一块音频。攒够一整块再落盘，避免每 20ms 都碰一次文件 */
  static push(chunk: Uint8Array): void {
    if (!Recorder.on || Recorder.fd < 0 || chunk.length === 0) {
      return;
    }
    const merged: Uint8Array = new Uint8Array(Recorder.pend.length + chunk.length);
    merged.set(Recorder.pend, 0);
    merged.set(chunk, Recorder.pend.length);
    Recorder.pend = merged;
    while (Recorder.pend.length >= Recorder.FLUSH) {
      const piece: Uint8Array = Recorder.pend.slice(0, Recorder.FLUSH);
      if (!Recorder.write(piece)) {
        return;
      }
      Recorder.pend = Recorder.pend.slice(Recorder.FLUSH);
    }
  }

  /** 当前录音位置（字节）。题目的起止就记这个，不是墙上时间 */
  static mark(): number {
    return Recorder.wrote + Recorder.pend.length;
  }

  /** 收摊：把零头写完、回填头、关文件。返回文件名与总字节 */
  static stop(): AudioRecLike {
    const out: AudioRecLike = { file: '', bytes: 0 };
    if (!Recorder.on || Recorder.fd < 0) {
      if (Recorder.fd >= 0) {
        try {
          fs.closeSync(Recorder.fd);
        } catch (e) {
        }
      }
      Recorder.reset();
      return out;
    }
    // 先把待写数据取出：write 失败会直接收摊，但不能递归回到 stop 再写一次。
    const tail: Uint8Array = Recorder.pend;
    Recorder.pend = new Uint8Array(0);
    if (tail.length > 0) {
      Recorder.write(tail);
    }
    if (!Recorder.on || Recorder.fd < 0) {
      return out;
    }
    try {
      // 头里的两个长度只有在收摊时才知道，回去覆盖一次
      fs.writeSync(Recorder.fd, Recorder.head(Recorder.wrote).buffer, { offset: 0 });
    } catch (e) {
    }
    try {
      fs.closeSync(Recorder.fd);
    } catch (e) {
    }
    out.file = Recorder.fname;
    out.bytes = Recorder.wrote;
    Recorder.reset();
    return out;
  }

  /** 丢掉这一场：关文件、删掉，用在「不录了」和出错兜底 */
  static discard(): void {
    const p: string = Recorder.path();
    const hadFile: boolean = Recorder.on || Recorder.fd >= 0 || Recorder.fname.length > 0;
    Recorder.stop();
    if (hadFile && p.length > 0) {
      Recorder.remove(p);
    }
  }

  /** 删一个录音文件（传绝对路径）。删不掉不算错，顶多占点地方 */
  static remove(path: string): void {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (e) {
    }
  }

  /** 录音目录里所有 take_*.wav 的大小，设置页用来报占用 */
  static usage(dir: string): number {
    let total: number = 0;
    try {
      const sub: string = Recorder.recRoot(dir);
      if (!fs.accessSync(sub)) {
        return 0;
      }
      const names: string[] = fs.listFileSync(sub);
      for (let i = 0; i < names.length; i++) {
        try {
          const st: fs.Stat = fs.statSync(sub + '/' + names[i]);
          total += st.size;
        } catch (e) {
        }
      }
    } catch (e) {
      return total;
    }
    return total;
  }

  /** 清空所有录音。历史里那些条目会变成「没录到」，点回听会提示 */
  static clearAll(dir: string): void {
    Recorder.clearExcept(dir, '');
  }

  /** 清空录音但留一条：清空历史时「最近一次」那张脸还要能听 */
  static clearExcept(dir: string, keep: string): void {
    // 先停掉活动句柄，避免清目录时 readData 仍向已删除文件追加。
    if (Recorder.on || Recorder.fd >= 0) {
      Recorder.discard();
    }
    try {
      const sub: string = Recorder.recRoot(dir);
      if (!fs.accessSync(sub)) {
        return;
      }
      const names: string[] = fs.listFileSync(sub);
      for (let i = 0; i < names.length; i++) {
        const name: string = names[i];
        const wav: boolean = name.indexOf('take_') === 0 && name.endsWith('.wav');
        const partial: boolean = name.indexOf('take_') === 0 && name.endsWith('.wav.download');
        if (!wav && !partial) {
          continue;
        }
        if (keep.length > 0 && names[i] === keep) {
          continue;
        }
        Recorder.remove(sub + '/' + names[i]);
      }
    } catch (e) {
    }
  }

  /**
   * 只留最近 n 场：录音是重资产，历史留 20 条但录音留不了那么多。
   * 按文件名里的时间戳排序（名字就是 take_<毫秒>.wav），老的先删。
   */
  static keepLatest(dir: string, n: number): void {
    try {
      const sub: string = Recorder.recRoot(dir);
      if (!fs.accessSync(sub)) {
        return;
      }
      const names: string[] = fs.listFileSync(sub);
      const takes: string[] = [];
      for (let i = 0; i < names.length; i++) {
        if (names[i].indexOf('take_') === 0 && names[i].endsWith('.wav')) {
          takes.push(names[i]);
        }
      }
      takes.sort();
      const extra: number = takes.length - n;
      for (let i = 0; i < extra; i++) {
        Recorder.remove(sub + '/' + takes[i]);
      }
    } catch (e) {
    }
  }

  /** 调用方历史上有 filesDir 和 filesDir/rec 两种口径，统一归一到实际录音目录。 */
  private static recRoot(dir: string): string {
    let root: string = dir;
    while (root.length > 0 && root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    return root.endsWith('/rec') ? root : root + '/rec';
  }

  private static write(piece: Uint8Array): boolean {
    try {
      fs.writeSync(Recorder.fd, piece.buffer.slice(0, piece.length));
      Recorder.wrote += piece.length;
      return true;
    } catch (e) {
      // 写不进去（空间满、句柄被回收）：单向清理，不能再 write → stop → write。
      const p: string = Recorder.path();
      Recorder.on = false;
      Recorder.pend = new Uint8Array(0);
      const fd: number = Recorder.fd;
      Recorder.fd = -1;
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (closeErr) {
        }
      }
      Recorder.remove(p);
      return false;
    }
  }

  private static reset(): void {
    Recorder.fd = -1;
    Recorder.on = false;
    Recorder.fname = '';
    Recorder.dir = '';
    Recorder.wrote = 0;
    Recorder.pend = new Uint8Array(0);
  }

  /** 标准 PCM wav 头：44 字节 */
  private static head(dataLen: number): Uint8Array {
    const h: Uint8Array = new Uint8Array(44);
    const dv: DataView = new DataView(h.buffer);
    h[0] = 82; h[1] = 73; h[2] = 70; h[3] = 70;           // RIFF
    dv.setUint32(4, 36 + dataLen, true);
    h[8] = 87; h[9] = 65; h[10] = 86; h[11] = 69;         // WAVE
    h[12] = 102; h[13] = 109; h[14] = 116; h[15] = 32;    // fmt 
    dv.setUint32(16, 16, true);                            // fmt 块长
    dv.setUint16(20, 1, true);                             // PCM
    dv.setUint16(22, 1, true);                             // 单声道
    dv.setUint32(24, 16000, true);                         // 采样率
    dv.setUint32(28, 32000, true);                         // 字节率
    dv.setUint16(32, 2, true);                             // 块对齐
    dv.setUint16(34, 16, true);                            // 位深
    h[36] = 100; h[37] = 97; h[38] = 116; h[39] = 97;      // data
    dv.setUint32(40, dataLen, true);
    return h;
  }
}

/** stop() 的返回形状。ArkTS 不允许在 return 里现搓匿名对象类型，给个壳 */
export interface AudioRecLike {
  file: string;
  bytes: number;
}
