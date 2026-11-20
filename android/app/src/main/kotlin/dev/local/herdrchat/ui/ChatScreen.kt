package dev.local.herdrchat.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.Segment
import dev.local.herdrchat.chat.SendState
import dev.local.herdrchat.chat.running
import dev.local.herdrchat.chat.segmentParts
import dev.local.herdrchat.chat.summary
import com.halilibo.richtext.markdown.Markdown
import com.halilibo.richtext.ui.material3.RichText
import androidx.compose.material3.ProvideTextStyle
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Part

/** 聊天页：气泡流 + 工具行 + 确认卡片 + 输入框（发送中/失败对账态）。 */
@Composable
fun ChatScreen(
    snapshot: Snapshot,
    onBack: () -> Unit,
    onSend: (String) -> Unit,
    onRetry: () -> Unit,
    onInterrupt: () -> Unit,
    onAnswer: (List<String>) -> Unit,
) {
    val agent = snapshot.agents.firstOrNull { it.terminal == snapshot.openTerminal }
    var input by remember { mutableStateOf("") }
    val listState = rememberLazyListState()
    val lastParts = snapshot.messages.lastOrNull()?.parts?.size ?: 0
    LaunchedEffect(snapshot.messages.size, lastParts) {
        if (snapshot.messages.isNotEmpty()) listState.animateScrollToItem(snapshot.messages.size - 1)
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回")
            }
            Column(Modifier.weight(1f)) {
                Text(agent?.title?.ifBlank { agent.cwd } ?: snapshot.openTerminal ?: "",
                    style = MaterialTheme.typography.titleMedium, maxLines = 1)
                Text(stateLabel(agent?.state), style = MaterialTheme.typography.labelSmall,
                    color = stateColor(agent?.state))
            }
            OutlinedButton(onClick = onInterrupt) { Text("打断") }
        }

        LazyColumn(Modifier.weight(1f), state = listState) {
            snapshot.prompt?.let { prompt ->
                item("prompt") {
                    PromptCard(prompt, onAnswer)
                }
            }
            items(snapshot.messages, key = { it.id }) { message ->
                val isLast = message.id == snapshot.messages.lastOrNull()?.id
                MessageBubble(
                    message = message,
                    streaming = isLast && message.role == "assistant" && agent?.state == "working",
                    onRetry = onRetry,
                )
            }
        }

        val failed = snapshot.messages.lastOrNull { it.sendState == SendState.Failed } != null
        Row(
            Modifier.fillMaxWidth().padding(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            OutlinedTextField(
                value = input,
                onValueChange = { input = it },
                modifier = Modifier.weight(1f),
                placeholder = { Text(if (failed) "发送失败，点这里右侧重试" else "发一句话给 Claude…") },
                maxLines = 4,
            )
            IconButton(
                onClick = {
                    if (input.isNotBlank()) {
                        onSend(input.trim())
                        input = ""
                    } else if (failed) {
                        onRetry()
                    }
                },
            ) {
                Icon(Icons.AutoMirrored.Filled.Send, contentDescription = "发送")
            }
        }
    }
}

@Composable
private fun MessageBubble(message: UiMessage, streaming: Boolean, onRetry: () -> Unit) {
    val mine = message.role == "user"
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
        contentAlignment = if (mine) Alignment.CenterEnd else Alignment.CenterStart,
    ) {
        Surface(
            color = if (mine) MaterialTheme.colorScheme.primaryContainer
            else MaterialTheme.colorScheme.surfaceVariant,
            shape = RoundedCornerShape(12.dp),
            modifier = Modifier.widthIn(max = 330.dp),
        ) {
            Column(Modifier.padding(10.dp)) {
                for (segment in segmentParts(message.parts)) {
                    when (segment) {
                        is Segment.Text ->
                            if (mine) {
                                Text(segment.text, style = MaterialTheme.typography.bodyMedium)
                            } else {
                                // assistant 输出是 markdown（代码块/列表/表格）
                                ProvideTextStyle(MaterialTheme.typography.bodyMedium) {
                                    RichText { Markdown(segment.text) }
                                }
                            }
                        is Segment.Tools -> ToolClusterCard(segment)
                    }
                }
                if (streaming) StreamingCursor()
                when (message.sendState) {
                    SendState.Sending -> Text("发送中…", style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    SendState.Failed -> Text(
                        "发送失败，点我重试",
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.padding(top = 4.dp).clickable { onRetry() },
                    )
                    else -> {}
                }
            }
        }
    }
}

/** 工具簇：默认折叠成一行摘要，点开展开逐行；有工具在跑时带转圈。 */
@Composable
private fun ToolClusterCard(cluster: Segment.Tools) {
    var expanded by rememberSaveable(cluster.tools.joinToString { it.toolUseId }) { mutableStateOf(false) }
    Surface(
        color = MaterialTheme.colorScheme.surface.copy(alpha = 0.6f),
        shape = RoundedCornerShape(8.dp),
        modifier = Modifier.fillMaxWidth().padding(vertical = 2.dp).clickable { expanded = !expanded },
    ) {
        Column(Modifier.padding(horizontal = 8.dp, vertical = 6.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (cluster.running) {
                    CircularProgressIndicator(strokeWidth = 1.5.dp, modifier = Modifier.size(12.dp))
                    Spacer(Modifier.width(6.dp))
                } else {
                    Text("⚙ ", style = MaterialTheme.typography.bodySmall)
                }
                Text(
                    cluster.summary() + if (expanded) "" else " ▸",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f),
                )
            }
            if (expanded) {
                for (tool in cluster.tools) {
                    val mark = when {
                        tool.result == null -> "…"
                        tool.result.ok -> "✓"
                        else -> "✗"
                    }
                    Text(
                        "${tool.name}: ${tool.summary} [$mark]",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(start = 14.dp, top = 2.dp),
                    )
                }
            }
        }
    }
}

/** 块级流的「正在输出」光标：闪烁 ▍。 */
@Composable
private fun StreamingCursor() {
    val alpha = rememberInfiniteTransition(label = "cursor").animateFloat(
        initialValue = 0.15f, targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(600)), label = "alpha",
    ).value
    Text("▍", color = MaterialTheme.colorScheme.primary.copy(alpha = alpha))
}

@Composable
private fun PromptCard(prompt: dev.local.herdrchat.net.ServerFrame.Prompt, onAnswer: (List<String>) -> Unit) {
    Surface(
        color = MaterialTheme.colorScheme.tertiaryContainer,
        shape = RoundedCornerShape(12.dp),
        modifier = Modifier.fillMaxWidth().padding(12.dp),
    ) {
        Column(Modifier.padding(12.dp)) {
            Text("需要确认", style = MaterialTheme.typography.titleSmall)
            Spacer(Modifier.padding(4.dp))
            Text(prompt.screen.take(2000), style = MaterialTheme.typography.bodySmall, maxLines = 12)
            if (prompt.options.isNotEmpty()) {
                Spacer(Modifier.padding(8.dp))
                prompt.options.forEach { option ->
                    OutlinedButton(onClick = { onAnswer(option.keys) }, modifier = Modifier.padding(vertical = 2.dp)) {
                        Text(option.label)
                    }
                }
            } else {
                Text("（无解析出选项，去 Mac 上处理）", style = MaterialTheme.typography.labelSmall)
            }
        }
    }
}
