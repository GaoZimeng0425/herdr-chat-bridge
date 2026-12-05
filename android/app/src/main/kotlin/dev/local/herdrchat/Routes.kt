package dev.local.herdrchat

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * 类型安全路由（Navigation Compose 2.8+）：路由是 @Serializable 对象/类，
 * 改名/删路由在调用方编译期红（取代字符串路由——曾因字符串改名撞 saved state 崩溃）。
 */
@Serializable
data object Onboarding

/** 扫码配对（首启引导与设置页「重新配对」共用）。 */
@Serializable
data object ScanPair

@Serializable
data object Main

/**
 * 空间内页：`key` 是空间的身份（chat 包的 `spaceKey`）。线上名沿用旧的 `name`，
 * 升级前正好停在这一页的还能恢复（new-space-and-session 02）。
 */
@Serializable
data class Space(@SerialName("name") val key: String)

/** 搜索页（parity-1-discover 04；pad 双栏下改由左栏 shell 状态承载）。 */
@Serializable
data object Search

@Serializable
data class Chat(val terminal: String)

/** 用量页（session-info 03）：点 Inbox 标题行的小条进入；手机与 pad 都整页推（同只读终端画面）。 */
@Serializable
data object Usage

/** 普通程序子会话只读终端画面页（session-card-v2）。 */
@Serializable
data class TerminalScreen(val terminal: String)

/** 点一张会话卡 / 一个子会话后的去向：agent 进会话页，普通程序进只读终端画面（session-card-v2）。 */
fun agentRoute(agent: dev.local.herdrchat.net.Agent): Any =
    if (agent.isAgent) Chat(agent.terminal) else TerminalScreen(agent.terminal)
