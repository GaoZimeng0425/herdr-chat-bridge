package dev.local.herdrchat.ui.markdown

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import dev.local.herdrchat.ui.theme.C
import org.commonmark.ext.gfm.tables.TableBlock
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.node.BlockQuote
import org.commonmark.node.BulletList
import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.Heading
import org.commonmark.node.OrderedList
import org.commonmark.node.Paragraph
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** markdown 渲染器（同步解析 + 自己渲染）：行内样式与链接白名单测的是本仓代码；块结构那几例
 *  钉的是渲染器依赖的解析器行为（例如 OrderedList 不是 BulletList 的子类——照这个想当然写就出过 bug）。 */
class MarkdownRenderTest {

    private val opened = mutableListOf<String>()
    private val open: (String) -> Unit = { opened += it }

    private fun inline(markdown: String): AnnotatedString = renderInline(markdownRoot(markdown).firstChild as Paragraph, open)

    private fun styles(text: AnnotatedString, target: String) =
        text.spanStyles.filter { text.text.substring(it.start, it.end) == target }.map { it.item }

    // —— 行内：内容保留、标记剥掉 ——

    @Test fun inlineTextDropsMarkup() {
        assertEquals("粗体 与 code 与 删除线", inline("**粗体** 与 `code` 与 ~~删除线~~").text)
    }

    @Test fun softBreakBecomesSpaceAndHardBreakStays() {
        assertEquals("第一行 第二行", inline("第一行\n第二行").text) // T3 的原生 markdown 就这么渲染
        assertEquals("第一行\n第二行", inline("第一行  \n第二行").text) // 行尾两个空格 = 硬换行
    }

    @Test fun inlineStyles() {
        val text = inline("**粗体** 与 `code` 与 ~~删除线~~ 与 *斜体*")
        assertEquals(FontWeight.Bold, styles(text, "粗体").single().fontWeight)
        assertEquals(FontFamily.Monospace, styles(text, "code").single().fontFamily)
        assertEquals(C.FgMuted, styles(text, "code").single().color)
        assertEquals(TextDecoration.LineThrough, styles(text, "删除线").single().textDecoration)
        assertEquals(FontStyle.Italic, styles(text, "斜体").single().fontStyle)
    }

    @Test fun htmlInlineIsStrippedAndImageFallsBackToAlt() {
        assertEquals("加粗 图片说明", inline("加<b>粗</b> ![图片说明](https://example.com/a.png)").text)
        assertEquals("图片", inline("![](https://example.com/a.png)").text)
    }

    // —— 语气（AI / 用户）与软换行：T3 里 AI 消息的软换行是空格，用户消息保留换行 ——

    @Test fun userMessagesKeepSoftBreaks() {
        val root = markdownRoot("第一行\n第二行").firstChild as Paragraph
        assertEquals("第一行 第二行", renderInline(root, open).text)
        assertEquals("第一行\n第二行", renderInline(root, open, preserveSoftBreaks = true).text)
    }

    @Test fun inlineCodeLooksDifferentInsideUserBubbles() {
        fun codeColor(tone: MarkdownTone) =
            renderInline(markdownRoot("a `x` b").firstChild as Paragraph, open, tone).spanStyles.single().item
        val assistant = codeColor(MarkdownTone.Assistant)
        val user = codeColor(MarkdownTone.User)
        assertEquals(C.FgMuted, assistant.color)
        assertEquals(Color.Unspecified, assistant.background)
        assertEquals(C.T1.copy(alpha = 0.78f), user.color)
        assertEquals(C.T1.copy(alpha = 0.18f), user.background)
    }

    // —— 链接：白名单内可点，其余剥成纯文本 ——

    @Test fun httpLinkIsClickableAndOpensItsUrl() {
        val text = inline("见 [官网](https://example.com/a)")
        val link = text.getLinkAnnotations(0, text.length).single().item as LinkAnnotation.Clickable
        assertEquals("https://example.com/a", link.tag)
        link.linkInteractionListener!!.onClick(link)
        assertEquals(listOf("https://example.com/a"), opened)
    }

    @Test fun autolinkIsClickable() {
        val text = inline("去 https://example.com 看")
        assertEquals("去 https://example.com 看", text.text)
        assertEquals("https://example.com", (text.getLinkAnnotations(0, text.length).single().item as LinkAnnotation.Clickable).tag)
    }

    @Test fun nonHttpLinkIsPlainText() {
        val text = inline("[笔记](obsidian://open?vault=x) 与 [本地](file:///tmp/a.png)")
        assertTrue(text.getLinkAnnotations(0, text.length).isEmpty())
        assertEquals("笔记 与 本地", text.text)
    }

    // —— 块结构 ——

    @Test fun blocksParseInOrder() {
        val root = markdownRoot("# 标题\n\n正文\n\n> 引用\n\n---\n\n```kotlin\nval a = 1\n```\n")
        val types = generateSequence(root.firstChild) { it.next }.map { it::class.simpleName }.toList()
        assertEquals(listOf("Heading", "Paragraph", "BlockQuote", "ThematicBreak", "FencedCodeBlock"), types)
        assertEquals(1, (root.firstChild as Heading).level)
        val code = root.lastChild as FencedCodeBlock
        assertEquals("kotlin", code.info)
        assertEquals("val a = 1\n", code.literal)
    }

    @Test fun blockQuoteKeepsItsParagraph() {
        val quote = markdownRoot("> 引用里的段落").firstChild as BlockQuote
        assertTrue(quote.firstChild is Paragraph)
    }

    @Test fun listsCarryTightnessAndStartNumber() {
        val root = markdownRoot("- 甲\n- 乙\n\n1. 第一\n2. 第二\n\n1) 宽\n\n   松列表\n")
        val bullet = root.firstChild as BulletList
        assertTrue(bullet.isTight)
        assertEquals(2, count(bullet))
        val ordered = bullet.next as OrderedList
        assertEquals(1, ordered.startNumber)
        assertTrue(ordered.isTight)
        val loose = ordered.next as OrderedList
        assertFalse(loose.isTight)
    }

    @Test fun tableHasHeaderAndAlignment() {
        val table = markdownRoot("| 左 | 右 |\n|:--|--:|\n| 1 | 2 |\n").firstChild as TableBlock
        val header = table.firstChild.firstChild
        assertTrue((header.firstChild as TableCell).isHeader)
        assertEquals(TableCell.Alignment.LEFT, (header.firstChild as TableCell).alignment)
        assertEquals(TableCell.Alignment.RIGHT, (header.lastChild as TableCell).alignment)
        assertFalse(((table.lastChild.firstChild as org.commonmark.node.Node).lastChild as TableCell).isHeader)
    }

    @Test fun emptyTextYieldsNoBlocks() {
        assertNull(markdownRoot("").firstChild)
    }

    private fun count(node: org.commonmark.node.Node): Int = generateSequence(node.firstChild) { it.next }.count()
}
