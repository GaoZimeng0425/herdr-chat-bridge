package dev.local.herdrchat.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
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
import dev.local.herdrchat.chat.StreamBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.displayBlocks
import dev.local.herdrchat.chat.headline
import dev.local.herdrchat.chat.markdownSafe
import dev.local.herdrchat.chat.running
import dev.local.herdrchat.chat.segmentParts
import dev.local.herdrchat.chat.streamingBlocks
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.ToolResult
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

/**
 * 会话页（定稿 B · Grok 风）：AI 回复无气泡（secondary 色文本流，无 CLAUDE 标）；
 * 仅用户消息有容器；工具段跨消息合成一簇折叠卡；blocked 时确认面板覆盖 Composer；
 * 输入栏 = + / 输入框 / 发送（回复中变停止，两来源一致）；顶部「加载更早」。
 * 手工看板分类（⋯ 菜单）已删——idea/waiting 是固定语义分类，不手机手设（2026-11-21 用户拍板）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(
    snapshot: Snapshot,
    onBack: () -> Unit,
    onSend: (String) -> Unit,
    onRetry: () -> Unit,
    onReopen: () -> Unit,
    onInterrupt: (reportError: (String) -> Unit) -> Unit,
    onAnswer: (List<String>) -> Unit,
    onLoadEarlier: () -> Unit,
) {
    val agent = snapshot.agents.firstOrNull { it.terminal == snapshot.openTerminal }
    var input by remember { mutableStateOf("") }
    val listState = rememberLazyListState()
    val blocks = remember(snapshot.messages) { displayBlocks(snapshot.messages) }
    val lastAssistantId = snapshot.messages.lastOrNull { it.role == "assistant" }?.id
    // 流式两段式后自动滚动触发条件=「行数或末行长度」（纯文本态测量便宜，
    // 等长更新不触发的问题随之解决）；Tools 仍按工具数
    val lastSig = when (val last = blocks.lastOrNull()) {
        is DisplayBlock.Rich -> last.text.lines().let { it.size * 1000 + (it.lastOrNull()?.length ?: 0) }
        is DisplayBlock.Tools -> last.tools.size
        else -> 0
    }
    LaunchedEffect(blocks.size, lastSig) {
        if (blocks.isNotEmpty()) listState.animateScrollToItem(blocks.size) // +1：首项是「加载更早」
    }
    val blocked = agent?.state == "blocked"
    // zcode 写路径（04 票）：空闲可发（bridge per-turn spawn）；进行中输入置灰
    // 「会话进行中」（首期仅空闲会话可发）；停止键两来源同款——zcode 打断
    // 自己的回合走信号，Desktop 驱动的回合无手柄（服务端 UNIMPLEMENTED，Toast 可见）
    val isZcode = agent?.source == "zcode"
    val zcodeBusy = isZcode && agent?.state == "working"

    Column(Modifier.fillMaxSize().imePadding()) {
        // 头部单行（2026-11-21 真机反馈拍板）：返回 + 标题 + 来源签；
        // 打断挪进输入栏（回复中发送键变停止键），状态行移除（列表已有状态点）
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
                            streaming = block.messageId == lastAssistantId && agent?.state == "working",
                        )
                        is DisplayBlock.Tools -> ToolCluster(block.tools)
                    }
                }
            }
        }

        if (blocked && snapshot.prompt != null) {
            ConfirmPanel(prompt = snapshot.prompt!!, onAnswer = onAnswer)
        } else {
            // 标准输入栏（2026-11-21 真机反馈拍板）：+ / 输入框 / 发送——回复中发送键
            // 变停止键，两来源行为一致；zcode 进行中输入置灰「会话进行中」（首期仅
            // 空闲可发），打断失败（Desktop 驱动无手柄）Toast 报错可见
            val working = agent?.state == "working"
            val failed = snapshot.messages.lastOrNull { it.sendState == SendState.Failed } != null
            val context = LocalContext.current
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(
                    onClick = { Toast.makeText(context, "贴图即将支持", Toast.LENGTH_SHORT).show() },
                    modifier = Modifier.size(38.dp),
                ) {
                    Icon(HerdrIcons.Add, "添加附件", tint = C.T2, modifier = Modifier.size(20.dp))
                }
                Spacer(Modifier.width(8.dp))
                OutlinedTextField(
                    value = input,
                    onValueChange = { input = it },
                    modifier = Modifier.weight(1f),
                    enabled = !zcodeBusy,
                    placeholder = {
                        Text(
                            if (zcodeBusy) {
                                "ZCode 会话进行中…"
                            } else if (failed) {
                                "发送失败，点发送重试"
                            } else {
                                "发一句话…"
                            },
                            fontSize = 14.sp,
                            color = C.T3,
                        )
                    },
                    maxLines = 4,
                    shape = RoundedCornerShape(24.dp),
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedContainerColor = C.Surf,
                        unfocusedContainerColor = C.Surf,
                        focusedBorderColor = Color.Transparent,
                        unfocusedBorderColor = Color.Transparent,
                        cursorColor = C.Tint,
                        disabledContainerColor = C.Surf,
                        disabledBorderColor = Color.Transparent,
                    ),
                )
                Spacer(Modifier.width(10.dp))
                Box(
                    Modifier.size(38.dp).background(C.Light, CircleShape).clickable {
                        when {
                            working -> onInterrupt { msg ->
                                Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
                            }
                            input.isNotBlank() -> {
                                onSend(input.trim())
                                input = ""
                            }
                            failed -> onRetry()
                        }
                    },
                    contentAlignment = Alignment.Center,
                ) {
                    if (working) {
                        Icon(HerdrIcons.Stop, "停止", tint = C.OnLight, modifier = Modifier.size(19.dp))
                    } else {
                        Icon(HerdrIcons.Send, "发送", tint = C.OnLight, modifier = Modifier.size(19.dp))
                    }
                }
            }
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

/** AI = 无容器文本流，secondary 色与用户消息区分（弃 CLAUDE 小标，用户拍板）。
 *  流式态走两段式（AiStreaming），完成态/历史消息整条 SafeMarkdown。 */
@Composable
private fun AiRich(text: String, streaming: Boolean) {
    Column(Modifier.fillMaxWidth().padding(bottom = 18.dp)) {
        ProvideTextStyle(TextStyle(fontSize = 14.5.sp, lineHeight = 23.sp, color = C.T2)) {
            if (streaming) AiStreaming(text) else SafeMarkdown(text)
        }
        if (streaming) StreamingCursor()
    }
}

/** 流式两段式（02 票）：已闭合块各自 Markdown——块内容不变则库内 remember 命中，
 *  重组成本=增量块数而非整条重解析；末块纯文本（OpenCode 等宽原样 / OpenText 同字体），
 *  未闭合围栏不进 Markdown 消除反复开合闪烁。块间距 7dp 对齐 md-spacing 段距。 */
@Composable
private fun AiStreaming(text: String) {
    val blocks = remember(text) { streamingBlocks(text) }
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        blocks.forEachIndexed { index, block ->
            key(index, block) {
                when (block) {
                    is StreamBlock.Closed -> SafeMarkdown(block.markdown)
                    is StreamBlock.OpenCode -> Text(
                        block.content,
                        fontSize = 14.5.sp,
                        lineHeight = 23.sp,
                        fontFamily = FontFamily.Monospace,
                        color = C.T2,
                    )
                    is StreamBlock.OpenText -> Text(block.text, fontSize = 14.5.sp, lineHeight = 23.sp, color = C.T2)
                }
            }
        }
    }
}

/** 单条 markdown 错误边界（02 票）：remember 里预跑解析+AST 转换，崩 → 纯文本降级，
 *  不炸整个列表（ZCode MessageResponseMarkdownBoundary 同思想）。 */
@Composable
private fun SafeMarkdown(text: String) {
    val renderable = remember(text) { markdownSafe(text) }
    if (renderable) {
        RichText(style = AiMarkdownStyle) { Markdown(text) }
    } else {
        Text(text, fontSize = 14.5.sp, lineHeight = 23.sp, color = C.T2)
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

/** 工具簇折叠卡：跨消息合并后的工具段一簇（默认折叠一行摘要，点击展开）。
 *  组头双态：运行中=当前工具摘要（随工具推进变化），闭合=动词化统计「浏览 N · 执行 M」
 *  （headline 纯函数带测试）；展开行带 resultPreview 预览区（失败时即错误视图，见 [ToolPreview]）。 */
@Composable
private fun ToolCluster(tools: List<Part.Tool>, expandInitially: Boolean = false) {
    var expanded by rememberSaveable(tools.joinToString { it.toolUseId }) { mutableStateOf(expandInitially) }
    Column(
        Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 6.dp)
            .background(C.Surf, RoundedCornerShape(18.dp))
            .clickable { expanded = !expanded }
            .padding(horizontal = 15.dp, vertical = 12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            if (tools.running) CircularProgressIndicator(strokeWidth = 1.5.dp, modifier = Modifier.size(11.dp), color = C.Tint)
            Text(
                tools.headline(),
                fontSize = 13.sp,
                color = C.T2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(if (expanded) "收起 ▴" else "展开 ▾", fontSize = 11.sp, color = C.T3)
        }
        if (expanded) {
            for (tool in tools) {
                Column(Modifier.padding(top = 9.dp)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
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
                        Text(tool.summary, fontSize = 12.5.sp, color = C.T2, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    }
                    ToolPreview(tool)
                }
            }
        }
    }
}

/** 工具结果预览区：resultPreview 桥侧已截 500 字，这里只限高内滚不二次截断；
 *  失败（ok=false）时预览即错误视图（✗ 在行首标识，长按复制全文）；
 *  无预览（纯确认类 / zcode 未产出）不渲染——不留空区。
 *  刻度复用 md-code-block token（等宽 12sp/行高 18/10dp 圆角），底色按嵌套层级用 Surf2。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ToolPreview(tool: Part.Tool) {
    val preview = tool.result?.preview?.takeIf { it.isNotBlank() } ?: return
    val context = LocalContext.current
    Text(
        preview,
        fontSize = 12.sp,
        lineHeight = 18.sp,
        fontFamily = FontFamily.Monospace,
        color = C.T2,
        modifier = Modifier
            .padding(top = 6.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(C.Surf2, RoundedCornerShape(10.dp))
            .heightIn(max = 150.dp)
            .verticalScroll(rememberScrollState())
            .combinedClickable(
                onClick = {},
                onLongClick = {
                    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    clipboard.setPrimaryClip(ClipData.newPlainText("tool result", preview))
                    Toast.makeText(context, "已复制", Toast.LENGTH_SHORT).show()
                },
            )
            .padding(horizontal = 10.dp, vertical = 8.dp),
    )
}

// —— 工具簇 Roborazzi 基线（票 03 验收「截图入档」；@Preview 由
// generateComposePreviewRobolectricTests 自动变截图回归，基线在 test resources）——

private fun pvTool(id: String, name: String, summary: String, result: ToolResult? = null) =
    Part.Tool(toolUseId = id, name = name, summary = summary, result = result)

/** 闭合簇折叠+展开：动词统计组头、成功/失败预览、无预览不出现空区。 */
@Preview
@Composable
internal fun ToolClusterPreview() {
    val tools = listOf(
        pvTool("p1", "Read", "读 ChatScreen.kt", ToolResult(ok = true, preview = "@Composable\nfun ChatScreen(\n    snapshot: Snapshot,\n    onBack: () -> Unit,\n)")),
        pvTool("p2", "Bash", "跑单测", ToolResult(ok = true, preview = "SegmentsTest > 闭合摘要动词化统计 PASSED\nBUILD SUCCESSFUL in 9s")),
        pvTool("p3", "Bash", "npm run build", ToolResult(ok = false, preview = "sh: npm: command not found\ndid you mean: bun?")),
        pvTool("p4", "WebSearch", "查 compose 剪贴板 API", ToolResult(ok = true)),
    )
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ToolCluster(tools)
            ToolCluster(tools, expandInitially = true)
        }
    }
}

/** 运行簇：组头=当前工具摘要 + 转圈；末工具 pending 行无预览。 */
@Preview
@Composable
internal fun ToolClusterRunningPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ToolCluster(
                listOf(
                    pvTool("r1", "Bash", "bun test", ToolResult(ok = true, preview = "81 pass")),
                    pvTool("r2", "Edit", "改 Theme.kt 的 token"),
                ),
                expandInitially = true,
            )
        }
    }
}

// —— 流式两段式 Roborazzi 序列基线（票 02 验收「序列截图对比」）——
// 同一条回复的两个流式时刻：t1 未闭合围栏（等宽原样、无码块底=不进 Markdown）；
// t2 围栏已闭合（整块 Markdown 码块样式）+ 新正文半句纯文本尾。

private const val STREAM_T1 = "先看结构：\n\n- 入口 MainActivity\n- 聊天页 ChatScreen\n\n```kotlin\n@Composable\nfun ChatScreen(\n    snapshot: Sn"
private const val STREAM_T2 = "先看结构：\n\n- 入口 MainActivity\n- 聊天页 ChatScreen\n\n```kotlin\n@Composable\nfun ChatScreen(\n    snapshot: Snapshot,\n)\n```\n\n入口与聊天页分离，职责清晰"

@Preview
@Composable
internal fun AiRichStreamingT1Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) { AiRich(STREAM_T1, streaming = true) }
    }
}

@Preview
@Composable
internal fun AiRichStreamingT2Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) { AiRich(STREAM_T2, streaming = true) }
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
