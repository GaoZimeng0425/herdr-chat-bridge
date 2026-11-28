package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/**
 * 统一行卡片（Inbox 会话行 / Spaces 空间行共用）：
 * Surf 底 + 16 圆角 + 36dp 方圆角头像；dim=置灰（空空间）；
 * unread=头像右上角一枚未读白点（parity-1-discover 01，DESIGN.md spacing unread-dot）。
 */
@Composable
fun RowCard(
    avatarText: String,
    onClick: () -> Unit,
    dim: Boolean = false,
    avatarColor: Color? = null,
    unread: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
    content: @Composable androidx.compose.foundation.layout.ColumnScope.() -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp)
            .clip(S.rowCard) // 总规矩 7：clip 先于 background/clickable——反馈裁进 16dp 圆角
            .background(C.Surf, S.rowCard)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(13.dp),
    ) {
        Box(Modifier.size(36.dp).background(avatarColor ?: C.Surf2, RoundedCornerShape(12.dp)), contentAlignment = Alignment.Center) {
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
            if (unread) {
                // 未读白点：挂在头像右上角、探出 2dp，text-primary 白——不占状态色（总规矩 5），右侧状态点照旧
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = S.unreadDotOverhang, y = -S.unreadDotOverhang)
                        .size(S.unreadDot)
                        .background(C.T1, CircleShape)
                        .semantics { contentDescription = "未读" },
                )
            }
        }
        Column(Modifier.weight(1f), content = content)
        trailing?.invoke()
    }
}
