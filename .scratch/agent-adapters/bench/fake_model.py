#!/usr/bin/env python3
"""实验台的假模型：按剧本流式回 Anthropic Messages 格式的响应，驱动真 omp。只听本机回环、不花额度。

用法：python3 -I fake_model.py <port> <requests.log>

剧本靠对话里用户消息的 `#scn:<名字>` 选（scenario_of）。最后一条是工具结果的请求（工具跑完后的下一次模型请求）
一律回一段收尾正文；没带标签的请求（子代理、压缩摘要…）回一段短正文。
"""
import json
import re
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
LOG_PATH = sys.argv[2]
CHUNK_GAP = float(sys.argv[3]) if len(sys.argv) > 3 else 0.02
# 每个剧本键收到过几次请求（不清零：子代理的请求会插在主对话的两次请求之间，清零会让工具调用再来一遍）
counts = {}


def occurrence(key):
    """→ 这是同一剧本键（带标签的那句用户原话）的第几次请求。带标签的用户消息会一直留在对话里，所以
    「只在第一次请求回工具调用」要靠它——否则工具跑完后的下一次请求又回一次，omp 就无限循环。"""
    counts[key] = counts.get(key, 0) + 1
    return counts[key]


def text_of(content):
    if isinstance(content, str):
        return content
    return "\n".join(
        b.get("text", "") for b in content or [] if isinstance(b, dict) and b.get("type") == "text"
    )


def classify(body):
    """→ (剧本名, 这是不是「工具结果之后」的请求, 剧本键)。剧本键 = 带标签的那句用户原话：
    子代理的请求会插在主对话的两次请求之间，按「上一个标签」计数会被它清零，所以按原话计。"""
    messages = body.get("messages") or []
    last = messages[-1] if messages else {}
    last_content = last.get("content")
    after_tool = (
        last.get("role") == "user"
        and not isinstance(last_content, str)
        and any(isinstance(b, dict) and b.get("type") == "tool_result" for b in last_content or [])
    )
    tag, key = "text", ""
    for m in messages:
        if m.get("role") == "user":
            text = text_of(m.get("content"))
            found = re.findall(r"#scn:([a-z_0-9]+)", text)
            if found:
                tag, key = found[-1], text[:200]
    return tag, after_tool, key


def script_for(tag, after_tool, nth=1):
    """→ (块列表, stop_reason)。块 = (种类, 内容)：text / thinking 给片段列表，tool_use 给参数对象。"""
    if after_tool:
        return [("text", ["All ", "done ", "here."])], "end_turn"
    if tag == "empty":
        return [], "end_turn"
    if tag == "think":
        return (
            [("thinking", ["Let me ", "think ", "about it."]), ("text", ["The answer ", "is 42."])],
            "end_turn",
        )
    if tag == "tool" and nth == 1:
        return (
            [
                ("text", ["Running ", "it."]),
                (
                    "tool_use",
                    {
                        "id": "toolu_bench_1",
                        "name": "bash",
                        "input": {"command": "echo bench-ok", "intent": "print a greeting"},
                    },
                ),
            ],
            "tool_use",
        )
    if tag == "edit" and nth == 1:
        return (
            [
                (
                    "tool_use",
                    {
                        "id": "toolu_bench_1",
                        "name": "edit",
                        "input": {"path": "bench.txt", "oldText": "one", "newText": "ONE"},
                    },
                )
            ],
            "tool_use",
        )
    if tag == "big" and nth == 1:
        return (
            [
                (
                    "tool_use",
                    {
                        "id": "toolu_bench_1",
                        "name": "bash",
                        "input": {
                            "command": "python3 -c 'print(\"x\" * 300000)'",
                            "intent": "print a large output",
                        },
                    },
                )
            ],
            "tool_use",
        )
    if tag == "task" and nth == 1:
        # omp 的 task 工具：{context, tasks: [{task, solutionSpace, name?, agent?}]}
        return (
            [
                (
                    "tool_use",
                    {
                        "id": "toolu_bench_1",
                        "name": "task",
                        "input": {
                            "context": "bench run",
                            "tasks": [{"task": "say hi and stop", "solutionSpace": "none", "name": "bench-sub"}],
                        },
                    },
                )
            ],
            "tool_use",
        )
    if tag == "slow":
        return [("text", ["tick%d " % i for i in range(120)])], "end_turn"
    return [("text", ["Hello ", "from ", "the bench."])], "end_turn"


def cut(text, parts):
    """把一段文字匀成 parts 片。"""
    size = max(1, -(-len(text) // parts))
    return [text[i : i + size] for i in range(0, len(text), size)]


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def do_GET(self):
        # 模型发现一类的探测：回一张空表
        payload = json.dumps({"data": [], "models": []}).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_POST(self):
        length = int(self.headers.get("content-length") or 0)
        raw = self.rfile.read(length) if length else b""
        try:
            body = json.loads(raw or b"{}")
        except ValueError:
            body = {}
        tag, after_tool, key = classify(body) if "messages" in body else ("n/a", False, "")
        nth = occurrence(key)
        tools = [
            t.get("name") for t in body.get("tools") or [] if isinstance(t, dict) and t.get("name")
        ]
        note = {
            "path": self.path,
            "stream": bool(body.get("stream")),
            "model": body.get("model"),
            "tag": tag,
            "after_tool": after_tool,
            "messages": len(body.get("messages") or []),
            "tools": tools,
            "thinking": body.get("thinking"),
            "max_tokens": body.get("max_tokens"),
            "system_head": text_of(body.get("system"))[:90] if body is not None else "",
        }
        if tag == "task" and not after_tool:
            # 记下 task 工具的入参形状，剧本好照着写
            note["task_schema"] = [
                t.get("input_schema") for t in body.get("tools") or [] if isinstance(t, dict) and t.get("name") == "task"
            ]
        failing = tag == "err" or (tag == "flaky" and nth <= 2)
        if tag != "n/a" and not failing:
            blocks, stop = script_for(tag, after_tool, nth)
            note["blocks"] = [kind for kind, _ in blocks]
        with open(LOG_PATH, "a", encoding="utf-8") as log:
            log.write(json.dumps(note, ensure_ascii=False) + "\n")
        if failing:
            payload = json.dumps(
                {
                "type": "error",
                "error": {
                    "type": "overloaded_error" if tag == "flaky" else "invalid_request_error",
                    "message": "bench overloaded" if tag == "flaky" else "bench says no",
                },
            }
            ).encode()
            self.send_response(500 if tag == "flaky" else 400)
            if tag == "flaky":
                self.send_header("retry-after", "1")
            self.send_header("content-type", "application/json")
            self.send_header("content-length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
            return
        if body.get("stream"):
            self.stream(blocks, stop)
        else:
            self.plain(blocks, stop)

    def sse(self, obj):
        self.wfile.write(("event: %s\ndata: %s\n\n" % (obj["type"], json.dumps(obj, ensure_ascii=False))).encode())
        self.wfile.flush()

    def gap(self):
        if CHUNK_GAP:
            time.sleep(CHUNK_GAP)

    def content(self, blocks):
        out = []
        for kind, body in blocks:
            if kind == "text":
                out.append({"type": "text", "text": "".join(body)})
            elif kind == "thinking":
                out.append({"type": "thinking", "thinking": "".join(body), "signature": "bench-sig"})
            else:
                out.append(
                    {
                        "type": "tool_use",
                        "id": body["id"],
                        "name": body["name"],
                        "input": body["input"],
                    }
                )
        return out

    def plain(self, blocks, stop):
        message = {
            "id": "msg_bench",
            "type": "message",
            "role": "assistant",
            "model": "bench",
            "content": self.content(blocks),
            "stop_reason": stop,
            "stop_sequence": None,
            "usage": {"input_tokens": 12, "output_tokens": 34},
        }
        payload = json.dumps(message, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def stream(self, blocks, stop):
        self.close_connection = True
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("cache-control", "no-cache")
        self.send_header("connection", "close")
        self.end_headers()
        self.sse(
            {
                "type": "message_start",
                "message": {
                    "id": "msg_bench",
                    "type": "message",
                    "role": "assistant",
                    "model": "bench",
                    "content": [],
                    "stop_reason": None,
                    "stop_sequence": None,
                    "usage": {"input_tokens": 12, "output_tokens": 1},
                },
            }
        )
        for index, (kind, body) in enumerate(blocks):
            if kind == "tool_use":
                self.sse(
                    {
                        "type": "content_block_start",
                        "index": index,
                        "content_block": {"type": "tool_use", "id": body["id"], "name": body["name"], "input": {}},
                    }
                )
                wire = json.dumps(body["input"], ensure_ascii=False)
                for piece in cut(wire, 3):
                    self.gap()
                    self.sse(
                        {
                            "type": "content_block_delta",
                            "index": index,
                            "delta": {"type": "input_json_delta", "partial_json": piece},
                        }
                    )
            else:
                self.sse(
                    {
                        "type": "content_block_start",
                        "index": index,
                        "content_block": {"type": kind, kind: ""},
                    }
                )
                for piece in body:
                    self.gap()
                    delta = {"type": "text_delta", "text": piece} if kind == "text" else {"type": "thinking_delta", "thinking": piece}
                    self.sse({"type": "content_block_delta", "index": index, "delta": delta})
                if kind == "thinking":
                    self.sse(
                        {
                            "type": "content_block_delta",
                            "index": index,
                            "delta": {"type": "signature_delta", "signature": "bench-sig"},
                        }
                    )
            self.sse({"type": "content_block_stop", "index": index})
        self.sse(
            {
                "type": "message_delta",
                "delta": {"stop_reason": stop, "stop_sequence": None},
                "usage": {"output_tokens": 34},
            }
        )
        self.sse({"type": "message_stop"})


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
