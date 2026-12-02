package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.BridgeEvent

/** 横幅说的「发生了什么」（parity-1-discover 05）。 */
enum class BannerKind(val text: String) {
    NeedsYou("需要你"),
    Error("出错了，需要你"),
    Done("完成了"),
}

/** 一条横幅：别的会话转为需要你 / 出错 / 完成。[space] 给头像取身份色与首字。 */
data class Banner(val terminal: String, val title: String, val space: String, val kind: BannerKind)

private fun kindOf(state: String?): BannerKind? = when (state) {
    "blocked" -> BannerKind.NeedsYou
    "error" -> BannerKind.Error
    "done" -> BannerKind.Done
    else -> null
}

/**
 * 横幅触发的纯归约：Watch 流的 `updated` 事件与该会话之前的状态（[previous] = 事件到达前的会话表）比较，
 * 转为 需要你 / 出错 / 完成 时产生一条。快照（首份与重连重推）、`gone`、状态没变、之前没见过的会话、
 * 非 agent 子终端都不产生。
 */
fun bannerFor(previous: List<Agent>, event: BridgeEvent): Banner? {
    if (event !is BridgeEvent.AgentUpdated) return null
    val now = event.agent
    if (!now.isAgent) return null
    val before = previous.firstOrNull { it.terminal == now.terminal } ?: return null
    if (before.state == now.state) return null
    val kind = kindOf(now.state) ?: return null
    return Banner(
        terminal = now.terminal,
        title = now.title.ifBlank { projectDir(now.cwd).ifBlank { now.terminal } },
        space = whereSpace(now.where),
        kind = kind,
    )
}

/**
 * 横幅的抑制条件（parity-1-discover 05；演示模式那条由 02 接上）：用户正在看那个会话、app 不在前台、
 * 引导页，都不弹。被挡下的横幅直接丢弃——回到前台不补弹。
 *
 * 「正在看」与写已读同一口径（见 [SeenMarker]）：会话页在组合中且 app 在前台，[setChatVisible] 由
 * ChatVisibility 如实报告。还没报告过前后台时按不在前台处理。
 */
class BannerGate {
    private var visibleTerminal: String? = null
    private var foreground = false
    private var onboarding = true

    /** 会话页可见性变化；换会话时旧页面的「不可见」晚到不清掉新页面。 */
    fun setChatVisible(terminal: String, visible: Boolean) {
        visibleTerminal = if (visible) terminal else visibleTerminal.takeIf { it != terminal }
    }

    fun setForeground(value: Boolean) {
        foreground = value
    }

    fun setOnboarding(value: Boolean) {
        onboarding = value
    }

    fun admits(banner: Banner): Boolean = foreground && !onboarding && visibleTerminal != banner.terminal
}

/** 正在展示的横幅；[id] 单调递增，给 5 秒到时消失认领用（旧横幅的到时不清掉新的）。 */
data class ShownBanner(val id: Long, val banner: Banner)

/**
 * 根布局顶部的全局插槽（parity-1-discover 05 建）：内容全部来自应用状态，根布局只负责摆放。
 * 现在只有横幅；演示模式的细条（02）之后也挂这里。
 */
data class TopSlot(val banner: ShownBanner? = null)

/** 同一时刻只留最新一条：新来的替换旧的。 */
fun TopSlot.show(banner: Banner, id: Long): TopSlot = copy(banner = ShownBanner(id, banner))

/** 撤下横幅（不论哪条）：退到后台、回到引导页。 */
fun TopSlot.clearBanner(): TopSlot = copy(banner = null)

/** 撤下 [id] 那条；已被更新的横幅替换时什么也不做。 */
fun TopSlot.dismiss(id: Long): TopSlot = if (banner?.id == id) copy(banner = null) else this
