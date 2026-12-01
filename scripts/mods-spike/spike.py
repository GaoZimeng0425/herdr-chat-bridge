#!/usr/bin/env python3
"""herdr-chat-bridge 票 00「实验与前提核实」的实验台。

驱动真实的交互式 Claude Code（跑在真实的 hc 终端里、装上探测 Mods、往本机一个临时接收端上报），
把五个前提各走一遍，所有观察按到达时刻写进同一条时间线（timeline.jsonl），由 analyze.py 汇总成证据。

只用标准库。实验产生的会话文件按会话号精确清理（cleanup 子命令）。
"""
from __future__ import annotations

import argparse
import glob
import hashlib
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOME = os.path.expanduser("~")
HC = os.path.join(HOME, ".local/bin/hc")
CLAUDE = os.path.join(HOME, ".bun/bin/claude")
CLAUDE_DIR = os.path.join(HOME, ".claude")
SESSIONS_DIR = os.path.join(CLAUDE_DIR, "sessions")
PROJECTS_DIR = os.path.join(CLAUDE_DIR, "projects")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
PROBE_SRC = os.path.join(HERE, "probe-mod")
TOKEN_HEADER = "x-herdr-spike-token"
SETTINGS = os.path.join(CLAUDE_DIR, "settings.json")
MKT = "herdr-spike-mkt"
PLUGIN = "herdr-spike-probe"
# 前提 5 要对照的 Claude Code 插件状态：登记文件算哈希，目录列三层
STATE_FILES = ["settings.json", "plugins/known_marketplaces.json", "plugins/installed_plugins.json",
               "plugins/config.json", "plugins/blocklist.json"]
STATE_DIRS = ["marketplaces", "cache", "repos", "store", "data", "synced"]

PREAMBLE = "这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。"
SHORT = PREAMBLE + "只回复一个词：好"  # 前提 5 里跑一轮用的最短提示


def now_ms() -> int:
    return int(time.time() * 1000)


class SpikeError(Exception):
    pass


class HcError(SpikeError):
    def __init__(self, args, proc):
        detail = proc.stderr.strip() or proc.stdout.strip()
        super().__init__(f"hc {' '.join(args)} 退出码 {proc.returncode}: {detail}")


class Timeout(SpikeError):
    pass


# ---------------------------------------------------------------- 时间线


class Rig:
    """一台实验里共用的东西：时间线、接收端、hc 事件订阅、进程文件采样、会话文件监视。"""

    def __init__(self, run_dir: str, cwd: str, hello_ms: int, chunk_mode: str, port: int):
        self.run_dir = run_dir
        self.cwd = cwd
        self.hello_ms = hello_ms
        self.chunk_mode = chunk_mode
        self.port = port
        self.token = secrets.token_hex(16)
        self.lock = threading.Lock()
        self.cv = threading.Condition(self.lock)
        self.started_ms = now_ms()
        self.records: list[dict] = []
        self.claimed_sids: set[str] = set()
        self.watched_sids: set[str] = set()
        self.all_sids: set[str] = set()
        self.watch_pids: set[int] = set()
        self.sessions: list["Session"] = []
        self.stop_evt = threading.Event()
        self.server = None
        self.server_thread = None
        self.listen_ms = None
        self.mode = {"kind": "ok"}  # ok | delay（可带 only 过滤：只拖慢某一种上报）
        self.conns: set = set()
        self.hc_proc = None
        self.tfile = open(os.path.join(run_dir, "timeline.jsonl"), "a", encoding="utf8", buffering=1)
        self.rawfile = open(os.path.join(run_dir, "transcript-raw.jsonl"), "a", encoding="utf8", buffering=1)
        self.raw_count = 0
        self.mod_dir = os.path.join(run_dir, "mod")
        self.endpoint_file = os.path.join(run_dir, "endpoint.json")
        self.threads: list[threading.Thread] = []

    def log(self, src: str, **rec) -> dict:
        with self.lock:
            rec = {"src": src, "t_rx": now_ms(), **rec}
            self.records.append(rec)
            self.tfile.write(json.dumps(rec, ensure_ascii=False, default=str) + "\n")
            self.cv.notify_all()
        return rec

    def wait_for(self, pred, timeout: float, desc: str) -> dict:
        with self.lock:
            cursor = 0
            deadline = time.monotonic() + timeout
            while True:
                while cursor < len(self.records):
                    rec = self.records[cursor]
                    cursor += 1
                    if pred(rec):
                        return rec
                left = deadline - time.monotonic()
                if left <= 0:
                    raise Timeout(f"等 {timeout:.0f} 秒没等到：{desc}")
                self.cv.wait(min(left, 0.1))

    def seen_since(self, mark_ms: int, pred) -> list[dict]:
        with self.lock:
            return [r for r in self.records if r["t_rx"] >= mark_ms and pred(r)]

    # ------------------------------------------------------------ 接收端

    def write_endpoint(self, port=None, hello_ms=None, chunk_mode=None):
        cfg = {
            "url": f"http://127.0.0.1:{port or self.port}/spike-report",
            "token": self.token,
            "helloMs": self.hello_ms if hello_ms is None else hello_ms,
            "chunkMode": self.chunk_mode if chunk_mode is None else chunk_mode,
        }
        tmp = self.endpoint_file + ".tmp"
        with open(tmp, "w", encoding="utf8") as f:
            json.dump(cfg, f)
        os.replace(tmp, self.endpoint_file)
        return cfg

    def receiver_start(self, port=None, mode=None):
        if mode:
            self.mode = dict(mode)
        rig = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"
            timeout = 120

            def log_message(self, *args):
                pass

            def setup(self):
                super().setup()
                rig.conns.add(self.connection)

            def finish(self):
                try:
                    super().finish()
                finally:
                    rig.conns.discard(self.connection)

            def do_POST(self):
                try:
                    length = int(self.headers.get("Content-Length") or 0)
                    body = self.rfile.read(length) if length else b""
                    status = rig.on_report(self.headers, body, self.path)
                    if self.command != "HEAD":
                        payload = b'{"ok":true}'
                        self.send_response(status)
                        self.send_header("Content-Type", "application/json")
                        self.send_header("Content-Length", str(len(payload)))
                        self.end_headers()
                        self.wfile.write(payload)
                except (BrokenPipeError, ConnectionResetError, OSError):
                    self.close_connection = True

        port = port or self.port
        srv = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        srv.daemon_threads = True
        self.port = port
        self.server = srv
        self.listen_ms = now_ms()
        th = threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        th.start()
        self.server_thread = th
        self.log("drv", msg="receiver.start", port=port, mode=dict(self.mode))
        return port

    def receiver_stop(self):
        srv, self.server, self.server_thread = self.server, None, None
        self.listen_ms = None
        if srv:
            srv.shutdown()
            srv.server_close()
        # 长连接要一条条掐掉：不然 Mods 复用旧连接，请求还会被没退干净的处理线程接住，等于没停
        for conn in list(self.conns):
            try:
                conn.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        deadline = time.monotonic() + 3
        while self.conns and time.monotonic() < deadline:
            time.sleep(0.02)
        for conn in list(self.conns):
            try:
                conn.close()
            except OSError:
                pass
        self.log("drv", msg="receiver.stop", port=self.port, left=len(self.conns))

    def set_mode(self, **mode):
        self.mode = dict(mode)
        self.log("drv", msg="receiver.mode", mode=dict(mode))

    def on_report(self, headers, body, path) -> int:
        t_rx = now_ms()
        try:
            payload = json.loads(body) if body else {}
        except ValueError:
            payload = {"_bad_json": body[:200].decode("utf8", "replace")}
        authorized = headers.get(TOKEN_HEADER) == self.token
        after_stop = self.server is None  # 接收端已经停了还被接住：不该发生，记下来
        rec = {"src": "mod", "t_rx": t_rx, "path": path,
               "port": self.server.server_address[1] if self.server else None,
               "authorized": authorized, **payload}
        if after_stop:
            rec["after_stop"] = True
        self.log(**rec)
        sid = payload.get("sid")
        if isinstance(sid, str) and sid:
            self.watch_sid(sid)
        if payload.get("ev") == "session.append" and payload.get("phase") == "kept":
            e = payload.get("e") or {}
            self.file_check(sid, e.get("uuid"), (e.get("message") or {}).get("type"))
        if after_stop:
            return 503
        if not authorized:
            return 401
        mode = self.mode
        only = mode.get("only")
        if mode.get("kind") == "delay" and (not only or all(
                payload.get(k) == v or (k == "kind" and (payload.get("e") or {}).get("kind") == v) for k, v in only.items())):
            time.sleep(float(mode.get("seconds", 3)))  # 模拟一个慢的 bridge
        return 200

    def file_check(self, sid, uuid, mtype):
        """`next(e)` 落定的那一刻直接读会话文件末尾：这一行在不在（前提 2 里文件是不是真晚写）。"""
        if not sid or not uuid or mtype not in ("assistant", "user"):
            return
        hits = glob.glob(os.path.join(PROJECTS_DIR, "*", sid + ".jsonl"))
        present = None
        if hits:
            try:
                with open(hits[0], "rb") as f:
                    f.seek(max(0, os.path.getsize(hits[0]) - 262144))
                    present = uuid.encode() in f.read()
            except OSError:
                pass
        self.log("drv", msg="file-check", sid=sid, uuid=uuid, type=mtype, in_file=present)

    # ------------------------------------------------------------ hc

    def hc(self, *args, check=True, timeout=90):
        proc = subprocess.run([HC, *args], capture_output=True, text=True, timeout=timeout)
        if check and proc.returncode != 0:
            raise HcError(args, proc)
        out = proc.stdout.strip()
        if out.startswith(("{", "[")):
            try:
                return json.loads(out)
            except ValueError:
                return out
        return out

    def subscribe(self):
        """与 bridge 相同的方式订阅 hc 事件（hello → events.subscribe），只记时间线。"""
        self.hc_proc = subprocess.Popen([HC, "connect"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.PIPE, text=True, bufsize=1)

        def request(rid, method, params):
            self.hc_proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}) + "\n")
            self.hc_proc.stdin.flush()

        def reader():
            request(1, "hello", {"generation": 1})
            request(2, "events.subscribe", {})
            for line in self.hc_proc.stdout:
                try:
                    msg = json.loads(line)
                except ValueError:
                    self.log("hc", note="non-json", line=line[:200])
                    continue
                if "id" in msg:
                    result = msg.get("result") or {}
                    if msg["id"] == 2:
                        self.log("hc", type="snapshot", seq=result.get("seq"),
                                 terminals=[summarize_terminal(t) for t in result.get("terminals", [])])
                    else:
                        self.log("hc", type="hello", result={k: v for k, v in result.items() if k != "methods"})
                    continue
                params = msg.get("params") or {}
                self.log("hc", type=params.get("type"), terminal=params.get("terminal"), seq=params.get("seq"),
                         method=msg.get("method"), data=params.get("data"))

        th = threading.Thread(target=reader, daemon=True)
        th.start()
        self.threads.append(th)

    def sampler(self):
        """每 50ms 看一眼 ~/.claude/sessions：本实验的进程文件出现 / 内容变化 / 消失都记下来。"""
        last = {}

        def interesting(pid, raw):
            if pid in self.watch_pids:
                return True
            try:
                return json.loads(raw).get("cwd") in (os.path.realpath(self.cwd), self.cwd)
            except ValueError:
                return True

        while not self.stop_evt.is_set():
            try:
                snap = {}
                for name in os.listdir(SESSIONS_DIR):
                    if not (name.endswith(".json") and name[:-5].isdigit()):
                        continue
                    try:
                        with open(os.path.join(SESSIONS_DIR, name), "rb") as f:
                            snap[name[:-5]] = f.read().decode("utf8", "replace")
                    except OSError as err:
                        snap[name[:-5]] = f"<读失败 {err}>"
                for pid, raw in snap.items():
                    if pid not in last:
                        if interesting(pid, raw):
                            self.log("pidfile", event="appear", pid=pid, sid=sid_in(raw), raw=raw)
                    elif last[pid] != raw and (interesting(pid, raw) or interesting(pid, last[pid])):
                        self.log("pidfile", event="change", pid=pid, sid=sid_in(raw), prev_sid=sid_in(last[pid]),
                                 raw=raw, prev_len=len(last[pid]))
                for pid in last:
                    if pid not in snap and (pid in self.watch_pids or interesting(pid, last[pid])):
                        self.log("pidfile", event="vanish", pid=pid, sid=sid_in(last[pid]))
                last = snap
            except Exception as err:  # 这一线程死了后面就全瞎了：记一笔，接着看
                self.log("drv", msg="sampler-error", error=repr(err))
            self.stop_evt.wait(0.05)

    # ------------------------------------------------------------ 会话文件

    def watch_sid(self, sid: str):
        with self.lock:
            self.all_sids.add(sid)
            self.watched_sids.add(sid)

    def tx_watcher(self):
        """盯着已知会话号的会话文件：每 20ms 看一次大小，新增的完整行记下到达时刻与摘要，原文另存。"""
        state = {}
        while not self.stop_evt.is_set():
            for sid in list(self.watched_sids):
                st = state.setdefault(sid, {"path": None, "offset": 0, "buf": b""})
                if not st["path"]:
                    hits = glob.glob(os.path.join(PROJECTS_DIR, "*", sid + ".jsonl"))
                    if not hits:
                        continue
                    st["path"] = hits[0]
                    self.log("tx", msg="appear", sid=sid, path=hits[0], size=os.path.getsize(hits[0]))
                try:
                    size = os.path.getsize(st["path"])
                except OSError:
                    continue
                if size < st["offset"]:
                    st["offset"], st["buf"] = 0, b""
                if size <= st["offset"]:
                    continue
                try:
                    with open(st["path"], "rb") as f:
                        f.seek(st["offset"])
                        data = f.read(size - st["offset"])
                except OSError:
                    continue
                st["offset"] = size
                *lines, st["buf"] = (st["buf"] + data).split(b"\n")
                for line in lines:
                    if line.strip():
                        self.on_line(sid, st["path"], line)
            self.stop_evt.wait(0.02)

    def on_line(self, sid, path, line: bytes):
        t_rx = now_ms()
        try:
            row = json.loads(line)
        except ValueError:
            summary = {"_bad_json": line[:200].decode("utf8", "replace")}
        else:
            summary = summarize_row(row)
        with self.lock:
            self.raw_count += 1
            n = self.raw_count
            self.rawfile.write(json.dumps({"n": n, "sid": sid, "t_rx": t_rx, "raw": line.decode("utf8", "replace")},
                                          ensure_ascii=False) + "\n")
        self.log("tx", msg="line", sid=sid, n=n, file=os.path.basename(path), line_bytes=len(line), row=summary)

    # ------------------------------------------------------------ 启动 / 收尾

    def terminal_list(self):
        """一次性连接：hello → terminal.list，拿带 foreground.pid 的完整终端表（bridge 启动时也这么拿；
        `hc ls` 给的是人看的摘要，没有前台进程号）。"""
        proc = subprocess.Popen([HC, "connect"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            for msg in ({"jsonrpc": "2.0", "id": 1, "method": "hello", "params": {"generation": 1}},
                        {"jsonrpc": "2.0", "id": 2, "method": "terminal.list", "params": {}}):
                proc.stdin.write(json.dumps(msg) + "\n")
            proc.stdin.flush()
            for line in proc.stdout:
                reply = json.loads(line)
                if reply.get("id") == 2:
                    result = reply.get("result") or {}
                    return result.get("terminals", result) if isinstance(result, dict) else result
            return []
        finally:
            try:
                proc.stdin.close()
                proc.wait(timeout=3)
            except (OSError, subprocess.TimeoutExpired):
                proc.kill()

    def build_pids_cli(self):
        """把产品里的 `pids(forSession:)` 连同一个 main.swift 编成 pids 命令，供 lookup() 对照。"""
        self.pids_cli = os.path.join(self.run_dir, "pids-cli")
        proc = subprocess.run(["swiftc", "-O", os.path.join(REPO, "HerdrBridgeKit/Sources/HerdrBridgeKit/SessionResolver.swift"),
                               os.path.join(HERE, "swift/pids/main.swift"), "-o", self.pids_cli],
                              capture_output=True, text=True, timeout=300)
        self.log("drv", msg="build-pids-cli", exit=proc.returncode, err=proc.stderr[-1500:])
        if proc.returncode != 0:
            raise SpikeError(f"pids 命令没编出来：{proc.stderr[-800:]}")

    def swift_pids(self, sid: str):
        if not getattr(self, "pids_cli", None) or not os.path.exists(self.pids_cli):
            return None
        out = subprocess.run([self.pids_cli, sid], capture_output=True, text=True, timeout=30).stdout.split()
        return [int(x) for x in out[1].split(",")] if len(out) > 1 else []

    def render_mod(self):
        if os.path.exists(self.mod_dir):
            shutil.rmtree(self.mod_dir)
        shutil.copytree(PROBE_SRC, self.mod_dir)
        target = os.path.join(self.mod_dir, "hooks", "register.js")
        with open(target, encoding="utf8") as f:
            text = f.read()
        with open(target, "w", encoding="utf8") as f:
            f.write(text.replace("@@ENDPOINT_FILE@@", self.endpoint_file))
        self.write_endpoint()

    def start_background(self):
        self.subscribe()
        for target in (self.sampler, self.tx_watcher):
            th = threading.Thread(target=target, daemon=True)
            th.start()
            self.threads.append(th)

    def launch_claude(self, name: str, mod_dir: str | None = "probe", extra=()) -> "Session":
        argv = [CLAUDE]
        if mod_dir == "probe":
            argv += ["--plugin-dir", self.mod_dir]
        elif mod_dir:
            argv += ["--plugin-dir", mod_dir]
        argv += list(extra)
        out = self.hc("run", "--bg", "--json", "--no-parent", "--no-notify", "--name", name, "--cwd", self.cwd, "--", *argv)
        address = find_address(out)
        if not address:
            address = next((t["address"] for t in self.hc("ls", "--json")["terminals"] if t.get("name") == name), None)
        if not address:
            raise SpikeError(f"hc run 没给出终端地址：{out!r}")
        session = Session(self, name, address, launched_ms=now_ms())
        self.sessions.append(session)
        self.log("drv", msg="launch", name=name, address=address, argv=argv, run_out=out)
        return session

    def close(self):
        """停接收端与后台线程；还活着的实验终端一律 kill + rm（只动本实验起的）。"""
        for s in self.sessions:
            s.remember_sid()
            s.kill_rm()
        self.stop_evt.set()
        if self.hc_proc:
            try:
                self.hc_proc.stdin.close()
            except OSError:
                pass
            try:
                self.hc_proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                self.hc_proc.kill()
        if self.server:
            srv, self.server = self.server, None
            srv.shutdown()
            srv.server_close()
        with self.lock:
            self.tfile.close()
            self.rawfile.close()
        with open(os.path.join(self.run_dir, "sids.json"), "w", encoding="utf8") as f:
            json.dump({"cwd": self.cwd, "sids": sorted(self.all_sids), "started_ms": self.started_ms}, f, indent=1)


def summarize_terminal(t: dict) -> dict:
    fg = t.get("foreground") or {}
    status = t.get("status") or {}
    return {"address": t.get("address"), "name": t.get("name"), "state": t.get("state"), "pid": t.get("pid"),
            "parent": t.get("parent"), "cwd": t.get("cwd"), "argv": t.get("argv"),
            "fg": {k: fg.get(k) for k in ("pid", "name", "argv", "cwd")},
            "status": status.get("state"), "records": len(status.get("records") or {}) if isinstance(status.get("records"), (dict, list)) else status.get("records"),
            "turn": t.get("turn"), "reported": t.get("reported"), "where": (t.get("labels") or {}).get("where")}


def summarize_row(row: dict) -> dict:
    if "_bad_json" in row:
        return row
    message = row.get("message") if isinstance(row.get("message"), dict) else {}
    content = message.get("content")
    if isinstance(content, str):
        blocks = [{"type": "str", "len": len(content)}]
    elif isinstance(content, list):
        blocks = []
        for b in content:
            if not isinstance(b, dict):
                blocks.append({"type": "?", "repr": str(b)[:80]})
                continue
            item = {"type": b.get("type")}
            for key in ("text", "thinking"):
                if isinstance(b.get(key), str):
                    item["len"] = len(b[key])
            for key in ("name", "id", "tool_use_id", "is_error", "caller"):
                if key in b:
                    item[key] = b[key] if not isinstance(b[key], (dict, list)) else json.dumps(b[key], ensure_ascii=False)[:200]
            if isinstance(b.get("input"), dict):
                item["input_keys"] = sorted(b["input"].keys())[:12]
                item["input_len"] = len(json.dumps(b["input"], ensure_ascii=False))
            if isinstance(b.get("content"), str):
                item["content_len"] = len(b["content"])
            blocks.append(item)
    else:
        blocks = None
    out = {"uuid": row.get("uuid"), "parentUuid": row.get("parentUuid"), "type": row.get("type"),
           "subtype": row.get("subtype"), "timestamp": row.get("timestamp"), "isSidechain": row.get("isSidechain"),
           "agentId": row.get("agentId"), "msg_id": message.get("id"), "role": message.get("role"),
           "model": message.get("model"), "stop_reason": message.get("stop_reason"), "blocks": blocks}
    for key in ("promptSource", "isMeta", "isCompactSummary", "requestId", "logicalParentUuid", "toolUseResult"):
        if key in row:
            out[key] = row[key] if not isinstance(row[key], (dict, list)) else f"<{type(row[key]).__name__} {len(row[key])}>"
    return out


def find_address(out) -> str | None:
    if isinstance(out, dict):
        for key in ("address", "terminal"):
            if isinstance(out.get(key), str):
                return out[key]
            if isinstance(out.get(key), dict) and isinstance(out[key].get("address"), str):
                return out[key]["address"]
        for value in out.values():
            found = find_address(value)
            if found:
                return found
    elif isinstance(out, str) and out.startswith("t") and len(out) <= 8 and out[1:].isalnum():
        return out
    return None


def read_session_id(pid: int) -> str | None:
    try:
        with open(os.path.join(SESSIONS_DIR, f"{pid}.json"), "rb") as f:
            data = f.read()
    except OSError:
        return None
    # 与 SessionResolver.firstTopLevelObject 同义：取首个完整顶层对象（原地覆写可能留残尾）
    depth, in_string, escaped, end = 0, False, False, None
    for i, byte in enumerate(data):
        if in_string:
            if escaped:
                escaped = False
            elif byte == 0x5C:
                escaped = True
            elif byte == 0x22:
                in_string = False
            continue
        if byte == 0x22:
            in_string = True
        elif byte == 0x7B:
            depth += 1
        elif byte == 0x7D:
            depth -= 1
            if depth == 0:
                end = i + 1
                break
    try:
        sid = json.loads(data[:end] if end else data).get("sessionId")
    except ValueError:
        return None
    return sid if isinstance(sid, str) and sid else None


class Session:
    def __init__(self, rig: Rig, name: str, address: str, launched_ms: int):
        self.rig = rig
        self.name = name
        self.address = address
        self.launched_ms = launched_ms
        self.sid = None
        self.pid = None

    # -- 观察 hc 眼里的这个终端

    def get(self) -> dict:
        return self.rig.hc("get", "--json", self.address)

    def snapshot(self, label: str) -> dict:
        t = self.get()
        summary = summarize_terminal(t)
        self.rig.log("drv", msg="terminal", session=self.name, label=label, terminal=summary)
        return t

    def foreground_pid(self, wait=20.0) -> int:
        deadline = time.monotonic() + wait
        while time.monotonic() < deadline:
            t = self.get()
            fg = t.get("foreground") or {}
            if fg.get("pid") and "claude" in " ".join([str(fg.get("name") or "")] + [str(a) for a in (fg.get("argv") or [])]).lower():
                self.pid = fg["pid"]
                self.rig.watch_pids.add(self.pid)
                return self.pid
            time.sleep(0.2)
        raise Timeout(f"{self.name} 的前台进程 20 秒内没变成 claude：{summarize_terminal(t)}")

    def screen(self) -> str:
        out = self.rig.hc("read", "--json", self.address, check=False)
        if isinstance(out, dict):
            return json.dumps({k: v for k, v in out.items() if k != "history"}, ensure_ascii=False)[:6000]
        return str(out)[:6000]

    # -- 就绪（装了探测 Mods 的会话：收到 session.start 的报到）

    def wait_hello(self, timeout=90.0) -> dict:
        def mine(r):
            if (r["src"] != "mod" or r.get("ev") != "hello" or r.get("reason") != "start"
                    or r["t_rx"] < self.launched_ms - 1000):
                return False
            # Mods 能读到 HC_TERMINAL_ID 时按终端对；读不到（不在 hc 里）才退回按会话号认领
            if isinstance(r.get("hcTerminal"), str):
                return r["hcTerminal"] == self.address
            return isinstance(r.get("sid"), str) and r["sid"] not in self.rig.claimed_sids

        rec = self.rig.wait_for(mine, timeout,
                                f"{self.name} 的 Mods 报到（没等到多半是弹了框；屏幕：{self.screen()}）")
        self.sid = rec["sid"]
        self.rig.claimed_sids.add(rec["sid"])
        self.pid = self.foreground_pid()
        return rec

    def wait_ready_nomod(self, timeout=60.0) -> dict:
        """没装 Mods 的会话：等它第一次上报状态（idle）。"""
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            t = self.get()
            if (t.get("status") or {}).get("state"):
                self.pid = self.foreground_pid()
                self.remember_sid()
                return t
            time.sleep(0.3)
        raise Timeout(f"{self.name} 60 秒内没就绪；屏幕：{self.screen()}")

    def remember_sid(self):
        """把进程文件里的会话号记下来，cleanup 按它删文件。没装 Mods（或 Mods 没加载成功）的会话只能这样知道。"""
        sid = read_session_id(self.pid) if self.pid else None
        if sid:
            self.sid = self.sid or sid
            self.rig.all_sids.add(sid)

    # -- 操作

    def send(self, text: str):
        self.rig.log("drv", msg="send", session=self.name, text=text)
        return self.rig.hc("send", "--json", self.address, text)
    def keys(self, *keys: str):
        self.rig.log("drv", msg="keys", session=self.name, keys=list(keys))
        return self.rig.hc("keys", "--json", self.address, *keys)

    def interrupt(self):
        """打断当前这一轮。按两次 esc：用户的 Claude Code 是 vim 编辑模式，从 INSERT 里开始的
        一轮按一次 esc 只退出 INSERT、不打断（2026-11-29 实测 5 个会话一致），第二次才停。"""
        self.rig.log("drv", msg="interrupt", session=self.name, sid=self.sid)
        return self.rig.hc("keys", "--json", self.address, "esc", "esc")

    def turn(self, prompt: str, label: str, timeout=240.0, wait_done=True) -> dict | None:
        """发一轮；返回主会话的 turn.complete 报告（wait_done=False 时只负责发）。"""
        mark = now_ms() - 1
        # 先记再发：hc send 返回前 Mods 的上报就已经到了
        self.rig.log("drv", msg="turn.sent", session=self.name, label=label, sid=self.sid, mark=mark)
        self.send(prompt)
        if not wait_done:
            return None
        return self.wait_turn_done(label, mark, timeout)

    def wait_turn_done(self, label: str, mark: int, timeout=240.0) -> dict:
        # 按会话号或终端号认（/clear、/resume 之后 self.sid 可能还是旧的）
        rec = self.rig.wait_for(
            lambda r: r["src"] == "mod" and r.get("ev") == "turn.complete" and not r.get("agentId")
            and r["t_rx"] >= mark and (self.sid is None or r.get("sid") == self.sid or r.get("term") == self.address),
            timeout, f"{self.name} 的 {label} 这一轮结束")
        self.sid = rec.get("sid") or self.sid
        self.rig.log("drv", msg="turn.done", session=self.name, label=label, sid=self.sid)
        return rec

    def exit(self, timeout=25.0) -> str:
        """/exit 正常退出；退不掉就 kill。返回 terminal 的最终状态。"""
        self.rig.log("drv", msg="exit", session=self.name, sid=self.sid)
        try:
            self.rig.hc("send", "--json", self.address, "/exit", check=False, timeout=15)
        except (subprocess.TimeoutExpired, HcError):
            pass
        state = self.wait_finished(timeout)
        if state != "finished":
            try:
                self.rig.hc("kill", "--json", self.address, check=False, timeout=15)
            except (subprocess.TimeoutExpired, HcError):
                pass
            state = self.wait_finished(10) or "unknown"
        try:
            self.rig.hc("rm", "--json", self.address, check=False, timeout=15)
        except subprocess.TimeoutExpired:
            pass
        self.rig.log("drv", msg="exited", session=self.name, state=state, sid=self.sid)
        return state

    def wait_finished(self, timeout) -> str | None:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                t = self.get()
            except HcError:
                return "gone"
            if t.get("state") == "finished":
                return "finished"
            time.sleep(0.2)
        return None

    def kill_rm(self):
        for cmd in (("kill", "--json", self.address), ("rm", "--json", self.address)):
            try:
                self.rig.hc(*cmd, check=False, timeout=15)
            except (subprocess.TimeoutExpired, HcError):
                pass

    # -- 会话切换（前提 3）

    def wait_session_end(self, reason: str, mark: int, timeout=15.0) -> dict:
        return self.rig.wait_for(
            lambda r: r["src"] == "mod" and r.get("ev") == "session.end" and (r.get("e") or {}).get("reason") == reason
            and r["t_rx"] >= mark, timeout, f"{self.name} 的 session.end（{reason}）")

    def next_hello(self, mark: int, timeout=15.0, differ_from: str | None = None) -> dict:
        """下一次心跳（Mods 现取的会话号）。differ_from：只要会话号跟它不同的那一次——切换前恰好有一次
        心跳在路上，不带这个条件会把旧会话号当成新的。"""
        rec = self.rig.wait_for(
            lambda r: r["src"] == "mod" and r.get("ev") == "hello" and r.get("hcTerminal") == self.address
            and r["t_rx"] >= mark and isinstance(r.get("sid"), str) and r.get("sid") != differ_from,
            timeout, f"{self.name} 的下一次心跳")
        self.sid = rec["sid"]
        return rec

    def resume(self, sid: str):
        mark = now_ms()
        self.send(f"/resume {sid}")
        try:
            return self.wait_session_end("resume", mark, timeout=12)
        except Timeout:
            # /resume 带参数也可能先进选择器：看一眼屏幕，回车选高亮的那一项
            self.rig.log("drv", msg="screen", session=self.name, screen=self.screen())
            self.keys("enter")
            return self.wait_session_end("resume", mark, timeout=25)


# ---------------------------------------------------------------- 反查（前提 3）


def sid_in(raw: str):
    try:
        sid = json.loads(raw).get("sessionId")
    except ValueError:
        return None
    return sid if isinstance(sid, str) else None


def pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def pid_pairs() -> list[tuple[int, str]]:
    """~/.claude/sessions 里现存的「进程号 → 会话号」，解析口径同 SessionResolver.readSessionId。"""
    pairs = []
    for pid, sid in ((int(name[:-5]), read_session_id(int(name[:-5])))
                     for name in os.listdir(SESSIONS_DIR) if name.endswith(".json") and name[:-5].isdigit()):
        if sid:
            pairs.append((pid, sid))
    return pairs


def lookup(rig: "Rig", label: str, sids) -> dict:
    """会话号 → 进程号 → hc 终端。Python 镜像与产品里的 `pids(forSession:)`（编成 pids 命令）各算一遍，
    再对照 Mods 自己报上来的终端号（HC_TERMINAL_ID）。"""
    table = rig.terminal_list()
    pairs = pid_pairs()
    reported: dict[str, set] = {}
    with rig.lock:
        for r in rig.records:
            if r["src"] == "mod" and r.get("sid") in sids:
                term = r.get("term") if isinstance(r.get("term"), str) else r.get("hcTerminal")
                if isinstance(term, str):
                    reported.setdefault(r["sid"], set()).add(term)
    result = {}
    for sid in sids:
        python = sorted(pid for pid, s in pairs if s == sid)
        result[sid] = {
            "pids_python": python,
            "pids_swift": rig.swift_pids(sid),
            "alive": {str(p): pid_alive(p) for p in python},
            "terminals": [{"address": t.get("address"), "name": t.get("name"),
                           "fg_pid": (t.get("foreground") or {}).get("pid"),
                           "status": (t.get("status") or {}).get("state")}
                          for t in table if (t.get("foreground") or {}).get("pid") in python],
            "mods_reported_terminals": sorted(reported.get(sid, [])),
        }
    rig.log("drv", msg="lookup", label=label, result=result)
    return result


# ---------------------------------------------------------------- 场景


def scene_plumbing(rig: Rig, args):
    """只验证管路：起会话 → 收到 Mods 报到 → 退出。顺带让 Claude Code 把本机版本的类型声明写进探测 Mods 目录。"""
    rig.receiver_start()
    s = rig.launch_claude("spike00-plumb")
    hello = s.wait_hello()
    print("报到：", json.dumps({k: hello.get(k) for k in ("sid", "cwd", "hcTerminal", "pluginRoot", "sessionInfo")}, ensure_ascii=False))
    print("pid 文件里的会话号：", read_session_id(s.pid), "| hc 终端：", s.address, "fg.pid", s.pid)
    time.sleep(1.0)
    types = sorted(glob.glob(os.path.join(rig.mod_dir, ".claude-plugin", "types", "**", "*.d.ts"), recursive=True))
    print("类型声明：", types or "（没生成）")
    s.snapshot("before-exit")
    print("退出：", s.exit())


def scene_p12(rig: Rig, args):
    """前提 1、2 与片段频率：正文 / 工具调用 / 长回复 / 被打断。"""
    rig.receiver_start()
    s = rig.launch_claude("spike00-p12")
    s.wait_hello()
    s.snapshot("after-launch")
    s.turn(PREAMBLE + "请用中文分 6 条要点介绍「终端复用器」是什么，每条 30 到 50 个字，直接输出要点。", "T1-正文")
    time.sleep(1.5)
    s.turn("运行 shell 命令 `sleep 2; echo spike-$((17*23))`，然后只回复命令的输出，不要加别的字。", "T2-工具")
    time.sleep(1.5)
    s.turn(PREAMBLE + "从 1 数到 40，每行格式「数字. 一句 12 字左右的中文抒情短句」，直接输出，不要前言。", "T3-长回复")
    time.sleep(1.5)
    mark = now_ms() - 1
    s.turn(PREAMBLE + "写一篇 800 字的短文，介绍潮汐是怎么形成的。", "T4-被打断", wait_done=False)
    rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "chunk"
                 and (r.get("e") or {}).get("kind") == "text" and r["t_rx"] >= mark, 120, "T4 第一个正文片段")
    time.sleep(2.5)
    print("打断：", json.dumps(s.interrupt(), ensure_ascii=False)[:400])
    s.wait_turn_done("T4-被打断", mark, 120)
    time.sleep(1.5)
    s.turn("只回复一个词：还在吗", "T5-打断后一轮")
    time.sleep(1.0)
    s.snapshot("before-exit")
    print("退出：", s.exit())
    time.sleep(1.0)  # 让会话文件监视线程读到最后的几行


def scene_p3(rig: Rig, args):
    """前提 3：会话号 → 进程 → 终端的反查，含 /clear、/resume、同一目录多个会话，以及子代理的事件。"""
    rig.write_endpoint(hello_ms=3000)  # 心跳短一点：会话切换后靠下一次心跳拿到新会话号
    rig.build_pids_cli()
    rig.receiver_start()
    a = rig.launch_claude("spike00-p3-a")
    a.wait_hello()
    b = rig.launch_claude("spike00-p3-b")
    b.wait_hello()
    old_a = a.sid
    lookup(rig, "同一目录两个会话启动后", [a.sid, b.sid])
    a.snapshot("A-after-launch")
    b.snapshot("B-after-launch")
    ma, mb = now_ms() - 1, now_ms() - 1
    a.send("只回复大写字母 A")
    b.send("只回复大写字母 B")
    a.wait_turn_done("A-并行", ma)
    b.wait_turn_done("B-并行", mb)
    lookup(rig, "两边各跑完一轮后", [a.sid, b.sid])

    mark = now_ms() - 1
    a.send("/clear")
    end = a.wait_session_end("clear", mark)
    new_a = a.next_hello(end["t_rx"], timeout=10, differ_from=old_a)["sid"]
    lookup(rig, "/clear 之后", [old_a, new_a])
    a.snapshot("A-after-clear")
    a.turn("只回复小写字母 c", "A2-清空后的新会话")
    lookup(rig, "新会话跑过一轮后", [old_a, new_a])

    mark = now_ms() - 1
    end = a.resume(old_a)
    a.next_hello(end["t_rx"], timeout=10, differ_from=new_a)
    lookup(rig, "/resume 回到旧会话之后", [old_a, new_a])
    a.snapshot("A-after-resume")
    a.turn("只回复小写字母 d", "A3-resume 后的旧会话")

    b.turn("请用 Task（Agent）工具派一个子代理，让它计算 17*23 并把结果告诉你。你自己不要算，"
           "也不要用 Bash；最后只回复结果。", "B-子代理")
    lookup(rig, "子代理跑完之后", [old_a, new_a, b.sid])

    c = None
    try:
        c = rig.launch_claude("spike00-p3-c", extra=["--resume", b.sid])
        c.wait_hello(timeout=45)
        c.snapshot("C-after-launch")
        lookup(rig, "C 用 --resume 打开 B 的会话之后", [old_a, new_a, b.sid])
    except SpikeError as err:
        rig.log("drv", msg="second-process-failed", error=str(err)[:2000])

    sids = sorted(rig.all_sids)
    for s in (c, a, b):
        if s:
            print(f"{s.name} 退出：", s.exit())
    time.sleep(1.0)
    lookup(rig, "全部退出之后", sids)
    for sid in sids:
        hits = sorted(glob.glob(os.path.join(PROJECTS_DIR, "*", sid + "*")))
        entries = []
        for hit in hits:
            rel = hit.replace(PROJECTS_DIR + os.sep, "")
            if os.path.isdir(hit):
                entries += [f"{os.path.relpath(f, PROJECTS_DIR)}（{os.path.getsize(f)} 字节）"
                            for f in sorted(glob.glob(os.path.join(hit, "**", "*"), recursive=True)) if os.path.isfile(f)]
            else:
                entries.append(f"{rel}（{os.path.getsize(hit)} 字节）")
        rig.log("drv", msg="session-files", sid=sid, entries=entries)


def scene_p4(rig: Rig, args):
    """前提 4：接收端（相当于 bridge）重启后 Mods 多久重新报到；顺带量慢接收端对流式输出的影响。"""
    rig.hello_ms = rig.hello_ms or 5000
    rig.write_endpoint()
    rig.receiver_start()
    s = rig.launch_claude("spike00-p4")
    s.wait_hello()
    wait = rig.hello_ms / 1000 * 3 + 10

    # (a) 空闲时的心跳节律
    ticks = []
    for _ in range(4):
        since = ticks[-1]["t_rx"] if ticks else 0
        ticks.append(rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "hello" and r.get("reason") == "timer"
                                  and r["t_rx"] > since, wait, "空闲心跳"))
    rig.log("drv", msg="idle-ticks", rx_gaps_ms=[y["t_rx"] - x["t_rx"] for x, y in zip(ticks, ticks[1:])],
            mod_gaps_ms=[y["t"] - x["t"] for x, y in zip(ticks, ticks[1:])])

    # (b) 空闲会话：接收端停 8 秒，同端口重启
    rig.receiver_stop()
    time.sleep(8)
    rig.receiver_start()
    listen = rig.listen_ms
    rec = rig.wait_for(lambda r: r["src"] == "mod" and r["t_rx"] >= listen, wait, "空闲会话、重启后的第一次上报")
    rig.log("drv", msg="restart-idle", down_s=8, recovered_after_ms=rec["t_rx"] - listen, first=rec.get("ev"),
            reason=rec.get("reason"))

    # (c) 一轮进行中：接收端停 4 秒再起
    mark = now_ms() - 1
    s.turn(PREAMBLE + "从 1 数到 60，每个数字单独一行，后面跟一句 15 字的中文短语。", "T-进行中重启", wait_done=False)
    rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "chunk"
                 and (r.get("e") or {}).get("kind") == "text" and r["t_rx"] >= mark, 120, "正文片段")
    time.sleep(1.0)
    rig.receiver_stop()
    time.sleep(4)
    rig.receiver_start()
    listen = rig.listen_ms
    rec = rig.wait_for(lambda r: r["src"] == "mod" and r["t_rx"] >= listen, 60, "一轮进行中、重启后的第一次上报")
    rig.log("drv", msg="restart-midturn", down_s=4, recovered_after_ms=rec["t_rx"] - listen, first=rec.get("ev"),
            reason=rec.get("reason"))
    s.wait_turn_done("T-进行中重启", mark, 240)
    time.sleep(1.0)

    # (d) 一轮里长时间跑工具时，心跳照不照常
    mark = now_ms() - 1
    s.turn("运行 shell 命令 `sleep 9; echo done-9`，然后只回复输出。", "T-长工具")
    hellos = rig.seen_since(mark, lambda r: r["src"] == "mod" and r.get("ev") == "hello")
    rig.log("drv", msg="ticks-during-tool-turn", count=len(hellos), at_ms=[h["t_rx"] - mark for h in hellos])

    # (e) /clear 之后心跳还在，带的是新会话号
    old = s.sid
    mark = now_ms() - 1
    s.send("/clear")
    end = s.wait_session_end("clear", mark)
    h = s.next_hello(end["t_rx"], timeout=wait, differ_from=old)
    rig.log("drv", msg="clear-then-tick", old_sid=old, new_sid=h["sid"])

    # (f) 换端口重启：心跳每次重读配置，多久报到新端口
    new_port = free_port()
    rig.receiver_stop()
    time.sleep(1)
    rig.receiver_start(port=new_port)
    listen = rig.listen_ms
    rig.write_endpoint(port=new_port)
    rec = rig.wait_for(lambda r: r["src"] == "mod" and r["t_rx"] >= listen, wait, "换端口后的第一次上报")
    rig.log("drv", msg="restart-newport", recovered_after_ms=rec["t_rx"] - listen, port=new_port)

    # (g) 慢接收端：正文片段的上报每条延迟 1.5 秒。await 模式（上报完才放下一段过去）与 fire 模式
    #     （不等上报）各跑一轮，前后各量一轮正常的做对照
    short = PREAMBLE + "从 1 数到 8，每行一个数字，不要别的字"
    s.turn(short, "S0-正常")
    rig.set_mode(kind="delay", seconds=1.5, only={"ev": "turn.step", "phase": "chunk", "kind": "text"})
    rig.write_endpoint(chunk_mode="await")
    time.sleep(0.5)
    s.turn(short, "S1-慢接收端-await", timeout=400)
    rig.write_endpoint(chunk_mode="fire")
    time.sleep(0.5)
    s.turn(short, "S2-慢接收端-fire", timeout=400)
    try:
        rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "drained", 90, "fire 模式的后台队列发完")
    except Timeout as err:
        rig.log("drv", msg="drained-timeout", error=str(err))
    rig.set_mode(kind="ok")
    rig.write_endpoint(chunk_mode="await")
    time.sleep(0.5)
    s.turn(short, "S3-恢复后")

    s.snapshot("before-exit")
    print("退出：", s.exit())
    time.sleep(1.0)


# ---------------------------------------------------------------- 前提 5：长期安装与对称卸载


def sha256(path):
    if not os.path.exists(path):
        return None
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def claude_state():
    """Claude Code 插件相关的磁盘状态：登记文件的哈希 + 几个目录的条目清单（三层）。"""
    state = {"files": {}, "dirs": {}}
    for rel in STATE_FILES:
        state["files"][rel] = sha256(os.path.join(CLAUDE_DIR, rel))
    for name in STATE_DIRS:
        base = os.path.join(CLAUDE_DIR, "plugins", name)
        entries = []
        for root, dirs, _files in os.walk(base):
            rel = os.path.relpath(root, base)
            if rel != "." and rel.count(os.sep) + 1 >= 3:
                dirs[:] = []
            entries.append(rel)
        state["dirs"][name] = sorted(entries)
    return state


def state_diff(before, after):
    out = {}
    for rel, digest in before["files"].items():
        if after["files"][rel] != digest:
            out[rel] = "新增" if digest is None else ("没了" if after["files"][rel] is None else "内容变了")
    for name, entries in before["dirs"].items():
        old, new = set(entries), set(after["dirs"][name])
        if old != new:
            out[f"plugins/{name}/"] = {"新增": sorted(new - old), "少了": sorted(old - new)}
    return out


def settings_plugin_keys():
    with open(SETTINGS, "rb") as f:
        data = json.loads(f.read())
    return {"enabledPlugins": data.get("enabledPlugins"), "extraKnownMarketplaces": data.get("extraKnownMarketplaces"),
            "env.CLAUDE_CODE_PLUGIN_DIRS": (data.get("env") or {}).get("CLAUDE_CODE_PLUGIN_DIRS")}


def installed_entry(plugin_id):
    try:
        with open(os.path.join(CLAUDE_DIR, "plugins", "installed_plugins.json"), encoding="utf8") as f:
            return json.load(f).get("plugins", {}).get(plugin_id)
    except (OSError, ValueError):
        return None


def known_marketplace(name):
    try:
        with open(os.path.join(CLAUDE_DIR, "plugins", "known_marketplaces.json"), encoding="utf8") as f:
            return json.load(f).get(name)
    except (OSError, ValueError):
        return None


def read_file(path):
    with open(path, "rb") as f:
        return f.read()


def claude_plugin(rig, *args, timeout=180):
    """跑 `claude plugin …`，把命令、退出码、输出都记进时间线；不抛错，由调用处判断。"""
    proc = subprocess.run([CLAUDE, "plugin", *args, "--json"], capture_output=True, text=True, timeout=timeout)
    out, err = proc.stdout.strip(), proc.stderr.strip()
    try:
        out_json = json.loads(out.splitlines()[-1]) if out else None
    except ValueError:
        out_json = None
    rig.log("drv", msg="claude-plugin", args=list(args), exit=proc.returncode, out=out_json or out[:2000], err=err[:2000])
    return proc.returncode, out_json or out, err


def claude_plugin_ok(rig, *args):
    """`claude plugin …` 必须成功的那几步（校验、加 marketplace、装）：失败就抛，让场景的收尾去复原。"""
    code, out, err = claude_plugin(rig, *args)
    if code != 0:
        raise SpikeError(f"claude plugin {' '.join(args)} 失败（退出码 {code}）：{err or out}")


def write_bytes_atomic(path, data, permissions):
    tmp = path + ".herdr-spike.tmp"
    with open(tmp, "wb") as f:
        f.write(data)
    os.chmod(tmp, permissions)
    os.replace(tmp, path)


def restore_settings(rig, original, label):
    """把 settings.json 复原成实验前的字节。只认「原样 + 本实验加的键」这一种情况：去掉本实验的键之后
    与原样相等才写回；别的键也变过（像是用户或 Claude Code 期间改了设置）就不动，大声记下来。"""
    with open(SETTINGS, "rb") as f:
        current = f.read()
    if current == original:
        return
    try:
        now, orig = json.loads(current), json.loads(original)
    except ValueError:
        rig.log("drv", msg="settings-restore", label=label, ok=False, why="现在的 settings.json 不是合法 JSON，没动它")
        return
    mine = (f"{PLUGIN}@{MKT}", MKT)
    for key in ("enabledPlugins", "extraKnownMarketplaces"):
        if isinstance(now.get(key), dict):
            for plugin in mine:
                now[key].pop(plugin, None)
            if not now[key] and key not in orig:
                del now[key]
    if isinstance(now.get("env"), dict):
        now["env"].pop("CLAUDE_CODE_PLUGIN_DIRS", None)
        if not now["env"] and "env" not in orig:
            del now["env"]
    if now == orig:
        write_bytes_atomic(SETTINGS, original, os.stat(SETTINGS).st_mode & 0o777)
        rig.log("drv", msg="settings-restore", label=label, ok=True, how="去掉本实验的键后与原样一致，整份写回实验前的字节")
    else:
        rig.log("drv", msg="settings-restore", label=label, ok=False,
                why="除了本实验的键，别的键也变了（像是用户或 Claude Code 期间改过设置），没动它",
                changed=sorted(k for k in set(now) | set(orig) if now.get(k) != orig.get(k)))


# 「按门匹配」的写法：只订阅聊天内容会走的七种门。用来实测内置的 cc-plugin-sec-default 越过
# attachment 等门的行时，还会不会在会话里留下「某某 mod 的 session.append hook was skipped」的通知。
APPEND_MATCHERS = """  on('session.append', { door: 'prompt' }, appendHook);
  on('session.append', { door: 'response' }, appendHook);
  on('session.append', { door: 'tool-result' }, appendHook);
  on('session.append', { door: 'queue' }, appendHook);
  on('session.append', { door: 'delivery' }, appendHook);
  on('session.append', { door: 'command' }, appendHook);
  on('session.append', { door: 'notice' }, appendHook);
"""
APPEND_HOOK = """
async function appendHook($, e, next) {
  await report($, 'session.append', 'pre', e);
  const kept = await next(e);
  await report($, 'session.append', 'kept', kept);
  return kept;
}
"""


def matcher_variant(text):
    """把订阅全部 session.append 的那个钩子换成按门匹配的七个；原文对不上就报错，不静默放过。"""
    head = "  on('session.append', async ($, e, next) => {"
    if text.count(head) != 1:
        raise SpikeError(f"register.js 里 session.append 钩子的开头应当恰好出现一次，实际 {text.count(head)} 次")
    start = text.index(head)
    end = text.index("  });\n", start) + len("  });\n")
    return text[:start] + APPEND_MATCHERS + text[end:] + APPEND_HOOK


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise SpikeError(f"要替换的原文应当恰好出现一次，实际 {text.count(old)} 次：{old[:60]}")
    return text.replace(old, new)


def skipped_notices(rig, mark):
    return rig.seen_since(mark, lambda r: r["src"] == "mod" and r.get("ev") == "session.append"
                          and f"{PLUGIN}: its" in json.dumps(r.get("e"), ensure_ascii=False))


def scene_p5(rig: Rig, args):
    """前提 5：长期安装与对称卸载；运行中的会话要 /reload-plugins 才加载。
    会动 ~/.claude/settings.json 和插件登记文件：原设置先落盘备份，每一步前后拍快照对照，结束时任凭中间错在哪都复原。"""
    market = os.path.join(rig.run_dir, "marketplace")
    plugin_src = os.path.join(market, "plugins", PLUGIN)
    shutil.copytree(rig.mod_dir, plugin_src)
    os.makedirs(os.path.join(market, ".claude-plugin"))
    with open(os.path.join(market, ".claude-plugin", "marketplace.json"), "w", encoding="utf8") as f:
        json.dump({"name": MKT, "owner": {"name": "herdr-chat-bridge"},
                   "plugins": [{"name": PLUGIN, "source": f"./plugins/{PLUGIN}",
                                "description": "herdr-chat-bridge 票 00 实验用探测 Mods"}]}, f, indent=2)
    cache_dir = os.path.join(CLAUDE_DIR, "plugins", "cache", MKT)  # 安装时 Claude Code 在这里放一份副本
    original_settings = read_file(SETTINGS)
    backup = os.path.join(rig.run_dir, "settings.before.json")  # 收尾代码自己出错时，原设置还有据可依
    write_bytes_atomic(backup, original_settings, 0o600)
    before = claude_state()
    rig.log("drv", msg="state", label="实验前", keys=settings_plugin_keys(), files=before["files"],
            dirs={k: len(v) for k, v in before["dirs"].items()}, backup=backup)
    sessions = []

    def watch_cache(label):
        """卸载之后盯 10 秒：cache 里那份副本什么时候没的；一直没没就看有没有打孤儿标记，然后由本实验删掉。"""
        deadline = time.monotonic() + 10
        while os.path.isdir(cache_dir) and time.monotonic() < deadline:
            time.sleep(0.25)
        left = os.path.isdir(cache_dir)
        markers = sorted(os.path.relpath(os.path.join(root, name), cache_dir)
                         for root, _dirs, files in os.walk(cache_dir) for name in files if name == ".orphaned_at") if left else []
        rig.log("drv", msg="cache-after-uninstall", step=label, gone_within_10s=not left, orphan_markers=markers)
        if left:
            shutil.rmtree(cache_dir)  # 本实验留下的；卸掉登记之后没人认领它
            rig.log("drv", msg="cache-after-uninstall", step=label, note="副本 10 秒后还在，本实验已手动删除")

    def unwind():
        """不管中间错在哪都走到这里：终端、插件、marketplace、设置各自复原，一步出错不盖住后面的。"""
        for s in sessions:
            s.kill_rm()
        for step, todo in (("uninstall", lambda: claude_plugin_ok(rig, "uninstall", f"{PLUGIN}@{MKT}")
                            if installed_entry(f"{PLUGIN}@{MKT}") is not None else None),
                           ("marketplace remove", lambda: claude_plugin_ok(rig, "marketplace", "remove", MKT)
                            if known_marketplace(MKT) is not None else None),
                           ("restore settings", lambda: restore_settings(rig, original_settings, "收尾"))):
            try:
                todo()
            except Exception as err:  # noqa: BLE001 —— 收尾里什么错都要接住
                rig.log("drv", msg="unwind-error", step=step, error=repr(err), backup=backup)

    try:
        rig.receiver_start()
        # S1：还没装 Mods 时就开着的会话
        s1 = rig.launch_claude("spike00-p5-s1", mod_dir=None)
        sessions.append(s1)
        s1.wait_ready_nomod()

        claude_plugin_ok(rig, "validate", market)
        claude_plugin_ok(rig, "marketplace", "add", market)
        claude_plugin_ok(rig, "install", f"{PLUGIN}@{MKT}")
        claude_plugin(rig, "list")
        rig.log("drv", msg="state", label="安装之后", diff=state_diff(before, claude_state()), keys=settings_plugin_keys(),
                installed=installed_entry(f"{PLUGIN}@{MKT}"), marketplace=known_marketplace(MKT))

        # 运行中的 S1：装完先跑一轮，Mods 不该有动静；/reload-plugins 之后才报到
        mark = now_ms() - 1
        s1.send(SHORT)
        rig.hc("wait", "--json", s1.address, "--timeout", "90")
        rig.log("drv", msg="reload-check", step="装好了、还没 reload", session="s1",
                reports=len(rig.seen_since(mark, lambda r: r["src"] == "mod" and r.get("sid") == s1.sid)))
        t0 = now_ms() - 1
        s1.send("/reload-plugins")
        try:
            hello = rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "hello" and r.get("hcTerminal") == s1.address
                                 and r["t_rx"] >= t0, 60, "S1 敲 /reload-plugins 后的报到")
        except Timeout:
            rig.log("drv", msg="screen", session="s1", step="/reload-plugins 之后一直没报到", screen=str(s1.screen())[:4000])
            raise
        rig.log("drv", msg="reload-check", step="敲了 /reload-plugins", session="s1", hello_after_ms=hello["t_rx"] - t0,
                reason=hello.get("reason"), ver=hello.get("ver"), pluginRoot=hello.get("pluginRoot"))

        # S2：装好之后新开的会话，不带任何参数就该加载
        s2 = rig.launch_claude("spike00-p5-s2", mod_dir=None)
        sessions.append(s2)
        h2 = s2.wait_hello()
        rig.log("drv", msg="install-check", step="装好之后新开的会话", ver=h2.get("ver"), pluginRoot=h2.get("pluginRoot"),
                pluginName=h2.get("pluginName"), reason=h2.get("reason"))

        # S2 跑一轮：内置的 cc-plugin-sec-default 越过 attachment 等门的行时，会话里会多出「hook was skipped」的通知
        mark = now_ms() - 1
        s2.turn(SHORT, "S2-装好后第一轮")
        rig.log("drv", msg="skipped-notice", step="订阅全部 session.append（0.0.0）", session="s2",
                notices=len(skipped_notices(rig, mark)))

        # 改源文件：版本号 + 改成按门匹配；新会话吃不吃得到、运行中的会话要不要 reload
        target = os.path.join(plugin_src, "hooks", "register.js")
        with open(target, encoding="utf8") as f:
            text = f.read()
        with open(target, "w", encoding="utf8") as f:
            f.write(replace_once(matcher_variant(text), "const PROBE_VERSION = '0.0.0';", "const PROBE_VERSION = '0.0.1';"))
        claude_plugin_ok(rig, "validate", plugin_src)
        rig.log("drv", msg="edit-source", note=f"{PLUGIN}/hooks/register.js：版本改成 0.0.1，session.append 改成按 door 匹配的七个钩子")
        s3 = rig.launch_claude("spike00-p5-s3", mod_dir=None)
        sessions.append(s3)
        h3 = s3.wait_hello()
        rig.log("drv", msg="install-check", step="改了源文件后新开的会话", ver=h3.get("ver"), pluginRoot=h3.get("pluginRoot"),
                installed=installed_entry(f"{PLUGIN}@{MKT}"))
        mark = now_ms() - 1
        s3.turn(SHORT, "S3-改过源文件后第一轮")
        rig.log("drv", msg="skipped-notice", step="按门匹配（0.0.1）", session="s3", notices=len(skipped_notices(rig, mark)))
        t0 = now_ms() - 1
        s2.send("/reload-plugins")
        h2b = rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "hello" and r.get("hcTerminal") == s2.address
                           and r["t_rx"] >= t0, 60, "S2 敲 /reload-plugins 后的报到")
        rig.log("drv", msg="reload-check", step="改了源文件、S2 敲 /reload-plugins", session="s2", ver=h2b.get("ver"))

        # 卸载：先卸插件、再移 marketplace
        claude_plugin_ok(rig, "uninstall", f"{PLUGIN}@{MKT}")
        claude_plugin_ok(rig, "marketplace", "remove", MKT)
        rig.log("drv", msg="state", label="卸载之后", diff=state_diff(before, claude_state()), keys=settings_plugin_keys(),
                settings_bytes_equal=read_file(SETTINGS) == original_settings,
                installed=installed_entry(f"{PLUGIN}@{MKT}"), marketplace=known_marketplace(MKT))
        watch_cache("uninstall + marketplace remove")
        for s in (s3, s2, s1):
            print(f"{s.name} 退出：", s.exit())
        sessions.clear()
        s4 = rig.launch_claude("spike00-p5-s4", mod_dir=None)
        sessions.append(s4)
        s4.wait_ready_nomod()
        mark = now_ms() - 1
        s4.send(SHORT)
        rig.hc("wait", "--json", s4.address, "--timeout", "90")
        rig.log("drv", msg="uninstall-check", step="卸载之后新开的会话",
                reports=len(rig.seen_since(mark, lambda r: r["src"] == "mod" and r.get("sid") == s4.sid)))
        print(f"{s4.name} 退出：", s4.exit())
        sessions.clear()
    finally:
        unwind()

    # 对照：只跑 marketplace remove、不先 uninstall，cache 里的副本会怎样
    try:
        claude_plugin_ok(rig, "marketplace", "add", market)
        claude_plugin_ok(rig, "install", f"{PLUGIN}@{MKT}")
        claude_plugin_ok(rig, "marketplace", "remove", MKT)
        rig.log("drv", msg="remove-only", settings_bytes_equal=read_file(SETTINGS) == original_settings,
                state_diff=state_diff(before, claude_state()))
    finally:
        unwind()
        watch_cache("只跑 marketplace remove")

    # 方式二：只写设置里的 env.CLAUDE_CODE_PLUGIN_DIRS（按 --plugin-dir 的方式加载）
    before_c = read_file(SETTINGS)
    data = json.loads(before_c)
    data.setdefault("env", {})["CLAUDE_CODE_PLUGIN_DIRS"] = rig.mod_dir
    mode = os.stat(SETTINGS).st_mode & 0o777
    written_c = json.dumps(data, indent=2, ensure_ascii=False).encode("utf8")
    write_bytes_atomic(SETTINGS, written_c, mode)
    rig.log("drv", msg="state", label="写入 env.CLAUDE_CODE_PLUGIN_DIRS 之后", keys=settings_plugin_keys())
    s5 = None
    try:
        s5 = rig.launch_claude("spike00-p5-s5", mod_dir=None)
        sessions.append(s5)
        try:
            h5 = s5.wait_hello(timeout=60)
            rig.log("drv", msg="install-check", step="只写 env.CLAUDE_CODE_PLUGIN_DIRS", loaded=True, ver=h5.get("ver"),
                    pluginRoot=h5.get("pluginRoot"), pluginName=h5.get("pluginName"), reason=h5.get("reason"))
        except Timeout as err:
            rig.log("drv", msg="install-check", step="只写 env.CLAUDE_CODE_PLUGIN_DIRS", loaded=False, error=str(err)[:1500])
    finally:
        try:
            if s5:
                print(f"{s5.name} 退出：", s5.exit())
        finally:
            if read_file(SETTINGS) == written_c:
                write_bytes_atomic(SETTINGS, before_c, mode)
            else:
                restore_settings(rig, before_c, "方式二收尾")
    rig.log("drv", msg="state", label="全部结束、复原之后", diff=state_diff(before, claude_state()),
            settings_bytes_equal=read_file(SETTINGS) == original_settings)
    time.sleep(1.0)


def scene_esc(rig: Rig, args):
    """附带发现的复现：vim 编辑模式下，从 INSERT 里开始的一轮按一次 esc 不打断，第二次才停。"""
    rig.receiver_start()
    s = rig.launch_claude("spike00-esc")
    s.wait_hello()
    long = PREAMBLE + "写一篇 800 字的短文，介绍潮汐是怎么形成的。"

    def box_mode():
        text = rig.hc("read", "--json", s.address, check=False)
        found = re.search(r"-- (INSERT|NORMAL) --", str(text.get("text") if isinstance(text, dict) else text))
        return found.group(1) if found else "没有指示（NORMAL）"

    def start_from_insert(label):
        if box_mode() != "INSERT":
            s.keys("i")
            time.sleep(0.6)
        mode = box_mode()
        mark = now_ms() - 1
        s.turn(long, label, wait_done=False)
        rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "chunk"
                     and (r.get("e") or {}).get("kind") == "text" and r["t_rx"] >= mark, 120, "正文片段")
        time.sleep(1.0)
        return mode, mark

    def stopped_since(t):
        return rig.seen_since(t, lambda r: r["src"] == "mod" and r.get("ev") == "session.stop")

    # 1) 从 INSERT 里开始的一轮，bridge 现在的做法：hc interrupt（单次 esc）
    mode, mark = start_from_insert("E1-单次-hc-interrupt")
    t = now_ms()
    out = rig.hc("interrupt", "--json", "--timeout", "3", s.address, check=False)  # 默认会盯 10 秒，这里只看 3 秒
    time.sleep(1.0)
    single = stopped_since(t)
    rig.log("drv", msg="esc-once", how="hc interrupt", box_mode_at_start=mode, hc=out, stopped_by_single_esc=bool(single),
            box_mode_after=box_mode())
    if not single:
        s.keys("esc")
    s.wait_turn_done("E1-单次-hc-interrupt", mark, 240)

    # 2) 同样从 INSERT 里开始，单次 hc keys esc；没停就再按一次
    mode, mark = start_from_insert("E2-单次-keys-esc")
    t = now_ms()
    s.keys("esc")
    time.sleep(1.0)
    single = stopped_since(t)
    rig.log("drv", msg="esc-once", how="hc keys esc", box_mode_at_start=mode, stopped_by_single_esc=bool(single),
            box_mode_after=box_mode())
    if not single:
        s.keys("esc")
    s.wait_turn_done("E2-单次-keys-esc", mark, 240)

    # 3) 从 INSERT 里开始，连按两次
    mode, mark = start_from_insert("E3-连按两次")
    t = now_ms()
    s.keys("esc", "esc")
    done = s.wait_turn_done("E3-连按两次", mark, 240)
    rig.log("drv", msg="esc-twice", box_mode_at_start=mode, stopped=bool(stopped_since(t)),
            turn_complete=done.get("e", {}).get("isAborted"))
    print("退出：", s.exit())
    time.sleep(1.0)


def scene_p05(rig: Rig, args):
    """票 05：思考片段、用户输入（prompt.submit 与 prompt 门的落盘）、回复进行中再发一句（排队）的原始形状。"""
    rig.receiver_start()
    s = rig.launch_claude("spike05-think", extra=["--model", args.model] if getattr(args, "model", None) else [])
    s.wait_hello()
    s.turn("请先仔细思考，再只回复一个数字：17 乘以 23 再减去 19 等于多少？", "T1-思考")
    time.sleep(1.5)
    mark = now_ms() - 1
    s.turn(PREAMBLE + "从 1 数到 25，每行格式「数字. 一句 12 字左右的中文短句」，直接输出。", "T2-长回复", wait_done=False)
    rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "chunk"
                 and (r.get("e") or {}).get("kind") == "text" and r["t_rx"] >= mark, 120, "T2 第一个正文片段")
    time.sleep(1.0)
    s.send("排队的第二句：只回复 好")
    s.wait_turn_done("T2-长回复", mark, 180)
    time.sleep(8.0)
    s.snapshot("before-exit")
    print("退出：", s.exit())
    time.sleep(1.0)


def scene_p05q(rig: Rig, args):
    """票 05 评审追问：回复进行中连发两句，落盘是一行还是两行、各自什么时候落。"""
    rig.receiver_start()
    s = rig.launch_claude("spike05-queue")
    s.wait_hello()
    mark = now_ms() - 1
    s.turn(PREAMBLE + "从 1 数到 20，每行格式「数字. 一句 12 字左右的中文短句」，直接输出。", "Q-长回复", wait_done=False)
    rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "chunk"
                 and (r.get("e") or {}).get("kind") == "text" and r["t_rx"] >= mark, 120, "第一个正文片段")
    time.sleep(0.8)
    s.send("排队一：只回复 甲")
    time.sleep(0.8)
    s.send("排队二：只回复 乙")
    s.wait_turn_done("Q-长回复", mark, 180)
    time.sleep(15.0)
    s.snapshot("before-exit")
    print("退出：", s.exit())
    time.sleep(1.0)


def scene_p05q2(rig: Rig, args):
    """票 05 评审追问：同一轮里排队两句（长回复进行中连发），之后怎么落盘。"""
    rig.receiver_start()
    s = rig.launch_claude("spike05-queue2")
    s.wait_hello()
    mark = now_ms() - 1
    s.turn(PREAMBLE + "从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。", "Q2-长回复", wait_done=False)
    rig.wait_for(lambda r: r["src"] == "mod" and r.get("ev") == "turn.step" and r.get("phase") == "chunk"
                 and (r.get("e") or {}).get("kind") == "text" and r["t_rx"] >= mark, 120, "第一个正文片段")
    s.send("排队一：只回复 甲")
    time.sleep(args.gap if getattr(args, "gap", None) else 0)
    s.send("排队二：只回复 乙")
    s.wait_turn_done("Q2-长回复", mark, 240)
    time.sleep(20.0)
    s.snapshot("before-exit")
    print("退出：", s.exit())
    time.sleep(1.0)


def scene_p06(rig: Rig, args):
    """票 06：工具调用的原始形状——tool.call 前后、turn.step 的 tool/input 片段、session.append 各门（含 REPL 层的合成行）、
    失败的工具、MB 级结果。"""
    rig.receiver_start()
    s = rig.launch_claude("spike06-tools")
    s.wait_hello()
    s.turn("这是一次工具卡片测试：不要用任何技能、不要派子代理。依次做三件事，每件单独一次 Bash 调用：" +
           "1) 执行 sleep 2; echo hello；2) 执行 ls /definitely-not-here-06（会失败，正常）；" +
           "3) 执行 seq 1 300000（输出很长，正常）。做完只回复「完成」。", "T1-工具", timeout=240)
    time.sleep(1.5)
    s.turn("用 Read 工具读 /etc/hosts 的前 3 行，然后只回复「读完」。", "T2-读文件", timeout=180)
    time.sleep(8.0)
    s.snapshot("before-exit")
    print("退出：", s.exit())
    time.sleep(1.0)


SCENES = {"plumbing": scene_plumbing, "p12": scene_p12, "p3": scene_p3, "p4": scene_p4, "p5": scene_p5, "esc": scene_esc, "p05": scene_p05, "p05q": scene_p05q, "p05q2": scene_p05q2, "p06": scene_p06}


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def cmd_run(args):
    run_dir = os.path.realpath(args.run_dir or os.path.join(os.environ.get("TMPDIR", "/tmp"), f"herdr-mods-spike-{time.strftime('%Y%m%d-%H%M%S')}"))
    os.makedirs(run_dir, exist_ok=True)
    rig = Rig(run_dir, os.path.realpath(args.cwd), args.hello_ms, args.chunk_mode, args.port or free_port())
    rig.render_mod()
    print(f"run 目录：{run_dir}\n工作目录：{rig.cwd}\n接收端端口：{rig.port}")
    try:
        rig.start_background()
        SCENES[args.scene](rig, args)
    finally:
        rig.close()
        print(f"时间线：{run_dir}/timeline.jsonl（{len(rig.records)} 条）；会话号：{sorted(rig.all_sids)}")


def cmd_cleanup(args):
    """按会话号精确删除实验会话留下的文件；不带 --yes 只列不删。"""
    with open(os.path.join(args.run_dir, "sids.json"), encoding="utf8") as f:
        info = json.load(f)
    sids = info["sids"]
    bad = [sid for sid in sids if not re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", sid)]
    if bad:  # 下面按 *<会话号>* 通配删整棵 ~/.claude，一个空串就能匹配全部
        raise SystemExit(f"sids.json 里有不像会话号的条目 {bad!r}，拒绝清理")
    print(f"实验工作目录：{info['cwd']}\n会话号 {len(sids)} 个：{sids}")
    targets = []
    # 会话文件在 ~/.claude 下按会话号找；Claude 给每个会话的草稿目录在 /private/tmp/claude-501 下
    roots = [CLAUDE_DIR, "/private/tmp/claude-501"]
    for sid in sids:
        for root in roots:
            for hit in glob.glob(os.path.join(root, "**", f"*{sid}*"), recursive=True):
                targets.append(hit)
    swept = []
    # 没装 Mods、没来得及记下会话号的会话，会在 claude-501 下留一个空草稿目录。只有 --cwd 不是任何一份代码仓库
    # （目录下没有 .git）时才认领：那下面「实验开始之后才出现、里面没有任何文件」的目录都算它的。
    scratch_root = os.path.join("/private/tmp/claude-501", info["cwd"].strip("/").replace("/", "-").replace(".", "-"))
    dedicated = not os.path.exists(os.path.join(info["cwd"], ".git"))
    if dedicated and info.get("started_ms") and os.path.isdir(scratch_root):
        for entry in os.listdir(scratch_root):
            path = os.path.join(scratch_root, entry)
            if any(sid in entry for sid in sids):
                continue
            fresh = os.path.getmtime(path) * 1000 >= info["started_ms"] - 1000
            empty = os.path.isdir(path) and not any(files for _root, _dirs, files in os.walk(path))
            if fresh and empty:
                swept.append(path)
                targets.append(path)
    targets = sorted(set(targets))
    if not targets:
        print("没有残留。")
        return
    for hit in targets:
        kind = "目录（实验开始后新出现的空草稿目录，按会话号对不上）" if hit in swept else (
            "目录" if os.path.isdir(hit) else f"{os.path.getsize(hit)} 字节")
        print(f"  {hit}  [{kind}]")
    if not args.yes:
        print("（只列未删；确认都是实验会话的文件后加 --yes）")
        return
    for hit in targets:
        shutil.rmtree(hit) if os.path.isdir(hit) else os.remove(hit)
        print(f"已删 {hit}")
    # 测试时敲的提示还会留在 ~/.claude/history.jsonl 里（按会话号能认出来）。不删：正在运行的 Claude Code
    # 会话在往这个文件里追加，改写它有风险；这些行也只在实验目录里按上箭头才会出现。
    history = os.path.join(CLAUDE_DIR, "history.jsonl")
    lines = 0
    if os.path.exists(history):
        with open(history, encoding="utf8", errors="replace") as f:
            for line in f:
                try:
                    lines += json.loads(line).get("sessionId") in sids
                except ValueError:
                    pass
    if lines:
        print(f"提示历史 ~/.claude/history.jsonl 里还有 {lines} 行是这些会话敲的（不删，见 README）")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    run = sub.add_parser("run", help="跑一个场景")
    run.add_argument("scene", choices=sorted(SCENES))
    run.add_argument("--cwd", default=REPO, help="跑测试会话的目录（须已被 Claude Code 信任）")
    run.add_argument("--run-dir", help="证据输出目录（默认 $TMPDIR/herdr-mods-spike-<时间>）")
    run.add_argument("--port", type=int, help="接收端端口（默认随机空闲端口）")
    run.add_argument("--hello-ms", type=int, default=0, help="Mods 心跳间隔（毫秒，0 = 不跳）")
    run.add_argument("--model", help="p05：给 claude 的 --model")
    run.add_argument("--gap", type=float, help="p05q2：两句排队之间隔几秒")
    run.add_argument("--chunk-mode", choices=["await", "fire"], default="await")
    run.set_defaults(func=cmd_run)
    clean = sub.add_parser("cleanup", help="按会话号清理实验会话文件")
    clean.add_argument("run_dir")
    clean.add_argument("--yes", action="store_true")
    clean.set_defaults(func=cmd_cleanup)
    args = ap.parse_args()
    try:
        args.func(args)
    except SpikeError as err:
        print(f"失败：{err}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
