# 票 02：真实 Claude Code 端到端一轮（2026-11-30）

由 `MODS_LIVE=1 swift test --filter LiveModsEndToEndTests` 产生：真实的 Claude Code（真 hc 终端里、`--plugin-dir` 装着仓里这份 Mods 的副本）→ 进程内 bridge（真 hc 连接、真上报入口、实时会话台）→ 真实 gRPC 客户端。数字由测试从时间线算出并断言，本页由同一份时间线汇总，没有手改。

## 测试断言过的（全过）

- 客户端收到的正文片段数 == bridge 收到的正文片段上报数。
- 顺序：每个块的 `started` 排在它的 `delta` 之前；落盘取代只撤开着的块；这一轮最后一条 live 是 `turn_done`。
- 每个块：流出来的 delta 拼起来 == 落盘取代里那条消息的正文。
- 编号与文件一致：实时提交过的每条消息，在「文件写出来之后重开」的快照里都在，编号相同、正文相同。
- 同一条消息没有被 append 两次。
- 会话记录里没有「herdr-chat-bridge: its session.append hook was skipped」（按门订阅生效）。

## 这一轮的数字

- 终端 t1mz，会话 2de92ac3-6bbd-4a3a-bf29-d8ff1fefd9f4，run 目录 /var/folders/vg/bh148nn10gz7xw4b97pz7brh0000gn/T/herdr-mods-e2e-1796038821
- 客户端事件 62 条：正文片段 58 条、落盘取代 1 次、turn_done 1 次；bridge 收到正文片段 58 条
- 正文片段：每段中位 5 字、p90 8 字、最长 13 字；间隔中位 50 毫秒、p90 55 毫秒
- 从第一段到 turn_done：3027 毫秒
- bridge 收到一段到客户端收到对应的 delta：中位 2 毫秒、p90 2 毫秒、最大 2 毫秒（58 段逐段配对）。
- bridge 收到片段的间隔：中位 51 毫秒、p90 55 毫秒。
- 对照票 00 的 p12（探测 Mods → Python 接收端）：间隔中位 50 毫秒、每段中位 3 字（p90 7）。这一轮的间隔中位是 51 毫秒；每段偏长（中位 5 字），在 p12 各轮的差异范围之内。

## 时间线里值得看的几行（毫秒，相对测试开始；58 段正文片段只列首尾）

| 毫秒 | 来源 | 事件 | 附注 |
|---|---|---|---|
| 2083 | ingest | hello |  |
| 2084 | stage | log | 实时会话台的日志 |
| 2089 | drv | ready | 2de92ac3-6bbd-4a3a-bf29-d8ff1fefd9f4 |
| 2115 | client | snapshot(mods=true, ids=[]) |  |
| 3585 | drv | sent |  |
| 5214 | ingest | append（行 uuid ca831aa3…） | 思考行（正文为空）：不出消息，但消息编号取它的 uuid |
| 5229 | ingest | delta | 正文片段的首段 / 末段：block=1 1字 |
| 5231 | client | started(b1) |  |
| 5231 | client | delta(b1,1字) | 第一段到达客户端（bridge 收到后 1 毫秒） |
| 8077 | ingest | delta | 正文片段的首段 / 末段：block=1 7字 |
| 8125 | ingest | append（行 uuid d61bba91…） | 正文行：与思考行同一次请求，归进同一条消息；两毫秒后客户端收到落盘取代 |
| 8128 | client | commit(append ca831aa3-82bf-4fc3-9bc4-43cc6594a8d4, drop=["b1"]) |  |
| 8257 | ingest | turn_done |  |
| 8258 | client | turn_done |  |

读法：正文片段的块下标是 block=1——有思考块时正文是响应里的第 1 块（思考是第 0 块），与票 00 的观察一致。落盘取代带的消息编号是思考行的 uuid（`ca831aa3…`），不是正文行的（`d61bba91…`）——文件就是这么归并的，所以思考行必须一起报、同一请求的各行要归成一条消息。思考行先于第一段正文 15 毫秒到（5214 → 5229）。

## 没有出现的

- 没有上报被暂存：Mods 报到时（启动后约 2.5 秒）pid 文件与 hc 终端表都已就绪，走的是快路径。
- 没有子代理的上报，没有终端不一致的日志。

## 清理

测试结束即 `/exit` 并删掉终端；会话文件用 `python3 scripts/mods-spike/spike.py cleanup <run 目录> --yes` 按会话号删净（会话记录、session-env、claude-501 下的目录、claude-mem 的标记文件各一），删后按会话号在 `~/.claude` 和 `/private/tmp/claude-501` 下复查为零。`~/.claude/history.jsonl` 里留下两行提示，按实验台的惯例不删。

## 部署后的探针（验收第 9 条）

对已部署的 bridge（2026-11-30 20:02 的包，上报入口 `127.0.0.1:58445`）用 `MODS_PROBE=1 swift test --filter LiveModsDeployedProbeTests` 跑：Mods 文件临时补进部署版 app 的 Mods 目录，起一个真实的 Claude Code（`--plugin-dir`），用生成的 gRPC 客户端带 token 开流。测试修完后的那一轮：`snapshot(mods=true)` → `started` → 42 段正文 → 落盘取代 → `turn_done`；间隔中位 50 毫秒（p90 52）、每段中位 8 字；从第一段到说完 2183 毫秒。前两轮（72 段、34 段）序列同样完整，只是测试把「主动关流」记成了错（已修）。三轮实验会话都已按会话号清掉；Mods 目录跑完复原成只有 `endpoint.json`。顺带发现：Claude Code 加载 Mods 时会往 Mods 目录里写 `.claude-plugin/types/` 与 `tsconfig.json`（给票 04 的安装器）。
