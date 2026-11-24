# 01: ZCode 写路径 spike——app-server 凭据继承 + 协议形状 + 活会话并发安全

**What to build:** throwaway 侦察 harness（不进产品码，放 /tmp 或 .scratch 下临时目录），对 Desktop 内置 CLI（`/Applications/ZCode.app/Contents/Resources/glm/zcode.cjs`，先加载 herdr-core skill 的规矩不适用——这是 ZCode 不是 hc）回答三个决定后续路线的问题：

1. **凭据继承**：Desktop 常驻登录的前提下，外部 spawn 的 `zcode app-server`（或 `-p`）能不能拿到账号/模型（feedback#907 说纯 headless 报 "Select a model"——验证本机 Desktop 在跑时是否不同）。
2. **协议形状**：`app-server` stdio 的帧协议（NDJSON？方法名？resume/send/interrupt/流式输出的负载形状），以及 `-p --resume <sessionId> --output-format stream-json` 的输出格式——两个都要采样存档。
3. **活会话并发安全**：对「另一个进程正在驱动」的会话做 resume/写，是被拒、排队、还是双写冲突。**实验必须用自建测试会话**（spike 自己起一个会话保持活，再从第二个进程 resume 它），绝不动 Desktop 上的真实会话。

**Blocked by:** 无（可立即开工；与 swift-grpc-bridge 迁移并行无冲突，不碰产品码）

**Status:** wontfix（2026-11-24，zcode 整体放弃：无法实现与 web 端一致的体验）

- [x] 三问各有明确结论（可行/不可行/条件可行），附最小复现命令与输出片段（token/密钥/对话内容打码）——见 spec.md「Spike 01 结论」与 samples/01、04
- [x] 协议帧样例入档（方法名 + 负载形状，够写 provider 的程度）——samples/02（-p json/stream-json）、samples/03（app-server 全方法表+时序）
- [x] 结论写回 `.scratch/zcode-agent/spec.md` Further Notes，并标注两个决策联动开关的状态：Q3 降级开关 = **完整远程确认（不降级）**、Q6 插话二期开关 = **有保留放行（排队机制现成，重叠窗口存在）**
- [x] 若凭据继承失败：per-turn `-p --resume` 退路的实测结论一并给出——默认确实失败（feedback#907 复现）；四 env 配方下 `-p` 完整可用（真实模型回合成功）；app-server 对账号模型不可用（注册表 fail-closed，samples/01）
