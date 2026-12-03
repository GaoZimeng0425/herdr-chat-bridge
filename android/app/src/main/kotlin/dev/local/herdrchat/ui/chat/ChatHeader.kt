package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

/**
 * 会话页头部（DESIGN.md chat-header）：返回（双栏不显）+ 标题，标题下一行副标题「项目目录 · 分支 · 模型」
 * （parity-1-discover 03）；副标题为空时不出这一行。两行都单行省略。
 */
@Composable
fun ChatHeader(
    title: String,
    subtitle: String,
    showBack: Boolean,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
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
        Column(Modifier.weight(1f)) {
            Text(
                title,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                color = C.T1,
            )
            if (subtitle.isNotEmpty()) {
                Text(
                    subtitle,
                    fontSize = 12.sp,
                    lineHeight = 16.sp,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    color = C.T2,
                )
            }
        }
    }
}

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
