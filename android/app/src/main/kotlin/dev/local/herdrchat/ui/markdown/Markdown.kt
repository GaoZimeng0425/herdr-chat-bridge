package dev.local.herdrchat.ui.markdown

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.isClickableLink
import dev.local.herdrchat.chat.markdownSafe
import dev.local.herdrchat.chat.sanitizeMarkdownLinks
import dev.local.herdrchat.ui.AppToast
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.chat.longPressCopy
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

val Mono = FontFamily.Monospace

/** markdown 正文基准样式（16sp / 行高 23）。 */
val MdBody = TextStyle(fontSize = Ty.bodySize, lineHeight = Ty.bodyLine, color = C.T1)

/** 代码块正文样式：等宽、正文的 0.9 倍、行高同正文（T3 enrichedStyle.codeBlock）。 */
val MdCode = TextStyle(fontFamily = Mono, fontSize = Ty.codeSize, lineHeight = Ty.codeLine, color = C.T1)

internal fun headingSize(level: Int) = when (level) {
    1 -> Ty.h1
    2 -> Ty.h2
    3 -> Ty.h3
    else -> Ty.h4
}

/**
 * 一条 markdown 消息（样式对齐 T3 Code 手机端）：**同步解析、自己渲染**，首帧就有真实
 * 高度——会话页靠列表初值落在最新一块，末块首帧若是空的（compose-richtext 的解析在
 * 副作用里异步做）回补机制会把位置定到更早的消息上。链接白名单与降级沿用既有口径
 * （[markdownSafe] 预检、[sanitizeMarkdownLinks] 剥非 http(s) 链接）。
 */
@Composable
fun MarkdownContent(
    text: String,
    modifier: Modifier = Modifier,
    tone: MarkdownTone = MarkdownTone.Assistant,
    preserveSoftBreaks: Boolean = false,
    /** 长按段落 / 标题 / 列表项的文字要复制进剪贴板的原文（moshi-parity 03）；null = 不响应长按。 */
    longPressCopyText: String? = null,
) {
    val renderable = remember(text) { markdownSafe(text) }
    if (!renderable) {
        val fallback = longPressCopyText?.let { copy -> modifier.longPressCopy(copy) } ?: modifier
        Text(text, style = MdBody, modifier = fallback)
        return
    }
    val realHandler = LocalUriHandler.current
    val openUrl: (String) -> Unit = remember(realHandler) { { url -> if (isClickableLink(url)) realHandler.openUri(url) } }
    val root = remember(text) { markdownRoot(sanitizeMarkdownLinks(text)) }
    // 不占满宽度：段落各自包住文字，用户气泡才能跟着文字收（AI 消息在外层本来就是整行宽）
    Column(modifier) {
        // 用户气泡里最后一块不留底距：气泡内边距上下各 8.75，多出的底距会让文字偏上
        RenderBlocks(
            root,
            RenderScope(
                tight = false,
                tone = tone,
                preserveSoftBreaks = preserveSoftBreaks,
                openUrl = openUrl,
                trimTrailing = tone == MarkdownTone.User,
                longPressCopyText = longPressCopyText,
            ),
        )
    }
}

/**
 * 代码块：头部栏（语言名 + 自动换行开关 + 复制）+ 正文。默认横向滚动不折行，开关打开后
 * 折行。外框圆角 8 + 发丝边、上距 4 下距 12、内边距 12；头部栏最小高 32、底部发丝分隔线。
 */
@Composable
internal fun MdCodeFrame(code: String, language: String, modifier: Modifier = Modifier, bottomPadding: Dp = 12.dp) {
    val lang = MdSyntax.languageTag(language).ifBlank { "code" }
    var wrapped by rememberSaveable(code, lang) { mutableStateOf(false) }
    val highlighted = remember(code, lang) { highlightCode(code, lang) }
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current
    Column(
        modifier
            .fillMaxWidth()
            .padding(top = 4.dp, bottom = bottomPadding)
            .clip(S.codeFrame)
            .background(C.Card)
            .border(1.dp, C.Border, S.codeFrame),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = S.codeHeaderMin)
                .padding(horizontal = 12.dp)
                .drawWithContent {
                    drawContent()
                    drawLine(
                        color = C.T1.copy(alpha = 0.2f),
                        start = Offset(0f, size.height),
                        end = Offset(size.width, size.height),
                        strokeWidth = 1.dp.toPx(),
                    )
                },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                lang,
                fontFamily = Mono,
                fontSize = Ty.codeLabelSize,
                fontWeight = FontWeight.Medium,
                color = C.T1.copy(alpha = 0.6f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            HeaderIcon(HerdrIcons.WrapLines, if (wrapped) "关掉自动换行" else "自动换行", active = wrapped) { wrapped = !wrapped }
            Spacer(Modifier.width(14.dp))
            HeaderIcon(HerdrIcons.Copy, "复制代码", active = false) {
                clipboard.setText(AnnotatedString(code))
                AppToast.show(context, "已复制")
            }
        }
        if (wrapped) {
            CodeText(highlighted, Modifier.fillMaxWidth())
        } else {
            Box(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) { CodeText(highlighted, Modifier) }
        }
    }
}

@Composable
private fun CodeText(text: AnnotatedString, modifier: Modifier = Modifier) {
    Text(text, style = MdCode, modifier = modifier.padding(12.dp))
}

@Composable
private fun HeaderIcon(icon: ImageVector, label: String, active: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .size(24.dp)
            .clip(CircleShape)
            .clickable(onClick = onClick)
            .padding(5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, label, tint = if (active) C.T1 else C.T1.copy(alpha = 0.6f))
    }
}
