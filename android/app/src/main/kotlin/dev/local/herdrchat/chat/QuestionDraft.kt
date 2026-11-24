package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Question
import dev.local.herdrchat.net.QuestionResponse

/**
 * 选择题作答草稿（stateless-bridge 11；iOS kit `QuestionDraft` 同语义），不可变：每次操作返回新草稿。
 *
 * 单选 = 点谁选谁；多选 = 点一下切换；一题选了选项就清掉文字，打了文字就清掉选项。
 * 每题都有非空作答才 [isComplete]，[responses] 才非 null（labels 按选项顺序）。
 */
data class QuestionDraft(
    val questions: List<Question>,
    private val labels: List<Set<String>>,
    private val texts: List<String>,
) {
    fun isSelected(question: Int, label: String): Boolean = labels.getOrNull(question)?.contains(label) == true

    fun text(question: Int): String = texts.getOrNull(question).orEmpty()

    fun toggle(question: Int, label: String): QuestionDraft {
        val q = questions.getOrNull(question) ?: return this
        if (q.options.none { it.label == label }) return this
        val current = labels[question]
        val next = when {
            !q.multiSelect -> setOf(label)
            label in current -> current - label
            else -> current + label
        }
        return copy(labels = labels.replaced(question, next), texts = texts.replaced(question, ""))
    }

    fun setText(question: Int, text: String): QuestionDraft {
        if (question !in questions.indices) return this
        val nextLabels = if (text.isEmpty()) labels else labels.replaced(question, emptySet())
        return copy(labels = nextLabels, texts = texts.replaced(question, text))
    }

    val isComplete: Boolean get() = responses != null

    val responses: List<QuestionResponse>?
        get() = questions.mapIndexed { index, q ->
            when {
                texts[index].isNotBlank() -> QuestionResponse(index, emptyList(), texts[index])
                labels[index].isNotEmpty() ->
                    QuestionResponse(index, q.options.map { it.label }.filter { it in labels[index] }, "")
                else -> return null
            }
        }

    companion object {
        fun of(questions: List<Question>) = QuestionDraft(
            questions = questions,
            labels = List(questions.size) { emptySet() },
            texts = List(questions.size) { "" },
        )
    }
}

private fun <T> List<T>.replaced(index: Int, value: T): List<T> = mapIndexed { i, old -> if (i == index) value else old }
