package dev.local.herdrchat.chat

/**
 * command-palette 02 票：面板纯逻辑（/ 触发、过滤、按源模板、chips 过滤）。
 * 纯函数无 Android 依赖，单测直接钉（对齐 Composer/Grouping 模块惯例）。
 * 模板语义 = spike 08 实测：Claude `/name` REPL 原生展开零改动；ZCode 裸 `/name`
 * 被 command center 白名单拦不进模型，等价姿势是 `/skill name`。
 */

/** 面板命令条目（bridge CommandsService.List 的 UI 投影）。 */
data class PaletteCommand(val name: String, val description: String, val scope: String? = null)

/** 收藏条目：name + 会话来源（收藏是全局列表，展示按当前会话 source 过滤——spec 决策 5）。 */
data class FavoriteCommand(val name: String, val source: String)

/** / 触发判定：返回过滤查询串（空串 = 全量面板）或 null（不弹）。
 *  claude：`/token`（无空格）→ query=token；
 *  zcode 额外认已改写形态 `/skill token`（无参数段）→ query=token——续选换名不重开；
 *  参数段出现（命令名已闭合）→ null，面板退场（参数补完手动发——ZCode 范式）。 */
fun paletteQuery(draft: String, isZcode: Boolean): String? {
    if (!draft.startsWith("/")) return null
    val parts = draft.substring(1).split(' ', limit = 3)
    return when {
        parts.size == 1 -> parts[0]
        isZcode && parts.size == 2 && parts[0] == "skill" -> parts[1]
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

/** 点选补全（不提交）：按源出模板——claude `/name `；zcode `/skill name `。
 *  已有参数段保留（旧 token 换新名）；zcode 从 `/skill token …` 形态续选同样成立。 */
fun applyCommand(draft: String, name: String, isZcode: Boolean): String {
    val body = draft.substring(1)
    val rest = if (isZcode && body.startsWith("skill ")) {
        body.split(' ', limit = 3).getOrNull(2)?.trimStart()
    } else {
        body.split(' ', limit = 2).getOrNull(1)?.trimStart()
    }
    val head = if (isZcode) "/skill $name" else "/$name"
    return if (rest.isNullOrEmpty()) "$head " else "$head $rest"
}

/** Agent.source 裸串规整（net 层是 String）："zcode" 原样，其余（"claude"/缺省/未知）
 *  一律 claude——与 proto「UNSPECIFIED 按 claude_code」同惯例。收藏/清单/chips 共用。 */
fun normalizeSource(raw: String?): String = if (raw == "zcode") "zcode" else "claude"

/** chips 展示：全局收藏按当前会话 source 过滤，保存储序。 */
fun chipsFor(favorites: List<FavoriteCommand>, source: String): List<String> =
    favorites.filter { it.source == source }.map { it.name }
