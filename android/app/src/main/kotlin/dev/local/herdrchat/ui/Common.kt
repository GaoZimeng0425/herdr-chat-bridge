package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C

// —— 通用 UI 小组件（各屏共用，样式单点） ——

/** 页面大标题（Inbox/Spaces/设置）。 */
@Composable
fun ScreenHeader(title: String, trailing: (@Composable () -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
        trailing?.invoke()
    }
}

/** 分组小标题（列表分组/设置分区共用，统一间距）。 */
@Composable
fun SectionHeader(title: String) {
    Text(
        title,
        fontSize = 11.5.sp,
        color = C.T3,
        modifier = Modifier.padding(start = 34.dp, top = 18.dp, bottom = 8.dp),
    )
}

/** 状态小点 + 文案（会话行右侧/会话页顶栏/连接状态共用）。 */
@Composable
fun DotLabel(color: Color, text: String, dotSize: Int = 7) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(dotSize.dp).background(color, RoundedCornerShape(50)))
        Text("  $text", fontSize = 11.sp, color = C.T2)
    }
}

/** 描边小签（helpers / 看板分类）。 */
@Composable
fun Tag(text: String) {
    Text(
        text,
        fontSize = 10.5.sp,
        color = C.T2,
        modifier = Modifier
            .border(1.dp, Color(0xFF303036), RoundedCornerShape(7.dp))
            .padding(horizontal = 6.dp, vertical = 1.dp),
    )
}

/**
 * 来源小签（DESIGN.md source-badge，zcode 06 票）：会话来源的可辨标识，
 * Tag 同形、纯文本区分（ZCode / Claude），不引新色。
 */
@Composable
fun SourceBadge(source: String) {
    Tag(if (source == "zcode") "ZCode" else "Claude")
}

/** 空态占位。 */
@Composable
fun EmptyState(text: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(text, fontSize = 13.sp, color = C.T2)
        }
    }
}

// —— space 身份色（DESIGN.md identity-palette，同名稳定） ——

private val IdentityPalette = listOf(
    Color(0xFF2E6E7E),
    Color(0xFF3D5A99),
    Color(0xFF3E7D4E),
    Color(0xFF8C5A2E),
    Color(0xFF8C4A6B),
    Color(0xFF6B4A8C),
    Color(0xFF994A44),
    Color(0xFF6E7A2E),
)

fun spaceIdentityColor(spaceName: String): Color =
    IdentityPalette[spaceName.sumOf { it.code } % IdentityPalette.size]

// —— 状态与时间的共享映射 ——

fun stateShort(state: String?): String = when (state) {
    "working" -> "回复中"
    "idle" -> "空闲"
    "done" -> "完成"
    "blocked" -> "待确认"
    "error" -> "出错"
    else -> "—"
}

fun stateColor(state: String?): Color = when (state) {
    "working" -> C.Tint
    "idle", "done" -> C.Ok
    "blocked", "error" -> C.Warn
    else -> C.T3
}

fun relTime(ms: Long): String {
    if (ms <= 0) return ""
    val diff = System.currentTimeMillis() - ms
    return when {
        diff < 60_000 -> "刚刚"
        diff < 3_600_000 -> "${diff / 60_000} 分钟前"
        diff < 86_400_000 -> "${diff / 3_600_000} 小时前"
        else -> "${diff / 86_400_000} 天前"
    }
}
