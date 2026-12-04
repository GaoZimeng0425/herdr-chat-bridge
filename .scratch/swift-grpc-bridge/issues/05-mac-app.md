# 05: mac app 收编——单进程 Swift，多进程体系下线

**What to build:** HerdrBridgeKit 内嵌进菜单栏 app：服务端随 app 启动、菜单启停、日志入口保留。删除 BridgeProcess 崩溃自愈、`--status-json` IPC、bridge-bin 嵌入与单独签名；构建链只剩 xcodebuild（build.sh 砍掉 bun compile 步骤）。崩溃面从「壳+子进程」缩到单进程。

**Blocked by:** 02, 03, 04

**Status:** done

- [x] open .app → gRPC 端口在 Tailscale IP 上可被外部客户端连上（token 鉴权照常）
- [x] 菜单栏启停生效；日志可打开且实时
- [x] 无 bridge-bin 子进程（活动监视器验证单进程）
- [x] 状态图标语义保留（hc 连接状态反映在菜单栏）
- [x] build.sh 不再有 bun 步骤；重跑构建部署一键通过
- [x] keepalive 参数生效：黑洞客户端连接在两个周期内被服务端清除（移植心跳判死测试到新服务端）
- [x] min ping time 显式放宽：客户端 15s keepalive 长挂机不触发 GOAWAY/断连 churn（2026-11-21 调研，见 spec Further Notes）
- [x] max message size 服务端显式配置：默认 ~4MB 收方向，长会话全量快照可超（>4MB 消息可传）

## Comments

- 2026-11-21 完成。交付物：
  - **HerdrBridgeKit**：`BridgeServer.Config.maxRequestPayloadBytes`（默认 32MiB，收方向；
    `rpc.maxRequestPayloadSize` 旋钮）+ `Keepalive.maxIdleTime`（默认 60s，无流连接硬回收）；
    `BridgeConfig`（bun `~/.config/herdr-chat-bridge/config.json` 兼容读取：listen/
    tailnetUser/hcCommand；historyLimit 键忽略——Swift 版服务层固定默认 50；GUI PATH 短，
    默认 hc 解析成 ~/.local/bin/hc 绝对路径）；`tailscaleIPv4(binary:)`（GUI 同因绝对路径）。
  - **mac app**：`BridgeRuntime`（@MainActor，装配 HcClient→ChatHub→两 source→BridgeServer，
    恒配 token + whois 拦截器；hc up/down 与终端计数回流菜单；LogSink 串行落
    ~/Library/Logs/herdr-chat-bridge.log 沿袭旧路径）；删 `AppState/BridgeProcess/StatusLine/
    Resources/bridge-bin`；project.yml 接本地包（deploymentTarget 15、Swift 6）；
    build.sh 只剩 xcodegen→xcodebuild→重签→部署（bun compile/bridge-bin 单独签名下线）。
  - 测试：`ServerTransportTests`（消息尺寸双向 >4MB 通过 + 上限真掐 + 黑洞 PING→GOAWAY）、
    `BridgeConfigTests`（5）、`LiveAppTests`（APP_LIVE 门控，对部署中 app 外连）。
    **2026-12-04 补记**：这三个文件当时没 `git add`，一直只留在 main 的工作树里；今天入库（`02fb237`），
    其中 `ServerTransportTests` 两个用例迁到 09 之后的 `openProjected` / `seed(entries:)`；5 + 5 通过，`APP_LIVE=1 LiveAppTests` 2/2（7 agents / 6 spaces）。
- **live 验证记录（2026-11-21，build.sh 一键部署到 /Applications 后）**：
  - `lsof`：HerdrChatBridge 本体监听 100.119.43.15:7790；子进程仅 2× hc 连接，无 bridge-bin。
  - `APP_LIVE=1 swift test --filter LiveAppTests` 2/2：Watch 首条快照（1 agents/9 spaces，
    token + 非 loopback 对端真跑 whois）+ 错 token → UNAUTHENTICATED。
  - 日志实时落盘（含一次真失败路径：旧 bridge-bin 残留占端口 → 启动失败如实记录，
    重启后成功）。菜单启停与图标换样请用户眼验一次（映射逻辑与旧版一致：未运行=断线天线、
    hc up=天线、down=感叹号）。
- **keepalive 判死语义（本票拍板，06/07 端要知道）**：grpc-swift-2 所有超时路径（keepalive
  timeout / maxIdle / maxAge）都汇进「GOAWAY + 等对端 ACK 关停 PING」——黑洞对端回不了
  ACK，**不会硬关 TCP**。测试断言两周期内 PING + GOAWAY（判死信号）落地；硬关是库缺口
  （上游无配置路径，debug 回调不算产品口）。残留代价：无流黑洞只挂 socket（零业务状态）；
  带流（手机 Watch 流）黑洞由下一次事件写入的 TCP 失败触发订阅清理（最坏 TCP 重传超时
  ~15min，同 WS 时代无心跳的下场）。若实测成问题，再议自建 channel 监控。
- **超限请求的呈现（06/07 端同语义）**：服务端掐流走 RST_STREAM(cancel)，客户端侧见
  UNAVAILABLE「Stream unexpectedly closed」而非 RESOURCE_EXHAUSTED——grpc-swift-2 的
  映射，记档免对拍时误判。
- 踩坑两条：①裸 socket 测试与 NIO 同进程，任何残写触发 SIGPIPE 杀整个测试进程——
  `SO_NOSIGPIPE` 只盖自己的 fd，还需 `signal(SIGPIPE, SIG_IGN)` 进程级兜底（静态 let
  是惰性的，必须显式触碰才安装）；②`tailscaleIPv4(binary:)` 改签名会打断
  `checkListenHost` 的默认参数（`= tailscaleIPv4` 类型不匹配）——默认参数引用函数值的
  地方，加参要连着改。
- **2026-11-21 两轴 code-review（并行 sub-agent，均亲跑 swift test 114/114 + 可编译验证）**：
  Standards 初判 **fail**（1×P1 + 6×P3）、Spec pass-with-findings（2×P2 + 4×P3）——
  **已全部处置**（hermetic 117/117 + live 复跑 2/2 + 重新部署复验）：
  - **Standards P1（start 失败路径泄漏 hc 子进程）**：`agents.start()` 已 spawn 两条
    hc 连接与监督任务，但三个存储属性在 `BridgeServer.start` 之后才赋值——端口被占
    抛错时 catch 里的 teardown 抓空，每失败重试叠一组（live 记录里那次启动失败正中
    此路径）。修：赋值提前到 `BridgeServer.start` 之前。
  - **Spec P2×2（min ping 验收零正例；maxIdleTime「硬回收兜底」注释与库事实矛盾）**：
    补正反两条测试——`compliantClientPingsDoNotTriggerGoaway`（400ms ≥ min 300ms 的
    keepalive 跑 2.4s 无 GOAWAY 不断连）与 `abusiveClientPingsAreGoawayd`（40ms 超频
    → enhance-your-calm GOAWAY，grpc-swift-2 唯一硬关路径，0.17s 触发）；注释改为
    如实描述（三条超时路径全走 graceful，黑洞由 TCP 兜底）。探针踩坑：ping 节奏由
    recv 超时钳住会假合规——recv 超时须随 ping 间隔收紧。
  - Standards P3：hcLabel 死分支调序（startupError 提前）；黑洞测试 EOF 不再当
    EAGAIN 空转；上限测试补贴边通过档（900B/1024B 上限）；BridgeConfig 默认 IP 注明
    「本机部署假设」+ count<2 回退测试。
  - Spec P3：spec Further Notes #1/#4 补两条实测拍板（判死=GOAWAY 非 TCP 断连、
    超限=UNAVAILABLE 非 RESOURCE_EXHAUSTED）供 06/07 排障引用；黑洞测试加耗时断言
    （<2s，约两个周期量级）；仓库卫生（.gitignore 补 mac/.build/、删死行、清空
    Resources/ 目录）。
  - 记录性处置：stop→快速 start 的端口重绑窗口（库 beginGracefulShutdown 不等
    listener 关闭）——失败有红字可自愈，观察不动；日志无轮转沿袭旧路径。
