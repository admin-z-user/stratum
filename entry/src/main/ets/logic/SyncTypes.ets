/** 云同步的状态机。业务 SessionRecord 不含这些端侧字段，兼容 Measure / Result。 */
export type SyncPhase = 'idle' | 'syncing' | 'deleting' | 'clearing';

/** 一次用户操作一个代次；旧异步结果不能覆盖较新的本地操作。 */
export interface SyncGeneration {
  seq: number;
  phase: SyncPhase;
  owner: string;
}

export interface DeleteMark {
  uid: string;
  ts: number;
}
