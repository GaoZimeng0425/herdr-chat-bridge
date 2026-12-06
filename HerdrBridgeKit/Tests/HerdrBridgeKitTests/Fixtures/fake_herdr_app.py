#!/usr/bin/env python3
"""测试专用 fake Herdr 窗口程序（herdr-app do space.new / tab.new 的一次性子进程）。

不经环境变量编排（creator 不传 env）：测试生成一个包装脚本，把模式作为第一个参数写死，
本体的 sys.argv = [本文件, 模式, 原来的参数…]。行为：
  success         stdout 吐带缩进的 {"space","tab","terminal"}（照实测形状），退出 0
  error           stdout 吐 {"error": …}，退出 1
  exit1           stderr 吐一行、stdout 空，退出 1（输出不是成功 JSON）
  missing_fields  退出 0 但回复缺 tab / terminal
  hang            睡 60 秒（等超时被杀）
  hang_ignore_term  吞掉 SIGTERM 后睡 60 秒（温和终止对它无效，只有强杀能结束它）
argv 逐次记进 FAKE_HERDR_ARGV_LOG（JSON 数组一行，末尾带自己的 pid）。
"""
import json
import os
import signal
import sys
import time

args = sys.argv[1:]
mode = args[0] if args else "success"

path = os.environ.get("FAKE_HERDR_ARGV_LOG")
if path:
    with open(path, "a") as f:
        f.write(json.dumps(args[1:] + [os.getpid()]) + "\n")

if mode == "hang":
    time.sleep(60)
    sys.exit(0)
if mode == "hang_ignore_term":
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    time.sleep(60)
    sys.exit(0)
if mode == "error":
    print(json.dumps({"error": "no such folder: /no/such/dir"}))
    sys.exit(1)
if mode == "exit1":
    print("simulated boom", file=sys.stderr)
    sys.exit(1)

reply = {"space": "sp-new1", "tab": "tb-new1", "terminal": "t9new"}
if mode == "missing_fields":
    reply = {"space": "sp-new1"}
print(json.dumps(reply, indent=2))
sys.exit(0)
