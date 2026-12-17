package dev.local.herdrchat.net

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 地址名单（multi-network）：prefs 里存这台 Mac 全部能连的地址（配对码按优先级给的），一行一个；
 * 挨个试的时候把上次连上的挪到最前。
 */
class AddressListTest {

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
