package dev.local.herdrchat.ui.theme

import androidx.compose.ui.unit.Density
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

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
    fun `scaledDensity 标准档原样返回 其它档与系统 fontScale 叠乘且不改 dp 密度`() {
        val base = Density(density = 2.75f, fontScale = 1.2f)
        assertSame(base, FontScale.Standard.applyTo(base))

        for (entry in FontScale.entries) {
            if (entry == FontScale.Standard) continue
            val scaled = entry.applyTo(base)
            assertEquals(base.density, scaled.density, 0f)
            assertEquals(base.fontScale * entry.scale, scaled.fontScale, 1e-5f)
        }
    }
}
