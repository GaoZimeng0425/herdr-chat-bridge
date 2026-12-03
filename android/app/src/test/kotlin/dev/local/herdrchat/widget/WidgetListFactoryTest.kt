package dev.local.herdrchat.widget

import android.content.Context
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.widget.ImageView
import android.widget.TextView
import androidx.datastore.preferences.core.edit
import androidx.test.core.app.ApplicationProvider
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.R
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 小部件行列表的数据源：桌面问它要「共几行、第 N 行长什么样」。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class WidgetListFactoryTest {

    private val context: Context = ApplicationProvider.getApplicationContext()

    @Before
    fun setUp() {
        runBlocking { context.widgetStore.edit { it.clear() } }
    }

    @Test
    fun `每次取数都读最新快照 不自己缓存`() {
        runBlocking {
            val factory = WidgetListFactory(context)
            factory.onDataSetChanged()
            assertEquals(0, factory.count) // 从没写过快照：空

            context.writeWidgetState(
                WidgetState(online = true, rows = listOf(WidgetRow("t1", "标题一", "SPACE / 1", "blocked"), WidgetRow("t2", "标题二", "M / 1", "working"))),
            )
            factory.onDataSetChanged()
            assertEquals(2, factory.count)

            context.writeWidgetState(WidgetState(online = true, rows = emptyList()))
            factory.onDataSetChanged()
            assertEquals(0, factory.count)
        }
    }

    @Test
    fun `离线快照里的行不算数`() {
        runBlocking {
            // 连不上小部件就该为空：旧版本存过「离线 + 旧行」的快照，列表也不能把它拿出来显示
            context.writeWidgetState(WidgetState(online = false, rows = listOf(WidgetRow("t1", "标题", "M / 1", "idle"))))
            val factory = WidgetListFactory(context).apply { onDataSetChanged() }
            assertEquals(0, factory.count)
        }
    }

    @Test
    fun `每行 = 色点 标题 位置 没标题用终端名`() {
        runBlocking {
            context.writeWidgetState(
                WidgetState(online = true, rows = listOf(WidgetRow("t1", "标题一", "SPACE / 1", "blocked"), WidgetRow("t2", "", "M / 1", "working"))),
            )
            val factory = WidgetListFactory(context).apply { onDataSetChanged() }

            val first = factory.getViewAt(0).apply(context, null)
            assertEquals("标题一", first.findViewById<TextView>(R.id.row_title).text.toString())
            assertEquals("SPACE / 1", first.findViewById<TextView>(R.id.row_where).text.toString())
            assertEquals(dotColor(R.drawable.dot_warn), dotColorOf(first))

            val second = factory.getViewAt(1).apply(context, null)
            assertEquals("t2", second.findViewById<TextView>(R.id.row_title).text.toString()) // 没标题用终端名
            assertEquals(dotColor(R.drawable.dot_tint), dotColorOf(second))
        }
    }

    @Test
    fun `点行带终端名 桌面把它合进点击模板`() {
        runBlocking {
            context.writeWidgetState(WidgetState(online = true, rows = listOf(WidgetRow("t9", "标题", "SPACE / 1", "idle"))))
            val factory = WidgetListFactory(context).apply { onDataSetChanged() }

            val item = factory.getViewAt(0)

            assertEquals("t9", RemoteViewsInternals.fillInIntentOn(item, R.id.row)?.getStringExtra(MainActivity.EXTRA_TERMINAL))
        }
    }

    /** 小部件的状态点是纯色 shape：比颜色就知道用的是哪个点。 */
    private fun dotColorOf(row: View): Int? =
        (row.findViewById<ImageView>(R.id.row_dot).drawable as GradientDrawable).color?.defaultColor

    private fun dotColor(res: Int): Int? = (context.getDrawable(res) as GradientDrawable).color?.defaultColor
}
