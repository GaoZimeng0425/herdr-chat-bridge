package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.AgentKind
import dev.local.herdrchat.chat.ContextTone
import dev.local.herdrchat.chat.ContextUsage
import dev.local.herdrchat.chat.SessionStatus
import dev.local.herdrchat.ui.HarnessLogo
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/**
 * 会话页头部（DESIGN.md chat-header）：返回（双栏不显）+ 标题块（两行）。第一行 = 标题（13.5sp semibold）；
 * 第二行 = 副标题「项目目录 · 分支」（parity-1-discover 03；分支 session-info 01）。两行都单行省略；
 * 副标题为空且没有 [status] 时不出第二行。
 * [harness] = 标题块最左边的东西（会话页放 harness logo，与文字之间隔 `harness-gap`）；
 * [status] = 第二行的画法（null = 副标题按纯文字画），入参是副标题文字与要不要下箭头——会话页把模型 / effort /
 * 上下文用量进度条排在副标题后面（[SessionStatusLine]）。给了 [onOpenInfo] 时标题块可点（session-info 02，
 * 打开会话信息抽屉），下箭头跟在标题块最后一行的末尾（第二行 / 标题）；标题右边可以放东西（[trailing]，
 * tool-detail 放复制钮）。
 */
@Composable
fun ChatHeader(
    title: String,
    subtitle: String,
    showBack: Boolean,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    /** 点标题块（session-info 02）：打开会话信息抽屉；null = 不可点、不出下箭头。 */
    onOpenInfo: (() -> Unit)? = null,
    /** 标题右边的槽（tool-detail 放「已复制」与复制钮）；默认不放东西。 */
    trailing: @Composable RowScope.() -> Unit = {},
    /** 标题块最左边的东西（会话页放 harness logo）；null = 没有。 */
    harness: (@Composable () -> Unit)? = null,
    /** 第二行的画法（null = 副标题按纯文字画）；入参 = 副标题文字与要不要下箭头。 */
    status: (@Composable (subtitle: String, chevron: Boolean) -> Unit)? = null,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 6.dp, vertical = 4.dp),
    ) {
        if (showBack) {
            IconButton(onClick = onBack) { Icon(HerdrIcons.Back, "返回", tint = C.T2) }
        }
        // harness logo 跟标题同一行：顶对齐（居中的话 logo 会卡在两行中间）
        Row(
            Modifier
                .weight(1f)
                .clip(S.childRow)
                .then(if (onOpenInfo != null) Modifier.clickable(onClickLabel = "会话信息") { onOpenInfo() } else Modifier)
                .testTag(CHAT_HEADER_TAG),
            verticalAlignment = Alignment.Top,
        ) {
            harness?.let {
                it()
                Spacer(Modifier.width(S.harnessGap))
            }
            Column(Modifier.weight(1f)) {
                // 下箭头跟在最后一行后面：有第二行跟第二行，没有跟标题
                HeaderLine(chevron = onOpenInfo != null && subtitle.isEmpty() && status == null) {
                    Text(
                        title,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        color = C.T1,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                }
                if (status != null) {
                    status.invoke(subtitle, onOpenInfo != null)
                } else if (subtitle.isNotEmpty()) {
                    HeaderLine(chevron = onOpenInfo != null) {
                        Text(
                            subtitle,
                            fontSize = 12.sp,
                            lineHeight = 16.sp,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            color = C.T2,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                    }
                }
            }
        }
        trailing()
    }
}

/** 头部一行：文字（单行省略）+ 可选的下箭头。 */
@Composable
private fun HeaderLine(chevron: Boolean, text: @Composable RowScope.() -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        text()
        if (chevron) Icon(HerdrIcons.ExpandMore, contentDescription = null, tint = C.T3, modifier = Modifier.size(12.dp))
    }
}

const val CHAT_HEADER_TAG = "chat-header"

// —— Roborazzi 基线：「logo + 标题 + 第二行（目录 · 分支 · 模型 / effort / 上下文条）」与「只有目录」，手机单栏（带返回）600 / pad 右栏（不带返回）840 ——

/** 第二行样例：Claude Code + 模型 + effort + 上下文 73%（黄档）。 */
private val previewStatus = SessionStatus(
    kind = AgentKind.ClaudeCode,
    model = "opus-5-5",
    effort = "high",
    usage = ContextUsage(ratio = 0.73f, tone = ContextTone.Medium),
)

@Composable
private fun chatHeaderPreview(
    subtitle: String,
    showBack: Boolean,
    status: SessionStatus? = null,
    trailing: @Composable RowScope.() -> Unit = {},
) {
    HerdrTheme {
        ChatHeader(
            title = "重构签名体系",
            subtitle = subtitle,
            showBack = showBack,
            onBack = {},
            modifier = Modifier.background(C.Bg),
            onOpenInfo = {},
            harness = status?.kind?.let { kind -> { HarnessLogo(kind) } },
            status = status?.let { s -> { text, chevron -> SessionStatusLine(text, s, chevron) } },
            trailing = trailing,
        )
    }
}

@Preview(widthDp = 600)
@Composable
internal fun ChatHeaderStatus600() = chatHeaderPreview("octok-client · main", showBack = true, status = previewStatus)

/** 标题右边带活动 pill（moshi-parity 07）：有在跑的子会话 / 后台命令时才出，点开「在跑的事」面板。 */
@Preview(widthDp = 600)
@Composable
internal fun ChatHeaderActivityPill600() =
    chatHeaderPreview("octok-client · main", showBack = true, status = previewStatus) { ActivityPill(2) {} }

@Preview(widthDp = 600)
@Composable
internal fun ChatHeaderDirOnly600() = chatHeaderPreview("octok-client", showBack = true)

@Preview(widthDp = 840)
@Composable
internal fun ChatHeaderStatus840() =
    chatHeaderPreview("octok-client · feature/si-01-git-branch", showBack = false, status = previewStatus)

@Preview(widthDp = 840)
@Composable
internal fun ChatHeaderDirOnly840() = chatHeaderPreview("octok-client", showBack = false)
