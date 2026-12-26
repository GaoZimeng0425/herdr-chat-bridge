# 手机上的会话操作与用户消息指示条(交接)

Status: 进行中 · 2026-12-26 由 Vela 仓库的会话交接过来,之后只由本仓库的会话继续。
worktree:`/Users/gaozimeng/Learn/mine/herdr-session-actions`,分支 `feature/session-actions`(从 main 7d392f4 开)。原来写它的代理已停,没有别人在写。

## 用户原话(2026-12-26)

> 手机上有几个问题，没法新建会话，会报错。没法关闭 tab，我希望长按某个 session 能关闭 tab。没法修改 pin to top，Sub Agent 的会话会发到 User Message 那一栏。Mac 和手机都没有 User Message 指示，我希望会话的左侧，每一个 User Message 都可以有一个指示，一条一条的，点击就会跳到那个条目下。

> 开个 tab 进入那个项目，帮我做一下。

Vela 自己的 Mac / 手机两处指示条在 Vela 仓库另做,不归这里。

## 做到哪了

| 件 | 状态 | 在哪 |
|---|---|---|
| 子代理 / 队友消息进了用户气泡 | 已提交,未评审 | e4dd9d1 |
| 新建会话报错 | 已提交,未评审 | 9d519c7(bridge 等 Claude Code 就绪,`FreshSessions.swift`;手机打开失败带原因) |
| 长按会话卡片:置顶 / 取消置顶、关闭标签页 | 已提交,未评审 | 86da924(新 RPC,`TabCloser.swift`,经 `herdr-app do tab.close`) |
| 会话页左侧用户消息指示条(Android) | **写了没提交、没跑完验证** | 工作区改动:`UserMarks.kt`、`UserRail.kt`、两份测试、`ChatScreen.kt`、`Theme.kt`、`AgentKind.kt`、DESIGN.md、几张重录的截图基线 |

上面的「已提交」只看过提交标题与文件清单,**测试结果没有交回来**,接手后自己跑一遍。截图在 `/tmp/bridge-shots/`。

## 已查明的事实

- 新建:`~/Library/Logs/herdr-chat-bridge.log` 里 12-26 21:08:49「新建会话:放进空间 … → terminal=t8q」,即 Mac 上建成了,没有「新建会话失败」;t8q 上的 Mods 21:08:55 才报到。推断(要看 9d519c7 的复现测试证没证实):手机立刻打开时终端还没被认成 agent,`HcChatSource.openProjected` 抛 notAnAgent。
- 队友消息在会话文件里有两种 user 行:`Another Claude session sent a message:\n<agent-message from=…` 带 isMeta 与 origin.kind=peer;`…\n<teammate-message teammate_id=…` **两样都没有**,全漏成了气泡。实时路径(Mods 的 prompt / command 门、queue、占位)不带 isMeta,两种都会漏。

## 指示条要求(与 Vela 两端统一)

- 左边缘一列短横线,一条用户说的话一条;不到 2 条不出;当前那轮更长更亮。停在底时亮最后一条,不在底时按可视范围顶上那一行所属的那句算。
- 点一条滑到那句、停在顶栏底下,离得远先跳近再走最后一段;跳过去停止跟底;减少动态效果直接到位。
- 触摸带约 28dp 宽、只占指示条的高:点一下跳最近一条;按住上下滑浮出那句开头(一行)并轻震,松手跳;横滑与带外起手不管。
- 间距 12 压到下限 6,再多只摆当前附近一段、两头 4 条渐隐,整列不超过可视区六成。
- 只列真正是用户说的话;往上翻页载进更早的就多出对应几条,列表不跳;滚动时不重组整列;与 `HistoryPager`、`TailFollow` 不打架;读屏逐条可达「跳到:…」。
- 参照(同是 Compose,别改它):`/Users/gaozimeng/Learn/mine/Vela/.worktree/message-rail-phone/android/app/src/main/kotlin/com/gaozimeng/vela/android/ui/` 的 RailMarks.kt、RailGesture.kt、MessageRail.kt。它踩过的坑:快速一划即松手时,松手回调读到重组前的旧状态会不跳,要用手势里自己记的那份。

## 剩下的

1. 收完指示条:测试、截图逐张看过、提交。`UserMarks.kt` 等若与上面要求不一致就改到一致。
2. 全量验证:`HerdrBridgeKit` 下 swift test;Android 单测与截图、spotless、assembleRelease;iOS 能编译(跑不了就说明)。
3. 按本仓库规矩评审后合回 main。评审重点:关标签页绝不能省略 id(省略会关掉 Mac 上当前那个标签页);一个标签页里有多个终端、空间里最后一个标签页(Herdr 会连空间一起关)时的文案与 confirmed;就绪等待的上限与 claude 启动即退、信任目录弹框;认队友消息按整条开头的固定结构,别误伤用户自己引用这些字样;`MainActivity.kt` 改动较大(311 行),看有没有夹带。
4. 更新 HANDOFF.md 相关段。

## 边界

- 验证关标签页、新建、置顶一律用假的 herdr-app / 假 hc,不对用户正在用的 Herdr 发会改动它的命令。t8q 是用户自己建的,别动。
- `mac/build.sh` 会替换用户在用的 app、手机安装会动他的手机:都等用户开口再做(他说「装」)。两端要一起更新,手机此刻没连 USB。
- 测试数据自己编,不把用户真实的会话内容抄进仓库;等待、轮询、后台命令都要有上限。
