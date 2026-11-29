#!/usr/bin/env python3
"""把实验台（spike.py）的一条时间线汇总成证据。

    python3 analyze.py <run 目录> [--out 报告.md]

有哪一段的数据就出哪一段：前提 1、2 与片段频率看会话文件行与上报；前提 3 看反查记录；
前提 4 看接收端重启前后的上报。所有毫秒数都是 Mods 自己记的 t（接收端到达时刻 t_rx 另注）。
"""
from __future__ import annotations

import argparse
import collections
import datetime
import json
import os
import statistics
import sys


def load(run_dir: str):
    with open(os.path.join(run_dir, "timeline.jsonl"), encoding="utf8") as f:
        recs = [json.loads(line) for line in f if line.strip()]
    raw_path = os.path.join(run_dir, "transcript-raw.jsonl")
    raw = []
    if os.path.exists(raw_path):
        with open(raw_path, encoding="utf8") as f:
            for line in f:
                if line.strip():
                    item = json.loads(line)
                    try:
                        item["row"] = json.loads(item["raw"])
                    except ValueError:
                        item["row"] = {}
                    raw.append(item)
    return recs, raw


def mod(recs, ev=None, phase=None, main_only=False):
    out = []
    for r in recs:
        if r["src"] != "mod" or (ev and r.get("ev") != ev) or (phase and r.get("phase") != phase):
            continue
        if main_only and r.get("agentId"):
            continue
        out.append(r)
    return out


def drv(recs, msg):
    return [r for r in recs if r["src"] == "drv" and r.get("msg") == msg]


def turns(recs):
    """每轮：label、起止时刻（turn.sent → turn.done）。"""
    out = []
    for sent in drv(recs, "turn.sent"):
        done = next((d for d in drv(recs, "turn.done") if d.get("label") == sent["label"] and d["t_rx"] >= sent["t_rx"]), None)
        out.append({"label": sent["label"], "sid": sent.get("sid"), "session": sent.get("session"), "start": sent["t_rx"],
                    "end": done["t_rx"] if done else sent["t_rx"] + 60000, "interrupts": [i["t_rx"] for i in drv(recs, "interrupt")
                                                                                          if sent["t_rx"] <= i["t_rx"] <= (done["t_rx"] if done else sent["t_rx"] + 60000)]})
    return out


def stat(values):
    if not values:
        return "—"
    ordered = sorted(values)
    p90 = ordered[min(len(ordered) - 1, round(0.9 * (len(ordered) - 1)))]
    return f"最小 {ordered[0]} / 中位 {statistics.median(ordered):.0f} / p90 {p90} / 最大 {ordered[-1]}"


def iso_ms(text):
    try:
        return int(datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp() * 1000)
    except (ValueError, AttributeError):
        return None


# ---------------------------------------------------------------- 前提 1


def blocks(content):
    """事件里的 content（块数组）或文件里的 content（字符串）→ 可比较的元组列表。"""
    if isinstance(content, str):
        return [("text", content)]
    out = []
    for b in content or []:
        if not isinstance(b, dict):
            continue
        kind = b.get("type")
        if kind == "text":
            out.append(("text", b.get("text")))
        elif kind == "thinking":
            out.append(("thinking", b.get("thinking")))
        elif kind == "tool_use":
            out.append(("tool_use", b.get("id"), b.get("name"), json.dumps(b.get("input"), sort_keys=True, ensure_ascii=False)))
        elif kind == "tool_result":
            body = b.get("content")
            out.append(("tool_result", b.get("tool_use_id"), body if isinstance(body, str) else json.dumps(body, ensure_ascii=False), b.get("is_error")))
    return out


def file_shape(row):
    """文件行的可比较形态；认不出的给个标签。"""
    message = row.get("message")
    if isinstance(message, dict) and "content" in message:
        return ("message", blocks(message["content"]))
    attachment = row.get("attachment")
    if isinstance(attachment, dict):
        if attachment.get("type") == "queued_command":
            return ("attachment", [("text", attachment.get("prompt"))])
        return (f"attachment:{attachment.get('type')}", [])
    if "content" in row:
        return ("content", blocks(row["content"]))
    return ("", [])


def premise1(recs, raw):
    out = ["## 前提 1：`session.append.uuid` 与会话文件里的 `uuid` 是不是同一个", ""]
    file_rows = collections.OrderedDict()
    for item in raw:
        uuid = item["row"].get("uuid")
        if uuid:
            file_rows[uuid] = item
    appends = mod(recs, "session.append", "pre")
    with_uuid = [r for r in appends if isinstance((r.get("e") or {}).get("uuid"), str)]
    out.append(f"这一轮实验里 `session.append` 共报来 **{len(appends)}** 条（带 uuid 的 {len(with_uuid)} 条）；"
               f"会话文件里带 uuid 的行 **{len(file_rows)}** 行。")
    matched, same, filed_differently, differs = [], [], [], []
    not_in_file = collections.Counter()
    for r in with_uuid:
        uuid = r["e"]["uuid"]
        message = r["e"]["message"]
        item = file_rows.get(uuid)
        if not item:
            not_in_file[(message.get("type"), r["e"].get("door"))] += 1
            continue
        matched.append((r, item))
        kind, shape = file_shape(item["row"])
        event_text = "".join(b[1] for b in blocks(message.get("content")) if b[0] == "text")
        if kind == "message" and shape == blocks(message.get("content")):
            same.append(r)
        elif message.get("type") == "system" and item["row"].get("subtype") == message.get("name"):
            same.append(r)
        elif kind == "attachment" and shape and shape[0][0] == "text" and shape[0][1] in event_text:
            filed_differently.append((r, item, "attachment:queued_command（文件里是提示原文，事件里多包了一层 system-reminder）"))
        elif kind.startswith("attachment:") and message.get("type") in ("user", "assistant"):
            filed_differently.append((r, item, kind))
        else:
            differs.append((r, item, kind))
    out.append("")
    verdict = "没有一条 uuid 相同而内容对不上" if not differs else f"**有 {len(differs)} 条 uuid 相同但内容对不上**"
    out.append(f"- **按 uuid 在文件里找到的：{len(matched)}/{len(with_uuid)}**，{verdict}。"
               f"其中 {len(same)} 条文字逐块相同；{len(filed_differently)} 条 uuid 相同、只是文件换了种记法（见下）。")
    if filed_differently:
        kinds = collections.Counter(k for _, _, k in filed_differently)
        out.append("- uuid 相同、只是两边记法不同的：")
        for name, n in kinds.items():
            out.append(f"  - {n} 条 {name}")
    for r, item, kind in differs:
        out.append(f"  - 对不上：{r['e']['uuid'][:8]} 事件 {json.dumps(r['e']['message'], ensure_ascii=False)[:160]} / 文件 {kind}")
    out.append("")
    out.append("报了、但文件里没有这个 uuid 的（不是聊天内容）：")
    for (typ, door), n in not_in_file.most_common():
        note = {"queue": "引擎自己的通知（如「某个 mod 的 session.append 被越过」），文件里另有不带 uuid 的 queue-operation 行记同一句话",
                "command": "斜杠命令的回显（/exit），不进文件"}.get(door, "")
        out.append(f"- {n} 条 `message.type={typ}`、`door={door}`{'：' + note if note else ''}")
    out.append("")
    out.append("文件里带 uuid、却没有任何 `session.append` 的行：")
    unreported = collections.Counter()
    for uuid, item in file_rows.items():
        if not any(r["e"]["uuid"] == uuid for r in with_uuid):
            row = item["row"]
            attachment = row.get("attachment") or {}
            unreported[(row.get("type"), row.get("subtype") or attachment.get("type"))] += 1
    for (typ, name), n in unreported.most_common():
        out.append(f"- {n} 行 `{typ}` / `{name}`")
    chat_rows = [u for u, i in file_rows.items() if i["row"].get("type") in ("user", "assistant")]
    chat_unreported = [u for u in chat_rows if not any(r["e"]["uuid"] == u for r in with_uuid)]
    out.append("")
    out.append(f"文件里的 user / assistant 行共 {len(chat_rows)} 行，其中没被报上来的 **{len(chat_unreported)}** 行"
               + ("（全部都报了）。" if not chat_unreported else f"：{[u[:8] for u in chat_unreported]}"))
    out.append("")
    out.append("并排样本（同一个 uuid 两边的样子，各取第一条）：")
    out.append("")
    out.append("| 记录 | 事件里的 uuid | 文件里的 uuid | 事件里 | 文件里 |")
    out.append("|---|---|---|---|---|")
    wanted = [("用户输入", lambda r, m: m.get("type") == "user" and r["e"].get("door") == "prompt"),
              ("助手·思考", lambda r, m: m.get("type") == "assistant" and blocks(m.get("content"))[:1] and blocks(m.get("content"))[0][0] == "thinking"),
              ("助手·正文", lambda r, m: m.get("type") == "assistant" and blocks(m.get("content"))[:1] and blocks(m.get("content"))[0][0] == "text"),
              ("助手·工具调用", lambda r, m: m.get("type") == "assistant" and blocks(m.get("content"))[:1] and blocks(m.get("content"))[0][0] == "tool_use"),
              ("工具结果", lambda r, m: m.get("type") == "user" and r["e"].get("door") == "tool-result"),
              ("系统提示", lambda r, m: m.get("type") == "system")]
    for title, pick in wanted:
        for r, item in matched:
            m = r["e"]["message"]
            if pick(r, m):
                kind, shape = file_shape(item["row"])
                left = json.dumps(m.get("content"), ensure_ascii=False)
                right = json.dumps(shape, ensure_ascii=False)
                cut = lambda s: s if len(s) <= 90 else s[:90] + "…"
                out.append(f"| {title} | `{r['e']['uuid']}` | `{item['row']['uuid']}` | `{m.get('type')}` {cut(left)} | `{item['row'].get('type')}` {cut(right)} |")
                break
    out.append("")
    groups = collections.OrderedDict()
    for item in raw:
        row = item["row"]
        if row.get("type") == "assistant":
            groups.setdefault((row.get("message") or {}).get("id"), []).append((row["uuid"], [b.get("type") for b in (row.get("message") or {}).get("content") or []]))
    multi = [(mid, rows) for mid, rows in groups.items() if len(rows) > 1]
    out.append("同一条助手消息跨多行时（文件里的 `message.id` 相同、每行各有自己的 uuid）：")
    for mid, rows in multi:
        out.append(f"- `{mid}` → " + "、".join(f"`{u[:8]}`({'+'.join(t)})" for u, t in rows))
    # 多行的消息：文件里的行序，和这些行的 session.append 到达序，一不一样
    first_report = {}
    for r in with_uuid:
        first_report.setdefault(r["e"]["uuid"], r["t"])
    # 每组里：每一行都报过没有；报过的行里，上报到达的先后 == 文件行序。两种情况分开说
    complete = [(mid, rows) for mid, rows in multi if all(u in first_report for u, _ in rows)]
    in_order = [(mid, rows) for mid, rows in complete
                if [first_report[u] for u, _ in rows] == sorted(first_report[u] for u, _ in rows)]
    out.append("")
    if not multi:
        out.append("这次运行里没有跨多行的消息，「消息编号 = 第一行记录的 uuid」在事件流里无从核对。")
    else:
        holds = len(in_order) == len(complete)
        out.append("「消息编号 = 这条消息第一行记录的 uuid」在事件流里，报上来的行里" + ("**成立**" if holds else "**不成立**")
                   + f"（{len(multi)} 组跨多行的消息：{len(multi) - len(complete)} 组有行没报上来，"
                   f"{len(complete) - len(in_order)} 组到达顺序和文件行序不一致"
                   + ("；成立的意思是第一行那条 `session.append` 先到，它的 uuid 就是它" if holds else "") + "）")
    return out


# ---------------------------------------------------------------- 前提 2


def block_kind(message):
    first = blocks(message.get("content"))[:1]
    return first[0][0] if first else None


def premise2(recs, raw):
    out = ["## 前提 2：`session.append` 相对 `turn.step` 的触发时机", ""]
    file_seen = {}
    file_rows = {}
    for item in raw:
        uuid = item["row"].get("uuid")
        if uuid:
            file_seen[uuid] = item["t_rx"]
            file_rows[uuid] = item["row"]
    chunks = [r for r in mod(recs, "turn.step", "chunk", main_only=True)]
    steps = mod(recs, "turn.step", "done", main_only=True)
    appends = [r for r in mod(recs, "session.append", "pre", main_only=True) if (r.get("e") or {}).get("message", {}).get("type") == "assistant"]
    kept = mod(recs, "session.append", "kept", main_only=True)
    completes = mod(recs, "turn.complete", "pre", main_only=True)
    out.append("每个内容块：最后一个流式片段 → `session.append`（存之前）→ `next(e)` 落定（已存）→ 这一请求结束 → 文件里看到这一行 → 整轮结束。单位毫秒，相对 `session.append`。")
    out.append("")
    out.append("| 块 | 最后片段 | append | 落定 | 请求结束 | 文件出现 | 整轮结束 | 行自己的 timestamp |")
    out.append("|---|---|---|---|---|---|---|---|")
    gaps_last, gaps_file, gaps_turn, early = [], [], [], 0
    unknown = 0
    for r in appends:
        t = r["t"]
        kind = block_kind(r["e"]["message"])
        if kind not in ("thinking", "text", "tool_use"):
            unknown += 1  # 空的 content 或别的块：算不出「最后一个片段」
            continue
        match = {"thinking": ("thinking",), "text": ("text",), "tool_use": ("input", "tool")}[kind]
        before = [c for c in chunks if c["t"] <= t and (c.get("e") or {}).get("kind") in match
                  and not any(s["t"] for s in steps if c["t"] < s["t"] <= t)]
        last = before[-1]["t"] if before else None
        done = next((s["t"] for s in steps if s["t"] >= t), None)
        if done is not None and done - t > 200:
            early += 1  # 这一块报上来之后，所属的模型请求还接着跑了 200 毫秒以上
        complete = next((c["t"] for c in completes if c["t"] >= t), None)
        uuid = r["e"].get("uuid")
        seen = file_seen.get(uuid)
        row_ts = iso_ms(file_rows[uuid].get("timestamp")) if uuid in file_rows else None
        fmt = lambda v: "—" if v is None else f"{v - t:+d}"
        if last is not None:
            gaps_last.append(t - last)
        if seen is not None:
            gaps_file.append(seen - r["t_rx"])
        if complete is not None:
            gaps_turn.append(complete - t)
        kept_at = next((k["t"] for k in kept if k["t"] >= t and (k.get("e") or {}).get("uuid") == uuid), None)
        out.append(f"| {kind} | {fmt(last)} | 0 | {fmt(kept_at)} | {fmt(done)} | {fmt(seen)}（按接收时刻）| {fmt(complete)} | {fmt(row_ts)} |")
    out.append("")
    out.append(f"- 最后一个片段到 `session.append`：{stat(gaps_last)} 毫秒")
    out.append(f"- `session.append` 到文件里出现这一行（接收端 20ms 一看）：{stat(gaps_file)} 毫秒")
    out.append(f"- `session.append` 到整轮 `turn.complete`：{stat(gaps_turn)} 毫秒")
    out.append("- 「写完一块就报」的判据：一块报上来之后它所属的模型请求还接着跑了 200 毫秒以上的，"
               + (f"**有 {early} 块——每个块一写完就报，不是等请求结束、也不是等一轮结束**" if early else
                  "一块都没有——这次运行里分不出「写完一块就报」还是「请求结束才一并报」"))
    if unknown:
        out.append(f"- 另有 {unknown} 条助手行认不出是哪种块（空的 content 等），没进上表")
    checks = drv(recs, "file-check")
    if checks:
        yes = len([c for c in checks if c.get("in_file")])
        tail = "——文件是真晚写，不是监视慢" if yes < len(checks) else "——落定时文件里都有，这次没看到晚写"
        out.append(f"- `next(e)` 落定的那一刻直接去读会话文件：{len(checks)} 次里只有 {yes} 次文件里已经有了这一行" + tail)
    out.append("")
    aborted = [c for c in completes if (c.get("e") or {}).get("isAborted")]
    if not aborted:
        out.append("（这次运行里没有被打断的回合。）")
        return out
    out.append("被打断的回合：")
    for c in aborted:
        turn_start = c["t"] - (c["e"].get("durationMs") or 60000)
        # 取这一轮里最近的那一次 session.stop；更早几轮的不算
        stops = [s["t"] for s in mod(recs, "session.stop") if turn_start <= s["t"] <= c["t"] and s.get("sid") == c.get("sid")]
        t_stop = max(stops) if stops else None
        before = [x for x in chunks if t_stop is not None and x["t"] <= t_stop and x["t"] >= turn_start]
        text = "".join((x.get("e") or {}).get("text") or "" for x in before if (x.get("e") or {}).get("kind") == "text")
        after_stop = [x for x in mod(recs, main_only=True) if t_stop is not None and x["t"] > t_stop and x["t"] <= c["t"]
                      and (x.get("ev") == "turn.step" or (x.get("ev") == "session.append" and x.get("phase") == "pre"))]
        out.append(f"- `session.stop` 到 `turn.complete`：{c['t'] - t_stop if t_stop is not None else '—'} 毫秒；`turn.complete`：isAborted={c['e'].get('isAborted')}、reason=`{c['e'].get('reason')}`、answer 长 {len(c['e'].get('answer') or '')} 字")
        out.append(f"- 打断前流出来的正文片段共 {len([x for x in before if (x.get('e') or {}).get('kind') == 'text'])} 段、{len(text)} 字")
        kinds = collections.Counter((x.get("ev"), (x.get("e") or {}).get("kind") or block_kind((x.get("e") or {}).get("message") or {}) or x.get("phase")) for x in after_stop)
        out.append(f"- 打断之后到这一轮结束之间还有的事件：{dict(kinds) or '无'}")
        rows_after = []
        if t_stop is not None:
            t_iso = datetime.datetime.fromtimestamp(t_stop / 1000, datetime.timezone.utc)
            for item in raw:
                ts = iso_ms(item["row"].get("timestamp") or "")
                if ts and t_stop - 50 <= ts <= c["t"] + 50 and item["row"].get("type") in ("user", "assistant", "system"):
                    rows_after.append((item["row"].get("type"), block_kind({"content": (item["row"].get("message") or {}).get("content")}) , item["row"].get("subtype"), len(json.dumps((item["row"].get("message") or {}).get("content"), ensure_ascii=False))))
        out.append(f"- 这段时间里文件里新增的 user/assistant/system 行：{rows_after or '无'}")
        for x in after_stop:
            if x.get("ev") == "session.append" and (x.get("e") or {}).get("message", {}).get("type") == "assistant":
                streamed = text
                kept_text = "".join(b[1] for b in blocks(x["e"]["message"].get("content")) if b[0] == "text")
                out.append(f"- 打断后仍落盘的助手正文 {len(kept_text)} 字，{'等于' if kept_text == streamed else '不等于'}打断前流出来的 {len(streamed)} 字")
    if not any("打断后仍落盘" in line for line in out):
        out.append("- 打断后没有助手正文行报上来（半截没落盘）")
    return out


# ---------------------------------------------------------------- 片段频率


def frequency(recs):
    out = ["## `turn.step` 片段的频率与数量级", ""]
    table = []
    for t in turns(recs):
        window = [r for r in mod(recs, main_only=True) if t["start"] - 50 <= r["t_rx"] <= t["end"] + 50 and r.get("sid") == t["sid"]]
        done_steps = [r for r in window if r.get("ev") == "turn.step" and r.get("phase") == "done"]
        for begin_rec in [r for r in window if r.get("ev") == "turn.step" and r.get("phase") == "begin"]:
            if any(step["t"] >= begin_rec["t"] for step in done_steps):
                continue  # 正常结束的请求下面按 done 统计
            stop_t = next((x["t"] for x in window if x.get("ev") == "session.stop" and x["t"] >= begin_rec["t"]), t["end"])
            done_steps.append({"t": stop_t, "e": {"index": begin_rec["e"].get("index")}, "aborted": True})
        for step in done_steps:
            begin = max((b["t"] for b in window if b.get("ev") == "turn.step" and b.get("phase") == "begin" and b["t"] <= step["t"]), default=None)
            parts = [c for c in window if c.get("ev") == "turn.step" and c.get("phase") == "chunk" and begin is not None and begin <= c["t"] <= step["t"]]
            table.append((t["label"], (step.get("e") or {}).get("index"), begin, step["t"], parts, bool(step.get("aborted"))))
    if not table:
        return out + ["（这次运行里没有 turn.step。）"]
    out.append("| 轮 | 请求# | 片段总数 | 正文段数 / 字数 | 思考段数 / 字数 | 入参段数 / 字数 | 请求用时 | 正文段间隔 | 同一毫秒内的并发段 |")
    out.append("|---|---|---|---|---|---|---|---|---|")
    all_gaps, all_sizes, rates = [], [], []
    at = lambda r: r.get("arrived") or r["t"]  # 排队发出去的上报，t 是发出的时刻；片段到达用 arrived
    for label, index, begin, end, parts, aborted in table:
        by = collections.defaultdict(list)
        for c in parts:
            e = c.get("e") or {}
            by[e.get("kind")].append((at(c), len(e.get("text") or e.get("json") or "")))
        text_t = [x[0] for x in by.get("text", [])]
        gaps = [b - a for a, b in zip(text_t, text_t[1:])]
        same_ms = sum(n - 1 for n in collections.Counter(at(c) for c in parts).values() if n > 1)
        slow = label.startswith(("S1-", "S2-"))  # 接收端被故意拖慢的两轮，不算进正常频率
        if not slow:
            all_gaps += gaps
            all_sizes += [x[1] for x in by.get("text", [])]
            if gaps:
                rates.append(f"{label} {len(text_t) / ((end - begin) / 1000):.0f} 段/秒")
        count = lambda kind: f"{len(by.get(kind, []))} / {sum(x[1] for x in by.get(kind, []))}"
        label_cell = label + ("（被打断，没有请求结束事件）" if aborted else "")
        out.append(f"| {label_cell} | {index} | {len(parts)}（其中 engine {len(by.get('engine', []))}、stop {len(by.get('stop', []))}）| {count('text')} | {count('thinking')} | {count('input')} | {end - begin if begin else '—'} | {stat(gaps) if gaps else '—'} | {same_ms} |")
    out.append("")
    if all_gaps:
        out.append(f"- 正文片段间隔（全部轮次合并）：{stat(all_gaps)} 毫秒")
        out.append(f"- 正文片段大小：{stat(all_sizes)} 字符")
        text_seconds = sum(max(0, end - begin) for label, _, begin, end, parts, _a in table
                           if not label.startswith(("S1-", "S2-")) and any((c.get('e') or {}).get('kind') == 'text' for c in parts)) / 1000
        out.append(f"- 正文合计 {len(all_sizes)} 段，流式用时合计 {text_seconds:.1f} 秒 → 平均每秒 {len(all_sizes) / text_seconds if text_seconds else 0:.0f} 段；各轮：" + "、".join(rates))
    thinking_chars = [len((c.get("e") or {}).get("text") or "") for c in mod(recs, "turn.step", "chunk") if (c.get("e") or {}).get("kind") == "thinking"]
    if thinking_chars:
        out.append(f"- 思考片段 {len(thinking_chars)} 段，字符数：{stat(thinking_chars)}"
                   + ("（这个模型/设置下思考正文是空的，只有签名）" if max(thinking_chars) == 0 else ""))
    reports = len([r for r in recs if r["src"] == "mod" and r.get("ev") not in ("hello", "spike.failures")])
    longest = max(turns(recs), key=lambda t: t["end"] - t["start"], default=None)
    if longest:
        n = len([r for r in recs if r["src"] == "mod" and longest["start"] <= r["t_rx"] <= longest["end"]])
        out.append(f"- 最长的一轮「{longest['label']}」用时 {(longest['end'] - longest['start']) / 1000:.1f} 秒，期间共上报 {n} 条")
    return out


# ---------------------------------------------------------------- 前提 3


def premise3(recs, raw):
    out = ["## 前提 3：会话号 → 进程 → 终端的反查", ""]
    lookups = drv(recs, "lookup")
    if not lookups:
        return out + ["（这次运行里没有反查记录。）"]
    for r in lookups:
        out.append(f"**{r['label']}**")
        for sid, res in r["result"].items():
            if not res["pids_python"] and not res["pids_swift"]:
                out.append(f"- `{sid[:8]}` → 反查为空（没有进程文件）")
                continue
            terms = "、".join(f"{t['address']}（前台进程 {t['fg_pid']}，{t['status']}）" for t in res["terminals"]) or "**无**"
            same = "一致" if res["pids_python"] == res["pids_swift"] else "**不一致**"
            out.append(f"- `{sid[:8]}` → 进程 {res['pids_python']}（产品函数 `pids(forSession:)`：{res['pids_swift']}，{same}）"
                       f"→ 终端 {terms}；Mods 自己报的终端：{res['mods_reported_terminals'] or '无'}")
        out.append("")
    out.append("会话切换（`/clear`、`/resume`）那一刻，三件事各隔多久：")
    for r in mod(recs, "session.end"):
        reason = r["e"].get("reason")
        if reason not in ("clear", "resume"):
            continue
        old = r["e"].get("sessionId")
        target = r["e"].get("resume", {}).get("id")
        term_for = lambda x: x.get("term") if isinstance(x.get("term"), str) else x.get("hcTerminal")
        term = term_for(r)
        starts = len([h for h in mod(recs, "hello") if h.get("reason") == "start" and term_for(h) == term
                      and r["t_rx"] <= h["t_rx"] <= r["t_rx"] + 10000])
        change = next((x for x in recs if x["src"] == "pidfile" and x["event"] == "change" and r["t"] - 100 <= x["t_rx"] <= r["t"] + 20000
                       and x.get("prev_sid") == old and x.get("sid") != old), None)
        hello = next((h for h in mod(recs, "hello") if h["t_rx"] > r["t_rx"] and term_for(h) == term_for(r)), None)
        out.append(f"- `/{'clear' if reason == 'clear' else 'resume'}`（终端 {term}）：`session.end` reason=`{reason}`、sessionId=`{old[:8]}`、resume.id=`{str(target)[:8]}`"
                   + (f"；进程文件 {change['t_rx'] - r['t_rx']:+d} 毫秒改成 `{change['sid'][:8]}`" if change else "；没看到进程文件改写")
                   + (f"；Mods 下一次心跳 {hello['t_rx'] - r['t_rx']:+d} 毫秒，报的会话号 `{hello['sid'][:8]}`" if hello else "")
                   + f"；之后 10 秒内新的 session.start（Mods 的 hello/start）{starts} 次"
                   + ("——`sessionId` 和 `resume.id` 是同一个号，都是**被离开**的那个会话（回来用的）；目标会话号不在事件里，要看下一条上报"
                      if target == old else "；`resume.id` 和 `sessionId` 不同"))
    sampler_errors = drv(recs, "sampler-error")
    if sampler_errors:  # 采样线程出过错，下面的进程文件记录可能不全
        out.append(f"**注意**：进程文件采样线程出过错 {len(sampler_errors)} 次（{[e.get('error') for e in sampler_errors][:3]}），下面的记录可能不全。")
    out.append("")
    pid_events = [x for x in recs if x["src"] == "pidfile" and (x["event"] != "change" or x.get("sid") != x.get("prev_sid"))]
    out.append(f"进程文件（`~/.claude/sessions/<pid>.json`）出现 / 会话号变了 / 消失，共 {len(pid_events)} 次：")
    for x in pid_events:
        sid = str(x.get("sid"))
        if x["event"] == "appear":
            out.append(f"- 出现 pid={x['pid']} 会话号 `{sid[:8]}`")
        elif x["event"] == "vanish":
            out.append(f"- 消失 pid={x['pid']}（会话号 `{sid[:8]}`）")
        else:
            size = f"文件 {len(x['raw'])} 字节，" if "raw" in x else ""
            out.append(f"- 改写 pid={x['pid']} 会话号 `{str(x.get('prev_sid'))[:8]}` → `{sid[:8]}`（{size}上次 {x.get('prev_len')} 字节）")
    out.append("")
    agents = [r for r in recs if r["src"] == "mod" and r.get("agentId")]
    if agents:
        out.append("带 `agentId` 的上报（子代理）：")
        for agent_id, group in collections.OrderedDict((a, [x for x in agents if x["agentId"] == a]) for a in dict.fromkeys(x["agentId"] for x in agents)).items():
            counts = collections.Counter((x.get("ev"), x.get("phase"), (x.get("e") or {}).get("kind") or (x.get("e") or {}).get("message", {}).get("type")) for x in group)
            sids = sorted({str(x.get("sid"))[:8] for x in group})
            terms = sorted({str(x.get("term")) for x in group})
            out.append(f"- `{agent_id}`：{len(group)} 条（`$.session.id()` = {sids}，终端 = {terms}）——"
                       + "、".join(f"{n} 条 {k[0]}{'/' + k[1] if k[1] else ''}{'·' + k[2] if k[2] else ''}" for k, n in counts.most_common()))
        for s in mod(recs, "agent.spawn"):
            e = s.get("e") or {}
            out.append(f"- `agent.spawn`：subagentType=`{e.get('subagentType')}` model=`{e.get('model')}` parentModel=`{e.get('parentModel')}` description=`{e.get('description')}`")
        main_sids = {r.get("sid") for r in recs if r["src"] == "mod" and not r.get("agentId") and r.get("ev") == "prompt.submit"}
        agent_sids = {r.get("sid") for r in agents}
        out.append(f"- 主会话号：{sorted(str(x)[:8] for x in main_sids)}；子代理上报里的会话号：{sorted(str(x)[:8] for x in agent_sids)}"
                   + ("——**用的就是主会话号，不是另一个会话号**" if agent_sids and agent_sids <= main_sids
                      else "——**和主会话号对不上**"))
        side = [item for item in raw if item["row"].get("isSidechain") or item["row"].get("agentId")]
        counts = collections.Counter((item["row"].get("type"), block_kind({"content": (item["row"].get("message") or {}).get("content")})) for item in side)
        out.append(f"- 会话文件里标了 `isSidechain` / `agentId` 的行：{len(side)} 行 {dict(counts) or ''}")
        hidden = [x for x in agents if x.get("ev") == "session.append" and (x.get("e") or {}).get("message", {}).get("type") in ("user", "assistant")]
        uuids = [(x["e"].get("uuid") or "")[:8] for x in hidden]
        out.append(f"- 子代理的 user/assistant 行经 `session.append` 报上来的：{len(hidden)} 条（uuid {uuids}）")
        out.append("")
    for f in drv(recs, "session-files"):
        out.append(f"会话 `{f['sid'][:8]}` 在会话目录下留下的东西：{f['entries']}")
    for f in drv(recs, "second-process-failed"):
        out.append(f"- 第二个进程 `--resume` 打开同一会话失败：{f.get('error')}")
    return out


# ---------------------------------------------------------------- 前提 4


def premise4(recs):
    out = ["## 前提 4：接收端重启后 Mods 多久重新报到", ""]
    names = ["idle-ticks", "restart-idle", "restart-midturn", "ticks-during-tool-turn", "clear-then-tick", "restart-newport"]
    found = False
    for r in recs:
        if r["src"] == "drv" and r.get("msg") in names:
            found = True
            body = {k: v for k, v in r.items() if k not in ("src", "t_rx", "msg")}
            out.append(f"- `{r['msg']}`：{json.dumps(body, ensure_ascii=False)[:700]}")
    failures = [r for r in recs if r["src"] == "mod" and r.get("ev") == "spike.failures"]
    if failures:
        found = True
        errors = collections.Counter()
        for r in failures:
            for f in r.get("failures") or []:
                errors[(f.get("error"), f.get("ev"))] += 1
        out.append("")
        out.append("接收端不在时，上报失败的样子（下一次成功时整批补报）：")
        for (error, ev), n in errors.most_common():
            ms = [f.get("ms") for r in failures for f in (r.get("failures") or []) if f.get("error") == error and f.get("ev") == ev]
            out.append(f"- {n} 次 `{ev}`：`{error}`，失败用时 {stat([m for m in ms if m is not None])}")
    hellos = mod(recs, "hello")
    if hellos:
        reasons = collections.Counter(h.get("reason") for h in hellos)
        out.append("")
        out.append(f"报到（hello）共 {len(hellos)} 次：{dict(reasons)}")
    out += slow_receiver(recs)
    if not found and not failures and not hellos and not any(r.get("msg") == "receiver.mode" for r in recs):
        return out + ["（这次运行里没有相关记录。）"]
    return out


def slow_receiver(recs):
    """接收端慢（正文片段的上报每条延迟一会儿）时，await 模式与 fire 模式各把这一轮拖成什么样。"""
    sent_all = drv(recs, "turn.sent")
    rows = []
    for label, mode in (("S0-正常", "正常"), ("S1-慢接收端-await", "await：上报完才放下一段"), ("S2-慢接收端-fire", "fire：不等上报"), ("S3-恢复后", "正常")):
        sent = next((r for r in sent_all if r.get("label") == label), None)
        if not sent:
            continue
        done = next((r for r in drv(recs, "turn.done") if r.get("label") == label), None)
        end = done["t_rx"] if done else sent["t_rx"] + 400000
        following = next((r["t_rx"] for r in sent_all if r["t_rx"] > sent["t_rx"]), end + 120000)
        win = [r for r in recs if r["src"] == "mod" and sent["t_rx"] <= r["t_rx"] < following and r.get("sid") == sent.get("sid")]
        text = [r for r in win if r.get("ev") == "turn.step" and r.get("phase") == "chunk" and (r.get("e") or {}).get("kind") == "text"]
        # 片段到达Mods的时刻：fire 模式排队发，t 是发出去的时刻，要用 arrived
        at = lambda r: r.get("arrived") or r["t"]
        gaps = [at(b) - at(a) for a, b in zip(text, text[1:])]
        step_done = next((r for r in win if r.get("ev") == "turn.step" and r.get("phase") == "done"), {})
        drained = next((r for r in win if r.get("ev") == "turn.step" and r.get("phase") == "drained"), None)
        last_arrival = max((r["t_rx"] for r in text), default=None)
        rows.append((label, mode, (end - sent["t_rx"]) / 1000, len(text), gaps, step_done, drained, last_arrival, end))
    if not rows:
        return []
    out = ["", "接收端慢的时候（正文片段的上报每条要等 1.5 秒才回）：", "",
           "| 轮 | 上报方式 | 整轮用时（秒） | 正文段数 | 片段到达 Mods 的间隔（毫秒） | 最后一条上报到达 |",
           "|---|---|---|---|---|---|"]
    for label, mode, seconds, n, gaps, step_done, drained, last_arrival, end in rows:
        arrival = "—" if last_arrival is None else (f"整轮结束前 {(end - last_arrival) / 1000:.2f} 秒" if last_arrival <= end else f"整轮结束后 {(last_arrival - end) / 1000:.1f} 秒")
        out.append(f"| {label} | {mode} | {seconds:.1f} | {n} | {stat(gaps) if gaps else '—'} | {arrival} |")
    fire = next((r for r in rows if r[0].startswith("S2")), None)
    if fire:
        drained = fire[6]
        out.append("")
        out.append(f"- fire 模式下这一请求排进后台队列 {fire[5].get('queued')} 条、丢 {fire[5].get('dropped')} 条；"
                   + (f"钩子返回后队列{'发完了' if drained else '没发完'}：收到「队列发完」是在整轮结束后 {(drained['t_rx'] - fire[8]) / 1000:.1f} 秒"
                      f"（排队 {drained['e'].get('queued')} 条、丢 {drained['e'].get('dropped')} 条）" if drained else "90 秒内没等到「队列发完」"))
    return out


# ---------------------------------------------------------------- 前提 5


def premise5(recs):
    out = ["## 前提 5：长期安装与对称卸载，运行中的会话要 `/reload-plugins`", ""]
    names = ["state", "claude-plugin", "reload-check", "install-check", "uninstall-check", "edit-source", "skipped-notice",
             "settings-restore", "screen", "cache-after-uninstall", "remove-only", "unwind-error"]
    found = False
    for r in recs:
        if r["src"] != "drv" or r.get("msg") not in names:
            continue
        found = True
        body = {k: v for k, v in r.items() if k not in ("src", "t_rx", "msg")}
        if r["msg"] == "state" and "files" in body:
            body = {k: v for k, v in body.items() if k != "files"}
        if r["msg"] == "screen":
            out.append(f"- 屏幕（{body.get('session')}，{body.get('step')}）：`" + str(body.get("screen")).replace("\n", " ⏎ ")[:700] + "`")
        else:
            out.append(f"- `{r['msg']}`：{json.dumps(body, ensure_ascii=False)[:1500]}")
    if not found:
        return out + ["（这次运行里没有相关记录。）"]
    return out


# ---------------------------------------------------------------- 附带发现：打断与 vim 编辑模式


def interrupt_finding(recs):
    out = ["## 附带发现：vim 编辑模式下的打断", ""]
    once = drv(recs, "esc-once")
    if not once and not drv(recs, "esc-twice"):
        return []
    for r in once:
        hc = f"；hc 的回答 `{json.dumps(r['hc'], ensure_ascii=False)}`" if r.get("hc") else ""
        after = f"；按完输入框是 `{r['box_mode_after']}`" if r.get("box_mode_after") else ""
        out.append(f"- 从 `{r.get('box_mode_at_start')}` 里开始的一轮，{r.get('how')}：`session.stop` "
                   f"{'收到了' if r.get('stopped_by_single_esc') else '**没收到**'}{hc}{after}")
    for r in drv(recs, "esc-twice"):
        out.append(f"- 从 `{r.get('box_mode_at_start')}` 里开始的一轮，连按两次 esc：`session.stop` {'收到了' if r.get('stopped') else '**没收到**'}，"
                   f"turn.complete 的 isAborted={r.get('turn_complete')}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("run_dir")
    ap.add_argument("--out", help="把报告写到这个文件（默认打印）")
    args = ap.parse_args()
    recs, raw = load(args.run_dir)
    lines = [f"# 实验证据：{os.path.basename(os.path.realpath(args.run_dir))}", "",
             f"时间线 {len(recs)} 条（Mods 上报 {len([r for r in recs if r['src'] == 'mod'])}、会话文件行 {len(raw)}）；"
             f"会话号：{sorted({r['sid'] for r in raw if r.get('sid')})}", ""]
    for section in (premise1, premise2, frequency, premise3, premise4, premise5, interrupt_finding):
        try:
            lines += section(recs, raw) if section in (premise1, premise2, premise3) else section(recs)
        except Exception as err:  # 某一段数据不全时不拖垮整份报告
            lines += [f"（这一段汇总失败：{type(err).__name__}: {err}）", ""]
        lines.append("")
    text = "\n".join(lines)
    if args.out:
        with open(args.out, "w", encoding="utf8") as f:
            f.write(text)
        print(f"已写 {args.out}")
    else:
        print(text)


if __name__ == "__main__":
    main()
