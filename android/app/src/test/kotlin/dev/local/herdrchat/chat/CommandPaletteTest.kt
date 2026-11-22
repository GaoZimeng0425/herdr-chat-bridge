package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** command-palette 02 票：面板纯逻辑——/ 触发判定（含 zcode /skill 形态）、
 *  过滤（前缀>子串）、按源模板改写（spike 08：ZCode 裸 /name 被白名单拦）、
 *  chips 按会话 source 过滤。 */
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
        assertEquals("", paletteQuery("/", isZcode = false)) // 全量面板
        assertEquals("gr", paletteQuery("/gr", isZcode = false)) // 过滤中
        assertNull(paletteQuery("看下这个", isZcode = false)) // 普通文本
        assertNull(paletteQuery("", isZcode = false))
    }

    @Test
    fun queryHiddenOnceArgsStarted() {
        // 参数段（命令名已定）：面板退场，参数补完手动发
        assertNull(paletteQuery("/grill-with-docs 改一下", isZcode = false))
        assertNull(paletteQuery("/skill grill-with-docs 改一下", isZcode = true))
    }

    @Test
    fun queryUnderstandsZcodeSkillForm() {
        // zcode 已改写形态继续过滤：/skill <token>（无参数段）
        assertEquals("gr", paletteQuery("/skill gr", isZcode = true))
        assertEquals("", paletteQuery("/skill ", isZcode = true))
        // claude 侧 /skill 不是特殊形态——按普通命令 token 处理
        assertEquals("skill", paletteQuery("/skill", isZcode = false))
        assertNull(paletteQuery("/skill gr", isZcode = false))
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
    fun applyClaudeTemplate() {
        assertEquals("/grill-with-docs ", applyCommand("/gr", "grill-with-docs", isZcode = false))
        // 已有参数段保留
        assertEquals("/grill-with-docs 改一下", applyCommand("/gr 改一下", "grill-with-docs", isZcode = false))
    }

    @Test
    fun applyZcodeTemplateRewritesToSkillForm() {
        // 裸写起点 → 改写 /skill 形（spike 08：command center 只认 /skill）
        assertEquals("/skill grill-with-docs ", applyCommand("/gr", "grill-with-docs", isZcode = true))
        // 从 /skill 形态续选：旧 token 换新名，参数段保留
        assertEquals(
            "/skill grill-with-docs 改一下",
            applyCommand("/skill gr 改一下", "grill-with-docs", isZcode = true),
        )
    }

    // —— chips ——

    @Test
    fun chipsFilterBySessionSourceKeepingStoredOrder() {
        val favorites = listOf(
            FavoriteCommand("code-review", "claude"),
            FavoriteCommand("archify", "zcode"),
            FavoriteCommand("grill-me", "claude"),
        )
        assertEquals(listOf("code-review", "grill-me"), chipsFor(favorites, "claude"))
        assertEquals(listOf("archify"), chipsFor(favorites, "zcode"))
    }

    @Test
    fun chipsEmptyWhenNoFavoriteForSource() {
        assertTrue(chipsFor(listOf(FavoriteCommand("archify", "zcode")), "claude").isEmpty())
    }

    @Test
    fun paletteVisibleGateZcodeBusy() {
        // zcode 进行中不弹（票面：「/ 开头且非 zcode 围观态」）——门控由调用方组合，
        // 这里钉组合函数的真值表
        assertFalse(paletteVisible("/gr", isZcode = true, zcodeBusy = true))
        assertTrue(paletteVisible("/gr", isZcode = true, zcodeBusy = false))
        assertFalse(paletteVisible("普通", isZcode = false, zcodeBusy = false))
    }
}
