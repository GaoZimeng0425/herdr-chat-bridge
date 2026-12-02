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

/** 点击 `+` 按钮切换命令面板后的新状态（草稿 + 是否强制展开面板）。 */
data class PaletteToggleResult(val draft: String, val forcedOpen: Boolean)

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

/** 结合 `/` 输入与 `+` 按钮开关解析当前命令面板过滤词；null 表示关闭。 */
fun resolvedPaletteQuery(draft: String, forcedOpen: Boolean): String? =
    paletteQuery(draft) ?: if (forcedOpen) "" else null

/**
 * 点击输入栏左侧 `+` 按钮切换命令面板：
 * - 未打开时：空草稿直接填入 `/`（与手打 `/` 完全一致，可继续打字过滤）；已有文字时保持草稿并强制展开面板；
 * - 已打开时：收起面板（若因 `+` 填入的单独 `/` 则清回空，已有 `/prefix` 则剥去前导 `/` 保留文字）。
 */
fun togglePalette(draft: String, forcedOpen: Boolean): PaletteToggleResult {
    val open = resolvedPaletteQuery(draft, forcedOpen) != null
    if (!open) {
        return if (draft.isBlank()) {
            PaletteToggleResult(draft = "/", forcedOpen = false)
        } else {
            PaletteToggleResult(draft = draft, forcedOpen = true)
        }
    }
    return when {
        forcedOpen -> PaletteToggleResult(draft = draft, forcedOpen = false)
        draft == "/" -> PaletteToggleResult(draft = "", forcedOpen = false)
        draft.startsWith("/") -> PaletteToggleResult(draft = draft.removePrefix("/"), forcedOpen = false)
        else -> PaletteToggleResult(draft = draft, forcedOpen = false)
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

/** 点选补全（不提交）：`/name `；已有参数段或非 `/` 草稿均保留在命令名之后。 */
fun applyCommand(draft: String, name: String): String {
    val rest = if (draft.startsWith("/")) {
        draft.substring(1).split(' ', limit = 2).getOrNull(1)?.trimStart()
    } else {
        draft.trimStart()
    }
    return if (rest.isNullOrEmpty()) "/$name " else "/$name $rest"
}

/** chips 展示：收藏保存储序。 */
fun chipsFor(favorites: List<FavoriteCommand>): List<String> = favorites.map { it.name }
