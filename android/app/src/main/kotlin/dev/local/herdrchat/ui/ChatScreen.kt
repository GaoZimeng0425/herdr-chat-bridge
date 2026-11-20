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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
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
import dev.local.herdrchat.chat.SendState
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
    LaunchedEffect(snapshot.messages.size) {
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
                MessageBubble(message, onRetry)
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
private fun MessageBubble(message: UiMessage, onRetry: () -> Unit) {
    val mine = message.role == "user"
    Box(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
        contentAlignment = if (mine) Alignment.CenterEnd else Alignment.CenterStart,
    ) {
        Surface(
            color = if (mine) MaterialTheme.colorScheme.primaryContainer
            else MaterialTheme.colorScheme.surfaceVariant,
            shape = RoundedCornerShape(12.dp),
            modifier = Modifier.widthIn(max = 320.dp),
        ) {
            Column(Modifier.padding(10.dp)) {
                for ((index, part) in message.parts.withIndex()) {
                    when (part) {
                        is Part.Text -> Text(part.text, style = MaterialTheme.typography.bodyMedium)
                        is Part.Tool -> ToolLine(part)
                    }
                    if (index != message.parts.lastIndex) Spacer(Modifier.padding(2.dp))
                }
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

@Composable
private fun ToolLine(part: Part.Tool) {
    val mark = when {
        part.result == null -> "…"
        part.result.ok -> "✓"
        else -> "✗"
    }
    Text(
        "⚙ ${part.name}: ${part.summary} [$mark]",
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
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
