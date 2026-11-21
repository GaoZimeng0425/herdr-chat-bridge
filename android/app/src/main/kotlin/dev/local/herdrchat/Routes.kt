package dev.local.herdrchat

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

@Serializable
data class Space(val name: String)

@Serializable
data class Chat(val terminal: String)
