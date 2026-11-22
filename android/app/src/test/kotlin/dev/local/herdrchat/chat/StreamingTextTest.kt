package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 流式两段式拆块（02 票）：已闭合块交 Markdown、末块纯文本；未闭合 ``` 围栏整体
 *  并入末块等宽原样（消除反复开合闪烁）。 */
class StreamingTextTest {

    @Test
    fun `空文本无块`() {
        assertTrue(streamingBlocks("").isEmpty())
        assertTrue(streamingBlocks("   \n  ").isEmpty())
    }

    @Test
    fun `多段落流式 前块闭合末块进行中`() {
        val blocks = streamingBlocks("第一段完整。\n\n第二段完整。\n\n第三段进行")
        assertEquals(
            listOf(
                StreamBlock.Closed("第一段完整。"),
                StreamBlock.Closed("第二段完整。"),
                StreamBlock.OpenText("第三段进行"),
            ),
            blocks,
        )
    }

    @Test
    fun `全文单块进行中`() {
        assertEquals(listOf(StreamBlock.OpenText("只有一句话")), streamingBlocks("只有一句话"))
    }

    @Test
    fun `未闭合围栏并入末块等宽原样`() {
        val blocks = streamingBlocks("前言。\n\n```kotlin\nval x = 1")
        assertEquals(
            listOf(
                StreamBlock.Closed("前言。"),
                StreamBlock.OpenCode("```kotlin\nval x = 1"),
            ),
            blocks,
        )
    }

    @Test
    fun `围栏内空行不切死块`() {
        // 切块会把围栏内容也切开，但奇偶累计保证从围栏起整体合并回来
        val blocks = streamingBlocks("前言。\n\n```\na\n\nb")
        assertEquals(
            listOf(
                StreamBlock.Closed("前言。"),
                StreamBlock.OpenCode("```\na\n\nb"),
            ),
            blocks,
        )
    }

    @Test
    fun `围栏闭合后新文本是普通末块`() {
        val blocks = streamingBlocks("前言。\n\n```\ncode\n```\n\n总结开头")
        assertEquals(
            listOf(
                StreamBlock.Closed("前言。"),
                StreamBlock.Closed("```\ncode\n```"),
                StreamBlock.OpenText("总结开头"),
            ),
            blocks,
        )
    }

    @Test
    fun `闭合围栏尾块直接markdown渲染`() {
        // 围栏已闭合=结构完整，不再裸纯文本等下一块
        assertEquals(
            listOf(StreamBlock.Closed("```\ncode\n```")),
            streamingBlocks("```\ncode\n```"),
        )
    }

    @Test
    fun `围栏行本身就是末块`() {
        assertEquals(listOf(StreamBlock.OpenCode("```kotlin")), streamingBlocks("```kotlin"))
    }

    @Test
    fun `内联单反引号不误判围栏`() {
        assertEquals(
            listOf(StreamBlock.Closed("先说结论。"), StreamBlock.OpenText("用 `code` 标记")),
            streamingBlocks("先说结论。\n\n用 `code` 标记"),
        )
    }

    @Test
    fun `行中三反引号不算围栏`() {
        // 贴 commonmark「行首才算围栏」：行中提及 ``` 字样不改变块归属
        assertEquals(
            listOf(StreamBlock.Closed("先说结论。"), StreamBlock.OpenText("文中提到 ``` 字样的情形")),
            streamingBlocks("先说结论。\n\n文中提到 ``` 字样的情形"),
        )
    }

    @Test
    fun `单换行接围栏整块并入等宽 保守偏差锁定`() {
        // commonmark 段落延续行不开围栏，完成边沿由完整渲染消歧；流式期间
        // 整 chunk 等宽=稳定优先（「从围栏行起并入」按块粒度实现）
        assertEquals(
            listOf(StreamBlock.OpenCode("看这段\n```kotlin\nval x = 1")),
            streamingBlocks("看这段\n```kotlin\nval x = 1"),
        )
    }

    // —— markdownSafe：错误边界预检 ——

    @Test
    fun `正常文本与未闭合表格都可解析`() {
        assertTrue(markdownSafe("# 标题\n\n正文段落。"))
        assertTrue(markdownSafe("| a | b |\n|-|-|\n| 1 |")) // 未闭合表格：commonmark 未开表格 ext，纯文本
        assertTrue(markdownSafe(""))
    }

    @Test
    fun `深层嵌套爆栈降级 false 不外抛`() {
        // 引用嵌套 2 万层：Parser 建 AST 循环式不爆，richtext convert 递归转换爆栈
        // → catch Throwable → false（Error 不是 Exception，必须捕 Throwable）
        assertTrue(!markdownSafe("> ".repeat(20000) + "x"))
    }
}
