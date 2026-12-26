package dev.local.herdrchat.net

import dev.local.remotelink.core.Endpoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** prefs 里历史/新两种地址形态的解析（老装机 ws:// 迁移零改动）。 */
class BridgeStateTest {

    @Test
    fun `旧 WS 地址剥协议与路径`() {
        assertEquals(Endpoint.of("100.119.43.15", 7790), parseTarget("ws://100.119.43.15:7790/v1"))
        assertEquals(Endpoint.of("100.119.43.15", 7790), parseTarget("ws://100.119.43.15:7790"))
        assertEquals(Endpoint.of("100.119.43.15", 7790), parseTarget("http://100.119.43.15:7790/v1"))
    }

    @Test
    fun `新裸地址原样`() {
        assertEquals(Endpoint.of("herdr.local", 7001), parseTarget("herdr.local:7001"))
        assertEquals(Endpoint.of("100.119.43.15", 7790), parseTarget(" 100.119.43.15:7790 "))
    }

    @Test
    fun `坏形态给 null`() {
        assertNull(parseTarget("100.119.43.15")) // 无端口
        assertNull(parseTarget("host:"))
        assertNull(parseTarget("host:notaport"))
        assertNull(parseTarget("host:99999"))
        assertNull(parseTarget(""))
    }
}
