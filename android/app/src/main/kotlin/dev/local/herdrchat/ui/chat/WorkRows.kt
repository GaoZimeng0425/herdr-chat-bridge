package dev.local.herdrchat.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.ToolKind
import dev.local.herdrchat.chat.toolGroupSummary
import dev.local.herdrchat.chat.toolKind
import dev.local.herdrchat.chat.toolLabel
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.markdown.MarkdownContent
import dev.local.herdrchat.ui.markdown.Mono
import dev.local.herdrchat.ui.markdown.mdShimmer
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import kotlinx.coroutines.delay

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
 * - 点组头展开成逐行列表（限高 [S.toolGroupMax]，超出内滚、溢出侧的边缘渐隐），再点某一行看详情。
 * 审批 / 提问 / 错误提示不走这里（它们是独立面板，始终显示）。
 */
@Composable
internal fun ToolLogGroup(tools: List<Part.Tool>, working: Boolean, initiallyExpanded: Boolean = false) {
    if (tools.isEmpty()) return
    val liveTool = if (working) tools.lastOrNull { it.result == null } else null
    val live = liveTool != null
    if (tools.size == 1) {
        ToolLogRow(tools.single(), live = live)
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
            tools.forEach { ToolLogRow(it, live = false) }
        }
    }
}

/** 单次工具调用：图标 + 标签（服务端给的摘要）+ 失败标记 + 展开箭头；点开看输出，长按复制。 */
@Composable
internal fun ToolLogRow(tool: Part.Tool, live: Boolean, initiallyExpanded: Boolean = false) {
    var expanded by rememberSaveable(tool.toolUseId) { mutableStateOf(initiallyExpanded) }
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
    Column(Modifier.fillMaxWidth()) {
        WorkLogRow(
            icon = toolIcon(toolKind(tool.name)),
            iconTint = if (failed) C.Danger.copy(alpha = 0.4f) else C.FgMuted,
            live = live,
            expanded = expanded,
            failed = failed,
            copied = copied,
            label = toolLabel(tool),
            onToggle = if (preview != null) ({ expanded = !expanded }) else null,
            onLongPress = {
                copyText(context, listOfNotNull(tool.summary.takeIf { it.isNotBlank() }, preview).joinToString("\n"))
                copied = true
            },
        )
        if (expanded && preview != null) {
            Text(
                preview,
                fontFamily = Mono,
                fontSize = Ty.captionSize,
                lineHeight = Ty.captionLine,
                color = C.FgMuted,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 1.75.dp, bottom = 3.5.dp, end = 8.dp) // T3 pt-0.5 pb-1 paddingRight 8
                    .heightIn(max = S.toolDetailMax)
                    .verticalScroll(rememberScrollState()),
            )
        }
    }
}

private const val COPIED_FEEDBACK_MS = 1_200L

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
                    contentDescription = if (expanded) "收起" else "展开",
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
private fun Modifier.scrollEdges(state: ScrollState, edge: Dp = S.edgeFade): Modifier =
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

private fun copyText(context: Context, text: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("tool", text))
    Toast.makeText(context, "已复制", Toast.LENGTH_SHORT).show()
}
