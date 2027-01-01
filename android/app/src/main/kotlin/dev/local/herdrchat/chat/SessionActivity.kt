package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent

/**
 * 会话页活动 pill 的内容（moshi-parity 07，对标 Moshi 右上角的 activity pill）：这条会话名下在跑的事。
 * [children] = 直接子会话（agent 与普通程序都在），按列表原序；[backgroundCommands] = bridge 报的「在跑的事」
 * 里扣掉还在回复的子会话后剩下的，算后台命令（不为负）。
 */
data class SessionActivity(
    val children: List<Agent>,
    val backgroundCommands: Int,
) {
    /** pill 上的数：bridge 报的在跑的事（命令 + 子代理），同 [Agent.tools]。 */
    val running: Int = children.count { it.state == "working" } + backgroundCommands
}

/**
 * 这条会话有没有在跑的事、都是什么：`Agent.tools`（正在并行的事：命令与子代理，bridge 给的计数）> 0 才有 pill；
 * 为 0 时没有 pill、也没有面板（空闲会话头部不放东西）。
 */
fun activityFor(agent: Agent?, agents: List<Agent>): SessionActivity? {
    if (agent == null || agent.tools <= 0) return null
    val children = agents.filter { it.parent == agent.terminal }
    val background = (agent.tools.toInt() - children.count { it.state == "working" }).coerceAtLeast(0)
    return SessionActivity(children, background)
}
