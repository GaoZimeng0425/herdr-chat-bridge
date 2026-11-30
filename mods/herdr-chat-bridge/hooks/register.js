// herdr-chat-bridge：把 Claude Code 会话里的内容实时报给 Mac 上的 HerdrChatBridge（mods-live-channel 02）。
//
// 只订阅、只往本机上报；每个事件原样 next(e) 放行，不改任何内容。手机发消息走另一条路（hc），不在这里。
// 报出去的只有会话里的内容：会话开始时报个到（hello），模型正文逐段（delta），助手记录落盘时
// （append：正文行与思考行——思考行决定消息编号，必须一起报），一轮结束（turn_done）。
// 用户输入、思考片段、工具调用这些留给后面的票（05、06）。
//
// 线上格式（v1）与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ModsReport.swift 的头注释里。
// 票 00 实测出来的硬要求（都会让上报悄悄失效，改之前先看 .scratch/mods-live-channel/issues/00-spike-premises.md）：
//   · session.append 按门匹配着订阅（否则会话里会多出一行「herdr-chat-bridge: its session.append hook was skipped」）；
//   · 读配置要懒加载：启动期就有事件，配置文件每次用到时重读（bridge 换端口不用重装）；
//   · 正文片段的上报不等待——等的话每段正文都要晚一个往返才到终端；
//   · 片段必须逐段 yield 往上透传，最后 return 结束值，否则吞掉模型输出；
//   · 带 agentId 的是子代理的请求与记录（带着主会话号报上来），一律不报；
//   · 流式路径上（turn.step）的上报一律不等回包：等的话模型请求会被 bridge 的快慢拖住。

const REPORT_VERSION = 1;
const PLUGIN_VERSION = '0.1.0';
const TOKEN_HEADER = 'X-Herdr-Mods-Token';
// bridge 的地址与口令：Mac app 写在 Mods 目录里的生成文件
const CONFIG_FILE = 'endpoint.json';
// 排着队还没发完的正文片段上限；超过就丢（这一段落盘后会被正式消息整条取代）
const PENDING_CHUNKS_MAX = 300;
// 等一条上报发完的最长时间：记录落盘、一轮结束不能被 bridge 拖住
const SEND_WAIT_MS = 2000;

// 模块级状态：同一会话的各个 hook 共享，模块重载时归零
let config = null;
// 上报串行发出：上一条发出（等到回包或失败）才发下一条，bridge 按到达顺序落地
let queue = Promise.resolve();
let pendingChunks = 0;
// 当前这次模型请求（turn.step 的 turnId 与序号）：同一请求的各行归一条消息
let currentStep = null;
let lastSid = null;
let lastTerm = null;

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

// 一段正文上报入队，不等回包。排着队还没发完的片段有上限：bridge 很慢或积压时多出来的片段丢掉
//（这一段落盘后会被正式消息整条取代）。配置没读到（没有 bridge 的地址）就不报。
function reportChunk($, chunk) {
  if (!config || pendingChunks >= PENDING_CHUNKS_MAX) return;
  pendingChunks += 1;
  send($, envelope('delta', {
    step: { turn: currentStep.turn, index: currentStep.index },
    block: chunk.index,
    kind: 'text',
    text: chunk.text || '',
  }), false);
  queue.then(() => { pendingChunks -= 1; });
}

// 入队。wait = 等它发完再返回（最多 SEND_WAIT_MS 毫秒）——块落盘、一轮结束这类少量上报可以等，
// 正文片段不等。
function send($, payload, wait) {
  const run = queue.then(() => post($, payload));
  queue = run.catch(() => {});
  if (!wait) return null;
  return Promise.race([run.catch(() => false), new Promise((resolve) => setTimeout(() => resolve(null), SEND_WAIT_MS))]);
}

// 会话号变了（刚启动、/clear、/resume）就先为新的会话号报个到。/clear 之后没有新的 session.start，
// 只能靠「每次请求开始时对一下会话号」发现。wait：等这一声发完再返回——在流式路径上（turn.step）不能等，
// 那里不等；先后次序由串行队列保证，不靠等。
async function syncSession($, wait) {
  const sid = await currentSessionId($);
  if (!sid || sid === lastSid) return;
  lastSid = sid;
  lastTerm = await currentTerminal($);
  await send($, envelope('hello', { plugin: pluginInfo($) }), wait);
}

export function register(on) {
  on('session.start', async ($, e, next) => {
    try {
      await refreshConfig($);
      await syncSession($, true);
    } catch (err) {
      // 上报出任何错都不能挡住会话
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
        await syncSession($, true);
        // signature 是一长串不透明的签名，bridge 用不上，不带
        const content = message.content.map((b) => {
          if (b.type === 'thinking') return { type: 'thinking', thinking: b.thinking || '' };
          if (b.type === 'redacted_thinking') return { type: 'redacted_thinking' };
          return { type: 'text', text: b.text || '' };
        });
        await send($, envelope('append', {
          step: { turn: currentStep.turn, index: currentStep.index },
          uuid: e.uuid,
          message: { type: 'assistant', role: message.role, content: content },
        }), true);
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
        if (main && chunk && chunk.kind === 'text') {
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

  on('turn.complete', async ($, e, next) => {
    try {
      // 还没为任何会话号报过到（比如这一轮早于 session.start）：没有会话号的上报 bridge 认不出，不报
      if (!e.agentId && lastSid) {
        await send($, envelope('turn_done', { aborted: !!e.isAborted }), true);
      }
    } catch (err) {
      // 不挡会话
    }
    return next(e);
  });
}
