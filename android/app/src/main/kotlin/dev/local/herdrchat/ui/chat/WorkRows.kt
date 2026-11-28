package dev.local.herdrchat.ui.chat

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.widget.Toast
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Build
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.Psychology
import androidx.compose.material.icons.rounded.Public
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.SmartToy
import androidx.compose.material.icons.rounded.Terminal
import androidx.compose.material.icons.rounded.Visibility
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.ToolKind
import dev.local.herdrchat.chat.toolGroupSummary
import dev.local.herdrchat.chat.toolKind
import dev.local.herdrchat.chat.toolLabel
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.fadingEdges
import dev.local.herdrchat.ui.markdown.Mono
import dev.local.herdrchat.ui.markdown.mdShimmer
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/** 工具种类的图标（T3 Code workRowSymbolName 的 Android 侧对应物）。 */
internal fun toolIcon(kind: ToolKind): ImageVector = when (kind) {
    ToolKind.Command -> Icons.Rounded.Terminal
    ToolKind.Read -> Icons.Rounded.Visibility
    ToolKind.Edit -> Icons.Rounded.Edit
    ToolKind.Search -> Icons.Rounded.Search
    ToolKind.Web -> Icons.Rounded.Public
    ToolKind.Agent -> Icons.Rounded.SmartToy
    ToolKind.Plan -> Icons.Rounded.Check
    ToolKind.Ask -> Icons.Rounded.ChatBubble
    ToolKind.Skill -> Icons.Rounded.Bolt
    ToolKind.Other -> Icons.Rounded.Build
}

/**
 * 一组工具调用（对齐 T3 Code 的 work log，三层）：
 * - 单次调用不设组头，直接是那一行；
 * - 多次调用默认收成一行组头——进行中显示当前在跑的那件事（微光），结束后是整组汇总；
 * - 点组头展开成逐行列表（限高 [S.toolGroupMax]，超出内滚、上下缘渐隐），再点某一行看详情。
 * 审批 / 提问 / 错误提示不走这里（它们是独立面板，始终显示）。
 */
@Composable
internal fun ToolLogGroup(tools: List<Part.Tool>, working: Boolean, initiallyExpanded: Boolean = false) {
    if (tools.isEmpty()) return
    val live = working && tools.any { it.result == null }
    val latestLive = tools.lastOrNull { it.result == null }
    if (tools.size == 1) {
        ToolLogRow(tools.single(), live = live)
        return
    }
    var expanded by rememberSaveable(tools.joinToString(",") { it.toolUseId }) { mutableStateOf(initiallyExpanded) }
    val headerTool = latestLive ?: tools.last()
    WorkLogRow(
        icon = toolIcon(toolKind(headerTool.name)),
        iconTint = C.FgMuted,
        live = live,
        expanded = expanded,
        failed = tools.any { it.result?.ok == false },
        label = if (live) toolLabel(headerTool) else toolGroupSummary(tools),
        onToggle = { expanded = !expanded },
    )
    if (expanded) {
        Column(
            Modifier
                .heightIn(max = S.toolGroupMax)
                .fadingEdges(top = S.edgeFade, bottom = S.edgeFade)
                .verticalScroll(rememberScrollState()),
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
                    .padding(top = 2.dp, bottom = 4.dp, end = 8.dp)
                    .heightIn(max = S.toolDetailMax)
                    .verticalScroll(rememberScrollState()),
            )
        }
    }
}

/**
 * 思考块：大脑图标 + 「思考中 / 已思考」；思考进行中文本直接摊开（限高内滚），
 * 结束后收起，点行展开。文本走纯文本不走 markdown——长思考重解析会卡。
 */
@Composable
internal fun ThinkingBlock(text: String, streaming: Boolean) {
    var expanded by rememberSaveable(text.hashCode()) { mutableStateOf(false) }
    val hasText = text.isNotBlank()
    val open = expanded || streaming
    Column(Modifier.fillMaxWidth()) {
        WorkLogRow(
            icon = Icons.Rounded.Psychology,
            iconTint = C.FgMuted,
            live = streaming,
            expanded = open,
            label = if (streaming) "思考中" else "已思考",
            onToggle = if (hasText) ({ expanded = !expanded }) else null,
        )
        if (open && hasText) {
            Text(
                text,
                fontSize = Ty.rowSize,
                lineHeight = Ty.rowLine,
                color = C.FgMuted,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = S.toolIconSlot + 6.dp, top = 4.dp, bottom = 4.dp)
                    .heightIn(max = S.thinkingMax)
                    .fadingEdges(top = 0.dp, bottom = S.edgeFade)
                    .verticalScroll(rememberScrollState()),
            )
        }
    }
}

/**
 * 工作日志的一行（工具行 / 组头 / 思考行共用）：24dp 图标格（图标 14）+ 单行标签
 * （14sp、弱化色）+ 右侧「已复制」、失败 ✕、展开箭头（均 11pt，占 16dp 格）。
 * 最小高 32、按下裁 6dp 圆角；[live] 时标签带微光。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun WorkLogRow(
    icon: ImageVector,
    iconTint: Color,
    label: String,
    live: Boolean,
    expanded: Boolean,
    onToggle: (() -> Unit)?,
    failed: Boolean = false,
    copied: Boolean = false,
    onLongPress: (() -> Unit)? = null,
) {
    val clickable = Modifier.combinedClickable(
        enabled = onToggle != null || onLongPress != null,
        onLongClick = onLongPress,
        onClick = { onToggle?.invoke() },
    )
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = S.toolRowMin)
            .clip(S.toolRowPress)
            .then(clickable)
            .padding(horizontal = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(S.toolIconSlot), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = iconTint, modifier = Modifier.size(14.dp))
        }
        Text(
            label,
            modifier = Modifier
                .weight(1f)
                .padding(start = 6.dp)
                .then(if (live) Modifier.mdShimmer() else Modifier),
            fontSize = Ty.rowSize,
            lineHeight = Ty.rowLine,
            color = C.FgMuted,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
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
            Box(Modifier.size(16.dp), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Close, contentDescription = "失败", tint = C.Danger.copy(alpha = 0.4f), modifier = Modifier.size(11.dp))
            }
        }
        if (onToggle != null) {
            Box(Modifier.size(16.dp), contentAlignment = Alignment.Center) {
                Icon(
                    if (expanded) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.KeyboardArrowDown,
                    contentDescription = if (expanded) "收起" else "展开",
                    tint = C.FgMuted,
                    modifier = Modifier.size(11.dp),
                )
            }
        }
    }
}

private fun copyText(context: Context, text: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("tool", text))
    Toast.makeText(context, "已复制", Toast.LENGTH_SHORT).show()
}
