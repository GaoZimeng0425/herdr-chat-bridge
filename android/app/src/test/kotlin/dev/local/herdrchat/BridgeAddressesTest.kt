package dev.local.herdrchat

import androidx.datastore.preferences.core.preferencesOf
import org.junit.Assert.assertEquals
import org.junit.Test

/** 手机挨个试的地址是怎么从配置里来的（multi-network）。 */
class BridgeAddressesTest {

    @Test
    fun `没配对是空表`() {
        assertEquals(emptyList<String>(), preferencesOf().bridgeAddresses())
        assertEquals(emptyList<String>(), preferencesOf(bridgeUrlKey to " ", bridgeTokenKey to "t").bridgeAddresses())
    }

    @Test
    fun `老装机没存过名单 就只有 url 那一个`() {
        val prefs = preferencesOf(bridgeUrlKey to "ws://10.0.0.1:7790/v1", bridgeTokenKey to "t")
        assertEquals(listOf("ws://10.0.0.1:7790/v1"), prefs.bridgeAddresses())
    }

    @Test
    fun `名单按配对码的优先级 上次连上的挪到最前`() {
        val prefs = preferencesOf(
            bridgeUrlKey to "c:7790",
            bridgeTokenKey to "t",
            bridgeUrlsKey to "a:7790\nb:7790\nc:7790",
        )
        assertEquals(listOf("c:7790", "a:7790", "b:7790"), prefs.bridgeAddresses())
        assertEquals(listOf("a:7790", "b:7790", "c:7790"), preferencesOf(bridgeUrlKey to "a:7790", bridgeUrlsKey to "a:7790\nb:7790\nc:7790").bridgeAddresses())
    }

    @Test
    fun `上次连上的不在名单里 就按名单`() {
        val prefs = preferencesOf(bridgeUrlKey to "x:7790", bridgeUrlsKey to "a:7790\nb:7790")
        assertEquals(listOf("a:7790", "b:7790"), prefs.bridgeAddresses())
    }
}
