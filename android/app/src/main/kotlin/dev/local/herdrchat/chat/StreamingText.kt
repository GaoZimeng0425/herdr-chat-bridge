package dev.local.herdrchat.chat

import org.commonmark.Extension
import org.commonmark.ext.autolink.AutolinkExtension
import org.commonmark.ext.gfm.strikethrough.StrikethroughExtension
import org.commonmark.ext.gfm.tables.TablesExtension
import org.commonmark.node.Node
import org.commonmark.parser.Parser

/**
 * 流式两段式拆块（02 票，ZCode streaming-markdown-reveal 思想）：流式中的消息按
 * 块级单元拆——已闭合块交 Markdown 渲染（未变块由 UI 侧 key() 整体 skip，
 * 不重解析），仅末块纯文本；未闭合 ``` 围栏所在块起到结尾整体并入末块等宽原样，
 * 消除流式中码块反复开合闪烁。完成边沿（working→idle/done）由 UI 整条切完整
 * 渲染，不走本拆分。历史消息（chat.history 前插 / 打开首屏）一律直接完成态。
 *
 * 已知偏差（保守优先，与围栏行单换行连接的正文一起等宽）：commonmark 里段落
 * 延续行上的 ``` 不开围栏，完成边沿由完整渲染消歧；流式期间整块等宽是稳定优先
 * 的保守呈现，不追求与完成态逐字符一致。
 */
sealed interface StreamBlock {
    /** 结构闭合的块级单元（段落/列表/表格/闭合码块），Markdown 渲染。 */
    data class Closed(val markdown: String) : StreamBlock

    /** 未闭合 ``` 围栏尾（含围栏行），等宽原样、不做块级样式。 */
    data class OpenCode(val content: String) : StreamBlock

    /** 进行中的普通文本末块，与正文同字体同色。 */
    data class OpenText(val text: String) : StreamBlock
}

private const val FENCE = "```"

/** 围栏行数（行首 ``` 计一行一栏，贴 commonmark「行首才算围栏」；行中内联不算）。 */
private fun fenceCount(chunk: String): Int =
    chunk.lineSequence().count { it.trimStart(' ').startsWith(FENCE) }

private fun hasFenceLine(chunk: String): Boolean =
    chunk.lineSequence().any { it.trimStart(' ').startsWith(FENCE) }

fun streamingBlocks(text: String): List<StreamBlock> {
    if (text.isBlank()) return emptyList()
    val chunks = text.split(Regex("\n{2,}")).filter { it.isNotBlank() }
    if (chunks.isEmpty()) return emptyList()

    // 逐块累计围栏奇偶：计数变奇=围栏未闭合，从该块起到结尾整体并入 OpenCode
    // （切块会把围栏内的空行也切开，靠合并恢复）
    var fences = 0
    for ((index, chunk) in chunks.withIndex()) {
        fences += fenceCount(chunk)
        if (fences % 2 == 1) {
            val closed = chunks.take(index).map { StreamBlock.Closed(it) }
            return closed + StreamBlock.OpenCode(chunks.drop(index).joinToString("\n\n"))
        }
    }

    // 全部围栏闭合：末块是围栏块=结构完整 → Closed；普通文本 → 进行中 OpenText
    val last = chunks.last()
    val tail = if (hasFenceLine(last)) StreamBlock.Closed(last) else StreamBlock.OpenText(last)
    return chunks.dropLast(1).map { StreamBlock.Closed(it) } + tail
}

/** markdown 扩展（gfm 表格 / 删除线 / 自动链接）：预检与渲染器（ui/markdown）共用同一份。 */
internal val MARKDOWN_EXTENSIONS: List<Extension> =
    listOf(TablesExtension.create(), StrikethroughExtension.create(), AutolinkExtension.create())

/**
 * 单条 markdown 错误边界预检（02 票）：按渲染路径同款配置（gfm 表格/删除线/
 * autolink 扩展——与 ui/markdown 的渲染器同一套）预跑解析，崩 → false；解析过但
 * AST 深度超阈值也 → false——渲染器递归遍历语法树，深嵌套树进组合会爆栈
 * （Parser 建树是循环式，爆点在下游）。UI 降级纯文本不炸列表。catch Throwable：
 * 栈溢出是 Error 不是 Exception。
 */
fun markdownSafe(text: String): Boolean = try {
    astDepth(RENDER_PARSER.get().parse(text)) <= MAX_AST_DEPTH
} catch (_: Throwable) {
    false
}

private val RENDER_PARSER: ThreadLocal<Parser> = ThreadLocal.withInitial {
    Parser.builder().extensions(MARKDOWN_EXTENSIONS).build()
}

/** 渲染递归深度上限：真实 markdown 远达不到，超了就是畸形输入。 */
private const val MAX_AST_DEPTH = 500

/** 迭代数 AST 深度（自身不递归——检查者不能先爆栈）。 */
private fun astDepth(root: Node): Int {
    var max = 0
    val stack = ArrayDeque<Pair<Node, Int>>()
    stack.addLast(root to 1)
    while (stack.isNotEmpty()) {
        val (node, depth) = stack.removeLast()
        if (depth > max) max = depth
        var child = node.firstChild
        while (child != null) {
            stack.addLast(child to depth + 1)
            child = child.next
        }
    }
    return max
}
