package dev.local.herdrchat.ui

import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.BridgeStatus
import org.junit.Assert.assertEquals
import org.junit.Test

/** 连接指示（stateless-bridge 07）：bridge 连上但 hc 未连 → 「hc 未连接」，与 Mac 离线区分开。 */
class ConnIndicatorTest {

    private fun status(hc: Boolean) = BridgeStatus(hcConnected = hc, bridgeVersion = "0.2.0", hcVersion = "")

    @Test fun `bridge 已连且 hc 已连 = 已连接`() {
        assertEquals(ConnIndicator("已连接", ConnTone.Ok), connIndicator(BridgeState.Ready, status(hc = true)))
    }

    @Test fun `bridge 已连但 hc 未连 = hc 未连接`() {
        assertEquals(ConnIndicator("hc 未连接", ConnTone.Warn), connIndicator(BridgeState.Ready, status(hc = false)))
    }

    @Test fun `status 未到 不误报 hc 未连接`() {
        assertEquals(ConnIndicator("已连接", ConnTone.Ok), connIndicator(BridgeState.Ready, null))
    }

    @Test fun `bridge 未连时 hc 状态是陈值 不看`() {
        assertEquals(ConnIndicator("未连接", ConnTone.Err), connIndicator(BridgeState.Disconnected, status(hc = false)))
        assertEquals(ConnIndicator("连接中", ConnTone.Warn), connIndicator(BridgeState.Connecting, status(hc = true)))
        assertEquals(ConnIndicator("要重新配对", ConnTone.Err), connIndicator(BridgeState.Unauthorized, status(hc = true)))
    }

    @Test fun `版本行 未知显示破折号`() {
        assertEquals("bridge 0.2.0 · hc 0.1.21", versionsLine(BridgeStatus(true, "0.2.0", "0.1.21")))
        assertEquals("bridge 0.2.0 · hc —", versionsLine(BridgeStatus(false, "0.2.0", "")))
        assertEquals("—", versionsLine(null))
    }
}
