# mods-live-channel 票 00 的实验台

驱动真实的交互式 Claude Code（跑在真实的 hc 终端里、装上探测用的 Mods、往本机一个临时接收端上报），
把规格里「第一张票要先实测的前提」各走一遍，写成一条时间线，再汇总成证据。结论写在
`.scratch/mods-live-channel/issues/00-spike-premises.md`；以后每次改 Mods 都可以重跑。

## 文件

| 文件 | 作用 |
|---|---|
| `spike.py` | 实验台：接收端、hc 会话、会话文件监视、各个场景。`python3 spike.py --help` |
| `probe-mod/` | 探测用 Mods（`herdr-spike-probe`）：只订阅、只上报，每个事件原样放行。`register.js` 里的 `@@ENDPOINT_FILE@@` 由实验台渲染时替换 |
| `analyze.py` | 把一个 run 目录的时间线汇总成 Markdown 证据 |
| `swift/pids/main.swift` | 连同产品里的 `SessionResolver.pids(forSession:)` 编成 `pids` 命令，和实验台里的 Python 镜像互相印证 |

只用 Python 标准库，不需要装任何包。

## 用法

```sh
# 跑一个场景（在仓库根目录；--cwd 是测试会话的目录，必须是 Claude Code 已经信任过的目录）
python3 scripts/mods-spike/spike.py run plumbing --cwd <已信任的目录>
python3 scripts/mods-spike/spike.py run p12      --cwd <已信任的目录>   # 前提 1、2 与片段频率
python3 scripts/mods-spike/spike.py run p3       --cwd <已信任的目录>   # 前提 3：反查、/clear、/resume、子代理
python3 scripts/mods-spike/spike.py run p4       --cwd <已信任的目录> --hello-ms 5000   # 前提 4：重启后重新报到
python3 scripts/mods-spike/spike.py run p5       --cwd <已信任的目录>   # 前提 5：长期安装与对称卸载
python3 scripts/mods-spike/spike.py run esc      --cwd <已信任的目录>   # 附带发现的复现：vim 编辑模式下的打断

# 汇总证据
python3 scripts/mods-spike/analyze.py "$TMPDIR/herdr-mods-spike-<时间>" --out 报告.md

# 按会话号清理实验会话留下的文件（先只列，确认后加 --yes 才删）
python3 scripts/mods-spike/spike.py cleanup "$TMPDIR/herdr-mods-spike-<时间>" [--yes]
```

每个场景把东西写进一个 run 目录（默认 `$TMPDIR/herdr-mods-spike-<时间>`，`--run-dir` 可指定）：

- `timeline.jsonl`：全部观察，按到达时刻排成一条线。`src` 有五种——`mod`（Mods 的上报）、
  `tx`（会话文件里新出现的行）、`hc`（hc 的事件订阅，和 bridge 同一种接法）、`pidfile`
  （`~/.claude/sessions/<pid>.json` 的出现 / 改写 / 消失）、`drv`（实验台自己的动作和测算）。
- `transcript-raw.jsonl`：会话文件里每一行的原文，用来和上报并排对照。
- `mod/`：渲染好的探测 Mods；`endpoint.json`：它读的端口、口令、心跳间隔。
- `sids.json`：这次实验见过的全部会话号，`cleanup` 按它精确删文件。

## 会动到什么

- 在真实的 hc 里开几个名为 `spike00-*` 的终端（场景结束时 `/exit` 并删除），消耗你账号的少量额度。
- 测试会话在 `--cwd` 下留下会话文件、`~/.claude/session-env/`、`/private/tmp/claude-501/` 下的目录和
  claude-mem 插件的标记文件，用 `cleanup` 清：按会话号删，再加上实验目录下「实验开始后新出现的空草稿目录」
  （没装 Mods 的会话来不及记会话号；只在 `--cwd` 不是仓库目录时才扫）。所以 `--cwd` 建议用一个专门给实验
  用的、已被 Claude Code 信任的目录。
- 两处痕迹不清：`~/.claude/history.jsonl` 里有测试时敲的提示（带测试会话号，`cleanup` 只报数）——正在运行的
  Claude Code 会话在往这个文件里追加，改写它有风险，而且这些行只在实验目录里按上箭头才会出现；
  `~/.claude.json` 里实验目录的条目会被 Claude Code 刷新（信任、上次启动时间等统计）。
- `p5` 会往 `~/.claude/settings.json` 和 `~/.claude/plugins/` 装一个 marketplace 和一个插件，结束时卸载并
  把 `settings.json` 复原成实验前的字节（时间线里有前后对照；原设置还会先备份到 run 目录）。卸载后
  `~/.claude/plugins/cache/<marketplace>/` 里的副本 Claude Code 不会当场删，场景自己删掉它。已经开着的
  Claude Code 会话不受影响。
- 接收端只绑 `127.0.0.1` 的一个随机空闲端口，场景结束即关。

## 两个已经踩过的坑

- 打断要按两次 esc：Claude Code 的 vim 编辑模式下，从 INSERT 里开始的一轮按一次 esc 只退出 INSERT。
- Claude Code 内置的 `cc-plugin-sec-default` 会越过用户装的 Mods 处理一部分 `session.append`
  （`attachment`、`hook-context`、`compaction`、`tool-message` 这几种门的行），并在会话里留一条
  「某某 mod 的 session.append hook was skipped」的通知。这是它的设计，详见它的源码目录
  `mods/sec-default`（Claude Code 仓库）。
