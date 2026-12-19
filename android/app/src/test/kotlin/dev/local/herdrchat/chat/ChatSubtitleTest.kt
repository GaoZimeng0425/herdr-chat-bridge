package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Test

/** 会话头副标题（parity-1-discover 03；分支 session-info 01）：项目目录 · 分支（agent 名与模型 2026-12-19 起在状态行里）。 */
class ChatSubtitleTest {

    @Test
    fun `项目目录取 cwd 最后一段 后接分支`() {
        assertEquals("octok-client · feature/login", chatSubtitle(cwd = "/Users/x/work/octok-client", branch = "feature/login"))
    }

    @Test
    fun `不在 git 仓库时没有分支 不留分隔点`() {
        assertEquals("octok-client", chatSubtitle(cwd = "/Users/x/work/octok-client", branch = ""))
    }

    @Test
    fun `目录为空时只剩分支 两样都没有为空串`() {
        assertEquals("main", chatSubtitle(cwd = "", branch = "main"))
        assertEquals("", chatSubtitle(cwd = "", branch = " "))
    }
}
