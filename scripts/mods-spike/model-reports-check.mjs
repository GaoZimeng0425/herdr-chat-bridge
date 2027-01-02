// model-effort-picker 01：在 node 里用假的 $ 驱动 Mods（register.js），看报到里带的当前模型与 effort。
// 不进 CI（JS），改 Mods 后手动跑：node scripts/mods-spike/model-reports-check.mjs
// 跑完即退（下面的等待都是固定次数）；通过时最后一行 OK。
import { register } from '../../mods/herdr-chat-bridge/hooks/register.js';
import assert from 'node:assert/strict';

const handlers = [];
register((name, a, b) => handlers.push({ name, door: typeof a === 'object' ? a.door : null, fn: typeof a === 'function' ? a : b }));

const posted = [];
let heartbeat = null;
let sessionModel = 'claude-opus-5-6';
let sid = 'sid-1';
const $ = {
  plugin: { root: '/fake/plugin', name: 'herdr-chat-bridge' },
  fs: { read: async () => JSON.stringify({ url: 'http://127.0.0.1:1/ingest', token: 't' }) },
  session: { id: async () => sid, model: async () => sessionModel },
  env: { get: async () => 't1' },
  clock: { every: (ms, fn) => { heartbeat = fn; return { cancel() {} }; } },
  http: { fetch: async (url, init) => { posted.push(JSON.parse(init.body)); return { status: 200 }; } },
};
const next = async (e) => e;
const handler = (name, door) => {
  const h = handlers.find((x) => x.name === name && (door === undefined || (x.door || []).includes(door)));
  assert.ok(h, '没有订阅 ' + name);
  return h.fn;
};
async function settle() { for (let i = 0; i < 50; i++) await new Promise((r) => setTimeout(r, 1)); }
const lastHello = () => posted.filter((p) => p.ev === 'hello').at(-1);
async function step(e) {
  const stream = async () => ({ next: async () => ({ done: true, value: {} }), return: async () => ({}) });
  for await (const chunk of handler('turn.step')($, e, stream)) void chunk;
  await settle();
}
async function commandRow(text) {
  await handler('session.append', 'command')($, { door: 'command', uuid: 'u', origin: {}, message: { type: 'user', content: text } }, next);
  await settle();
}

// 启动：第一声报到就带当前模型，还不知道 effort
await handler('session.start')($, {}, next);
await settle();
assert.equal(lastHello().model.id, 'claude-opus-5-6');
assert.equal(lastHello().effort, undefined);
const startedAt = lastHello().model.at;
// 没换：心跳报同一个时刻（时刻是看到它的时候，不是发送的时候）
await new Promise((r) => setTimeout(r, 5));
await heartbeat();
await settle();
assert.equal(lastHello().model.at, startedAt);
// 一次模型请求带来实际的 effort，立刻报
await step({ turnId: 'turn-1', index: 0, model: 'claude-opus-5-6', effort: 'high' });
assert.deepEqual([lastHello().effort.level, lastHello().effort.model], ['high', 'claude-opus-5-6']);
// 子代理的请求不算主会话的
await step({ turnId: 'turn-2', index: 0, model: 'claude-haiku-5-5', effort: 'low', agentId: 'a1' });
assert.equal(lastHello().effort.level, 'high');
// 空闲时换 effort：命令的输出行
await commandRow('<local-command-stdout>Set effort level to max (this session only): Maximum</local-command-stdout>');
assert.deepEqual([lastHello().effort.level, lastHello().effort.model], ['max', 'claude-opus-5-6']);
// 换模型：命令的行一落就重读，原模型的 effort 不再带
sessionModel = 'claude-sonnet-5-6';
await commandRow('<local-command-stdout>Set model to `Sonnet 5.6`</local-command-stdout>');
assert.equal(lastHello().model.id, 'claude-sonnet-5-6');
assert.equal(lastHello().effort, undefined);
// Claude 这一轮自己换了模型：请求上看到的盖过，心跳读到的会话模型没变就不盖回去
await step({ turnId: 'turn-3', index: 0, model: 'claude-haiku-5-5', effort: 'low' });
await heartbeat();
await settle();
assert.equal(lastHello().model.id, 'claude-haiku-5-5');
// /clear：新会话号的报到照样带着
sid = 'sid-2';
await heartbeat();
await settle();
assert.equal(lastHello().sid, 'sid-2');
assert.equal(lastHello().model.id, 'claude-haiku-5-5');
// 原样转发的回复行带的 effort 与会话记录一致：这一轮开始时的那一档，途中换了档也不变；下一轮才是新档
const responseRow = async () => {
  await handler('session.append', 'response')($, { door: 'response', uuid: 'r', origin: {}, message: { content: [] } }, next);
  await settle();
  return posted.filter((p) => p.ev === 'row' && p.door === 'response').at(-1);
};
await step({ turnId: 'turn-4', index: 0, model: 'claude-haiku-5-5', effort: 'low' });
await step({ turnId: 'turn-4', index: 1, model: 'claude-haiku-5-5', effort: 'high' });
assert.equal((await responseRow()).effort, 'low');
assert.equal(lastHello().effort.level, 'high'); // 当前值仍取这次请求实际带的
await step({ turnId: 'turn-5', index: 0, model: 'claude-haiku-5-5', effort: 'high' });
assert.equal((await responseRow()).effort, 'high');
console.log('OK');
