# 01: 协议与 bridge——空间有身份、新建会话

**What to build:** 手机发一个「新建会话」请求，bridge 让 Mac 上的 Herdr 把它建出来，把新会话的终端地址回给手机；
Watch 快照里每个空间带上身份（id）与目录。放进现有空间 = 在那个空间里加一个标签页并启动 Claude Code；
新空间 = 连空间一起建（目录必填、名字可选）。第一句可选，随启动一起发。Herdr 窗口程序不在时回明确的失败，
不拉起、不换起法。顺手让 Herdr 的布局事件（`doc`）不再刷「hc 事件解析失败已跳过」。
**本票做完手机界面不变**（只多了数据），用回环测试与探针验证；部署放到票 03 合并之后。

来源：`.scratch/new-space-and-session/spec.md`（协议、Herdr 窗口程序、空间聚合、顺手修）。

**Blocked by:** None (can start immediately)

**Touches:** 协议契约（`Space`、新建请求与回复、头部状态码表）；空间视图的聚合键；Agents 服务的 provider；
新增的下游「Herdr 窗口程序」（唯一实现 = 一次性子进程，桥上只开这一条新缝）；bridge 配置（可执行文件定位）；
hc 客户端的事件入口；Android 的协议映射与空间模型；技术方案相应小节。

**Status:** done（2026-12-06，快进合并 main `c9ec23f`，12:03 从 main 部署；两轴评审合并前过一次；真机眼验留用户，清单在票 03）

- [x] 协议只加不改：`Space` 加 `id`（没有空间标签的为空串）与 `folder`（空间里第一条终端的目录）；新一元请求「新建会话」
      （放进现有空间按 id / 新空间给目录与可选名字；第一句可选）→ 回终端地址（连同空间、标签页 id）；
      头部状态码表补新建的失败码；Swift 生成产物重生成入库；Android 映射在**同一个提交**里跟上；iOS 不动
- [x] 空间改按 `herdr.space` 标签聚合、名字仍取 `where` 前缀：重名分开；`where` 还没到也归进空间；
      没有该标签的终端沿用现状（按 `where` 前缀、id 为空）；顺序仍是首次出现的顺序——**不重名时输出与现在逐字段相同**（有测试钉住）
- [x] 新建：现有空间 → `tab.new`（指定空间）；新空间 → `space.new`；参数编成**一个 JSON 对象**（不拼 `--key value`、不经 shell）；
      `focus` 恒为假；启动命令恒为 `claude`；第一句为空不带；目录以 `~` 开头展开成绝对路径；名字 / 目录 / 第一句有长度上限
- [x] 回环测试从服务边界打进去，下游换成假的（记下命令名与 JSON、按脚本回成功 / 报错 / 非零退出 / 挂起 / 可执行文件不存在）：
      成功回终端地址；失败一律 `FAILED_PRECONDITION` 且原因在错误信息里；挂起在限时内被判失败；不重复起进程
- [x] Herdr 窗口程序不在 / 找不到：`FAILED_PRECONDITION`，不拉起、不改用 hc 起终端
- [x] 可执行文件定位与 hc 同一套：配置项（缺省 `herdr-app`）+ 加载时常见位置有就用绝对路径（GUI 进程 PATH 很短）
- [x] 「窗口程序不在」靠一次套接字连接探测判定（它的套接字只有窗口进程在听——实测），不靠匹配命令的输出文本；
      找不到可执行文件、超时、非零退出各有自己的原因；一律 `FAILED_PRECONDITION`，不拉起、不换起法
- [x] `doc` 事件（有 seq、有 type、没有 terminal）静默跳过；别的缺字段事件照旧记「解析失败」
- [x] 日志：每次新建一行（放进哪、结果终端或失败原因），不记第一句内容
- [x] 对本机真 Herdr 手工走一遍（临时起 bridge 或探针）：新建到测试空间再删、新建到测试空间里的第二个标签页；
      Watch 快照里空间带 id 与目录、新建的会话归进空间
- [x] Swift 全量 `--no-parallel` 绿；Android 全量单测绿（映射改动）
- [x] 文档：技术方案补「Herdr 窗口程序」一节（能力、谁在应答、失败形态、`focus`）与协议小节（新请求、状态码）、模块表；
      HANDOFF 里「hc 事件解析失败已跳过未排查」那条销账（原始形状见 spec Further Notes）

## Out of scope

手机界面（票 02、03）；关闭 / 删除；选 agent；远程机器。

## Comments

### 实施记录（2026-12-06）

合并后 main 上的提交：`d0bbd35` 协议铺路 → `619c58c` CreateSession 落地 → `0f0fe9d` 审查补缺 → `f3f6c0d` 评审返修。

- **协议**：`Space` 加 `id`（终端的 `herdr.space` 标签）与 `folder`（空间里第一条终端的目录）；`AgentsService.CreateSession`——
  请求 = 放进哪（现有空间的 id，或新空间的目录 + 可选名字）+ 可选第一句，回复 = 新终端的地址与空间、标签页 id；
  头部状态码表补 `create_session_failed`。Swift 生成产物重生成入库，Android 映射在同一个提交里。
- **空间聚合**（`AgentView.toSpaces`）：聚合键 = 有 `herdr.space` 用 `space:<id>`、没有用 `where:<前缀>`；名字仍取 `where` 前缀；
  目录 = 组内第一条终端的 `sessionCwd`。`AgentViewTests` 里留了一份旧算法的副本做随机对照（不重名时逐字段相同）。
- **新建**：新缝 `SessionCreator`（输入 `NewSession`、结果 `CreatedSession`、错误 `SessionCreatorError`），唯一真实现
  `HerdrAppSessionCreator`——起一次性子进程 `herdr-app do tab.new|space.new '<一个 JSON 对象>'`。「窗口进程不在」靠对它的
  套接字做一次连接探测定因，不靠匹配输出文本。配置项 `herdrAppCommand` 缺省 `herdr-app`，加载时
  `/Applications/Herdr.app/Contents/MacOS/Herdr` 或 `~/.local/bin/herdr-app` 有就解析成绝对路径（部署后的启动日志里是解析结果）。
- **`doc` 事件**：`HcClient.processNotification` 对 `event` 先看 `seq` / `type`（缺了才记「解析失败」），没有 `terminal` 的静默跳过。
- **文档**：技术方案 §2.7「Herdr 窗口程序」与模块表、§5.2 / §5.4 / §2.3 / §3 同步；ADR 0002。

### 审查与评审补掉的缺口

- 空的 space 身份没拦（空串交给 Herdr 可能被当成「Mac 上当前选中的空间」）→ `INVALID_ARGUMENT`；评审后连「只有空白」也拒。
- 失败时记两行日志（子进程层一行、服务层一行）→ 子进程层的日志参数整个删掉，只留服务层带「放进哪」的那一行。
- 子进程超时只发温和终止信号：吞了 SIGTERM 的子进程会让等它的线程一直挂着（新用例红：判成「挂住没返回」、拖 60 秒）
  → 2 秒后仍不退就强杀。
- 评审返修（规范轴 P3）：第一句上限的判断提到两个分支之前；删掉没人读的值（子进程结果里的退出码、switch 里没用到的绑定）；
  双层括号的失败文案拍平。

### 对本机真 Herdr 走一遍（主会话；临时探针，跑完即删、不入库）

1. **真实实现直连**（`HerdrAppSessionCreator`，`~/.local/bin/herdr-app`）：`space.new`（目录 = 本仓、名字 `__bridge-spike`、
   不抢画面）39ms，回 `terminal=t1th` 与空间、标签页 id；往这个空间 `tab.new` 28ms，回 `t1tj`。中间状态：Herdr `ls` 的空间
   6 → 7，新空间两个标签页各一个 claude 终端、目录对；hc 认得两个终端（`where` = `__bridge-spike / 1`、`/ 2`）；Mac 上当前
   激活的空间没变。认不存在的空间 → `failed`，原因是 Herdr 自己的报错 `no space "sp-no-such-space"`。`space.close` 后清单回到
   6 个、hc 终端回到 10 个。
2. **已部署的 bridge、走网络入口**（12:05）：`CreateSession`（新空间 `__bridge-deploy-probe`）→ `t1tk`；`CreateSession`
   （放进这个空间）→ `t1tm`；空身份 → `INVALID_ARGUMENT` `bad_request: 要选放进哪…`。首条快照：7 个空间都带 id 与目录，
   新建的两个终端归在同一个新空间里。日志：每次新建恰好一行、不带第一句；建了又关空间（布局变过）之后没有再出
   「hc 事件解析失败已跳过」。关掉测试空间后回到 6 个、终端回到 10 个。

### 验证

- Swift 全量 `--no-parallel`：518 条 64 套件 + mac app 目标 75 条，零失败（返修后）。新增 `SessionCreatorLoopbackTests` 11 条、
  `HerdrAppSessionCreatorTests` 10 条；`AgentViewTests` / `HcClientTests` / `BridgeConfigTests` 各加用例。
- 变异：去掉空身份拦截 → `emptySpaceIdIsInvalidArgument` 红（空身份打到了下游）；只发温和终止 → 吞 SIGTERM 的用例红。
- Android 全量绿（映射改动 + 截图比对 + spotlessCheck）。

### 两轴评审（2026-12-06，合并前一次；两个 `general-purpose` 评审员并行、互不见对方结论）

- 规范轴 COMMENT（P0 0 / P1 0 / P2 2 / P3 4）：成文规范逐条核对合规。P2 两条——ADR 指向的术语表词条「不存在」是误报
  （那三条词条提交在 main 上，评审员看的是分支的检出；合并后对得上）；三处装配块重复（已收成 `CreateSessionEntry`，
  见票 03）。P3 四条：第一句上限判断重复（已并）、没人读的值（已删）、双层括号（已拍平）、「还是旧版，不支持」里的「支持」
  贴着术语表 Avoid（主语是 bridge 版本，不算）。
- 规格轴 REQUEST_CHANGES → 返修后通过：P1 = Pad 左栏开着搜索时浮动「+」盖在搜索结果上（见票 03）。与本票有关的 P3：
  spec「第一句对齐发消息的上限」与事实不符（spec 已改）；`.space` 分支不去空白（已修）；提交中面板不让关（有意的解读）；
  下游抛别的错误会原样穿出去（见下）。
- 复审：P1 的返修发回原规格轴评审员看增量，通过（P0 / P1 清零、无新增发现）。

### 留着没改的

- `AgentsService.createSession` 只把 `SessionCreatorError` 翻成带 `create_session_failed: ` 前缀的失败；下游抛别的错误会原样
  穿出去（真实现只抛这一种，只有注入假实现才碰得到）。
- 极端时序：建完立刻打开会话时，hc 那边这条终端的状态可能还没到，先看到失败态，点重试即可。
