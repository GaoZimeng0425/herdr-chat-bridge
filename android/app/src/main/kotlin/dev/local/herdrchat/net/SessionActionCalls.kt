package dev.local.herdrchat.net

/** 长按会话卡片能做的两件事要用到的下游调用（测试换假的）。 */
interface SessionActionCalls {
    suspend fun setLabel(terminal: String, key: String, value: String)
    suspend fun inspectTab(terminal: String): TabInfo
    suspend fun closeTab(terminal: String, seen: TabInfo)
}
