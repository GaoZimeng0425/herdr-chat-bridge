package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 手机认得哪几种 agent（agent-adapters 02）：按 hc 上报的种类名认，认得出的各有显示名。 */
class AgentKindTest {

    @Test
    fun `三种 agent 按 hc 上报的种类名认 各有显示名`() {
        assertEquals("Claude Code", AgentKind.of("claude-code")?.label)
        assertEquals("omp", AgentKind.of("omp")?.label)
        assertEquals("opencode", AgentKind.of("opencode")?.label)
    }

    @Test
    fun `认不出的种类归空 没上报也是`() {
        assertNull(AgentKind.of("codex"))
        assertNull(AgentKind.of(""))
        assertNull(AgentKind.of(null))
    }
}
