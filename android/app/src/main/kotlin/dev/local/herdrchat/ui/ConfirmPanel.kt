package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.QuestionResponse
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** blocked 时的确认卡（04 票停靠式）：停靠输入栏上方的内联卡（不替换输入栏）。
 *  stateless-bridge 10：工具权限 = 工具名 + 说明 + 入参摘要 + 拒绝/批准（按 requestId 作答，
 *  撤卡等服务端 resolved）；11：选择题见 [QuestionPanel]；本版答不了的类型只提示去 Mac。
 *  交互态裁形照总规矩 7。 */
@Composable
internal fun ConfirmPanel(
    prompt: Prompt,
    error: String?,
    onAnswer: (Boolean) -> Unit,
    onAnswerQuestion: (List<QuestionResponse>) -> Unit = {},
) {
    val content = prompt.content
    if (content is PromptContent.Question) {
        QuestionPanel(prompt.requestId, content.questions, error, onAnswerQuestion)
        return
    }
    val permission = content as? PromptContent.Permission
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
private fun ConfirmChoice(label: String, color: Color, modifier: Modifier, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 13.5.sp,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = modifier
            .clip(S.confirmChoice) // 总规矩 7：clip 先于 background/clickable
            .background(C.Surf2, S.confirmChoice)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        textAlign = TextAlign.Center,
    )
}

/** 作答失败提示（卡已撤时单独停靠在输入栏上方）。 */
@Composable
internal fun PromptErrorLine(text: String) {
    Text(
        text,
        fontSize = 11.sp,
        color = C.Warn,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 6.dp),
    )
}
