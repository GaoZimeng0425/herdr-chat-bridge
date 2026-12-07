#!/usr/bin/env python3
"""测试专用 fake hc connect 子进程（照搬 bridge/test/hc/fakeHc.ts 先例）。

stdin 收 NDJSON 请求，stdout 吐 NDJSON。行为由环境变量编排：
  FAKE_SNAPSHOT             events.subscribe 的返回（JSON 字符串，缺省空快照 seq=100）
  FAKE_FRAMES               订阅后要流式吐出的通知帧文件（NDJSON，每行一帧）
  FAKE_FRAME_GAP_MS         帧间隔（默认 30ms）
  FAKE_FRAMES_WAIT_FILE     该文件出现后才开始吐 FAKE_FRAMES（测试按时机编排事件）
  FAKE_DIE_AFTER_SUBSCRIBE  =1 写完快照立刻退出（模拟子进程死亡）
  FAKE_LOG                  连接事件日志文件（追加 connect/hello/subscribe 行）
  FAKE_REQ_LOG              terminal.* 请求账本（每行 {method, params} JSON；04 票断言透传用）
  FAKE_FAIL_METHODS         逗号分隔的方法名，命中即回 JSON-RPC 错误（编排「hc 报错」）；写成「方法#N」= 只在第 N 次调用时失败
  FAKE_KEYS_HOLD            该文件在时扣住 terminal.keys 的请求（先记账，文件删掉才回）：编排「发键发到一半 omp 那头变了」
  FAKE_SCREEN_FILE          terminal.read 每次现读该文件作屏幕 text（缺省/文件不存在 = method not found）
"""
import json
import os
import sys
import threading
import time


def log(line):
    path = os.environ.get("FAKE_LOG")
    if path:
        with open(path, "a") as f:
            f.write(f"{time.time()} {line}\n")


def write(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


log("connect")

try:
    snapshot = json.loads(os.environ.get("FAKE_SNAPSHOT", '{"seq":100,"terminals":[]}'))
except Exception:
    snapshot = {"seq": 100, "terminals": []}

hello_result = {
    "core": {"id": "fake-core", "name": "fake-mac"},
    "features": ["events", "status"],
    "framed": False,
    "generation": 1,
    "methods": ["hello", "terminal.list", "events.subscribe"],
    "version": "0.1.21-fake",
}

subscribed = False


def stream_frames():
    path = os.environ.get("FAKE_FRAMES")
    if not path:
        return
    gap = float(os.environ.get("FAKE_FRAME_GAP_MS", "30")) / 1000.0
    wait_file = os.environ.get("FAKE_FRAMES_WAIT_FILE")
    while wait_file and not os.path.exists(wait_file):
        time.sleep(0.02)
    try:
        with open(path) as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                time.sleep(gap)
                sys.stdout.write(line + "\n")
                sys.stdout.flush()
    except Exception:
        pass


def req_log(method, params):
    path = os.environ.get("FAKE_REQ_LOG")
    if path:
        with open(path, "a") as f:
            f.write(json.dumps({"method": method, "params": params}) + "\n")


fail_counts = {}


def is_fail_method(method):
    for spec in filter(None, os.environ.get("FAKE_FAIL_METHODS", "").split(",")):
        name, _, nth = spec.partition("#")
        if name != method:
            continue
        if not nth:
            return True
        fail_counts[name] = fail_counts.get(name, 0) + 1
        if fail_counts[name] == int(nth):
            return True
    return False


def hold_keys():
    path = os.environ.get("FAKE_KEYS_HOLD")
    while path and os.path.exists(path):
        time.sleep(0.02)


def handle_line(line):
    global subscribed
    try:
        msg = json.loads(line)
    except Exception:
        return  # 坏行丢弃，模拟真实流的容错要求
    method = msg.get("method")
    mid = msg.get("id")
    if method == "hello":
        log("hello")
        write({"id": mid, "jsonrpc": "2.0", "result": hello_result})
    elif method == "events.subscribe":
        if subscribed:
            return  # plain 模式：一条连接只服务一次订阅
        subscribed = True
        log("subscribe")
        write({"id": mid, "jsonrpc": "2.0", "result": snapshot})
        if os.environ.get("FAKE_DIE_AFTER_SUBSCRIBE") == "1":
            sys.stdout.flush()
            os._exit(0)
        threading.Thread(target=stream_frames, daemon=True).start()
    elif method == "terminal.list":
        write({"id": mid, "jsonrpc": "2.0", "result": {"terminals": snapshot["terminals"]}})
    elif method in ("terminal.send", "terminal.interrupt", "terminal.keys", "terminal.label"):
        req_log(method, msg.get("params") or {})  # 先记账再扣住：测试看得到「这一步已经发到 hc」
        if method == "terminal.keys":
            hold_keys()
        if is_fail_method(method):
            write({"id": mid, "jsonrpc": "2.0", "error": {"code": -32050, "message": f"fake fail: {method}"}})
            return
        if method == "terminal.label":
            # 照单全收（回执即成功）；真实 hc 会再推 labels 事件，测试里用 FAKE_FRAMES 模拟
            log("label")
        write({"id": mid, "jsonrpc": "2.0", "result": {}})
    elif method == "terminal.read" and os.environ.get("FAKE_SCREEN_FILE"):
        req_log(method, msg.get("params") or {})
        try:
            with open(os.environ["FAKE_SCREEN_FILE"]) as f:
                text = f.read()
        except Exception:
            write({"id": mid, "jsonrpc": "2.0", "error": {"code": -32000, "message": "not_found"}})
            return
        write({"id": mid, "jsonrpc": "2.0", "result": {"text": text, "how": "screen", "complete": True}})
    elif method == "hang":
        pass  # 故意不回：测「进程退出时挂起请求」用
    elif mid is not None:
        write({"id": mid, "jsonrpc": "2.0", "error": {"code": -32601, "message": "method not found"}})


for line in sys.stdin:
    line = line.rstrip("\r\n")
    if line:
        handle_line(line)
