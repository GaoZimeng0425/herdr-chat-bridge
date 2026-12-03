// message-model 03：在 node 里用假的 $ 驱动 herdr-chat-bridge 的 Mods（register.js），看它原样转发的行（ev: 'row'）。
// 用途：一个 session.append 钩子的数组门订七个门；每行原样带 door / origin / uuid / agentId；图片块的 data 省略并标明、
// 超长文字截断并标明；子代理的片段 / 输入与以 / 开头的输入照报（0.11.0，带 agentId），子代理的片段不串进主会话的请求。
// 不进 CI（JS），改 Mods 后手动跑：
//   node scripts/mods-spike/row-reports-check.mjs
// 通过时最后一行 OK；任何一条断言不成立就以非零退出。
import { register } from '../../mods/herdr-chat-bridge/hooks/register.js';
import assert from 'node:assert/strict';

const handlers = [];
register((name, a, b) => handlers.push({ name, door: typeof a === 'object' ? a.door : null, fn: typeof a === 'function' ? a : b }));

const appendHooks = handlers.filter((h) => h.name === 'session.append');
assert.equal(appendHooks.length, 1, 'session.append 只该有一个钩子（数组门，01 实测不出「hook 被跳过」）');
assert.deepEqual(
  [...appendHooks[0].door].sort(),
  ['command', 'delivery', 'notice', 'prompt', 'queue', 'response', 'tool-result'],
  '数组门订的是这七个门（不订 attachment / hook-context / compaction：会被越过、留下提示行）'
);
assert.ok(!handlers.some((h) => h.name === 'session.compact'), '不订 session.compact（被越过，订了会在会话里留提示行）');

const posted = [];
let heartbeat = null;
const $ = {
  plugin: { root: '/fake/plugin', name: 'herdr-chat-bridge' },
  fs: { read: async () => JSON.stringify({ url: 'http://127.0.0.1:1/ingest', token: 't' }) },
  session: { id: async () => 'sid-1' },
  env: { get: async () => 't1' },
  clock: { every: (ms, fn) => { heartbeat = fn; return { cancel() {} }; } },
  http: { fetch: async (url, init) => { posted.push(JSON.parse(init.body)); return { status: 200 }; } },
};
const next = async (e) => e;
const append = (e) => appendHooks[0].fn($, e, next);
async function settle() { for (let i = 0; i < 50; i++) await new Promise((r) => setTimeout(r, 1)); }
const rows = () => posted.filter((p) => p.ev === 'row');

await handlers.find((h) => h.name === 'session.start').fn($, {}, next);

// 1) 助手行：原样带门、来源、编号；放行的事件不被改动
const assistant = { door: 'response', origin: { model: 'claude-opus-5-5' }, uuid: 'a1', message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: '好' }] } };
const passed = await append(assistant);
assert.equal(passed, assistant, 'next(e) 原样放行');
await settle();
assert.deepEqual(rows()[0], {
  ...rows()[0],
  ev: 'row', door: 'response', origin: { model: 'claude-opus-5-5' }, uuid: 'a1', agentId: null,
  message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: '好' }] },
});
assert.ok(!('clipped' in rows()[0]) || rows()[0].clipped.length === 0, '没处理过的行不标');

// 2) 粘贴的图片：data 省略并标明（留 media_type 与原长度），文字照旧
const data = 'A'.repeat(571576);
await append({ door: 'prompt', origin: { kind: 'human' }, uuid: 'u1', message: { type: 'user', role: 'user', content: [
  { type: 'text', text: '[Image #1] 看这张' },
  { type: 'image', source: { type: 'base64', media_type: 'image/png', data } },
] } });
await settle();
const img = rows().at(-1);
assert.equal(img.door, 'prompt');
assert.deepEqual(img.message.content[1].source, { type: 'base64', media_type: 'image/png', omitted: true, length: 571576 });
assert.equal(img.message.content[0].text, '[Image #1] 看这张');
assert.deepEqual(img.clipped, [{ path: 'content.1.source.data', length: 571576, omitted: true }]);
assert.ok(JSON.stringify(img).length < 2000, '图片数据不经过上报通道');

// 3) 工具结果里的图片（Poll 的 tool_result 内层）同样省略；超长文字截断并标明
const long = 'x'.repeat(200000);
await append({ door: 'tool-result', origin: {}, uuid: 'r1', message: { type: 'user', role: 'user', content: [
  { type: 'tool_result', tool_use_id: 'toolu_1', content: [{ type: 'text', text: long }, { type: 'image', source: { type: 'base64', media_type: 'image/png', data } }] },
] } });
await settle();
const tr = rows().at(-1);
const inner = tr.message.content[0].content;
assert.ok(inner[0].text.length < long.length && long.startsWith(inner[0].text), '超长文字截断（保留开头）');
assert.equal(inner[1].source.omitted, true);
assert.deepEqual(tr.clipped.map((c) => c.path).sort(), ['content.0.content.0.text', 'content.0.content.1.source.data']);
assert.equal(tr.clipped.find((c) => c.path.endsWith('.text')).length, 200000);

// 3b) 截断不劈开代理对（落单的半个 bridge 解不开）
const emoji = 'a'.repeat(65535) + '😀' + 'b'.repeat(10);
await append({ door: 'response', origin: {}, uuid: 'e1', message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: emoji }] } });
await settle();
const cut = rows().at(-1).message.content[0].text;
assert.equal(cut.length, 65535, '截在代理对前面');
assert.ok(!/[\ud800-\udbff]$/.test(cut));

// 4) 子代理的行也报（带 agentId）：挑不挑归 bridge 的投影层
await append({ door: 'response', origin: {}, uuid: 's1', agentId: 'agent-1', message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: '子代理' }] } });
// 5) 别的门：queue（不在文件里）、delivery（只有渲染文本）、command、notice 都原样报
for (const door of ['queue', 'delivery', 'command', 'notice']) {
  await append({ door, origin: { kind: 'engine' }, uuid: door + '-1', message: { type: 'user', role: 'user', content: door } });
}
await settle();
assert.equal(rows().find((r) => r.uuid === 's1').agentId, 'agent-1');
assert.deepEqual(rows().slice(-4).map((r) => r.door), ['queue', 'delivery', 'command', 'notice']);

// 6) response 门（message-model 04）：当前模型请求中的非合成主会话助手行带 step（供投影层按请求撤掉被这一行取代的进行中的块）；
//    合成行（<synthetic>）、子代理行与其它门不带 step
const turnStep = handlers.find((h) => h.name === 'turn.step').fn;
const drain = async (e, chunks) => { for await (const _ of turnStep($, e, async () => (async function* () { yield* chunks; })())) { /* drain */ } };
await drain({ turnId: 'turn-9', index: 2 }, [{ kind: 'text', index: 1, text: '嗯' }]);
// 子代理的请求（0.11.0）：片段照报、带 agentId 与它自己的请求，不动主会话的当前请求（st1 仍带 turn-9）
await drain({ turnId: 'sub-turn', index: 0, agentId: 'sub-1' }, [{ kind: 'thinking', index: 0, text: '' }, { kind: 'text', index: 1, text: '子片段' }]);
await heartbeat();
await settle();
const before = posted.filter((p) => p.ev === 'hello').at(-1).blocks;
assert.deepEqual(before.map((b) => b.kind + ':' + b.step.turn + ':' + b.agentId + ':' + b.text),
  ['text:turn-9:null:嗯', 'thinking:sub-turn:sub-1:', 'text:sub-turn:sub-1:子片段'], 'hello 的每块标 agentId，子代理的块按它自己的请求记');
const deltas = posted.filter((p) => p.ev === 'delta');
assert.deepEqual(deltas.find((d) => d.text === '嗯').agentId, null, '主会话的片段 agentId 为 null');
const subDelta = deltas.find((d) => d.text === '子片段');
assert.equal(subDelta.agentId, 'sub-1', '子代理的片段照报、带 agentId');
assert.deepEqual(subDelta.step, { turn: 'sub-turn', index: 0 }, '子代理的片段用它自己的请求');
await append({ door: 'response', origin: { model: 'claude-opus-5-5' }, uuid: 'st1', message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: '嗯' }] } });
await append({ door: 'response', origin: { model: '<synthetic>' }, uuid: 'st2', message: { type: 'assistant', role: 'assistant', content: [{ type: 'tool_use', id: 'repl_1', name: 'Bash', input: {} }] } });
await append({ door: 'response', origin: { model: 'claude-opus-5-5' }, uuid: 'st3', agentId: 'sub-1', message: { type: 'assistant', role: 'assistant', content: [{ type: 'text', text: '子' }] } });
await append({ door: 'prompt', origin: { kind: 'human' }, uuid: 'st4', message: { type: 'user', role: 'user', content: [{ type: 'text', text: '哈' }] } });
await settle();
assert.deepEqual(rows().find((r) => r.uuid === 'st1').step, { turn: 'turn-9', index: 2 }, '主会话非合成 response 门带 step');
assert.equal(rows().find((r) => r.uuid === 'st2').step, undefined, '合成行不带 step');
assert.equal(rows().find((r) => r.uuid === 'st3').step, undefined, '子代理行不带 step');
assert.equal(rows().find((r) => r.uuid === 'st4').step, undefined, '非 response 门不带 step');
// 主会话与子代理的行落盘后，各自取代的块都从心跳里剪掉（不然子代理的块一直挂到 turn_done）
await heartbeat();
await settle();
assert.deepEqual(posted.filter((p) => p.ev === 'hello').at(-1).blocks, [], '落盘的块（含子代理的）不再随心跳报');

// 6) prompt.submit（message-model 05）：带 turnId 的是回复进行中说的（queued: true），空闲时说的 queued: false
const submit = handlers.find((h) => h.name === 'prompt.submit').fn;
await submit($, { text: '回复中途说的', turnId: 'turn-9' }, next);
await submit($, { text: '空闲时说的' }, next);
// 0.11.0：子代理的输入、以 / 开头的输入也照报（是不是你说的话归投影层）；空白输入没有内容可转发，不报
await submit($, { text: '子代理的输入', agentId: 'sub-1' }, next);
await submit($, { text: '/compact' }, next);
await submit($, { text: '  \n' }, next);
await settle();
const prompts = posted.filter((p) => p.ev === 'prompt');
assert.equal(prompts.find((p) => p.text === '回复中途说的').queued, true, '带 turnId 的标 queued');
assert.equal(prompts.find((p) => p.text === '空闲时说的').queued, false, '不带 turnId 的 queued 为 false');
assert.equal(prompts.find((p) => p.text === '空闲时说的').agentId, null, '主会话的输入 agentId 为 null');
assert.equal(prompts.find((p) => p.text === '子代理的输入').agentId, 'sub-1', '子代理的输入照报、带 agentId');
assert.ok(prompts.some((p) => p.text === '/compact'), '以 / 开头的输入照报');
assert.ok(!prompts.some((p) => !p.text.trim()), '空白输入不报');

console.log(rows().map((r) => r.door + ' ' + JSON.stringify(r).length).join('\n'));
console.log('OK');