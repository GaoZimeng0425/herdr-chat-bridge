package dev.local.herdrchat

import androidx.datastore.preferences.core.preferencesOf
import dev.local.remotelink.core.PairingCode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 存着的配置怎么变成要连的配对（multi-network），以及两种 Mac 出的配对码都认。 */
class BridgePairingTest {

    @Test
    fun `没配对是 null`() {
        assertNull(preferencesOf().bridgePairing())
        assertNull(preferencesOf(bridgeUrlKey to " ", bridgeTokenKey to "t").bridgePairing())
        assertNull(preferencesOf(bridgeUrlKey to "10.0.0.1:7790").bridgePairing())
        assertNull(preferencesOf(bridgeUrlKey to "没有端口", bridgeTokenKey to "t").bridgePairing())
    }

    @Test
    fun `老装机没存过名单 就只有 url 那一个`() {
        assertEquals(listOf("10.0.0.1:7790"), addresses(url = "ws://10.0.0.1:7790/v1", urls = null))
    }

    @Test
    fun `名单按配对码的优先级 上次连上的挪到最前`() {
        val urls = "10.0.0.1:7790\n10.0.0.2:7790\n10.0.0.3:7790"
        assertEquals(listOf("10.0.0.3:7790", "10.0.0.1:7790", "10.0.0.2:7790"), addresses("10.0.0.3:7790", urls))
        assertEquals(listOf("10.0.0.1:7790", "10.0.0.2:7790", "10.0.0.3:7790"), addresses("10.0.0.1:7790", urls))
    }

    @Test
    fun `上次连上的不在名单里 就按名单 认不出的那行跳过`() {
        assertEquals(listOf("10.0.0.1:7790", "10.0.0.2:7790"), addresses("10.0.0.9:7790", "10.0.0.1:7790\n坏的\n10.0.0.2:7790"))
    }

    /** 与 mac 编码侧的测试同一份字面量：装着旧版的 Mac 只给一个地址 */
    @Test
    fun `新旧 Mac 出的配对码都认`() {
        val token = "0123456789abcdef".repeat(4)
        val older = """{"host":"100.119.43.15","name":"测试的 Mac","port":7790,"token":"$token","v":1}"""
        val newer = """{"host":"192.168.56.114","hosts":["192.168.56.114:7790","172.28.96.235:7790"],"name":"测试的 Mac","port":7790,"token":"$token","v":1}"""
        assertEquals(listOf("100.119.43.15:7790"), scanned(older))
        assertEquals(listOf("192.168.56.114:7790", "172.28.96.235:7790"), scanned(newer))
    }

    private fun addresses(url: String, urls: String?): List<String>? {
        val prefs = if (urls == null) {
            preferencesOf(bridgeUrlKey to url, bridgeTokenKey to "t")
        } else {
            preferencesOf(bridgeUrlKey to url, bridgeTokenKey to "t", bridgeUrlsKey to urls)
        }
        return prefs.bridgePairing()?.endpoints?.map { it.toString() }
    }

    private fun scanned(code: String): List<String> =
        (PairingCode.decode(code) as PairingCode.Outcome.Ok).pairing.endpoints.map { it.toString() }
}
