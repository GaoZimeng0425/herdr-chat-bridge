package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** command-palette 02 票：面板纯逻辑——/ 触发判定、过滤（前缀>子串）、模板补全。
 *  zcode /skill 形态与 chips 按源过滤已随 zcode 支持移除（2026-11-23）。 */
class CommandPaletteTest {

    private val cmds = listOf(
        PaletteCommand("code-review", "两轴评审"),
        PaletteCommand("grill-with-docs", "拷问打磨"),
        PaletteCommand("grill-me", "stateless 拷问"),
        PaletteCommand("regression-test", "修 bug 先写回归"),
        PaletteCommand("tdd", "红绿切片"),
        PaletteCommand("to-spec", "出规格"),
    )

    // —— 触发判定 ——

    @Test
    fun queryTriggeredOnSlashToken() {
        assertEquals("", paletteQuery("/")) // 全量面板
        assertEquals("gr", paletteQuery("/gr")) // 过滤中
        assertNull(paletteQuery("看下这个")) // 普通文本
        assertNull(paletteQuery(""))
    }

    @Test
    fun queryHiddenOnceArgsStarted() {
        // 参数段（命令名已定）：面板退场，参数补完手动发
        assertNull(paletteQuery("/grill-with-docs 改一下"))
    }

    // —— 过滤 ——

    @Test
    fun filterEmptyQueryTakesAll() {
        assertEquals(cmds, filterCommands(cmds, ""))
    }

    @Test
    fun filterPrefixBeforeSubstringCaseInsensitive() {
        val hit = filterCommands(cmds, "GR")
        // 前缀命中（grill-*）排在子串命中（re**gr**ession-test）前；组内 name 序
        assertEquals(listOf("grill-with-docs", "grill-me", "regression-test"), hit.map { it.name })
    }

    @Test
    fun filterNoMatchIsEmptyAndLimitCaps() {
        assertTrue(filterCommands(cmds, "zzz").isEmpty())
        assertEquals(2, filterCommands(cmds, "", limit = 2).size)
    }

    // —— 点选补全（不提交） ——

    @Test
    fun applyTemplate() {
        assertEquals("/grill-with-docs ", applyCommand("/gr", "grill-with-docs"))
        // 已有参数段保留
        assertEquals("/grill-with-docs 改一下", applyCommand("/gr 改一下", "grill-with-docs"))
        // 空草稿或普通文本草稿（通过 + 按钮或快捷 chip 点选）不越界并保留原文字
        assertEquals("/code-review ", applyCommand("", "code-review"))
        assertEquals("/code-review 帮我看报错", applyCommand("帮我看报错", "code-review"))
    }

    // —— `+` 按钮切换与查询解析 ——

    @Test
    fun togglePaletteOpensWithSlashOnBlankAndKeepsDraftWhenNonBlank() {
        assertEquals(PaletteToggleResult(draft = "/", forcedOpen = false), togglePalette("", forcedOpen = false))
        assertEquals(PaletteToggleResult(draft = "/", forcedOpen = false), togglePalette("   ", forcedOpen = false))
        assertEquals(PaletteToggleResult(draft = "帮我看报错", forcedOpen = true), togglePalette("帮我看报错", forcedOpen = false))
    }

    @Test
    fun togglePaletteClosesCleanly() {
        assertEquals(PaletteToggleResult(draft = "", forcedOpen = false), togglePalette("/", forcedOpen = false))
        assertEquals(PaletteToggleResult(draft = "gr", forcedOpen = false), togglePalette("/gr", forcedOpen = false))
        assertEquals(PaletteToggleResult(draft = "帮我看报错", forcedOpen = false), togglePalette("帮我看报错", forcedOpen = true))
    }

    @Test
    fun resolvedPaletteQueryCombinesSlashAndForcedOpen() {
        assertEquals("gr", resolvedPaletteQuery("/gr", forcedOpen = false))
        assertEquals("", resolvedPaletteQuery("帮我看报错", forcedOpen = true))
        assertNull(resolvedPaletteQuery("帮我看报错", forcedOpen = false))
    }

    // —— chips ——

    @Test
    fun chipsKeepStoredOrder() {
        val favorites = listOf(
            FavoriteCommand("code-review"),
            FavoriteCommand("grill-me"),
        )
        assertEquals(listOf("code-review", "grill-me"), chipsFor(favorites))
    }

    @Test
    fun chipsEmptyWhenNoFavorite() {
        assertTrue(chipsFor(emptyList()).isEmpty())
    }
}
