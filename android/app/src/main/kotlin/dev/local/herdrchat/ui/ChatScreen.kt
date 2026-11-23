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
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.UriHandler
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
import dev.local.herdrchat.chat.ComposerButton
import dev.local.herdrchat.chat.DisplayBlock
import dev.local.herdrchat.chat.Segment
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.StreamBlock
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.chat.applyCommand
import dev.local.herdrchat.chat.chipsFor
import dev.local.herdrchat.chat.composerButton
import dev.local.herdrchat.chat.composerPlaceholder
import dev.local.herdrchat.chat.displayBlocks
import dev.local.herdrchat.chat.headline
import dev.local.herdrchat.chat.isClickableLink
import dev.local.herdrchat.chat.markdownSafe
import dev.local.herdrchat.chat.paletteQuery
import dev.local.herdrchat.chat.running
import dev.local.herdrchat.chat.sanitizeMarkdownLinks
import dev.local.herdrchat.chat.segmentParts
import dev.local.herdrchat.chat.streamingBlocks
import dev.local.herdrchat.chat.turnLabels
import dev.local.herdrchat.chat.workingElapsed
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.ToolResult
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.delay

/**
 * 会话页（定稿 B · Grok 风）：AI 回复无气泡（secondary 色文本流，无 CLAUDE 标）；
 * 仅用户消息有容器；工具段跨消息合成一簇折叠卡；blocked 时确认卡停靠输入栏上方
 * （chatv2 04 票，输入栏常驻禁发）；
 * 输入栏 = + / 输入框 / 发送三态（chatv2 01 票：working+空草稿=停止、working+有草稿
 * =发送=排队、idle=发送；占位符「已工作 Xs · 继续输入将排队」）；顶部「加载更早」。
 * 手工看板分类（⋯ 菜单）已删——idea/waiting 是固定语义分类，不手机手设（2026-11-21 用户拍板）。
 * pad 双栏（android-pad 02 票）：showBack=false——左列列表常显，返回箭头无意义；
 * compact（push 流）保留。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChatScreen(
    snapshot: Snapshot,
    draft: String,
    onDraftChange: (String) -> Unit,
    onBack: () -> Unit,
    onSend: (String) -> Unit,
    onRetry: () -> Unit,
    onReopen: () -> Unit,
    onInterrupt: (reportError: (String) -> Unit) -> Unit,
    /** 回答当前卡片上的工具权限：true = 批准，false = 拒绝。 */
    onAnswer: (Boolean) -> Unit,
    onLoadEarlier: (onExpired: (String) -> Unit) -> Unit,
    showBack: Boolean = true,
    onToggleFavorite: (String) -> Unit = {},
    onRetryCommands: () -> Unit = {},
) {
    val agent = snapshot.agents.firstOrNull { it.terminal == snapshot.openTerminal }
    val listState = rememberLazyListState()
    val context = LocalContext.current
    val blocks = remember(snapshot.messages) { displayBlocks(snapshot.messages) }
    val turnLabelsMap = remember(blocks) { turnLabels(snapshot.messages) }
    val lastAssistantId = snapshot.messages.lastOrNull { it.role == "assistant" }?.id
    // 流式两段式后自动滚动触发条件=「行数与末行长度」（纯文本态测量便宜，
    // 等长更新不触发的问题随之解决）；Tools 仍按工具数
    val lastSig = when (val last = blocks.lastOrNull()) {
        is DisplayBlock.Rich -> last.text.lines().let { it.size to (it.lastOrNull()?.length ?: 0) }
        is DisplayBlock.Tools -> -1 to last.tools.size
        else -> 0 to 0
    }
    LaunchedEffect(blocks.size, lastSig) {
        // 末块下标：有「加载更早」时它占首项，整体后移一位
        if (blocks.isNotEmpty()) listState.animateScrollToItem(if (snapshot.moreHistory) blocks.size else blocks.size - 1)
    }
    // blocked 以挂起的确认为准（stateless-bridge 10），不看 agent.state
    val blocked = snapshot.prompt != null
    Column(Modifier.fillMaxSize().imePadding()) {
        // 头部单行（2026-11-21 真机反馈拍板）：返回 + 标题 + 来源签；
        // 打断挪进输入栏（回复中发送键变停止键），状态行移除（列表已有状态点）；
        // 双栏（02 票）不显返回箭头
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp)) {
            if (showBack) {
                IconButton(onClick = onBack) { Icon(HerdrIcons.Back, "返回", tint = C.T2) }
            }
            Text(
                agent?.title?.ifBlank { agent.cwd } ?: snapshot.openTerminal ?: "",
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                color = C.T1,
                modifier = Modifier.weight(1f),
            )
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
                Text("空会话 · 从手机发第一句", fontSize = 13.sp, color = C.T3)
            }
            // 05 票：块间距收编列表层统一 10dp（此前各组件自带外距拼出 0/6/12/18/24
            // 五档且 User↔AI 不对称）；组件不再自带块间外距
            else -> LazyColumn(
                // 消息列表渐隐（pad 05 票用户拍板：最新在底也淡出融入输入区；上缘对头部行）
                Modifier.weight(1f).fadingEdges(),
                state = listState,
                verticalArrangement = Arrangement.spacedBy(10.dp),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 18.dp, vertical = 6.dp),
            ) {
                // 服务端说还有更早的才给入口（首个快照即知，翻到文件头自动消失）
                if (snapshot.moreHistory) {
                    item(key = "earlier") {
                        Text(
                            "↑ 加载更早",
                            fontSize = 12.5.sp,
                            color = C.T3,
                            modifier = Modifier.fillMaxWidth().clickable {
                                onLoadEarlier { msg -> Toast.makeText(context, msg, Toast.LENGTH_SHORT).show() }
                            }.padding(vertical = 6.dp),
                            textAlign = TextAlign.Center,
                        )
                    }
                }
                items(blocks, key = { it.key }) { block ->
                    // turn 耗时小签（07 票）：turn 尾块右下小字；working 中不显示（光标已在）
                    Column {
                        when (block) {
                            is DisplayBlock.User -> UserBubble(
                                block.message,
                                // 排队小标（01 票）：queued 消息 + 会话 working 才显示，idle 自然消失
                                showQueued = block.message.queued && agent?.state == "working",
                                onRetry = onRetry,
                            )
                            is DisplayBlock.Rich -> AiRich(
                                text = block.text,
                                streaming = block.messageId == lastAssistantId && agent?.state == "working",
                            )
                            is DisplayBlock.Reasoning -> ThinkingCard(
                                text = block.text,
                                // 「思考中」只标流式末块：同消息被正文隔开的较早思考卡仍显「已思考」
                                streaming = block.key == blocks.lastOrNull()?.key &&
                                    block.messageId == lastAssistantId && agent?.state == "working",
                            )
                            is DisplayBlock.Tools -> ToolCluster(block.tools)
                        }
                        // working 抑制锚「正在流式的 turn」（尾块消息=最后一条 assistant）而非
                        // 位置末块——working 中排队发消息（新 user 块垫后）不会让半程值露出
                        val blockMsgId = when (block) {
                            is DisplayBlock.Rich -> block.messageId
                            is DisplayBlock.Reasoning -> block.lastMessageId.ifBlank { block.messageId }
                            is DisplayBlock.Tools -> block.lastMessageId
                            is DisplayBlock.User -> block.message.id
                        }
                        val streamingTurn = agent?.state == "working" && blockMsgId == lastAssistantId
                        turnLabelsMap[block.key]?.takeIf { !streamingTurn }?.let {
                            Text(
                                it,
                                fontSize = 11.sp,
                                color = C.T3,
                                textAlign = TextAlign.End,
                                modifier = Modifier.fillMaxWidth().padding(top = 2.dp),
                            )
                        }
                    }
                }
            }
        }

        // 底部区（chatv2 04 票停靠式 + cmdpal 02 票）：确认卡 > `/` 命令面板 > 快捷
        // chips 行，依次停靠输入栏上方，输入栏常驻——blocked 时仍可打字备好下一条
        // （衔接 01 票排队语义），上下文不丢（ZCode SessionPane 同款 bottom dock 形态）
        Column {
            val pickCommand: (String) -> Unit = { name ->
                onDraftChange(applyCommand(draft, name))
            }
            // 面板触发：/ 开头——query 单次计算
            val paletteQueryText = paletteQuery(draft)
            val pending = snapshot.prompt
            if (pending != null) {
                ConfirmPanel(prompt = pending, error = snapshot.promptError, onAnswer = onAnswer)
            } else if (paletteQueryText != null) {
                CommandPalettePanel(
                    state = snapshot.commands,
                    query = paletteQueryText,
                    favorites = snapshot.favorites,
                    onPick = pickCommand,
                    onToggleFavorite = onToggleFavorite,
                    onRetry = onRetryCommands,
                )
            } else {
                CommandChipsRow(
                    names = chipsFor(snapshot.favorites),
                    onPick = pickCommand,
                )
            }
            // 标准输入栏（chatv2 01 票三态）：计时每秒跳一次（仅 working 时起闹钟）
            val working = agent?.state == "working"
            var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
            LaunchedEffect(working) {
                while (working) {
                    nowMs = System.currentTimeMillis()
                    delay(1000)
                }
            }
            val elapsed = if (working) workingElapsed(nowMs, agent?.stateSince ?: 0L) else null
            ComposerBar(
                draft = draft,
                onDraftChange = onDraftChange,
                working = working,
                blocked = blocked,
                failed = snapshot.messages.lastOrNull { it.sendState == SendState.Failed } != null,
                elapsed = elapsed,
                onSend = onSend,
                onInterrupt = onInterrupt,
                onRetry = onRetry,
            )
        }
    }
}

/**
 * 标准输入栏（2026-11-21 真机反馈拍板 + chatv2 01 票三态 + 04 票 blocked）：+ /
 * 输入框 / 发送——working+空草稿发送键变停止键；working+有草稿保持发送（语义=入队，
 * 两端 harness 自带排队）；blocked（04 票停靠式）输入可编辑不可发、占位符
 * 「等待确认中…」、停止键分支保留（仍可打断）。发送失败照常走「占位 Failed + 重试」路；草稿由调用方
 * 持有（per-terminal 持久化在 VM/DataStore，01 票）。
 */
@Composable
internal fun ComposerBar(
    draft: String,
    onDraftChange: (String) -> Unit,
    working: Boolean,
    blocked: Boolean,
    failed: Boolean,
    elapsed: String?,
    onSend: (String) -> Unit,
    onInterrupt: (reportError: (String) -> Unit) -> Unit,
    onRetry: () -> Unit,
) {
    val button = composerButton(working, draftBlank = draft.isBlank(), blocked = blocked)
    val context = LocalContext.current
    // 一体化容器（b4d90b5 形 + chatv2 01 行为结合）：+/输入/发送嵌同一个 24 圆角容器，
    // 多行生长时两侧按键贴底（Alignment.Bottom）；三态路由/排队/计时占位全保留
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp)
            .clip(RoundedCornerShape(24.dp))
            .background(C.Surf)
            .padding(horizontal = 5.dp, vertical = 5.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        Box(
            Modifier
                .size(38.dp)
                .minimumInteractiveComponentSize() // Material 48dp 最小触达（评审 P3：视觉 38 不变）
                .clip(CircleShape)
                .clickable {
                    Toast.makeText(context, "贴图即将支持", Toast.LENGTH_SHORT).show()
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(HerdrIcons.Add, "添加附件", tint = C.T2, modifier = Modifier.size(20.dp))
        }
        BasicTextField(
            value = draft,
            onValueChange = onDraftChange,
            modifier = Modifier.weight(1f),
            cursorBrush = SolidColor(C.Tint),
            textStyle = TextStyle(fontSize = 14.sp, lineHeight = 21.sp, color = C.T1),
            maxLines = 4,
            decorationBox = { field ->
                Box(
                    Modifier.padding(horizontal = 10.dp, vertical = 9.dp).heightIn(min = 20.dp),
                    contentAlignment = Alignment.CenterStart,
                ) {
                    if (draft.isEmpty()) {
                        Text(
                            composerPlaceholder(failed, working, elapsed, blocked),
                            fontSize = 14.sp,
                            color = C.T3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    field()
                }
            },
        )
        Box(
            Modifier.size(38.dp).clip(CircleShape).background(C.Light).clickable {
                when {
                    // 有草稿可发就发（working 时=排队）
                    button == ComposerButton.Send && draft.isNotBlank() -> onSend(draft.trim())
                    button == ComposerButton.Stop -> onInterrupt { msg ->
                        Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
                    }
                    failed -> onRetry()
                }
            },
            contentAlignment = Alignment.Center,
        ) {
            if (button == ComposerButton.Stop) {
                Icon(HerdrIcons.Stop, "停止", tint = C.OnLight, modifier = Modifier.size(19.dp))
            } else {
                Icon(HerdrIcons.Send, "发送", tint = C.OnLight, modifier = Modifier.size(19.dp))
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
 *  流式态走两段式（AiStreaming，02 票），完成态/历史消息整条 SafeMarkdown；
 *  链接白名单（01 票，决策 7）收口在 SafeMarkdown 单点——两条路径全覆盖。
 *  块间外距已收编列表层（05 票），组件不自带。 */
@Composable
private fun AiRich(text: String, streaming: Boolean) {
    Column(Modifier.fillMaxWidth()) {
        ProvideTextStyle(TextStyle(fontSize = 14.5.sp, lineHeight = 23.sp, color = C.T2)) {
            if (streaming) AiStreaming(text) else SafeMarkdown(text)
        }
        if (streaming) StreamingCursor()
    }
}

/** 思考卡（05 票，ZCode reasoning.tsx 先例）：收起=「思考中…/已思考」+ 末行
 *  非空文本摘要；展开=纯文本限高内滚（不走 markdown——防长思考重解析）；卡片
 *  语系同工具簇（Surf 底 18dp 圆角、tertiary 弱化色）。展开态不带内容型
 *  inputs——稳定性由列表 item key 承担（key 变=新卡重置，内容追加=保留
 *  「用户点过」，ZCode 同款）。 */
@Composable
private fun ThinkingCard(text: String, streaming: Boolean) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    Column(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(C.Surf, RoundedCornerShape(18.dp))
            .clickable { expanded = !expanded }
            .padding(horizontal = 15.dp, vertical = 10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            Text(
                if (streaming) "思考中…" else "已思考",
                fontSize = 11.5.sp,
                color = C.T3,
            )
            if (!expanded) {
                Text(
                    text.lines().lastOrNull { it.isNotBlank() }?.trim() ?: "",
                    fontSize = 11.5.sp,
                    color = C.T3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
        }
        if (expanded) {
            Text(
                text,
                fontSize = 11.5.sp,
                lineHeight = 17.sp,
                color = C.T3,
                modifier = Modifier
                    .padding(top = 8.dp)
                    .heightIn(max = 200.dp)
                    .verticalScroll(rememberScrollState()),
            )
        }
    }
}

/** 流式两段式（02 票）：已闭合块各自 Markdown——未变块靠 key(index, block) 整体
 *  skip 不重解析（库内 produceState(text) 再兜一道），重组成本=增量块数而非整条
 *  重解析；末块纯文本（OpenCode 等宽 / OpenText 沿用外层 ProvideTextStyle），
 *  未闭合围栏不进 Markdown 消除反复开合闪烁。块间距 7dp 对齐 md-spacing 段距。 */
@Composable
private fun AiStreaming(text: String) {
    val blocks = remember(text) { streamingBlocks(text) }
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        blocks.forEachIndexed { index, block ->
            key(index, block) {
                when (block) {
                    is StreamBlock.Closed -> SafeMarkdown(block.markdown)
                    // 等宽覆盖外层样式，字号/行高/色沿用 ProvideTextStyle
                    is StreamBlock.OpenCode -> Text(block.content, fontFamily = FontFamily.Monospace)
                    is StreamBlock.OpenText -> Text(block.text)
                }
            }
        }
    }
}

/** 单条 markdown 错误边界（02 票）+ 链接白名单（01 票决策 7）：
 *  remember 里预跑同渲染路径配置的解析（markdownSafe），崩/深嵌套超阈 → 纯文本
 *  降级不炸整个列表（ZCode MessageResponseMarkdownBoundary 同思想）；
 *  可渲染时文本层剥非 http(s) 的 []() 链接成纯文本 + LocalUriHandler 拦点击
 *  （裸 autolink 等形态；库的 LocalOnLinkClicked 是 internal 用不了）——
 *  自定义协议在 Android 点了会炸 ActivityNotFound。 */
@Composable
private fun SafeMarkdown(text: String) {
    val (renderable, sanitized) = remember(text) { markdownSafe(text) to sanitizeMarkdownLinks(text) }
    if (renderable) {
        val realHandler = LocalUriHandler.current
        val guardedHandler = remember(realHandler) {
            object : UriHandler {
                override fun openUri(uri: String) {
                    if (isClickableLink(uri)) realHandler.openUri(uri)
                }
            }
        }
        CompositionLocalProvider(LocalUriHandler provides guardedHandler) {
            RichText(style = AiMarkdownStyle) { Markdown(sanitized) }
        }
    } else {
        Text(text)
    }
}

/** 用户 = 浅色容器右对齐（含发送中/失败态；working 期间的排队消息带「排队中」小标）。 */
@Composable
private fun UserBubble(message: UiMessage, showQueued: Boolean, onRetry: () -> Unit) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
        Surface(color = C.Surf2, shape = RoundedCornerShape(22.dp, 22.dp, 7.dp, 22.dp)) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                for (seg in segmentParts(message.parts)) when (seg) {
                    is Segment.Text -> Text(seg.text, fontSize = 14.5.sp, lineHeight = 21.sp, color = C.T1)
                    is Segment.Reasoning -> ThinkingCard(text = seg.text, streaming = false)
                    is Segment.Tools -> ToolCluster(seg.tools)
                }
                if (showQueued) {
                    Tag(
                        "排队中 · 本轮结束后处理",
                        modifier = Modifier.padding(top = 5.dp),
                    )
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
 *  （headline 纯函数带测试）；展开行带 resultPreview 预览区（失败时即错误视图，见
 *  [ToolPreview]）。
 *  块间外距已收编列表层（05 票）。 */
@Composable
private fun ToolCluster(tools: List<Part.Tool>, expandInitially: Boolean = false) {
    var expanded by rememberSaveable(tools.joinToString { it.toolUseId }) { mutableStateOf(expandInitially) }
    Column(
        Modifier.fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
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
 *  无预览（纯确认类）不渲染——不留空区。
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

/** 闭合簇折叠+展开：动词统计组头、成功/失败预览、无预览不出现空区。
 *  spacedBy(10dp) 模拟列表层块距（05 票）。 */
@Preview
@Composable
internal fun ToolClusterPreview() {
    val tools = listOf(
        pvTool("p1", "Read", "读 ChatScreen.kt", ToolResult(ok = true, preview = "@Composable\nfun ChatScreen(\n    snapshot: Snapshot,\n    onBack: () -> Unit,\n)")),
        pvTool("p2", "Bash", "跑单测", ToolResult(ok = true, preview = "SegmentsTest > 闭合摘要动词化统计 PASSED\nBUILD SUCCESSFUL in 9s")),
        pvTool("p3", "Bash", "npm run build", ToolResult(ok = false, preview = "sh: npm: command not found\ndid you mean: bun?")),
        pvTool("p4", "analyze_image", "分析截图", ToolResult(ok = true, preview = "这是 Android 手机截图…")),
        pvTool("p5", "WebSearch", "查 compose 剪贴板 API", ToolResult(ok = true)),
    )
    HerdrTheme {
        Column(Modifier.background(C.Bg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ToolCluster(tools)
            ToolCluster(tools, expandInitially = true)
        }
    }
}

/** 思考卡（05 票）：流式「思考中…」/ 收起「已思考」+摘要 / 长思考。 */
@Preview
@Composable
internal fun ThinkingCardPreview() {
    val longThought = (1..24).joinToString("\n\n") { "第 $it 段思考：考虑布局、间距与两源精度差的取舍，逐项排查候选方案。" }
    HerdrTheme {
        Column(Modifier.background(C.Bg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ThinkingCard(text = "正在分析流式渲染的两段式结构……", streaming = true)
            ThinkingCard(text = "先确认协议里已有 resultPreview。", streaming = false)
            ThinkingCard(text = longThought, streaming = false)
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

// —— chatv2 01 票 Roborazzi 基线（发送键三态 / 排队小标 / 链接白名单）——

/** 三态三景：idle+草稿=发送 / working+空草稿=停止+计时占位 / working+草稿=发送（排队）。 */
@Preview
@Composable
internal fun ComposerStatesPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ComposerBar(
                draft = "帮我看下这个报错", onDraftChange = {},
                working = false, blocked = false, failed = false, elapsed = null,
                onSend = {}, onInterrupt = {}, onRetry = {},
            )
            ComposerBar(
                draft = "", onDraftChange = {},
                working = true, blocked = false, failed = false, elapsed = "3m05s",
                onSend = {}, onInterrupt = {}, onRetry = {},
            )
            ComposerBar(
                draft = "跑完顺手部署", onDraftChange = {},
                working = true, blocked = false, failed = false, elapsed = "3m05s",
                onSend = {}, onInterrupt = {}, onRetry = {},
            )
        }
    }
}

// —— chatv2 04 票 Roborazzi 基线（确认卡停靠式）——

/** 停靠式底部区：确认卡停输入栏上方，输入栏常驻（blocked=禁发+停止键+「等待确认中…」）；
 *  工具权限卡 = 工具名 + 说明 + 入参摘要（长命令折行）+ 拒绝/批准，作答失败给提示。 */
@Preview
@Composable
internal fun DockedConfirmPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ConfirmPanel(
                prompt = Prompt(
                    terminal = "t1",
                    requestId = "r1",
                    content = PromptContent.Permission(
                        toolName = "Bash",
                        summary = "rm -rf build && ./gradlew assembleDebug --no-daemon -PbuildDir=/Users/demo/project/out",
                        description = "清理并重新构建",
                    ),
                ),
                error = "这个确认已在别处处理",
                onAnswer = {},
            )
            ComposerBar(
                draft = "确认完接着发这条", onDraftChange = {},
                working = false, blocked = true, failed = false, elapsed = null,
                onSend = {}, onInterrupt = {}, onRetry = {},
            )
        }
    }
}

/** 排队小标：queued 用户消息在 working 会话里带「排队中」。 */
@Preview
@Composable
internal fun QueuedBubblePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            UserBubble(
                UiMessage(id = "q1", role = "user", ts = "", parts = listOf(Part.Text("跑完部署")), queued = true),
                showQueued = true,
                onRetry = {},
            )
        }
    }
}

/** 链接白名单：http(s) 保持 tint 可点，file:// 与自定义 scheme 剥成纯文本。 */
@Preview
@Composable
internal fun LinkWhitelistPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            AiRich(
                text = "文档见 [官网](https://example.com/docs)；本地 [笔记](obsidian://open?vault=x)" +
                    " 与 [截图](file:///tmp/shot.png) 渲染为纯文本。",
                streaming = false,
            )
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

/** blocked 时的确认卡（04 票停靠式）：停靠输入栏上方的内联卡（不替换输入栏）。
 *  stateless-bridge 10：工具权限 = 工具名 + 说明 + 入参摘要 + 拒绝/批准（按 requestId 作答，
 *  撤卡等服务端 resolved）；本版答不了的类型只提示去 Mac。交互态裁形照总规矩 7。 */
@Composable
internal fun ConfirmPanel(prompt: Prompt, error: String?, onAnswer: (Boolean) -> Unit) {
    val permission = prompt.content as? PromptContent.Permission
    Column(
        Modifier.fillMaxWidth().background(C.Sheet, S.confirmPanelTop)
            .padding(horizontal = 18.dp, vertical = 16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("⚠", fontSize = 15.sp, color = C.Warn)
            Text(
                permission?.let { "Claude 想执行 ${it.toolName}" } ?: "Claude 在等你确认",
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = C.Warn,
            )
        }
        if (permission == null) {
            Text("这类确认手机上还答不了 · 去 Mac 处理", fontSize = 11.sp, color = C.T3, modifier = Modifier.padding(top = 10.dp))
            return@Column
        }
        if (permission.description.isNotBlank()) {
            Text(permission.description, fontSize = 13.sp, color = C.T1, modifier = Modifier.padding(top = 10.dp))
        }
        Text(
            permission.summary,
            fontSize = 11.5.sp,
            color = C.T2,
            lineHeight = 19.sp,
            fontFamily = FontFamily.Monospace,
            modifier = Modifier.padding(top = 8.dp, bottom = 14.dp),
        )
        if (error != null) {
            Text(error, fontSize = 11.sp, color = C.Warn, modifier = Modifier.padding(bottom = 10.dp))
        }
        Row(horizontalArrangement = Arrangement.spacedBy(9.dp), modifier = Modifier.fillMaxWidth()) {
            ConfirmChoice("拒绝", C.T1, Modifier.weight(1f)) { onAnswer(false) }
            ConfirmChoice("批准", C.Tint, Modifier.weight(1f)) { onAnswer(true) }
        }
    }
}

@Composable
private fun ConfirmChoice(label: String, color: androidx.compose.ui.graphics.Color, modifier: Modifier, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 13.5.sp,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = modifier
            .clip(RoundedCornerShape(14.dp)) // 总规矩 7：clip 先于 background/clickable
            .background(C.Surf2, RoundedCornerShape(14.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        textAlign = TextAlign.Center,
    )
}
