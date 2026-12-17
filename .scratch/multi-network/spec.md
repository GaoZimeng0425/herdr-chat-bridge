# multi-network — bridge 同时监听几种网，手机按优先级自动选

> 2026-12-18 立项。起因：用户看完 tailscale-feilian 两轮后说「做成同时在线，可以设置优先级吗？」。
> 上游：tailscale-feilian（`handoff.md` §12、ADR 0003）；GLOSSARY「网」「准入」。
> 范围：kit + Mac app + 配对码 + Android；iOS 只保证编译（它只认配对码里排第一的地址）；协议（proto）不改。

Status: 在做（worktree `herdr-multi-network`，分支 `feature/multi-network`）

## Problem Statement

- tailscale-feilian 之后 Tailscale 与飞连仍是二选一：装回 Tailscale，飞连与局域网那两口就不监听了。
- 配对码只带一个地址：手机开关飞连、换网都要重新扫码，Mac 菜单栏要出两张码让人挑。
- 「优先级」无从谈起——同一时刻只有一种网在听，用哪一口由手机存的那个地址决定。

## Solution

1. **Mac：有哪种网就监听哪种，互不排斥。** Tailscale 地址（`tailscale ip -4`）、飞连的隧道地址（`utun` 上的私网 IPv4）、
   局域网地址（默认网卡上的私网 IPv4）各是一个绑定（网，地址），有哪个绑哪个；每个绑定一个服务端，鉴权按各自的网走
   （Tailscale 另有 whois，飞连与局域网是「令牌对 + 来源在私网」）。配置里写死监听地址时仍只绑那一个。地址变了照旧整组跟上。
2. **配对码带全部地址，按优先级排。** `PairPayload` 加可选字段 `hosts`（`host:port` 列表，第一项就是原来的 `host:port`）；
   `v` 不变，旧 app 忽略它。Mac 的配对窗口回到一张码。
3. **手机存下全部地址，按顺序自动试。** 连接时先试上次连上的那个，几秒内没连上就换下一个，转一圈都没有就接着转；
   连上哪个记住哪个。小部件刷新同样挨个试。
4. **默认优先级：Tailscale → 飞连 → 局域网**（Tailscale 把关最严、不要求两台在同一个网；局域网只有同一个 Wi-Fi 才通）。
   这个顺序就是配对码里 `hosts` 的顺序。

## 验收标准

- Mac 上同时有 Tailscale 与飞连时，三口都在监听；Tailscale 那口的 whois 行为不变（单测）。
- 只有飞连时（这台 Mac 的现状）行为与 tailscale-feilian 第二轮一致：隧道 + 局域网两口；只有 Tailscale 时只有 Tailscale 一口。
- 配对码 JSON 带 `hosts`、首项等于 `host:port`；旧解码器（忽略未知键）解出来的 `host` / `port` / `token` 不变（Swift 与 Kotlin 各一条）。
- Android：存了 N 个地址时，第一个连不上会在限定时间内换到第二个并连上；连上的地址被记住、下次先试它
  （单测用纯逻辑钉住，不依赖真 gRPC）。
- 手输单个地址（引导页、adb 直通）照常工作，等价于只有一个地址的列表。

## 不做

- 手机上手动指定优先级的设置项（默认顺序够用；要的话另加）。
- 让手机在几个地址里挑「最快」的（按顺序试就够了）。
- 改 proto；iOS 的多地址。

## 要提前知道的

- 同时在线 = Mac 有 Tailscale 时也接受飞连 / 局域网那种较弱的把关；想只开一口就在配置里写死 `listen`。
- 手机要装新包才用得上多地址；旧包只认 `host`（排第一的那个）。
- Tailscale 那口在这台 Mac 上没法实测（应用已删），只有单测兜着。

## 决定与偏离

默认顺序（Tailscale → 飞连 → 局域网）与「手动设置项先不做」是 2026-12-18 开工时我给的建议，已在动手前告诉用户并说明不对就喊停；
**未经用户逐条拍板**。用户原话只问了「可以设置优先级吗」。
