package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.net.Prompt
import dev.local.herdrchat.net.PromptContent
import dev.local.herdrchat.net.QuestionResponse
import dev.local.herdrchat.ui.markdown.mdShimmer
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/** blocked 时的确认卡（04 票停靠式）：停靠输入栏上方的内联卡（不替换输入栏）。
 *  stateless-bridge 10：工具权限 = 工具名 + 说明 + 入参摘要 + 拒绝/批准；11：选择题见 [QuestionPanel]；
 *  12：读屏兜底 = 屏幕原文（等宽、限高可滚、贴底）+ 竖排选项（认不出选项只提示去 Mac）；
 *  本版答不了的类型只提示去 Mac。作答带这张卡的 requestId（点击与换卡之间不串到下一条），
 *  提交中（[answering]）禁用交互并提示「提交中…」，撤卡等服务端 resolved。交互态裁形照总规矩 7。 */
@Composable
internal fun ConfirmPanel(
    prompt: Prompt,
    error: String?,
    answering: Boolean = false,
    onAnswer: (requestId: String, allow: Boolean) -> Unit,
    onAnswerQuestion: (requestId: String, responses: List<QuestionResponse>) -> Unit,
    onAnswerScreen: (requestId: String, option: Int) -> Unit,
) {
    when (val content = prompt.content) {
        is PromptContent.Questions -> QuestionPanel(prompt.requestId, content.questions, error, answering = answering) {
            onAnswerQuestion(prompt.requestId, it)
        }
        is PromptContent.Permission -> ConfirmShell("Claude 想执行 ${content.toolName}") {
            if (content.description.isNotBlank()) {
                Text(content.description, fontSize = 13.sp, color = C.T1, modifier = Modifier.padding(top = 10.dp))
            }
            Text(
                content.summary,
                fontSize = 11.5.sp,
                color = C.T2,
                lineHeight = 19.sp,
                fontFamily = FontFamily.Monospace,
                modifier = Modifier.padding(top = 8.dp, bottom = 14.dp),
            )
            if (error != null) {
                Text(error, fontSize = 11.sp, color = C.Warn, modifier = Modifier.padding(bottom = 10.dp))
            }
            if (answering) {
                ConfirmChoice("提交中…", C.T3, Modifier.fillMaxWidth(), enabled = false, shimmer = true) {}
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(9.dp), modifier = Modifier.fillMaxWidth()) {
                    ConfirmChoice("拒绝", C.T1, Modifier.weight(1f)) { onAnswer(prompt.requestId, false) }
                    ConfirmChoice("批准", C.Tint, Modifier.weight(1f)) { onAnswer(prompt.requestId, true) }
                }
            }
        }
        is PromptContent.Screen -> ConfirmShell("终端在等你选择") {
            ScreenChoices(content, error, answering = answering) { onAnswerScreen(prompt.requestId, it) }
        }
        PromptContent.Unsupported -> ConfirmShell("Claude 在等你确认") {
            Text("这类确认手机上还答不了 · 去 Mac 处理", fontSize = 11.sp, color = C.T3, modifier = Modifier.padding(top = 10.dp))
        }
    }
}

/** 读屏兜底卡正文：屏幕原文默认贴底（选择框在屏幕下部），选项竖排整宽。 */
@Composable
private fun ScreenChoices(
    screen: PromptContent.Screen,
    error: String?,
    answering: Boolean,
    onOption: (Int) -> Unit,
) {
    val scroll = rememberScrollState()
    LaunchedEffect(screen.text) { scroll.scrollTo(scroll.maxValue) }
    Text(
        screen.text,
        fontSize = 10.5.sp,
        color = C.T2,
        lineHeight = 15.sp,
        fontFamily = FontFamily.Monospace,
        modifier = Modifier.padding(top = 10.dp, bottom = 14.dp).heightIn(max = S.screenScrollMax).verticalScroll(scroll),
    )
    if (error != null) {
        Text(error, fontSize = 11.sp, color = C.Warn, modifier = Modifier.padding(bottom = 10.dp))
    }
    if (screen.options.isEmpty()) {
        Text("认不出选项 · 去 Mac 处理", fontSize = 11.sp, color = C.T3)
        return
    }
    if (answering) {
        Text(
            "提交中…",
            fontSize = 11.sp,
            color = C.FgMuted,
            modifier = Modifier.padding(bottom = 10.dp).mdShimmer(),
        )
    }
    Column(verticalArrangement = Arrangement.spacedBy(9.dp), modifier = Modifier.fillMaxWidth()) {
        screen.options.forEachIndexed { index, label ->
            ConfirmChoice(
                label = label,
                color = if (answering) C.T3 else C.T1,
                modifier = Modifier.fillMaxWidth(),
                enabled = !answering,
            ) { onOption(index) }
        }
    }
}

/** 确认卡外壳（DESIGN confirm-panel / question-panel 共用）：Sheet 底顶圆角 + ⚠ 警示标题，
 *  标题行右端可挂 [trailing]（选择题的翻页）。 */
@Composable
internal fun ConfirmShell(
    title: String,
    trailing: (@Composable () -> Unit)? = null,
    body: @Composable ColumnScope.() -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().background(C.Sheet, S.confirmPanelTop)
            .padding(horizontal = 18.dp, vertical = 16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("⚠", fontSize = 15.sp, color = C.Warn)
            Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.Warn, modifier = Modifier.weight(1f))
            trailing?.invoke()
        }
        body()
    }
}

/** 确认卡内的作答键（Surf2 `confirm-choice` 圆角）；不可点时调用方给 tertiary 字色，提交中带微光。 */
@Composable
internal fun ConfirmChoice(
    label: String,
    color: Color,
    modifier: Modifier,
    enabled: Boolean = true,
    shimmer: Boolean = false,
    onClick: () -> Unit,
) {
    Box(
        modifier = modifier
            .clip(S.confirmChoice) // 总规矩 7：clip 先于 background/clickable
            .background(C.Surf2, S.confirmChoice)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            fontSize = 13.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = color,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().then(if (shimmer) Modifier.mdShimmer() else Modifier),
        )
    }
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

// —— stateless-bridge 12 Roborazzi 基线（读屏兜底卡；有挂起确认时卡盖住输入栏）——

/** 读屏兜底卡：hook 覆盖不到的终端弹框（信任文件夹）= 屏幕原文（等宽限高贴底）+ 竖排选项。 */
@Preview
@Composable
internal fun DockedScreenConfirmPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ConfirmPanel(
                prompt = Prompt(
                    terminal = "t1",
                    requestId = "r2",
                    content = PromptContent.Screen(
                        text = " Accessing workspace:\n /Users/demo/projects/sample\n\n" +
                            " Quick safety check: Is this a project you created or one you trust?\n\n" +
                            " ❯ No, exit\n   Yes, I trust this folder\n\n Enter to confirm · Esc to cancel",
                        options = listOf("No, exit", "Yes, I trust this folder"),
                    ),
                ),
                error = null,
                onAnswer = { _, _ -> },
                onAnswerQuestion = { _, _ -> },
                onAnswerScreen = { _, _ -> },
            )
        }
    }
}
