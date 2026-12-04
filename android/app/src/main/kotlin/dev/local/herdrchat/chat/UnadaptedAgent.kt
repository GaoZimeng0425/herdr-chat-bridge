package dev.local.herdrchat.chat

/**
 * 还没接入的 agent（agent-adapters 01）：bridge 里没有这种 agent 的适配器——整串为空、适配器状态为缺省。
 * 会话页的空列表不说成「空会话」（它在电脑上多半正在聊，只是手机看不到），点名是哪种 agent。
 *
 * 返回 agent 的种类（hc 上报的原名，如 "opencode"）；null = 不属于这种情形：内容有人提供（正常 / 没报到 / 不可用，
 * 后两种的提示行另有归宿，票 02）、认不出种类，或是 Claude Code——它的内容不靠适配器状态，旧 bridge 也不带这个字段。
 */
fun unadaptedAgent(app: String?, adapterState: String?): String? =
    if (adapterState == null && !app.isNullOrEmpty() && app != "claude-code") app else null
