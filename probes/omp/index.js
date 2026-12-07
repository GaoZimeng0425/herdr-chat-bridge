// herdr-chat-bridge omp 探头（agent-adapters 05 报到、07 实时内容、08 审批、09 提问）：向 Mac 上的 HerdrChatBridge 报「这个 hc
// 终端里现在是哪条 omp 会话」（报到），实时上报这条会话里刚发生的事（流式片段、工具调用开始、omp 会话管理器里新出现的记录、
// 一次运行结束），把 omp 等你审批的工具调用交给手机（手机批准或拒绝，这里替你告诉 omp），也把 omp 问你的题报上去
// （手机上出提问卡；手机的作答由 bridge 往 omp 的原生框里发键，这个探头只报开始与结束，不碰 omp 的原生框）。
//
// omp 把这个目录当扩展加载（~/.omp/agent/extensions/herdr-chat-bridge/index.js；omp 无条件扫描那个目录，不写 omp 的
// 配置文件、不碰审批设置）。只往本机回环上报、带口令；除了手机批准或拒绝时替你回答审批（08，调 omp 的代答接口）之外，
// 不改 omp 的任何行为、不往 omp 的界面上加任何东西。
//
// 报什么（线上格式与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ProbeHello.swift、OmpLiveReport.swift 与
// OmpApprovalReport.swift 的头注释里）：
//   · 报到（hello）：终端号（探头自己进程环境里的 HC_TERMINAL_ID）、会话号与会话文件路径、omp 进程的进程号、
//     探头的名字与版本（同目录的 probe.json）、omp 自己的版本。
//   · 实时（live）：一批条目，按先后，每条带探头自己的序号 seq（没送到会原样重发，bridge 按序号只认第一次）：
//     delta（进行中的一块接了一段）、rows（会话管理器里新出现的记录，带 omp 自己的编号、字段原样，每条最多带几条记录）、
//     tool_start / tool_end / tool_state（工具调用的开始、返回，后台调用的进度）、turn_done（一次运行结束，带 omp 的结束原因）。
//   · 审批（approval）：omp 等你审批一次工具调用时，把这条审批挂在上报入口上等手机的作答（请求一直不回）；bridge 回
//     once / deny 就替手机告诉 omp。之后报 approval_gone（这条审批在 omp 那头结束了、没经手机）与 approval_result（手机的作答
//     omp 收下了没有）。omp 是 yolo（不问审批）时清单里什么都没有，这一路什么都不发。
//   · 提问（09）：omp 问你一道题（ask 工具）时报 question（这次调用的号 + 整张表单 + 见到它开始的时刻；表单太大带不上时不带
//     表单、标 big），omp 那头答完了报 question_end（omp 收到的答案；没答就关了标 cancelled）。两个都走实时那条通道（live 条目）。
//
// 什么时候报：
//   · 会话启动（session_start）报一次报到，之后每隔 HEARTBEAT_MS 报一次心跳（同一份报到重发：bridge 重启后它那边是空的，
//     开着的 omp 会话靠心跳自己重新对上，不用人管）。
//   · 换会话（session_switch：/new、/resume、fork；session_branch：/rewind 与分叉——omp 会另建一份会话文件）立刻报：bridge 以
//     「会话换了」结束手机上开着的流。在会话树里换节点（session_tree：/tree）与清上下文（session_clear）会话号不变，也各报一声
//     （清上下文带 clear）：omp 现在显示的是另一串对话，手机照样重开。
//   · 实时内容：每个事件一到就同步记下要报的内容、排进待发队列（不等网络），按先后成批发出。
//   · 提问：ask 开跑时报一次；还开着时每次心跳再报一遍（bridge 重启后它那边是空的，卡靠这一遍自己回来）；答完了不再报。
//     为什么用 tool_execution_start / tool_execution_end 而不用 tool_call：订了 tool_call omp 就不再提前启动子代理（同审批那条），
//     而这两个本来就订着（07）。
//   · 审批：一轮运行期间（agent_start 到 agent_end）每隔 APPROVAL_POLL_MS 看一眼 omp 自己的待审批清单。为什么看清单而不订
//     omp 的审批事件：订了 tool_approval_requested / tool_approval_resolved，omp 就不再提前启动子代理（它把「有扩展盯着审批」
//     当成可能拦下调用来处理，task.speculativeLaunch 默认开）——你的 omp 是 yolo 时根本没有审批，不该为此变慢。空闲时不看。
//   omp 把只订阅事件的扩展推迟到界面起来之后才加载，但会把错过的 session_start 补发给它，所以启动这一声报到不会丢。
//
// 只认主会话的事件：子代理会话（task 起的）、omp 自己的辅助会话，它们的事件也送到这个扩展，但带着它们自己的会话管理器
// （ctx.sessionManager.getSessionId() 不一样）。探头见到的第一个 session_start 是主会话；之后的 session_start 都是别的会话的，不理。
//
// 几条硬规矩（沿用 Mods 的教训，见 mods/herdr-chat-bridge/hooks/register.js 的头注释）：
//   · 事件回调里不等网络：回调立刻返回——等的话每一步都要晚一个往返；
//   · 待发队列只有一个出口（先进先出）：先发生的先到，旧会话的条目不会比新会话的报到晚到；
//   · 轮到发的时候才读「现在」的会话与配置（bridge 重启会换端口并重写 endpoint.json，所以配置每次重读）；
//   · 没送到（连不上、超时、409 没被认下）就早点再试，间隔逐次加倍、封顶 HEARTBEAT_MS，重试前在队首补一声报到；
//     bridge 那头还没对上时实时上报回 409——探头先报一声到，再把这批原样送一遍；
//   · 413 / 422 是 bridge 收不了这份（太大、认不出）：丢掉这一批，不重发；
//   · 发完一批按身份把它们从队列里摘掉，不按条数：发送的途中队列可能被动过（队首补了一声报到、攒的片段被挤掉）；
//   · 定时器用 omp 给扩展的（ctx.setTimeout）：回调里出不了进程级的异常，会话关掉时自动清；
//   · 没读到终端号（不在 hc 终端里）或 bridge 还没写配置时不报，按同样的节奏再试。
//
// 落盘的记录怎么取（07 的实验结论，omp 19.4.4）：omp 把一条记录记进会话管理器（ctx.sessionManager.getEntries() 里就有它、
// 带编号）之后紧跟一个扩展事件——你说的话在 message_start / message_end、AI 的回答在 turn_end（带工具调用时在
// tool_execution_start）、工具结果在 tool_execution_end、出错的那一轮在 session_stop、/clear 的边界在 session_clear、
// 压缩在 session_compact，与最后写进会话文件的行逐字段相同。所以除了流式片段，每个事件上都把会话管理器里新出现的记录
// 对一遍、新来的报上去——不盯会话文件。AI 的记录和它对应的请求按先后配（message_end 的先后 = 记录出现的先后）。
// 一条记录比它自己的 message_end 晚一步才进会话管理器（omp 19.4.5 的源码：落盘排在上一条的后面，不让扩展的通知拖住它）——
// 所以在某个事件的回调里对账，看到的是这个事件之前记下的；一条消息的记录要到订着的「下一个事件」才对得出来。AI 的记录、
// 工具结果后面都紧跟着别的事件；你那句话后面紧跟的只有回复的开始（message_start，在第一段片段之前）——所以「消息开始」
// 必须订（2026-12-06 对着已部署的 bridge 真机核出来的：不订要等这一轮说完才看得到它，手机上的「发送中」占位挂了 7 秒）。
//
// 审批怎么代答（08，omp 19.4.4 起，19.4.5 真机核过）：omp 的待审批清单里每条带审批号、工具名、它自己渲染的提示；
// ctx.resolveToolApproval(审批号, "once" | "deny") 一调，Mac 上的原生框随之收掉、这一轮照常往下走（拒绝 = 这次调用被拒绝，
// 不是整轮被打断）；谁先答谁算——在 Mac 上答了清单里这条就没了。只有 answerable 的才报：带安全检查的、受限目录触发的审批
// 只有宿主能答，手机上不出卡。「本次会话都批准」手机上不做。
//
// 提问怎么报（09，omp 19.4.7 真机核过）：ask 开跑（tool_execution_start）时报 question，它比 omp 的原生框弹出早一刻——同一批里
// 排在审批框后面的、或者前一个提问后面的，都要等前面的答完才轮到。所以 bridge 那头不是见了 question 就挂卡，是等 hc 报
// 「需要你 + 是提问 + 这道题的问题」才挂（omp 开着原生框时经 OSC 7501 报的就是这道题的问题）。ask 返回（tool_execution_end）
// 时报 question_end：result.details.answers 是每个有名字的控件一条（answer 是选项的文字、`Other: <文字>` 或填的文字）；
// 没答就关了（在 Mac 上按 Esc、这一轮被打断）omp 记的是 isError。

import { readFileSync } from "node:fs";

const REPORT_VERSION = 1;
const AGENT_KIND = "omp";
// 与 Mods 同一个上报入口、同一个口令头
const TOKEN_HEADER = "X-Herdr-Mods-Token";
const HEARTBEAT_MS = 15000;
const RETRY_MS = 2000;
// 一轮运行里隔多久看一眼 omp 的待审批清单（毫秒）：确认卡最多晚这么多出现在手机上
const APPROVAL_POLL_MS = 250;
// 报过「这条审批在 omp 那头结束了」之后，bridge 一直没把挂着的那条请求放走时，隔这么久探头自己收走（毫秒）
const GONE_RELEASE_WAIT_MS = 2000;
// 等一条报送到回包的最长时间：探头的后台工作不能被 bridge 拖住
const SEND_WAIT_MS = 2000;
// 一份上报的 JSON 最多多大（bridge 的入口上限是 4 MiB）
const BATCH_BYTES = 1 << 20;
// 单个字段的上限（字符）：AI 的正文与思考、你说的话要完整显示，给得宽；其余字段（工具入参、结果、系统注入、摘要）
// bridge 只用到开头一段。超了截断，被截的字段列在 cut 里；完整内容以会话文件为准
const TEXT_CAP = 200_000;
const FIELD_CAP = 8_192;
// 一条记录压过字段之后还超过这个数（字节）：只留 bridge 读的那几个字段
const ROW_CAP = 256 * 1024;
// 只留那几个字段时内容块最多留几块
const SLIM_BLOCKS = 16;
// 待发的流式片段最多攒多少条：bridge 长时间不在时这一轮的片段会堆起来，超了丢最旧的（落盘的那行到时会取代它们）
const DELTA_BACKLOG = 4000;
// 一份 rows 条目最多带几条记录：一条记录瘦过身还可能有几百 KB，分开报，一份上报不会超过 bridge 的上限（4 MiB）
const ROWS_PER_ITEM = 4;
// ask 的入参（整张表单）最多带多大（字符）：超了不带、标 big——bridge 那头出「去 Mac」的卡，这道题不至于丢了
const ASK_CAP = 64 * 1024;

// 会话事件里认作「换 / 改了会话里显示的是哪一段」的五种；值是这一声报到为什么报
const PAIRING = {
	session_start: "start",
	session_switch: "switch",
	session_branch: "branch",
	session_tree: "branch",
	session_clear: "clear",
};
// 其余订阅的事件（主会话的）。消息的开始 / 结束也要订，理由见文件开头「落盘的记录怎么取」的最后一段
const EVENTS = [
	"agent_start", "agent_end", "turn_start", "turn_end", "message_start", "message_update", "message_end",
	"tool_execution_start", "tool_execution_update", "tool_execution_end",
	"auto_compaction_end", "session_compact", "session_stop",
];

// 最近一次主会话事件带来的 ctx：取会话身份、起定时器都用它
let ctx = null;
// 这个终端里的会话（探头的身份）；null = 还没认出主会话，什么都不报
let mainSid = null;
// 下一次心跳 / 重试（ctx.setTimeout 的句柄）
let timer = null;
// 距下一次尝试隔多久：送到之后是 HEARTBEAT_MS；没送到从 RETRY_MS 起逐次加倍
let delay = HEARTBEAT_MS;
// omp 自己的版本：undefined = 还没取过，null = 取不到
let ompVersion;

// 待发队列（先进先出，只有一个出口）。hello = 一声报到（轮到它时才读「现在」的会话）；
// live = 已经记下内容的一条实时条目（sid = 它属于哪条会话）
const outbox = [];
let draining = false;
// 探头自己的序号：这个 omp 进程里只增不减
let seq = 0;

// 实时簿记（都只属于主会话；换会话时清）
const runPrefix = Math.random().toString(36).slice(2, 8);
// 第几次运行（agent_start 起）：与 runPrefix 拼成这一轮的号——omp 重启后也不会与旧的重名
let runCount = 0;
// 当前这次模型请求：[这一轮的号, omp 自己数的第几次]
let step = null;
// 已经 message_end、还没在会话管理器里见到的 AI 请求，按先后（给落盘的 AI 记录配对）。有界：会话管理器里一直见不到
// AI 记录时不让它无限长
const awaitingRow = [];
const AWAITING_LIMIT = 64;
// 已经落盘、报过的请求：迟到的片段不再报——否则它会在落盘的那条后面又接出一段
const landedSteps = new Set();
// 会话管理器里已经见过的记录（编号）：新出现的才报
const seen = new Set();
// 后台调用上次报过的进度（调用号 → 状态）
const asyncState = new Map();

// 审批簿记（只属于主会话；换会话时清）。omp 的待审批清单本身在 omp 那里，这里只记「哪些已经挂着请求等手机」
const holding = new Map(); // 审批号 → { event, controller }
// bridge 收不了的审批（太大、认不出）：不再挂，等它在 omp 那头结束
const refused = new Set();
// 看待审批清单的间隔定时器（ctx.setInterval 的句柄）；null = 没在看
let approvalWatch = null;
// 开着、还没答完的提问（只属于主会话；换会话时清）：ask 的调用号 → { id, args, big, t }
const asking = new Map();
// 主会话这一轮还在运行（agent_start 起、agent_end 止）
let running = false;

function readConfig() {
	try {
		const parsed = JSON.parse(readFileSync(new URL("./endpoint.json", import.meta.url), "utf8"));
		return parsed && typeof parsed.url === "string" && parsed.url ? parsed : null;
	} catch (err) {
		return null;
	}
}

// 探头的名字与版本（probe.json 里只上报这两样，其余键是给人看的）。只在加载时读一次——升级探头要重启 omp 才生效，
// 那时模块也重新加载
function readProbeInfo() {
	try {
		const parsed = JSON.parse(readFileSync(new URL("./probe.json", import.meta.url), "utf8"));
		return parsed && typeof parsed.name === "string" && typeof parsed.version === "string"
			? { name: parsed.name, version: parsed.version }
			: null;
	} catch (err) {
		return null;
	}
}

const probeInfo = readProbeInfo();

// 现在这个终端里的会话：终端号取自探头自己进程的环境，会话号是探头认出的主会话，会话文件取自 omp 的会话管理器。缺一样就报不了。
function identity() {
	const terminal = process.env.HC_TERMINAL_ID;
	const manager = ctx && ctx.sessionManager;
	if (typeof terminal !== "string" || !terminal || typeof mainSid !== "string" || !mainSid) return null;
	let file = null;
	try {
		file = (manager.getSessionFile() ?? null) || null;
	} catch (err) {
		file = null;
	}
	return { terminal, sessionId: mainSid, file };
}

function managerOf(context) {
	const manager = context && context.sessionManager;
	return manager && typeof manager.getEntries === "function" ? manager : null;
}

function sidOf(context) {
	const manager = context && context.sessionManager;
	try {
		const sid = manager && typeof manager.getSessionId === "function" ? manager.getSessionId() : null;
		return typeof sid === "string" && sid ? sid : null;
	} catch (err) {
		return null;
	}
}

// omp 的版本：宿主把 @oh-my-pi/* 的导入改道到它自带的那份；取不到就当没有，不影响上报
async function hostVersion() {
	if (ompVersion === undefined) {
		try {
			const host = await import("@oh-my-pi/pi-utils");
			ompVersion = typeof host.VERSION === "string" && host.VERSION ? host.VERSION : null;
		} catch (err) {
			ompVersion = null;
		}
	}
	return ompVersion;
}

// 送一条；交出 HTTP 状态（0 = 没发出去：bridge 不在、等太久、没读到配置）
async function post(payload) {
	// 每次重读：bridge 重启会换端口
	const config = readConfig();
	if (!config) return 0;
	try {
		const response = await fetch(config.url, {
			method: "POST",
			headers: { "content-type": "application/json", [TOKEN_HEADER]: String(config.token ?? "") },
			body: JSON.stringify(payload),
			signal: AbortSignal.timeout(SEND_WAIT_MS),
		});
		return response.status;
	} catch (err) {
		return 0;
	}
}

// ============ 大小上限 ============

// 截一个字段；没超限原样返回
function clip(text, cap, path, cut) {
	if (text.length <= cap) return text;
	cut.push(path);
	return text.slice(0, cap);
}

// 一个值里的每个字符串截到 cap；被截的记下路径
function capStrings(value, cap, path, cut) {
	if (typeof value === "string") return clip(value, cap, path, cut);
	if (Array.isArray(value)) return value.map((item, index) => capStrings(item, cap, `${path}[${index}]`, cut));
	if (value && typeof value === "object") {
		const out = {};
		for (const [key, item] of Object.entries(value)) out[key] = capStrings(item, cap, `${path}.${key}`, cut);
		return out;
	}
	return value;
}

// 一条记录压到能发的大小。→ { entry, cut }：cut 是被截（或被丢）的字段路径，空 = 原样。
function pruneEntry(entry) {
	const cut = [];
	const out = capStrings(entry, FIELD_CAP, "", cut);
	// 显示全文的那几个字段给更宽的上限：AI 的思考与正文、你说的话（omp 的 AssistantMessage / UserMessage 的内容块）
	const role = entry.message && entry.message.role;
	if (role === "assistant" || role === "user") {
		entry.message.content?.forEach((block, index) => {
			const field = block && (block.type === "thinking" ? "thinking" : block.type === "text" ? "text" : null);
			if (!field || typeof block[field] !== "string") return;
			const path = `.message.content[${index}].${field}`;
			if (block[field].length > FIELD_CAP) {
				const kept = cut.indexOf(path);
				if (kept >= 0) cut.splice(kept, 1);
				out.message.content[index][field] = clip(block[field], TEXT_CAP, path, cut);
			}
		});
	}
	// 还太大（工具结果自带的大输出、压缩摘要…）：只留 bridge 的词典读的那几个字段，完整内容以会话文件为准
	if (JSON.stringify(out).length > ROW_CAP) {
		const slim = keepFields(out, ENTRY_FIELDS);
		if (out.message !== undefined) slim.message = keepFields(out.message, MESSAGE_FIELDS);
		// 内容块还很多（一份结果几百块）：只留前几块。整条都瘦过了，逐个字段的截断不再列
		const content = slim.message && slim.message.content;
		const trimmed = Array.isArray(content) && content.length > SLIM_BLOCKS;
		if (trimmed) slim.message.content = content.slice(0, SLIM_BLOCKS);
		return {
			entry: slim,
			cut: [
				...(trimmed ? [`.message.content（只留了前 ${SLIM_BLOCKS} 块）`] : []),
				"（整条太大，只留了会话内容的字段）",
			],
		};
	}
	return { entry: out, cut };
}

// bridge 的 omp 词典读的字段（`OmpRowDictionary`）：整条太大时只留这些
const MESSAGE_FIELDS = [
	"role", "content", "attribution", "command", "toolCallId", "isError", "stopReason", "errorMessage", "errorId",
];
const ENTRY_FIELDS = ["id", "parentId", "type", "timestamp", "customType", "display", "attribution", "details"];

function keepFields(value, allowed) {
	if (!value || typeof value !== "object") return value;
	return Object.fromEntries(allowed.filter((key) => value[key] !== undefined).map((key) => [key, value[key]]));
}

// ============ 会话管理器里的新记录 ============

// 把会话管理器里现有的记录都记成「见过的」（不报：它们在会话文件里，bridge 打开会话时自己读）
function markSeen(context) {
	const manager = managerOf(context);
	if (!manager) return;
	for (const entry of manager.getEntries()) {
		if (entry && typeof entry.id === "string") seen.add(entry.id);
	}
}

// 一次模型请求的键：这一轮的号、omp 自己数的第几次
function requestKey(request) {
	return `${request[0]}#${request[1]}`;
}

// 会话管理器里新出现的记录 → 一份 rows 条目（没有新的 → null）。AI 的记录带上给它配好的请求。
function freshRows(manager) {
	const rows = [];
	for (const entry of manager.getEntries()) {
		if (!entry || typeof entry.id !== "string" || seen.has(entry.id)) continue;
		seen.add(entry.id);
		const pruned = pruneEntry(entry);
		const row = { entry: pruned.entry };
		if (pruned.cut.length) row.cut = pruned.cut;
		if (entry.type === "message" && entry.message && entry.message.role === "assistant") {
			const request = awaitingRow.shift();
			if (request) {
				row.run = request[0];
				row.turn = request[1];
				landedSteps.add(requestKey(request));
			}
		}
		rows.push(row);
	}
	return rows.length ? rows : null;
}

// ============ 队列 ============

function nextSeq() {
	seq += 1;
	return seq;
}

function enqueue(item) {
	outbox.push({ live: true, sid: mainSid, item });
	// 攒的片段太多（bridge 长时间不在）：丢最旧的，留最近的
	if (item.ev === "delta") trimDeltas();
	kick();
}

// 待发的片段只留最近的 DELTA_BACKLOG 条。正在路上的那几条可能已经被挤出队列了：它们的内容早随请求发出去了，无事
function trimDeltas() {
	let kept = 0;
	for (let index = outbox.length - 1; index >= 0; index--) {
		const entry = outbox[index];
		if (!entry.live || entry.item.ev !== "delta") continue;
		kept += 1;
		if (kept > DELTA_BACKLOG) outbox.splice(index, 1);
	}
}

// 一声报到排进队列。`front` = 插到队首（重试前先报一声到）；缺省排在队尾（换会话的报到排在旧会话的条目之后）。
function enqueueHello(why, front = false, clear = false) {
	if (front) {
		// 队首已经是一声报到：换成这一回的理由就行，不重复排（它没送到过，得有人接着发）
		if (outbox[0] && outbox[0].hello) {
			outbox[0].why = why;
			outbox[0].clear = outbox[0].clear || clear;
			kick();
			return;
		}
		outbox.unshift({ hello: true, why, clear });
	} else {
		outbox.push({ hello: true, why, clear });
	}
	kick();
}

function kick() {
	if (draining) return;
	draining = true;
	void drain().catch(() => {
		draining = false;
	});
}

// 排下下一次尝试。定时器挂在 omp 给扩展的那套上：会话关掉时它自动清，这里不用管收尾。
function schedule() {
	const context = ctx;
	if (!context || typeof context.setTimeout !== "function") return;
	cancelTimer();
	const wait = delay;
	timer = context.setTimeout(() => {
		timer = null;
		// 心跳 / 重试都是先补一声报到：bridge 重启后它那边是空的，开着的会话靠这一声重新对上
		enqueueHello(wait === HEARTBEAT_MS ? "heartbeat" : "retry", true);
		// 还开着的提问跟着再报一遍（排在报到的后面）：bridge 重启后卡靠这一遍自己回来
		for (const ask of asking.values()) enqueue(questionItem(ask));
	}, wait);
}

function backOff() {
	delay = delay === HEARTBEAT_MS ? RETRY_MS : Math.min(delay * 2, HEARTBEAT_MS);
}

// 把队列里排着的都发出去。没送到就停下：隔一会儿（backoff）再从头来。
async function drain() {
	cancelTimer();
	try {
		while (outbox.length) {
			if ((await sendHead()) === "failed") {
				backOff();
				schedule();
				return;
			}
			delay = HEARTBEAT_MS;
		}
		schedule();
	} catch (err) {
		backOff();
		schedule();
	} finally {
		// 在这里就放开发送的闸（不等 promise 链走完）：之后排进来的东西才有人接着发
		draining = false;
	}
}

function cancelTimer() {
	const context = ctx;
	if (context && typeof context.clearTimer === "function" && timer !== null) {
		try {
			context.clearTimer(timer);
		} catch (err) {
			// 句柄已经失效：无事
		}
	}
	timer = null;
}

async function helloBody(who, entry) {
	const body = {
		v: REPORT_VERSION,
		agent: AGENT_KIND,
		ev: "hello",
		probe: probeInfo,
		agentVersion: await hostVersion(),
		term: who.terminal,
		pid: process.pid,
		sid: who.sessionId,
		file: who.file,
		why: entry.why,
		t: Date.now(),
	};
	if (entry.clear) body.clear = true;
	return body;
}

// 发队首的那一件。交出 "sent"（它已出队，后面可能还有）或 "failed"（没送到：东西都还在队里，等一会儿再试）。
async function sendHead() {
	const head = outbox[0];
	const terminal = process.env.HC_TERMINAL_ID;
	// 没读到终端号（不在 hc 终端里）：什么都不发
	if (typeof terminal !== "string" || !terminal) return "failed";
	if (head.hello) {
		const who = identity();
		if (!who) return "failed";
		if ((await post(await helloBody(who, head))) === 200) {
			outbox.shift();
			return "sent";
		}
		return "failed";
	}
	// 实时：队首连续的、同一条会话的条目凑成一批（最多 BATCH_BYTES）
	const batch = [];
	let bytes = 0;
	for (const entry of outbox) {
		if (!entry.live || entry.sid !== head.sid) break;
		const size = JSON.stringify(entry.item).length;
		if (batch.length && bytes + size > BATCH_BYTES) break;
		batch.push(entry);
		bytes += size;
	}
	const status = await post({
		v: REPORT_VERSION,
		agent: AGENT_KIND,
		ev: "live",
		term: terminal,
		pid: process.pid,
		sid: head.sid,
		items: batch.map((entry) => entry.item),
	});
	// 200 收下；413 太大、422 认不出：bridge 收不了这一份，丢掉不重发
	if (status === 200 || status === 413 || status === 422) return takeOut(batch);
	if (status === 409) {
		// bridge 那头还没对上（它刚重启，报到的比这批晚到）：先报一声到，再把这批原样送一遍。
		// 补过一次报到还是不认就不纠缠了：这一批丢掉（落盘的那行重开会话也看得到）
		head.refused = (head.refused || 0) + 1;
		if (head.refused >= 2) return takeOut(batch);
		enqueueHello("retry", true);
		return "sent";
	}
	return "failed";
}

// 这一批发完了（收下了，或者 bridge 收不了、丢掉）：把它们从队列里摘掉。按身份摘、不按条数——发送的途中队列可能被动过
// （队首补了一声报到、攒的片段被挤掉几条），按条数会摘到没发过的
function takeOut(batch) {
	for (const entry of batch) {
		const index = outbox.indexOf(entry);
		if (index >= 0) outbox.splice(index, 1);
	}
	return "sent";
}

// ============ 审批 ============

function approvalBody(ev, id, extra) {
	return {
		v: REPORT_VERSION,
		agent: AGENT_KIND,
		ev,
		term: process.env.HC_TERMINAL_ID,
		pid: process.pid,
		sid: mainSid,
		id,
		t: Date.now(),
		...extra,
	};
}

// 隔一会儿再试（omp 给扩展的定时器）；这期间请求被收走了就不等了
function pause(context, ms, signal) {
	return new Promise((resolve) => {
		const finish = () => {
			context.clearTimer(timer);
			signal.removeEventListener("abort", onAbort);
			resolve();
		};
		const onAbort = () => finish();
		const timer = context.setTimeout(finish, ms);
		if (signal.aborted) finish();
		else signal.addEventListener("abort", onAbort, { once: true });
	});
}

// 把一条审批挂在上报入口上等手机的作答。bridge 回话带 answer（once / deny）= 手机的作答 → 替手机告诉 omp；不带 = 这条审批
// 没经手机就结束了，什么都不做。没送到（连不上、409 没被认下）隔一会儿把同一条再挂一次，期间这条审批在 omp 那头结束了
// （syncApprovals 报备一声，bridge 放走这条请求；它不放才由兜底的定时器收走）就不再挂。
async function holdApproval(event) {
	const id = event.approvalId;
	const context = ctx;
	const controller = new AbortController();
	holding.set(id, { event, controller });
	const body = approvalBody("approval", id, {
		call: typeof event.toolCallId === "string" ? event.toolCallId : null,
		tool: event.toolName,
		prompt: clip(String(event.prompt?.full ?? ""), FIELD_CAP),
	});
	let wait = RETRY_MS;
	// 这条审批还挂着、且还是这一次挂的，才接着等 / 再挂
	const current = () => holding.get(id)?.controller === controller;
	while (current()) {
		let status = 0;
		let answer = null;
		try {
			const config = readConfig();
			if (config) {
				const response = await fetch(config.url, {
					method: "POST",
					headers: { "content-type": "application/json", [TOKEN_HEADER]: String(config.token ?? "") },
					body: JSON.stringify(body),
					// 不设时限：手机多久答它就挂多久。这条审批在 omp 那头结束了由 bridge 放走（syncApprovals 报备）
					signal: controller.signal,
				});
				status = response.status;
				if (status === 200) {
					const reply = await response.json().catch(() => null);
					answer = reply && typeof reply.answer === "string" ? reply.answer : null;
				}
			}
		} catch (err) {
			status = 0;
		}
		if (!current()) return;
		if (status === 200) {
			holding.delete(id);
			if (answer === "once" || answer === "deny") answerApproval(context, id, answer);
			return;
		}
		if (status === 413 || status === 422) {
			// 太大、认不出：bridge 收不了这条，不纠缠
			refused.add(id);
			holding.delete(id);
			return;
		}
		// 409 = bridge 那头还没对上（它刚重启）：先报一声到，再把这条挂上
		if (status === 409) enqueueHello("retry", true);
		await pause(context, wait, controller.signal);
		wait = Math.min(wait * 2, HEARTBEAT_MS);
	}
}

// 替手机把作答告诉 omp。omp 回 false = 这次审批已经不在了（两头同时答、Mac 那头先到一步）：如实回报，bridge 记一笔。
function answerApproval(context, id, answer) {
	let ok = false;
	try {
		ok = context.resolveToolApproval(id, answer) === true;
	} catch (err) {
		ok = false;
	}
	void post(approvalBody("approval_result", id, { ok }));
}

// 看一眼 omp 的待审批清单：新出现的挂一条请求等手机的作答；不见了的是在 omp 那头结束了、没经手机——报一声，挂着的那条请求
// 由 bridge 放走（aborted = 是这一轮被打断带走的）。只有可代答的才报。
function syncApprovals() {
	const context = ctx;
	if (typeof process.env.HC_TERMINAL_ID !== "string" || !process.env.HC_TERMINAL_ID) return;
	if (!context || typeof context.getPendingToolApprovals !== "function") return;
	if (typeof context.resolveToolApproval !== "function") return;
	let list;
	try {
		list = context.getPendingToolApprovals() || [];
	} catch (err) {
		return;
	}
	const present = new Set();
	for (const item of list) {
		const id = item && item.approvalId;
		if (typeof id !== "string" || !id) continue;
		present.add(id);
		if (item.answerable === false || refused.has(id)) continue;
		if (!holding.has(id)) void holdApproval(item);
	}
	for (const [id, held] of holding) {
		if (present.has(id)) continue;
		holding.delete(id);
		const signal = held.event && held.event.signal;
		// 这条请求不马上自己收走：报备到了 bridge 会把它放走（回一份空话）。自己先收走的话 bridge 那头看到的是「探头走了、作答
		// 交不回去」，卡要等报备到了才撤，正好这时手机的作答会白报一次没送达。bridge 一直不放（它不在、报备没送到）才兜底收走
		void post(approvalBody("approval_gone", id, { aborted: signal && signal.aborted === true }));
		context.setTimeout(() => held.controller.abort(), GONE_RELEASE_WAIT_MS);
	}
	for (const id of refused) if (!present.has(id)) refused.delete(id);
	// 一轮已经结束、也没有挂着等手机的审批了：不用再看了
	if (!running && holding.size === 0) stopApprovalWatch();
}

function startApprovalWatch() {
	running = true;
	if (approvalWatch !== null || !ctx || typeof ctx.setInterval !== "function") return;
	approvalWatch = ctx.setInterval(syncApprovals, APPROVAL_POLL_MS);
	syncApprovals();
}

function stopApprovalWatch() {
	if (approvalWatch === null || !ctx || typeof ctx.clearInterval !== "function") return;
	ctx.clearInterval(approvalWatch);
	approvalWatch = null;
}

// 换会话、清上下文、切换分支：旧会话里的审批 omp 都作废了，挂着的请求收走（不用报 bridge，它同样结束这些卡）
function dropApprovals() {
	stopApprovalWatch();
	running = false;
	for (const held of holding.values()) held.controller.abort();
	holding.clear();
	refused.clear();
}

// ============ 事件 ============

// 换会话时清掉的实时簿记（记录编号不清：同一条会话树上的记录还是那些）
function resetLive() {
	step = null;
	awaitingRow.length = 0;
	landedSteps.clear();
	asyncState.clear();
	asking.clear();
}

function pair(name, context) {
	const sid = sidOf(context);
	if (!sid) return;
	// 已经认出主会话了：之后的 session_start 是别的会话的（子代理、辅助会话）
	if (name === "session_start" && mainSid !== null) return;
	const switched = mainSid !== sid;
	// 用旧会话的 ctx 收走旧会话里挂着等手机的审批
	if (switched || name === "session_clear" || name === "session_tree") dropApprovals();
	if (switched) {
		// 记录编号只在内存里占地方：换会话时清掉，不让它越攒越多（紧接着 markSeen 会把新会话现有的重新记上，行为上不靠它）
		seen.clear();
		resetLive();
	}
	mainSid = sid;
	ctx = context;
	markSeen(context);
	// 清上下文、在会话树里换节点：会话没换，但 omp 现在显示的是另一串对话——进行中的东西不算了
	if (name === "session_clear" || name === "session_tree") resetLive();
	enqueueHello(PAIRING[name], false, name === "session_clear");
}

// 后台调用（task 一类）的进度状态：omp 的 details.async.state（running / completed / failed）
function asyncStateOf(value) {
	const state = value && typeof value === "object" ? value.details : undefined;
	const async = state && typeof state === "object" ? state.async : undefined;
	return async && typeof async.state === "string" ? async.state : null;
}

// 这次运行的结束原因：omp 给最后一条 AI 记录的 stopReason（stop / toolUse / aborted / error…），原样带上去、由 bridge 的词典认；
// 没有 AI 记录 = 空串
function lastStop(messages) {
	let stop = "";
	for (const message of messages || []) {
		if (message && message.role === "assistant" && typeof message.stopReason === "string") stop = message.stopReason;
	}
	return stop;
}

function handle(name, event) {
	switch (name) {
		case "agent_start":
			runCount += 1;
			step = null;
			// 一轮开始：看待审批清单（omp 要审批时手机上才出得了卡）
			startApprovalWatch();
			break;
		case "turn_start":
			step = [`${runPrefix}-${runCount}`, Number(event.turnIndex) || 0];
			break;
		case "message_update": {
			// 片段是热路径：只记片段，不看会话管理器
			const update = event.assistantMessageEvent;
			const kind = update && update.type === "text_delta" ? "text" : update && update.type === "thinking_delta" ? "thinking" : null;
			if (!kind || typeof update.delta !== "string" || !update.delta || !step) return;
			// 这一轮已经落盘了：迟到的片段不报（否则它会在落盘的那条后面又接出一段）
			if (landedSteps.has(requestKey(step))) return;
			enqueue({ seq: nextSeq(), ev: "delta", run: step[0], turn: step[1], block: update.contentIndex, kind, text: update.delta });
			return;
		}
		case "message_end":
			if (event.message && event.message.role === "assistant" && step) {
				awaitingRow.push(step);
				if (awaitingRow.length > AWAITING_LIMIT) awaitingRow.shift();
			}
			break;
		case "tool_execution_start":
			// 这道调用是提问：先报它开始（比 omp 的原生框弹出早一刻），再报工具开始
			if (event.toolName === "ask") {
				const id = typeof event.toolCallId === "string" ? event.toolCallId : "";
				if (id) {
					const args = event.args ?? null;
					const big = JSON.stringify(args)?.length > ASK_CAP;
					const ask = { id, args: big ? null : args, big, t: Date.now() };
					asking.set(id, ask);
					enqueue(questionItem(ask));
				}
			}
			enqueue({
				seq: nextSeq(), ev: "tool_start", id: event.toolCallId, name: event.toolName,
				intent: typeof event.intent === "string" ? event.intent : null,
				args: capStrings(event.args ?? null, FIELD_CAP, "", []),
			});
			break;
		case "tool_execution_end":
			// 这次调用是一道提问：先报它答完了，再报工具结束
			if (event.toolName === "ask") {
				const ended = questionEndItem(event);
				if (ended) enqueue(ended);
			}
			enqueue({
				seq: nextSeq(), ev: "tool_end", id: event.toolCallId, name: event.toolName,
				background: asyncStateOf(event.result) === "running",
			});
			break;
		case "tool_execution_update": {
			const state = asyncStateOf(event.partialResult);
			if (state && state !== "running" && asyncState.get(event.toolCallId) !== state) {
				asyncState.set(event.toolCallId, state);
				enqueue({ seq: nextSeq(), ev: "tool_state", id: event.toolCallId, name: event.toolName, state });
			}
			break;
		}
		case "agent_end":
			enqueue({ seq: nextSeq(), ev: "turn_done", stop: lastStop(event.messages) });
			// 一轮结束：再看一眼清单；没有挂着等手机的审批就不看了（空闲时探头零开销）
			running = false;
			syncApprovals();
			break;
		default:
			break;
	}
	// 会话管理器里新出现的记录（流式片段之外，每个事件都对一遍）
	const manager = managerOf(ctx);
	if (!manager) return;
	const rows = freshRows(manager);
	for (let start = 0; rows && start < rows.length; start += ROWS_PER_ITEM) {
		enqueue({ seq: nextSeq(), ev: "rows", rows: rows.slice(start, start + ROWS_PER_ITEM) });
	}
}

// 一条 question 条目（09）：这次 ask 调用的号、整张表单、探头见到它开始的时刻（重发时不变）；表单太大带不上时不带 args、标 big
function questionItem(ask) {
	const item = { seq: nextSeq(), ev: "question", id: ask.id, args: ask.args, t: ask.t };
	if (ask.big) item.big = true;
	return item;
}

// 一条 question_end 条目（09）：omp 这次提问收到的答案（每个有名字的控件一条）。没答就关了（在 Mac 上按 Esc、这一轮被打断）
// omp 记的是 isError：标 cancelled、不带答案
function questionEndItem(event) {
	const id = typeof event.toolCallId === "string" ? event.toolCallId : "";
	if (!id) return null;
	asking.delete(id);
	const result = event.result;
	const cancelled = event.isError === true || Boolean(result && result.isError);
	const raw = !cancelled && result && result.details && Array.isArray(result.details.answers) ? result.details.answers : [];
	const answers = raw
		.filter((item) => item && typeof item.name === "string" && typeof item.answer === "string")
		.map((item) => ({ name: item.name, answer: item.answer }));
	return { seq: nextSeq(), ev: "question_end", id, cancelled, answers };
}

function onEvent(name) {
	return (event, context) => {
		if (PAIRING[name]) {
			pair(name, context);
			return;
		}
		// 别的会话（子代理、omp 的辅助会话）的事件不理
		if (mainSid === null || sidOf(context) !== mainSid) return;
		ctx = context;
		handle(name, event);
	};
}

export default function (pi) {
	for (const name of Object.keys(PAIRING)) pi.on(name, onEvent(name));
	for (const name of EVENTS) pi.on(name, onEvent(name));
}
