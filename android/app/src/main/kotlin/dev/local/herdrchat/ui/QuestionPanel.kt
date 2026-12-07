package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.QuestionDraft
import dev.local.herdrchat.net.Question
import dev.local.herdrchat.net.QuestionOption
import dev.local.herdrchat.net.QuestionResponse
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/** 选择题卡（stateless-bridge 11、agent-adapters 09，DESIGN `question-panel` 行）：确认卡同款停靠位与外形；
 *  omp 的提问也是这样的一道题：问题下面可带一段说明，没有选项的题是填空（只有文本框）；
 *  分页一次一题（多题时标题行右上角「‹ 1/2 ›」切换）：header 小签 + 问题 + 选项行（单选 ○/●、
 *  多选 ☐/☑，label + 说明）+ 自由文本框，超高内滚；底部键非末题 =「下一题」（本题答了才可点），
 *  末题 =「提交」（每题都答了才可点）。选项与文本互斥（[QuestionDraft]）。
 *  草稿跟 requestId 走：换了一条确认就重来。 */
@Composable
internal fun QuestionPanel(
    requestId: String,
    agentName: String,
    questions: List<Question>,
    error: String?,
    answering: Boolean = false,
    onSubmit: (List<QuestionResponse>) -> Unit,
) {
    var draft by remember(requestId) { mutableStateOf(QuestionDraft.of(questions)) }
    val page = draft.page
    val pager: (@Composable () -> Unit)? = if (questions.size > 1) {
        {
            QuestionPager(
                draft,
                enabled = !answering,
                onPrevious = { draft = draft.previous() },
                onNext = { draft = draft.next() },
            )
        }
    } else {
        null
    }
    ConfirmShell("$agentName 在问你", trailing = pager) {
        Column(
            Modifier.padding(top = 10.dp).heightIn(max = S.questionScrollMax).verticalScroll(rememberScrollState()),
        ) {
            QuestionBlock(
                question = questions[page],
                enabled = !answering,
                selected = { draft.isSelected(page, it) },
                text = draft.text(page),
                onToggle = { draft = draft.toggle(page, it) },
                onText = { draft = draft.setText(page, it) },
            )
        }
        if (error != null) {
            Text(error, fontSize = 11.sp, color = C.Warn, modifier = Modifier.padding(top = 10.dp))
        }
        val responses = draft.responses
        val enabled = !answering && if (draft.isLastPage) responses != null else draft.isAnswered(page)
        ConfirmChoice(
            label = when {
                answering -> "提交中…"
                draft.isLastPage -> "提交"
                else -> "下一题"
            },
            color = if (enabled) C.Tint else C.T3,
            modifier = Modifier.padding(top = 14.dp).fillMaxWidth(),
            enabled = enabled,
            shimmer = answering,
        ) {
            if (draft.isLastPage) responses?.let(onSubmit) else draft = draft.next()
        }
    }
}

/** 标题行右上角翻页「‹ 1/2 ›」：两端的箭头置灰不可点；箭头按压裁进 `confirm-choice` 圆角（总规矩 7）。 */
@Composable
private fun QuestionPager(
    draft: QuestionDraft,
    enabled: Boolean,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        PagerArrow("‹", enabled && draft.hasPrevious, onPrevious)
        Text("${draft.page + 1}/${draft.questions.size}", fontSize = 12.sp, color = C.T2)
        PagerArrow("›", enabled && draft.hasNext, onNext)
    }
}

@Composable
private fun PagerArrow(glyph: String, enabled: Boolean, onClick: () -> Unit) {
    Text(
        glyph,
        fontSize = 18.sp,
        color = if (enabled) C.T1 else C.T3,
        modifier = Modifier.clip(S.confirmChoice).clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 2.dp),
    )
}

@Composable
private fun QuestionBlock(
    question: Question,
    enabled: Boolean,
    selected: (String) -> Boolean,
    text: String,
    onToggle: (String) -> Unit,
    onText: (String) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (question.header.isNotBlank()) Tag(question.header)
            if (question.multiSelect) Text("可多选", fontSize = 11.sp, color = C.T3)
        }
        Text(question.question, fontSize = 13.sp, color = C.T1, lineHeight = 19.sp)
        if (question.context.isNotBlank()) {
            Text(question.context, fontSize = 12.sp, color = C.T2, lineHeight = 18.sp)
        }
        question.options.forEach { option ->
            val on = selected(option.label)
            val mark = when {
                question.multiSelect -> if (on) "☑" else "☐"
                else -> if (on) "●" else "○"
            }
            Row(
                Modifier.fillMaxWidth()
                    .pillGlass(S.confirmChoice) // 多行选项只换材质、圆角照旧；总规矩 7：裁形在 clickable 之前
                    .clickable(enabled = enabled) { onToggle(option.label) }
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(mark, fontSize = 13.sp, color = if (on) C.Tint else C.T3)
                Column {
                    Text(
                        option.label,
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (on) C.Tint else C.T1,
                    )
                    if (option.description.isNotBlank()) {
                        Text(option.description, fontSize = 11.5.sp, color = C.T2, lineHeight = 17.sp)
                    }
                }
            }
        }
        BasicTextField(
            value = text,
            onValueChange = onText,
            enabled = enabled,
            cursorBrush = SolidColor(C.Tint),
            textStyle = TextStyle(fontSize = 13.sp, lineHeight = 19.sp, color = C.T1),
            maxLines = 4,
            modifier = Modifier.fillMaxWidth(),
            decorationBox = { field ->
                Box(
                    Modifier.fillMaxWidth().pillGlass(S.confirmChoice) // 与选项行同一材质
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                ) {
                    // 没有选项的题是填空：这个框就是答案
                    if (text.isEmpty()) {
                        Text(if (question.options.isEmpty()) "输入你的回答" else "或者直接输入…", fontSize = 13.sp, color = C.T3)
                    }
                    field()
                }
            },
        )
    }
}

// —— Roborazzi 基线（stateless-bridge 11）——

/** 选择题卡：多题纵排，单选 ○/●、多选 ☐/☑ + 说明，每题可直接输入文字；未答全时「提交」置灰。 */
@Preview
@Composable
internal fun DockedQuestionPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            QuestionPanel(
                requestId = "r2",
                agentName = "Claude",
                questions = listOf(
                    Question(
                        "这次重构先动哪一层？",
                        "范围",
                        listOf(
                            QuestionOption("服务端", "PendingApprovals 与 hook 路由"),
                            QuestionOption("客户端", "两端确认卡"),
                        ),
                        multiSelect = false,
                    ),
                    Question(
                        "要顺带补哪些测试？",
                        "测试",
                        listOf(QuestionOption("seam", ""), QuestionOption("截图", "Roborazzi 基线"), QuestionOption("真机", "")),
                        multiSelect = true,
                    ),
                ),
                error = null,
                onSubmit = {},
            )
        }
    }
}
