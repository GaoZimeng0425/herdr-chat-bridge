package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/**
 * 会话页空列表时中间那一句（agent-adapters 01 / 02）：哪种情况出、按谁出。这里只钉「出不出、是不是同一句」，
 * 不钉具体文字（样式 / 文案不配测试，用户 2026-12-04 规定）。
 */
class AdapterNoticeTest {

    @Test
    fun `没有适配器 或有适配器但这条会话没接上 都有一句占位`() {
        // 2026-12-04 真机反馈：opencode 正在干活，空列表却被说成「空会话」
        for (state in listOf(null, "not_reported", "unavailable")) {
            for (app in listOf("omp", "opencode")) {
                assertNotNull(adapterNotice(app = app, adapterState = state))
            }
        }
    }

    @Test
    fun `内容有人提供 没上报种类 或是 Claude Code 都不出这一句`() {
        assertNull(adapterNotice(app = "opencode", adapterState = "ok"))
        assertNull(adapterNotice(app = "omp", adapterState = "ok"))
        assertNull(adapterNotice(app = "", adapterState = null))
        assertNull(adapterNotice(app = null, adapterState = null))
        // Claude Code 的内容不靠适配器状态：旧 bridge 不带这个字段（= 缺省），不能把它说成没接入
        assertNull(adapterNotice(app = "claude-code", adapterState = null))
        assertNull(adapterNotice(app = "claude-code", adapterState = "not_reported"))
    }

    @Test
    fun `认不出但上报了种类的 agent 同样没有适配器 缺省时照样说还没接入`() {
        // 2026-12-04 真机反馈的教训：这种会话在电脑上多半正在聊，不能回落成「空会话」
        assertNotNull(adapterNotice(app = "codex", adapterState = null))
        // 认不出的种类没有适配器，不会有「没报到 / 不可用」
        assertNull(adapterNotice(app = "codex", adapterState = "not_reported"))
    }

    @Test
    fun `没接上时要说的事按 agent 种类和状态分 与还没接入不是同一句`() {
        val omp = adapterNotice(app = "omp", adapterState = "not_reported")
        val opencode = adapterNotice(app = "opencode", adapterState = "not_reported")
        assertNotEquals(omp, opencode)
        assertNotEquals(omp, adapterNotice(app = "omp", adapterState = null))
        // opencode 的「不可用」是它的本机服务用不了（agent-adapters 11）：要做的事与没报到（插件没报到了）不是同一件
        assertNotEquals(opencode, adapterNotice(app = "opencode", adapterState = "unavailable"))
        // omp 没有「不可用」这种状态：真报上来了也按没报到说
        assertEquals(omp, adapterNotice(app = "omp", adapterState = "unavailable"))
    }

    // —— mods-outdated：「版本旧」不走居中提示（adapterNotice 对它必须出 null），走 Toast 的一次性提示 ——

    @Test
    fun `版本旧不出居中提示`() {
        assertNull(adapterNotice(app = "claude-code", adapterState = "outdated"))
        assertNull(adapterNotice(app = "omp", adapterState = "outdated"))
    }

    @Test
    fun `版本旧的提示只有 Claude Code 的 outdated 会话出`() {
        assertNotNull(outdatedModsNotice(app = "claude-code", adapterState = "outdated"))
        for (state in listOf(null, "ok", "not_reported", "unavailable")) {
            assertNull(outdatedModsNotice(app = "claude-code", adapterState = state))
        }
        for (app in listOf("omp", "opencode", "codex", null, "")) {
            assertNull(outdatedModsNotice(app = app, adapterState = "outdated"))
        }
    }
}
