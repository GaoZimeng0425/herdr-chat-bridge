// omp 探头的实验台（agent-adapters 05 的测试夹具）：把装好的探头按 omp 的方式加载——原生 import 它的模块、调它的
// 工厂——再用一个假的 pi / ctx 驱动它。真 omp 的四样东西在这里是假件：会话事件（听 stdin 的命令发）、omp 给扩展的
// 定时器（它要隔多久照记，什么时候响由测试说）、会话管理器（命令给什么会话、什么记录就是什么）、网络（缺省照常发出去，
// 也能攥住不回、或不走网络直接回一个状态；它每条上报自带的等待时限不走真实时间，攥多久都不会自己作废）。
// 它发出的每一条请求都记下送到哪、带了什么（口令只记带没带，不记值）。
//
// 用法：bun omp_probe_harness.mjs <装好的探头目录>
// stdin 每行一条 JSON 命令：
//   {"cmd":"start","term":"t2","sid":"s-a","file":"/tmp/s-a.jsonl","entries":[…]}
//       调工厂、发 session_start（这条会话的会话管理器里先有 entries）；term 为 null = 环境里没有终端号
//   {"cmd":"event","name":"message_end","sid":"s-a","file":"…","payload":{…},"entries":[…]}
//       往这条会话的会话管理器末尾接上 entries，再发这个事件（payload 是事件对象，缺省只有 type）；
//       sid 省略 = 上一次的那条会话
//   {"cmd":"fire"}                       让它排的下一次尝试现在就发生（排着几个时先响等得最短的那个）
//   {"cmd":"tick"}                       让它看待审批清单的间隔定时器现在响一次（agent-adapters 08）
//   {"cmd":"approvals","list":[…]}       omp 的待审批清单（这条会话的；省略 list = 清空）。每项是 omp 的
//                                       tool_approval_requested 事件对象（approvalId、toolCallId、toolName、prompt、answerable…；
//                                       `aborted: true` = 这次调用的打断信号已经触发）
//   {"cmd":"hold"} / {"cmd":"release"}   攥住它发出的请求不回 / 放开（制造「一个请求还在路上」）
//   {"cmd":"answer","status":422}        不走网络，直接回这个状态（status 为 null = 恢复真发；0 = 连不上；
//                                       带 "ev":"approval" 时只对这种上报这样，别的照常真发）
//   {"cmd":"abort","id":"…"}            这条审批所属的那次调用的打断信号触发了（清单里它下次看时就不在了）
//   {"cmd":"quit"}
// stdout 每行一条观察（看 out 字段）：
//   ready（pid）/ handler（name：它订阅了什么）/ noHandler（name）/ noSession
//   fired（name、returned：sync = 回调没等网络就返回了，promise = 交出了一个 promise）
//   timer（delay：它要隔多久再试）/ firedTimer / noTimer
//   watch（delay：它隔多久看一眼待审批清单）/ unwatch / ticked
//   posted（status，0 = 没发出去；why、sid、term、agent、ev、pid、file、probe、agentVersion、hasToken、clear、
//           items（实时上报带的条目，逐条原样）、id / call / tool / prompt（审批上报带的）、aborted、ok、
//           bytes（请求体多大）、ms）
//   held（字段同 posted，但没有 status：一条审批请求刚挂出去——手机的作答到了之前它一直没有回话，所以 posted / replied
//        都要等）
//   replied（ev、id、body：bridge 给一条挂着的审批请求回的话）/ resolved（id、answer、ok：它替手机答了 omp 的哪条审批）
//   aborted（id：探头自己收走了它挂着的哪条审批请求；bridge 放走的算 replied，不算它）
import readline from "node:readline";
import { pathToFileURL } from "node:url";

const dir = process.argv[2];
if (!dir) {
  process.stderr.write("usage: bun omp_probe_harness.mjs <装好的探头目录>\n");
  process.exit(2);
}
const emit = (line) => process.stdout.write(JSON.stringify(line) + "\n");

// omp 给扩展的定时器（ManagedTimers）的假件：超时可以同时排几个（等得最短的先响），看待审批清单的间隔另记
let timerSeq = 0;
const timeouts = new Map();
const intervals = new Map();
function managedSetTimeout(callback, ms) {
  const handle = { id: ++timerSeq };
  timeouts.set(handle, { callback, delay: ms, seq: timerSeq });
  emit({ out: "timer", delay: ms });
  return handle;
}
function managedClear(handle) {
  timeouts.delete(handle);
}
function managedSetInterval(callback, ms) {
  const handle = { id: ++timerSeq };
  intervals.set(handle, callback);
  emit({ out: "watch", delay: ms });
  return handle;
}
function managedClearInterval(handle) {
  intervals.delete(handle);
  emit({ out: "unwatch" });
}

// 网络：缺省照常发出去；hold = 攥住不回（放开前到的请求都等在门口）；answer = 不走网络直接回一个状态
// （answerFor 限定了只对哪种上报；null = 全部）
let gate = null;
let answer = null;
let answerFor = null;
// 探头每条上报自带一个时限（AbortSignal.timeout：等回包等太久就当没送到）。这个时限不走真实时间：实验台和探头挤在同一个
// 进程里，机器忙的时候这个进程被饿住，时限会赶在「bridge 回话」之前到点——攥着的请求被作废，后面的凑批跟着乱。那是机器的忙，
// 不是探头的行为。要一条上报失败用 answer。
Object.defineProperty(AbortSignal, "timeout", {
  value: () => new AbortController().signal,
  configurable: true,
  writable: true,
});

const realFetch = globalThis.fetch;
globalThis.fetch = async (url, init) => {
  let body = null;
  try {
    body = JSON.parse(init.body);
  } catch (err) {
    body = null;
  }
  const headers = (init && init.headers) || {};
  const token = headers["X-Herdr-Mods-Token"];
  const base = {
    out: "posted",
    why: body && body.why,
    sid: body && body.sid,
    term: body && body.term,
    agent: body && body.agent,
    ev: body && body.ev,
    pid: body && body.pid,
    file: body && body.file,
    probe: body && body.probe,
    agentVersion: body && body.agentVersion,
    hasToken: typeof token === "string" && token !== "",
    clear: body && body.clear === true ? true : undefined,
    items: body && body.ev === "live" ? body.items : undefined,
    id: body && body.id,
    call: body && body.call,
    tool: body && body.tool,
    prompt: body && body.prompt,
    aborted: body && typeof body.aborted === "boolean" ? body.aborted : undefined,
    ok: body && typeof body.ok === "boolean" ? body.ok : undefined,
    bytes: typeof (init && init.body) === "string" ? init.body.length : 0,
  };
  const started = performance.now();
  const signal = init && init.signal;
  // 挂着的审批请求：挂出去的那一刻记一笔（它要等手机的作答，回话可能很久以后才来）
  if (body && body.ev === "approval") {
    emit({ ...base, out: "held" });
    // 探头自己收走这条请求的那一刻。真 fetch 会就此断开，这里也断（bridge 放走的请求是有回话的，不走这里）
    const noteRetracted = () => emit({ out: "aborted", id: body.id });
    if (signal && signal.aborted) noteRetracted();
    else signal?.addEventListener("abort", noteRetracted, { once: true });
  }
  const abortedError = () => Object.assign(new Error("This operation was aborted"), { name: "AbortError" });
  try {
    if (signal && signal.aborted) throw abortedError();
    if (gate) {
      await Promise.race([
        gate,
        new Promise((_, reject) => signal?.addEventListener("abort", () => reject(abortedError()), { once: true })),
      ]);
    }
    const direct = answer !== null && (answerFor === null || answerFor === (body && body.ev));
    if (direct && answer === 0) throw new TypeError("fetch failed");
    if (direct) {
      emit({ ...base, status: answer, ms: performance.now() - started });
      return new Response("", { status: answer });
    }
    const response = await realFetch(url, init);
    emit({ ...base, status: response.status, ms: performance.now() - started });
    // 挂着的审批请求等来了 bridge 的话：记下回了什么
    if (body && body.ev === "approval") {
      const json = await response.clone().json().catch(() => null);
      emit({ out: "replied", ev: body.ev, id: body.id, body: json });
    }
    return response;
  } catch (error) {
    emit({ ...base, status: 0, error: String(error), ms: performance.now() - started });
    throw error;
  }
};

// omp 的审批（omp 19.4.4 起扩展能代答，agent-adapters 08）的假件：每个会话号一份待审批清单，照 omp 的规矩——
// 代答一条挂着的 → 清单里去掉它、回 true；清单里没有的 → 回 false
const approvals = new Map();
// 每条审批所属调用的打断信号（真 omp 给的是活的 AbortSignal：调用被打断时 aborted 翻成 true）
const signals = new Map();
function context(session) {
  return {
    sessionManager: {
      getSessionId: () => session.sid,
      getSessionFile: () => session.file,
      getEntries: () => session.entries,
    },
    setTimeout: managedSetTimeout,
    clearTimer: managedClear,
    setInterval: managedSetInterval,
    clearInterval: managedClearInterval,
    getPendingToolApprovals: () =>
      (approvals.get(session.sid) ?? []).map((item) => {
        if (!signals.has(item.approvalId)) signals.set(item.approvalId, { aborted: !!item.aborted });
        return { ...item, sessionId: session.sid, signal: signals.get(item.approvalId) };
      }),
    resolveToolApproval: (id, answer) => {
      const open = approvals.get(session.sid) ?? [];
      const ok = open.some((item) => item.approvalId === id);
      if (ok) {
        approvals.set(session.sid, open.filter((item) => item.approvalId !== id));
        signals.delete(id);
      }
      emit({ out: "resolved", id, answer, ok });
      return ok;
    },
  };
}

// 会话管理器的假件：每个会话号一份（主会话、子代理的会话…各是各的）
const sessions = new Map();
let current = null;
function sessionOf(sid, file) {
  if (!sessions.has(sid)) sessions.set(sid, { sid, file: file ?? null, entries: [] });
  else if (file !== undefined) sessions.get(sid).file = file;
  return sessions.get(sid);
}
let factoryCalled = false;
const handlers = new Map();
const pi = {
  on(name, handler) {
    handlers.set(name, handler);
    emit({ out: "handler", name });
  },
};
async function fire(name, session, payload) {
  const handler = handlers.get(name);
  if (!handler) {
    emit({ out: "noHandler", name });
    return;
  }
  const returned = handler(payload ?? { type: name }, context(session));
  const waits = returned !== undefined && returned !== null && typeof returned.then === "function";
  emit({ out: "fired", name, returned: waits ? "promise" : "sync" });
  if (waits) await returned.then(() => {}, () => {});
}

const loaded = await import(pathToFileURL(dir + "/index.js").href);
const factory = typeof loaded === "function" ? loaded : loaded.default;
if (typeof factory !== "function") {
  emit({ out: "error", error: "探头的默认导出不是函数" });
  process.exit(3);
}

async function handle(cmd) {
  switch (cmd.cmd) {
    case "start": {
      if (cmd.term === undefined || cmd.term === null) delete process.env.HC_TERMINAL_ID;
      else process.env.HC_TERMINAL_ID = String(cmd.term);
      current = sessionOf(cmd.sid ?? null, cmd.file);
      current.entries.push(...(cmd.entries ?? []));
      if (!factoryCalled) {
        factory(pi);
        factoryCalled = true;
      }
      await fire("session_start", current);
      return;
    }
    case "event": {
      if (cmd.sid !== undefined) current = sessionOf(cmd.sid, cmd.file);
      if (!current) {
        emit({ out: "noSession" });
        return;
      }
      current.entries.push(...(cmd.entries ?? []));
      await fire(String(cmd.name), current, cmd.payload);
      return;
    }
    case "fire": {
      if (timeouts.size === 0) {
        emit({ out: "noTimer" });
        return;
      }
      const [handle, pending] = [...timeouts].sort(
        (a, b) => a[1].delay - b[1].delay || a[1].seq - b[1].seq,
      )[0];
      timeouts.delete(handle);
      pending.callback();
      emit({ out: "firedTimer", delay: pending.delay });
      return;
    }
    case "tick": {
      emit({ out: "ticked", watchers: intervals.size });
      for (const callback of intervals.values()) callback();
      return;
    }
    case "approvals": {
      approvals.set(current ? current.sid : null, cmd.list ?? []);
      return;
    }
    case "hold": {
      if (!gate) gate = new Promise((resolve) => {
        releaseGate = resolve;
      });
      return;
    }
    case "release": {
      if (releaseGate) releaseGate();
      gate = null;
      releaseGate = null;
      return;
    }
    case "answer": {
      answer = cmd.status === undefined ? null : cmd.status;
      answerFor = typeof cmd.ev === "string" ? cmd.ev : null;
      return;
    }
    case "abort": {
      const signal = signals.get(cmd.id);
      if (signal) signal.aborted = true;
      return;
    }
    case "quit":
      // 让还没写完的 stdout 落地
      await new Promise((resolve) => setTimeout(resolve, 50));
      process.exit(0);
      return;
    default:
      emit({ out: "unknownCommand", cmd: cmd.cmd });
  }
}
let releaseGate = null;

emit({ out: "ready", pid: process.pid });
const lines = readline.createInterface({ input: process.stdin });
lines.on("line", (line) => {
  if (!line.trim()) return;
  let cmd;
  try {
    cmd = JSON.parse(line);
  } catch (err) {
    emit({ out: "badCommand" });
    return;
  }
  handle(cmd).catch((error) => emit({ out: "error", error: String(error) }));
});
lines.on("close", () => process.exit(0));
