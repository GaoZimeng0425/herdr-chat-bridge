package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Question
import dev.local.herdrchat.net.QuestionOption
import dev.local.herdrchat.net.QuestionResponse
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** stateless-bridge 11：选择题作答草稿（iOS kit QuestionDraftTests 的镜像）。 */
class QuestionDraftTest {

    private val color = Question(
        "选哪种颜色？",
        "颜色",
        listOf(QuestionOption("红", "热烈"), QuestionOption("绿", "")),
        multiSelect = false,
    )
    private val fruit = Question(
        "要哪些水果？",
        "水果",
        listOf(QuestionOption("苹果", ""), QuestionOption("香蕉", ""), QuestionOption("橙子", "")),
        multiSelect = true,
    )

    @Test fun emptyDraftIsIncomplete() {
        val draft = QuestionDraft.of(listOf(color, fruit))
        assertFalse(draft.isComplete)
        assertNull(draft.responses)
    }

    @Test fun singleSelectReplaces() {
        val draft = QuestionDraft.of(listOf(color)).toggle(0, "红").toggle(0, "绿")
        assertTrue(draft.isSelected(0, "绿"))
        assertFalse(draft.isSelected(0, "红"))
        assertEquals(listOf(QuestionResponse(0, listOf("绿"), "")), draft.responses)
    }

    @Test fun singleSelectTappingAgainKeepsSelection() {
        val draft = QuestionDraft.of(listOf(color)).toggle(0, "红").toggle(0, "红")
        assertTrue(draft.isSelected(0, "红"))
    }

    @Test fun multiSelectTogglesInOptionOrder() {
        val draft = QuestionDraft.of(listOf(fruit))
            .toggle(0, "橙子").toggle(0, "苹果").toggle(0, "香蕉").toggle(0, "香蕉")
        assertEquals(listOf(QuestionResponse(0, listOf("苹果", "橙子"), "")), draft.responses)
        assertFalse(draft.toggle(0, "苹果").toggle(0, "橙子").isComplete)
    }

    @Test fun textAndChoicesAreExclusive() {
        val typed = QuestionDraft.of(listOf(color)).toggle(0, "红").setText(0, "都不要")
        assertFalse(typed.isSelected(0, "红"))
        assertEquals(listOf(QuestionResponse(0, emptyList(), "都不要")), typed.responses)
        val picked = typed.toggle(0, "绿")
        assertEquals("", picked.text(0))
        assertEquals(listOf(QuestionResponse(0, listOf("绿"), "")), picked.responses)
    }

    @Test fun blankTextDoesNotCount() {
        assertFalse(QuestionDraft.of(listOf(color)).setText(0, "   ").isComplete)
    }

    @Test fun completeOnlyWhenEveryQuestionAnswered() {
        val half = QuestionDraft.of(listOf(color, fruit)).toggle(0, "绿")
        assertFalse(half.isComplete)
        assertEquals(
            listOf(QuestionResponse(0, listOf("绿"), ""), QuestionResponse(1, listOf("香蕉"), "")),
            half.toggle(1, "香蕉").responses,
        )
    }

    @Test fun outOfRangeIsIgnored() {
        val draft = QuestionDraft.of(listOf(color)).toggle(3, "红").toggle(0, "紫").setText(9, "x")
        assertFalse(draft.isComplete)
    }

    @Test fun pagingStartsAtFirstAndClampsAtEdges() {
        val draft = QuestionDraft.of(listOf(color, fruit))
        assertEquals(0, draft.page)
        assertFalse(draft.hasPrevious)
        assertTrue(draft.hasNext)
        val last = draft.next()
        assertEquals(1, last.page)
        assertTrue(last.isLastPage)
        assertEquals(1, last.next().page)
        assertEquals(0, last.previous().previous().page)
    }

    @Test fun answeringKeepsPageAndTracksPerQuestion() {
        val draft = QuestionDraft.of(listOf(color, fruit)).next().toggle(1, "香蕉")
        assertEquals(1, draft.page)
        assertTrue(draft.isAnswered(1))
        assertFalse(draft.isAnswered(0))
        assertFalse(draft.isComplete)
    }

    @Test fun singleQuestionIsLastPage() {
        val draft = QuestionDraft.of(listOf(color))
        assertTrue(draft.isLastPage)
        assertFalse(draft.hasNext)
    }

    /** agent-adapters 09：omp 的填空题没有选项，答的就是文本框里的字；只打了空白不算答。 */
    @Test fun fillInQuestionWithoutOptionsIsAnsweredByText() {
        val city = Question("City?", "", emptyList(), multiSelect = false, context = "Where do you live?")
        val empty = QuestionDraft.of(listOf(city))
        assertFalse(empty.isAnswered(0))
        assertNull(empty.responses)
        assertEquals("没有选项：点不出东西", "", QuestionDraft.of(listOf(city)).toggle(0, "Oslo").text(0))

        val answered = empty.setText(0, "Oslo")
        assertTrue(answered.isComplete)
        assertEquals(listOf(QuestionResponse(0, emptyList(), "Oslo")), answered.responses)
        assertFalse(empty.setText(0, "   ").isAnswered(0))
    }
}
