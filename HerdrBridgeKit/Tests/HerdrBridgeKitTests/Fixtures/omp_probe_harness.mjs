// omp 探头的实验台（agent-adapters 05 的测试夹具）：把装好的探头按 omp 的方式加载——原生 import 它的模块、调它的
// 工厂——再用一个假的 pi / ctx 驱动它。真 omp 的三样东西在这里是假件：会话事件（听 stdin 的命令发）、omp 给扩展的
// 定时器（它要隔多久照记，什么时候响由测试说）、会话管理器（命令给什么会话就是什么）。它发出的每一条 HTTP 请求都
// 照常送出去，顺手记下送到哪、带了什么（口令只记带没带，不记值）。
//
// 用法：bun omp_probe_harness.mjs <装好的探头目录>
// stdin 每行一条 JSON 命令：
//   {"cmd":"start","term":"t2","sid":"s-a","file":"/tmp/s-a.jsonl"}  调工厂、发 session_start；term 为 null = 环境里没有终端号
//   {"cmd":"event","name":"session_switch","sid":"s-b","file":"…"}    换会话身份（sid 可省 = 不换），发这个事件
//   {"cmd":"fire"}                                                    让它排的下一次尝试现在就发生
//   {"cmd":"quit"}
// stdout 每行一条观察（看 out 字段）：
//   ready（pid）/ handler（name：它订阅了什么）
//   fired（name、returned：sync = 回调没等网络就返回了，promise = 交出了一个 promise）
//   timer（delay：它要隔多久再试）/ firedTimer / noTimer
//   posted（status，0 = 没发出去；why、sid、term、agent、ev、pid、file、probe、agentVersion、hasToken、ms）
import readline from "node:readline";
import { pathToFileURL } from "node:url";

const dir = process.argv[2];
if (!dir) {
  process.stderr.write("usage: bun omp_probe_harness.mjs <装好的探头目录>\n");
  process.exit(2);
}
const emit = (line) => process.stdout.write(JSON.stringify(line) + "\n");

// omp 给扩展的定时器（ManagedTimers）的假件
let timer = null;
function managedSetTimeout(callback, ms) {
  timer = { callback, delay: ms };
  emit({ out: "timer", delay: ms });
  return timer;
}
function managedClear(handle) {
  if (timer === handle) timer = null;
}

// 看着它发出的每一条请求（照常送出去）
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
  };
  const started = performance.now();
  try {
    const response = await realFetch(url, init);
    emit({ ...base, status: response.status, ms: performance.now() - started });
    return response;
  } catch (error) {
    emit({ ...base, status: 0, error: String(error), ms: performance.now() - started });
    throw error;
  }
};

let session = { sid: null, file: null };
let factoryCalled = false;
const handlers = new Map();
const pi = {
  on(name, handler) {
    handlers.set(name, handler);
    emit({ out: "handler", name });
  },
};
function context() {
  return {
    sessionManager: { getSessionId: () => session.sid, getSessionFile: () => session.file },
    setTimeout: managedSetTimeout,
    clearTimer: managedClear,
  };
}
async function fire(name) {
  const handler = handlers.get(name);
  if (!handler) {
    emit({ out: "noHandler", name });
    return;
  }
  const returned = handler({ type: name }, context());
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
      session = { sid: cmd.sid ?? null, file: cmd.file ?? null };
      if (!factoryCalled) {
        factory(pi);
        factoryCalled = true;
      }
      await fire("session_start");
      return;
    }
    case "event": {
      if (cmd.sid !== undefined) session = { sid: cmd.sid, file: cmd.file ?? null };
      await fire(String(cmd.name));
      return;
    }
    case "fire": {
      if (!timer) {
        emit({ out: "noTimer" });
        return;
      }
      const current = timer;
      timer = null;
      current.callback();
      emit({ out: "firedTimer", delay: current.delay });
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
