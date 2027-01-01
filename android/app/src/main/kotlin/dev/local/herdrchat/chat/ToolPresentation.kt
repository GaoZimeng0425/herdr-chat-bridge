package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolDetailSection

/**
 * 工具调用的呈现规则（对齐 T3 Code 的 classifyToolActivity / summarizeToolGroup /
 * workEntryHiddenByToolCallVisibility）。纯逻辑无 Android 依赖，单测直接钉。
 */

/** 工具种类：决定图标，也是整组汇总里的计数单位。按工具名归类，覆盖 Claude 内建工具与常见 MCP 工具。 */
enum class ToolKind { Command, Read, Edit, Search, Web, Agent, Plan, Ask, Skill, Other }

fun toolKind(name: String): ToolKind {
    // MCP 工具名形如 mcp__<server>__<tool>，只看最后一段
    val n = name.trim().substringAfterLast("__").lowercase().replace('_', '-')
    return when (n) {
        "bash", "shell", "terminal", "powershell", "computer", "execute", "run-command" -> ToolKind.Command
        "read", "notebook-read", "view", "image", "notebookread", "read-file", "readfile", "read-text-file" -> ToolKind.Read
        "edit", "write", "multi-edit", "multiedit", "notebook-edit", "notebookedit", "patch", "edit-file", "apply-patch" -> ToolKind.Edit
        "glob", "grep", "ls", "find", "ripgrep", "rg", "code-search", "search-files", "codebase-search" -> ToolKind.Search
        "websearch", "web-search", "webfetch", "web-fetch", "fetch" -> ToolKind.Web
        "task", "agent", "subagent" -> ToolKind.Agent
        "todo-write", "todowrite", "todo" -> ToolKind.Plan
        "ask-user-question", "askuserquestion" -> ToolKind.Ask
        "skill", "invoke-skill" -> ToolKind.Skill
        else -> ToolKind.Other
    }
}

/** 行标签最长 200 字（T3 的 WORK_LOG_LABEL_MAX_LENGTH）：Android 上过长的单行标题会拖慢布局。 */
const val TOOL_LABEL_MAX_LENGTH = 200

private val WHITESPACE = Regex("\\s+")

/** 行标签：优先服务端给的摘要（Claude 为每次调用写的 description），没有就用工具名；空白折叠。 */
fun toolLabel(tool: Part.Tool): String = compactLabel(tool.summary.ifBlank { tool.name })

fun compactLabel(raw: String): String {
    val text = raw.trim().replace(WHITESPACE, " ")
    return if (text.length <= TOOL_LABEL_MAX_LENGTH) text else text.take(TOOL_LABEL_MAX_LENGTH - 1) + "…"
}

/**
 * 这张工具卡点开是不是内联看改动（moshi-parity 06，对标 Moshi 的 Patch 卡）：改动类工具（[ToolKind.Edit]）且已落盘。
 * 行上点一下在行下展开红绿 diff，不再直接跳详情页；详情页从内联块末尾的「完整详情」进。
 */
fun showsInlineDiff(tool: Part.Tool): Boolean = toolKind(tool.name) == ToolKind.Edit && !isLiveTool(tool)

/** 详情里要内联显示的段：只取改动段（[ToolDetailSection.Kind.Diff]，按先后），其余留给详情页。 */
fun inlineDiffSections(detail: ToolDetail): List<ToolDetailSection> =
    detail.sections.filter { it.kind == ToolDetailSection.Kind.Diff }

/**
 * 整组工具的汇总（组头收起时的一句），取法照 T3 的 summarizeToolGroup：按种类计数，按
 * [summaryPriority] 取前两类的描述，再按首次出现的顺序排；其余调用并成「另有 N 个操作」。
 * 最多三段，窄屏也放得下。
 */
fun toolGroupSummary(tools: List<Part.Tool>): String {
    val counts = LinkedHashMap<ToolKind, Int>()
    for (tool in tools) counts[toolKind(tool.name)] = (counts[toolKind(tool.name)] ?: 0) + 1
    val firstSeen = counts.keys.toList()
    val chosen = counts.entries
        .sortedWith(compareBy({ summaryPriority(it.key) }, { firstSeen.indexOf(it.key) }))
        .take(SUMMARY_KINDS)
        .sortedBy { firstSeen.indexOf(it.key) }
    val clauses = chosen.map { (kind, n) -> kindClause(kind, n) }.toMutableList()
    val remaining = tools.size - chosen.sumOf { it.value }
    if (remaining > 0) clauses += "另有 $remaining 个操作"
    return when (clauses.size) {
        0 -> ""
        1 -> clauses[0]
        2 -> clauses.joinToString("、")
        else -> clauses.dropLast(1).joinToString("、") + "，" + clauses.last()
    }
}

private const val SUMMARY_KINDS = 2

private fun kindClause(kind: ToolKind, n: Int): String = when (kind) {
    // 动词收成单字：中文照字面译 T3 的 "Ran / Read / Changed" 在 360dp 宽下会被截断
    ToolKind.Command -> "跑 $n 条命令"
    ToolKind.Read -> "读 $n 个文件"
    ToolKind.Edit -> "改 $n 处文件"
    ToolKind.Search -> "搜 $n 次"
    ToolKind.Web -> "联网 $n 次"
    ToolKind.Agent -> "$n 个子任务"
    ToolKind.Plan -> if (n == 1) "更新计划" else "更新计划 $n 次"
    ToolKind.Ask -> "提问 $n 次"
    ToolKind.Skill -> "调 $n 次技能"
    ToolKind.Other -> "工具调用 $n 次"
}

/** 汇总里的取用优先级（T3 的 summaryActionPriority）：命令、修改、子任务这类「动作」在前，「其它」垫底。 */
private fun summaryPriority(kind: ToolKind): Int = when (kind) {
    ToolKind.Command, ToolKind.Edit, ToolKind.Agent -> 0
    ToolKind.Other -> 2
    else -> 1
}

/**
 * 聊天里显示多少工具调用（T3 Code 的 ToolCallVisibility，默认全部显示）。四档都只管工具调用
 * 之外还各有一点差别，见 [visibleBlocks]；审批、提问是独立面板、发送失败有自己的提示，
 * 都不经过那条过滤——T3 的「审批、提问、错误始终显示」在这里天然成立。
 */
enum class ToolVisibility(val label: String, val hint: String) {
    ShowAll("全部显示", "每次调用都在"),
    HideSuccessful("隐藏成功的", "只留进行中的和失败的"),
    HideAll("全部隐藏", "工具调用都不显示，思考保留"),
    Zen("仅最终回答", "每轮只留最后的回复"),
    ;

    companion object {
        fun fromRaw(raw: String?): ToolVisibility = entries.firstOrNull { it.name == raw } ?: ShowAll
    }
}

/**
 * 按可见性过滤要显示的块（语义照 T3）：
 * - 隐藏成功的：逐条隐藏——一组里只留没回结果的和失败的，全藏掉了才整组消失；
 * - 全部隐藏：只藏工具调用，思考照常；
 * - 仅最终回答：每一轮（两条用户消息之间的 AI 输出）只留该轮最后一次工具调用之后的文本，
 *   思考与中间过程都不显示；没有工具调用的轮次整段保留。
 */
fun visibleBlocks(blocks: List<DisplayBlock>, visibility: ToolVisibility): List<DisplayBlock> = when (visibility) {
    ToolVisibility.ShowAll -> blocks
    ToolVisibility.HideSuccessful -> blocks.mapNotNull { block ->
        if (block !is DisplayBlock.Tools) {
            block
        } else {
            block.tools.filterNot { it.result?.ok == true }.takeIf { it.isNotEmpty() }?.let { block.copy(tools = it) }
        }
    }
    ToolVisibility.HideAll -> blocks.filterNot { it is DisplayBlock.Tools }
    ToolVisibility.Zen -> {
        val kept = mutableListOf<DisplayBlock>()
        var i = 0
        while (i < blocks.size) {
            if (blocks[i].startsTurn) {
                kept += blocks[i]
                i++
                continue
            }
            var end = i
            var lastTool = -1
            while (end < blocks.size && !blocks[end].startsTurn) {
                if (blocks[end] is DisplayBlock.Tools) lastTool = end
                end++
            }
            for (k in i until end) {
                if ((blocks[k] is DisplayBlock.Rich && k > lastTool) || blocks[k] is DisplayBlock.Notice) kept += blocks[k]
            }
            i = end
        }
        kept
    }
}
