package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.chrisbanes.haze.HazeState
import dev.local.herdrchat.chat.AgentKind
import dev.local.herdrchat.chat.ContextTone
import dev.local.herdrchat.chat.ContextUsage
import dev.local.herdrchat.chat.SessionStatus
import dev.local.herdrchat.chat.UsageBrief
import dev.local.herdrchat.chat.usageBriefsFor
import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.ui.UsageBar
import dev.local.herdrchat.ui.blockTouches
import dev.local.herdrchat.ui.frosted
import dev.local.herdrchat.ui.rememberTickingNow
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlin.math.roundToInt

/**
 * 会话页接的是这个：贴在输入框下沿的一块稍窄的托盘，和输入框是一体的——键盘起落时不收起（2027-01-02 用户定：
 * 收起再出现会让输入框上下晃）。额度随本地钟重算（过了重置时刻自己翻成 0%，不向 bridge 取数）。
 * 额度是 Claude 账户的，别的 agent 不显示。钟在这里读，不带着整个会话页重组。
 */
@Composable
fun ComposerStatus(status: SessionStatus?, usage: AccountUsage?, haze: HazeState, onClick: () -> Unit) {
    val quotas = if (status?.kind == AgentKind.ClaudeCode) {
        usageBriefsFor(usage, rememberTickingNow(QUOTA_REFRESH_MS, System::currentTimeMillis))
    } else {
        emptyList()
    }
    ComposerStatusLine(status, quotas, onClick, backdrop = Modifier.frosted(haze, S.composerTray).trayOutline().blockTouches())
}

private const val QUOTA_REFRESH_MS = 30_000L

/**
 * 输入框下面的状态行（DESIGN.md `composer-status`）：左边模型 · effort · 上下文用量短条与百分比，右边账户额度
 * （[quotas]，用到 80% 起标红）。缺哪项不显示哪项，一项都没有时整行不出。点它打开会话信息抽屉。
 * 放不下时先省略模型名，其余按内容定宽。
 */
@Composable
fun ComposerStatusLine(
    status: SessionStatus?,
    quotas: List<UsageBrief>,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    /** 字底下垫的东西：会话页垫一块磨砂托盘，免得和滚过的消息混在一起。 */
    backdrop: Modifier = Modifier,
) {
    val usage = status?.usage
    if (status?.model.isNullOrEmpty() && status?.effort.isNullOrEmpty() && usage == null && quotas.isEmpty()) return
    Row(
        modifier
            .fillMaxWidth()
            .padding(horizontal = S.composerStatusSide)
            .then(backdrop)
            .clip(S.composerTray)
            .clickable(onClickLabel = "会话信息", onClick = onClick)
            .padding(horizontal = S.composerStatusPadX, vertical = S.composerStatusPadY)
            .testTag(COMPOSER_STATUS_TAG),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.composerStatusGap),
    ) {
        Row(
            Modifier.weight(1f),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(S.composerStatusGap),
        ) {
            status?.model?.takeIf { it.isNotEmpty() }?.let { StatusText(it, Modifier.weight(1f, fill = false)) }
            status?.effort?.takeIf { it.isNotEmpty() }?.let { StatusText(it) }
            if (usage != null) {
                // 读屏在条上念「上下文已用 N%」；旁边写的百分比是同一个数——清掉它的语义，不重复念
                val percent = (usage.ratio * 100).roundToInt()
                UsageBar(
                    usage.ratio,
                    usage.tone,
                    Modifier
                        .size(S.usageChipBarWidth, S.usageChipBarHeight)
                        .clip(S.pill)
                        .semantics { contentDescription = "上下文已用 $percent%" },
                )
                StatusText("$percent%", Modifier.clearAndSetSemantics { })
            }
        }
        quotas.forEach { StatusText(it.label, color = if (it.hot) C.Err else C.T2) }
    }
}

/** 这一行的文字：11sp secondary，单行省略。 */
@Composable
private fun StatusText(text: String, modifier: Modifier = Modifier, color: Color = C.T2) {
    Text(
        text,
        fontSize = 11.sp,
        lineHeight = 14.sp,
        color = color,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier,
    )
}

/** 托盘的描边只画左、下、右三边：上沿就是输入框自己的描边，再画一道会叠出一条亮线。 */
private fun Modifier.trayOutline(): Modifier = drawWithContent {
    drawContent()
    val half = 0.5.dp.toPx()
    val radius = S.composerTrayRadius.toPx() - half
    val bottom = size.height - half
    val right = size.width - half
    val path = Path().apply {
        moveTo(half, 0f)
        lineTo(half, bottom - radius)
        arcTo(Rect(half, bottom - 2 * radius, half + 2 * radius, bottom), 180f, -90f, forceMoveTo = false)
        lineTo(right - radius, bottom)
        arcTo(Rect(right - 2 * radius, bottom - 2 * radius, right, bottom), 90f, -90f, forceMoveTo = false)
        lineTo(right, 0f)
    }
    drawPath(path, C.PillStroke, style = Stroke(1.dp.toPx()))
}

const val COMPOSER_STATUS_TAG = "composer-status"

// —— Roborazzi 基线：360 宽手机上的全项 / 额度标红与长模型名 / 只有模型 ——

@Preview(widthDp = 360)
@Composable
internal fun ComposerStatusLinePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ComposerStatusLine(
                SessionStatus(model = "opus-5-6", effort = "high", usage = ContextUsage(0.03f, ContextTone.Low)),
                listOf(UsageBrief("5h 7%", hot = false), UsageBrief("7d 76%", hot = false)),
                onClick = {},
            )
            ComposerStatusLine(
                SessionStatus(
                    model = "some-gateway-model-with-a-long-name",
                    effort = "medium",
                    usage = ContextUsage(0.73f, ContextTone.Medium),
                ),
                listOf(UsageBrief("5h 100%", hot = true), UsageBrief("7d 76%", hot = false)),
                onClick = {},
            )
            ComposerStatusLine(SessionStatus(model = "sonnet-5-6"), emptyList(), onClick = {})
        }
    }
}
