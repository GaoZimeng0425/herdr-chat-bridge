package dev.local.herdrchat.net

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 「会话换了」自动重开的闸：连着换有上限，新整串一到清零。 */
class SessionSwitchReopenerTest {

    @Test
    fun `连着换没等到新整串 到上限就不再自动重开`() {
        val gate = SessionSwitchReopener(maxConsecutive = 3)
        assertTrue(gate.admit())
        assertTrue(gate.admit())
        assertTrue(gate.admit())
        assertFalse(gate.admit())
        assertFalse(gate.admit())
    }

    @Test
    fun `新整串到了就清零 隔着整串的切换各算各的`() {
        val gate = SessionSwitchReopener(maxConsecutive = 2)
        assertTrue(gate.admit())
        gate.onList()
        assertTrue(gate.admit())
        assertTrue(gate.admit())
        gate.onList()
        assertTrue(gate.admit())
    }

    @Test
    fun `认过失败之后不来新整串就一直是失败`() {
        val gate = SessionSwitchReopener(maxConsecutive = 1)
        assertTrue(gate.admit())
        assertFalse(gate.admit())
        gate.onList()
        assertTrue(gate.admit())
    }
}
