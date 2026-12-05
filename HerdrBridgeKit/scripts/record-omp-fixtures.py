#!/usr/bin/env python3
"""从本机真实的 omp 会话文件录制测试夹具（agent-adapters 06：omp 历史）。

用法（在仓库任意位置）：
    python3 -I HerdrBridgeKit/scripts/record-omp-fixtures.py [会话根目录] [输出目录]

会话根目录缺省 `~/.omp/agent/sessions`，输出目录缺省 `HerdrBridgeKit/Tests/Fixtures/omp`。
omp 升级后重录一遍、跑 `OmpHistory*` 与 `RowDictionaryConsistency*` 测试就是样本回归。

每一行都先裁剪、再脱敏：
  · 裁剪：去掉词典不读的重字段（用量、上下文快照、工具结果的 details、入参的流式半成品、思考签名、
    扩展执行记录里的入参、标题模型的提示与答复、子会话的系统提示），每个字符串最长 300 字
    （更长的留头，结尾标 `…[+原长差]`）；
  · 脱敏：用户名 / 家目录 / 邮箱 / 姓名 / Tailscale 地址 / 设备序列号 / 凭据指纹换成占位值。

夹具怎么来的：
  omp-session-first-steps.jsonl   真实会话整份（omp 19.4.1）：/implement 调用、两次 API 401 出错、一句用户输入；
                                  树上有分支点——标题模型的用量记录挂在旁支上（带 activeLeafId）。
  omp-session-review.jsonl        真实的子代理评审会话整份：session_init、任务书是 agent 署名的 user 记录、
                                  read / grep / bash 的调用与结果、最后的正文。
  omp-session-compacted.jsonl     真实会话两段拼成：开头 60 条原样（/implement、ask、bash / read / eval、旁支用量记录），
                                  加上压缩记录及其后 33 条（用户输入 ×2、ask、compaction、压缩后的第一批调用）；
                                  后一段第一条的父指针改接在前一段末尾，其余原样。
  omp-session-branched.jsonl      由真实记录行拼装（改了编号与父指针；打断那一行照 omp 源码改了结束原因）：
                                  回退——同一句用户输入下两支，旧的那支带工具调用被放弃；末尾是一条旁支的用量记录，
                                  靠它带的 activeLeafId 才找得到叶子；被打断的一轮带着已说出的正文。
  omp-session-file-changes.jsonl  真实会话里连续的一段（第 452–481 条，原样）：六个 edit 调用（一个失败）与它们的结果，
                                  紧接着三个 edit、一个 write、一个 bash 的调用与结果——文件改动的工具卡。
  omp-session-cleared.jsonl       由真实记录行拼装：/clear 的重置边界之前有 /implement 与工具调用，之后才是新对话。
"""

import glob
import json
import os
import re
import sys

TEXT_CAP = 300
RUNTIME = {"version": "19.4.1"}
# 用户打断一轮：`AgentSession.abort({ reason: USER_INTERRUPT_LABEL })`——errorMessage 就是这句，
# errorId 带 UserInterrupt 标志（0x0400_0000 | Flag.Class 0x1000，pi-ai `src/error/flags.ts`）
USER_INTERRUPT = {"stopReason": "aborted", "errorMessage": "Interrupted by user", "errorId": 0x0400_1000}

# ---------------------------------------------------------------- 裁剪与脱敏


def prune(entry):
    """去掉词典不读的重字段。"""
    kind = entry.get("type")
    if kind == "message":
        message = entry["message"]
        for key in ("usage", "contextSnapshot", "credentialId", "responseId", "ttft"):
            message.pop(key, None)
        role = message.get("role")
        if role == "toolResult":
            message.pop("details", None)
        if role == "assistant":
            for block in message.get("content") or []:
                if block.get("type") == "toolCall":
                    block.pop("partialArgs", None)
                if block.get("type") == "thinking":
                    block.pop("thinkingSignature", None)
    elif kind == "custom" and isinstance(entry.get("data"), dict):
        if entry.get("customType") == "tool_execution_start":
            entry["data"].pop("args", None)
        if entry.get("customType") == "todo_hud_state":
            entry["data"].pop("fingerprint", None)
    elif kind == "model_usage":
        entry.pop("completion", None)
        entry.pop("judgment", None)
    elif kind == "session_init":
        entry.pop("systemPrompt", None)
    elif kind == "credential_pin" and isinstance(entry.get("hash"), str):
        entry["hash"] = "0" * len(entry["hash"])
    return entry


REPLACEMENTS = [
    (re.compile(r"gaozimeng0425@gmail\.com"), "demo@example.com"),
    (re.compile(r"zimeng\.gao@elevatesphere\.com"), "demo@company.example"),
    (re.compile(r"zhenhua\.zhao@elevatesphere\.com"), "colleague@company.example"),
    (re.compile(r"[Gg]ao[Zz]imeng\w*"), "DemoUser"),
    (re.compile(r"/Users/aa00930"), "/Users/demo"),
    (re.compile(r"aa00930"), "demo"),
    (re.compile(r"\b100\.119\.43\.15\b"), "100.0.0.10"),
    (re.compile(r"\b100\.64\.0\.1\b"), "100.0.0.1"),
    (re.compile(r"\b0782B800499C3540\b"), "PADSERIAL0"),
    (re.compile(r"\b1bef2518\b"), "PHONESERIAL"),
]


def clamp(value):
    """字符串脱敏并截到上限；容器递归。"""
    if isinstance(value, str):
        text = value
        for pattern, placeholder in REPLACEMENTS:
            text = pattern.sub(placeholder, text)
        if len(text) > TEXT_CAP:
            return text[:TEXT_CAP] + f"…[+{len(text) - TEXT_CAP}]"
        return text
    if isinstance(value, list):
        return [clamp(item) for item in value]
    if isinstance(value, dict):
        return {key: clamp(item) for key, item in value.items()}
    return value


def clean(entry):
    return clamp(prune(entry))


def encode(entry):
    return json.dumps(entry, ensure_ascii=False, separators=(",", ":"))


def write(out_dir, name, entries):
    with open(os.path.join(out_dir, name), "w", encoding="utf8") as handle:
        handle.write("\n".join(encode(entry) for entry in entries) + "\n")


def read(path):
    with open(path, "rb") as handle:
        return [json.loads(line) for line in handle if line.strip()]


def find(sessions, pattern):
    hits = glob.glob(os.path.join(sessions, pattern))
    if len(hits) != 1:
        sys.exit(f"找不到（或多于一个）会话文件：{pattern} → {hits}")
    return hits[0]


def by_prefix(entries, prefix):
    hits = [entry for entry in entries if str(entry.get("id", "")).startswith(prefix)]
    if len(hits) != 1:
        sys.exit(f"找不到（或多于一条）编号以 {prefix} 开头的记录 → {[hit.get('id') for hit in hits]}")
    return hits[0]


# ---------------------------------------------------------------- 拼装


class Assembly:
    """按顺序取真实记录行，重新编编号与父指针，拼成一份新会话（头两行照抄来源会话的标题槽与会话头）。"""

    def __init__(self, header_source):
        self.lines = [encode(clean(entry)) for entry in header_source[:2]]
        self.leaf = None
        self.serial = 0

    def add(self, entry, under=None, message_edits=None, **edits):
        """接在 `under` 下（缺省接在上一条后面）。`message_edits` 改那条消息本身，`edits` 改记录的顶层字段。"""
        self.serial += 1
        entry = clean(dict(entry))
        entry.update(edits)
        if message_edits:
            entry["message"] = dict(entry["message"], **message_edits)
        entry["id"] = f"{self.serial:08x}"
        entry["parentId"] = self.leaf if under is None else under
        self.leaf = entry["id"]
        self.lines.append(encode(entry))
        return entry["id"]

    def write(self, out_dir, name):
        with open(os.path.join(out_dir, name), "w", encoding="utf8") as handle:
            handle.write("\n".join(self.lines) + "\n")


def main():
    sessions = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/.omp/agent/sessions")
    here = os.path.dirname(os.path.abspath(__file__))
    out_dir = sys.argv[2] if len(sys.argv) > 2 else os.path.normpath(
        os.path.join(here, "..", "Tests", "Fixtures", "omp"))
    os.makedirs(out_dir, exist_ok=True)

    small = read(find(sessions, "*/2026-12-03T04-39-52-692Z_*.jsonl"))
    long_session = read(find(sessions, "*/2026-12-03T13-35-00-256Z_*.jsonl"))
    review = read(find(sessions, "*/2026-12-03T13-35-00-256Z_*/SpecReview.jsonl"))

    write(out_dir, "omp-session-first-steps.jsonl", [clean(entry) for entry in small])
    write(out_dir, "omp-session-review.jsonl", [clean(entry) for entry in review])

    # 两段拼成：开头 60 条原样 + 压缩记录及其后 33 条，后一段第一条接在前一段末尾
    head, tail = long_session[:60], long_session[1015:1048]
    if tail[16].get("type") != "compaction" or tail[16].get("parentId") != tail[15].get("id"):
        sys.exit("压缩记录不在预期的位置上，录制配方要跟着改")
    spliced = [clean(entry) for entry in head + tail]
    spliced[len(head)]["parentId"] = spliced[len(head) - 1]["id"]
    write(out_dir, "omp-session-compacted.jsonl", spliced)

    # 文件改动：真实会话里连续的一段，原样（窗口开头那条的父节点不在文件里，omp 的读法从它起算）
    window = long_session[452:482]
    if not any(e.get("message", {}).get("toolName") == "edit" and e["message"].get("isError") for e in window):
        sys.exit("文件改动那一段里没找到失败的 edit，录制配方要跟着改")
    write(out_dir, "omp-session-file-changes.jsonl", [clean(entry) for entry in window])

    # 拼装用的真实记录行（按编号前缀找）
    skill = by_prefix(small, "ad501785")  # /implement 调用
    calls = by_prefix(long_session, "7b7f5183")  # read + bash 调用
    read_result = by_prefix(long_session, "af55f6ee")
    bash_result = by_prefix(long_session, "594a34be")
    usage_marker = by_prefix(long_session, "9de100a7")  # 旁支的用量记录（带 activeLeafId）
    asked = by_prefix(long_session, "cd80a74c")  # 「本次都做了什么?」
    asked_reply = by_prefix(long_session, "52ec6819")
    abandoned = by_prefix(long_session, "a7735420")  # 「没用的都删除」
    abandoned_call = by_prefix(long_session, "e6c8a858")
    abandoned_result = by_prefix(long_session, "64096029")
    reasked = by_prefix(long_session, "2730b5a3")  # 「下一步做什么?」
    final_reply = by_prefix(long_session, "56a42ad8")
    confirmed = by_prefix(long_session, "1dd41e21")  # 「验证了, 没问题」

    # 回退：同一句用户输入下两支，旧的那支被放弃；末尾是旁支的用量记录，叶子靠它带的 activeLeafId
    branched = Assembly(small)
    model = branched.add(small[2])
    level = branched.add(small[3], under=model)
    branched.add(skill, under=level)
    branched.add(calls)
    branched.add(read_result)
    branched.add(bash_result)
    question = branched.add(asked)
    interrupted = branched.add(asked_reply, message_edits=USER_INTERRUPT)
    old = branched.add(abandoned, under=question)
    old_call = branched.add(abandoned_call, under=old)
    branched.add(abandoned_result, under=old_call)
    again = branched.add(reasked, under=interrupted)
    leaf = branched.add(final_reply, under=again)
    branched.add(usage_marker, under=old_call, activeLeafId=leaf)
    branched.write(out_dir, "omp-session-branched.jsonl")

    # /clear：重置边界之前的对话不再显示
    cleared = Assembly(small)
    model = cleared.add(small[2])
    skill_id = cleared.add(skill, under=model)
    call_id = cleared.add(calls, under=skill_id)
    read_id = cleared.add(read_result, under=call_id)
    bash_id = cleared.add(bash_result, under=read_id)
    boundary = cleared.add({"type": "reset_boundary", "timestamp": "2026-12-04T08:00:00.000Z", "runtime": RUNTIME},
                           under=bash_id)
    cleared.add(confirmed, under=boundary)
    cleared.add(final_reply)
    cleared.write(out_dir, "omp-session-cleared.jsonl")

    for name in sorted(os.listdir(out_dir)):
        with open(os.path.join(out_dir, name), "rb") as handle:
            lines = sum(1 for _ in handle)
        print(f"{os.path.getsize(os.path.join(out_dir, name)):8d} B  {lines:4d} 行  {name}")


if __name__ == "__main__":
    main()
