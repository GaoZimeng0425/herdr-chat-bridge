package dev.local.herdrchat.ui.markdown

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.isClickableLink
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import org.commonmark.ext.autolink.AutolinkExtension
import org.commonmark.ext.gfm.strikethrough.Strikethrough
import org.commonmark.ext.gfm.strikethrough.StrikethroughExtension
import org.commonmark.ext.gfm.tables.TableBlock
import org.commonmark.ext.gfm.tables.TableCell
import org.commonmark.ext.gfm.tables.TablesExtension
import org.commonmark.node.BlockQuote
import org.commonmark.node.Code
import org.commonmark.node.Emphasis
import org.commonmark.node.FencedCodeBlock
import org.commonmark.node.HardLineBreak
import org.commonmark.node.Heading
import org.commonmark.node.HtmlBlock
import org.commonmark.node.HtmlInline
import org.commonmark.node.Image
import org.commonmark.node.IndentedCodeBlock
import org.commonmark.node.Link
import org.commonmark.node.LinkReferenceDefinition
import org.commonmark.node.ListBlock
import org.commonmark.node.Node
import org.commonmark.node.OrderedList
import org.commonmark.node.Paragraph
import org.commonmark.node.SoftLineBreak
import org.commonmark.node.StrongEmphasis
import org.commonmark.node.Text
import org.commonmark.node.ThematicBreak
import org.commonmark.parser.Parser

/**
 * markdown 渲染器（对齐 T3 Code 手机端 enrichedStyle）：commonmark 同步解析 → Compose 逐块渲染。
 * 不用 compose-richtext：它的解析在副作用里异步做，首帧是空的，会话页「列表初值即末块」
 * 的落点在长回复上会偏（末块首帧没有高度，列表回补到更早的消息）；而且它不公开语法树，
 * 代码块头部栏、引用文字色、表格外框都接不出来。
 */

// 与 markdownSafe 预检同一套扩展：预检走的就是这条渲染路径
private val PARSER: Parser = Parser.builder()
    .extensions(listOf(TablesExtension.create(), StrikethroughExtension.create(), AutolinkExtension.create()))
    .build()

/** 同步解析 markdown 源文。 */
fun markdownRoot(text: String): Node = PARSER.parse(text)

/** 渲染一块区域时的上下文：[tight] = 紧凑列表项里的段落（段后不留距）；[quoted] = 引用内（弱化色）。 */
internal class RenderScope(
    val tight: Boolean,
    val quoted: Boolean,
    val openUrl: (String) -> Unit,
)

internal fun headingStyle(level: Int): TextStyle {
    val size = headingSize(level)
    return MdBody.copy(fontSize = size, lineHeight = size * 1.35f, fontWeight = FontWeight.Bold, color = C.T1)
}

private fun bodyStyle(quoted: Boolean): TextStyle = MdBody.copy(color = if (quoted) C.FgMuted else C.T1)

/** 行内渲染：粗体 / 斜体 / 删除线 / 行内代码 / 链接（白名单外的剥成纯文本）/ 图片（取 alt）。 */
fun renderInline(node: Node, openUrl: (String) -> Unit): AnnotatedString = buildAnnotatedString { appendInline(node, openUrl) }

private fun AnnotatedString.Builder.appendInline(node: Node, openUrl: (String) -> Unit) {
    var child = node.firstChild
    while (child != null) {
        val part = child
        when (part) {
            is Text -> append(part.literal)
            is SoftLineBreak, is HardLineBreak -> append("\n")
            is Emphasis -> withStyle(SpanStyle(fontStyle = androidx.compose.ui.text.font.FontStyle.Italic)) { appendInline(part, openUrl) }
            is StrongEmphasis -> withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { appendInline(part, openUrl) }
            is Strikethrough -> withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { appendInline(part, openUrl) }
            is Code -> withStyle(SpanStyle(fontFamily = Mono, fontSize = Ty.bodySize * 0.9f, color = C.FgMuted)) { append(part.literal) }
            is Link -> appendLink(part, openUrl)
            is Image -> append((part.firstChild as? Text)?.literal?.takeIf { it.isNotBlank() } ?: "图片")
            is HtmlInline -> Unit
            else -> if (part.firstChild != null) appendInline(part, openUrl) else append(part.literalText())
        }
        child = part.next
    }
}

/** 链接：白名单内（http/https）才可点；AutomaticLink 也是 Link 的子类，走同一处。 */
private fun AnnotatedString.Builder.appendLink(link: Link, openUrl: (String) -> Unit) {
    val url = link.destination
    if (!isClickableLink(url)) {
        appendInline(link, openUrl)
        return
    }
    val clickable = LinkAnnotation.Clickable(
        tag = url,
        styles = TextLinkStyles(style = SpanStyle(color = C.Link)),
        linkInteractionListener = { openUrl(url) },
    )
    withLink(clickable) { appendInline(link, openUrl) }
}

/** 文本类节点的字面内容（基类 Node 没有这个属性，只有具体节点有）。 */
private fun Node.literalText(): String = when (this) {
    is Text -> literal
    is Code -> literal
    is HtmlBlock -> literal
    is HtmlInline -> literal
    else -> ""
}

/** 依次渲染 [parent] 的子块。 */
@Composable
internal fun RenderBlocks(parent: Node, scope: RenderScope) {
    var child = parent.firstChild
    while (child != null) {
        val node = child
        key(node) { RenderNode(node, scope) }
        child = node.next
    }
}

@Composable
private fun RenderNode(node: Node, scope: RenderScope) {
    when (node) {
        // 标题：上距 8、下距 8
        is Heading -> InlineText(node, headingStyle(node.level), Modifier.padding(top = 8.dp, bottom = 8.dp), scope)
        is Paragraph -> InlineText(node, bodyStyle(scope.quoted), Modifier.padding(bottom = if (scope.tight) 0.dp else 8.dp), scope)
        is BlockQuote -> MdQuote(node, scope)
        is ListBlock -> MdList(node, scope) // BulletList 与 OrderedList 的共同父类
        is ThematicBreak -> HorizontalDivider(Modifier.fillMaxWidth().padding(vertical = 8.dp), thickness = 1.dp, color = C.Border)
        is FencedCodeBlock -> MdCodeFrame(code = node.literal.trimEnd('\n'), language = node.info)
        is IndentedCodeBlock -> MdCodeFrame(code = node.literal.trimEnd('\n'), language = "")
        is TableBlock -> MdTable(node, scope)
        is HtmlBlock -> Text(node.literal.trim(), style = bodyStyle(scope.quoted), modifier = Modifier.padding(bottom = 8.dp))
        is LinkReferenceDefinition -> Unit
        else -> if (node.firstChild != null) {
            Column(Modifier.fillMaxWidth()) { RenderBlocks(node, scope) }
        } else {
            Text(node.literalText(), style = bodyStyle(scope.quoted))
        }
    }
}

@Composable
private fun InlineText(node: Node, style: TextStyle, modifier: Modifier, scope: RenderScope) {
    val text = remember(node, scope.openUrl) { renderInline(node, scope.openUrl) }
    Text(text, style = style, modifier = modifier.fillMaxWidth())
}

/** 引用：左侧 2dp 竖线（边框色）+ 12 间距，里面文字弱化色；下距 8。 */
@Composable
private fun MdQuote(node: BlockQuote, scope: RenderScope) {
    Row(Modifier.fillMaxWidth().padding(bottom = 8.dp).height(IntrinsicSize.Min)) {
        Box(Modifier.width(2.dp).fillMaxHeight().background(C.Border))
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            RenderBlocks(node, RenderScope(tight = false, quoted = true, openUrl = scope.openUrl))
        }
    }
}

/** 列表：项目符号 / 序号用弱化色；紧凑列表项之间不留距，宽松列表项之间 8；下距 8。 */
@Composable
private fun MdList(node: ListBlock, scope: RenderScope) {
    val ordered = node is OrderedList
    val tight = node.isTight
    val itemScope = RenderScope(tight = tight, quoted = false, openUrl = scope.openUrl)
    Column(
        Modifier.fillMaxWidth().padding(bottom = 8.dp),
        verticalArrangement = Arrangement.spacedBy(if (tight) 0.dp else 8.dp),
    ) {
        var number = if (ordered) (node as OrderedList).startNumber else 0
        var child = node.firstChild
        while (child != null) {
            val item = child
            key(item) {
                Row(Modifier.fillMaxWidth()) {
                    Text(if (ordered) "$number." else "•", style = MdBody.copy(color = C.FgMuted), modifier = Modifier.widthIn(min = 20.dp))
                    Column(Modifier.weight(1f)) { RenderBlocks(item, itemScope) }
                }
            }
            number++
            child = item.next
        }
    }
}

/** 表格：圆角 8 + 发丝边外框，表头粗体 + 卡片底色，单元格内边距 10×7、网格线边框色；上距 4 下距 12。 */
@Composable
private fun MdTable(node: TableBlock, scope: RenderScope) {
    Column(
        Modifier
            .fillMaxWidth()
            .padding(top = 4.dp, bottom = 12.dp)
            .clip(S.codeFrame)
            .border(1.dp, C.Border, S.codeFrame),
    ) {
        var section = node.firstChild
        while (section != null) {
            var row = section.firstChild
            while (row != null) {
                val tableRow = row
                key(tableRow) { MdTableRow(tableRow, scope) }
                row = tableRow.next
            }
            section = section.next
        }
    }
}

@Composable
private fun MdTableRow(row: Node, scope: RenderScope) {
    val header = (row.firstChild as? TableCell)?.isHeader == true
    Row(Modifier.fillMaxWidth().background(if (header) C.Card else Color.Transparent)) {
        var child = row.firstChild
        while (child != null) {
            val cell = child
            key(cell) {
                val alignment = (cell as? TableCell)?.alignment
                Box(
                    Modifier.weight(1f).border(1.dp, C.Border).padding(horizontal = 10.dp, vertical = 7.dp),
                    contentAlignment = when (alignment) {
                        TableCell.Alignment.CENTER -> Alignment.Center
                        TableCell.Alignment.RIGHT -> Alignment.CenterEnd
                        else -> Alignment.CenterStart
                    },
                ) {
                    InlineText(
                        cell,
                        MdBody.copy(fontWeight = if (header) FontWeight.Bold else FontWeight.Normal),
                        Modifier,
                        scope,
                    )
                }
            }
            child = cell.next
        }
    }
}
