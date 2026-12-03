package dev.local.herdrchat.chat

/**
 * 命令面板纯逻辑（`/` 触发、过滤、模板、来源标签）。
 * 纯函数无 Android 依赖，单测直接钉（对齐 Composer/Grouping 模块惯例）。
 * 模板语义：Claude `/name` REPL 原生展开零改动。
 */

/** 面板命令条目（bridge CommandsService.List 的 UI 投影，保留 Claude 原生顺序）。 */
data class PaletteCommand(val name: String, val description: String, val scope: String? = null)

/** 命令来源标签（对应 Mods `$.command.list()` 的 `source` 字段）；未知来源不显示标签。 */
fun commandScopeLabel(scope: String?): String? = when (scope) {
    "builtin" -> "内置"
    "plugin" -> "插件"
    "user" -> "技能"
    "mcp" -> "MCP"
    else -> null
}

/** / 触发判定：返回过滤查询串（空串 = 全量面板）或 null（不弹）。
 *  `/token`（无空格）→ query=token；参数段出现（命令名已闭合）→ null，面板退场。 */
fun paletteQuery(draft: String): String? {
    if (!draft.startsWith("/")) return null
    val parts = draft.substring(1).split(' ', limit = 2)
    return when {
        parts.size == 1 -> parts[0]
        else -> null
    }
}

/**
 * 面板此刻的过滤词；null = 面板关着。两个来源互不干扰（用户 2026-12-02 定：`+` 不往草稿里写 `/`）：
 * - 手打 `/`：草稿自己就是过滤词（[paletteQuery]）；
 * - 点 `+`（[openedByButton]）：只切一个开关，草稿一个字都不动——面板列全量，不拿草稿当过滤词
 *   （草稿里是用户写给 Claude 的话，拿它去过滤命令没有道理）。
 * 手打 `/` 闭合（出现空格）时 [paletteQuery] 回 null，但只要开关还开着面板就还开着，由 `+` 或输入框失焦关
 * （面板只在输入框聚焦时开，2026-12-03 用户定——聚焦与否由调用方判定，这里不管）。
 */
fun paletteQueryFor(draft: String, openedByButton: Boolean): String? =
    if (openedByButton) "" else paletteQuery(draft)

/** 过滤：前缀命中在前、子串在后；组内保留 Claude 原生顺序；大小写不敏感；query 空 = 全量不截断。 */
fun filterCommands(commands: List<PaletteCommand>, query: String): List<PaletteCommand> {
    if (query.isEmpty()) return commands
    val q = query.lowercase()
    val prefix = commands.filter { it.name.lowercase().startsWith(q) }
    val substr = commands.filter {
        !it.name.lowercase().startsWith(q) && it.name.lowercase().contains(q)
    }
    return prefix + substr
}

/** 点选补全（不提交）：`/name `；已有参数段或非 `/` 草稿均保留在命令名之后。 */
fun applyCommand(draft: String, name: String): String {
    val rest = if (draft.startsWith("/")) {
        draft.substring(1).split(' ', limit = 2).getOrNull(1)?.trimStart()
    } else {
        draft.trimStart()
    }
    return if (rest.isNullOrEmpty()) "/$name " else "/$name $rest"
}
