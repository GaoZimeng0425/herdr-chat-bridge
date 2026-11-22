package dev.local.herdrchat.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C

// —— 通用 UI 小组件（各屏共用，样式单点） ——

/**
 * 列表上下缘渐隐（android-pad 03 票收编标准件；spike/pad-proto 53916bd 已验证）：
 * 真 alpha mask——Offscreen 合成 + DstIn，等价 CSS mask-image 线性渐变，不依赖背景色
 * （比 chips 行的「叠背景色渐变」手法通用）。刻度=DESIGN.md token 列表渐隐
 * top 20dp / bottom 28dp；内容高度不超两段 fade 之和时不处理（短列表不整段透明）。
 */
fun Modifier.fadingEdges(top: Dp = 20.dp, bottom: Dp = 28.dp): Modifier =
    graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            val t = top.toPx()
            val b = bottom.toPx()
            drawContent()
            if (size.height > t + b) {
                drawRect(
                    brush = Brush.verticalGradient(
                        0f to Color.Transparent,
                        t / size.height to Color.Black,
                        1f - b / size.height to Color.Black,
                        1f to Color.Transparent,
                    ),
                    blendMode = BlendMode.DstIn,
                )
            }
        }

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

/** 描边小签（helpers / 看板分类 / 排队小标）。 */
@Composable
fun Tag(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        fontSize = 10.5.sp,
        color = C.T2,
        modifier = modifier
            .border(1.dp, Color(0xFF303036), RoundedCornerShape(7.dp))
            .padding(horizontal = 6.dp, vertical = 1.dp),
    )
}

/**
 * 来源胶囊（DESIGN.md source-badge，zcode 06 票）：品牌色胶囊 + 真 logo 矢量
 * 复刻 + 名称——Claude 赤陶橙底（Anthropic 星芒标）、ZCode 深灰底（倒角 Z 标）。
 * 识别实体的身份色，非状态色（总规矩 6 同族）。
 */
@Composable
fun SourceBadge(source: String) {
    val zcode = source == "zcode"
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
        modifier = Modifier
            .background(
                if (zcode) C.ZcodeBadge else C.ClaudeBadge,
                RoundedCornerShape(50),
            )
            .padding(horizontal = 6.dp, vertical = 2.dp),
    ) {
        HarnessMark(source)
        Text(
            if (zcode) "ZCode" else "Claude",
            fontSize = 9.5.sp,
            fontWeight = FontWeight.Medium,
            color = if (zcode) C.OnZcodeBadge else C.OnClaudeBadge,
        )
    }
}

/**
 * harness 标记的分发单点（新来源只在这里加分支，调用方不写 if/else）。
 */
@Composable
fun HarnessMark(source: String) {
    when (source) {
        "zcode" -> ZcodeMark()
        else -> ClaudeMark()
    }
}

/** ZCode 品牌标：白 Z（直边倒角风格，照 app 图标矢量复刻，10dp 观感）。 */
@Composable
private fun ZcodeMark() {
    Canvas(Modifier.size(10.dp)) {
        val w = size.width
        val path = Path().apply {
            moveTo(0.12f * w, 0.15f * w)
            lineTo(0.88f * w, 0.15f * w)
            lineTo(0.88f * w, 0.32f * w)
            lineTo(0.46f * w, 0.68f * w)
            lineTo(0.88f * w, 0.68f * w)
            lineTo(0.88f * w, 0.85f * w)
            lineTo(0.12f * w, 0.85f * w)
            lineTo(0.12f * w, 0.68f * w)
            lineTo(0.54f * w, 0.32f * w)
            lineTo(0.12f * w, 0.32f * w)
            close()
        }
        drawPath(path, C.OnZcodeBadge)
    }
}

/** Claude 品牌标：Anthropic 星芒（12 辐条长短相间，10dp 观感）。 */
@Composable
private fun ClaudeMark() {
    Canvas(Modifier.size(10.dp)) {
        val c = center
        val long = size.minDimension * 0.5f
        val short = size.minDimension * 0.36f
        repeat(12) { i ->
            val inward = i % 2 == 0
            val r = if (inward) short else long
            rotate(degrees = i * 30f, pivot = c) {
                drawLine(
                    color = C.OnClaudeBadge,
                    start = c,
                    end = Offset(c.x + r, c.y),
                    strokeWidth = 1.1.dp.toPx(),
                    cap = StrokeCap.Round,
                )
            }
        }
    }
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
