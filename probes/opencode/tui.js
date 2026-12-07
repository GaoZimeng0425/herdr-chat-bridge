// herdr-chat-bridge 的 opencode 插件（agent-adapters 10 对号）：opencode 的界面插件，向 Mac 上的 HerdrChatBridge 报
// 「这个 hc 终端里现在是哪条 opencode 会话」（报到）——bridge 据此对号，空闲的 opencode 会话也认得出。
//
// opencode 把这个目录当插件加载（全局配置目录下的 plugins/herdr-chat-bridge/；Mac app 启动时自动装、菜单里能卸载，不写
// opencode 的配置文件）。这个文件是界面那一半（入口约定：tui.*）；同目录的 index.js 是服务端那一半的空壳——opencode 的
// 服务端扫的是同一个目录，目录里没有服务端入口它记一条「找不到入口」的加载失败。只往本机回环上报、带口令；不订阅 opencode
// 的任何事件、不往它的界面上加任何东西，也不往它的输出里写一个字（这个进程是全屏界面，写出去会花屏）。
//
// 报什么（线上格式与 bridge 那头的解析在 HerdrBridgeKit/Sources/HerdrBridgeKit/ProbeHello.swift 的头注释里）：
// 一声报到 = 终端号（这个进程环境里的 HC_TERMINAL_ID）、当前会话号、opencode 进程的进程号、插件的名字与版本（同目录的
// probe.json）、opencode 自己的版本（宿主给的 context.app.version）。
//
// 当前会话号怎么取（10 的实验结论，opencode 2.4.5 真 TUI 上逐项走过）：opencode 换会话——发出第一句（会话号这时才生成）、
// /new、/sessions 里选一条、切标签页、启动时的 --continue 与 -s——只改它界面内部的「当前路由」（context.ui.router.current()：
// 首页，或一条带会话号的会话），没有事件可订阅。所以隔 ROUTE_POLL_MS 看一眼，变了就报，换会话后至多这么久报到。
// 路由是首页（刚 /new、还没发过第一句；不带参数启动也停在首页）时没有会话号，报空串：bridge 那头把它当「接上了、还没有
// 内容」——不报的话手机会一直挂着上一条会话。
//
// 什么时候报：
//   · 这个插件被加载时立刻报一次。启动、装上、升级都会走到这里：opencode 监听着插件目录，装上或改了文件，约 100 毫秒内
//     把旧实例卸掉（调它返回的收摊函数）、加载新的、再调一遍 setup——已开着的 opencode 不用重启。目录里任何文件被写都会
//     触发一次这样的重载（bridge 重写 endpoint.json 也会），所以收摊要收干净：定时器清掉、手上的发送不再续排。
//   · 之后每隔 HEARTBEAT_MS 报一次心跳（同一份报到重发：bridge 重启后它那边是空的，开着的 opencode 靠心跳自己重新对上）。
//   · 当前会话变了立刻报：bridge 以「会话换了」结束手机上开着的流。
//
// 几条硬规矩（沿用 Mods 与 omp 探头的教训）：
//   · 定时器的回调里不等网络、也不让异常出去：这个进程是用户的 opencode 界面，回调里抛错是进程级的未捕获异常；
//   · 定时器不占着进程（unref）：别因为这个插件让 opencode 退不出去；
//   · 报到的队列里等着的那一声只留一条（先进先出地发，轮到时才读「现在」的会话与配置——bridge 重启会换端口并重写
//     endpoint.json，所以配置每次重读）；
//   · 没送到（连不上、超时、409 没被认下）就早点再试，间隔逐次加倍、封顶 HEARTBEAT_MS；
//   · 没读到终端号（不在 hc 终端里）或 bridge 还没写配置时不报，按同样的节奏再试。
//
// 升级 opencode 后先核这几样（packages/tui/src/plugin/{discovery,watch,context}、packages/plugin/src/host.ts）：
// 只扫 plugins/ 下的子目录、界面入口是 tui.*、加载即调 setup 并把返回的函数当收摊、context.ui.router.current() 的形状
// （home / session）、context.app.version。2026-12-08 核过 2.4.3、2.4.4、2.4.5，五处逐字相同。

import { readFileSync } from "node:fs";

const REPORT_VERSION = 1;
const AGENT_KIND = "opencode";
// 与 Mods 同一个上报入口、同一个口令头
const TOKEN_HEADER = "X-Herdr-Mods-Token";
const HEARTBEAT_MS = 15000;
const RETRY_MS = 2000;
// 等一条报送到回包的最长时间：探头的后台工作不能被 bridge 拖住
const SEND_WAIT_MS = 2000;
// 隔多久看一眼当前会话（毫秒）：换会话后至多这么久报到
const ROUTE_POLL_MS = 300;
// `opencode --continue` 启动时先停在一条占位的会话上、再去取最近的会话：占位的会话号不当真
const PLACEHOLDER_SESSION = "dummy";

function readConfig() {
  try {
    const parsed = JSON.parse(readFileSync(new URL("./endpoint.json", import.meta.url), "utf8"));
    return parsed && typeof parsed.url === "string" && parsed.url ? parsed : null;
  } catch (err) {
    return null;
  }
}

// 插件的名字与版本（probe.json 里只上报这两样，其余键是给人看的）。只在加载时读一次——升级插件时模块也重新加载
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

// 现在这个界面上的会话号：路由是一条会话才有号；首页、别的页面、占位的那条 = 空串（还没有会话号）
function sessionIdOf(route) {
  if (!route || route.type !== "session") return "";
  const id = route.sessionID;
  return typeof id === "string" && id && id !== PLACEHOLDER_SESSION ? id : "";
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

export default {
  id: "herdr-chat-bridge",
  setup(context) {
    // 取当前路由：宿主没给、给了个坏的、或取的时候抛了，都当「现在没有会话号」。这个函数自己不抛——setup 里、定时器回调里、
    // 发送的路上都直接调它，抛了就是这个界面进程里的未捕获异常（在 setup 里抛，opencode 还会在界面上报插件失败）
    let current = () => "";
    try {
      const router = context && context.ui && context.ui.router;
      if (router && typeof router.current === "function") {
        current = () => {
          try {
            return sessionIdOf(router.current());
          } catch (err) {
            return "";
          }
        };
      }
    } catch (err) {
      current = () => "";
    }
    let version = null;
    try {
      const app = context && context.app;
      if (app && typeof app.version === "string" && app.version) version = app.version;
    } catch (err) {
      version = null;
    }

    // 这个实例的状态：重新加载时模块整个重新求值，这里也是新的一份
    let timer = null;
    let poll = null;
    let delay = HEARTBEAT_MS;
    let draining = false;
    // 收摊了：之后不再排下一次尝试（手上那条发送回来了也不再续）
    let disposed = false;
    // 上次看到的会话号
    let seen = current();
    // 待发的报到，按先后（每项是这一声为什么报）。轮到它时才读「现在」的会话与配置
    const outbox = [];

    function cancelTimer() {
      if (timer !== null) {
        clearTimeout(timer);
        timer = null;
      }
    }

    // 排下一次尝试（心跳 / 重试都是先补一声报到）
    function schedule() {
      cancelTimer();
      if (disposed) return;
      timer = setTimeout(() => {
        timer = null;
        if (disposed) return;
        try {
          enqueue(delay === HEARTBEAT_MS ? "heartbeat" : "retry");
        } catch (err) {
          // 无事：下一次心跳 / 重试还会来
        }
      }, delay);
      timer.unref?.();
    }

    function backOff() {
      delay = delay === HEARTBEAT_MS ? RETRY_MS : Math.min(delay * 2, HEARTBEAT_MS);
    }

    // 一声报到排进队列。轮到发的时候读的都是「现在」的会话与配置，所以等着的那一声只留一条：已经有在等的，就把它的理由
    // 换成这一回的，不往后排——bridge 不在的那一阵，重试、换会话都不堆积（不然 bridge 回来后连着发一串内容相同的报到）。
    // 队首正在路上的那一条不算在等的（`draining` 时队首就是它）：这时来的换会话得另排一条，否则会被它带没了
    function enqueue(why) {
      const waiting = draining ? outbox.length - 1 : outbox.length;
      if (waiting > 0) outbox[outbox.length - 1] = why;
      else outbox.push(why);
      kick();
    }

    function kick() {
      if (draining || disposed) return;
      draining = true;
      void drain();
    }

    // 把队列里排着的都发出去。没送到就停下：隔一会儿（backoff）再从头来。
    async function drain() {
      cancelTimer();
      try {
        while (outbox.length) {
          if (disposed) return;
          if ((await sendHead(outbox[0])) === "failed") {
            if (disposed) return;
            backOff();
            schedule();
            return;
          }
          delay = HEARTBEAT_MS;
        }
        if (!disposed) schedule();
      } catch (err) {
        if (disposed) return;
        backOff();
        schedule();
      } finally {
        // 在这里就放开发送的闸（不等 promise 链走完）：之后排进来的东西才有人接着发
        draining = false;
      }
    }

    // 发队首的那一声。交出 "sent"（已出队，后面可能还有）或 "failed"（没送到：东西还在队列里，等一会儿再试）。
    async function sendHead(why) {
      const terminal = process.env.HC_TERMINAL_ID;
      // 没读到终端号（不在 hc 终端里）：什么都不发
      if (typeof terminal !== "string" || !terminal) return "failed";
      const status = await post({
        v: REPORT_VERSION,
        agent: AGENT_KIND,
        ev: "hello",
        probe: probeInfo,
        agentVersion: version === null ? undefined : version,
        term: terminal,
        pid: process.pid,
        sid: current(),
        why,
        t: Date.now(),
      });
      if (status !== 200) return "failed";
      outbox.shift();
      return "sent";
    }

    // 隔一会儿看一眼当前会话：变了就报（bridge 以「会话换了」结束手机上开着的流）
    poll = setInterval(() => {
      try {
        const sid = current();
        if (sid === seen) return;
        seen = sid;
        enqueue("switch");
      } catch (err) {
        // 无事：下一眼再看
      }
    }, ROUTE_POLL_MS);
    poll.unref?.();

    enqueue("start");

    // 收摊（卸载，或被重新加载时旧实例）：定时器清掉，手上的发送不再续
    return () => {
      disposed = true;
      cancelTimer();
      if (poll !== null) clearInterval(poll);
      poll = null;
    };
  },
};
