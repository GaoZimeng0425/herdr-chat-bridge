package dev.local.herdrchat.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Inbox
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.filled.Stop

/**
 * 图标收口（DESIGN.md 组件组织 3）：组合代码不散落 glyph 字符串；
 * 存量文字图标（✋/⋯）随 2026-11-21 会话页输入栏范式化移除/替换。
 */
object HerdrIcons {
    val Back = Icons.AutoMirrored.Filled.ArrowBack
    val Send = Icons.AutoMirrored.Filled.Send

    /** 输入栏左端 +（附件/贴图，二期占位）。 */
    val Add = Icons.Filled.Add

    /** 回复中的发送键变停止键（2026-11-21 真机反馈拍板）。 */
    val Stop = Icons.Filled.Stop

    /** 面板已收藏标记（cmdpal 02 票；长按切换）。 */
    val Star = Icons.Filled.Star

    // —— 主 Tab 图标（手机三 Tab 与 pad 双栏左栏胶囊行共用，02 票） ——
    val Inbox = Icons.Filled.Inbox
    val Spaces = Icons.Filled.GridView
    val Settings = Icons.Filled.Settings
}
