package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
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
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/**
 * 会话页头部（DESIGN.md chat-header）：返回（双栏不显）+ 标题，标题下一行副标题「项目目录 · 分支 · 模型」
 * （parity-1-discover 03）；副标题为空时不出这一行。两行都单行省略。给了 [onOpenInfo] 时标题区可点
 * （session-info 02，打开会话信息抽屉），末尾一枚下箭头提示可点；标题右边可以放东西（[trailing]，tool-detail 放复制钮）。
 */
@Composable
fun ChatHeader(
    title: String,
    subtitle: String,
    showBack: Boolean,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    /** 点标题区（session-info 02）：打开会话信息抽屉；null = 不可点、不出下箭头。 */
    onOpenInfo: (() -> Unit)? = null,
    /** 标题右边的槽（tool-detail 放「已复制」与复制钮）；默认不放东西。 */
    trailing: @Composable RowScope.() -> Unit = {},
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
        Column(
            Modifier
                .weight(1f)
                .clip(S.childRow)
                .then(if (onOpenInfo != null) Modifier.clickable(onClickLabel = "会话信息") { onOpenInfo() } else Modifier)
                .testTag(CHAT_HEADER_TAG),
        ) {
            // 下箭头跟在最后一行后面：有副标题跟副标题，没有跟标题
            val chevronOnTitle = onOpenInfo != null && subtitle.isEmpty()
            HeaderLine(chevron = chevronOnTitle) {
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
            if (subtitle.isNotEmpty()) {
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

// —— Roborazzi 基线：「目录 · 分支 · 模型」与「只有目录」，手机单栏（带返回）600 / pad 右栏（不带返回）840 ——

@Composable
private fun chatHeaderPreview(subtitle: String, showBack: Boolean) {
    HerdrTheme {
        ChatHeader(
            title = "重构签名体系",
            subtitle = subtitle,
            showBack = showBack,
            onBack = {},
            modifier = Modifier.background(C.Bg),
            onOpenInfo = {},
        )
    }
}

@Preview(widthDp = 600)
@Composable
internal fun ChatHeaderWithModel600() = chatHeaderPreview("octok-client · main · opus-5-5", showBack = true)

@Preview(widthDp = 600)
@Composable
internal fun ChatHeaderDirOnly600() = chatHeaderPreview("octok-client", showBack = true)

@Preview(widthDp = 840)
@Composable
internal fun ChatHeaderWithModel840() = chatHeaderPreview("octok-client · feature/si-01-git-branch · opus-5-5", showBack = false)

@Preview(widthDp = 840)
@Composable
internal fun ChatHeaderDirOnly840() = chatHeaderPreview("octok-client", showBack = false)
