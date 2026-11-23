# Spec: 移除 zcode 来源支持

Status: done（2026-11-23，merge 1854084；两轴 APPROVED @fe4d322+057fca5+b8db2b2+3e10850。build.sh 已重部署；新 APK 已构建待手机回连装机）

**决策记录**：ZCode 无法在手机端审批（05 票 mini-spike 终审：代答三路全死，tool_usage 只是观测镜像、无本地宿主应答 API、Desktop 内嵌进程不对外）——没法审批=手机侧只有围观价值。用户 2026-11-23 真机体验后拍板：「把 ZCode 相关代码全部都删除，没法审批就等于没有任何用处，还不如没有」。

**范围**（从叶到根，每步编译测试）：
1. Swift：删 8 源（ZcodeCredentials/Db/Models/Poller/SkillLister/Source/View/Writer）+ 11 测试 + fixtures（fake_zcode_cli.py 等）；MultiSource 复合层退出（BridgeRuntime 直连 Claude 源）；cmdpal 的 SystemCommandLister 退化为 Claude 单源
2. proto：Source 枚举/Agent.source 等 zcode 面删除，gen-proto 重生成，三端同 commit
3. Android：source 映射/SourceBadge/isZcode 分支/只通知卡变体/置灰门控全删；DESIGN.md zcode 条目
4. iOS：07 票 zcode 呈现回退
5. 文档：AGENTS.md 首句/HANDOFF/GLOSSARY（来源、只通知词条删；活会话改纯 Claude）/.scratch/zcode-agent/spec.md 顶部加移除标注（工单保留作历史）
6. 部署：build.sh 重部署 + 新 APK 装机

**Out of scope**：queued 排队字段（Claude 通用）；ClaudeSkillScanner/cmdpal Claude 侧。

**回滚钩子**：将来 ZCode 官方开放本地应答面，git 历史里全套实现可捞（票 05 终审记录了换挂点路径）。
