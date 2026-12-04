package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 还没接入的 agent（agent-adapters 01）：整串为空、适配器状态为缺省时，会话页要点名是哪种 agent。 */
class UnadaptedAgentTest {

    @Test
    fun `状态缺省且不是 Claude Code 点名 agent 种类`() {
        assertEquals("opencode", unadaptedAgent(app = "opencode", adapterState = null))
        assertEquals("omp", unadaptedAgent(app = "omp", adapterState = null))
        // 认不出的种类：没有适配器，照原名点名
        assertEquals("codex", unadaptedAgent(app = "codex", adapterState = null))
    }

    @Test
    fun `内容有人提供 认不出种类 或是 Claude Code 都不算没接入`() {
        // 有了适配器的 opencode（正常 / 没报到 / 不可用）：后两种的提示行另有归宿（票 02），不走这一句
        assertNull(unadaptedAgent(app = "opencode", adapterState = "ok"))
        assertNull(unadaptedAgent(app = "opencode", adapterState = "not_reported"))
        assertNull(unadaptedAgent(app = "opencode", adapterState = "unavailable"))
        // 认不出种类（agent 不在快照里、或还没上报）
        assertNull(unadaptedAgent(app = "", adapterState = null))
        assertNull(unadaptedAgent(app = null, adapterState = null))
        // Claude Code 的内容不靠适配器状态：旧 bridge 不带这个字段（= 缺省），不能把它说成没接入
        assertNull(unadaptedAgent(app = "claude-code", adapterState = null))
    }
}
