package dev.local.herdrchat.ui.markdown

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.MARKDOWN_EXTENSIONS
import dev.local.herdrchat.chat.isClickableLink
import dev.local.herdrchat.ui.chat.longPressCopy
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import org.commonmark.ext.gfm.strikethrough.Strikethrough
import org.commonmark.ext.gfm.tables.TableBlock
import org.commonmark.ext.gfm.tables.TableCell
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

// 扩展清单与 markdownSafe 预检共用：预检走的就是这条渲染路径
private val PARSER: Parser = Parser.builder()
    .extensions(MARKDOWN_EXTENSIONS)
    .build()

/** 同步解析 markdown 源文。 */
fun markdownRoot(text: String): Node = PARSER.parse(text)

/** 一条 markdown 属于谁：AI 消息还是用户消息。只影响行内代码、引用竖线、分隔线的颜色（T3 的两套 textStyle）。 */
enum class MarkdownTone { Assistant, User }

/** 渲染一块区域时的上下文：[tight] = 紧凑列表项里的段落（段后不留距）。 */
internal class RenderScope(
    val tight: Boolean,
    val tone: MarkdownTone,
    val preserveSoftBreaks: Boolean,
    val openUrl: (String) -> Unit,
    /** 这一层是顶层且最后一块不留底距（用户气泡：底距留在气泡里，上 8.75 下 16.75，文字被顶高）。 */
    val trimTrailing: Boolean = false,
    /** 这一块下面留不留底距。 */
    val keepBottom: Boolean = true,
    /** 长按一段文字要复制进剪贴板的原文（moshi-parity 03）；null = 这块不响应长按。 */
    val longPressCopyText: String? = null,
) {
    /** 引用竖线与分隔线的颜色：AI 消息用边框色，用户气泡里 T3 用正文色。 */
    val accent: Color get() = if (tone == MarkdownTone.User) C.T1 else C.Border

    /** 顶层最后一块的渲染上下文：不留底距，往下也不再裁。 */
    fun asLastBlock() = RenderScope(tight, tone, preserveSoftBreaks, openUrl, keepBottom = false, longPressCopyText = longPressCopyText)

    /** 嵌套一层（引用里、列表项里）：只换松紧，其余照旧。 */
    fun nested(tight: Boolean) = RenderScope(tight, tone, preserveSoftBreaks, openUrl, longPressCopyText = longPressCopyText)
}

internal fun headingStyle(level: Int): TextStyle {
    val size = headingSize(level)
    return MdBody.copy(fontSize = size, lineHeight = size * 1.35f, fontWeight = FontWeight.Bold, color = C.T1)
}

/**
 * 行内渲染：粗体 / 斜体 / 删除线 / 行内代码 / 链接（白名单外的剥成纯文本）/ 图片（取 alt）。
 * 软换行照 T3：AI 消息渲染成空格，用户消息（[preserveSoftBreaks]）保留换行。
 */
fun renderInline(
    node: Node,
    openUrl: (String) -> Unit,
    tone: MarkdownTone = MarkdownTone.Assistant,
    preserveSoftBreaks: Boolean = false,
): AnnotatedString = InlineRenderer(tone, preserveSoftBreaks, openUrl).render(node)

/** 行内渲染器：语气与换行处理在创建时定下来，不用逐层传参。 */
private class InlineRenderer(
    tone: MarkdownTone,
    private val preserveSoftBreaks: Boolean,
    private val openUrl: (String) -> Unit,
) {
    // 行内代码：AI 消息次级灰无底；用户气泡里正文色 + 18% 白底。T3 原值是弱化灰 / 78% 白字，
    // 真机偏暗（2026-11-28 用户反馈），两处都提亮
    private val codeStyle = if (tone == MarkdownTone.User) {
        SpanStyle(
            fontFamily = Mono,
            fontSize = Ty.bodySize * 0.9f,
            color = C.T1,
            background = C.T1.copy(alpha = 0.18f),
        )
    } else {
        SpanStyle(fontFamily = Mono, fontSize = Ty.bodySize * 0.9f, color = C.FgSecondary)
    }

    fun render(node: Node): AnnotatedString = buildAnnotatedString { node.inline(this) }

    private fun Node.inline(out: AnnotatedString.Builder) {
        var child = firstChild
        while (child != null) {
            val part = child
            when (part) {
                is Text -> out.append(part.literal)
                is SoftLineBreak -> out.append(if (preserveSoftBreaks) "\n" else " ")
                is HardLineBreak -> out.append("\n")
                is Emphasis -> out.withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { part.inline(this) }
                is StrongEmphasis -> out.withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { part.inline(this) }
                is Strikethrough -> out.withStyle(SpanStyle(textDecoration = TextDecoration.LineThrough)) { part.inline(this) }
                is Code -> out.withStyle(codeStyle) { append(part.literal) }
                is Link -> link(part, out)
                is Image -> out.append((part.firstChild as? Text)?.literal?.takeIf { it.isNotBlank() } ?: "图片")
                is HtmlInline -> Unit
                else -> if (part.firstChild != null) part.inline(out) else out.append(part.literalText())
            }
            child = part.next
        }
    }

    /** 链接：白名单内（http/https）才可点；Autolink 也是 Link 的子类，走同一处。 */
    private fun link(link: Link, out: AnnotatedString.Builder) {
        val url = link.destination
        if (!isClickableLink(url)) {
            link.inline(out)
            return
        }
        val clickable = LinkAnnotation.Clickable(
            tag = url,
            styles = TextLinkStyles(style = SpanStyle(color = C.Link)),
            linkInteractionListener = { openUrl(url) },
        )
        out.withLink(clickable) { link.inline(this) }
    }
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
        val blockScope = if (node.next == null && scope.trimTrailing) scope.asLastBlock() else scope
        key(node) { RenderNode(node, blockScope) }
        child = node.next
    }
}

@Composable
private fun RenderNode(node: Node, scope: RenderScope) {
    when (node) {
        // 标题：上距 8、下距 8
        is Heading -> InlineText(node, headingStyle(node.level), Modifier.padding(top = 8.dp, bottom = if (scope.keepBottom) 8.dp else 0.dp), scope)
        is Paragraph -> InlineText(node, MdBody, Modifier.padding(bottom = if (scope.tight || !scope.keepBottom) 0.dp else 8.dp), scope)
        is BlockQuote -> MdQuote(node, scope)
        is ListBlock -> MdList(node, scope) // BulletList 与 OrderedList 的共同父类
        is ThematicBreak -> HorizontalDivider(Modifier.fillMaxWidth().padding(vertical = 8.dp), thickness = 1.dp, color = scope.accent)
        is FencedCodeBlock -> MdCodeFrame(code = node.literal.trimEnd('\n'), language = node.info, bottomPadding = if (scope.keepBottom) 12.dp else 0.dp)
        is IndentedCodeBlock -> MdCodeFrame(code = node.literal.trimEnd('\n'), language = "", bottomPadding = if (scope.keepBottom) 12.dp else 0.dp)
        is TableBlock -> MdTable(node, scope)
        is HtmlBlock -> Text(node.literal.trim(), style = MdBody, modifier = Modifier.padding(bottom = if (scope.keepBottom) 8.dp else 0.dp))
        is LinkReferenceDefinition -> Unit
        else -> if (node.firstChild != null) {
            Column(Modifier.fillMaxWidth()) { RenderBlocks(node, scope) }
        } else {
            Text(node.literalText(), style = MdBody)
        }
    }
}

/** 一个块 / 单元格的行内文本：同步渲染成带样式的字符串；对齐随 [style] 的 textAlign（表格单元格用）。
 *  段落 / 标题 / 列表项的文字挂长按复制（[RenderScope.longPressCopyText] 非空时）：挂在文字自己身上而不是外层，
 *  带链接的段落才吃得到按下（Text 自带的链接点按处理会把整段的按下先消费掉）；按在链接上时不复制——拿排好的
 *  版面查按下位置落在哪个字、那个字在不在链接范围里（[isOnLink]），链接归 Text 自己处理。 */
@Composable
private fun InlineText(node: Node, style: TextStyle, modifier: Modifier, scope: RenderScope) {
    val text = remember(node, scope.openUrl, scope.tone, scope.preserveSoftBreaks) {
        renderInline(node, scope.openUrl, scope.tone, scope.preserveSoftBreaks)
    }
    var layout by remember(text) { mutableStateOf<TextLayoutResult?>(null) }
    val withCopy = scope.longPressCopyText?.let { copy ->
        modifier.longPressCopy(copy) { position -> layout?.isOnLink(position) == true }
    } ?: modifier
    Text(text, style = style, modifier = withCopy, textAlign = style.textAlign, onTextLayout = { layout = it })
}

/** 版面上的某一点是不是落在链接文字上：先找它对应哪个字，再看那个字在不在链接范围里。 */
private fun TextLayoutResult.isOnLink(position: Offset): Boolean {
    val offset = getOffsetForPosition(position).coerceIn(0, layoutInput.text.length)
    return layoutInput.text.getLinkAnnotations(offset, offset).any { it.start <= offset && offset < it.end }
}

/** 引用：左侧 2dp 竖线（边框色）+ 12 间距，里面的文字与正文同色（T3 的 mutedColor 就是正文色）；下距 8。 */
@Composable
private fun MdQuote(node: BlockQuote, scope: RenderScope) {
    Row(Modifier.fillMaxWidth().padding(bottom = if (scope.keepBottom) 8.dp else 0.dp).height(IntrinsicSize.Min)) {
        Box(Modifier.width(2.dp).fillMaxHeight().background(scope.accent))
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            RenderBlocks(node, scope.nested(tight = false))
        }
    }
}

/** 列表：项目符号 / 序号与正文同色（T3 的 mutedColor），符号后间距 12；紧凑列表项之间不留距，
 *  宽松列表靠项内段落的下距 8 隔开；下距 8。 */
@Composable
private fun MdList(node: ListBlock, scope: RenderScope) {
    val ordered = node is OrderedList
    val tight = node.isTight
    val itemScope = scope.nested(tight = tight)
    Column(Modifier.fillMaxWidth().padding(bottom = if (scope.keepBottom) 8.dp else 0.dp)) {
        var number = if (ordered) (node as OrderedList).startNumber else 0
        var child = node.firstChild
        while (child != null) {
            val item = child
            key(item) {
                Row(Modifier.fillMaxWidth()) {
                    Text(if (ordered) "$number." else "•", style = MdBody)
                    Spacer(Modifier.width(12.dp))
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
            .padding(top = 4.dp, bottom = if (scope.keepBottom) 12.dp else 0.dp)
            .clip(S.codeFrame)
            .border(1.dp, C.Border, S.codeFrame),
    ) {
        // 以表头的格数为准：行里缺格时补空格，后面的列才不会错位
        val columns = generateSequence(node.firstChild?.firstChild?.firstChild) { it.next }.count()
        var section = node.firstChild
        while (section != null) {
            var row = section.firstChild
            while (row != null) {
                val tableRow = row
                key(tableRow) { MdTableRow(tableRow, columns, scope) }
                row = tableRow.next
            }
            section = section.next
        }
    }
}

@Composable
private fun MdTableRow(row: Node, columns: Int, scope: RenderScope) {
    val header = (row.firstChild as? TableCell)?.isHeader == true
    // 行高取最高的一格：缺格时补的空格也有完整的边框
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).background(if (header) C.Card else Color.Transparent)) {
        var cells = 0
        var child = row.firstChild
        while (child != null) {
            val cell = child
            key(cell) {
                // 单元格里的文本撑满整格，对齐靠 textAlign 而不是容器对齐
                val textAlign = when ((cell as? TableCell)?.alignment) {
                    TableCell.Alignment.CENTER -> TextAlign.Center
                    TableCell.Alignment.RIGHT -> TextAlign.End
                    else -> TextAlign.Start
                }
                Box(Modifier.weight(1f).fillMaxHeight().border(1.dp, C.Border).padding(horizontal = 10.dp, vertical = 7.dp)) {
                    InlineText(
                        cell,
                        MdBody.copy(fontWeight = if (header) FontWeight.Bold else FontWeight.Normal, textAlign = textAlign),
                        Modifier,
                        scope,
                    )
                }
                cells++
            }
            child = cell.next
        }
        repeat((columns - cells).coerceAtLeast(0)) {
            Box(Modifier.weight(1f).fillMaxHeight().border(1.dp, C.Border).padding(horizontal = 10.dp, vertical = 7.dp))
        }
    }
}
