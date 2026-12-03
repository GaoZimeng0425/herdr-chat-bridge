// mods-live-channel 06：在 node 里用假的 $ 驱动 herdr-chat-bridge 的 Mods（register.js），看它真正发出去的上报。
// 用途：工具入参与结果的截断（MB 级的输出不经过上报通道）、工具卡片的上报形状。不进 CI（JS），改 Mods 后手动跑：
//   node scripts/mods-spike/tool-reports-check.mjs
// 通过时打印每条上报的事件名与字节数，最后一行 OK；任何一条断言不成立就以非零退出。
import { register } from '../../mods/herdr-chat-bridge/hooks/register.js';
import assert from 'node:assert/strict';

const handlers = [];
register((name, a, b) => handlers.push({ name, door: typeof a === 'object' ? a.door : null, fn: typeof a === 'function' ? a : b }));

const posted = [];
let heartbeat = null;
const $ = {
  plugin: { root: '/fake/plugin', name: 'herdr-chat-bridge' },
  fs: { read: async () => JSON.stringify({ url: 'http://127.0.0.1:1/ingest', token: 't' }) },
  session: { id: async () => 'sid-1' },
  env: { get: async () => 't1' },
  clock: { every: (ms, fn) => { heartbeat = fn; return { cancel() {} }; } },
  http: { fetch: async (url, init) => { posted.push(init.body); return { status: 200 }; } },
};
const next = async (e) => e;
async function fire(name, e, door) {
  const h = handlers.find((x) => x.name === name && (door === undefined || x.door === door || (Array.isArray(x.door) && x.door.includes(door))));
  assert.ok(h, '没有订阅 ' + name + (door ? '（' + door + ' 门）' : ''));
  // 真实事件带 door（数组门的钩子按它分派）；这里按门触发时补上
  return h.fn($, door !== undefined && e && e.door === undefined ? Object.assign({ door }, e) : e, next);
}
async function settle() { for (let i = 0; i < 50; i++) await new Promise((r) => setTimeout(r, 1)); }

const MB = 'x'.repeat(2 * 1024 * 1024);
await fire('session.start', {});
// 一次真正的工具调用：入参里有一个 2 MB 的字段
await fire('tool.call', { tool: 'Bash', tool_use_id: 'repl_1', command: 'seq 1 300000', description: '很长的输出', blob: MB });
// 键很多的入参：对象也只留前 20 项
const wide = {};
for (let i = 0; i < 5000; i++) wide['k' + i] = 'v'.repeat(100);
await fire('tool.call', { tool: 'mcp__x__y', tool_use_id: 'repl_w', nested: wide });
// 同一个调用号再来几次：只报一次
await fire('tool.call', { tool: 'Read', tool_use_id: 'repl_2', file_path: '/tmp/out.txt' });
await fire('tool.call', { tool: 'Read', tool_use_id: 'repl_2', file_path: '/tmp/out.txt', offset: 1000 });
// 引擎补写的合成行与它的结果（结果 2 MB，字符串与块数组两种形态）
await fire('session.append', { uuid: 'u-s1', origin: { kind: 'model', model: '<synthetic>' },
  message: { type: 'assistant', content: [{ type: 'tool_use', id: 'repl_1', name: 'Bash', input: { command: 'seq 1 300000', blob: MB } }] } }, 'response');
await fire('session.append', { uuid: 'u-r1', origin: { kind: 'tool', tool: 'Bash' },
  message: { type: 'user', content: [{ type: 'tool_result', tool_use_id: 'repl_1', content: MB, is_error: false }] } }, 'tool-result');
await fire('session.append', { uuid: 'u-r2', origin: { kind: 'tool', tool: 'Read' },
  message: { type: 'user', content: [{ type: 'tool_result', tool_use_id: 'repl_2', content: [{ type: 'text', text: MB }, { type: 'image', source: {} }], is_error: true }] } }, 'tool-result');
// 调用那一行已经落盘的调用号：之后来的 tool.call 不再报（不经 REPL 的环境里它先于 tool.call）
await fire('tool.call', { tool: 'Bash', tool_use_id: 'repl_1', command: 'seq 1 300000' });
// 心跳的 hello：只带还在跑的工具（repl_1 已落盘，repl_2 的调用行还没落）
await heartbeat();
await settle();

const reports = posted.map((body) => ({ body, json: JSON.parse(body) }));
for (const r of reports) console.log(r.json.ev.padEnd(9), String(r.body.length).padStart(6), 'B');
const tools = reports.filter((r) => r.json.ev === 'tool');
assert.deepEqual(tools.map((r) => r.json.tool.id), ['repl_1', 'repl_w', 'repl_2'], '同一个调用号只报一次、已落盘的不再报');
assert.equal(Object.keys(tools[1].json.tool.input.nested).length, 20, '对象只留前 20 项');
const beat = reports.filter((r) => r.json.ev === 'hello').pop();
assert.deepEqual(beat.json.blocks.map((b) => b.kind + ':' + b.tool.id), ['tool:repl_w', 'tool:repl_2'], '心跳只带还在跑的工具');
assert.equal(tools[0].json.tool.name, 'Bash');
assert.equal(tools[0].json.tool.input.description, '很长的输出');
assert.equal(tools[0].json.tool.input.blob.length, 1000, '入参的字符串截到 1000 字');
assert.equal(tools[0].json.tool.input.tool, undefined, '入参里不混进 tool / tool_use_id');
const synthetic = reports.find((r) => r.json.ev === 'append' && r.json.synthetic === true);
assert.ok(synthetic, '合成行带 synthetic');
assert.equal(synthetic.json.step, undefined, '合成行不带 step');
assert.equal(synthetic.json.message.content[0].input.blob.length, 1000);
const results = reports.filter((r) => r.json.ev === 'append' && r.json.message.type === 'user');
assert.equal(results.length, 2);
assert.deepEqual(results.map((r) => r.json.message.content[0].content.length), [2000, 2000], '结果截到 2000 字');
assert.equal(results[1].json.message.content[0].is_error, true);
assert.deepEqual(results[0].json.prompts, []);
// 旧路的上报（原样转发的行按自己的上限截，见 row-reports-check.mjs）
const biggest = Math.max(...reports.filter((r) => r.json.ev !== 'row').map((r) => r.body.length));
assert.ok(biggest < 8 * 1024, '最大的一条上报 ' + biggest + ' 字节');
assert.ok(reports.filter((r) => r.json.ev === 'row').every((r) => r.body.length < 70 * 1024), '原样转发的行：每个字符串截到 64K 字');
console.log('最大一条 ' + biggest + ' 字节（喂进去的入参与结果各 2 MB）');
console.log('OK');