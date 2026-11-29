// herdr-spike-probe：herdr-chat-bridge 票 00 的实验用探测 Mods。
// 只订阅、只往本机接收端上报；每个事件原样 next(e) 放行，不改任何内容。
// 实验台（spike.py）渲染时把 ENDPOINT_FILE 换成 endpoint.json 的绝对路径；
// 没替换时读不到配置，一律静默不上报。
const PROBE_VERSION = '0.0.0';
const ENDPOINT_FILE = '@@ENDPOINT_FILE@@';
// 单个字符串字段的上报上限（字符）；超出部分截断并标出原长度
const LIMIT = 20000;
// fire 模式下排队中的片段上报上限，超过就丢最旧的并计数
const FIRE_QUEUE_CAP = 300;
const TOKEN_HEADER = 'x-herdr-spike-token';

// 模块级状态：同一会话的各个 hook 共享，模块重载时归零
let seqCounter = 0;
let config = null;
let configErrorLogged = false;
let lastSid = null;
let lastTerm = null;
let failures = [];
let helloTimer = null;

function shrink(value, depth) {
  depth = depth || 0;
  if (value === null) return null;
  if (value === undefined) return { __undef: true };
  const kind = typeof value;
  if (kind === 'string') {
    return value.length > LIMIT
      ? value.slice(0, LIMIT) + '⟪+' + (value.length - LIMIT) + ' 字符未上报⟫'
      : value;
  }
  if (kind === 'number' || kind === 'boolean') return value;
  if (kind === 'function') return '[function]';
  if (kind !== 'object') return String(value);
  if (depth > 14) return '[过深，略]';
  if (Array.isArray(value)) return value.map((item) => shrink(item, depth + 1));
  const out = {};
  for (const key of Object.keys(value)) out[key] = shrink(value[key], depth + 1);
  return out;
}

function base(extra) {
  return Object.assign(
    { v: 1, probe: 'herdr-spike', ver: PROBE_VERSION, t: Date.now(), seq: ++seqCounter },
    extra || {}
  );
}

// 端点配置：{ url, token, helloMs, chunkMode }。fresh 时丢掉缓存重读。
async function loadConfig($, fresh) {
  if (config && !fresh) return config;
  try {
    const r = await $.fs.read(ENDPOINT_FILE);
    const text = typeof r === 'string' ? r : r && typeof r.text === 'string' ? r.text : null;
    config = text ? JSON.parse(text) : null;
    configErrorLogged = false;
  } catch (err) {
    config = null;
    if (!configErrorLogged) {
      configErrorLogged = true;
      failures.push({ t: Date.now(), ev: 'spike.config', error: String((err && err.message) || err) });
    }
  }
  return config;
}

async function post($, payload) {
  // 启动期的几条 session.append 早于 session.start：配置要能在这里懒加载
  if (!config) await loadConfig($, false);
  if (!config || !config.url) return { ok: false, error: 'no-config' };
  const t0 = Date.now();
  try {
    const r = await $.http.fetch(config.url, {
      method: 'POST',
      headers: { 'content-type': 'application/json', [TOKEN_HEADER]: String(config.token || '') },
      body: JSON.stringify(payload),
    });
    const status = typeof r.status === 'number' ? r.status : 200;
    if (status < 200 || status >= 300) return { ok: false, status, ms: Date.now() - t0, error: 'http ' + status };
    return { ok: true, status, ms: Date.now() - t0 };
  } catch (err) {
    return { ok: false, ms: Date.now() - t0, error: String((err && err.message) || err) };
  }
}

// 统一出口：失败记进 failures（下次成功时整批补报）；失败后第一次成功 → 立刻补一声 hello。
async function deliver($, payload) {
  const pending = failures.length;
  const res = await post($, payload);
  if (!res.ok) {
    failures.push({ t: payload.t, ev: payload.ev, phase: payload.phase, ms: res.ms, error: res.error, status: res.status });
    if (failures.length > 600) failures.shift();
    return res;
  }
  if (pending > 0) {
    const batch = failures;
    failures = [];
    await post($, base({
      sid: payload.sid, agentId: null, ev: 'spike.failures', phase: 'batch',
      recoveredBy: payload.ev + (payload.reason ? ':' + payload.reason : ''),
      failures: batch,
    }));
    if (payload.ev !== 'hello') await hello($, 'resync');
  }
  return res;
}

// 报到：带当前会话号、工作目录、加载位置等；reason = start | timer | resync
async function hello($, reason) {
  const info = {};
  for (const [key, read] of [
    ['sid', async () => await $.session.id()],
    ['cwd', async () => await $.session.cwd()],
    ['sessionInfo', async () => await $.session.info()],
    ['hcTerminal', async () => await $.env.get('HC_TERMINAL_ID')],
  ]) {
    try { info[key] = await read(); } catch (err) { info[key] = { error: String((err && err.message) || err) }; }
  }
  lastSid = typeof info.sid === 'string' ? info.sid : lastSid;
  lastTerm = typeof info.hcTerminal === 'string' ? info.hcTerminal : lastTerm;
  try { info.pluginRoot = $.plugin.root; info.pluginName = $.plugin.name; } catch (err) { info.pluginErr = String(err); }
  return deliver($, base({
    sid: info.sid, cwd: info.cwd, sessionInfo: shrink(info.sessionInfo), hcTerminal: info.hcTerminal,
    agentId: null, ev: 'hello', reason, pluginRoot: info.pluginRoot, pluginName: info.pluginName,
    helloMs: config ? config.helloMs : null, chunkMode: config ? config.chunkMode : null, url: config ? config.url : null,
  }));
}

// 事件上报。非片段事件都现取 $.session.id()（子代理的事件里它报什么正是要测的）
async function report($, ev, phase, e, extra) {
  let sid = lastSid;
  if (ev !== 'turn.step' || phase !== 'chunk') {
    try { sid = await $.session.id(); } catch (err) { sid = null; }
    lastSid = sid;
  }
  let body;
  try { body = shrink(e); } catch (err) { body = { shrinkError: String((err && err.message) || err) }; }
  // extra：所属请求的 agentId / turnId、片段到达时刻等，原样并进报告；
  // 片段自己不带 agentId，这里用所属请求的覆盖上面取到的 null
  return deliver($, base(Object.assign({
    sid, term: lastTerm, agentId: e && e.agentId !== undefined ? e.agentId : null, ev, phase, e: body,
  }, extra)));
}

export function register(on) {
  // 会话启动（以及模块重载）时报到一次，并起心跳定时器
  on('session.start', async ($, e, next) => {
    await loadConfig($, true);
    await hello($, 'start');
    if (helloTimer) { try { helloTimer.cancel(); } catch (err) { /* 已停 */ } }
    const every = config && config.helloMs ? config.helloMs : 0;
    if (every > 0) {
      helloTimer = $.clock.every(every, async function () {
        await loadConfig($, true);
        await hello($, 'timer');
      });
    }
    return next(e);
  });

  on('session.end', async ($, e, next) => {
    await report($, 'session.end', 'pre', e);
    return next(e);
  });

  on('session.compact', async ($, e, next) => {
    await report($, 'session.compact', 'pre', e);
    return next(e);
  });

  on('session.stop', async ($, e, next) => {
    await report($, 'session.stop', 'pre', e);
    return next(e);
  });

  on('session.measure', async ($, e, next) => {
    await report($, 'session.measure', 'pre', e);
    return next(e);
  });

  // 一条记录「存进去之前」报一次，next(e) 落定（记录已留下）再报一次；uuid 是否等于文件行、
  // 什么时候触发、隔多久落盘，都是前提 1、2 要测的
  on('session.append', async ($, e, next) => {
    await report($, 'session.append', 'pre', e);
    const kept = await next(e);
    await report($, 'session.append', 'kept', kept);
    return kept;
  });

  on('prompt.submit', async ($, e, next) => {
    await report($, 'prompt.submit', 'pre', e);
    return next(e);
  });

  on('agent.spawn', async ($, e, next) => {
    await report($, 'agent.spawn', 'pre', e);
    return next(e);
  });

  on('turn.start', async ($, e, next) => {
    await loadConfig($, true);
    await report($, 'turn.start', 'pre', e);
    return next(e);
  });

  // 模型层的流：begin → 每个片段 → done。片段必须逐段 yield 透传，最后 return 结束值
  on('turn.step', async function* ($, e, next) {
    await report($, 'turn.step', 'begin', e);
    const stream = await next(e);
    // 片段本身不带 agentId / turnId：是哪个循环（主会话还是某个子代理）的，只有这一请求的事件上才有
    const loop = { agentId: e.agentId === undefined ? null : e.agentId, turnId: e.turnId, stepIndex: e.index };
    const fire = !!config && config.chunkMode === 'fire';
    let queue = Promise.resolve();
    let pending = 0;
    let dropped = 0;
    let sent = 0;
    for (;;) {
      const step = await stream.next();
      if (step.done) {
        if (fire) {
          // 不等后台队列：钩子都返回了，排着队的上报还发不发得完，正是要量的
          queue
            .then(() => report($, 'turn.step', 'drained', { queued: sent, dropped }, loop))
            .catch(() => {});
        }
        await report($, 'turn.step', 'done', step.value, Object.assign({}, loop, fire ? { queued: sent, dropped } : {}));
        return step.value;
      }
      if (fire) {
        if (pending > FIRE_QUEUE_CAP) {
          dropped += 1;
        } else {
          pending += 1;
          sent += 1;
          const chunk = step.value;
          const arrived = Date.now();  // 片段到达的时刻；t 是这条上报真正发出去的时刻
          queue = queue.then(() => report($, 'turn.step', 'chunk', chunk, Object.assign({ arrived }, loop)))
            .then(() => { pending -= 1; }, () => { pending -= 1; });
        }
      } else {
        await report($, 'turn.step', 'chunk', step.value, loop);
      }
      yield step.value;
    }
  });

  on('turn.complete', async ($, e, next) => {
    await report($, 'turn.complete', 'pre', e);
    return next(e);
  });

  on('tool.check', async ($, e, next) => {
    await report($, 'tool.check', 'before', e);
    return next(e);
  });

  on('tool.run', async ($, e, next) => {
    await report($, 'tool.run', 'before', e);
    return next(e);
  });

  // 工具调用：执行前、执行后各报一次；结果原样返回
  on('tool.call', async ($, e, next) => {
    await report($, 'tool.call', 'before', e);
    const result = await next(e);
    await report($, 'tool.call', 'after', result);
    return result;
  });
}
