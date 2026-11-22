# 06: MCP 标识——providerExecuted 透传 + 工具行 MCP 小签

**What to build:** MCP 工具调用现在能进工具簇但无标识（组头兜底「工具 ×N」、展开裸名，
不点开认不出是 MCP）。判据已实锤（2026-11-22 本会话 DB）：MCP 工具 part 带
`metadata.providerExecuted: true`（`analyze_image` 等），内置工具（Bash/Read/Agent/…）
无此标记；ZCode DB 工具名是裸名（无 mcp__ 前缀）。ZCode Desktop 的 "MCP server"
标签对应物。

1. **proto**（additive，与 05 的 proto 改动建议同 commit 铺一次生成）：ChatToolCall 加
   `optional bool provider_executed`。
2. **产出**：`ZcodeView.toolCall()` 读 `metadata.providerExecuted` 透传（zcode 领地
   敏感文件，开工前对时）；Claude 侧无此概念（jsonl 的 MCP 工具名自带 mcp__ 前缀，
   Normalize 可选按前缀推断——**先不做**，Claude 的 MCP 工具名裸看可辨，勿双源硬配）。
3. **Android UI**：`Part.Tool` 加 providerExecuted: Boolean=false；工具簇展开行 name
   左侧加「MCP」描边小签（Tag 同形、C.T3 弱化，不另开新件形态）；组头**不掺 MCP
   字样**（保持动词统计/「工具 ×N」兜底语义稳定）。

**Blocked by:** 无（可与 05 并行；proto 建议合 commit）

**Status:** done（2026-11-22，merge 含 d262048；两轴评审返修后过——05+06 一个实施单元、proto 生成码同 commit。真机眼验：思考卡三态/点开保持/MCP 签/块间距均匀，装机后看）

- [ ] 展开 analyze_image 行见「MCP」小签、Bash/Read 行无
- [ ] 组头不变（动词统计/兜底，无 MCP 字样）
- [ ] proto 三端同 commit；ZcodeView 透传带单测（fixture part 含/不含 metadata 两形）
