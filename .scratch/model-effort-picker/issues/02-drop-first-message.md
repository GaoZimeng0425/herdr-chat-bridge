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
