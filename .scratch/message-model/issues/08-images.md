# 08: 图片

**What to build:** 新路下 Claude 看过的截图、你粘贴给 Claude 的图片都能在对话里看到；滑到时才加载，没加载好时有占位框、列表不跳。

来源：`.scratch/message-model/spec.md`（决定依据见 `findings.md` 第六节）。

**Blocked by:** 07

**Touches:** Mods（图片机械省略并标明）；投影层（图片引用）；协议（按引用取图）；bridge 从会话文件读图；手机图片占位与按需加载

**Status:** done（2026-12-03 合并 main 并部署；用户 Pad 真机验收通过（2026-12-03））

- [x] 列表里只放图片引用（哪一行、第几张、大小、格式），打开会话的整串不含图片数据。图片的两种位置（01 实测）：你粘贴的在 prompt 门用户行的顶层块（`[text "[Image #1]…", image]`）；工具看的在 Code Mode 下是 **Poll 的 tool_result 内层块**（`[text, image]`），Read 的合成结果是空串——引用要能写成「行 `uuid` + 块下标（+ tool_result 内层下标）」。体积参考：375 KB 的 PNG 在事件里 base64 约 50 万字，粘贴的一张约 57 万字
- [x] 新增按引用取图的请求，bridge 从会话文件读出发送；引用失效（会话换号等）有明确的失败
- [x] 手机：占位框 → 滑到时加载 → 显示；大小与列表布局稳定
- [x] 截图基线：图片占位与加载后
- [x] 主缝测试覆盖引用与取图；全量测试全绿
## 实施记录（2026-12-03）

- 提交：`569a33c` feat（proto `ImageProjected` + `ImageRef` / `Part.image` / `ProjectedUser.images`；bridge 投影出引用、`ProjectedImageSource` 按引用读文件；Android 固定框 + 全屏）、`d7d2653` 评审返修。
- **Mods 没改、不升版本**：03 起 Mods 就把图片 `data` 省掉、留 `omitted:true, length`（原 base64 长度）；投影层按 `data` 的长度或 `length` 算大小（base64 长度 × 3 / 4，约略值），两路引用相同，一致性性质测试加了 `session-images` 夹具。
- 引用 = 行 uuid + 块下标 + 可选内层下标（工具结果 content 里的下标）+ 格式 + 约略字节数。你粘贴的图挂在你那句话上（`ProjectedUser.images`）；工具看的图（Code Mode 下 Poll 结果里一层、普通 Read 结果里）**各自一条只有图的 AI 条目**（id = 工具结果那一行的 uuid），接在那次工具调用之后——工具卡上不挂图。带图的工具结果行即使配不上工具调用也出这一条（有意的：图本身就是要看的内容）。
- 取图：打开会话那次整读时记下带图行的字节位置；之后实时来的行从打开时的末尾往后找。按位置读到的行要核对 uuid，对不上（文件被改写）不认、明确失败，绝不给出别的图。失败码：没开着的新路流 / 那一行那一块不在 → FAILED_PRECONDITION `image_unavailable`；文件读不了 → UNAVAILABLE `read_transcript_failed`；未知终端 NOT_FOUND。
- 手机（用户拍板：固定框 + 点开全屏）：280×200dp 固定框（DESIGN.md `chat-image`），占位 = 图标 + 「格式 · 大小」，取到 = 等比放进框，失败 = 「图片加载失败 · 点按重试」；三态同大小，列表不跳。图片框进入组合才取（= 滑到才取），同一张同时只取一次；点开全屏（`image-viewer`）双指缩放 1–5 倍、点一下或返回收起。解码长边压到 2048，**一个会话页最多留 24 张解码好的图**，超了放掉最早取到的、滑回去再取（评审返修）。
- 有意不做 / 留着：手机不分「会话已换号」与「那一行还没写进文件」两种失败（同一个码，后者重试会好，前者重开会话）；实时新图每次取都从打开时的末尾扫，不记找到的位置（流开得久、新图多时会慢，先不做）。
- 测试：`ProjectedImagesTests`（打开只给引用不给数据、按引用取回原始字节、实时行引用相同且写进文件后取得到、错引用 / 换号 / 改写文件 → image_unavailable、未知终端 NOT_FOUND）、一致性夹具、`ChatScreenImagesTest`（滑到才取、占位与取到同大小、失败重试、全屏）、`ChatImagesTest`（留存上限）、映射与分段测试、截图基线 `ChatImagesPreview`（占位 / 取到 / 失败）。变异：Swift 5 个（含「不核 uuid」）、Android 6 个全杀。swift test 447 项、Android testDebugUnitTest 全绿；iOS 编译过。
- 评审：两轴均 APPROVE-WITH-NITS，返修了内存上限、ChatScreen 整段缩进（改为显式传 `ChatImages`）、KDoc 错位、改写文件测试、去重与命名。
