package dev.local.herdrchat.net

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

/**
 * 几个地址里现在该连哪个（multi-network）：按优先级排，几秒内没连上就换下一个，转一圈都没连上接着转。
 * 时间由调用方传进来——测试不等真时间。
 */
class AddressRotationTest {

    private val addresses = listOf("100.119.43.15:7790", "192.168.56.114:7790", "172.28.96.235:7790")
    private val switch = AddressRotation.SWITCH_AFTER_MS

    @Test
    fun `从排第一的开始`() {
        assertEquals(addresses[0], AddressRotation(addresses).current)
    }

    @Test
    fun `第一个等够了还没连上 换第二个`() {
        val rotation = AddressRotation(addresses)
        rotation.markWaiting(nowMs = 1_000)
        assertEquals(addresses[1], rotation.nextIfTimedOut(nowMs = 1_000 + switch))
        assertEquals(addresses[1], rotation.current)
    }

    @Test
    fun `还没等够不换`() {
        val rotation = AddressRotation(addresses)
        rotation.markWaiting(nowMs = 1_000)
        assertNull(rotation.nextIfTimedOut(nowMs = 1_000 + switch - 1))
    }

    @Test
    fun `连上了就不换`() {
        val rotation = AddressRotation(addresses)
        rotation.markWaiting(nowMs = 1_000)
        rotation.onReady()
        assertNull(rotation.nextIfTimedOut(nowMs = 1_000 + switch * 100))
    }

    @Test
    fun `没在等的时候不换`() {
        val rotation = AddressRotation(addresses)
        assertNull(rotation.nextIfTimedOut(nowMs = Long.MAX_VALUE))
    }

    @Test
    fun `只有一个地址 永不换`() {
        val rotation = AddressRotation(listOf("172.28.96.235:7790"))
        rotation.markWaiting(nowMs = 0)
        assertNull(rotation.nextIfTimedOut(nowMs = Long.MAX_VALUE / 2))
        assertEquals("172.28.96.235:7790", rotation.current)
    }

    @Test
    fun `离换地址还有多久`() {
        val rotation = AddressRotation(addresses)
        assertNull(rotation.msUntilSwitch(nowMs = 0)) // 还没开始等
        rotation.markWaiting(nowMs = 1_000)
        assertEquals(switch - 400, rotation.msUntilSwitch(nowMs = 1_400))
        assertEquals(0L, rotation.msUntilSwitch(nowMs = 1_000 + switch * 3)) // 等够了就是 0
        val single = AddressRotation(listOf("a:1"))
        single.markWaiting(nowMs = 0)
        assertNull(single.msUntilSwitch(nowMs = Long.MAX_VALUE / 2)) // 只有一个地址永不换
    }

    @Test
    fun `换过去以后重新计时`() {
        val rotation = AddressRotation(addresses)
        rotation.markWaiting(nowMs = 0)
        rotation.nextIfTimedOut(nowMs = switch)
        // 第二个也还没等够：不换
        assertNull(rotation.nextIfTimedOut(nowMs = switch + switch - 1))
        assertEquals(addresses[2], rotation.nextIfTimedOut(nowMs = switch + switch))
    }

    @Test
    fun `转一圈都没连上 从头再转`() {
        val rotation = AddressRotation(addresses)
        rotation.markWaiting(nowMs = 0)
        var now = 0L
        repeat(addresses.size) {
            now += switch
            rotation.nextIfTimedOut(now)
        }
        assertEquals(addresses[0], rotation.current)
    }

    @Test
    fun `断了以后连上的那个还是当前 从它的下一个开始换`() {
        val rotation = AddressRotation(addresses)
        rotation.markWaiting(nowMs = 0)
        rotation.nextIfTimedOut(nowMs = switch) // → 第二个
        rotation.onReady() // 第二个连上了
        assertEquals(addresses[1], rotation.current)
        rotation.markWaiting(nowMs = 500_000) // 后来断了，重新开始等
        assertNull(rotation.nextIfTimedOut(nowMs = 500_000 + switch - 1))
        assertEquals(addresses[2], rotation.nextIfTimedOut(nowMs = 500_000 + switch))
    }

    @Test
    fun `重复与空白的地址只算一个`() {
        val rotation = AddressRotation(listOf(" a:1 ", "", "b:2", "a:1"))
        assertEquals("a:1", rotation.current)
        rotation.markWaiting(nowMs = 0)
        assertEquals("b:2", rotation.nextIfTimedOut(nowMs = switch))
        // 再换就回到 a:1：一共只有两个（名单里那个重复的 a:1 不算）
        assertEquals("a:1", rotation.nextIfTimedOut(nowMs = switch * 2))
        assertEquals("b:2", rotation.nextIfTimedOut(nowMs = switch * 3))
    }

    @Test
    fun `空列表不成立`() {
        assertThrows(IllegalArgumentException::class.java) { AddressRotation(emptyList()) }
        assertThrows(IllegalArgumentException::class.java) { AddressRotation(listOf(" ", "")) }
    }
}
