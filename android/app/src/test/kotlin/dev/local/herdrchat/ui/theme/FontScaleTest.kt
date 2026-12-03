package dev.local.herdrchat.ui.theme

import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.roundToInt

class FontScaleTest {

    @Test
    fun `fromRaw 往返四档 未知或空值回退标准`() {
        for (entry in FontScale.entries) {
            assertEquals(entry, FontScale.fromRaw(entry.name))
        }
        assertEquals(FontScale.Standard, FontScale.fromRaw(null))
        assertEquals(FontScale.Standard, FontScale.fromRaw(""))
        assertEquals(FontScale.Standard, FontScale.fromRaw("Giant"))
    }

    @Test
    fun `四档倍率严格递增且标准为 1`() {
        assertEquals(1.0f, FontScale.Standard.scale, 0f)
        val scales = FontScale.entries.map { it.scale }
        for (i in 0 until scales.lastIndex) {
            assertTrue("档位倍率应严格递增: $scales", scales[i] < scales[i + 1])
        }
    }

    @Test
    fun `applyTo 标准档原样返回 其它档 fontScale 叠乘且不改 dp 密度`() {
        val base = Density(density = 2.75f, fontScale = 1.2f)
        assertSame(base, FontScale.Standard.applyTo(base))

        for (entry in FontScale.entries) {
            if (entry == FontScale.Standard) continue
            val scaled = entry.applyTo(base)
            assertEquals(base.density, scaled.density, 0f)
            assertEquals(base.fontScale * entry.scale, scaled.fontScale, 1e-5f)
        }
    }

    @Test
    fun `系统字号走非线性换算表时 各档是在原换算结果上乘倍率 仍严格递增`() {
        // Android 14+ 系统字体放大后 sp→dp 不是线性的：字号越大放大得越少（照 1.5× 的表取点做线性内插）。
        // 档位必须叠在这张表的结果上——换成按 fontScale 线性重算，「小」会比「标准」还大
        val base = NonLinearDensity(fontScale = 1.5f)
        for (sp in listOf(11f, 14.5f, 16f, 21f, 23f)) {
            val origin = with(base) { sp.sp.toDp() }.value
        }

        for (sp in listOf(11f, 14.5f, 16f, 21f, 23f)) {
            val origin = with(base) { sp.sp.toDp() }.value
            val dps = FontScale.entries.map { tier -> with(tier.applyTo(base)) { sp.sp.toDp() }.value }
            for (i in 0 until dps.lastIndex) {
                assertTrue("${sp}sp 各档应严格递增: $dps", dps[i] < dps[i + 1])
            }
            for (tier in FontScale.entries) {
                assertEquals(origin * tier.scale, with(tier.applyTo(base)) { sp.sp.toDp() }.value, 1e-4f)
                // dp → sp 是它的逆运算
                assertEquals(sp, with(tier.applyTo(base)) { (origin * tier.scale).dp.toSp() }.value, 1e-3f)
            }
        }
        // dp 换算不动
        for (tier in FontScale.entries) {
            assertEquals(with(base) { 10.dp.toPx() }, with(tier.applyTo(base)) { 10.dp.toPx() }, 0f)
        }
    }

    /** 照 Android 非线性字体缩放表：分段线性，(sp, dp) 取点。 */
    private class NonLinearDensity(override val fontScale: Float) : Density {
        override val density = 2.75f
        private val table = listOf(8f to 12f, 10f to 15f, 12f to 18f, 14f to 20.2f, 16f to 22f, 18f to 23.5f, 20f to 24.9f, 24f to 28.8f, 30f to 33.6f, 100f to 100f)

        override fun TextUnit.toDp(): Dp = interp(table, value).dp
        override fun TextUnit.toPx(): Float = interp(table, value) * density
        override fun TextUnit.roundToPx(): Int = toPx().roundToInt()
        override fun Dp.toSp(): TextUnit = interp(table.map { it.second to it.first }, value).sp

        private fun interp(points: List<Pair<Float, Float>>, x: Float): Float {
            for (i in 0 until points.lastIndex) {
                val (x0, y0) = points[i]
                val (x1, y1) = points[i + 1]
                if (x <= x1) return y0 + (x - x0) / (x1 - x0) * (y1 - y0)
            }
            return points.last().second
        }
    }
}
