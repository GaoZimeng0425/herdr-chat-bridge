package dev.local.herdrchat.ui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Add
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
}
