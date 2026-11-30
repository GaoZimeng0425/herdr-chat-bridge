# 01: 协议铺路——`live` 事件与「Mods 已报到」

**What to build:** 手机与 bridge 之间的协议加上「实时」这一类事件，以及快照里的「Mods 是否已为这条会话报到」。这一张不改任何行为：三端照旧工作，只是都认识新字段；旧客户端（iPhone）收到新事件会安静地跳过。字段与语义见规格「协议增量」。

**Blocked by:** 00（前提核实后协议才定稿）

**Touches:** 协议定义与生成码（三端同一个 commit）；iOS 与 Android 事件映射层对未知事件的处理；契约测试（内存假数据源 → 进程内 bridge → 客户端）。

**Status:** ready-for-agent

- [ ] 快照带 `mods_connected`；`ChatEvent` 新增 `live`，内含规格列的六种（started / delta / commit / drop / turn_done / mods_state），字段编号不与既有冲突。
- [ ] 改协议 → 重新生成 → 三端同一个 commit；Android 构建通过，iOS 共用库与 app 编译通过。
- [ ] 契约测试：内存假数据源发出每一种 `live` 事件，Android 与 iOS 的映射层各自的结果符合规格（Android 全部映射；iOS 跳过且不抛错）。
- [ ] 协议头部注释写清新事件的语义与顺序保证（同一条流上按产出顺序到达；`commit` 排在它取代的临时块之后）。
- [ ] proto 头部的状态码表补 `read_transcript_failed`（`UNAVAILABLE`：打开会话时会话文件打不开、或读到一半失败；
      票 08 已经在发这个状态，只是头部注释还没写）。
- [ ] 既有测试全绿；新测试做过变异验证（去掉一个映射分支必须变红）。

## Comments
