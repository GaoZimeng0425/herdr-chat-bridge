package dev.local.herdrchat.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** prefs 里历史/新两种地址形态的解析（老装机 ws:// 迁移零改动）。 */
class BridgeStateTest {

    @Test
    fun `旧 WS 地址剥协议与路径`() {
        assertEquals("100.119.43.15" to 7790, parseTarget("ws://100.119.43.15:7790/v1"))
        assertEquals("100.119.43.15" to 7790, parseTarget("ws://100.119.43.15:7790"))
        assertEquals("100.119.43.15" to 7790, parseTarget("http://100.119.43.15:7790/v1"))
    }

    @Test
    fun `新裸地址原样`() {
        assertEquals("herdr.local" to 7001, parseTarget("herdr.local:7001"))
        assertEquals("100.119.43.15" to 7790, parseTarget(" 100.119.43.15:7790 "))
    }

    @Test
    fun `坏形态给 null`() {
        assertNull(parseTarget("100.119.43.15")) // 无端口
        assertNull(parseTarget("host:"))
        assertNull(parseTarget("host:notaport"))
        assertNull(parseTarget("host:99999"))
        assertNull(parseTarget(""))
    }

    // multi-network：prefs 里存这台 Mac 全部能连的地址（配对码按优先级给的），一行一个

    @Test
    fun `地址列表一行一个存 取出来顺序不变`() {
        val addresses = listOf("100.119.43.15:7790", "192.168.56.114:7790")
        assertEquals(addresses, decodeAddresses(encodeAddresses(addresses)))
        assertEquals("", encodeAddresses(emptyList()))
        assertEquals(emptyList<String>(), decodeAddresses(""))
        assertEquals(listOf("a:1"), decodeAddresses(" a:1 \n\n")) // 空行与首尾空白不算
    }

    @Test
    fun `挨个试的顺序 上次连上的排第一 其余按配对码的优先级`() {
        val priority = listOf("100.119.43.15:7790", "192.168.56.114:7790", "172.28.96.235:7790")
        assertEquals(priority, candidateOrder(priority, lastReady = priority[0]))
        assertEquals(
            listOf("172.28.96.235:7790", "100.119.43.15:7790", "192.168.56.114:7790"),
            candidateOrder(priority, lastReady = priority[2]),
        )
        assertEquals(
            listOf("192.168.56.114:7790", "100.119.43.15:7790", "172.28.96.235:7790"),
            candidateOrder(priority, lastReady = priority[1]),
        )
        // 名单里有重复 / 空白的只算一个
        assertEquals(
            listOf("b:2", "a:1"),
            candidateOrder(listOf(" a:1 ", "", "b:2", "a:1"), lastReady = "b:2"),
        )
    }

    @Test
    fun `上次连上的不在优先级名单里或为空 就按优先级`() {
        val priority = listOf("192.168.56.114:7790", "172.28.96.235:7790")
        assertEquals(priority, candidateOrder(priority, lastReady = "10.0.0.9:7790"))
        assertEquals(priority, candidateOrder(priority, lastReady = ""))
        assertEquals(priority, candidateOrder(priority, lastReady = null))
    }

    @Test
    fun `空名单 空结果`() {
        assertEquals(emptyList<String>(), candidateOrder(emptyList(), lastReady = "a:1"))
        assertEquals(emptyList<String>(), candidateOrder(listOf(" "), lastReady = null))
    }
}
