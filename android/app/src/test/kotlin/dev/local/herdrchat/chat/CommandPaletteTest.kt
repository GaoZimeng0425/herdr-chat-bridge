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

    // —— `+` 开关与手打 `/` 互不干扰（用户 2026-12-02 定：`+` 不往草稿里写 `/`）——

    @Test
    fun plusButtonListsEverythingAndNeverUsesTheDraftAsQuery() {
        // 点过 `+`：面板开着、列全量——草稿是空的、普通文字、还是 `/` 开头，都不拿它当过滤词
        assertEquals("", paletteQueryFor("", openedByButton = true))
        assertEquals("", paletteQueryFor("帮我看报错", openedByButton = true))
        assertEquals("", paletteQueryFor("/gr", openedByButton = true))
        assertEquals("", paletteQueryFor("/grill 改一下", openedByButton = true))
    }

    @Test
    fun typedSlashFiltersAndNothingOpenedCloses() {
        assertNull(paletteQueryFor("帮我看报错", openedByButton = false))
        assertNull(paletteQueryFor("", openedByButton = false))
        assertEquals("", paletteQueryFor("/", openedByButton = false))
        assertEquals("gr", paletteQueryFor("/gr", openedByButton = false))
        // 手打的命令闭合（出现空格）→ 面板退场
        assertNull(paletteQueryFor("/grill 改一下", openedByButton = false))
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
