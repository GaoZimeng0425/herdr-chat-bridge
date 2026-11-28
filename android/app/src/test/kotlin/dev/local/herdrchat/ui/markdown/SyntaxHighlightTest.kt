package dev.local.herdrchat.ui.markdown

import androidx.compose.ui.text.AnnotatedString
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.system.measureTimeMillis

/** 代码块语法高亮：五类着色、按语言切换注释符、超长不高亮。 */
class SyntaxHighlightTest {

    private fun colorsOf(code: String, language: String, target: String): List<Int> =
        highlightCode(code, language).spanStyles
            .filter { code.substring(it.start, it.end) == target }
            .map { it.item.color.hashCode() }

    @Test fun kotlinFiveKinds() {
        val code = "// 说明\nfun greet(name: String, greeting: String = \"hi\"): Int {\n  return 42\n}"
        val colored = highlightCode(code, "kotlin").spanStyles.associate { code.substring(it.start, it.end) to it.item.color }
        assertEquals(
            mapOf(
                "// 说明" to MdSyntax.comment,
                "fun" to MdSyntax.keyword,
                "return" to MdSyntax.keyword,
                "\"hi\"" to MdSyntax.string,
                "42" to MdSyntax.number,
                "greet" to MdSyntax.function,
            ),
            colored,
        )
    }

    @Test fun hashStartsCommentOnlyInShellLikeLanguages() {
        assertEquals(1, highlightCode("# 安装依赖", "bash").spanStyles.size)
        assertEquals(0, highlightCode("val a = 1 # 不是注释", "kotlin").spanStyles.count { it.start == 11 })
    }

    @Test fun markupLanguagesGetHtmlComments() {
        assertTrue(highlightCode("<!-- note -->", "html").spanStyles.any { it.item.color == MdSyntax.comment })
    }

    @Test fun unterminatedStringDoesNotCrash() {
        val text = highlightCode("val s = \"没有闭合", "kotlin").text
        assertEquals("val s = \"没有闭合", text)
    }

    @Test fun tooLongCodeIsReturnedPlain() {
        val code = "fun ".repeat(10_000)
        val result = highlightCode(code, "kotlin")
        assertEquals(code.length, result.text.length)
        assertTrue(result.spanStyles.isEmpty())
    }

    @Test fun spansNeverOverlap() {
        val code = "val url = \"https://x.y/a#b\" // 注释\nfun f() = 0x1F"
        val spans = highlightCode(code, "kotlin").spanStyles.sortedBy { it.start }
        spans.zipWithNext().forEach { (a, b) -> assertTrue("高亮区间重叠", a.end <= b.start) }
    }

    // —— 线性时间：没闭合的块注释 / 标记注释曾让大正则退化到秒级（评审实测 3 万字符 1–2.7 秒） ——

    @Test fun unterminatedBlockCommentsStayFast() {
        val code = "/*".repeat(14_000)
        val ms = measureTimeMillis { highlightCode(code, "kotlin") }
        assertTrue("耗时 ${'$'}ms", ms < 500)
    }

    @Test fun unterminatedMarkupCommentsStayFast() {
        val code = "<!-- ".repeat(4_000)
        val ms = measureTimeMillis { highlightCode(code, "html") }
        assertTrue("耗时 ${'$'}ms", ms < 500)
    }

    @Test fun manyApostrophesOnOneLineStayFast() {
        val text: AnnotatedString
        val ms = measureTimeMillis { text = highlightCode("it's ".repeat(5_000) + " 42 // 尾注", "kotlin") }
        assertTrue("耗时 ${'$'}ms", ms < 500)
        assertTrue(text.spanStyles.any { it.item.color == MdSyntax.comment })
    }

    // —— 没闭合的字符串不吞掉后面的内容 ——

    @Test fun apostropheInProseKeepsRestOfLineHighlighted() {
        val code = "it's 42 // note"
        val text = highlightCode(code, "kotlin")
        assertEquals(listOf(MdSyntax.number.hashCode()), colorsOf(code, "kotlin", "42"))
        assertEquals(listOf(MdSyntax.comment.hashCode()), colorsOf(code, "kotlin", "// note"))
    }

    @Test fun numberGluedToLettersIsNotANumber() {
        val code = "42px 42L 7"
        assertEquals(emptyList<Int>(), colorsOf(code, "kotlin", "42px"))
        assertEquals(listOf(MdSyntax.number.hashCode()), colorsOf(code, "kotlin", "42L"))
    }
}
