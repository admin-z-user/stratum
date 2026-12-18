import { http } from '@kit.NetworkKit';
import { ApiConfig } from './ApiConfig';
import { Cloud } from './Cloud';

interface Msg {
  role: string;
  content: string;
}

interface Choice {
  message: Msg;
  finish_reason: string;
}

interface Resp {
  choices: Choice[];
}

interface Body {
  model: string;
  temperature: number;
  max_tokens: number;
  stream: boolean;
  messages: Msg[];
}

/**
 * 一个最小的对话补全调用。面试判定和练习对话共用这一层。
 * 任何一环失败都往上抛，由调用方决定回退 —— 这里不做兜底。
 */
export class Chat {
  static async complete(system: string, user: string, maxTokens: number, temp: number = 0.2): Promise<string> {
    if (!Cloud.judgeReady()) {
      throw new Error('请检查模型开关和 HTTPS 地址');
    }
    const direct: boolean = ApiConfig.on();
    if (!direct && !Cloud.on()) {
      throw new Error('没有配置模型接口');
    }
    // 端侧没填 Key 时走自建后端转发：Key 只在服务器，包体里没有可提取的凭证
    if (!direct) {
      return await Cloud.chat(system, user, maxTokens, temp);
    }

    const base: string = ApiConfig.baseUrl();
    const trimmed: string = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    const url: string = trimmed + '/chat/completions';

    const msgs: Msg[] = [
      { role: 'system', content: system },
      { role: 'user', content: user }
    ];
    const payload: Body = {
      model: ApiConfig.model(),
      // 判定一律用 0，避免同一句话两次判出不同结论
      temperature: temp,
      max_tokens: maxTokens,
      stream: false,
      messages: msgs
    };
    const body: string = JSON.stringify(payload);

    const hdr: Record<string, string> = {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ' + ApiConfig.key()
    };

    const client: http.HttpRequest = http.createHttp();
    try {
      const resp: http.HttpResponse = await client.request(url, {
        method: http.RequestMethod.POST,
        header: hdr,
        extraData: body,
        connectTimeout: 15000,
        readTimeout: ApiConfig.timeout(),
        expectDataType: http.HttpDataType.STRING
      });

      if (resp.responseCode !== 200) {
        throw new Error('HTTP ' + resp.responseCode);
      }

      let txt: string = '';
      if (typeof resp.result === 'string') {
        txt = resp.result;
      } else {
        txt = JSON.stringify(resp.result);
      }

      const parsed: Resp = JSON.parse(txt) as Resp;
      if (parsed.choices.length === 0) {
        throw new Error('返回为空');
      }
      const out: string = parsed.choices[0].message.content;
      // 会思考的模型会把额度先花在 reasoning 上，正文可能是空的
      if (out === undefined || out === null || out.trim().length === 0) {
        throw new Error('没有拿到正文（' + parsed.choices[0].finish_reason + '）');
      }
      return out;
    } finally {
      try {
        client.destroy();
      } catch (e) {
        // 释放失败无所谓
      }
    }
  }
}
