// herdr-chat-bridge：把 Claude Code 会话里的内容实时报给 Mac 上的 HerdrChatBridge（mods-live-channel 02、04）。
//
// 只订阅、只往本机上报；每个事件原样 next(e) 放行，不改任何内容。手机发消息走另一条路（hc），不在这里。
// 报出去的只有会话里的内容：报到（hello：会话开始时一次、之后每隔 HEARTBEAT_MS 一次、任何一次上报失败之后的
// 第一次成功之前也补一声——都带着进行中各块的全文），模型正文与思考逐段（delta），助手记录落盘时
// （append：正文行与思考行——思考行决定消息编号，必须一起报），你发的一句话（prompt：prompt.submit 的原文）
// 与它那一行用户记录落盘时（append，prompt 门），一轮结束（turn_done，带上还在等落盘的输入）。
// 工具调用留给后面的票（06）。
//
// 线上格式（v1）与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ModsReport.swift 的头注释里。
// 票 00 实测出来的硬要求（都会让上报悄悄失效，改之前先看 .scratch/mods-live-channel/issues/00-spike-premises.md）：
//   · session.append 按门匹配着订阅（否则会话里会多出一行「herdr-chat-bridge: its session.append hook was skipped」）；
//   · 读配置要懒加载：启动期就有事件，配置文件每次用到时重读（bridge 换端口不用重装）；
//   · 正文片段的上报不等待——等的话每段正文都要晚一个往返才到终端；
//   · 片段必须逐段 yield 往上透传，最后 return 结束值，否则吞掉模型输出；
//   · 带 agentId 的是子代理的请求与记录（带着主会话号报上来），一律不报；
//   · 流式路径上（turn.step）的上报一律不等回包：等的话模型请求会被 bridge 的快慢拖住；
//   · 心跳用 $.clock.every（实测间隔 5001–5003 毫秒，空闲、跑长工具、/clear 之后都照常）：bridge 重启后，
//     开着的会话靠它在一个间隔内重新被认出。

const REPORT_VERSION = 1;
const PLUGIN_VERSION = '0.3.0';
const TOKEN_HEADER = 'X-Herdr-Mods-Token';
// bridge 的地址与口令：Mac app 写在 Mods 目录里的生成文件
const CONFIG_FILE = 'endpoint.json';
// 心跳间隔：每次重读配置（bridge 换了端口也跟得上）、报一声 hello（带进行中各块的全文）
const HEARTBEAT_MS = 5000;
// 排着队还没发完的正文片段上限；超过就丢（这一段落盘后会被正式消息整条取代）
const PENDING_CHUNKS_MAX = 300;
// 等一条上报发完的最长时间：记录落盘、一轮结束不能被 bridge 拖住
const SEND_WAIT_MS = 2000;
// 块的种类在响应里的先后（与 bridge 同一条规则）：思考在前、正文在后
const BLOCK_ORDER = { thinking: 0, text: 1 };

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
// 你发的每句话的编号：会话内递增，带上模块起来的时刻，模块重载后也不和之前的撞
const PROMPT_EPOCH = Date.now().toString(36);
let promptSeq = 0;
// 这一轮进行中的各块：「轮 / 请求序号 / 块下标」→ { step, block, kind, 到目前为止的全文 text }；
// 你发的还没落盘的话：「prompt/编号」→ { prompt, kind: 'user_input', text, queuedIn（回复进行中发的：那一轮的 turnId）}。
// 落盘的块从这里剪掉（与 bridge 撤块的规则一致），一轮结束清空。没有 bridge（没配置）时也记着：
// bridge 中途才起来的话，第一声 hello 就能交出整块
const liveBlocks = new Map();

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
  config = await readConfig($);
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
  return Array.from(liveBlocks.values()).map((b) => (b.kind === 'user_input'
    ? { kind: 'user_input', prompt: b.prompt, text: b.text }
    : { step: { turn: b.step.turn, index: b.step.index }, block: b.block, kind: b.kind, text: b.text }));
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
  } else {
    synced = false;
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
  synced = false;
  await send($, helloPayload($), wait);
  return true;
}

// 入队一条事件上报：bridge 那头还没有这条会话的话，先补一声 hello 排在它前面
async function report($, ev, extra, wait) {
  if (!(await syncSession($, false)) && !synced) send($, helloPayload($), false);
  return send($, envelope(ev, extra), wait);
}

// 落盘的块从进行中的集合里剪掉：与 bridge 撤块同一条规则——思考行落盘只收思考的（正文还在往外流），
// 正文行落盘连思考的一起收。不剪的话下一次心跳会把已经落盘的内容又报成新的块
function forgetLanded(step, message) {
  let frontier = -1;
  for (const b of message.content) {
    if (b && (b.type === 'text' || b.type === 'thinking')) frontier = Math.max(frontier, BLOCK_ORDER[b.type]);
  }
  for (const [key, b] of liveBlocks) {
    if (b.kind === 'user_input') continue;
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
        synced = false;
      }
      send($, helloPayload($), false);
    } catch (err) {
      // 这一声算了，下一个间隔再来
    }
  });
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    try {
      await refreshConfig($);
      await syncSession($, true);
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

  // 一行记录存进去之前。只订 response 这一门，且只报助手记录里的正文块、思考块与加密的思考块（redacted_thinking）：
  // 思考行先于正文落盘，消息编号取的是它的 uuid，不报的话手机上这条消息的编号会与文件对不上；
  // redacted_thinking 同理（它可能是一行的头一种块），内容是加密的数据，bridge 用不上，只报个类型。
  on('session.append', { door: 'response' }, async ($, e, next) => {
    try {
      const message = e.message;
      if (!e.agentId && currentStep && message && message.type === 'assistant' && Array.isArray(message.content)
          && message.content.every((b) => b && (b.type === 'text' || b.type === 'thinking' || b.type === 'redacted_thinking'))) {
        // signature 是一长串不透明的签名，bridge 用不上，不带
        const content = message.content.map((b) => {
          if (b.type === 'thinking') return { type: 'thinking', thinking: b.thinking || '' };
          if (b.type === 'redacted_thinking') return { type: 'redacted_thinking' };
          return { type: 'text', text: b.text || '' };
        });
        // 要补 hello 的话它排在这一行前面、带着这一块（这一行落盘后 bridge 才撤它），与平时的先后一致
        await report($, 'append', {
          step: { turn: currentStep.turn, index: currentStep.index },
          uuid: e.uuid,
          message: { type: 'assistant', role: message.role, content: content },
        }, true);
        forgetLanded(currentStep, message);
      }
    } catch (err) {
      // 同上：不挡会话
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
        if (config) await report($, 'prompt', { prompt: id, text: text }, false);
      }
    } catch (err) {
      // 不挡你的输入
    }
    return next(e);
  });

  // 你那句话的用户记录存进去之前（prompt 门；排队时 queue 门那一条不落进文件，不订）。只报配得上话的：
  // 落的是哪几句由这里定（bridge 按编号撤那几块），配不上的（命令等）不报。
  on('session.append', { door: 'prompt' }, async ($, e, next) => {
    try {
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
    } catch (err) {
      // 不挡会话
    }
    return next(e);
  });

  on('turn.complete', async ($, e, next) => {
    try {
      if (!e.agentId) {
        // 回复进行中发的话（排队）要等它前面的几轮都结束才落盘：一律留着，直到落盘——同一轮里排了两句时，
        // 第二句要跨过第一句那一轮（05 评审指出，p05q2 实测）。别的（没落盘的半截、没排队却没配上记录的输入）都丢
        const waiting = [];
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
