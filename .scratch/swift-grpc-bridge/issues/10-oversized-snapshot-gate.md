# 10: 大快照（9MB）在满载下撞 Open 首事件闸门

**What to investigate:** `RecoveryDisciplineTests.oversizedSnapshotPassesThrough` 在高负载
（load ~90+）下间歇红：9MB 会话快照在测试配置的 2s `openFirstEventTimeout` 内传不完
→ `OpenSessionTimeout` → 首开失败抛给调用方 → 快照永不到达。纯 CPU 受限（debug 构建
protobuf 编解码 9MB），不是事件序竞态。

**证据（09 票 A/B，同 60 个 CPU 空转进程，load ~95–107）：** 新客户端 1/10 红、09 票之前的
旧客户端 4/10 红——原本就有，非 09 票引入；负载冲到 ~150+ 时 7/10 红。

**需拍板：** 二选一或别的——
- 测试侧：该用例单独用贴近生产的闸门（生产默认 15s），承认它测的是「32MiB 收向上限」而非时效；
- 产品侧：闸门语义改为「首字节/流已建立」而非「首事件解码完」，大快照不被慢传输判死。

**Blocked by:** 无

**Status:** needs-triage

## Comments

- 2026-11-24 由 09 票收尾时立票（A/B 记录见 09 工单 Comments）。
