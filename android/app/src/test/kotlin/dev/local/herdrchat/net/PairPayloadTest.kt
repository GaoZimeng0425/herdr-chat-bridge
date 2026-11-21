package dev.local.herdrchat.net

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
}
