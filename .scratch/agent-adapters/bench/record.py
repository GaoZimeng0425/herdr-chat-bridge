#!/usr/bin/env python3
"""omp 实时内容的录制台（agent-adapters 07）：临时配置目录里起真 omp（无头 rpc 模式）+ 假模型（fake_model.py），把仓里这份
探头（probes/omp/）原样当扩展装进 omp、给它一个假的终端号；探头发出的每一条上报打到这里的录制入口（只收不挑、一律 200），
按先后原样追加到文件。跑完交出两样东西——omp 的会话文件、探头发出的全部上报——是回放用例
（HerdrBridgeKit/Tests/HerdrBridgeKitTests/OmpLiveReplayTests.swift）的输入，放在 HerdrBridgeKit/Tests/Fixtures/omp/。

不碰 ~/.omp、不花额度。用法（在仓库任意位置跑）：
    python3 -I .scratch/agent-adapters/bench/record.py                      # 按同目录的 steps-live.json 跑，产物写进 Fixtures/omp/
    python3 -I .scratch/agent-adapters/bench/record.py <steps.json> <输出目录>

步骤是一个数组，每步：{"do": "prompt"|"abort"|"new_session"|"compact"|"clear_context"|"sleep"|"wait", "arg": …}。
"""
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
PROBE = REPO / "probes" / "omp"
# 探头报的终端号：回放用例的假 hc 里就这一条 omp 终端
TERMINAL = "t2"

steps_path = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else HERE / "steps-live.json"
out_dir = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else REPO / "HerdrBridgeKit/Tests/Fixtures/omp"
steps = json.loads(steps_path.read_text())
run = Path(tempfile.mkdtemp(prefix="omp-record-"))
print("run dir:", run)


def free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


# 录制入口：探头的每一条上报原样落一行（body 原样，不改字节）
reports = run / "reports.jsonl"
reports_lock = threading.Lock()


class Sink(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("content-length", 0)))
        with reports_lock, open(reports, "ab") as handle:
            handle.write(body + b"\n")
        self.send_response(200)
        self.send_header("content-length", "0")
        self.end_headers()

    def log_message(self, *_):
        pass


sink = ThreadingHTTPServer(("127.0.0.1", 0), Sink)
threading.Thread(target=sink.serve_forever, daemon=True).start()

# 临时的 omp 配置目录：models.yml 指向假模型，extensions/ 里是仓里这份探头（装进 omp 的那两份文件 + 入口配置）
agent, project = run / "agent", run / "project"
probe = agent / "extensions" / "herdr-chat-bridge"
probe.mkdir(parents=True)
project.mkdir()
for name in ("index.js", "probe.json"):
    shutil.copy(PROBE / name, probe / name)
(probe / "endpoint.json").write_text(
    json.dumps({"v": 1, "url": f"http://127.0.0.1:{sink.server_address[1]}/report", "token": "record"})
)

model_port = free_port()
(agent / "models.yml").write_text(
    f"""providers:
  fake:
    baseUrl: http://127.0.0.1:{model_port}
    auth: none
    models:
      - id: bench
        name: Bench
        api: anthropic-messages
        reasoning: true
        input: [text]
        supportsTools: true
        cost:
          input: 0
          output: 0
          cacheRead: 0
          cacheWrite: 0
        contextWindow: 200000
        maxTokens: 8192
"""
)
# 保留尾部调小：小会话也能真的压缩（默认两万 token，录制用的会话压不动会被跳过）
(agent / "settings.json").write_text(json.dumps({"compaction": {"keepRecentTokens": 40}}))

err_log = open(run / "omp-stderr.log", "w")
fake = subprocess.Popen(
    [sys.executable, "-I", str(HERE / "fake_model.py"), str(model_port), str(run / "fake-requests.jsonl")],
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
)
env = dict(os.environ)
env.update(
    {
        # agent 目录用完整路径覆盖（extensions / sessions / models.yml 都在这里）。
        # 别用 PI_CONFIG_DIR：它是「家目录下的目录名」，给绝对路径会在家目录里建出一棵目录树
        "PI_CODING_AGENT_DIR": str(agent),
        "HC_TERMINAL_ID": TERMINAL,
        "NO_COLOR": "1",
    }
)
env.pop("PI_CONFIG_DIR", None)
omp = subprocess.Popen(
    [os.path.expanduser("~/.bun/bin/omp"), "--mode", "rpc", "--no-title", "--model", "fake/bench"],
    cwd=project,
    env=env,
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    stderr=err_log,
    text=True,
    bufsize=1,
)
counter = 0


def send(command):
    global counter
    counter += 1
    omp.stdin.write(json.dumps(dict(command, id=str(counter)), ensure_ascii=False) + "\n")
    omp.stdin.flush()


def wait_for(kind, timeout=90):
    deadline = time.time() + timeout
    while time.time() < deadline:
        line = omp.stdout.readline()
        if not line:
            if omp.poll() is not None:
                print(f"omp exited early ({omp.returncode}); stderr tail:", file=sys.stderr)
                return False
            time.sleep(0.02)
            continue
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if event.get("type") == kind:
            # omp 的一次运行结束分两种：还会续的（isTerminal=false，如空回答后的自动重试）与真结束；等的是真结束
            if kind == "agent_end" and event.get("isTerminal") is False:
                continue
            return True
    print(f"timeout waiting for {kind}", file=sys.stderr)
    return False


ok = True
try:
    time.sleep(2.0)  # 等扩展加载、第一声报到发出
    for step in steps:
        do, arg = step.get("do"), step.get("arg")
        if do == "prompt":
            send({"type": "prompt", "message": arg})
        elif do == "abort":
            send({"type": "abort"})
        elif do in ("new_session", "compact", "clear_context", "get_state"):
            send({"type": do})
        elif do == "sleep":
            time.sleep(float(arg))
        elif do == "wait":
            if not wait_for(arg, float(step.get("timeout", 90))):
                ok = False
                break
        else:
            raise SystemExit(f"unknown step {step}")
    time.sleep(2.0)  # 让探头把最后几条上报发完
finally:
    omp.kill()
    fake.kill()
    sink.shutdown()

bodies = [line for line in reports.read_text().split("\n") if line] if reports.exists() else []
hellos = [json.loads(body) for body in bodies if '"ev":"hello"' in body]
if not hellos:
    sys.exit("探头一声报到都没发：看 omp-stderr.log")
sid = hellos[0]["sid"]
# 主会话文件：文件名以「_<会话号>.jsonl」结尾（子代理的会话在以它自己的会话号命名的子目录里，另有文件）
session = next((path for path in (agent / "sessions").glob(f"**/*_{sid}.jsonl")), None)
if session is None:
    sys.exit(f"没找到会话 {sid} 的文件")

out_dir.mkdir(parents=True, exist_ok=True)


def sanitized(text):
    """录制目录的路径换成固定的占位：夹具里不留本机的临时目录（omp 记的路径有解析过的写法，会话目录名里还带目录名的随机尾巴）。"""
    for needle, placeholder in ((f"/private{run}", "/tmp/omp-record"), (str(run), "/tmp/omp-record"), (run.name, "omp-record")):
        text = text.replace(needle, placeholder)
    return text


(out_dir / "live-session.jsonl").write_text(sanitized(session.read_text()))
(out_dir / "live-reports.jsonl").write_text(sanitized(reports.read_text()))
for path in (out_dir / "live-session.jsonl", out_dir / "live-reports.jsonl"):
    print(path.name, path.stat().st_size, "bytes", sum(1 for _ in open(path)), "lines")
print("live reports:", sum(1 for body in bodies if '"ev":"live"' in body), "hellos:", len(hellos))
shutil.rmtree(run, ignore_errors=True)
sys.exit(0 if ok else 1)
