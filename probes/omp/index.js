// herdr-chat-bridge omp 探头（agent-adapters 05）：向 Mac 上的 HerdrChatBridge 报「这个 hc 终端里现在是哪条 omp 会话」。
//
// omp 把这个目录当扩展加载（~/.omp/agent/extensions/herdr-chat-bridge/index.js；omp 无条件扫描那个目录，不写 omp 的
// 配置文件、不碰审批设置）。只上行、只往本机回环上报、带口令；只订阅会话事件，不改 omp 的任何行为、不注册任何界面上的东西。
// 手机上看到的 omp 内容（历史、实时）不在这里报（06 / 07 票另加）。
//
// 报什么：一声报到（hello）——终端号（探头自己进程环境里的 HC_TERMINAL_ID：herdr 起终端时放进去的）、会话号与会话文件
// 路径（omp 的会话管理器）、omp 进程的进程号、探头的名字与版本（同目录的 probe.json）、omp 自己的版本。
// 线上格式与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ProbeHello.swift 的头注释里。
//
// 什么时候报：
//   · 会话启动（session_start）报一次，之后每隔 HEARTBEAT_MS 报一次。心跳 = 同一份报到重发：bridge 重启后它那边是空的，
//     开着的 omp 会话靠心跳自己重新对上，不用人管。
//   · 换会话（session_switch：/new、/resume、fork；session_branch）立刻报：bridge 以「会话换了」结束手机上开着的流。
//   · 每一轮开始（agent_start）顺手报一声：报的永远是「现在」的会话，会话没变时它就是一次心跳。
// omp 把只订阅事件的扩展推迟到界面起来之后才加载（启动后约 1 秒内），但会把错过的 session_start 补发给它，
// 所以启动这一声不会丢。
//
// 几条硬规矩（沿用 Mods 的教训，见 mods/herdr-chat-bridge/hooks/register.js 的头注释）：
//   · 事件回调里不等网络：报到排在后台发，回调立刻返回——等的话每一步都要晚一个往返；
//   · 上报串行发出，每一条轮到时才读「现在」的会话、配置、终端号：先发出的永远是旧的，旧会话号不会比新的晚到；
//   · 配置每次重读（bridge 重启会换端口并重写 endpoint.json）；
//   · 心跳用 omp 给扩展的定时器（ctx.setTimeout）：回调里出不了进程级的异常，会话关掉时自动清；
//   · 没送到（bridge 不在、409 没被认下、超时）就早点再试，间隔逐次加倍、封顶 HEARTBEAT_MS；没读到终端号
//     （不在 hc 终端里）或 bridge 还没写配置时不报，按同样的节奏再试。

import { readFileSync } from "node:fs";

const REPORT_VERSION = 1;
const AGENT_KIND = "omp";
// 与 Mods 同一个上报入口、同一个口令头
const TOKEN_HEADER = "X-Herdr-Mods-Token";
const HEARTBEAT_MS = 15000;
const RETRY_MS = 2000;
// 等一条报送到回包的最长时间：探头的后台工作不能被 bridge 拖住
const SEND_WAIT_MS = 2000;

// 这个 omp 进程里的这一份扩展的状态
// 最近一次事件带来的 ctx：取会话身份、起定时器都用它
let latestCtx = null;
// 下一次心跳 / 重试（ctx.setTimeout 的句柄）
let timer = null;
// 距下一次尝试隔多久：送到之后是 HEARTBEAT_MS；没送到从 RETRY_MS 起逐次加倍
let delay = HEARTBEAT_MS;
// 上报串行发出：上一条发完（送到或失败）才发下一条
let queue = Promise.resolve();
// omp 自己的版本：undefined = 还没取过，null = 取不到
let ompVersion;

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

// 现在这个终端里的会话：终端号取自探头自己进程的环境，会话号与文件取自 omp 的会话管理器。缺一样就报不了。
function identity() {
  const terminal = process.env.HC_TERMINAL_ID;
  const manager = latestCtx && latestCtx.sessionManager;
  const sessionId = manager && typeof manager.getSessionId === "function" ? manager.getSessionId() : null;
  if (typeof terminal !== "string" || !terminal || typeof sessionId !== "string" || !sessionId) return null;
  let file = null;
  try {
    file = (manager.getSessionFile() ?? null) || null;
  } catch (err) {
    file = null;
  }
  return { terminal, sessionId, file };
}

// omp 的版本：宿主把 @oh-my-pi/* 的导入改道到它自带的那份；取不到就当没有，不影响报到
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

async function post(payload) {
  // 每次重读：bridge 重启会换端口
  const config = readConfig();
  if (!config) return false;
  try {
    const response = await fetch(config.url, {
      method: "POST",
      headers: { "content-type": "application/json", [TOKEN_HEADER]: String(config.token ?? "") },
      body: JSON.stringify(payload),
      signal: AbortSignal.timeout(SEND_WAIT_MS),
    });
    return response.status >= 200 && response.status < 300;
  } catch (err) {
    // bridge 不在（连接被拒）、等太久：这一声没送到，下一拍再来
    return false;
  }
}

// 排下下一次尝试。定时器挂在 omp 给扩展的那套上：会话关掉时它自动清，这里不用管收尾。
function schedule() {
  const ctx = latestCtx;
  if (!ctx || typeof ctx.setTimeout !== "function") return;
  if (timer !== null) {
    try {
      ctx.clearTimer(timer);
    } catch (err) {
      // 句柄已经失效：无事
    }
  }
  const wait = delay;
  const why = wait === HEARTBEAT_MS ? "heartbeat" : "retry";
  timer = ctx.setTimeout(() => {
    timer = null;
    report(why);
  }, wait);
}

// 发一声（在串行队列里轮到它时才执行）：读「现在」的会话与配置，报到，再按结果排下一次。
async function deliver(why) {
  let delivered = false;
  const who = identity();
  if (who) {
    delivered = await post({
      v: REPORT_VERSION,
      agent: AGENT_KIND,
      ev: "hello",
      probe: probeInfo,
      agentVersion: await hostVersion(),
      term: who.terminal,
      pid: process.pid,
      sid: who.sessionId,
      file: who.file,
      why: why,
      t: Date.now(),
    });
  }
  // 送到：隔一个心跳再来。没送到：从 RETRY_MS 起早点再试，逐次加倍、封顶一个心跳
  delay = delivered ? HEARTBEAT_MS : Math.min(delay === HEARTBEAT_MS ? RETRY_MS : delay * 2, HEARTBEAT_MS);
  schedule();
  return delivered;
}

// 报一声。立刻返回一个 promise，调用方（事件回调）不等它。
function report(why) {
  const run = queue.then(() => deliver(why));
  queue = run.then(
    () => {},
    () => {}
  );
  return run;
}

export default function (pi) {
  const subscribe = (event, why) => {
    pi.on(event, (_event, ctx) => {
      latestCtx = ctx;
      // 不等它：回调立刻返回，omp 不被网络的快慢拖住
      report(why);
    });
  };
  subscribe("session_start", "start");
  subscribe("session_switch", "switch");
  subscribe("session_branch", "branch");
  subscribe("agent_start", "agent");
}
