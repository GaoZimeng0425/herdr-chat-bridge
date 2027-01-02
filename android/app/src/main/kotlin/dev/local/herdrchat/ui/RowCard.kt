package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** 行卡片的外壳（RowCard、SessionCard 与它们的骨架共用）：外距、16 圆角、Surf 底；clip 先于 background / clickable（总规矩 7）。 */
internal fun Modifier.rowCardShell(): Modifier = this
    .fillMaxWidth()
    .padding(horizontal = 16.dp, vertical = 3.dp)
    .clip(S.rowCard)
    .background(C.Surf, S.rowCard)

/**
 * 统一行卡片（Spaces 空间行 / 通用列表行）：
 * Surf 底 + 16 圆角 + 36dp 方圆角头像；dim=置灰（空空间）。
 */
@Composable
fun RowCard(
    avatarText: String,
    onClick: () -> Unit,
    dim: Boolean = false,
    avatarColor: Color? = null,
    trailing: (@Composable () -> Unit)? = null,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    Row(
        Modifier
            .rowCardShell()
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(13.dp),
    ) {
        Box(Modifier.size(36.dp).background(avatarColor ?: C.Surf2, S.avatar), contentAlignment = Alignment.Center) {
            Text(
                avatarText.take(1).uppercase().ifBlank { "·" },
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (avatarColor != null) {
                    C.T1 // 身份色上的白字 = text-primary（DESIGN.md 总规矩 6）
                } else if (dim) {
                    C.T3
                } else {
                    C.T2
                },
            )
        }
        Column(Modifier.weight(1f), content = content)
        trailing?.invoke()
    }
}
