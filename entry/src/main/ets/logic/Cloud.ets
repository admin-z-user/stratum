import { Secret } from './Secret';
import { http } from '@kit.NetworkKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { Store } from './Store';
import { Recorder } from './Recorder';
import { ApiConfig } from './ApiConfig';
import { SessionRecord } from '../model/Types';
import { HistorySnapshot } from './Store';

interface CloudItem {
  client_uid: string;
  ts: number;
  tree_version: string;
  audio_key: string;
  record: SessionRecord;
}

interface PullResp {
  ok: boolean;
  count: number;
  items: CloudItem[];
  deleted?: string[];
  present?: string[];
  cleared_before?: number;
}

interface PushBody {
  client_uid: string;
  user_id: string;
  tree_version: string;
  record: SessionRecord;
}

interface ChatResp {
  ok: boolean;
  content: string;
}

interface UploadResp {
  ok: boolean;
  audio_key: string;
}

/**
 * 云端是加固而非依赖。userId 只是旧版开发接口的命名空间；
 * 正式身份由后端验证 Authorization 中的用户 JWT，客户端不伪造认证。
 */
export class Cloud {
  /** 默认留空：纯本地，不上传历史、文字或录音。 */
  private static readonly BASE: string = '';
  /** 共享 API_TOKEN，与用户 JWT 严格分开。 */
  private static readonly TOK: string = '';
  private static readonly TREE_VER: string = Store.TREE_VERSION;
  private static readonly AUDIO_LIMIT: number = 16 * 1024 * 1024;
  private static hooksReady: boolean = false;

  private static ensureHooks(): void {
    if (Cloud.hooksReady) {
      return;
    }
    Cloud.hooksReady = true;
    Store.setHistoryHooks((uid: string) => {
      if (!Cloud.on()) {
        return;
      }
      const g = Store.beginSync('deleting');
      Cloud.delete(uid).then((ok: boolean) => {
        if (ok) {
          Store.finishDelete(g, uid);
        }
        Store.finishSync(g);
      });
    }, () => {
      const g = Store.beginSync('clearing');
      Cloud.clear().then((ok: boolean) => {
        if (ok) {
          Store.finishClear(g);
        }
        Store.finishSync(g);
      });
    }, () => Cloud.on());
  }

  static baseUrl(): string {
    const v: string = Cloud.BASE.length > 0 ? Cloud.BASE : Store.str('cloud_url', '').trim();
    return v.endsWith('/') ? v.substring(0, v.length - 1) : v;
  }

  static token(): string {
    return Cloud.TOK.length > 0 ? Cloud.TOK : Store.str('cloud_token', '');
  }

  private static headers(): Record<string, string> {
    const h: Record<string, string> = {
      'Content-Type': 'application/json'
    };
    if (Cloud.token().length > 0) {
      h['X-API-Token'] = Cloud.token();
    }
    const jwt: string = Store.str('cloud_user_jwt', '').trim();
    if (jwt.length > 0) {
      h['Authorization'] = 'Bearer ' + jwt;
    }
    return h;
  }

  static userId(): string {
    return Store.userId();
  }

  static on(): boolean {
    Cloud.ensureHooks();
    return ApiConfig.validUrl(Cloud.baseUrl());
  }

  /** AI 总开关同时约束直连和后端代理，云地址不能绕过 ai_on。 */
  static judgeReady(): boolean {
    Cloud.ensureHooks();
    return Store.bool('ai_on', false) && (ApiConfig.key().length > 0 ? ApiConfig.ready() : (!Secret.unavailable && Cloud.on()));
  }

  private static async req(method: http.RequestMethod, path: string,
    body: string, ctype: string = 'application/json'): Promise<string> {
    if (!Cloud.on()) {
      throw new Error('没有配置后端地址');
    }
    const client: http.HttpRequest = http.createHttp();
    try {
      const hdr: Record<string, string> = Cloud.headers();
      hdr['Content-Type'] = ctype;
      const opt: http.HttpRequestOptions = {
        method: method, header: hdr, extraData: body,
        connectTimeout: 8000, readTimeout: path === '/api/chat' ? 50000 : 15000,
        maxLimit: 8 * 1024 * 1024,
        expectDataType: http.HttpDataType.STRING
      };
      const resp: http.HttpResponse = await client.request(Cloud.baseUrl() + path, opt);
      if (resp.responseCode < 200 || resp.responseCode >= 300) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
    } finally {
      try {
        client.destroy();
      } catch (e) {
      }
    }
  }

  static async chat(system: string, user: string, maxTokens: number, temp: number): Promise<string> {
    if (!Cloud.judgeReady()) {
      throw new Error('AI 未开启或后端不可用');
    }
    const body: string = JSON.stringify({ system: system, user: user,
      max_tokens: maxTokens, temperature: temp });
    const txt: string = await Cloud.req(http.RequestMethod.POST, '/api/chat', body);
    const resp: ChatResp = JSON.parse(txt) as ChatResp;
    if (resp.content === undefined || resp.content === null || resp.content.length === 0) {
      throw new Error('后端返回空正文');
    }
    return resp.content;
  }

  private static remoteItem(value: Object): CloudItem | null {
    if (typeof value !== 'object' || value === null || Array.isArray(value)) {
      return null;
    }
    const o: Record<string, Object> = value as Record<string, Object>;
    const rec: Object | undefined = o.record;
    if (typeof rec !== 'object' || rec === null || Array.isArray(rec)) {
      return null;
    }
    const uidValue: Object | undefined = o.client_uid;
    const treeValue: Object | undefined = o.tree_version;
    const uid: string = typeof uidValue === 'string' ? uidValue : '';
    const tree: string = typeof treeValue === 'string' ? treeValue : '';
    if (uid.length === 0 || tree !== Cloud.TREE_VER) {
      return null;
    }
    const tsValue: Object | undefined = o.ts;
    const keyValue: Object | undefined = o.audio_key;
    return { client_uid: uid, ts: typeof tsValue === 'number' ? tsValue : 0, tree_version: tree,
      audio_key: typeof keyValue === 'string' ? keyValue : '', record: rec as SessionRecord };
  }

  static async push(rec: SessionRecord): Promise<boolean> {
    if (!Cloud.on()) {
      return false;
    }
    const uid: string = Store.recordUid(rec);
    // 新建记录在 save 时生成随机 UUID；此回退只服务直接 push 的旧调用。
    const body: PushBody = { client_uid: uid, user_id: Cloud.userId(),
      tree_version: Store.treeVersion(rec), record: rec };
    try {
      await Cloud.req(http.RequestMethod.POST, '/api/sessions', JSON.stringify(body));
      return true;
    } catch (e) {
      return false;
    }
  }

  private static async pull(known: string[]): Promise<PullResp> {
    if (!Cloud.on()) {
      throw new Error('没有配置后端地址');
    }
    // 拉取失败必须抛给 sync，不能把本地记录冒充远端并复用旧身份。
    const q: string = '/api/sessions?user_id=' + encodeURIComponent(Cloud.userId()) + '&limit=20&known=' + encodeURIComponent(known.join(','));
    const txt: string = await Cloud.req(http.RequestMethod.GET, q, '');
    const parsed: PullResp = JSON.parse(txt) as PullResp;
    if (!Array.isArray(parsed.items)) {
      throw new Error('云端返回格式错误');
    }
    return parsed;
  }

  private static snapshot(parsed: PullResp): HistorySnapshot {
    const records: SessionRecord[] = [];
    const uids: string[] = [];
    const trees: string[] = [];
    const audioKeys: string[] = [];
    for (let i = 0; i < parsed.items.length; i++) {
      const item: CloudItem | null = Cloud.remoteItem(parsed.items[i] as Object);
      if (item !== null) {
        records.push(item.record);
        uids.push(item.client_uid);
        trees.push(item.tree_version);
        audioKeys.push(item.audio_key);
      }
    }
    return Store.remoteSnapshot(records, uids, trees, audioKeys);
  }

  /** 单删幂等。墓碑已经由 Store.removeHistory 持久化，断网也不会复活。 */
  static async delete(clientUid: string): Promise<boolean> {
    if (!Cloud.on() || clientUid.length === 0) {
      return false;
    }
    try {
      await Cloud.req(http.RequestMethod.DELETE,
        '/api/sessions/' + encodeURIComponent(clientUid) + '?user_id=' + encodeURIComponent(Cloud.userId()), '');
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 联调模式沿用设备命名空间，生产仍以 JWT 为准。重试只清理确认时已有的记录。 */
  static async clear(): Promise<boolean> {
    if (!Cloud.on()) {
      return false;
    }
    try {
      const before = Store.clearSince();
      if (before <= 0) {
        return false;
      }
      await Cloud.req(http.RequestMethod.DELETE, '/api/sessions?confirm=true&before=' + before +
        '&user_id=' + encodeURIComponent(Cloud.userId()), '');
      return true;
    } catch (e) {
      return false;
    }
  }

  /** 先完成未确认的删除，再拉取本机 ID 的删除状态，只补传云端缺少的记录。 */
  static async sync(local: SessionRecord[], recDir: string = ''): Promise<SessionRecord[]> {
    if (!Cloud.on()) {
      return local;
    }
    const g = Store.beginSync('syncing');
    try {
      if (Store.clearSince() > 0 && (!await Cloud.clear() || !Store.finishClear(g))) {
        throw new Error('云端清空待重试');
      }
      for (const mark of Store.deletedMarks()) {
        if (!Store.generationCurrent(g)) {
          return Store.history();
        }
        if (!await Cloud.delete(mark.uid) || !Store.finishDelete(g, mark.uid)) {
          throw new Error('云端删除待重试');
        }
      }
      const known = local.map((rec: SessionRecord) => Store.recordUid(rec));
      const response = await Cloud.pull(known);
      if (!Store.generationCurrent(g)) {
        return Store.history();
      }
      const deleted: string[] = Array.isArray(response.deleted) ? response.deleted : [];
      const present: string[] = Array.isArray(response.present) ? response.present : [];
      const before = typeof response.cleared_before === 'number' ? response.cleared_before : 0;
      for (let i = 0; i < local.length; i++) {
        if (!Store.generationCurrent(g)) {
          return Store.history();
        }
        const rec = local[i];
        const uid = known[i];
        if (deleted.indexOf(uid) >= 0 || rec.ts <= before) {
          if (!Store.removeHistory(rec.ts, false)) {
            throw new Error('本机删除失败');
          }
          if (recDir.length > 0 && rec.audio !== undefined) {
            Recorder.remove(recDir + '/' + rec.audio.file);
          }
        } else if (present.indexOf(uid) < 0 && !response.items.some((item: CloudItem) => item.client_uid === uid) &&
          !await Cloud.push(rec)) {
          throw new Error('存档上传待重试');
        }
      }
      return Store.mergeRemote(Cloud.snapshot(response), g);
    } finally {
      Store.finishSync(g);
    }
  }

  /** 只有用户明确开启 cloud_audio_consent=true 才读取并上传音频。 */
  static async uploadAudio(recDir: string, file: string, ts: number): Promise<boolean> {
    if (!Cloud.on() || file.length === 0 || !Store.bool('cloud_audio_consent', false)) {
      return false;
    }
    const uid: string = Store.recordUid({ ts: ts, deepest: 0, cutName: '', asked: 0,
      levels: [], frags: [], weak: [] });
    const previous: string = Store.audioKey(uid);
    if (previous.length > 0) {
      return true;
    }
    let f: fs.File | null = null;
    try {
      f = fs.openSync(recDir + '/' + file, fs.OpenMode.READ_ONLY);
      const size: number = fs.statSync(f.fd).size;
      if (size <= 0 || size > Cloud.AUDIO_LIMIT) {
        return false;
      }
      const buf: ArrayBuffer = new ArrayBuffer(size);
      if (await fs.read(f.fd, buf) !== size || !Store.bool('cloud_audio_consent', false) ||
        Store.uidForTs(ts) !== uid) {
        return false;
      }
      const client: http.HttpRequest = http.createHttp();
      try {
        const hdr: Record<string, string> = Cloud.headers();
        hdr['Content-Type'] = 'audio/wav';
        const opt: http.HttpRequestOptions = {
          method: http.RequestMethod.PUT, header: hdr, extraData: buf,
          connectTimeout: 10000, readTimeout: 60000,
          expectDataType: http.HttpDataType.STRING
        };
        const url: string = Cloud.baseUrl() + '/api/audio/' + encodeURIComponent(uid)
          + '?user_id=' + encodeURIComponent(Cloud.userId());
        const resp: http.HttpResponse = await client.request(url, opt);
        if (resp.responseCode < 200 || resp.responseCode >= 300) {
          return false;
        }
        const txt: string = typeof resp.result === 'string' ? resp.result : JSON.stringify(resp.result);
        const up: UploadResp = JSON.parse(txt) as UploadResp;
        if (up.audio_key !== undefined && up.audio_key.length > 0) {
          Store.noteAudio(ts, up.audio_key);
        }
        return true;
      } finally {
        try {
          client.destroy();
        } catch (e) {
        }
      }
    } catch (e) {
      return false;
    } finally {
      if (f !== null) {
        try {
          fs.closeSync(f);
        } catch (e) {
        }
      }
    }
  }

  /** 下载远端 WAV，以 UID 为资源名；写临时文件成功后才替换目标。 */
  static async downloadAudio(clientUid: string, targetPath: string): Promise<boolean> {
    if (!Cloud.on() || clientUid.length === 0 || targetPath.length === 0) {
      return false;
    }
    const client: http.HttpRequest = http.createHttp();
    const tmp: string = targetPath + '.download';
    try {
      const hdr: Record<string, string> = Cloud.headers();
      const opt: http.HttpRequestOptions = {
        method: http.RequestMethod.GET, header: hdr,
        connectTimeout: 10000, readTimeout: 60000,
        maxLimit: Cloud.AUDIO_LIMIT,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      };
      const resp: http.HttpResponse = await client.request(Cloud.baseUrl() + '/api/audio/'
        + encodeURIComponent(clientUid) + '?user_id=' + encodeURIComponent(Cloud.userId()), opt);
      if (resp.responseCode !== 200 || !(resp.result instanceof ArrayBuffer) || resp.result.byteLength === 0) {
        return false;
      }
      const f: fs.File = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      try {
        if (await fs.write(f.fd, resp.result) !== resp.result.byteLength) {
          throw new Error('录音写入不完整');
        }
      } finally {
        fs.closeSync(f);
      }
      fs.renameSync(tmp, targetPath);
      return true;
    } catch (e) {
      try {
        fs.unlinkSync(tmp);
      } catch (ignore) {
      }
      return false;
    } finally {
      try {
        client.destroy();
      } catch (e) {
      }
    }
  }
}
