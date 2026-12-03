package dev.local.herdrchat.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.BrokenImage
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Construction
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material.icons.rounded.Hub
import androidx.compose.material.icons.rounded.Image
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Psychology
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SmartToy
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.WrapText

/**
 * 图标收口（DESIGN.md 组件组织 3）：组合代码不散落 glyph 字符串；
 * 存量文字图标（✋/⋯）随 2026-11-21 会话页输入栏范式化移除/替换。
 */
object HerdrIcons {
    val Back = Icons.AutoMirrored.Filled.ArrowBack
    val Image = Icons.Rounded.Image // 图片占位框（message-model 08）
    val BrokenImage = Icons.Rounded.BrokenImage // 图片取失败
    val Send = Icons.AutoMirrored.Filled.Send

    /** 可点的行内信息件尾巴（Inbox 用量小条的 ›）与用量页额度用完的警告（session-info 03）。 */
    val Forward = Icons.AutoMirrored.Rounded.KeyboardArrowRight
    val Warning = Icons.Rounded.Warning

    /** 输入栏左端 +：呼出 / 收起命令面板（与输入 `/` 同一面板，2026-12-02）。 */
    val Add = Icons.Filled.Add

    /** 回复中的发送键变停止键（2026-11-21 真机反馈拍板）。 */
    val Stop = Icons.Filled.Stop

    // —— 主 Tab 图标（手机三 Tab 与 pad 双栏左栏胶囊行共用，02 票） ——
    val Inbox = Icons.Filled.Inbox
    val Spaces = Icons.Filled.GridView
    val Settings = Icons.Filled.Settings

    // —— 搜索框（parity-1-discover 04）：放大镜与清除钮，和工作日志的「搜索」工具图标分开 ——
    val Search = Icons.Rounded.Search
    val Clear = Icons.Rounded.Close

    // —— 会话页消息件（2026-11-28 对齐 T3 Code）：工作日志行 / 代码块 / 设置页单选 ——
    /** 工具种类图标：命令=终端 / 读取=眼睛 / 修改=铅笔 / 搜索=放大镜 / 联网=地球 /
     *  子任务=机器人 / 计划=对勾 / 提问=对话 / 技能=闪电 / 其它=扳手。 */
    val ToolCommand = Icons.Rounded.Terminal
    val ToolRead = Icons.Rounded.Visibility
    val ToolEdit = Icons.Rounded.Edit
    val ToolSearch = Icons.Rounded.Search
    val ToolWeb = Icons.Rounded.Public
    val ToolAgent = Icons.Rounded.SmartToy
    val ToolPlan = Icons.Rounded.Check
    val ToolAsk = Icons.Rounded.ChatBubble
    val ToolSkill = Icons.Rounded.Bolt
    val ToolOther = Icons.Rounded.Build

    /** 多种工具混成的组收起后的组头图标（T3：mixed → hammer）。 */
    val ToolMixed = Icons.Rounded.Construction

    /** 思考块的行头。 */
    val Thinking = Icons.Rounded.Psychology

    /** 工作日志行尾：失败标记与展开箭头（11dp，占 16dp 格）。 */
    val FailureMark = Icons.Rounded.Close
    val ExpandLess = Icons.Rounded.KeyboardArrowUp
    val ExpandMore = Icons.Rounded.KeyboardArrowDown

    /** 代码块头部栏的两个动作。 */
    val WrapLines = Icons.Rounded.WrapText
    val Copy = Icons.Outlined.ContentCopy

    /** 选中标记（设置页单选项、计划工具图标）。 */
    val Check = Icons.Rounded.Check

    // —— 会话卡片 v2 与只读终端画面（session-card-v2） ——
    /** 子会话类型图标：agent = 机器人 / 普通程序 = 终端。 */
    val SubAgent = Icons.Rounded.SmartToy
    val SubProgram = Icons.Rounded.Terminal

    /** 只读终端画面页手动刷新。 */
    val Refresh = Icons.Rounded.Refresh

    // —— 命令面板行的来源图标徽（2026-12-03） ——
    /** 命令来源图标：内置=终端 / 插件=拼图 / 技能=闪电（与工具行同一枚）/ MCP=集线器。 */
    val SourceBuiltin = Icons.Rounded.Terminal
    val SourcePlugin = Icons.Rounded.Extension
    val SourceSkill = Icons.Rounded.Bolt
    val SourceMcp = Icons.Rounded.Hub
}
