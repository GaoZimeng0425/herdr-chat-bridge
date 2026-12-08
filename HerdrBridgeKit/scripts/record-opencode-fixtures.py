#!/usr/bin/env python3
"""从本机 opencode 的后台服务录制测试夹具（agent-adapters 11：opencode 历史）。

用法（在仓库任意位置）：
    python3 -I HerdrBridgeKit/scripts/record-opencode-fixtures.py [输出目录]

输出目录缺省 `HerdrBridgeKit/Tests/Fixtures/opencode`。读的是 opencode 自己登记的那个本机服务（地址与口令取自
`~/.local/state/opencode/service.json`，与 bridge 运行时读的是同一个文件），只发 GET；口令不打印、不落盘。
opencode 升级后重录一遍、跑 `Opencode*` 测试就是样本回归。

每条消息先裁剪、再脱敏（与 `record-omp-fixtures.py` 同一套规则）：
  · 裁剪：去掉词典不读的重字段（用量、快照、各家模型的原生数据、消息与工具的 metadata、用户消息的附件清单、出错里的响应体），
    不该显示的那几类消息（系统注入、通知）只留种类、描述与来源；
  · 每个字符串最长 300 字（更长的留头，结尾标 `…[+原长差]`）；
  · 脱敏：用户名 / 家目录 / 邮箱 / 姓名 / Tailscale 地址 / 设备序列号换成占位值（规则与 omp 那份共用一张表），
    另加一条通用的「key = 一长串」凭据样式。

夹具怎么来的（一行一条消息，就是接口按先后给出的那一串）：
  opencode-session-first-turn.jsonl    真实会话整份（opencode 2.4.5，2026-12-08 从手机发出第一句的那一条）：一句用户输入、
                                       三步 shell 调用、最后的正文、idle 标记。
  opencode-session-tool-run.jsonl      真实会话整份：一句用户输入带出三十多步（read / shell / grep / subagent），其中一次 read 出错；
                                       两条子代理完成的通知（不该显示的 synthetic）。
  opencode-session-compacted.jsonl     真实会话整份（249 条，一页 100 条时要翻三页）：四轮对话，中途三次压缩。
  opencode-session-interrupted.jsonl   真实会话里连续的一段（原样）：几步 shell 调用、被打断的一步（aborted）、outcome 是
                                       interrupted 的 idle 标记，接着下一轮说到收尾。
  opencode-session-failed.jsonl        真实会话里连续的一段（末尾 12 条，原样）：几步 edit / shell，最后一步额度用尽出错、
                                       idle 标记带着同一条出错原文。
"""

import base64
import importlib.util
import json
import os
import re
import sys
import urllib.parse
import urllib.request

TEXT_CAP = 300
PAGE_LIMIT = 200


# ---------------------------------------------------------------- 取数（只读）


def registration():
    path = os.path.join(
        os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state"), "opencode", "service.json")
    with open(path) as handle:
        return json.load(handle)


def get(service, path):
    request = urllib.request.Request(service["url"] + path, headers={
        "Accept": "application/json",
        "Authorization": "Basic " + base64.b64encode(("opencode:" + service["password"]).encode()).decode(),
    })
    with urllib.request.urlopen(request, timeout=30) as response:
        return json.loads(response.read())


def pull(service, session_id):
    """按先后拉全：第一页 order=asc，之后跟着 cursor.next 走到空页为止。"""
    messages, query = [], {"order": "asc", "limit": str(PAGE_LIMIT)}
    while True:
        page = get(service, "/api/session/%s/message?%s" % (session_id, urllib.parse.urlencode(query)))
        messages.extend(page["data"])
        nxt = (page.get("cursor") or {}).get("next")
        if not nxt or not page["data"]:
            return messages
        query = {"cursor": nxt, "limit": str(PAGE_LIMIT)}


def find(sessions, prefix):
    hits = [session for session in sessions if session["id"].startswith(prefix)]
    if len(hits) != 1:
        sys.exit(f"找不到（或多于一个）会话：{prefix} → {[hit['id'] for hit in hits]}")
    return hits[0]["id"]


# ---------------------------------------------------------------- 裁剪与脱敏


def omp_rules():
    """脱敏规则与 omp 的录制脚本共用一张表（那个文件名带连字符，不能直接 import）。"""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "record-omp-fixtures.py")
    spec = importlib.util.spec_from_file_location("record_omp_fixtures", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.REPLACEMENTS


CREDENTIAL = re.compile(
    r"(?i)\b(api[_-]?key|apikey|token|password|passwd|secret|authorization)(\s*[:=]\s*)['\"]?[A-Za-z0-9._\-/+=]{16,}")


def prune(message):
    """去掉词典不读的重字段。"""
    kind = message.get("type")
    for key in ("metadata", "snapshot", "native", "tokens", "cost"):
        message.pop(key, None)
    if kind == "assistant":
        for block in message.get("content") or []:
            block.pop("native", None)
            state = block.get("state")
            if isinstance(state, dict):
                state.pop("metadata", None)
    elif kind == "user":
        for key in ("files", "agents", "skills"):
            message.pop(key, None)
    elif kind == "compaction":
        for key in ("model",):
            message.pop(key, None)
    elif kind in ("system", "synthetic"):
        # 界面上只画描述与来源的那一行；正文（注进去的指令全文）不留
        metadata = message.get("metadata")
        message["text"] = ""
        if isinstance(metadata, dict):
            message["metadata"] = {key: metadata[key] for key in ("source", "state", "notice", "instruction") if key in metadata}
    error = message.get("error")
    if isinstance(error, dict):
        message["error"] = {key: error[key] for key in ("type", "message", "status") if key in error}
    return message


def clamp(value, rules):
    """字符串脱敏并截到上限；容器递归。"""
    if isinstance(value, str):
        text = CREDENTIAL.sub(lambda m: m.group(1) + m.group(2) + "<redacted>", value)
        for pattern, placeholder in rules:
            text = pattern.sub(placeholder, text)
        if len(text) > TEXT_CAP:
            return text[:TEXT_CAP] + f"…[+{len(text) - TEXT_CAP}]"
        return text
    if isinstance(value, list):
        return [clamp(item, rules) for item in value]
    if isinstance(value, dict):
        return {key: clamp(item, rules) for key, item in value.items()}
    return value


def write(out_dir, name, messages):
    with open(os.path.join(out_dir, name), "w", encoding="utf8") as handle:
        for message in messages:
            handle.write(json.dumps(message, ensure_ascii=False, separators=(",", ":")) + "\n")


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.normpath(
        os.path.join(here, "..", "Tests", "Fixtures", "opencode"))
    os.makedirs(out_dir, exist_ok=True)
    rules = omp_rules()

    def clean(messages):
        return [clamp(prune(dict(message)), rules) for message in messages]

    service = registration()
    sessions = get(service, "/api/session")
    sessions = sessions["data"] if isinstance(sessions, dict) else sessions
    by_prefix = {prefix: pull(service, find(sessions, prefix)) for prefix in (
        "ses_dac7188a", "ses_dbfde73a8", "ses_e5040a6cd", "ses_e507b9516", "ses_e5b52940a")}

    first = by_prefix["ses_dac7188a"]
    if not (first[0]["type"] == "user" and any(b["type"] == "tool" for m in first for b in m.get("content", []))
            and first[-1]["type"] == "idle"):
        sys.exit("first-turn 那条会话的形状变了，录制配方要跟着改")
    write(out_dir, "opencode-session-first-turn.jsonl", clean(first))

    run = by_prefix["ses_dbfde73a8"]
    tools = [b for m in run if m["type"] == "assistant" for b in m["content"] if b["type"] == "tool"]
    if not (any(t["state"]["status"] == "error" for t in tools) and any(m["type"] == "synthetic" for m in run)):
        sys.exit("tool-run 那条会话里没找到出错的工具与通知，录制配方要跟着改")
    write(out_dir, "opencode-session-tool-run.jsonl", clean(run))

    compacted = by_prefix["ses_e5040a6cd"]
    if sum(m["type"] == "compaction" for m in compacted) != 3 or len(compacted) < 201:
        sys.exit("compacted 那条会话的压缩次数或条数变了，录制配方要跟着改")
    write(out_dir, "opencode-session-compacted.jsonl", clean(compacted))

    # 打断：以被打断的那一步为中心取 13 条（前 6、后 6），它后面紧跟的 idle 标记应当是 interrupted
    long_run = by_prefix["ses_e507b9516"]
    aborted = [i for i, m in enumerate(long_run)
               if m["type"] == "assistant" and (m.get("error") or {}).get("type") == "aborted"
               and long_run[i + 1]["type"] == "idle" and long_run[i + 1]["outcome"] == "interrupted"]
    if len(aborted) != 1:
        sys.exit(f"interrupted 那条会话里被打断的步找不到或不唯一：{aborted}，录制配方要跟着改")
    at = aborted[0]
    write(out_dir, "opencode-session-interrupted.jsonl", clean(long_run[at - 6:at + 7]))

    # 出错收场：末尾一步额度用尽，idle 标记带着同一条出错原文
    failed = by_prefix["ses_e5b52940a"][-12:]
    if not (failed[-1]["type"] == "idle" and failed[-1]["outcome"] == "failed" and failed[-1].get("error")
            and failed[-2]["type"] == "assistant" and failed[-2].get("error")):
        sys.exit("failed 那条会话的末尾不是「出错的一步 + 带原文的 idle 标记」，录制配方要跟着改")
    write(out_dir, "opencode-session-failed.jsonl", clean(failed))

    for name in sorted(os.listdir(out_dir)):
        path = os.path.join(out_dir, name)
        with open(path, "rb") as handle:
            lines = sum(1 for _ in handle)
        print(f"{os.path.getsize(path):8d} B  {lines:4d} 行  {name}")


if __name__ == "__main__":
    main()
