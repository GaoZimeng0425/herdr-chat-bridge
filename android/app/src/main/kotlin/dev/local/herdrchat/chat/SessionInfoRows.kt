package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.SessionInfo
import java.time.ZoneId
import java.util.Locale

/**
 * 会话信息抽屉的一行：左标签右值；[danger] = 值用 err 色（只有「跳过所有确认」）；[maxLines] = 值最多占几行
 * （「用过的技能」可折到 3 行，项目与分支 2 行——头部放不下时来这里看全；其余单行省略）。
 */
data class InfoRow(val label: String, val value: String, val danger: Boolean = false, val maxLines: Int = 1)

/**
 * 会话信息抽屉的行（session-info 02，DESIGN.md session-info-sheet）：模型 / 项目 / 分支 / 上下文 / 后台取自
 * [agent]（与卡片同源，随 Watch 实时），其余取自 bridge 的 [info]（还没取到为 null）。
 * 取不到的项整行不出；[nowMs] 是算会话时长与缓存过没过期用的「现在」，
 * [zone] 是写缓存到期钟点用的时区。
 */
fun sessionInfoRows(
    agent: Agent,
    info: SessionInfo?,
    nowMs: Long,
    zone: ZoneId = ZoneId.systemDefault(),
): List<InfoRow> = listOfNotNull(
    joinDotted(agent.model, agent.effort).takeIf { it.isNotEmpty() }?.let { InfoRow("模型", it) },
    projectDir(agent.cwd).takeIf { it.isNotEmpty() }?.let { InfoRow("项目", it, maxLines = PLACE_MAX_LINES) },
    agent.branch.trim().takeIf { it.isNotEmpty() }?.let { InfoRow("分支", it, maxLines = PLACE_MAX_LINES) },
    contextValue(agent.contextUsedTokens, agent.contextWindowTokens)?.let { InfoRow("上下文", it) },
    info?.let { totalTokens(it) }?.let { InfoRow("总 token", it) },
    info?.compactions?.takeIf { it > 0 }?.let { InfoRow("压缩次数", "$it 次") },
    info?.startedAtMs?.takeIf { it in 1..nowMs }?.let { InfoRow("会话时长", sessionDuration(nowMs - it)) },
    info?.takeIf { it.inputTokens > 0 }?.let { InfoRow("缓存命中", percentOneDecimal(it.cacheReadTokens, it.inputTokens)) },
    info?.cacheExpiresAtMs?.takeIf { it > 0 }
        ?.let { InfoRow("缓存到期", if (it <= nowMs) "已过期" else clockText(it, nowMs, zone)) },
    info?.permissionMode?.trim()?.takeIf { it.isNotEmpty() }?.let { permissionRow(it) },
    agent.tools.takeIf { it > 0 }?.let { InfoRow("后台", "$it 个在跑") },
    info?.skills?.map { it.trim() }?.filter { it.isNotEmpty() }?.takeIf { it.isNotEmpty() }
        ?.let { InfoRow("用过的技能", it.joinToString(" · "), maxLines = SKILLS_MAX_LINES) },
)

/** 「73%（730k / 1M）」；窗口未知只给「45k 已用」；已用为 0 → null。 */
private fun contextValue(used: Long, window: Long): String? = when {
    used <= 0 -> null
    window <= 0 -> "${compactTokens(used)} 已用"
    else -> "${Math.round(used * 100.0 / window)}%（${compactTokens(used)} / ${compactTokens(window)}）"
}

/** 「24.5M（输出 170k）」：输入（含缓存）加输出；旧 Mac 端不给输出时只写总数，都没有 → null。 */
private fun totalTokens(info: SessionInfo): String? {
    val total = info.inputTokens + info.outputTokens
    return when {
        total <= 0 -> null
        info.outputTokens <= 0 -> compactTokens(total)
        else -> "${compactTokens(total)}（输出 ${compactTokens(info.outputTokens)}）"
    }
}

/** token 数的短写：980 / 730k / 1M / 1.2M。 */
fun compactTokens(n: Long): String = when {
    n < 1_000 -> n.toString()
    n < 1_000_000 -> "${n / 1_000}k"
    else -> String.format(Locale.ROOT, "%.1f", n / 1_000_000.0).removeSuffix(".0") + "M"
}

/** 会话时长：「不到 1 分钟」/「35 分」/「27 小时 35 分」（照原型，不进位到天）。 */
fun sessionDuration(ms: Long): String {
    val minutes = ms / 60_000
    return when {
        minutes < 1 -> "不到 1 分钟"
        minutes < 60 -> "$minutes 分"
        else -> "${minutes / 60} 小时 ${minutes % 60} 分"
    }
}

private fun percentOneDecimal(part: Long, whole: Long): String =
    String.format(Locale.ROOT, "%.1f%%", part * 100.0 / whole)

private const val SKILLS_MAX_LINES = 3

private const val PLACE_MAX_LINES = 2

private const val BYPASS = "bypassPermissions"

private val PERMISSION_NAMES = mapOf(
    "default" to "默认（逐项确认）",
    "acceptEdits" to "自动接受编辑",
    "plan" to "计划模式",
    "auto" to "自动模式",
    BYPASS to "跳过所有确认",
)

/** 权限模式中文名；认不出的原样显示；只有跳过所有确认标红。 */
private fun permissionRow(mode: String): InfoRow =
    InfoRow("权限模式", PERMISSION_NAMES[mode] ?: mode, danger = mode == BYPASS)
