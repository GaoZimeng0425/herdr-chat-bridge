package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Test

/** 会话头副标题（parity-1-discover 03；分支 session-info 01）：项目目录 · 分支 · 模型。 */
class ChatSubtitleTest {

    @Test
    fun `项目目录取 cwd 最后一段 后接分支与模型短名`() {
        assertEquals(
            "octok-client · feature/login · opus-5-5",
            chatSubtitle(cwd = "/Users/x/work/octok-client", branch = "feature/login", model = "opus-5-5"),
        )
    }

    @Test
    fun `不在 git 仓库时没有分支 不留分隔点`() {
        assertEquals("octok-client · opus-5-5", chatSubtitle(cwd = "/Users/x/work/octok-client", branch = "", model = "opus-5-5"))
    }

    @Test
    fun `模型为空时只显示项目目录与分支 不留分隔点`() {
        assertEquals("octok-client · main", chatSubtitle(cwd = "/Users/x/work/octok-client/", branch = "main", model = ""))
        assertEquals("octok-client", chatSubtitle(cwd = "/Users/x/work/octok-client/", branch = " ", model = ""))
    }

    @Test
    fun `目录也空时只剩其余项 三样都没有为空串`() {
        assertEquals("main · opus-5-5", chatSubtitle(cwd = "", branch = "main", model = "opus-5-5"))
        assertEquals("opus-5-5", chatSubtitle(cwd = "", branch = "", model = "opus-5-5"))
        assertEquals("", chatSubtitle(cwd = "", branch = "", model = " "))
    }

    @Test
    fun `认得出的 agent 显示名打头 认不出的种类不出这一项`() {
        assertEquals("omp · octok-client · main", chatSubtitle(cwd = "/x/octok-client", branch = "main", model = "", app = "omp"))
        assertEquals(
            "Claude Code · octok-client · feature/login · opus-5-5",
            chatSubtitle(cwd = "/x/octok-client", branch = "feature/login", model = "opus-5-5", app = "claude-code"),
        )
        assertEquals("octok-client · main", chatSubtitle(cwd = "/x/octok-client", branch = "main", model = "", app = "codex"))
    }
}
