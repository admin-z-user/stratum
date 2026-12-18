// Run with the DevEco Node runtime. Only system APIs are stubbed.
const fs = require('fs');
const path = require('path');
const assert = require('node:assert/strict');
const { test, beforeEach } = require('node:test');
const ts = require(process.env.TYPESCRIPT_PATH ||
  path.join(path.dirname(process.execPath), '../hvigor/hvigor/node_modules/typescript'));
const root = path.resolve(__dirname, '../entry/src/main/ets');
const values = new Map();
const prefs = {
  getSync: (key, fallback) => values.get(key) ?? fallback,
  putSync: (key, value) => values.set(key, value),
  flushSync: () => {},
  flush: async () => {}
};
const http = { RequestMethod: { GET: 'GET', POST: 'POST', DELETE: 'DELETE' }, HttpDataType: { STRING: 0 } };
const modules = {};
function load(name) {
  if (modules[name]) return modules[name];
  const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
  const js = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021
  }}).outputText;
  const out = modules[name] = {};
  new Function('exports', 'require', js)(out, id => id.startsWith('@kit') ? {
    http, preferences: { getPreferencesSync: () => prefs },
    util: { generateRandomUUID: () => require('crypto').randomUUID() }
  } : load(path.posix.join(path.posix.dirname(name), id)));
  return out;
}

const { TREE } = load('model/TreeData');
const { Store, Session } = load('logic/Store');
const { Engine } = load('logic/Engine');
const { LlmJudge } = load('logic/LlmJudge');
const { PracticeGen } = load('logic/PracticeGen');
const q = TREE[0].questions[0];
const weak = { nodeIdx: 0, nodeName: TREE[0].name, module: TREE[0].module,
  q: q.q, a: '原回答', verdict: 'fail' };
function record(ts, index = 0, level = 2) {
  const levels = TREE.map((_, i) => i === index ? level : 0);
  const frags = TREE.map((_, i) => i === index ? 'solid' : 'unmeasured');
  return { ts, asked: 1, deepest: level, cutName: '', levels, frags, sLv: levels, sFr: frags,
    tested: TREE.map((_, i) => i === index), weak: level === 0 ? [weak] : [] };
}
beforeEach(() => {
  values.clear();
  Store.init({});
  Session.states = [];
});
test('all reference answers pass, empty answers fail', () => {
  const questions = TREE.flatMap(n => n.questions);
  assert.equal(questions.length, 42);
  for (const item of questions) {
    assert.equal(Engine.score(item.ref, item).verdict, 2, item.q);
    assert.equal(Engine.score('', item).verdict, 0);
  }
});
test('offline, model fallback and practice use whole question rules', async () => {
  for (const answer of ['训练数据、概率、下一个词、没有核查、训练数据、概率、下一个词',
    '这个要看训练数据，因为它有时候会把两种看起来相似的规定搞混', '', q.ref]) {
    const local = Engine.score(answer, q);
    assert.deepEqual(await LlmJudge.judge(q, answer), local);
    assert.equal(local.points.length, q.keys.length);
    assert.equal((await PracticeGen.round(0, q.q, q.q, answer, [])).done, local.verdict === 2);
  }
});
test('reject incomplete, duplicate and punctuation-only model evidence', () => {
  const p = q.keys.map((_, i) => ({ i: i + 1, h: i ? 0 : 2, q: i ? '' : '。' }));
  const parse = points => LlmJudge.parse(q, JSON.stringify({ p: points }), '回答正文');
  assert.notEqual(parse(p)?.verdict, 2);
  p[0].q = '回答正文';
  assert.equal(parse(p).verdict, 2);
  assert.equal(parse([p[0]]), null);
  assert.equal(parse([p[0], p[0], ...p.slice(2)]), null);
});
test('deleting middle session preserves other measured nodes', () => {
  [record(11), record(12, 1), record(13, 2, 1)].forEach(r => {
    Store.save(r);
    Store.replaceMemos(r);
  });
  Store.removeHistory(12);
  assert.deepEqual(Store.memos().slice(0, 3).map(m => m.level), [2, 0, 1]);
});
test('weak answers track deletion, clearing and new failures', () => {
  Store.save(record(1, 0, 0));
  assert.equal(Store.weakList().length, 1);
  Store.markCleared(q.q, 0);
  assert.equal(Store.weakList().length, 0);
  Store.save(record(Date.now() + 10, 0, 0));
  assert.equal(Store.weakList().length, 1);
  Store.markCleared(q.q, 0);
  Store.clearHistory();
  assert.equal(Store.leafStates()[0][0], 0);
  const ts = Date.now() + 20;
  Store.save(record(ts, 0, 0));
  assert.equal(Store.weakList().length, 1);
  Store.removeHistory(ts);
  assert.equal(Store.weakList().length, 0);
});
test('remote string identity and recording survive round trip', () => {
  const g = Store.beginSync('syncing');
  const snapshot = Store.remoteSnapshot([record(123)], ['session-0001'], ['v7']);
  Store.mergeRemote(snapshot, g);
  assert.equal(Store.uidForTs(123), 'session-0001');
  Store.noteAudio(123, 'stored.wav');
  assert.equal(Store.audioKey('session-0001'), 'stored.wav');
});
test('invalid row cannot shift identity of next legacy record', () => {
  values.set('history_snapshot', JSON.stringify({ records: [{}, record(12)],
    meta: { uids: [101, 202], trees: ['v7', 'v7'] } }));
  assert.equal(Store.uidForTs(12), '202');
});

test('failed snapshot flush restores previous identity and records', t => {
  Store.save(record(301));
  const uid = Store.uidForTs(301);
  t.mock.method(prefs, 'flushSync', () => { throw new Error('disk full'); });
  assert.equal(Store.save(record(302)), false);
  assert.equal(Store.removeHistory(301), false);
  assert.equal(Store.clearHistory(), false);
  assert.equal(Store.uidForTs(301), uid);
  assert.deepEqual(Store.history().map(r => r.ts), [301]);
});

const { Cloud } = load('logic/Cloud');
function mockCloud(handler) {
  values.set('cloud_url', 'https://test.invalid');
  http.createHttp = () => ({
    async request(url, opt) {
      const result = await handler(new URL(url), opt.method, opt.extraData);
      return { responseCode: 200, result: JSON.stringify(result) };
    },
    destroy() {}
  });
}
test('local-only clear never becomes a cloud clear', async () => {
  Cloud.on();
  Store.save(record(303));
  Store.clearHistory();
  assert.equal(Store.clearSince(), 0);
  const requests = [];
  mockCloud((url, method) => {
    requests.push(method);
    return { items: [] };
  });
  await Cloud.sync([]);
  assert.deepEqual(requests, ['GET']);
});
test('cloud deletes win over stale copies and missing sessions upload once', async () => {
  for (const ts of [100, 200, 300, 400]) Store.save(record(ts));
  const first = Store.uidForTs(100), second = Store.uidForTs(200);
  const third = Store.uidForTs(300);
  const uploads = [];
  mockCloud((url, method, body) => {
    if (method === 'POST') {
      uploads.push(JSON.parse(body).record.ts);
      return { ok: true };
    }
    assert.ok(url.searchParams.get('known').includes(first));
    return { items: [], deleted: [second], present: [third], cleared_before: 100 };
  });
  const merged = await Cloud.sync(Store.history());
  assert.deepEqual(uploads, [400]);
  assert.deepEqual(merged.map(r => r.ts), [400, 300]);
});
test('failed cloud clear keeps original time and device for retry', async () => {
  const attempts = [];
  mockCloud((url, method) => {
    if (method === 'DELETE') {
      attempts.push(url.searchParams);
      if (attempts.length === 1) throw new Error('offline');
    }
    return { items: [] };
  });
  Cloud.on();
  Store.clearHistory();
  await new Promise(resolve => setImmediate(resolve));
  const before = Store.clearSince();
  assert.ok(before > 0);
  await Cloud.sync([]);
  assert.equal(Store.clearSince(), 0);
  assert.equal(attempts.length, 2);
  for (const params of attempts) {
    assert.equal(params.get('user_id'), Store.userId());
    assert.equal(params.get('before'), String(before));
  }
});
test('new remote measurements restore the home tree', () => {
  const remote = Store.remoteSnapshot([record(300, 1, 1), record(200)], ['aaa', 'bbb'], ['v7', 'v7']);
  Store.mergeRemote(remote, Store.beginSync('syncing'));
  assert.equal(Store.memoOf(0)?.level, 2);
  assert.equal(Store.memoOf(1)?.level, 1);
});
test('offline pending counts read each dataset once', t => {
  const items = TREE.flatMap((node, nodeIdx) => node.questions.map(question =>
    ({ ...weak, nodeIdx, q: question.q })));
  Store.save({ ...record(10), weak: items });
  Store.markCleared(q.q, 0);
  const get = t.mock.method(prefs, 'getSync');
  assert.equal(Store.pendingCounts().reduce((a, b) => a + b), 41);
  assert.equal(get.mock.callCount(), 2);
});

test('stable question identity survives rewording and never guesses a different question', () => {
  const ids = TREE.flatMap(node => node.questions.map(item => node.id + '.' + item.lv));
  assert.equal(new Set(ids).size, 42);
  Store.save(record(300, 0, 0));
  const previous = q.q;
  try {
    q.q = '修改后的题面';
    assert.equal(Store.weakList()[0].q, q.q);
    Store.markCleared(q.q, 0);
    q.q = '再次改写';
    assert.equal(Store.leafStates()[0][0], 2);
    assert.equal(PracticeGen.local(0, '不在题库中的题面', q.ref).done, false);
  } finally {
    q.q = previous;
  }
});

// Compile selected page methods without ArkUI markup, substituting platform callbacks.
function page(name, methods, bindings) {
  const lines = fs.readFileSync(path.join(root, 'pages', name + '.ets'), 'utf8').split(/\r?\n/);
  const body = methods.map(method => {
    const signature = new RegExp('^  (private )?(async )?' + method + '\\(');
    const start = lines.findIndex(line => signature.test(line));
    assert.ok(start >= 0, method);
    const end = lines.findIndex((line, i) => i > start && line === '  }');
    return lines.slice(start, end + 1).join('\n');
  }).join('\n');
  const js = ts.transpileModule('class Page {\n' + body + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2021 }
  }).outputText;
  return new Function(...Object.keys(bindings), js + ';return new Page()')(...Object.values(bindings));
}

test('hidden practice page releases waiting states and ignores late results', async () => {
  const pending = [];
  const slow = () => new Promise(resolve => pending.push(resolve));
  const p = page('Practice', ['onPageHide', 'onPageShow', 'submit', 'toggleRef', 'resetRef'],
    { Cloud, PracticeGen: { round: slow, refAnswer: slow }, Session });
  Object.assign(p, { answer: 'draft', stopVoice() {}, requestGen: 0, asked: 1,
    refText: '', refAsked: false, refOpen: false, refLoading: false, judgedA: 'previous' });
  const submit = p.submit();
  p.onPageHide();
  pending.shift()({ done: true });
  await submit;
  p.onPageShow();
  assert.equal(p.judging, false);
  assert.equal(p.answer, 'draft');
  assert.equal(p.asked, 1);
  const ref = p.toggleRef();
  p.onPageHide();
  p.onPageShow();
  pending.shift()({ text: 'late' });
  await ref;
  assert.equal(p.refText, '');
  assert.equal(p.refLoading, false);
  assert.equal(p.refAsked, false);
});

test('temporary hide stops microphone but preserves recording, segments and draft', () => {
  let stopped = 0, discarded = 0;
  const p = page('Measure', ['onPageHide', 'haltCapture', 'armTimer'], {
    Speech: { stop() {} },
    Voice: { setSoundListener() {}, halt() { stopped++; }, clearBuf() {} },
    Recorder: { isOn: () => true, discard() { discarded++; } }
  });
  Object.assign(p, { voiceGen: 0, recOn: true, micOn: true, segs: [1, 2], answer: 'draft',
    stopTick() {}, markQ() {} });
  p.onPageHide();
  p.armTimer();
  assert.equal(stopped, 1);
  assert.equal(discarded, 0);
  assert.equal(p.micOn, false);
  assert.deepEqual(p.segs, [1, 2]);
  assert.equal(p.answer, 'draft');
});

test('drain deadline settles queued and active answers exactly once', async () => {
  let release, timeout;
  const results = [];
  const p = page('Measure', ['enqueue', 'pump', 'runOne', 'isPending', 'drain'], {
    Engine, LlmJudge: { judge: () => new Promise(resolve => { release = resolve; }) },
    setTimeout: callback => { timeout = callback; }
  });
  Object.assign(p, { CONC: 1, queue: [], pending: [], running: 0, drained: null,
    settle: (task, score) => results.push([task.idx, score.verdict]) });
  for (const idx of [0, 1]) p.enqueue({ idx, q, a: q.ref });
  const drained = p.drain();
  timeout();
  await drained;
  release({ verdict: 0 });
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(results, [[0, 2], [1, 2]]);
});

test('home tree loads memo and pending counts without per-node parsing', t => {
  const p = page('Home', ['loadGhost'], { TREE, Store, ghostStates: () => TREE.map(() => ({})) });
  const items = TREE.flatMap((node, nodeIdx) => node.questions.map(question =>
    ({ ...weak, nodeIdx, q: question.q })));
  Store.save({ ...record(10), weak: items });
  Store.replaceMemos(record(10));
  Store.markCleared(q.q, 0);
  const parse = t.mock.method(JSON, 'parse');
  p.loadGhost();
  assert.equal(parse.mock.callCount(), 3);
  assert.equal(p.ghost[0].pending, 2);
});

const { Review } = load('logic/Review');
const { ApiConfig } = load('logic/ApiConfig');

test('all 42 questions have readable hints, short-answer limits and offline references', async () => {
  for (const [idx, node] of TREE.entries()) {
    for (const question of node.questions) {
      assert.equal(question.keys.length, question.hints.length, question.q);
      assert.ok(question.hints.every(h => h && !h.includes('/')));
      assert.equal((await PracticeGen.refAnswer(idx, question.q, '')).text, question.ref);
      assert.equal(Engine.score('不知道', question).verdict, 0);
      const first = await PracticeGen.round(idx, question.q, question.q, '不知道', []);
      const second = await PracticeGen.round(idx, question.q, first.next, '没想好', ['1']);
      const third = await PracticeGen.round(idx, question.q, second.next, '还是不知道', ['1','2']);
      assert.notEqual(first.next, second.next);
      for (const { next } of [first, second, third]) {
        assert.doesNotMatch(next, /参考答案|重点练习/);
        assert.ok(question.hints.every(h => !next.includes(h)), next);
      }
    }
  }
});

test('explicitly denying a keyword is not a positive match', () => {
  assert.equal(Engine.score('这个问题跟训练数据完全无关，模型百分之百不会编造内容，它说的每条政策都一定是真实存在的。', q).verdict, 0);
  assert.equal(Engine.score('这个回答不是因为训练数据，模型直接给出的退款政策总是正确的。', q).verdict, 0);
  assert.equal(Engine.score(q.ref, q).verdict, 2);
});

test('review separates empty, disjoint, partial and unchanged sessions', () => {
  const empty = { ...record(1), tested: TREE.map(() => false) };
  assert.equal(Review.count(empty), 0);
  assert.equal(Review.summary(empty), '未提交回答');
  assert.match(Review.summary(record(2, 0, 1)), /部分说清 1/);
  assert.match(Review.changes(record(3, 1), record(2))[0], /没有共同考点/);
  assert.match(Review.changes(record(3), record(2))[0], /表现相同/);
  assert.equal(Review.changes(record(3), record(2, 0, 0)).length, 2);
  const p = page('Result', ['buildReview', 'describe'], { Review, TREE, Store });
  p.buildReview(record(4, 0, 0));
  assert.equal(p.states[0].evidence[0].a, '原回答');
  assert.equal(p.states[1].evidence.length, 0);
});

test('no progress is recorded until the interview is saved', () => {
  const p = page('Measure', ['settle'], { Store, TREE });
  p.states = TREE.map(() => ({ level: 0, evidence: [] }));
  p.settle({ idx: 0, qIdx: 1, q, a: q.ref, seconds: 2 }, Engine.score(q.ref, q));
  assert.equal(Store.memoOf(0), null);
  const r = record(1);
  assert.equal(Store.save(r), true);
  Store.replaceMemos(r, TREE.map(() => 1));
  assert.deepEqual(Store.memoOf(0).asked, [1]);
  assert.deepEqual(Store.memoOf(1).asked, []);
});

test('editing a live draft invalidates late recognition and preserves text', async () => {
  let callback;
  const Voice = { setSoundListener() {}, halt() {}, begin: async (_, f) => { callback = f; return true; } };
  const p = page('Measure', ['startVoice', 'editDraft', 'haltCapture'], { Store, Voice });
  Object.assign(p, { voiceGen: 0, voiceMode: true, answer: '', curIdx: 0, segT0: -1,
    getUIContext: () => ({ getHostContext() {} }), stopTick() {}, startTick() {}, armTimer() {} });
  await p.startVoice();
  callback('杯子', false);
  p.editDraft();
  p.answer = '被子';
  callback('杯子很暖和', true);
  assert.equal(p.answer, '被子');
  assert.equal(p.micOn, false);
  assert.equal(p.paused, true);
});

test('guide dismissal persists and practice targets never inherit unrelated gaps', () => {
  const p = page('Home', ['dismissGuide'], { Store });
  p.dismissGuide();
  assert.equal(Store.bool('home_guide_seen', false), true);
  Session.choosePractice(0, q.q, ['训练数据/语料']);
  assert.deepEqual(Session.target.gaps, ['训练数据']);
  Session.choosePractice(1);
  assert.equal(Session.target.idx, 1);
  assert.deepEqual(Session.target.gaps, []);
  Session.startInterview();
  assert.equal(Session.target.question, '');
});

test('only HTTPS and loopback development endpoints are allowed', () => {
  for (const url of ['https://api.example.org/v2','http://127.0.0.1:8080']) assert.ok(ApiConfig.validUrl(url));
  for (const url of ['', 'http://example.org', 'http://localhost.example.org', 'https://a@b', 'file:///data']) {
    assert.equal(ApiConfig.validUrl(url), false);
  }
});

test('practice starts with a collapsed, immediately available reference and resets it on every change', async () => {
  const requests = [];
  const generated = '查不到酒店班车资料，为什么助手却报出了发车时间？';
  const p = page('Practice', ['skip', 'apply', 'toggleRef', 'resetRef'], {
    Cloud: { judgeReady: () => true }, PracticeGen: { another: async () => generated, refAnswer: async (idx, nail, a, variant) => {
      requests.push(variant);
      return { text: q.ref, err: '' };
    } }
  });
  Object.assign(p, { nodeIdx: 0, nail: q.q, cur: q.q, variant: q.q, seen: [q.q],
    stopVoice() {}, asked: 0, transcript: [], requestGen: 0 });
  p.resetRef();
  assert.equal(p.refOpen, false);
  await p.toggleRef();
  assert.equal(p.refOpen, true);
  assert.equal(p.refText, q.ref);
  await p.skip();
  assert.equal(p.asked, 0);
  assert.equal(p.nail, q.q);
  assert.equal(p.cur, generated);
  assert.equal(p.refOpen, false);
  assert.equal(p.refText, '');
  assert.deepEqual(requests, [q.q]);
  await p.toggleRef();
  assert.deepEqual(requests, [q.q, generated]);
  await p.toggleRef();
  assert.equal(p.refOpen, false);
  p.asked = 3;
  p.apply({ done: false, fresh: false, next: '请再试一次。' }, '没想好', p.cur);
  assert.equal(p.refOpen, false);
  assert.equal(p.refText, '');
  assert.equal(requests.length, 2);
});

test('practice never substitutes a bank question when AI is unavailable', async () => {
  const p = page('Practice', ['skip', 'resetRef'], { Cloud, PracticeGen });
  Object.assign(p, { nodeIdx: 0, nail: q.q, cur: q.q, variant: q.q, seen: [q.q], stopVoice() {},
    requestGen: 0, asked: 0, answer: 'draft', transcript: ['previous'] });
  await p.skip();
  assert.equal(p.cur, q.q);
  assert.equal(p.answer, 'draft');
  assert.match(p.switchError, /AI/);
  assert.equal(p.aiReady, false);
  assert.equal('variants' in q, false);
});

test('every practice skip requests AI through chat and only a new model question replaces the current one', async t => {
  t.mock.method(ApiConfig, 'key', () => '');
  const generated = '酒店并无免费接送服务，助手为什么给出了详细班次？';
  const another = '助手给出了一条并不存在的航线，为什么会这样？';
  const replies = [generated, generated.replace('？', '?'), '提示：看看答案？', '', new Error('offline'), another];
  const requests = [];
  values.set('ai_on', true);
  mockCloud((url, method, body) => {
    assert.equal(url.pathname, '/api/chat');
    assert.equal(method, 'POST');
    requests.push(JSON.parse(body));
    const content = replies.shift();
    if (content instanceof Error) throw content;
    return { content };
  });
  const p = page('Practice', ['skip', 'resetRef'], { Cloud, PracticeGen });
  Object.assign(p, { nodeIdx: 0, cur: q.q, nail: q.q, variant: q.q, seen: [q.q], stopVoice() {},
    requestGen: 0, asked: 0, transcript: [] });
  await p.skip();
  assert.equal(p.cur, generated);
  p.answer = 'draft';
  for (let i = 0; i < 4; i++) {
    await p.skip();
    assert.equal(p.cur, generated);
    assert.ok(p.switchError);
    assert.equal(p.answer, 'draft');
    assert.deepEqual(p.seen, [q.q, generated]);
  }
  await p.skip();
  assert.equal(p.cur, another);
  assert.equal(p.nail, q.q);
  assert.equal(p.answer, '');
  assert.equal(p.switchError, '');
  assert.equal(p.asked, 0);
  assert.equal(requests.length, 6);
  assert.ok(requests.slice(1).every(r => r.user.includes(q.q) && r.user.includes(generated)));
});

test('direct AI mode generates a new practice question per request and never uses the original reference for it', async t => {
  values.set('ai_on', true);
  t.mock.method(ApiConfig, 'key', () => 'fake-test-key');
  const sent = [];
  const responses = ['助手虚构出酒店地址，这种现象怎么解释？', '模型为什么给出了虚构的航班信息？'];
  t.mock.method(http, 'createHttp', () => ({
    async request(url, opt) {
      assert.ok(url.endsWith('/chat/completions'));
      sent.push(JSON.parse(opt.extraData));
      const content = responses[sent.length - 1];
      return { responseCode: 200, result: JSON.stringify({ choices: [{ message: { content } }] }) };
    },
    destroy() {}
  }));
  const seen = [q.q];
  for (const response of responses) {
    const next = await PracticeGen.another(0, q.q, seen);
    assert.equal(next, response);
    seen.push(next);
  }
  assert.equal(sent.length, 2);
  assert.ok(sent[1].messages[1].content.includes(responses[0]));
  values.set('ai_on', false);
  const ref = await PracticeGen.refAnswer(0, q.q, '', seen[1]);
  assert.equal(ref.text, '');
  assert.match(ref.err, /AI/);
});

test('repeated skip taps issue one request and leaving invalidates late questions', async () => {
  let release, calls = 0;
  const p = page('Practice', ['skip', 'resetRef', 'onPageHide', 'onPageShow'], {
    Cloud: { judgeReady: () => true }, PracticeGen: { another: () => new Promise(resolve => { release = resolve; calls++; }) }
  });
  Object.assign(p, { cur: q.q, nail: q.q, seen: [q.q], stopVoice() {}, requestGen: 0, asked: 0, answer: 'draft' });
  const request = p.skip();
  await p.skip();
  assert.equal(calls, 1);
  p.onPageHide();
  p.onPageShow();
  release('late');
  await request;
  assert.equal(p.cur, q.q);
  assert.equal(p.switching, false);
  assert.equal(p.asked, 0);
  assert.equal(p.answer, 'draft');
});

test('tree draws and targets only pending and cleared leaves', t => {
  global.ImageBitmap = class {};
  global.$r = name => name;
  let TreePainter;
  try {
    TreePainter = load('logic/TreePainter').TreePainter;
  } finally {
    delete global.ImageBitmap;
    delete global.$r;
  }
  const parts = [];
  t.mock.method(TreePainter, 'part', (_, kind) => parts.push(kind));
  const ctx = { save() {}, restore() {} };
  for (const chosen of [false, true]) {
    for (const status of [0, 1, 2]) TreePainter.drawLeaf(ctx, 0, status, status, chosen);
  }
  assert.deepEqual(parts, [5, 4, 5, 4]);
  const states = [{ reached: true }];
  const targets = TreePainter.tapTargets(states, false, [[0, 1, 2]]);
  assert.deepEqual(targets.slice(1), [1, 2].map(i => [...TreePainter.leafCenter(0, i), 0]));
  assert.equal(TreePainter.tapTargets(states, false, [[0, 0, 0]]).length, 1);
  assert.equal(TreePainter.tapTargets(states, true, [[2, 1, 2]]).length, 1);
});

test('back closes fruit details before leaving the selected branch', () => {
  for (const name of ['Home', 'Result']) {
    const p = page(name, ['onBackPress', 'zoom'], {});
    Object.assign(p, { focus: 5, sheetIdx: 5, returning: false, closeSheet() { this.sheetIdx = -1; } });
    assert.equal(p.onBackPress(), true);
    assert.equal(p.sheetIdx, -1);
    assert.equal(p.focus, 5);
    assert.equal(p.returning, false);
    assert.equal(p.onBackPress(), true);
    assert.equal(p.returning, true);
  }
});
