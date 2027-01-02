package dev.local.herdrchat.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.ToolKind
import dev.local.herdrchat.chat.inlineDiffSections
import dev.local.herdrchat.chat.isLiveTool
import dev.local.herdrchat.chat.showsInlineDiff
import dev.local.herdrchat.chat.toolGroupSummary
import dev.local.herdrchat.chat.toolKind
import dev.local.herdrchat.chat.toolLabel
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.ui.AppToast
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.SkeletonArea
import dev.local.herdrchat.ui.SkeletonCodeLines
import dev.local.herdrchat.ui.markdown.MarkdownContent
import dev.local.herdrchat.ui.markdown.Mono
import dev.local.herdrchat.ui.markdown.mdShimmer
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

/** 工具种类的图标（T3 Code workRowSymbolName 的 Android 侧对应物）。 */
internal fun toolIcon(kind: ToolKind): ImageVector = when (kind) {
    ToolKind.Command -> HerdrIcons.ToolCommand
    ToolKind.Read -> HerdrIcons.ToolRead
    ToolKind.Edit -> HerdrIcons.ToolEdit
    ToolKind.Search -> HerdrIcons.ToolSearch
    ToolKind.Web -> HerdrIcons.ToolWeb
    ToolKind.Agent -> HerdrIcons.ToolAgent
    ToolKind.Plan -> HerdrIcons.ToolPlan
    ToolKind.Ask -> HerdrIcons.ToolAsk
    ToolKind.Skill -> HerdrIcons.ToolSkill
    ToolKind.Other -> HerdrIcons.ToolOther
}

/** 组头的图标：同一种工具组成的组用该种图标，混合组用统一的图标（T3 toolGroupSummaryKind）。 */
private fun groupHeaderIcon(tools: List<Part.Tool>): ImageVector {
    val kinds = tools.map { toolKind(it.name) }.distinct()
    return if (kinds.size == 1) toolIcon(kinds.single()) else HerdrIcons.ToolMixed
}

/**
 * 一组工具调用（对齐 T3 Code 的 work log，三层）：
 * - 单次调用不设组头，直接是那一行；
 * - 多次调用默认收成一行组头——进行中显示当前在跑的那件事（带微光），结束后是整组汇总；
 * - 点组头展开成逐行列表（限高 [S.toolGroupMax]，超出内滚、溢出侧的边缘渐隐），再点某一行打开这次调用的详情（tool-detail）；
 *   进行中的卡（还没落盘、没有调用号）点不开。改动类工具的行（[showsInlineDiff]，moshi-parity 06）给了 [loadDetail] 时
 *   点开先在行下内联看 diff，不从这里跳详情页。
 * 审批 / 提问 / 错误提示不走这里（它们是独立面板，始终显示）。
 */
@Composable
internal fun ToolLogGroup(
    tools: List<Part.Tool>,
    working: Boolean,
    initiallyExpanded: Boolean = false,
    /** 点一行打开这次调用的详情（tool-detail）；null = 行不可点。 */
    onOpen: ((Part.Tool) -> Unit)? = null,
    /** 按调用号取详情（行下内联改动用，moshi-parity 06）；null = 没有内联。 */
    loadDetail: (suspend (toolUseId: String) -> ToolDetail)? = null,
) {
    if (tools.isEmpty()) return
    val liveTool = if (working) tools.lastOrNull { it.result == null } else null
    val live = liveTool != null
    val loaderFor: (Part.Tool) -> (suspend () -> ToolDetail)? =
        loadDetail?.let { load -> { tool -> { load(tool.toolUseId) } } } ?: { null }
    if (tools.size == 1) {
        val single = tools.single()
        ToolLogRow(single, live = live, onOpen = onOpen?.let { open -> { open(single) } }, loadDetail = loaderFor(single))
        return
    }
    var expanded by rememberSaveable(tools.joinToString(",") { it.toolUseId }) { mutableStateOf(initiallyExpanded) }
    WorkLogRow(
        icon = if (liveTool != null) toolIcon(toolKind(liveTool.name)) else groupHeaderIcon(tools),
        live = live,
        expanded = expanded,
        label = if (liveTool != null) toolLabel(liveTool) else toolGroupSummary(tools),
        onToggle = { expanded = !expanded },
    )
    if (expanded) {
        val scroll = rememberScrollState()
        Column(
            Modifier
                .heightIn(max = S.toolGroupMax)
                .scrollEdges(scroll)
                .verticalScroll(scroll),
            verticalArrangement = Arrangement.spacedBy(S.toolGap),
        ) {
            tools.forEach { ToolLogRow(it, live = false, onOpen = onOpen?.let { open -> { open(it) } }, loadDetail = loaderFor(it)) }
        }
    }
}

/**
 * 单次工具调用：图标 + 标签（服务端给的摘要）+ 失败标记 + 展开箭头；点开看这次调用的详情（[onOpen]，进行中的卡没有、
 * 点不开），长按复制摘要与预览。改动类工具（[showsInlineDiff]）给了 [loadDetail] 时点开是在行下内联看 diff
 * （[InlineDiff]，moshi-parity 06），详情页从内联块末尾进。
 */
@Composable
internal fun ToolLogRow(
    tool: Part.Tool,
    live: Boolean,
    onOpen: (() -> Unit)? = null,
    loadDetail: (suspend () -> ToolDetail)? = null,
) {
    var copied by remember { mutableStateOf(false) }
    // 「已复制」只亮一下（T3 1.2 秒后复位）
    LaunchedEffect(copied) {
        if (copied) {
            delay(COPIED_FEEDBACK_MS)
            copied = false
        }
    }
    val preview = tool.result?.preview?.takeIf { it.isNotBlank() }
    val failed = tool.result?.ok == false
    val context = LocalContext.current
    val inline = loadDetail != null && showsInlineDiff(tool)
    var expanded by rememberSaveable(tool.toolUseId) { mutableStateOf(false) }
    // 点行：进行中的卡点不开；改动类工具开 / 收行下内联；其余开详情页
    val toggle: (() -> Unit)? = when {
        isLiveTool(tool) -> null
        inline -> {
            { expanded = !expanded }
        }
        else -> onOpen
    }
    Column(Modifier.fillMaxWidth()) {
        WorkLogRow(
            icon = toolIcon(toolKind(tool.name)),
            iconTint = if (failed) C.Danger.copy(alpha = 0.4f) else C.FgMuted,
            live = live,
            expanded = expanded,
            opensDetail = !inline,
            failed = failed,
            copied = copied,
            label = toolLabel(tool),
            onToggle = toggle,
            onLongPress = {
                copyText(context, listOfNotNull(tool.summary.takeIf { it.isNotBlank() }, preview).joinToString("\n"))
                copied = true
            },
        )
        if (inline && expanded && loadDetail != null) {
            InlineDiff(load = loadDetail, onOpenFull = onOpen)
        }
    }
}

/**
 * 行下的内联改动（DESIGN.md `inline-diff`，moshi-parity 06，对标 Moshi Patch 卡展开的红绿块）：展开时按调用号取一次详情，
 * 只画改动段（逐行着色同工具详情页：加 md-success、删 md-danger、`@@` tint），等宽 md-caption 刻度、代码块底与外框、
 * 限高 tool-group-max 内滚（溢出侧渐隐）；缩进同思考块正文。末尾一行「完整详情 ›」开整屏详情页（tool-detail）。
 * 取的时候同一个框里摆骨架；拿不到「点按重试」（不自动重试）；详情里没有改动段时只剩「完整详情 ›」。
 */
@Composable
private fun InlineDiff(load: suspend () -> ToolDetail, onOpenFull: (() -> Unit)?) {
    var attempt by remember { mutableIntStateOf(0) }
    var state by remember { mutableStateOf<ToolDetailState>(ToolDetailState.Loading) }
    LaunchedEffect(attempt) {
        state = ToolDetailState.Loading
        state = try {
            ToolDetailState.Loaded(load())
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            ToolDetailState.Failed
        }
    }
    val detail = (state as? ToolDetailState.Loaded)?.detail
    val diffs = remember(detail) { detail?.let(::inlineDiffSections).orEmpty() }
    Column(
        Modifier
            .fillMaxWidth()
            .padding(start = S.thinkingIndent, top = 3.5.dp, bottom = 3.5.dp),
    ) {
        when (state) {
            ToolDetailState.Loading -> Box(Modifier.diffFrame()) {
                SkeletonArea("加载中…") { SkeletonCodeLines(DiffSkeletonLines, raised = true) }
            }
            ToolDetailState.Failed -> Text(
                "拿不到这次调用的详情 · 点按重试",
                fontSize = Ty.labelSize,
                color = C.T2,
                modifier = Modifier
                    .clip(S.childRow) // 总规矩 7
                    .clickable { attempt++ }
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            )
            is ToolDetailState.Loaded -> if (diffs.isNotEmpty()) {
                val scroll = rememberScrollState()
                Column(
                    Modifier.diffFrame(Modifier.scrollEdges(scroll).verticalScroll(scroll)),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    diffs.forEach { section ->
                        val text = remember(section.text) { diffText(section.text) }
                        Text(text, fontFamily = Mono, fontSize = Ty.captionSize, lineHeight = Ty.captionLine, color = C.T2)
                    }
                }
            }
        }
        if (onOpenFull != null) {
            Text(
                "完整详情 ›",
                fontSize = Ty.labelSize,
                color = C.Tint,
                modifier = Modifier
                    .clip(S.childRow) // 总规矩 7
                    .clickable(onClick = onOpenFull)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
            )
        }
    }
}

/** 内联改动的框：取到前后是同一个；[scroll] 插在框与内距之间。 */
private fun Modifier.diffFrame(scroll: Modifier = Modifier): Modifier = this
    .fillMaxWidth()
    .heightIn(max = S.toolGroupMax)
    .clip(S.codeFrame)
    .background(C.Card, S.codeFrame)
    .border(1.dp, C.Border, S.codeFrame)
    .then(scroll)
    .padding(10.dp)

/** 改动骨架每行占多宽。 */
private val DiffSkeletonLines = listOf(0.5f, 0.86f, 0.72f, 0.9f, 0.58f)

/** 「已复制」亮多久（工具行与工具详情页共用；T3 1.2 秒后复位）。 */
internal const val COPIED_FEEDBACK_MS = 1_200L

/**
 * 思考块（对齐 T3 的 thought 行与 reasoning 组）：
 * - 进行中且还没展开：行头直接显示至多 4 行思路（弱化色），下面跟一行带微光的「思考中」；点一下展开全文；
 * - 展开后：思考全文按 markdown 渲染（正文刻度），限高内滚；
 * - 结束后默认收起，行头是「已思考」。
 * 与 T3 的一处结构差：T3 把思考和紧随的工具调用放进同一组、思路预览挂在工具组的组头上；
 * 这边的思考与工具是两种独立的块，思路预览只出现在思考块自己这里。
 */
@Composable
internal fun ThinkingBlock(text: String, streaming: Boolean) {
    // 按位置记状态即可：流式期间文本每个增量都在变，拿文本当键会把展开状态一拍一拍地重置
    var expanded by rememberSaveable { mutableStateOf(false) }
    val hasText = text.isNotBlank()
    Column(Modifier.fillMaxWidth()) {
        // 进行中且还没展开：先给至多 4 行思路（大脑图标顶对齐）
        if (streaming && hasText && !expanded) {
            WorkLogRow(
                icon = HerdrIcons.Thinking,
                iconTint = C.FgMuted,
                live = false,
                expanded = false,
                label = text,
                maxLines = THOUGHT_PREVIEW_LINES,
                onToggle = { expanded = true },
            )
        }
        // 思路行下面跟一行带微光的「思考中」；结束后收成「已思考」
        WorkLogRow(
            icon = HerdrIcons.Thinking,
            iconTint = C.FgMuted,
            live = streaming,
            expanded = expanded,
            label = if (streaming) "思考中" else "已思考",
            onToggle = if (hasText) ({ expanded = !expanded }) else null,
        )
        if (expanded && hasText) {
            val scroll = rememberScrollState()
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(start = S.thinkingIndent, top = 3.5.dp, bottom = 3.5.dp) // T3 py-1
                    .heightIn(max = S.thinkingMax)
                    .scrollEdges(scroll)
                    .verticalScroll(scroll),
            ) {
                MarkdownContent(text)
            }
        }
    }
}

private const val THOUGHT_PREVIEW_LINES = 4

/**
 * 会话内统一的等待回复行：发送在途或 AI 处理空档（尚无思考 / 工具 / 进行中正文）时
 * 挂在列表末尾，复用微光工作行（与「思考中」同尺寸同图标格，过渡无跳动）。
 */
@Composable
internal fun WaitingReplyRow() {
    WorkLogRow(
        icon = HerdrIcons.Thinking,
        iconTint = C.FgMuted,
        live = true,
        expanded = false,
        label = "等待回复…",
        onToggle = null,
    )
}

/**
 * 工作日志的一行（工具行 / 组头 / 思考行共用）：21dp 图标格（图标 14）+ 标签（14sp、
 * 弱化色、单行省略）+ 右侧「已复制」、失败 ✕、展开箭头（均 11dp，占 14dp 格）。
 * 最小高 28、按下裁 6dp 圆角；[live] 时「图标 + 标签」整体带微光。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun WorkLogRow(
    icon: ImageVector,
    label: String,
    live: Boolean,
    expanded: Boolean,
    onToggle: (() -> Unit)?,
    iconTint: Color = C.FgMuted,
    failed: Boolean = false,
    copied: Boolean = false,
    maxLines: Int = 1,
    onLongPress: (() -> Unit)? = null,
    /** 点了是打开这一行的详情（tool-detail），不是展开收起：箭头的说明随之不同。 */
    opensDetail: Boolean = false,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = S.toolRowMin)
            .clip(S.toolRowPress)
            .combinedClickable(
                enabled = onToggle != null || onLongPress != null,
                onLongClick = onLongPress,
                onClick = { onToggle?.invoke() },
            )
            .padding(horizontal = S.toolRowPadding),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            // 不占满剩余宽度：微光只扫到文字末尾（T3 的扫程是内容宽度）
            Modifier.weight(1f, fill = false).then(if (live) Modifier.mdShimmer() else Modifier),
            // 多行的思路预览图标顶对齐（T3 items-start），单行行居中
            verticalAlignment = if (maxLines > 1) Alignment.Top else Alignment.CenterVertically,
        ) {
            Box(Modifier.size(S.toolIconSlot), contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(14.dp))
            }
            Text(
                label,
                modifier = Modifier
                    .weight(1f)
                    .padding(start = S.toolIconGap),
                fontSize = Ty.rowSize,
                lineHeight = Ty.rowLine,
                color = C.FgMuted,
                maxLines = maxLines,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (copied) {
            Text(
                "已复制",
                modifier = Modifier.padding(end = 4.dp),
                fontSize = Ty.microSize,
                fontWeight = FontWeight.Medium,
                color = C.Success,
            )
        }
        if (failed) {
            Box(Modifier.size(S.toolMarkSlot), contentAlignment = Alignment.Center) {
                Icon(HerdrIcons.FailureMark, contentDescription = "失败", tint = C.Danger.copy(alpha = 0.4f), modifier = Modifier.size(11.dp))
            }
            Spacer(Modifier.width(S.toolMarkGap))
        }
        if (onToggle != null) {
            Box(Modifier.size(S.toolMarkSlot), contentAlignment = Alignment.Center) {
                Icon(
                    if (expanded) HerdrIcons.ExpandLess else HerdrIcons.ExpandMore,
                    contentDescription = when {
                        expanded -> "收起"
                        opensDetail -> "查看详情"
                        else -> "展开"
                    },
                    tint = C.FgMuted,
                    modifier = Modifier.size(11.dp),
                )
            }
        }
    }
}

/**
 * 内滚区域的边缘渐隐（T3 的 EdgeFade）：只在那一侧还有内容没露出来时才画，内容放得下就不出现。
 */
internal fun Modifier.scrollEdges(state: ScrollState, edge: Dp = S.edgeFade): Modifier =
    graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            drawContent()
            val e = edge.toPx()
            val h = size.height
            if (h <= e) return@drawWithContent
            if (state.canScrollBackward) {
                drawRect(
                    Brush.verticalGradient(0f to Color.Transparent, e / h to Color.Black, startY = 0f, endY = h),
                    blendMode = BlendMode.DstIn,
                )
            }
            if (state.canScrollForward) {
                drawRect(
                    Brush.verticalGradient(0f to Color.Black, 1f - e / h to Color.Black, 1f to Color.Transparent, startY = 0f, endY = h),
                    blendMode = BlendMode.DstIn,
                )
            }
        }

internal fun copyText(context: Context, text: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("tool", text))
    AppToast.show(context, "已复制")
}

/**
 * 长按复制（moshi-parity 03，对标 Moshi Chat View 的长按消息）：按住这块文字把 [text] 复制进剪贴板（原文，
 * markdown 不转义）。只认长按——不占点击、不画按压底、不进「可点」语义；按住期间一动超过触容差就被列表的滚动
 * 接手（算取消），提前抬起也算取消。挂在 markdown 的段落 / 标题 / 列表项文字自己身上（[MarkdownContent] 的
 * `longPressCopyText`），不挂外层：带链接的段落里 Text 自带的链接点按处理会先把整段的按下消费掉，外层的识别器
 * 根本收不到——所以这里**不要求按下未被消费**。[skipAt] = 按下的位置要不要让给别人（段落用它判「按在链接上」：
 * 链接归 Text 自己处理，长按在链接上不复制）。「展开全文」行、工具行、重试这些可点件不在段落里，各管各的。
 */
@Composable
internal fun Modifier.longPressCopy(text: String, skipAt: (Offset) -> Boolean = { false }): Modifier {
    val context = LocalContext.current
    // 不拿 text 当 key：流式的正文每个片段都在变，手势识别器不能跟着一遍遍重起
    val current by rememberUpdatedState(text)
    val currentSkip by rememberUpdatedState(skipAt)
    return pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            var canceled = false
            val released = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                // 抬起 = 返回那次变化；被别处接手（拖成了滚动）或移出这块 = null
                waitForUpOrCancellation().also { if (it == null) canceled = true }
            }
            // 超时 = 长按成立；提前抬起、被接走、按在要让出去的位置都不算
            if (released == null && !canceled && !currentSkip(down.position)) copyText(context, current)
        }
    }
}

/** 内联改动还没取到：同一个框里摆骨架。 */
@Preview(widthDp = 390)
@Composable
internal fun InlineDiffLoadingPreview() = HerdrTheme {
    Box(Modifier.background(C.Bg)) { InlineDiff(load = { awaitCancellation() }, onOpenFull = {}) }
}
