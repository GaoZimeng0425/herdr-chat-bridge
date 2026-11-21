package dev.local.herdrchat.ui

import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.halilibo.richtext.markdown.Markdown
import com.halilibo.richtext.ui.CodeBlockStyle
import com.halilibo.richtext.ui.ListStyle
import com.halilibo.richtext.ui.RichTextStyle
import com.halilibo.richtext.ui.material3.RichText
import com.halilibo.richtext.ui.string.RichTextStringStyle
import dev.local.herdrchat.chat.DisplayBlock
import dev.local.herdrchat.chat.Segment
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.displayBlocks
import dev.local.herdrchat.chat.running
import dev.local.herdrchat.chat.segmentParts
import dev.local.herdrchat.chat.summary
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.ui.theme.C

/**
 * 会话页（定稿 B · Grok 风）：AI 回复无气泡（secondary 色文本流，无 CLAUDE 标）；
 * 仅用户消息有容器；工具段跨消息合成一簇折叠卡；blocked 时确认面板覆盖 Composer；
 * ⋯ 菜单 = 看板分类 bottom sheet；顶部「加载更早」。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(
    snapshot: Snapshot,
    onBack: () -> Unit,
    onSend: (String) -> Unit,
    onRetry: () -> Unit,
    onReopen: () -> Unit,
    onInterrupt: () -> Unit,
    onAnswer: (List<String>) -> Unit,
    onSetIndex: (String, String?) -> Unit,
    onLoadEarlier: () -> Unit,
) {
    val agent = snapshot.agents.firstOrNull { it.terminal == snapshot.openTerminal }
    var input by remember { mutableStateOf("") }
    var menuOpen by remember { mutableStateOf(false) }
    val listState = rememberLazyListState()
    val blocks = remember(snapshot.messages) { displayBlocks(snapshot.messages) }
    val lastAssistantId = snapshot.messages.lastOrNull { it.role == "assistant" }?.id
    val lastSig = when (val last = blocks.lastOrNull()) {
        is DisplayBlock.Rich -> last.text.length
        is DisplayBlock.Tools -> last.tools.size
        else -> 0
    }
    LaunchedEffect(blocks.size, lastSig) {
        if (blocks.isNotEmpty()) listState.animateScrollToItem(blocks.size) // +1：首项是「加载更早」
    }
    val blocked = agent?.state == "blocked"
    // zcode 围观模式（02 快照期）：无增量事件（光标会假闪）、写路径未开（04 票）、
    // label 持久化未设计——光标/打断/看板分类/发送全部按来源收起
    val isZcode = agent?.source == "zcode"

    Column(Modifier.fillMaxSize().imePadding()) {
        // 头部单行（2026-11-21 真机反馈拍板）：返回 + 标题 + 来源签 + 打断（仅
        // claude 且 working）+ ⋯（仅 claude）；状态行移除——列表已有状态点
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp)) {
            IconButton(onClick = onBack) { Icon(HerdrIcons.Back, "返回", tint = C.T2) }
            Text(
                agent?.title?.ifBlank { agent.cwd } ?: snapshot.openTerminal ?: "",
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                color = C.T1,
                modifier = Modifier.weight(1f),
            )
            SourceBadge(agent?.source ?: "claude")
            if (!isZcode && agent?.state == "working") {
                IconButton(onClick = onInterrupt, modifier = Modifier.size(38.dp)) {
                    Icon(HerdrIcons.Interrupt, "打断", tint = C.T2, modifier = Modifier.size(18.dp))
                }
            }
            if (!isZcode) {
                IconButton(onClick = { menuOpen = true }, modifier = Modifier.size(38.dp)) {
                    Icon(HerdrIcons.More, "看板分类", tint = C.T2, modifier = Modifier.size(19.dp))
                }
            }
        }

        // 消息区三态：失败重试 > 加载中 > 空会话 > 消息列表（快照黑洞/断流时不再无声空白）
        when {
            snapshot.openFailed -> Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("会话加载失败", fontSize = 13.sp, color = C.T2)
                    Text(
                        "重试",
                        fontSize = 13.sp,
                        color = C.Tint,
                        modifier = Modifier.padding(top = 10.dp).clickable { onReopen() },
                    )
                }
            }
            snapshot.loading -> Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.dp, color = C.Tint)
            }
            snapshot.messages.isEmpty() -> Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Text(if (isZcode) "空会话" else "空会话 · 从手机发第一句", fontSize = 13.sp, color = C.T3)
            }
            else -> LazyColumn(Modifier.weight(1f), state = listState, contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 18.dp, vertical = 6.dp)) {
                item(key = "earlier") {
                    Text(
                        "↑ 加载更早",
                        fontSize = 12.5.sp,
                        color = C.T3,
                        modifier = Modifier.fillMaxWidth().clickable { onLoadEarlier() }.padding(vertical = 6.dp),
                        textAlign = TextAlign.Center,
                    )
                }
                items(blocks, key = { it.key }) { block ->
                    when (block) {
                        is DisplayBlock.User -> UserBubble(block.message, onRetry = onRetry)
                        is DisplayBlock.Rich -> AiRich(
                            text = block.text,
                            streaming = block.messageId == lastAssistantId && agent?.state == "working" && !isZcode,
                        )
                        is DisplayBlock.Tools -> ToolCluster(block.tools)
                    }
                }
            }
        }

        if (blocked && snapshot.prompt != null) {
            ConfirmPanel(prompt = snapshot.prompt!!, onAnswer = onAnswer)
        } else if (isZcode) {
            // zcode 围观模式：composer 整条置灰占位，不给「发送失败重试」的错误暗示
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp)) {
                Box(
                    Modifier.weight(1f).background(C.Surf, RoundedCornerShape(24.dp))
                        .padding(horizontal = 16.dp, vertical = 13.dp),
                ) {
                    Text("ZCode 围观中 · 发送即将支持", fontSize = 14.sp, color = C.T3)
                }
            }
        } else {
            val failed = snapshot.messages.lastOrNull { it.sendState == SendState.Failed } != null
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(
                    value = input,
                    onValueChange = { input = it },
                    modifier = Modifier.weight(1f),
                    placeholder = { Text(if (failed) "发送失败，点发送重试" else "发一句话给 Claude…", fontSize = 14.sp, color = C.T3) },
                    maxLines = 4,
                    shape = RoundedCornerShape(24.dp),
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedContainerColor = C.Surf,
                        unfocusedContainerColor = C.Surf,
                        focusedBorderColor = Color.Transparent,
                        unfocusedBorderColor = Color.Transparent,
                        cursorColor = C.Tint,
                    ),
                )
                Spacer(Modifier.width(10.dp))
                Box(
                    Modifier.size(38.dp).background(C.Light, CircleShape).clickable {
                        if (input.isNotBlank()) {
                            onSend(input.trim())
                            input = ""
                        } else if (failed) {
                            onRetry()
                        }
                    },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(HerdrIcons.Send, "发送", tint = C.OnLight, modifier = Modifier.size(17.dp))
                }
            }
        }
    }

    if (menuOpen) {
        ModalBottomSheet(onDismissRequest = { menuOpen = false }, containerColor = C.Sheet) {
            Text("看板分类", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(horizontal = 20.dp))
            Text("${agent?.title ?: ""} · 与 Mac 侧 hc label 同步", fontSize = 11.5.sp, color = C.T3, modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp))
            Spacer(Modifier.height(8.dp))
            for (option in listOf("idea", "waiting", "done")) {
                val on = agent?.index == option
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 2.dp)
                        .background(if (on) C.Surf2 else Color.Transparent, RoundedCornerShape(14.dp))
                        .clickable {
                            onSetIndex(agent?.terminal ?: return@clickable, option)
                            menuOpen = false
                        }
                        .padding(horizontal = 12.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(mapOf("idea" to "💡", "waiting" to "⏳", "done" to "✅")[option] ?: "", fontSize = 16.sp)
                    Text("  $option", fontSize = 15.sp, color = C.T1)
                    if (on) {
                        Box(Modifier.weight(1f))
                        Text("✓", color = C.Tint, fontWeight = FontWeight.Bold)
                    }
                }
            }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 2.dp)
                    .clickable {
                        onSetIndex(agent?.terminal ?: return@clickable, null)
                        menuOpen = false
                    }
                    .padding(horizontal = 44.dp, vertical = 14.dp),
            ) { Text("清除分类", fontSize = 15.sp, color = C.T2) }
            Spacer(Modifier.height(24.dp))
        }
    }
}

/** AI markdown 样式：正文色随 ProvideTextStyle（secondary）；码块 surface 底圆角；链接 tint。 */
private val AiMarkdownStyle = RichTextStyle(
    paragraphSpacing = 7.sp,
    headingStyle = { level, style ->
        style.copy(
            fontSize = when (level) {
                1 -> 15.5.sp
                2 -> 15.sp
                else -> 14.5.sp
            },
            fontWeight = FontWeight.SemiBold,
            color = C.T1,
        )
    },
    listStyle = ListStyle(itemSpacing = 4.sp),
    codeBlockStyle = CodeBlockStyle(
        textStyle = TextStyle(fontFamily = FontFamily.Monospace, fontSize = 12.sp, lineHeight = 18.sp, color = C.T1),
        modifier = Modifier.background(C.Surf, RoundedCornerShape(10.dp)),
        padding = 12.sp,
    ),
    stringStyle = RichTextStringStyle(
        linkStyle = SpanStyle(color = C.Tint, textDecoration = TextDecoration.Underline),
        codeStyle = SpanStyle(fontFamily = FontFamily.Monospace, fontSize = 13.sp, color = C.T1, background = C.Surf),
    ),
)

/** AI = 无容器文本流，secondary 色与用户消息区分（弃 CLAUDE 小标，用户拍板）。 */
@Composable
private fun AiRich(text: String, streaming: Boolean) {
    Column(Modifier.fillMaxWidth().padding(bottom = 18.dp)) {
        ProvideTextStyle(TextStyle(fontSize = 14.5.sp, lineHeight = 23.sp, color = C.T2)) {
            RichText(style = AiMarkdownStyle) { Markdown(text) }
        }
        if (streaming) StreamingCursor()
    }
}

/** 用户 = 浅色容器右对齐（含发送中/失败态）。 */
@Composable
private fun UserBubble(message: UiMessage, onRetry: () -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        Surface(color = C.Surf2, shape = RoundedCornerShape(22.dp, 22.dp, 7.dp, 22.dp)) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                for (seg in segmentParts(message.parts)) when (seg) {
                    is Segment.Text -> Text(seg.text, fontSize = 14.5.sp, lineHeight = 21.sp, color = C.T1)
                    is Segment.Tools -> ToolCluster(seg.tools)
                }
                when (message.sendState) {
                    SendState.Sending -> Text("发送中…", fontSize = 11.sp, color = C.T2, modifier = Modifier.padding(top = 3.dp))
                    SendState.Failed -> Text(
                        "发送失败，点我重试",
                        fontSize = 11.sp,
                        color = C.Err,
                        modifier = Modifier.padding(top = 3.dp).clickable { onRetry() },
                    )
                    else -> {}
                }
            }
        }
    }
}

/** 工具簇折叠卡：跨消息合并后的工具段一簇（默认折叠一行摘要，点击展开）。 */
@Composable
private fun ToolCluster(tools: List<Part.Tool>) {
    var expanded by rememberSaveable(tools.joinToString { it.toolUseId }) { mutableStateOf(false) }
    Column(
        Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 6.dp)
            .background(C.Surf, RoundedCornerShape(18.dp))
            .clickable { expanded = !expanded }
            .padding(horizontal = 15.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            if (tools.running) CircularProgressIndicator(strokeWidth = 1.5.dp, modifier = Modifier.size(11.dp), color = C.Tint)
            Text(tools.summary(), fontSize = 13.sp, color = C.T2)
            Box(Modifier.weight(1f))
            Text(if (expanded) "收起 ▴" else "展开 ▾", fontSize = 11.sp, color = C.T3)
        }
        if (expanded) {
            for (tool in tools) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(top = 9.dp), verticalAlignment = Alignment.CenterVertically) {
                    val mark = when {
                        tool.result == null -> null
                        tool.result.ok -> "✓"
                        else -> "✗"
                    }
                    if (mark == null) {
                        CircularProgressIndicator(strokeWidth = 1.2.dp, modifier = Modifier.size(10.dp), color = C.Tint)
                    } else {
                        Text(mark, fontSize = 12.sp, color = if (mark == "✓") C.Ok else C.Err)
                    }
                    Text(tool.name, fontSize = 12.5.sp, fontWeight = FontWeight.Medium, color = C.T1)
                    Text(tool.summary, fontSize = 12.5.sp, color = C.T2, maxLines = 1)
                }
            }
        }
    }
}

@Composable
private fun StreamingCursor() {
    val alpha = rememberInfiniteTransition(label = "cursor").animateFloat(
        initialValue = 0.15f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(600)),
        label = "alpha",
    ).value
    Box(Modifier.width(3.dp).height(15.dp).background(C.Tint.copy(alpha = alpha)))
}

/** blocked 时的 Composer 覆盖层（定稿 B ⑤）。 */
@Composable
private fun ConfirmPanel(prompt: Prompt, onAnswer: (List<String>) -> Unit) {
    Column(
        Modifier.fillMaxWidth().background(C.Sheet, RoundedCornerShape(26.dp, 26.dp, 0.dp, 0.dp))
            .padding(horizontal = 18.dp, vertical = 16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("⚠", fontSize = 15.sp, color = C.Warn)
            Text("Claude 在等你确认", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.Warn)
        }
        Text(
            prompt.screen.take(600),
            fontSize = 11.5.sp,
            color = C.T2,
            lineHeight = 19.sp,
            fontFamily = FontFamily.Monospace,
            modifier = Modifier.padding(top = 10.dp, bottom = 14.dp),
        )
        if (prompt.options.isNotEmpty()) {
            Row(horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                prompt.options.forEach { option ->
                    Text(
                        option.label,
                        fontSize = 13.5.sp,
                        color = C.T1,
                        modifier = Modifier.weight(1f).background(C.Surf2, RoundedCornerShape(14.dp))
                            .clickable { onAnswer(option.keys) }
                            .padding(vertical = 12.dp),
                        textAlign = TextAlign.Center,
                    )
                }
            }
        } else {
            Text("没有解析出选项 · 去 Mac 处理", fontSize = 11.sp, color = C.T3, modifier = Modifier.padding(top = 4.dp))
        }
    }
}
