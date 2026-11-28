package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part

/**
 * 工具调用的呈现规则（对齐 T3 Code 的 classifyToolActivity / summarizeToolGroup）。
 * 纯逻辑无 Android 依赖，单测直接钉。
 */

/** 工具种类：决定图标与整组汇总里的量词。按工具名归类，覆盖 Claude 内建工具与常见 MCP 工具。 */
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

/** 行标签：优先服务端给的摘要（Claude 为每次调用写的 description），没有就用工具名；空白折叠。 */
fun toolLabel(tool: Part.Tool): String = compactLabel(tool.summary.ifBlank { tool.name })

fun compactLabel(raw: String): String {
    val text = raw.trim().replace(Regex("\\s+"), " ")
    return if (text.length <= TOOL_LABEL_MAX_LENGTH) text else text.take(TOOL_LABEL_MAX_LENGTH - 1) + "…"
}

/** 整组工具的汇总（组头收起时的一句）：按种类计数，用「 · 」连接。 */
fun toolGroupSummary(tools: List<Part.Tool>): String {
    val counts = LinkedHashMap<ToolKind, Int>()
    for (tool in tools) counts[toolKind(tool.name)] = (counts[toolKind(tool.name)] ?: 0) + 1
    return counts.entries.joinToString(" · ") { (kind, n) ->
        when (kind) {
            ToolKind.Command -> "执行 $n 条命令"
            ToolKind.Read -> "读取 $n 个文件"
            ToolKind.Edit -> "修改 $n 处文件"
            ToolKind.Search -> "搜索 $n 次"
            ToolKind.Web -> "联网 $n 次"
            ToolKind.Agent -> "$n 个子任务"
            ToolKind.Plan -> if (n == 1) "更新计划" else "更新计划 $n 次"
            ToolKind.Ask -> "提问 $n 次"
            ToolKind.Skill -> "调用技能 $n 次"
            ToolKind.Other -> "工具调用 $n 次"
        }
    }
}

/** 聊天里显示多少工具调用（T3 Code 的 ToolCallVisibility，默认全部显示）。 */
enum class ToolVisibility(val label: String, val hint: String) {
    ShowAll("全部显示", "每次调用都在"),
    HideSuccessful("隐藏成功的", "只留进行中的和失败的"),
    HideAll("全部隐藏", "工具与思考都不显示"),
    Zen("仅最终回答", "只留最后的回复"),
    ;

    companion object {
        fun fromRaw(raw: String?): ToolVisibility = entries.firstOrNull { it.name == raw } ?: ShowAll
    }
}

/**
 * 按可见性过滤要显示的块。审批 / 提问是独立面板、失败有专门的发送失败提示，
 * 都不经过这里——「审批、提问、错误始终显示」是 T3 的口径，这里天然成立。
 */
fun visibleBlocks(blocks: List<DisplayBlock>, visibility: ToolVisibility): List<DisplayBlock> = when (visibility) {
    ToolVisibility.ShowAll -> blocks
    ToolVisibility.HideSuccessful ->
        blocks.filterNot { block ->
            block is DisplayBlock.Tools && block.tools.isNotEmpty() && block.tools.all { it.result?.ok == true }
        }
    ToolVisibility.HideAll -> blocks.filterNot { it is DisplayBlock.Tools || it is DisplayBlock.Reasoning }
    ToolVisibility.Zen -> {
        // 最终回答 = 最后一次工具调用之后的 AI 文本；用户消息照常保留
        val lastTool = blocks.indexOfLast { it is DisplayBlock.Tools }
        blocks.filterIndexed { index, block ->
            when {
                block is DisplayBlock.Tools || block is DisplayBlock.Reasoning -> false
                block is DisplayBlock.Rich -> lastTool < 0 || index > lastTool
                else -> true
            }
        }
    }
}
