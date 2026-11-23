package dev.local.herdrchat.chat

/**
 * command-palette 02 票：面板纯逻辑（/ 触发、过滤、模板）。
 * 纯函数无 Android 依赖，单测直接钉（对齐 Composer/Grouping 模块惯例）。
 * 模板语义 = spike 08 实测：Claude `/name` REPL 原生展开零改动。
 * zcode 的 `/skill name` 改写形态已随 zcode 支持移除（2026-11-23）。
 */

/** 面板命令条目（bridge CommandsService.List 的 UI 投影）。 */
data class PaletteCommand(val name: String, val description: String, val scope: String? = null)

/** 收藏条目（全局列表，chips 展示保存储序）。曾带 source 维度，zcode 移除后单源。 */
data class FavoriteCommand(val name: String)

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

/** 过滤：前缀命中在前、子串在后（skills 量级小，不上子序列模糊——spec 决策 4）；
 *  大小写不敏感；query 空 = 全量；limit 截断防爆屏。 */
fun filterCommands(commands: List<PaletteCommand>, query: String, limit: Int = 24): List<PaletteCommand> {
    if (query.isEmpty()) return commands.take(limit)
    val q = query.lowercase()
    val prefix = commands.filter { it.name.lowercase().startsWith(q) }
    val substr = commands.filter {
        !it.name.lowercase().startsWith(q) && it.name.lowercase().contains(q)
    }
    return (prefix + substr).take(limit)
}

/** 点选补全（不提交）：`/name `；已有参数段保留（旧 token 换新名）。 */
fun applyCommand(draft: String, name: String): String {
    val rest = draft.substring(1).split(' ', limit = 2).getOrNull(1)?.trimStart()
    return if (rest.isNullOrEmpty()) "/$name " else "/$name $rest"
}

/** chips 展示：收藏保存储序。 */
fun chipsFor(favorites: List<FavoriteCommand>): List<String> = favorites.map { it.name }
