package dev.local.herdrchat.net

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 配对码 golden 串：三端（mac 编码 / Android+iOS 解码）测试各持同一份字面量，
 * 改格式 = 三端测试同一个 commit 里一起红。
 */
class PairPayloadTest {

    private val golden =
        """{"host":"100.119.43.15","name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}"""

    @Test
    fun parsesGoldenJson() {
        val outcome = parsePairPayload(golden)
        assertTrue("应解析成功，实际 $outcome", outcome is PairParseOutcome.Ok)
        val payload = (outcome as PairParseOutcome.Ok).payload
        assertEquals("100.119.43.15", payload.host)
        assertEquals(7790, payload.port)
        assertEquals(
            "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
            payload.token,
        )
        assertEquals("测试的 Mac", payload.name)
    }

    @Test
    fun rejectsNewerVersion() {
        val newer = golden.replace("\"v\":1}", "\"v\":2}")
        assertEquals(PairParseOutcome.NewerVersion, parsePairPayload(newer))
    }

    @Test
    fun rejectsGarbage() {
        assertEquals(PairParseOutcome.NotPairCode, parsePairPayload("hello"))
        assertEquals(PairParseOutcome.NotPairCode, parsePairPayload(""))
        // 是 JSON 但缺字段：不是配对码
        assertEquals(PairParseOutcome.NotPairCode, parsePairPayload("""{"v":1,"host":"100.119.43.15"}"""))
    }

    // / multi-network：带全部地址的配对码（与 mac 编码侧的测试同一份字面量）。
    // / `hosts` 按优先级排，第一个就是 `host:port`。
    private val goldenWithHosts =
        """{"host":"192.168.56.114","hosts":["192.168.56.114:7790","172.28.96.235:7790"],"name":"测试的 Mac","port":7790,"token":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef","v":1}"""

    @Test
    fun `带全部地址的码 按优先级解出来`() {
        val outcome = parsePairPayload(goldenWithHosts)
        assertTrue("应解析成功，实际 $outcome", outcome is PairParseOutcome.Ok)
        val payload = (outcome as PairParseOutcome.Ok).payload
        assertEquals("192.168.56.114", payload.host)
        assertEquals(7790, payload.port)
        assertEquals(listOf("192.168.56.114:7790", "172.28.96.235:7790"), payload.hosts)
        assertEquals(payload.hosts, payload.addresses)
    }

    @Test
    fun `老码没有 hosts 就只有 host 和 port 拼的那一个地址`() {
        val payload = (parsePairPayload(golden) as PairParseOutcome.Ok).payload
        assertEquals(null, payload.hosts)
        assertEquals(listOf("100.119.43.15:7790"), payload.addresses)
    }

    @Test
    fun `hosts 是空列表时退回 host`() {
        val empty = goldenWithHosts.replace(
            "\"hosts\":[\"192.168.56.114:7790\",\"172.28.96.235:7790\"]",
            "\"hosts\":[]",
        )
        val payload = (parsePairPayload(empty) as PairParseOutcome.Ok).payload
        assertEquals(listOf("192.168.56.114:7790"), payload.addresses)
    }

    /** 还没升级的 app（只认得 v1 老字段、忽略不认识的键）扫新码：host / port / token 一个不变，仍连得上排第一的地址 */
    @Test
    fun `老解码器读新码 老字段不变`() {
        val older = Json { ignoreUnknownKeys = true }.decodeFromString<OlderPayload>(goldenWithHosts)
        assertEquals("192.168.56.114", older.host)
        assertEquals(7790, older.port)
        assertEquals("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef", older.token)
    }
}

/** 还没升级的 app 认得的字段（它忽略不认识的键） */
@Serializable
private data class OlderPayload(val v: Int, val host: String, val port: Int, val token: String)
