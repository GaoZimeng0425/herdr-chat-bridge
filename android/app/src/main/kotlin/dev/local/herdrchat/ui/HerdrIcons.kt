package dev.local.herdrchat.ui

/**
 * 图标收口（DESIGN.md 组件组织 3）：组合代码不散落 glyph 字符串；
 * 存量文字图标（✋/⋯）随 2026-11-21 会话页输入栏范式化移除/替换。
 *
 * 图标全在 [IconVectors]（32 枚，从 AndroidX 图标库搬进来的路径数据）。应用不依赖任何 Material 图标库
 * （2026-12-20：全量图标库要占约 24 MB 代码，material3 本身也不带图标库）。这里只管「哪个名字是哪枚」。
 */
object HerdrIcons {
    val Back = IconVectors.ArrowBack
    val Image = IconVectors.Image // 图片占位框（message-model 08）
    val BrokenImage = IconVectors.BrokenImage // 图片取失败
    val Send = IconVectors.Send

    /** 可点的行内信息件尾巴（Inbox 用量小条的 ›）与用量页额度用完的警告（session-info 03）。 */
    val Forward = IconVectors.KeyboardArrowRight
    val Warning = IconVectors.Warning

    /** 输入栏左端 +：呼出 / 收起命令面板（与输入 `/` 同一面板，2026-12-02）。 */
    val Add = IconVectors.Add

    /** 回复中的发送键变停止键（2026-11-21 真机反馈拍板）。 */
    val Stop = IconVectors.Stop

    // —— 主 Tab 图标（手机三 Tab 与 pad 双栏左栏胶囊行共用，02 票） ——
    val Inbox = IconVectors.Inbox
    val Spaces = IconVectors.GridView
    val Settings = IconVectors.Settings

    // —— 搜索框（parity-1-discover 04）：放大镜与清除钮，和工作日志的「搜索」工具图标分开 ——
    val Search = IconVectors.Search
    val Clear = IconVectors.Close

    // —— 会话页消息件（2026-11-28 对齐 T3 Code）：工作日志行 / 代码块 / 设置页单选 ——
    /** 工具种类图标：命令=终端 / 读取=眼睛 / 修改=铅笔 / 搜索=放大镜 / 联网=地球 /
     *  子任务=机器人 / 计划=对勾 / 提问=对话 / 技能=闪电 / 其它=扳手。 */
    val ToolCommand = IconVectors.Terminal
    val ToolRead = IconVectors.Visibility
    val ToolEdit = IconVectors.Edit
    val ToolSearch = IconVectors.Search
    val ToolWeb = IconVectors.Public
    val ToolAgent = IconVectors.SmartToy
    val ToolPlan = IconVectors.Check
    val ToolAsk = IconVectors.ChatBubble
    val ToolSkill = IconVectors.Bolt
    val ToolOther = IconVectors.Build

    /** 多种工具混成的组收起后的组头图标（T3：mixed → hammer）。 */
    val ToolMixed = IconVectors.Construction

    /** 思考块的行头。 */
    val Thinking = IconVectors.Psychology

    /** 工作日志行尾：失败标记与展开箭头（11dp，占 16dp 格）。 */
    val FailureMark = IconVectors.Close
    val ExpandLess = IconVectors.KeyboardArrowUp
    val ExpandMore = IconVectors.KeyboardArrowDown

    /** 代码块头部栏的两个动作。 */
    val WrapLines = IconVectors.WrapText
    val Copy = IconVectors.ContentCopy

    /** 选中标记（设置页单选项、计划工具图标）。 */
    val Check = IconVectors.Check

    // —— 会话卡片 v2 与只读终端画面（session-card-v2） ——
    /** 子会话类型图标：agent = 机器人 / 普通程序 = 终端。 */
    val SubAgent = IconVectors.SmartToy
    val SubProgram = IconVectors.Terminal

    /** 只读终端画面页手动刷新。 */
    val Refresh = IconVectors.Refresh

    /** 会话页「跳到底部」浮动钮（moshi-parity 02）。 */
    val JumpToBottom = IconVectors.VerticalAlignBottom

    /** 选文件夹（folder-picker）。 */
    val Folder = IconVectors.Folder

    // —— 命令面板行的来源图标徽（2026-12-03） ——
    /** 命令来源图标：内置=终端 / 插件=拼图 / 技能=闪电（与工具行同一枚）/ MCP=集线器。 */
    val SourceBuiltin = IconVectors.Terminal
    val SourcePlugin = IconVectors.Extension
    val SourceSkill = IconVectors.Bolt
    val SourceMcp = IconVectors.Hub
}
