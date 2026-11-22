#!/usr/bin/env python3
"""测试专用 fake zcode CLI（照 Fixtures/fake_hc.py 先例）。

argv 形状与真 CLI 一致：--resume <sid> -p "<text>" --output-format stream-json。
行为由环境变量编排：
  FAKE_ZCODE_FRAMES        要在 stdout 回放的 stream-json 帧文件（NDJSON，逐行）
  FAKE_ZCODE_STDOUT_FILE   整文件一次性倒进 stdout（skills list 清单回放）
  FAKE_ZCODE_FRAME_GAP_MS  帧间隔（默认 30ms）
  FAKE_ZCODE_HANG          =1 一字不吐、长睡（编排启动超时）
  FAKE_ZCODE_EXIT          退出码（默认 0；非 0 时可配 STDERR）
  FAKE_ZCODE_STDERR        退出前写到 stderr 的文案（编排 "Select a model" 等失败）
  FAKE_ZCODE_TAIL_SLEEP_MS 帧放完后继续睡的毫秒数（编排「回合进行中」被打断）
  FAKE_ZCODE_ARGV_LOG      argv 账本文件（每行一段，追加）
  FAKE_ZCODE_ENV_LOG       env 观测账本（每行 key=value，只记关键事实不含密文）
"""
import os
import sys
import time


def append(path, line):
    with open(path, "a") as f:
        f.write(line + "\n")


argv_log = os.environ.get("FAKE_ZCODE_ARGV_LOG")
if argv_log:
    for arg in sys.argv[1:]:
        append(argv_log, arg)

env_log = os.environ.get("FAKE_ZCODE_ENV_LOG")
if env_log:
    for name in (
        "ZCODE_CREDENTIALS_FILE",
        "ZCODE_CREDENTIAL_SECRET",
        "ZCODE_BUILTIN_PROVIDER_CONFIG_FILE",
        "ZCODE_PERSONAL_PROVIDER_CONFIG_FILE",
    ):
        value = os.environ.get(name)
        exists = ""
        if name == "ZCODE_CREDENTIALS_FILE" and value:
            with open(value) as f:
                exists = f"|len={len(f.readline().strip())}"
        append(env_log, f"{name}={'set' if value else 'missing'}{exists}")

if os.environ.get("FAKE_ZCODE_HANG") == "1":
    time.sleep(600)

frames_path = os.environ.get("FAKE_ZCODE_FRAMES")
if frames_path:
    gap = float(os.environ.get("FAKE_ZCODE_FRAME_GAP_MS", "30")) / 1000
    with open(frames_path) as f:
        for line in f:
            sys.stdout.write(line)
            sys.stdout.flush()
            time.sleep(gap)

# 整文件一次性倒进 stdout（skills list --json 的清单回放，与逐行帧回放分开编排）
dump_path = os.environ.get("FAKE_ZCODE_STDOUT_FILE")
if dump_path:
    with open(dump_path) as f:
        sys.stdout.write(f.read())
    sys.stdout.flush()

stderr = os.environ.get("FAKE_ZCODE_STDERR")
if stderr:
    sys.stderr.write(stderr + "\n")
    sys.stderr.flush()

tail = float(os.environ.get("FAKE_ZCODE_TAIL_SLEEP_MS", "0")) / 1000
if tail:
    time.sleep(tail)

sys.exit(int(os.environ.get("FAKE_ZCODE_EXIT", "0")))
