// opencode 插件的实验台（agent-adapters 10 的测试夹具）：把装好的插件按 opencode 界面的方式加载——原生 import 它的 tui.js、
// 照 opencode 的规矩核一眼模块的形状（default 上有 id 与 setup）、调 setup 并记下它交回来的收摊函数——再用一个假的宿主上下文
// 驱动它。同目录给服务端看的空壳 index.js 也照 opencode 服务端的规矩核一眼形状。真 opencode 的三样东西在这里是假件：
// 当前路由（听 stdin 的命令给什么就是什么）、定时器（它要隔多久照记，什么时候响由测试说）、网络（缺省照常发出去，也能攥住
// 一条不回、或不走网络直接回一个状态；它每条报到自带的等待时限不走真实时间，攥多久都不会自己作废，要它到点用 expire）。
// 它发出的每一条请求都记下送到哪、带了什么（口令只记带没带，不记值）。
//
// 用法：bun opencode_probe_harness.mjs <装好的插件目录>
// stdin 每行一条 JSON 命令：
//   {"cmd":"start","term":"t2","route":{…},"version":"2.4.5","routeThrows":false}
//       import 模块、调 setup。term 为 null = 环境里没有终端号；route 缺省是首页 {"type":"home"}；version 缺省 "2.4.5"；
//       routeThrows 为 true = 宿主取当前路由的函数抛错（坏的宿主）
//   {"cmd":"reload",…}   照 opencode 重新加载的样子：先调旧实例的收摊函数，再重新 import（模块从头求值）、调 setup；
//                       参数同 start，省略的沿用上一次的
//   {"cmd":"unload"}     调收摊函数（卸载；之后它不该再有任何动作）
//   {"cmd":"route","route":{…},"routeThrows":false}   换当前路由（插件要等下一眼看路由才发现，见 tick）；也能改 routeThrows
//   {"cmd":"tick"}       让它隔一会儿看一眼当前路由的那个间隔定时器现在响一次
//   {"cmd":"fire"}       让它排的下一次尝试（心跳 / 重试）现在就发生
//   {"cmd":"hold"} / {"cmd":"release"}   攥住它发出的下一条请求不回 / 放开（制造「一条请求还在路上」；只攥那一条，之后的照常发）
//   {"cmd":"answer","status":409}        不走网络，直接回这个状态（status 为 null = 恢复真发；0 = 连不上）
//   {"cmd":"expire"}      让它每条报到自带的等待时限到点（还在等回包的请求按「等太久」作废）
//   {"cmd":"quit"}
// stdout 每行一条观察（看 out 字段）：
//   ready（pid）
//   setup（id、returnsCleanup：setup 有没有交回收摊函数）/ invalid（它为什么不像一个 opencode 界面插件）
//   server（id、valid：给服务端看的空壳像不像一个 opencode 服务端插件）
//   cleaned（收摊函数被调了）
//   timer（delay：它要隔多久再试）/ firedTimer / noTimer
//   poll（delay：它隔多久看一眼当前路由）/ ticked / noPoll
//   held（字段同 posted，但没有 status：一条请求被攥住了，还没回）/ posted（status，0 = 没发出去；url、why、sid、term、
//   agent、ev、pid、probe、agentVersion、hasToken、v、bytes、ms）
import readline from "node:readline";
import { pathToFileURL } from "node:url";

const dir = process.argv[2];
if (!dir) {
  process.stderr.write("usage: bun opencode_probe_harness.mjs <装好的插件目录>\n");
  process.exit(2);
}
const emit = (line) => process.stdout.write(JSON.stringify(line) + "\n");

// 全局定时器的假件：什么时候响由测试说。插件拿到的句柄上没有 unref，它那一下 `unref?.()` 落空，无事
let seq = 0;
const timeouts = new Map();
const intervals = new Map();
globalThis.setTimeout = (callback, ms) => {
  const handle = { id: ++seq };
  timeouts.set(handle, { callback, delay: ms });
  emit({ out: "timer", delay: ms });
  return handle;
};
globalThis.clearTimeout = (handle) => {
  timeouts.delete(handle);
};
globalThis.setInterval = (callback, ms) => {
  const handle = { id: ++seq };
  intervals.set(handle, { callback, delay: ms });
  emit({ out: "poll", delay: ms });
  return handle;
};
globalThis.clearInterval = (handle) => {
  intervals.delete(handle);
};

let gate = null;
let answer = null;
// 插件每条报到自带一个时限（AbortSignal.timeout：等回包等太久就当没送到）。这个时限不走真实时间：实验台和插件挤在同一个
// 进程里，机器忙的时候这个进程被饿住，时限会赶在「bridge 回话」之前到点——攥着的请求被作废。那是机器的忙，不是插件的行为。
// 要一条报到失败用 answer。
const waitingSignals = new Set();
Object.defineProperty(AbortSignal, "timeout", {
  value: () => {
    const controller = new AbortController();
    waitingSignals.add(controller);
    return controller.signal;
  },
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
    url: String(url),
    v: body && body.v,
    why: body && body.why,
    sid: body && body.sid,
    term: body && body.term,
    agent: body && body.agent,
    ev: body && body.ev,
    pid: body && body.pid,
    probe: body && body.probe,
    agentVersion: body && body.agentVersion,
    hasToken: typeof token === "string" && token !== "",
    bytes: typeof (init && init.body) === "string" ? init.body.length : 0,
  };
  const started = performance.now();
  const abortedError = () => Object.assign(new Error("This operation was aborted"), { name: "AbortError" });
  try {
    if (gate) {
      // 只攥这一条：之后的请求照常（重新加载后新实例的报到不该被旧实例那条连累）
      const waiting = gate;
      gate = null;
      emit({ ...base, out: "held" });
      await Promise.race([
        waiting,
        new Promise((_, reject) => init?.signal?.addEventListener("abort", () => reject(abortedError()), { once: true })),
      ]);
    }
    if (answer !== null) {
      if (answer === 0) throw new TypeError("fetch failed");
      emit({ ...base, status: answer, ms: performance.now() - started });
      return new Response("", { status: answer });
    }
    const response = await realFetch(url, init);
    emit({ ...base, status: response.status, ms: performance.now() - started });
    return response;
  } catch (error) {
    emit({ ...base, status: 0, error: String(error), ms: performance.now() - started });
    throw error;
  }
};

// opencode 的界面插件长什么样（它的 isPlugin：default 上有非空字符串 id 与函数 setup）
function pluginShape(mod) {
  const plugin = mod && mod.default;
  if (!plugin || typeof plugin !== "object") return { plugin: null, why: "模块的 default 不是一个对象" };
  if (typeof plugin.id !== "string" || !plugin.id) return { plugin, why: "default 上没有字符串 id" };
  if (typeof plugin.setup !== "function") return { plugin, why: "default 上没有函数 setup" };
  return { plugin, why: null };
}

// 假的宿主上下文：只给插件读到的那两样（opencode 的版本、取当前路由），别的键给个占位，好让「它只碰了这两样」测得出来
let route = { type: "home" };
function context(version) {
  return {
    app: { version, channel: "test" },
    ui: {
      router: {
        current: () => {
          if (options.routeThrows) throw new Error("route unavailable");
          return route;
        },
      },
    },
  };
}

let cleanup = null;
let generation = 0;
let options = { term: "t2", route: { type: "home" }, version: "2.4.5", routeThrows: false };

function applyOptions(command) {
  if ("term" in command) options.term = command.term;
  if ("route" in command) options.route = command.route;
  if ("version" in command) options.version = command.version;
  if ("routeThrows" in command) options.routeThrows = !!command.routeThrows;
  if (options.term === null) delete process.env.HC_TERMINAL_ID;
  else process.env.HC_TERMINAL_ID = options.term;
  route = options.route;
}

function unload() {
  const done = cleanup;
  cleanup = null;
  if (typeof done !== "function") return;
  done();
  emit({ out: "cleaned" });
}

// 照 opencode 加载界面插件的样子：重新 import（上一回加载过的加个查询串，模块从头求值——它删缓存重求值是同一个意思）、
// 核形状、调 setup。`again` = 这是重新加载：旧实例先收摊。
async function load(again) {
  if (again) unload();
  generation += 1;
  const suffix = generation > 1 ? `?reload=${generation}` : "";
  const mod = await import(pathToFileURL(dir + "/tui.js").href + suffix);
  const shape = pluginShape(mod);
  if (!shape.plugin) {
    emit({ out: "invalid", why: shape.why });
    return;
  }
  const returned = shape.plugin.setup(context(options.version));
  cleanup = typeof returned === "function" ? returned : null;
  emit({ out: "setup", id: shape.plugin.id, returnsCleanup: cleanup !== null });
}

// 给服务端看的空壳：照 opencode 服务端的规矩核一眼（default 上有字符串 id 与函数 setup），不调它
async function checkServerStub() {
  let mod;
  try {
    mod = await import(pathToFileURL(dir + "/index.js").href);
  } catch (error) {
    emit({ out: "server", valid: false, why: String(error) });
    return;
  }
  const shape = pluginShape(mod);
  emit({ out: "server", id: shape.plugin ? shape.plugin.id : null, valid: shape.plugin !== null, why: shape.why });
}

const commands = {
  async start(command) {
    applyOptions(command);
    await checkServerStub();
    await load(false);
  },
  async reload(command) {
    applyOptions(command);
    await load(true);
  },
  unload() {
    unload();
  },
  route(command) {
    applyOptions(command);
  },
  fire() {
    // 排着几个时先响等得最短的那个
    const next = [...timeouts.entries()].sort((a, b) => a[1].delay - b[1].delay)[0];
    if (!next) {
      emit({ out: "noTimer" });
      return;
    }
    timeouts.delete(next[0]);
    next[1].callback();
    emit({ out: "firedTimer" });
  },
  tick() {
    const all = [...intervals.entries()];
    if (!all.length) {
      emit({ out: "noPoll" });
      return;
    }
    for (const [, item] of all) item.callback();
    emit({ out: "ticked" });
  },
  hold() {
    gate = new Promise((resolve) => {
      commands.resume = resolve;
    });
  },
  release() {
    if (commands.resume) commands.resume();
    gate = null;
  },
  answer(command) {
    answer = command.status;
  },
  expire() {
    for (const controller of waitingSignals) controller.abort();
    waitingSignals.clear();
  },
  quit() {
    process.exit(0);
  },
};

const lines = readline.createInterface({ input: process.stdin });
lines.on("line", async (line) => {
  let command;
  try {
    command = JSON.parse(line);
  } catch (err) {
    return;
  }
  try {
    await commands[command.cmd]?.(command);
  } catch (error) {
    emit({ out: "harnessError", message: String(error) });
  }
});

emit({ out: "ready", pid: process.pid });
