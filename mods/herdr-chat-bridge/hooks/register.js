// herdr-chat-bridge：把 Claude Code 会话里的内容实时报给 Mac 上的 HerdrChatBridge（mods-live-channel 02、04）。
//
// 只订阅、只往本机上报；每个事件原样 next(e) 放行，不改任何内容。手机发消息走另一条路（hc），不在这里。
// 报出去的只有会话里的内容：报到（hello：会话开始时一次、之后每隔 HEARTBEAT_MS 一次、任何一次上报失败之后的
// 第一次成功之前也补一声——都带着进行中各块的全文），模型正文与思考逐段（delta），助手记录落盘时
// （append：正文行与思考行——思考行决定消息编号，必须一起报），你发的一句话（prompt：prompt.submit 的原文）
// 与它那一行用户记录落盘时（append，prompt 门），一轮结束（turn_done，带上还在等落盘的输入），
// 一次工具调用开始执行（tool：tool.call 的真正工具名与截断过的入参——用户环境里模型调的是 REPL 外壳，
// 里面每次调用各报一条），工具调用那一行与工具结果那一行落盘时（append：response 门的 tool_use、
// tool-result 门的 tool_result；引擎补写的合成行带 synthetic，06）。
// 另有一份不是会话内容的清单：斜杠命令（commands：$.command.list() 的原样列表，每条说明截到 COMMAND_DESC_MAX 字）——
// 会话启动、换会话、bridge 换地址、清单内容变了（/reload-plugins 等）时各报一次，手机 `/` 面板的数据源。
// 还有账户用量（usage：session.measure 的 rateLimits 原样，5 小时 / 7 天窗口的已用百分比与重置时刻，session-info 03）——
// 每次 session.measure 都过一遍：窗口挪了（整 1 个点）立刻报，没挪最多每分钟重报一次刷新测得时刻；会话启动、换会话、bridge 换地址后用 $.session.usage() 补报一次。
// 不另起定时器（心跳只在还没补报成功时顺手再试）。
// 体积（06 定）：入参里每个字符串至多 INPUT_TEXT_MAX 字、结果至多 RESULT_TEXT_MAX 字——手机上只用得到预览，
// 完整内容走会话文件这条历史通道，MB 级的工具输出永远不经过这里。
//
// 原样转发行（row，message-model 03）：一个 session.append 钩子用数组门订 ROW_DOORS 七个门，每一行（含子代理的，带 agentId）
// 带着 door / origin / uuid 原样报给 bridge，不做任何挑选——这一行算什么、显不显示，归 bridge 的投影层。只做运输层的机械处理：
// 图片块的 data 省略、字符串超过 ROW_TEXT_MAX 字截断，都记进 clipped。上面那些旧路的上报（append / prompt / tool…）照旧，
// 新路切换（message-model 09）时删。
// 线上格式（v1）与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ModsReport.swift 的头注释里。
// 票 00 实测出来的硬要求（都会让上报悄悄失效，改之前先看 .scratch/mods-live-channel/issues/00-spike-premises.md）：
//   · session.append 按门匹配着订阅（否则会话里会多出一行「herdr-chat-bridge: its session.append hook was skipped」）；
//     只订 ROW_DOORS 这七个门——attachment / hook-context / compaction 三个门和 session.compact 事件会被内置安全插件越过，
//     订了同样留提示行（message-model 01 实测）；
//   · 读配置要懒加载：启动期就有事件，配置文件每次用到时重读（bridge 换端口不用重装）；
//   · 正文片段的上报不等待——等的话每段正文都要晚一个往返才到终端；
//   · 片段必须逐段 yield 往上透传，最后 return 结束值，否则吞掉模型输出；
//   · 带 agentId 的是子代理的请求与记录（带着主会话号报上来），一律不报；
//   · 流式路径上（turn.step）的上报一律不等回包：等的话模型请求会被 bridge 的快慢拖住；
//   · `$.command` 这类 `$` 上的命名空间不能当值读（`typeof $.command.list` 过不了官方 `claude plugin validate`：
//     「$.command is used as a value」），只能在调用处直接 `$.command.list()`，取不到就当没有；
//   · 心跳用 $.clock.every（实测间隔 5001–5003 毫秒，空闲、跑长工具、/clear 之后都照常）：bridge 重启后，
//     开着的会话靠它在一个间隔内重新被认出。

const REPORT_VERSION = 1;
const PLUGIN_VERSION = '0.9.0';
const TOKEN_HEADER = 'X-Herdr-Mods-Token';
// bridge 的地址与口令：Mac app 写在 Mods 目录里的生成文件
const CONFIG_FILE = 'endpoint.json';
// 心跳间隔：每次重读配置（bridge 换了端口也跟得上）、报一声 hello（带进行中各块的全文）
const HEARTBEAT_MS = 5000;
// 排着队还没发完的正文片段上限；超过就丢（这一段落盘后会被正式消息整条取代）
const PENDING_CHUNKS_MAX = 300;
// 等一条上报发完的最长时间：记录落盘、一轮结束不能被 bridge 拖住
const SEND_WAIT_MS = 2000;
// 块的种类在响应里的先后（与 bridge 同一条规则）：思考、正文、工具调用
const BLOCK_ORDER = { thinking: 0, text: 1, tool_use: 2 };
// 工具入参里每个字符串字段最多带多少字（一句话说明只用描述、命令或文件名，80 字以内）
const INPUT_TEXT_MAX = 1000;
// 工具结果最多带多少字（手机上的预览是 500 字）
const RESULT_TEXT_MAX = 2000;
// 入参往下截几层、数组与对象各留几项（入参是模型写的 JSON，形状不定）
const INPUT_DEPTH_MAX = 3;
const INPUT_ITEMS_MAX = 20;
// 原样转发的门（message-model 01 实测：数组门一次订这七个不出「hook 被跳过」）
const ROW_DOORS = ['prompt', 'response', 'tool-result', 'delivery', 'queue', 'command', 'notice'];
// 原样转发的行里每个字符串最多带多少字：超长的截断（保留开头）并记进 clipped。比 AI 正文、工具结果的常见长度大得多，
// 只防 MB 级的东西把上报撑爆（bridge 一次最多收 4 MiB）
const ROW_TEXT_MAX = 65536;
// 原样转发的行往下最多拷几层（更深的成 null 并标明；真实的行不到 10 层）
const ROW_DEPTH_MAX = 32;
// 斜杠命令清单里每条说明最多带多少字（面板只显示单行摘要，防超长 skill 说明撑大上报）
const COMMAND_DESC_MAX = 400;

// 模块级状态：同一会话的各个 hook 共享，模块重载时归零
let config = null;
// 上报串行发出：上一条发出（等到回包或失败）才发下一条，bridge 按到达顺序落地
let queue = Promise.resolve();
let pendingChunks = 0;
// 当前这次模型请求（turn.step 的 turnId 与序号）：同一请求的各行归一条消息
let currentStep = null;
let lastSid = null;
let lastTerm = null;
// 心跳定时器；session.start（含模块重载）时重起
let helloTimer = null;
// bridge 那头有没有这条会话：上一声 hello 发出去了才是 true；任何一次上报没发出去就回到 false——之后每条
// 上报之前都先排一声 hello，hello 没发成功之前别的上报不发（发了也是白发，还会让 bridge 先看到没有报到的增量）
let synced = false;
// 命令清单是否已同步给 bridge，以及上次上报的指纹（没变化时不重发；断连 / 换会话 / 列表变了再发）
let commandsSynced = false;
let lastCommandsHash = null;
// 账户用量是否已同步给 bridge，以及上次上报的指纹（同上：没变化时不重发）
let usageSynced = false;
let lastUsageHash = null;
let lastUsageAt = 0;
// 用量读数没变也每隔这么久重报一次：bridge 记的测得时刻跟着往前走，手机上「N 分钟前更新」不把数据说旧
const USAGE_REFRESH_MS = 60000;

// bridge 那头的登记全部作废（换地址、发失败、换会话）：报到、命令清单、用量都要重新补
function resetSyncState() {
  synced = false;
  commandsSynced = false;
  lastCommandsHash = null;
  usageSynced = false;
  lastUsageHash = null;
}
// 你发的每句话的编号：会话内递增，带上模块起来的时刻，模块重载后也不和之前的撞
const PROMPT_EPOCH = Date.now().toString(36);
let promptSeq = 0;
// 这一轮进行中的各块：「轮 / 请求序号 / 块下标」→ { step, block, kind, 到目前为止的全文 text }；
// 你发的还没落盘的话：「prompt/编号」→ { prompt, kind: 'user_input', text, queuedIn（回复进行中发的：那一轮的 turnId）}。
// 还在跑的工具：「tool/调用号」→ { kind: 'tool', tool: { id, name, input（截断过）} }。
// 落盘的块从这里剪掉（与 bridge 撤块的规则一致），一轮结束清空。没有 bridge（没配置）时也记着：
// bridge 中途才起来的话，第一声 hello 就能交出整块
const liveBlocks = new Map();
// 这一轮里调用那一行已经落盘的调用号：不经 REPL 的环境里它先于 tool.call，之后来的 tool.call 不再开卡。一轮结束清空
const landedTools = new Set();

async function readConfig($) {
  try {
    const root = $.plugin.root;
    const r = await $.fs.read(String(root).replace(/\/+$/, '') + '/' + CONFIG_FILE);
    const text = typeof r === 'string' ? r : r && typeof r.text === 'string' ? r.text : null;
    const parsed = text ? JSON.parse(text) : null;
    return parsed && parsed.url ? parsed : null;
  } catch (err) {
    return null;
  }
}

async function refreshConfig($) {
  const next = await readConfig($);
  const changed = (next ? next.url : null) !== (config ? config.url : null)
    || (next ? next.token : null) !== (config ? config.token : null);
  config = next;
  if (changed) {
    // bridge 重启会换随机端口并重写 endpoint.json：即使空闲心跳拿到 200，新 bridge 也还没有报到与命令清单
    resetSyncState();
  }
}

async function currentSessionId($) {
  try {
    const sid = await $.session.id();
    return typeof sid === 'string' ? sid : null;
  } catch (err) {
    return null;
  }
}

async function currentTerminal($) {
  try {
    const term = await $.env.get('HC_TERMINAL_ID');
    return typeof term === 'string' && term ? term : null;
  } catch (err) {
    return null;
  }
}

function pluginInfo($) {
  return { name: $.plugin.name, version: PLUGIN_VERSION };
}

function envelope(ev, extra) {
  return Object.assign(
    { v: REPORT_VERSION, sid: lastSid, term: lastTerm, agentId: null, t: Date.now(), ev: ev },
    extra || {}
  );
}

function blockKey(step, block) {
  return step.turn + '/' + step.index + '/' + block;
}

// hello 带的：进行中的各块，按开始的先后
function carriedBlocks() {
  return Array.from(liveBlocks.values()).map((b) => {
    if (b.kind === 'user_input') return { kind: 'user_input', prompt: b.prompt, text: b.text };
    if (b.kind === 'tool') return { kind: 'tool', tool: b.tool };
    return { step: { turn: b.step.turn, index: b.step.index }, block: b.block, kind: b.kind, text: b.text };
  });
}

function toolKey(id) {
  return 'tool/' + id;
}

// 截断过的入参：字符串截到 INPUT_TEXT_MAX 字，往下至多 INPUT_DEPTH_MAX 层（更深的成 null）、数组与对象各至多 INPUT_ITEMS_MAX 项
function clipInput(value, depth) {
  const level = depth || 0;
  if (typeof value === 'string') return value.length > INPUT_TEXT_MAX ? value.slice(0, INPUT_TEXT_MAX) : value;
  if (value === null || typeof value === 'number' || typeof value === 'boolean') return value;
  if (typeof value !== 'object' || level >= INPUT_DEPTH_MAX) return null;
  if (Array.isArray(value)) return value.slice(0, INPUT_ITEMS_MAX).map((item) => clipInput(item, level + 1));
  const out = {};
  for (const key of Object.keys(value).slice(0, INPUT_ITEMS_MAX)) out[key] = clipInput(value[key], level + 1);
  return out;
}

// 截断过的结果：字符串原样截；块数组取文字块用换行拼（与 bridge 的 resultText 同一条规则），图片等丢掉
function clipResult(content) {
  const text = typeof content === 'string' ? content : contentText(content);
  return text.length > RESULT_TEXT_MAX ? text.slice(0, RESULT_TEXT_MAX) : text;
}

// 不劈开 UTF-16 代理对的安全截断：落单的半个代理对 bridge 那头 JSON 解不开，整条上报会被拒
function clipSurrogateSafe(text, max) {
  if (text.length <= max) return text;
  const code = text.charCodeAt(max - 1);
  return text.slice(0, code >= 0xd800 && code <= 0xdbff ? max - 1 : max);
}

// 原样转发前的机械处理：拷一份，图片（base64 来源）的 data 省略、留格式与原长度；字符串超过 ROW_TEXT_MAX 截断。
// 处理过的地方记进 marks（{ path, length, omitted? }），bridge 只记日志、不参与投影
function clipRow(value, path, marks, depth) {
  if (typeof value === 'string') {
    if (value.length <= ROW_TEXT_MAX) return value;
    marks.push({ path: path, length: value.length });
    return clipSurrogateSafe(value, ROW_TEXT_MAX);
  }
  if (value === null || typeof value !== 'object') return value === undefined ? null : value;
  if (depth >= ROW_DEPTH_MAX) {
    marks.push({ path: path, length: 0, omitted: true });
    return null;
  }
  const at = (key) => (path ? path + '.' + key : String(key));
  if (Array.isArray(value)) return value.map((item, i) => clipRow(item, at(i), marks, depth + 1));
  const out = {};
  for (const key of Object.keys(value)) {
    if (key === 'data' && value.type === 'base64' && typeof value.data === 'string') {
      marks.push({ path: at(key), length: value.data.length, omitted: true });
      out.omitted = true;
      out.length = value.data.length;
      continue;
    }
    out[key] = clipRow(value[key], at(key), marks, depth + 1);
  }
  return out;
}

// tool.call 的入参：实测事件里入参字段与 tool / tool_use_id 平铺在一起（2.1.332，evidence/06-tool-calls.md）
function toolInput(e) {
  const input = {};
  for (const key of Object.keys(e)) {
    if (key !== 'tool' && key !== 'tool_use_id' && key !== 'agentId' && key !== 'turnId') input[key] = e[key];
  }
  return input;
}

// 助手记录里要报的块：正文、思考（签名不带）、加密的思考（只报类型）、工具调用（入参截断）。别的块认不出，整行不报
function reportedBlock(b) {
  if (!b) return null;
  if (b.type === 'thinking') return { type: 'thinking', thinking: b.thinking || '' };
  if (b.type === 'redacted_thinking') return { type: 'redacted_thinking' };
  if (b.type === 'text') return { type: 'text', text: b.text || '' };
  if (b.type === 'tool_use' && typeof b.id === 'string' && typeof b.name === 'string') {
    return { type: 'tool_use', id: b.id, name: b.name, input: clipInput(b.input || {}) };
  }
  return null;
}

function promptKey(id) {
  return 'prompt/' + id;
}

// 一行用户记录落的是哪几句话：原文完全对得上的那一句；对不上时，原文里依次包含的那几句（排队的几句被合成
// 一行落盘时——05 实测里排队的每句各落一行，没碰到合并，这是兜底）。都对不上（命令、技能展开出来的行）就
// 一句也不配——宁可那句话等这一轮结束时撤掉、重开会话再看，也不拿别人的行去撤它
function pendingPromptsFor(text) {
  const pending = Array.from(liveBlocks.values()).filter((b) => b.kind === 'user_input');
  const exact = pending.find((b) => b.text === text);
  if (exact) return [exact];
  let from = 0;
  const contained = [];
  for (const b of pending) {
    const at = b.text ? text.indexOf(b.text, from) : -1;
    if (at < 0) continue;
    contained.push(b);
    from = at + b.text.length;
  }
  return contained;
}

// 用户记录的 content 是块数组（请求携带的形态）：拿文字块拼出原文，用来和 prompt.submit 的原文对。
// 用换行拼：与 bridge 把这一行拼成文件形态的规则相同（LiveSessions.swift 的 userRecord），改一边要改另一边
function contentText(content) {
  if (typeof content === 'string') return content;
  if (!Array.isArray(content)) return '';
  return content.filter((b) => b && b.type === 'text' && typeof b.text === 'string').map((b) => b.text).join('\n');
}

function helloPayload($) {
  return envelope('hello', { plugin: pluginInfo($), blocks: carriedBlocks() });
}

async function post($, payload) {
  if (!config) return false;
  try {
    const r = await $.http.fetch(config.url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', [TOKEN_HEADER]: String(config.token || '') },
      body: JSON.stringify(payload),
    });
    return typeof r.status === 'number' ? r.status >= 200 && r.status < 300 : true;
  } catch (err) {
    // bridge 不在（ECONNREFUSED）、这一轮被打断（user-cancel）：丢这一条，不影响会话
    return false;
  }
}

// 发一条：hello 发出去 = bridge 那头有了这条会话；任何一条没发出去 = 没有了。bridge 重启会换端口，
// 发失败了就顺手把配置重读一遍（不等它）——否则正在输出的会话要到下一次心跳才换到新端口。
// 排在失败的 hello 后面的上报不发（队列是串行的，轮到它时 synced 还是 false）。
async function deliver($, payload) {
  if (payload.ev !== 'hello' && !synced) return false;
  const ok = await post($, payload);
  if (ok) {
    if (payload.ev === 'hello') synced = true;
    else if (payload.ev === 'commands') commandsSynced = true;
    else if (payload.ev === 'usage') usageSynced = true;
  } else {
    resetSyncState();
    refreshConfig($).catch(() => {});
  }
  return ok;
}

// 入队。wait = 等它发完再返回（最多 SEND_WAIT_MS 毫秒）——块落盘、一轮结束这类少量上报可以等，正文片段不等。
function send($, payload, wait) {
  const run = queue.then(() => deliver($, payload));
  queue = run.catch(() => {});
  if (!wait) return null;
  return Promise.race([run.catch(() => false), new Promise((resolve) => setTimeout(() => resolve(null), SEND_WAIT_MS))]);
}

// 会话号变了（刚启动、/clear、/resume）就先为新的会话号报个到。/clear 之后没有新的 session.start，
// 只能靠「每次请求开始时对一下会话号」发现。wait：等这一声发完再返回——在流式路径上（turn.step）不能等，
// 那里不等；先后次序由串行队列保证，不靠等。
async function syncSession($, wait) {
  const sid = await currentSessionId($);
  if (!sid || sid === lastSid) return false;
  lastSid = sid;
  lastTerm = await currentTerminal($);
  liveBlocks.clear();
  resetSyncState();
  await send($, helloPayload($), wait);
  syncCommands($, true).catch(() => {});
  syncUsage($, true).catch(() => {});
  return true;
}

// 上报当前会话的斜杠命令清单（$.command.list()，保留 Claude 原生顺序）。
// 仅在首次 / 断连恢复 / 换会话 / 清单内容有变化（如 /reload-plugins、/reload-skills、MCP 变更）时发送。
async function syncCommands($, force) {
  if (!config || !lastSid) return;
  let raw;
  try {
    raw = await $.command.list();
  } catch (err) {
    return;
  }
  if (!Array.isArray(raw)) return;
  const items = [];
  for (const c of raw) {
    if (!c || typeof c.name !== 'string' || !c.name) continue;
    const desc = typeof c.description === 'string' ? clipSurrogateSafe(c.description, COMMAND_DESC_MAX) : '';
    items.push({
      name: c.name,
      description: desc,
      source: typeof c.source === 'string' ? c.source : '',
    });
  }
  const hash = JSON.stringify(items);
  if (!force && commandsSynced && hash === lastCommandsHash) return;
  lastCommandsHash = hash;
  commandsSynced = false;
  await report($, 'commands', { commands: items }, false);
}

// 账户用量（session-info 03）：rateLimits 的每一项 { kind, percentUsed, resetsAt? } 原样报，认不出的项丢掉；
// 一项都没有（非订阅会话、还没有 API 响应）不报——bridge 手上那份不该被一个空读数清掉；但算「已同步」，心跳不为它反复读。
function usageLimits(rateLimits) {
  if (!Array.isArray(rateLimits)) return [];
  const limits = [];
  for (const w of rateLimits) {
    if (!w || typeof w.kind !== 'string' || !w.kind || typeof w.percentUsed !== 'number') continue;
    const hasReset = typeof w.resetsAt === 'string' && w.resetsAt !== '';
    limits.push(hasReset
      ? { kind: w.kind, percentUsed: w.percentUsed, resetsAt: w.resetsAt }
      : { kind: w.kind, percentUsed: w.percentUsed });
  }
  return limits;
}

async function reportUsage($, rateLimits, force) {
  if (!config || !lastSid) return;
  const limits = usageLimits(rateLimits);
  if (limits.length === 0) {
    usageSynced = true;
    return;
  }
  const hash = JSON.stringify(limits);
  const recent = Date.now() - lastUsageAt < USAGE_REFRESH_MS;
  if (!force && usageSynced && hash === lastUsageHash && recent) return;
  lastUsageHash = hash;
  lastUsageAt = Date.now();
  usageSynced = false;
  await report($, 'usage', { limits: limits }, false);
}

// 补报：读 $.session.usage()（不计 breakdown 时不花钱）。会话启动、换会话、bridge 换地址后各一次
async function syncUsage($, force) {
  let usage;
  try {
    usage = await $.session.usage();
  } catch (err) {
    return;
  }
  await reportUsage($, usage && usage.rateLimits, force);
}

// 入队一条事件上报：bridge 那头还没有这条会话的话，先补一声 hello 排在它前面
async function report($, ev, extra, wait) {
  if (!(await syncSession($, false)) && !synced) send($, helloPayload($), false);
  return send($, envelope(ev, extra), wait);
}

// 落盘的块从进行中的集合里剪掉：与 bridge 撤块同一条规则——思考行落盘只收思考的（正文还在往外流），
// 正文行落盘连思考的一起收，工具调用那一行连正文一起收；行里的每个工具调用收掉同一调用号的工具块。
// 合成行（step 为 null）只收它自己的工具块。不剪的话下一次心跳会把已经落盘的内容又报成新的块
function forgetLanded(step, message) {
  let frontier = -1;
  for (const b of message.content) {
    if (b && BLOCK_ORDER[b.type] !== undefined) frontier = Math.max(frontier, BLOCK_ORDER[b.type]);
    if (b && b.type === 'tool_use' && typeof b.id === 'string') {
      landedTools.add(b.id);
      liveBlocks.delete(toolKey(b.id));
    }
  }
  if (!step) return;
  for (const [key, b] of liveBlocks) {
    if (b.kind === 'user_input' || b.kind === 'tool') continue;
    if (b.step.turn === step.turn && b.step.index === step.index && BLOCK_ORDER[b.kind] <= frontier) liveBlocks.delete(key);
  }
}

// 一段正文或思考：先记进进行中的块，再上报入队，不等回包。思考片段可以是空串（Opus 5.5 / Sonnet 5.5 实测），
// 照样报：块要开起来，手机上显示「思考中」。排着队还没发完的片段有上限：bridge 很慢或积压时多出来的
// 片段丢掉（这一段落盘后会被正式消息整条取代）。配置没读到（没有 bridge 的地址）就不报，但照记。
function reportChunk($, chunk) {
  const step = currentStep;
  // 要补 hello 的话，它带的全文不含这一段（这一段后面单独报），否则 bridge 会把这一段发两遍
  if (config && !synced) send($, helloPayload($), false);
  const key = blockKey(step, chunk.index);
  const prev = liveBlocks.get(key);
  liveBlocks.set(key, {
    step: { turn: step.turn, index: step.index }, block: chunk.index, kind: chunk.kind, text: (prev ? prev.text : '') + (chunk.text || ''),
  });
  if (!config || pendingChunks >= PENDING_CHUNKS_MAX) return;
  pendingChunks += 1;
  send($, envelope('delta', {
    step: { turn: step.turn, index: step.index },
    block: chunk.index,
    kind: chunk.kind,
    text: chunk.text || '',
  }), false);
  queue.then(() => { pendingChunks -= 1; });
}

// 心跳：每次重读配置、对一下会话号，报一声 hello（带进行中各块的全文）。这一次出什么错都只丢这一声
function startHeartbeat($) {
  if (helloTimer) { try { helloTimer.cancel(); } catch (err) { /* 已经停了 */ } }
  helloTimer = $.clock.every(HEARTBEAT_MS, async function () {
    try {
      await refreshConfig($);
      // /clear、/resume 之后会话号变了，没有新的 session.start：心跳报的是新的那个
      const sid = await currentSessionId($);
      if (!sid) return;
      if (sid !== lastSid) {
        lastSid = sid;
        lastTerm = await currentTerminal($);
        liveBlocks.clear();
        resetSyncState();
      }
      send($, helloPayload($), false);
      await syncCommands($, false);
      // 用量没补报成功（bridge 刚换地址、上一次发失败）才再读一次；平时全靠 session.measure 推
      if (!usageSynced) await syncUsage($, false);
    } catch (err) {
      // 这一声算了，下一个间隔再来
    }
  });
}

// 原样转发一行：门、来源、行编号、子代理号照抄，message 只做机械处理。主会话非合成的 response 门另带当前模型请求
// （step，message-model 04：投影层按请求撤掉被这一行取代的进行中的块）。不等回包（先后由串行队列保证）
function forwardRow($, e) {
  const marks = [];
  const message = clipRow(e.message || {}, '', marks, 0);
  const synthetic = !!(e.origin && e.origin.model === '<synthetic>');
  const extra = { door: e.door, origin: e.origin || {}, uuid: e.uuid || null, agentId: e.agentId || null, message: message };
  if (e.door === 'response' && !e.agentId && !synthetic && currentStep) {
    extra.step = { turn: currentStep.turn, index: currentStep.index };
  }
  return report($, 'row', marks.length > 0 ? Object.assign(extra, { clipped: marks }) : extra, false);
}

// 一行记录存进去之前。只订 response 这一门，报助手记录里的正文块、思考块、加密的思考块（redacted_thinking）
// 与工具调用（06）：思考行先于正文落盘，消息编号取的是它的 uuid，不报的话手机上这条消息的编号会与文件对不上；
// redacted_thinking 同理（它可能是一行的头一种块），内容是加密的数据，bridge 用不上，只报个类型。
// 引擎补写的合成行（REPL 层里真正的工具调用，origin.model 是 <synthetic>）在文件里自成一条消息：带 synthetic、
// 不带 step（它不属于哪次请求）。REPL / Poll 外壳那一行照报——不出卡是 bridge 的归一化规则，与历史同一口径。
async function reportResponseRow($, e) {
  const message = e.message;
  const synthetic = !!(e.origin && e.origin.model === '<synthetic>');
  if (!e.agentId && (currentStep || synthetic) && message && message.type === 'assistant'
      && Array.isArray(message.content)) {
    const content = message.content.map(reportedBlock);
    if (content.every((b) => b !== null)) {
      const step = synthetic ? null : { turn: currentStep.turn, index: currentStep.index };
      // 要补 hello 的话它排在这一行前面、带着这一块（这一行落盘后 bridge 才撤它），与平时的先后一致。
      // 带工具调用的行不等回包：等的话每次调用都要多等一个往返（bridge 慢时最多 SEND_WAIT_MS）才开始执行
      const calls = content.some((b) => b.type === 'tool_use');
      await report($, 'append', Object.assign(
        synthetic ? { synthetic: true } : { step: step },
        { uuid: e.uuid, message: { type: 'assistant', role: 'assistant', content: content } }
      ), !calls);
      forgetLanded(step, message);
    }
  }
}

// 工具结果那一行存进去之前（tool-result 门，06）：只报 tool_result 块，结果截到 RESULT_TEXT_MAX 字。
// 不等回包（一轮里可能有很多次）。认不出调用号的结果（REPL 外壳、脚本的汇总）bridge 挂不上，照报无妨
async function reportToolResultRow($, e) {
  const message = e.message;
  if (!e.agentId && message && message.type === 'user' && Array.isArray(message.content)) {
    const content = message.content
      .filter((b) => b && b.type === 'tool_result' && typeof b.tool_use_id === 'string')
      .map((b) => ({ type: 'tool_result', tool_use_id: b.tool_use_id, content: clipResult(b.content), is_error: b.is_error === true }));
    if (content.length > 0) {
      await report($, 'append', { prompts: [], uuid: e.uuid, message: { type: 'user', role: 'user', content: content } }, false);
    }
  }
}

// 你那句话的用户记录存进去之前（prompt 门；排队时 queue 门那一条不落进文件，不订）。只报配得上话的：
// 落的是哪几句由这里定（bridge 按编号撤那几块），配不上的（命令等）不报。
async function reportPromptRow($, e) {
  const message = e.message;
  if (!e.agentId && message && message.type === 'user') {
    const landed = pendingPromptsFor(contentText(message.content));
    if (landed.length > 0) {
      for (const b of landed) liveBlocks.delete(promptKey(b.prompt));
      await report($, 'append', {
        prompts: landed.map((b) => b.prompt),
        uuid: e.uuid,
        message: { type: 'user', role: 'user', content: message.content },
      }, true);
    }
  }
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    try {
      await refreshConfig($);
      if (!(await syncSession($, true))) {
        await syncCommands($, true);
        await syncUsage($, true);
      }
    } catch (err) {
      // 上报出任何错都不能挡住会话
    }
    try {
      startHeartbeat($);
    } catch (err) {
      // 起不了心跳：实时内容照常报，只是 bridge 重启后要等下一次上报才重新认出
    }
    return next(e);
  });

  // 引擎测了一次会话用量（每轮结束、限额窗口挪动整 1 个点时）：限额窗口变了就报账户用量。只观察，不等回包
  on('session.measure', ($, e, next) => {
    try {
      // 每次测量都过一遍：窗口挪了立刻报，没挪则最多每 USAGE_REFRESH_MS 报一次（只为刷新测得时刻）
      reportUsage($, e.rateLimits, false).catch(() => {});
    } catch (err) {
      // 上报出任何错都不能挡住会话
    }
    return next(e);
  });

  // 一行记录存进去之前：一个钩子、数组门订七个门（ROW_DOORS）。先原样转发（新路，message-model 03），再按门走旧路的上报
  // （reportResponseRow / reportToolResultRow / reportPromptRow，09 删旧路时一起删）。
  // door / origin 要在 next(e) 之前取：next 的结果（留下的那一行）不带它们（01 实测）
  on('session.append', { door: ROW_DOORS }, async ($, e, next) => {
    try {
      if (config) await forwardRow($, e);
    } catch (err) {
      // 转发出任何错都不挡会话
    }
    try {
      if (e.door === 'response') await reportResponseRow($, e);
      else if (e.door === 'tool-result') await reportToolResultRow($, e);
      else if (e.door === 'prompt') await reportPromptRow($, e);
    } catch (err) {
      // 同上
    }
    return next(e);
  });

  // 一次工具调用开始执行（06）。用户环境里模型调的是 REPL 外壳，tool.call 报的是脚本里每一次真正的调用
  // （外壳本身不触发它，实测）；同一个调用号会来好几次（REPL 读超长输出时连着十几次 Read），只报第一次。
  // 不等回包：工具不能被 bridge 的快慢拖住。
  on('tool.call', async ($, e, next) => {
    try {
      const id = e && typeof e.tool_use_id === 'string' ? e.tool_use_id : '';
      const name = e && typeof e.tool === 'string' ? e.tool : '';
      if (!e.agentId && id && name && !liveBlocks.has(toolKey(id)) && !landedTools.has(id)) {
        const tool = { id: id, name: name, input: clipInput(toolInput(e)) };
        liveBlocks.set(toolKey(id), { kind: 'tool', tool: tool });
        if (config) await report($, 'tool', { tool: tool }, false);
      }
    } catch (err) {
      // 不挡工具
    }
    return next(e);
  });

  // 模型层的流：一次请求触发一次，begin → 每个片段 → done。handler 必须是 async generator。
  // 这段代码跑在模型输出的必经之路上：片段必须逐段 yield 往上透传、最后 return 结束值，上报出任何错
  // 都不能让它漏出去——否则吞掉的是模型的输出。
  on('turn.step', async function* ($, e, next) {
    // 带 agentId 的是子代理的请求：不报，原样透传
    const main = !e.agentId;
    // 先记下这次请求（上报里要用它归并行），再去读配置、对会话号——后两步出错了也不影响后面的片段上报
    if (main) currentStep = { turn: e.turnId, index: e.index };
    if (main) {
      try {
        await refreshConfig($);
        await syncSession($, false);
      } catch (err) {
        // 不挡请求
      }
    }
    const stream = await next(e);
    let finished = false;
    try {
      for (;;) {
        const step = await stream.next();
        if (step.done) {
          finished = true;
          return step.value;
        }
        const chunk = step.value;
        // 上报不等回包；它自己出错也只丢这一条
        if (main && chunk && (chunk.kind === 'text' || chunk.kind === 'thinking')) {
          try {
            reportChunk($, chunk);
          } catch (err) {
            // 丢这一条，不影响输出
          }
        }
        yield chunk;
      }
    } finally {
      // 上游不再要片段了（提前 return、抛错、break）：把下游也收掉，不留半开的流
      if (!finished) {
        try {
          await stream.return();
        } catch (err) {
          // 下游已经结束
        }
      }
    }
  });

  // 你发的一句话（手机上发的经 hc 敲进终端，和 Mac 上敲的是同一条路）。比那一行用户记录落盘早约 120–250 毫秒；
  // 回复进行中发的（排队，事件带着那一轮的 turnId）要等这一轮结束才落盘。以 / 开头的是命令（不一定落成一句话），不报。
  on('prompt.submit', async ($, e, next) => {
    try {
      const text = typeof e.text === 'string' ? e.text : '';
      if (!e.agentId && text.trim() && !text.trim().startsWith('/')) {
        promptSeq += 1;
        const id = PROMPT_EPOCH + '-' + promptSeq;
        // 先对会话号（可能是新的），再记块：换了会话号会清掉进行中的块
        await syncSession($, false);
        // queuedIn：回复进行中发的（事件带着那一轮的 turnId）——排队，留到落盘
        liveBlocks.set(promptKey(id), { prompt: id, kind: 'user_input', text: text, queuedIn: e.turnId || null });
        // queued（0.7.0，message-model 05）：事件带着 turnId = 回复进行中说的，新路据此出「等待中」占位
        if (config) await report($, 'prompt', { prompt: id, text: text, queued: !!e.turnId }, false);
      }
    } catch (err) {
      // 不挡你的输入
    }
    return next(e);
  });

  on('turn.complete', async ($, e, next) => {
    try {
      if (!e.agentId) {
        // 回复进行中发的话（排队）要等它前面的几轮都结束才落盘：一律留着，直到落盘——同一轮里排了两句时，
        // 第二句要跨过第一句那一轮（05 评审指出，p05q2 实测）。别的（没落盘的半截、没排队却没配上记录的输入）都丢
        const waiting = [];
        landedTools.clear();
        for (const [key, b] of liveBlocks) {
          if (b.kind === 'user_input' && b.queuedIn) waiting.push(b.prompt);
          else liveBlocks.delete(key);
        }
        // 还没为任何会话号报过到（比如这一轮早于 session.start）：没有会话号的上报 bridge 认不出，不报
        if (lastSid) {
          // bridge 那头还没有这条会话的话先补一声 hello：bridge 先把进行中的块对齐，再由 turn_done 收掉这一轮
          if (!synced) send($, helloPayload($), false);
          await send($, envelope('turn_done', { aborted: !!e.isAborted, prompts: waiting }), true);
        }
      }
    } catch (err) {
      // 不挡会话
    }
    return next(e);
  });
}