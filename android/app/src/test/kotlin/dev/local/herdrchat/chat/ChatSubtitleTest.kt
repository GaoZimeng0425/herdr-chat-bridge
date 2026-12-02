package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Test

/** 会话头副标题（parity-1-discover 03）：项目目录 · 模型。 */
class ChatSubtitleTest {

    @Test
    fun `项目目录取 cwd 最后一段 后接模型短名`() {
        assertEquals("octok-client · opus-5-5", chatSubtitle(cwd = "/Users/x/work/octok-client", model = "opus-5-5"))
    }

    @Test
    fun `模型为空时只显示项目目录 不留分隔点`() {
        assertEquals("octok-client", chatSubtitle(cwd = "/Users/x/work/octok-client/", model = ""))
    }

    @Test
    fun `目录也空时只剩模型 两样都没有为空串`() {
        assertEquals("opus-5-5", chatSubtitle(cwd = "", model = "opus-5-5"))
        assertEquals("", chatSubtitle(cwd = "", model = " "))
    }
}
