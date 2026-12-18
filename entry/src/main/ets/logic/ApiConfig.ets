import { Secret } from './Secret';
import { Store } from './Store';

/**
 * 模型接口配置。
 *
 * 两种判定通路，优先级：直连 > 经自建后端 > 本地规则
 *   1. 直连：设置页填了地址/模型/Key，端侧直接请求上游（开发调试用）
 *   2. 经后端：未填 Key 但配置了云地址，请求 /api/chat 由服务端持有 Key 转发
 *      —— 正式发布走这条，Key 不进包体，反编译也拿不到
 *   3. 都没有：退回本地关键词规则
 *
 * 华为云 MaaS 三个值从哪来（控制台各有一处能直接抄）：
 *   1. API 地址 + 模型 ID——「在线推理」→ 模型列表「操作」列的「API调用」→「API调用说明」
 *   2. API Key——「管理与统计 > API Key 管理」→ 创建（创建后要等几分钟生效，只显示一次）
 *   兼容地址两个：https://api.modelarts-maas.com/openai/v1 或 https://api.modelarts-maas.com/v2
 */
export class ApiConfig {
  static baseUrl(): string {
    return Store.str('ai_url', 'https://api.modelarts-maas.com/v2');
  }

  static model(): string {
    return Store.str('ai_model', 'deepseek-v4.1-flash-1017');
  }

  /** 只来自设置页。发布版留空，判定走 /api/chat 由服务端持有 Key */
  static key(): string {
    return Secret.key();
  }

  static timeout(): number {
    return 40000;
  }

  /** 只表示直连三要素齐全，不读取 AI 开关。 */
  static validUrl(url: string): boolean {
    return /^https:\/\/[^\s/?#@]+(?:\/[^\s?#]*)?$/i.test(url) ||
      /^http:\/\/(?:127\.0\.0\.1|localhost)(?::[0-9]+)?(?:\/[^\s?#]*)?$/.test(url);
  }

  static ready(): boolean {
    return ApiConfig.key().length > 0
      && ApiConfig.validUrl(ApiConfig.baseUrl())
      && ApiConfig.model().length > 0;
  }

  /** 配好了并且开关打开了，才真的走模型 */
  static on(): boolean {
    return Store.bool('ai_on', false) && ApiConfig.ready();
  }

  /** 用户是否允许模型处理文本；直连与 Cloud 共用此总开关。 */
  static enabled(): boolean {
    return Store.bool('ai_on', false);
  }
}
