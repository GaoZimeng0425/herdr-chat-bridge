package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.AgentKind
import dev.local.herdrchat.chat.ContextTone
import dev.local.herdrchat.chat.ContextUsage
import dev.local.herdrchat.chat.SessionStatus
import dev.local.herdrchat.chat.UsageBrief
import dev.local.herdrchat.chat.usageBriefsFor
import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.ui.UsageBar
import dev.local.herdrchat.ui.rememberTickingNow
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlin.math.roundToInt

/**
 * 会话页接的是这个：键盘弹着时收起，把高度让给聊天内容；额度随本地钟重算（过了重置时刻自己翻成 0%，不向 bridge 取数）。
 * 额度是 Claude 账户的，别的 agent 不显示。钟与键盘都在这里读，不带着整个会话页重组。
 */
@Composable
fun ComposerStatus(status: SessionStatus?, usage: AccountUsage?, onOpenInfo: () -> Unit, onOpenModel: (() -> Unit)?) {
    if (rememberKeyboardUp()) return
    val quotas = if (status?.kind == AgentKind.ClaudeCode) {
        usageBriefsFor(usage, rememberTickingNow(QUOTA_REFRESH_MS, System::currentTimeMillis))
    } else {
        emptyList()
    }
    ComposerStatusLine(status, quotas, onOpenInfo, onOpenModel)
}

private const val QUOTA_REFRESH_MS = 30_000L

/**
 * 输入框下面的状态行（DESIGN.md `composer-status`）：左边模型 · effort，右边上下文用量短条与百分比、账户额度
 * （[quotas]，用到 80% 起标红）。缺哪项不显示哪项。两个点击区：左边开切换模型的弹窗（[onOpenModel]，不能切的会话为
 * null，左边点开的也是会话信息；两项都还没有时写「选择模型」），右边开会话信息抽屉。放不下时先省略模型名。
 */
@Composable
fun ComposerStatusLine(
    status: SessionStatus?,
    quotas: List<UsageBrief>,
    onOpenInfo: () -> Unit,
    onOpenModel: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val usage = status?.usage
    val model = status?.model.orEmpty()
    val effort = status?.effort.orEmpty()
    val hasLeft = model.isNotEmpty() || effort.isNotEmpty() || onOpenModel != null
    val hasRight = usage != null || quotas.isNotEmpty()
    if (!hasLeft && !hasRight) return
    Row(
        modifier
            .fillMaxWidth()
            .padding(start = S.composerStatusSide, end = S.composerStatusSide, bottom = S.composerStatusBottom)
            .testTag(COMPOSER_STATUS_TAG),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.composerStatusGap),
    ) {
        Box(Modifier.weight(1f)) {
            if (hasLeft) {
                StatusArea(
                    if (onOpenModel != null) "切换模型" else "会话信息",
                    onOpenModel ?: onOpenInfo,
                    Modifier.testTag(COMPOSER_MODEL_TAG),
                ) {
                    if (model.isNotEmpty()) StatusText(model, Modifier.weight(1f, fill = false))
                    if (effort.isNotEmpty()) StatusText(effort)
                    if (model.isEmpty() && effort.isEmpty()) StatusText("选择模型")
                }
            }
        }
        if (hasRight) {
            StatusArea("会话信息", onOpenInfo, Modifier.testTag(COMPOSER_INFO_TAG)) {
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
                quotas.forEach { StatusText(it.label, color = if (it.hot) C.Err else C.T2) }
            }
        }
    }
}

/** 状态行里的一个点击区：按压裁进 child-row 圆角（总规矩 7）。 */
@Composable
private fun StatusArea(label: String, onClick: () -> Unit, modifier: Modifier, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier
            .clip(S.childRow)
            .clickable(onClickLabel = label, onClick = onClick)
            .padding(horizontal = S.composerStatusPadX, vertical = S.composerStatusPadY),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.composerStatusGap),
        content = content,
    )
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

/**
 * 软键盘是否弹着。只看 isImeVisible 不够：窗口还没派发过 insets 时它缺省为 true，状态行会先缺席一下；
 * 所以再要求键盘真的占了高度。收键盘时 isImeVisible 一开始就翻回 false，状态行跟着输入框一起落下去，不在末尾跳一下。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun rememberKeyboardUp(): Boolean {
    val ime = WindowInsets.ime
    val density = LocalDensity.current
    val takesSpace by remember(ime, density) { derivedStateOf { ime.getBottom(density) > 0 } }
    return WindowInsets.isImeVisible && takesSpace
}

const val COMPOSER_STATUS_TAG = "composer-status"
const val COMPOSER_MODEL_TAG = "composer-status-model"
const val COMPOSER_INFO_TAG = "composer-status-info"

// —— Roborazzi 基线：360 宽手机上的全项 / 额度标红与长模型名 / 只有模型 ——

@Preview(widthDp = 360)
@Composable
internal fun ComposerStatusLinePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            ComposerStatusLine(
                SessionStatus(model = "opus-5-6", effort = "high", usage = ContextUsage(0.03f, ContextTone.Low)),
                listOf(UsageBrief("5h 7%", hot = false), UsageBrief("7d 76%", hot = false)),
                onOpenInfo = {},
                onOpenModel = {},
            )
            ComposerStatusLine(
                SessionStatus(
                    model = "some-gateway-model-with-a-long-name",
                    effort = "medium",
                    usage = ContextUsage(0.73f, ContextTone.Medium),
                ),
                listOf(UsageBrief("5h 100%", hot = true), UsageBrief("7d 76%", hot = false)),
                onOpenInfo = {},
                onOpenModel = {},
            )
            ComposerStatusLine(SessionStatus(model = "sonnet-5-6"), emptyList(), onOpenInfo = {}, onOpenModel = {})
            ComposerStatusLine(SessionStatus(), emptyList(), onOpenInfo = {}, onOpenModel = {})
        }
    }
}
