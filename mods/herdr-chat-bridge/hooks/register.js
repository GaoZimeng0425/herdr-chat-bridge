// herdr-chat-bridge：把 Claude Code 会话里的内容实时报给 Mac 上的 HerdrChatBridge（mods-live-channel 02、04）。
//
// 只订阅、只往本机上报；每个事件原样 next(e) 放行，不改任何内容。手机发消息走另一条路（hc），不在这里。
// 报出去的只有会话里的内容：报到（hello：会话开始时一次、之后每隔 HEARTBEAT_MS 一次、任何一次上报失败之后的
// 第一次成功之前也补一声——都带着进行中各块的全文），模型正文与思考逐段（delta），一行记录存进会话之前原样转发
// （row，见下），输入的一句话（prompt：prompt.submit 的原文，带不带 turnId），一轮结束（turn_done），
// 一次工具调用开始执行（tool：tool.call 的真正工具名与截断过的入参——用户环境里模型调的是 REPL 外壳，
// 里面每次调用各报一条）。这一行算什么、怎么显示，一律归 bridge 的投影层，这里不做判断。
// 0.11.0（message-model 09）起不做任何语义过滤：子代理的片段 / 工具 / 输入、以 / 开头的输入也照报，片段、工具、输入
// 与 hello 的每块都带 agentId（主会话为 null）——要不要显示归投影层。只剩运输层的取舍：空白输入没有内容可转发，不报。
// 当前模型与 effort（0.12.0，model-effort-picker 01）跟着 hello 走：{ model: { id, at }, effort: { level, model, at } }，
// at = 看到它的时刻。来源：$.session.model()（会话开始、心跳、命令的行落下之后）、每次主会话请求实际带的 model / effort
// （turn.step）、换档命令的输出行。变了就立刻再报一声 hello。不订 classic.SessionStart / classic.PostModelSwitch：
// 内置安全插件越过 user 层 Mods 的 classic 事件（2027-01-02 在 2.1.358 上实测）。
// 0.13.0（model-effort-picker 03）：换模型的 PreModelSwitch / PostModelSwitch 是 hooks.json 里的命令钩子
// （hooks/model-switch.sh），不在本模块里——这两个事件经 Mods 收不到。
// 0.14.0（model-effort-picker 04）：设了 CLAUDE_CODE_EFFORT_LEVEL 时 hello 另带 effortLock——换档不会在这个会话里生效，
// 回复中手机看不到命令的输出行，bridge 靠这一项如实说没换成。
// 0.15.0：原样转发的行带的 effort 改为这一轮开始时的值（与会话记录一致），不再是当次请求的。
// 另有一份不是会话内容的清单：斜杠命令（commands：$.command.list() 的原样列表，每条说明截到 COMMAND_DESC_MAX 字）——
// 会话启动、换会话、bridge 换地址、清单内容变了（/reload-plugins 等）时各报一次，手机 `/` 面板的数据源。
// 还有账户用量（usage：session.measure 的 rateLimits 原样，5 小时 / 7 天窗口的已用百分比与重置时刻，session-info 03）——
// 每次 session.measure 都过一遍：窗口挪了（整 1 个点）立刻报，没挪最多每分钟重报一次刷新测得时刻；会话启动、换会话、bridge 换地址后用 $.session.usage() 补报一次。
// 不另起定时器（心跳只在还没补报成功时顺手再试）。
// 体积（06 定）：工具入参里每个字符串至多 INPUT_TEXT_MAX 字（只用来算一句话说明）。
//
// 原样转发行（row，message-model 03）：一个 session.append 钩子用数组门订 ROW_DOORS 七个门，每一行（含子代理的，带 agentId）
// 带着 door / origin / uuid 原样报给 bridge，不做任何挑选——这一行算什么、显不显示，归 bridge 的投影层。只做运输层的机械处理：
// 图片块的 data 省略、字符串超过 ROW_TEXT_MAX 字截断，都记进 clipped。
// 0.10.0（message-model 09）删掉了旧路的逐类行上报（append）与 hello 里还没落盘的输入（user_input）：你说的话的占位改由投影层出。
// 线上格式（v1）与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ModsReport.swift 的头注释里。
// 票 00 实测出来的硬要求（都会让上报悄悄失效，改之前先看 .scratch/mods-live-channel/issues/00-spike-premises.md）：
//   · session.append 按门匹配着订阅（否则会话里会多出一行「herdr-chat-bridge: its session.append hook was skipped」）；
//     只订 ROW_DOORS 这七个门——attachment / hook-context / compaction 三个门和 session.compact 事件会被内置安全插件越过，
//     订了同样留提示行（message-model 01 实测）；
//   · 读配置要懒加载：启动期就有事件，配置文件每次用到时重读（bridge 换端口不用重装）；
//   · 正文片段的上报不等待——等的话每段正文都要晚一个往返才到终端；
//   · 片段必须逐段 yield 往上透传，最后 return 结束值，否则吞掉模型输出；
//   · 带 agentId 的是子代理的请求（带着主会话号报上来）：片段、工具、输入、记录一律照报、带上 agentId，显不显示归投影层；
//     子代理的片段按它自己那次请求（turnId, index）记块，不能串进主会话的 currentStep；
//   · 流式路径上（turn.step）的上报一律不等回包：等的话模型请求会被 bridge 的快慢拖住；
//   · `$.command` 这类 `$` 上的命名空间不能当值读（`typeof $.command.list` 过不了官方 `claude plugin validate`：
//     「$.command is used as a value」），只能在调用处直接 `$.command.list()`，取不到就当没有；
//   · 心跳用 $.clock.every（实测间隔 5001–5003 毫秒，空闲、跑长工具、/clear 之后都照常）：bridge 重启后，
//     开着的会话靠它在一个间隔内重新被认出。

const REPORT_VERSION = 1;
const PLUGIN_VERSION = '0.15.0';
const TOKEN_HEADER = 'X-Herdr-Mods-Token';
// bridge 的地址与口令：Mac app 写在 Mods 目录里的生成文件
const CONFIG_FILE = 'endpoint.json';
// 心跳间隔：每次重读配置（bridge 换了端口也跟得上）、报一声 hello（带进行中各块的全文）
const HEARTBEAT_MS = 5000;
// 排着队还没发完的正文片段上限；超过就丢（这一段落盘后会被正式消息整条取代）
const PENDING_CHUNKS_MAX = 300;
// 等一条上报发完的最长时间：会话启动、一轮结束不能被 bridge 拖住
const SEND_WAIT_MS = 2000;
// 块的种类在响应里的先后（与 bridge 投影层同一条规则）：思考、正文、工具调用
const BLOCK_ORDER = { thinking: 0, text: 1, tool_use: 2 };
// 工具入参里每个字符串字段最多带多少字（一句话说明只用描述、命令或文件名，80 字以内）
const INPUT_TEXT_MAX = 1000;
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
// 当前这次模型请求（turn.step 的 turnId 与序号）：主会话 response 门的行带上它，投影层按它撤掉被这一行取代的进行中的块
let currentStep = null;
// 主会话当前这一轮开始时的 effort：会话记录里每一行写的是它（途中换档也不变，2.1.358 实测），原样转发的行带它
let turnEffort = { turn: null, effort: undefined };
// 子代理各自当前的模型请求（agentId → { turn, index }）：它的片段按这个记块，它的 response 门行落盘时按这个剪块
const agentSteps = new Map();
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

// 当前模型与 effort（还不知道的是 null）；sessionModel = 上一次从 $.session.model() 读到的——只有它变了才算换过模型，
// Claude 这一轮自己换的（请求上看到的）不会被心跳读到的旧值盖回去
const current = { model: null, effort: null };
let sessionModel = null;
let effortLock = null;

// 档位被环境变量锁住时换档不生效，回复中手机看不到命令的输出行，靠这一项知道
async function readEffortLock($) {
  try {
    const level = await $.env.get('CLAUDE_CODE_EFFORT_LEVEL');
    effortLock = typeof level === 'string' && level ? level : null;
  } catch (err) {
    // 读不到就当没锁
  }
}

// 读一下会话的模型；换过了返回 true（原模型的 effort 作废）
async function readSessionModel($) {
  await readEffortLock($);
  let id;
  try {
    id = await $.session.model();
  } catch (err) {
    return false;
  }
  if (typeof id !== 'string' || !id || id === sessionModel) return false;
  sessionModel = id;
  current.model = { id: id, at: Date.now() };
  if (current.effort && current.effort.model !== id) current.effort = null;
  return true;
}

// 主会话一次请求实际带的模型与 effort；值变了返回 true（时刻每次请求都刷新）
function noteRequest(model, effort) {
  if (typeof model !== 'string' || !model) return false;
  const at = Date.now();
  let changed = !current.model || current.model.id !== model;
  current.model = { id: model, at: at };
  if (typeof effort === 'string' && effort) {
    changed = changed || !current.effort || current.effort.level !== effort || current.effort.model !== model;
    current.effort = { level: effort, model: model, at: at };
  }
  return changed;
}

// 空闲时在 Mac 上换 effort 只有命令的输出行可看
function noteEffortLine(message) {
  const content = message && message.content;
  const text = typeof content === 'string' ? content
    : Array.isArray(content) ? content.map((b) => (b && typeof b.text === 'string' ? b.text : '')).join('\n') : '';
  const found = /^<local-command-stdout>Set effort level to (low|medium|high|xhigh|max)\b/.exec(text.trim());
  if (!found || !current.model) return false;
  current.effort = { level: found[1], model: current.model.id, at: Date.now() };
  return true;
}

// bridge 那头的登记全部作废（换地址、发失败、换会话）：报到、命令清单、用量都要重新补
function resetSyncState() {
  synced = false;
  commandsSynced = false;
  lastCommandsHash = null;
  usageSynced = false;
  lastUsageHash = null;
}
// 这一轮进行中的各块：「子代理号 / 轮 / 请求序号 / 块下标」→ { step, block, kind, agentId, 到目前为止的全文 text }；
// 还在跑的工具：「tool/调用号」→ { kind: 'tool', agentId, tool: { id, name, input（截断过）} }。主会话的 agentId 为 null。
// 落盘的块从这里剪掉（与 bridge 投影层撤块的规则一致），一轮结束清空。没有 bridge（没配置）时也记着：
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

function blockKey(step, block, agentId) {
  return (agentId || '') + '/' + step.turn + '/' + step.index + '/' + block;
}

// hello 带的：进行中的各块，按开始的先后，每块标 agentId（主会话为 null）
function carriedBlocks() {
  return Array.from(liveBlocks.values()).map((b) => {
    if (b.kind === 'tool') return { kind: 'tool', agentId: b.agentId, tool: b.tool };
    return { step: { turn: b.step.turn, index: b.step.index }, block: b.block, kind: b.kind, agentId: b.agentId, text: b.text };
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

function helloPayload($) {
  const extra = { plugin: pluginInfo($), blocks: carriedBlocks() };
  if (current.model) extra.model = current.model;
  if (current.effort) extra.effort = current.effort;
  if (effortLock) extra.effortLock = effortLock;
  return envelope('hello', extra);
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
  agentSteps.clear();
  resetSyncState();
  await readSessionModel($);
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

// 落盘的块从进行中的集合里剪掉：与 bridge 投影层撤块同一条规则——思考行落盘只收思考的（正文还在往外流），
// 正文行落盘连思考的一起收，工具调用那一行连正文一起收；行里的每个工具调用收掉同一调用号的工具块。
// 合成行（step 为 null）只收它自己的工具块。子代理的行只收它自己（同一 agentId、同一请求）的块。
// 不剪的话下一次心跳会把已经落盘的内容又报成新的块
function forgetLanded(step, message, agentId) {
  if (!message || !Array.isArray(message.content)) return;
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
    if (b.kind === 'tool') continue;
    if (b.agentId !== agentId) continue;
    if (b.step.turn === step.turn && b.step.index === step.index && BLOCK_ORDER[b.kind] <= frontier) liveBlocks.delete(key);
  }
}

// 一段正文或思考：先记进进行中的块，再上报入队，不等回包。思考片段可以是空串（Opus 5.5 / Sonnet 5.5 实测），
// 照样报：块要开起来，手机上显示「思考中」。排着队还没发完的片段有上限：bridge 很慢或积压时多出来的
// 片段丢掉（这一段落盘后会被正式消息整条取代）。配置没读到（没有 bridge 的地址）就不报，但照记。
// step / agentId：这一段属于哪次模型请求、哪个子代理（主会话为 null）。
function reportChunk($, chunk, step, agentId) {
  // 要补 hello 的话，它带的全文不含这一段（这一段后面单独报），否则 bridge 会把这一段发两遍
  if (config && !synced) send($, helloPayload($), false);
  const key = blockKey(step, chunk.index, agentId);
  const prev = liveBlocks.get(key);
  liveBlocks.set(key, {
    step: { turn: step.turn, index: step.index }, block: chunk.index, kind: chunk.kind, agentId: agentId,
    text: (prev ? prev.text : '') + (chunk.text || ''),
  });
  if (!config || pendingChunks >= PENDING_CHUNKS_MAX) return;
  pendingChunks += 1;
  send($, envelope('delta', {
    agentId: agentId,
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
        agentSteps.clear();
        resetSyncState();
      }
      await readSessionModel($);
      send($, helloPayload($), false);
      await syncCommands($, false);
      // 用量没补报成功（bridge 刚换地址、上一次发失败）才再读一次；平时全靠 session.measure 推
      if (!usageSynced) await syncUsage($, false);
    } catch (err) {
      // 这一声算了，下一个间隔再来
    }
  });
}

// 这一行是主会话里的哪次模型请求：非合成的 response 门行才有（合成行、子代理行、其它门没有）
function rowStep(e) {
  const synthetic = !!(e.origin && e.origin.model === '<synthetic>');
  if (e.door !== 'response' || e.agentId || synthetic || !currentStep) return null;
  return { turn: currentStep.turn, index: currentStep.index };
}

// 原样转发一行：门、来源、行编号、子代理号照抄，message 只做机械处理。主会话非合成的 response 门另带当前模型请求
// （step，message-model 04：投影层按请求撤掉被这一行取代的进行中的块）。不等回包（先后由串行队列保证）
function forwardRow($, e, step) {
  const marks = [];
  const message = clipRow(e.message || {}, '', marks, 0);
  const extra = { door: e.door, origin: e.origin || {}, uuid: e.uuid || null, agentId: e.agentId || null, message: message };
  if (step) {
    extra.step = step;
    // 这一轮的 effort：会话记录里有、这一行的请求形态里没有，手机上「effort 已换成」的提示行靠它
    if (typeof turnEffort.effort === 'string') extra.effort = turnEffort.effort;
  }
  return report($, 'row', marks.length > 0 ? Object.assign(extra, { clipped: marks }) : extra, false);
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

  // 一行记录存进去之前：一个钩子、数组门订七个门（ROW_DOORS），原样转发（message-model 03）。response 门行（主会话的
  // 与子代理的）落盘后，它取代的进行中的块从这里剪掉（心跳不再把它报成新的块）。
  // door / origin 要在 next(e) 之前取：next 的结果（留下的那一行）不带它们（01 实测）
  on('session.append', { door: ROW_DOORS }, async ($, e, next) => {
    try {
      const step = rowStep(e);
      if (config) await forwardRow($, e, step);
      const synthetic = !!(e.origin && e.origin.model === '<synthetic>');
      // 这一行所属的请求：主会话取 rowStep，子代理取它自己的当前请求；合成行（或还不知道请求的）没有——只收同号的工具块
      const agentId = e.agentId || null;
      const own = synthetic ? null : agentId ? agentSteps.get(agentId) || null : step;
      if (e.door === 'response') forgetLanded(own, e.message, agentId);
    } catch (err) {
      // 转发出任何错都不挡会话
    }
    const result = await next(e);
    try {
      // 换模型 / effort 的命令：行落下时已经换完，立刻报，不等下一次心跳
      if (e.door === 'command' && !e.agentId) {
        const switched = await readSessionModel($);
        if ((noteEffortLine(e.message) || switched) && config && lastSid) send($, helloPayload($), false);
      }
    } catch (err) {
      // 不挡会话
    }
    return result;
  });

  // 一次工具调用开始执行（06）。用户环境里模型调的是 REPL 外壳，tool.call 报的是脚本里每一次真正的调用
  // （外壳本身不触发它，实测）；同一个调用号会来好几次（REPL 读超长输出时连着十几次 Read），只报第一次。
  // 子代理的调用也报，带 agentId。不等回包：工具不能被 bridge 的快慢拖住。
  on('tool.call', async ($, e, next) => {
    try {
      const id = e && typeof e.tool_use_id === 'string' ? e.tool_use_id : '';
      const name = e && typeof e.tool === 'string' ? e.tool : '';
      if (id && name && !liveBlocks.has(toolKey(id)) && !landedTools.has(id)) {
        const agentId = e.agentId || null;
        const tool = { id: id, name: name, input: clipInput(toolInput(e)) };
        liveBlocks.set(toolKey(id), { kind: 'tool', agentId: agentId, tool: tool });
        if (config) await report($, 'tool', { agentId: agentId, tool: tool }, false);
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
    // 带 agentId 的是子代理的请求：片段照报（带 agentId），按它自己的请求记块，不动主会话的 currentStep
    const main = !e.agentId;
    const agentId = main ? null : e.agentId;
    const own = { turn: e.turnId, index: e.index };
    // 先记下这次请求（上报里要用它归并行），再去读配置、对会话号——后两步出错了也不影响后面的片段上报
    if (main) {
      currentStep = { turn: own.turn, index: own.index };
      if (turnEffort.turn !== own.turn) turnEffort = { turn: own.turn, effort: e.effort };
    } else agentSteps.set(agentId, own);
    if (main) {
      try {
        await refreshConfig($);
        await syncSession($, false);
        if (noteRequest(e.model, e.effort) && config && lastSid) send($, helloPayload($), false);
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
        if (chunk && (chunk.kind === 'text' || chunk.kind === 'thinking')) {
          try {
            reportChunk($, chunk, own, agentId);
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
  // 回复进行中发的（排队，事件带着那一轮的 turnId）要等 Claude 接收它才落盘。以 / 开头的命令、子代理的输入（带 agentId）
  // 也照报——是不是你说的话归投影层判断；只有空白输入不报（没有内容可转发）。
  on('prompt.submit', async ($, e, next) => {
    try {
      const text = typeof e.text === 'string' ? e.text : '';
      if (text.trim()) {
        // 先对会话号（可能是新的）：换了会话号要先为新的报到
        await syncSession($, false);
        // queued（0.7.0，message-model 05）：事件带着 turnId = 回复进行中说的，投影层据此出「等待中」占位
        if (config) await report($, 'prompt', { agentId: e.agentId || null, text: text, queued: !!e.turnId }, false);
      }
    } catch (err) {
      // 不挡你的输入
    }
    return next(e);
  });

  on('turn.complete', async ($, e, next) => {
    try {
      if (e.agentId) {
        // 子代理这一轮结束：它没落盘的块不再交代（主会话的照旧挂着）
        agentSteps.delete(e.agentId);
        for (const [key, b] of liveBlocks) if (b.agentId === e.agentId) liveBlocks.delete(key);
      } else {
        // 一轮结束：没落盘的半截留不留在屏幕上由投影层定，这里不再交代它们
        landedTools.clear();
        liveBlocks.clear();
        agentSteps.clear();
        // 还没为任何会话号报过到（比如这一轮早于 session.start）：没有会话号的上报 bridge 认不出，不报
        if (lastSid) {
          // bridge 那头还没有这条会话的话先补一声 hello：bridge 先把进行中的块对齐，再由 turn_done 收掉这一轮
          if (!synced) send($, helloPayload($), false);
          await send($, envelope('turn_done', { aborted: !!e.isAborted }), true);
        }
      }
    } catch (err) {
      // 不挡会话
    }
    return next(e);
  });
}