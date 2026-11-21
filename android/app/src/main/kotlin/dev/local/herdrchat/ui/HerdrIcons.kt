package dev.local.herdrchat.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.PanTool

/**
 * 图标收口（DESIGN.md 组件组织 3）：组合代码不散落 glyph 字符串；
 * 存量文字图标（✋/⋯）随 2026-11-21 会话页头部单行化迁入。
 */
object HerdrIcons {
    val Back = Icons.AutoMirrored.Filled.ArrowBack
    val Send = Icons.AutoMirrored.Filled.Send

    /** 打断正在跑的会话（举手即停）。 */
    val Interrupt = Icons.Filled.PanTool
    val More = Icons.Filled.MoreHoriz
}
