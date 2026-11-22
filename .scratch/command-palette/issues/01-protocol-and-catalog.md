# 01: 命令清单协议与 bridge 清单源

**What to build:** 命令面板的数据链：proto 新增 `CommandsService.List` unary + bridge 侧
两源清单实现。spec 决策 1/2/7（`.scratch/command-palette/spec.md`）。

- proto（走 AGENTS.md 新规）：`HerdrBridgeKit/Protos/bridge/v1/bridge.proto` 加
  `CommandsService.List {source: Source, workspace_path: string?}` →
  `{commands: [{name, description, scope: string?}]}`（additive）；改完跑
  `zsh HerdrBridgeKit/scripts/gen-proto.sh swift`，生成码+三端同 commit。
- **Claude 扫描器**（易碎解析，独立模块+测试，未知格式跳过不报错）：扫
  workspace 相对的 `.claude/skills/*/SKILL.md`、`.claude/commands/*.md`、
  `.agents/skills/*/SKILL.md` + 用户级 `~/.claude/skills/`、`~/.claude/commands/`、
  `~/.agents/skills/`；frontmatter 解析 name+description（缺 name 用目录/文件名兜底，
  description 可空）；同名去重（深路径优先项目级 > 用户级）。
- **ZCode 清单**：复用 zcode 04 写路径的四 env 配方基建 spawn
  `zcode skills list --json`（cwd=workspace_path）；JSON 形状采样见
  `.scratch/zcode-agent/samples/06`；解析失败/超时（deadline 快败）→ 返回错误（不吞成空
  清单，UI 要能显示失败重试）。
- **缓存**：per (source, workspace) TTL 60s 内存缓存；目录扫描与 spawn 同一策略。
- 测试：扫描器 fixture 目录单测（正常/缺 frontmatter/坏 frontmatter/同名去重/混合
  项目+用户级）；ZCode 侧假子进程脚本回放录制的 JSON（照 test/hc→zcode 假子进程先例）；
  loopback 契约测试（List 两源各一例 + 缓存命中不重复 spawn）。

**Blocked by:** 无

**Status:** done（2026-11-23，merge 23ecd61；两轴 APPROVED @e98f7ba+2ebc16a，Spec P2 已返修）

- [x] proto + 生成码 + 三端同 commit；`swift test` 全绿（含 loopback 两源契约）——
  merge 23ecd61（e98f7ba 实现 + 2ebc16a P2 返修）；新增 38 测试全绿，存量
  ChatHub/HcClient 偶发 flake 与 main 基线一致（09 票已知，非本票回归）
- [x] 扫描器单测全绿（含坏格式跳过、同名去重、项目>用户优先）——fixture 树 7 条
  （仓内 `Tests/HerdrBridgeKitTests/Fixtures/claude-skills/`，缺失大声死）
- [x] ZCode 假子进程测试：JSON 回放解析、超时/非零退出返回明确错误——8 条含
  argv+四 env 配方断言、128KB 超管道缓冲排干回归、workspace 不存在 INVALID_ARGUMENT
- [x] 缓存：TTL 内重复 List 不重复扫描/spawn（测试断言）——CommandCatalog 单测 5 条
  （命中/过期/失败不缓存/并发合并/nil==空串同 key）+ loopback 缓存吸收
- [x] 真机（或 loopback+adb）拉一次两端清单，条目数与 name 抽查对得上磁盘实况——
  机器侧 live 测试（`CMDPAL_LIVE=1`）双源对账：Claude 59 条（project 39/user 20，
  worktree 只含跟踪文件所致）、ZCode 89 条（39/39/11，真凭据四 env spawn 走通）；
  手机侧无 01 消费入口（UI 在 02 票），装机后随 02 真机验收一起过
