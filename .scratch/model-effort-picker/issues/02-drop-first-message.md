# 02: 新建面板删掉「第一句」

**What to build:** 新建会话的面板里不再有「第一句」输入框；建好后直接进会话，在会话里说第一句。面板不加模型和 effort。

来源：`.scratch/model-effort-picker/spec.md`（「新建会话」）；术语见 `GLOSSARY.md`「新建会话」。

**Blocked by:** None (can start immediately)

**Touches:** 协议的新建请求（去掉第一句字段）；Agents 服务与新建会话的下游；新建面板；`DESIGN.md` 的 `create-session-sheet`；技术方案相应小节。

**Status:** ready-for-agent

- [ ] 面板没有「第一句」；放进哪、目录、空间名、创建键的行为不变
- [ ] 协议删掉该字段，编号与名字都 `reserved`，不复用；头部注释跟着改；Swift 产物重生成入库；三端同一个提交，iOS 能编译
- [ ] 旧手机带着第一句来请求时：忽略它，会话照建，不报错
- [ ] 启动命令仍恒为 `claude`，不带任何参数；交给 Herdr 的 JSON 里不再有第一句
- [ ] 只为第一句存在的代码与测试一并删掉；别处用到的同名概念（回复耗时等）先查清再动
- [ ] 测试：更新新建会话的回环测试与面板行为测试；不为删掉的输入框加测试
- [ ] 真机眼验留用户：新建一条会话

## Comments

实现结论(2027-01-02,分支 feature/me-02-drop-first):

1. 面板没有「第一句」:已做。放进哪、目录、空间名、创建键没改;面板行为测试通过。画面未真机看。
2. 协议删字段:已做。3 号与 `first_message` 已 `reserved`,头部注释改了,Swift 产物重生成入库,三端同一提交。iOS `xcodebuild`(generic/iOS,不签名)BUILD SUCCEEDED。
3. 旧手机带第一句来:已做。回环测试用原始字节带 3 号字段(含超过旧上限的 20001 字),会话照建、不报错、不进下游与日志;先红后绿。
4. 启动命令与 JSON:已做。仍是 `argv: ["claude"]`,不再发 `task`。
5. 删代码与测试:已做。另删 `GhostField` 的 `singleLine` 参数(只有第一句用过多行)。`Segments.firstMessageId`(工具组时间签的锚)是同名无关概念,没动。
6. 测试:回环、`HerdrAppSessionCreatorTests`、Android `SessionCreationTest` 与面板行为测试、`spotlessCheck` 通过;全量没跑。`HerdrAppSessionCreatorTests` 的两条超时用例并行跑时稳定红(假程序 1.5 秒内没写出记账文件),`--no-parallel` 跑 10/10 通过;推断是刚写出的脚本首次执行被系统扫描拖慢,本票没改超时逻辑,也没在基线上对照。
7. 真机眼验:未做,留用户(新建一条会话)。
