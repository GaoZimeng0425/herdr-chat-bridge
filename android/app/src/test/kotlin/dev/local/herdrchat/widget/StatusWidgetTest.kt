package dev.local.herdrchat.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.View
import android.widget.TextView
import androidx.datastore.preferences.core.edit
import androidx.test.core.app.ApplicationProvider
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import dev.local.herdrchat.R
import dev.local.herdrchat.awaitUntil
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowAppWidgetManager
import java.util.Calendar

/**
 * 桌面状态小部件（Robolectric 真实 inflate RemoteViews + 真实 WorkManager）：
 * 某尺寸 + 某快照 → 桌面上实际显示什么；推送与周期任务随「桌面上摆着哪些尺寸」怎么走。
 *
 * 行预算靠真实量高，字体度量必须是真的：NATIVE 图形模式（默认模式下 Robolectric 每行恒定 41px）+ 手机密度 xxhdpi。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h915dp-xxhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class StatusWidgetTest {

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val shadow: ShadowAppWidgetManager
        get() = shadowOf(AppWidgetManager.getInstance(context))

    @Before
    fun setUp() {
        // Robolectric 建小部件会走真实生命周期（onEnabled → Worker.enqueue），WorkManager 得先在
        WorkManagerTestInitHelper.initializeTestWorkManager(context)
        // 下面两样都是进程级的，测试间要清：DataStore 单例里残留的快照、「哪个高度重排过」的记忆
        runBlocking { context.widgetStore.edit { it.clear() } }
        StatusWidgetReceiver.forgetGridsSeen()
    }

    private fun row(t: String, state: String) =
        WidgetRow(terminal = t, title = "$t 标题", where = "SPACE / 1", state = state)

    /** 五行数据，已是 Inbox 序：需要你 ×2 → 回复中 → 空闲 → 完成。 */
    private fun fiveRows() = WidgetState(
        online = true,
        rows = listOf(row("t1", "blocked"), row("t2", "error"), row("t3", "working"), row("t4", "idle"), row("t5", "done")),
    )

    /** 渲染并 inflate 成真实视图树（launcher 做的就是这一步）；heightDp = launcher 给这个实例的高度下限。 */
    private fun render(size: WidgetSize, state: WidgetState?, heightDp: Int? = null): View =
        WidgetRenderer.render(context, size, state, heightDp).apply(context, null)

    /** 摆一个小部件（走真实生命周期），并等 onUpdate 的异步首渲染落地——免得它和测试里的推送抢着写。 */
    private fun placeWidget(size: WidgetSize): Int {
        val id = shadow.createWidget(size.receiver, R.layout.widget_status)
        awaitUntil("onUpdate 首渲染") { shadow.getViewFor(id).findViewById<TextView>(R.id.empty_text)?.text == "未连接 · 打开 app 检查" }
        return id
    }

    private fun minHeightOption(dp: Int) = sizeOption(minHeightDp = dp)

    private fun sizeOption(minHeightDp: Int, maxHeightDp: Int = minHeightDp) = Bundle().apply {
        putInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, minHeightDp)
        putInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, maxHeightDp)
    }

    private fun shownRows(view: View): Int =
        listOf(R.id.row0, R.id.row1, R.id.row2, R.id.row3).count { view.findViewById<View>(it).visibility == View.VISIBLE }

    private fun View.text(id: Int): String = findViewById<TextView>(id).text.toString()

    private fun View.visibility(id: Int): Int = findViewById<View>(id).visibility

    // —— 渲染：launcher 没报尺寸 → 按尺寸的默认行预算，其余折叠进底部计数 ——

    @Test
    fun `2x1 默认只出最急一行 其余折叠进计数`() {
        val view = render(
            WidgetSize.Compact,
            WidgetState(
                online = true,
                rows = listOf(row("t1", "blocked"), row("t2", "working"), row("t3", "idle")),
            ),
        )
        assertEquals(View.GONE, view.visibility(R.id.row1))
        assertEquals("t1 标题", view.text(R.id.row0_title))
        assertEquals("未展示 · 回复中 1 · 其他 1", view.text(R.id.summary))
    }

    @Test
    fun `4x2 默认出四行 其余折叠进计数`() {
        val view = render(WidgetSize.Regular, fiveRows())
        assertEquals(
            listOf("t1 标题", "t2 标题", "t3 标题", "t4 标题"),
            listOf(R.id.row0_title, R.id.row1_title, R.id.row2_title, R.id.row3_title).map { view.text(it) },
        )
        assertEquals("未展示 · 其他 1", view.text(R.id.summary))
    }

    @Test
    fun `从未连过 行卡让位给提示文案`() {
        val view = render(WidgetSize.Compact, null)
        assertEquals(View.GONE, view.visibility(R.id.row0))
        assertEquals("未连接 · 打开 app 检查", view.text(R.id.empty_text))
        assertEquals(View.VISIBLE, view.visibility(R.id.empty_text))
        assertEquals("未连接", view.text(R.id.age))
        assertEquals(View.GONE, view.visibility(R.id.summary))
    }

    @Test
    fun `在线但没有 agent 显示全部安好`() {
        val view = render(WidgetSize.Compact, WidgetState(online = true))
        assertEquals(View.GONE, view.visibility(R.id.row0))
        assertEquals("全部安好", view.text(R.id.empty_text))
    }

    @Test
    fun `离线保数据 顶栏标离线与数据时刻`() {
        val view = render(
            WidgetSize.Compact,
            WidgetState(online = false, snapshotAt = todayAt(20, 58), rows = listOf(row("t1", "blocked"))),
        )
        assertEquals("离线 · 更新 20:58", view.text(R.id.age))
        assertEquals("t1 标题", view.text(R.id.row0_title))
    }

    @Test
    fun `顶栏报快照的绝对时刻 而不是会过期的相对年龄`() {
        // RemoteViews 不会自己重绘：相对年龄「刚刚」会一直挂着，数据其实已经放了几分钟
        // （2026-12-03 用户反馈「widget 一直显示老数据」）。绝对时刻是静态文字，不会说谎。
        val view = render(
            WidgetSize.Compact,
            WidgetState(online = true, snapshotAt = todayAt(20, 58), rows = listOf(row("t1", "working"))),
        )
        assertEquals("更新 20:58", view.text(R.id.age))
    }

    /** 今天某时刻的毫秒值：渲染按设备时区取时分，测试也按设备时区造时间。 */
    private fun todayAt(hour: Int, minute: Int): Long = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, hour)
        set(Calendar.MINUTE, minute)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    // —— 行预算跟格子高度走（行数优先）：装得下几行出几行；装不下就减行，同一行数下计数行
    //    留得住就留（多一行胜过计数）；连一行都放不下也只出一行。不截断 ——
    // （Robolectric NATIVE 字体下的自然高度：顶栏+内距 29dp、每行 65dp、计数行 22dp——
    //   一行 94 / 一行+计数 116 / 两行 159 / 两行+计数 181 / 三行 224 / 四行+计数 310）

    @Test
    fun `格子够高时 2x1 也多出行`() {
        val view = render(WidgetSize.Compact, fiveRows(), heightDp = 400)
        assertEquals(View.VISIBLE, view.visibility(R.id.row3))
        assertEquals("t4 标题", view.text(R.id.row3_title))
        assertEquals("未展示 · 其他 1", view.text(R.id.summary))
    }

    @Test
    fun `装不下时降行数 计数行报出没展示的`() {
        val view = render(WidgetSize.Regular, fiveRows(), heightDp = 200) // 三行 224dp 装不下；两行+计数 181dp
        assertEquals(View.GONE, view.visibility(R.id.row2))
        assertEquals("t2 标题", view.text(R.id.row1_title))
        assertEquals("未展示 · 回复中 1 · 其他 2", view.text(R.id.summary))
    }

    @Test
    fun `多一行胜过计数行`() {
        val view = render(WidgetSize.Regular, fiveRows(), heightDp = 230) // 三行不带计数 224dp（两行+计数 181dp 也装得下）
        assertEquals(View.VISIBLE, view.visibility(R.id.row2))
        assertEquals(View.GONE, view.visibility(R.id.row3))
        assertEquals(View.GONE, view.visibility(R.id.summary))
    }

    @Test
    fun `一行加计数都放不下 就只出一行不带计数`() {
        val view = render(WidgetSize.Compact, fiveRows(), heightDp = 100) // 一行+计数 116dp 装不下；一行不带计数 94dp
        assertEquals(View.VISIBLE, view.visibility(R.id.row0))
        assertEquals(View.GONE, view.visibility(R.id.row1))
        assertEquals(View.GONE, view.visibility(R.id.summary))
    }

    @Test
    fun `格子连一行都放不下 也只出一行 不把槽铺满`() {
        val view = render(WidgetSize.Compact, fiveRows(), heightDp = 80) // 一行不带计数也要 94dp
        assertEquals(View.VISIBLE, view.visibility(R.id.row0))
        assertEquals("t1 标题", view.text(R.id.row0_title))
        assertEquals(View.GONE, view.visibility(R.id.row1))
        assertEquals(View.GONE, view.visibility(R.id.summary))
    }

    @Test
    fun `横竖屏各按各的格子高度定行预算`() {
        // launcher 报的是高度范围：下限 = 横屏格子，上限 = 竖屏格子。两行 159dp / 三行 224dp
        val views = WidgetRenderer.render(context, WidgetSize.Regular, fiveRows(), minHeightDp = 170, maxHeightDp = 240)

        val portrait = views.apply(context, null) // 本类默认竖屏：launcher 也是按当前方向挑那一份来 apply
        assertEquals(3, shownRows(portrait))
        assertEquals(View.GONE, portrait.visibility(R.id.row3))
        RuntimeEnvironment.setQualifiers("w915dp-h411dp-land-xxhdpi")
        val landscape = views.apply(context, null)
        assertEquals(2, shownRows(landscape))
        assertEquals(View.GONE, landscape.visibility(R.id.summary))
    }

    @Test
    fun `launcher 只报上限时 按上限裁定`() {
        // 有的宿主只给上限：已知的高度不能丢，丢了这个实例就一直停在默认预算
        val view = WidgetRenderer.render(context, WidgetSize.Compact, fiveRows(), minHeightDp = null, maxHeightDp = 240)
            .apply(context, null)
        assertEquals(3, shownRows(view))
    }

    // —— 用色：承载正文的文字用 secondary（对齐 app 的 DotLabel / EmptyState）——
    // tertiary 在黑底上对比度只有约 3:1，06 票真机反馈「黑底 + 黑字什么都看不清」

    @Test
    fun `状态文案 空态文案 计数行用 secondary 色`() {
        val secondary = 0xFF9B9BA3.toInt()
        val filled = render(WidgetSize.Regular, fiveRows())
        assertEquals(secondary, filled.findViewById<TextView>(R.id.age).currentTextColor)
        assertEquals(secondary, filled.findViewById<TextView>(R.id.summary).currentTextColor)
        val empty = render(WidgetSize.Compact, state = null)
        assertEquals(secondary, empty.findViewById<TextView>(R.id.empty_text).currentTextColor)
    }

    @Test
    fun `容器底在白壁纸上也承得住正文色`() {
        // 容器是半透明的：落在它上面的字（顶栏 / 空态 / 计数行）实际坐在「容器叠壁纸」上，壁纸越浅越糊
        // （2026-12-03 用户反馈「透明背景看不清文字」：黑 45% 时白壁纸上 secondary 对比度只有约 1.2:1）。
        // 按最坏的纯白壁纸合成，对 secondary 正文色至少 4.5:1（WCAG AA 正文线）。
        val view = render(WidgetSize.Compact, null)
        val container = (view.background as GradientDrawable).color?.defaultColor ?: 0
        val onWhite = compositeOverWhite(container)
        val ratio = contrastRatio(onWhite, view.findViewById<TextView>(R.id.empty_text).currentTextColor)
        assertTrue("容器 #${Integer.toHexString(container)} 叠白底后对比度 $ratio", ratio >= 4.5)
    }

    /** 半透明色叠在纯白上之后的实际底色（launcher 把 widget 画在壁纸上就是这一步）。 */
    private fun compositeOverWhite(argb: Int): Int {
        val alpha = (argb ushr 24) and 0xFF
        fun channel(shift: Int) = (((argb ushr shift) and 0xFF) * alpha + 255 * (255 - alpha)) / 255
        return (0xFF shl 24) or (channel(16) shl 16) or (channel(8) shl 8) or channel(0)
    }

    /** WCAG 对比度。 */
    private fun contrastRatio(a: Int, b: Int): Double {
        val la = luminance(a)
        val lb = luminance(b)
        return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
    }

    private fun luminance(argb: Int): Double {
        fun linear(v: Int): Double {
            val c = v / 255.0
            return if (c <= 0.03928) c / 12.92 else Math.pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear((argb shr 16) and 0xFF) +
            0.7152 * linear((argb shr 8) and 0xFF) +
            0.0722 * linear(argb and 0xFF)
    }

    // —— 推送：桌面上摆了哪种就更新哪种，行预算按各实例的格子高度 ——

    @Test
    fun `推送对桌面上每种尺寸各更新一份`() {
        val regular = placeWidget(WidgetSize.Regular)
        val compact = placeWidget(WidgetSize.Compact)

        WidgetRenderer.push(
            context,
            WidgetState(online = true, rows = listOf(row("t1", "blocked"), row("t2", "working"))),
        )

        assertEquals("t1 标题", shadow.getViewFor(regular).text(R.id.row0_title))
        assertEquals("", shadow.getViewFor(regular).text(R.id.summary))
        assertEquals("t1 标题", shadow.getViewFor(compact).text(R.id.row0_title))
        assertEquals("未展示 · 回复中 1", shadow.getViewFor(compact).text(R.id.summary))
    }

    @Test
    fun `推送按各实例的格子高度定行预算`() {
        val compact = placeWidget(WidgetSize.Compact) // launcher 还没报尺寸：按默认一行
        // Robolectric 的 updateAppWidgetOptions 同真机：先存尺寸、再派发回调（回调里的重排是异步的）
        runBlocking { context.writeWidgetState(WidgetState(online = true)) } // 给异步重排一个可辨认的落点
        AppWidgetManager.getInstance(context).updateAppWidgetOptions(compact, minHeightOption(400))
        awaitUntil("尺寸回调的重排") { shadow.getViewFor(compact).text(R.id.empty_text) == "全部安好" }

        WidgetRenderer.push(context, fiveRows())

        assertEquals(View.VISIBLE, shadow.getViewFor(compact).visibility(R.id.row3))
        assertEquals("t4 标题", shadow.getViewFor(compact).text(R.id.row3_title))
    }

    @Test
    fun `launcher 报了新尺寸就按新高度重排`() {
        val compact = placeWidget(WidgetSize.Compact)
        runBlocking { context.writeWidgetState(fiveRows()) }
        WidgetRenderer.push(context, fiveRows())
        assertEquals(View.GONE, shadow.getViewFor(compact).visibility(R.id.row3)) // 尺寸未知：一行

        AppWidgetManager.getInstance(context).updateAppWidgetOptions(compact, minHeightOption(400))

        awaitUntil("按新高度重排") { shadow.getViewFor(compact).visibility(R.id.row3) == View.VISIBLE }
        assertEquals("t4 标题", shadow.getViewFor(compact).text(R.id.row3_title))
    }

    @Test
    fun `launcher 报的高度范围变了就重排 上限也算`() {
        val compact = placeWidget(WidgetSize.Compact)
        runBlocking { context.writeWidgetState(fiveRows()) }
        val manager = AppWidgetManager.getInstance(context)
        manager.updateAppWidgetOptions(compact, sizeOption(minHeightDp = 100, maxHeightDp = 100))
        awaitUntil("矮格重排") { shownRows(shadow.getViewFor(compact)) == 1 }

        manager.updateAppWidgetOptions(compact, sizeOption(minHeightDp = 100, maxHeightDp = 240)) // 竖屏格子变高

        awaitUntil("按新上限重排") { shownRows(shadow.getViewFor(compact)) == 3 } // Robolectric 默认竖屏，取用的是竖屏那份
    }

    @Test
    fun `launcher 原样重复报同一个尺寸 不重复重排`() {
        val compact = placeWidget(WidgetSize.Compact)
        runBlocking { context.writeWidgetState(fiveRows()) }
        val manager = AppWidgetManager.getInstance(context)
        manager.updateAppWidgetOptions(compact, minHeightOption(500))
        awaitUntil("按新高度重排") { shadow.getViewFor(compact).visibility(R.id.row3) == View.VISIBLE }

        runBlocking { context.writeWidgetState(WidgetState(online = true)) } // 快照变了但不推送：只有再重排才会反映到桌面
        manager.updateAppWidgetOptions(compact, minHeightOption(500)) // 应用新视图后原样再报
        Thread.sleep(1000)

        assertEquals(View.VISIBLE, shadow.getViewFor(compact).visibility(R.id.row3)) // 没重排：行卡还在
    }

    // —— 周期刷新：两种尺寸共用一个，全删光才撤 ——

    private fun periodicRefreshStates(): List<WorkInfo.State> =
        WorkManager.getInstance(context).getWorkInfosForUniqueWork(RefreshWorker.PERIODIC).get().map { it.state }

    @Test
    fun `只删一种尺寸 周期刷新不撤`() {
        RefreshWorker.enqueuePeriodic(context)
        placeWidget(WidgetSize.Regular) // 4×2 还在桌面
        // 真机 onDisabled 触发时该 provider 的实例已经清空；Robolectric 没有删部件的入口，2×1 从没摆过就是这个状态
        val compactProvider = ComponentName(context, CompactStatusWidgetReceiver::class.java)
        assertTrue(AppWidgetManager.getInstance(context).getAppWidgetIds(compactProvider).isEmpty())
        CompactStatusWidgetReceiver().onDisabled(context) // 2×1 删光
        assertEquals(listOf(WorkInfo.State.ENQUEUED), periodicRefreshStates())
    }

    @Test
    fun `尺寸全删光 才撤周期刷新`() {
        RefreshWorker.enqueuePeriodic(context)
        CompactStatusWidgetReceiver().onDisabled(context) // 桌面一种都不剩
        assertEquals(listOf(WorkInfo.State.CANCELLED), periodicRefreshStates())
    }

    // —— 注册：桌面认得出 2×1 是一种小部件 ——

    @Test
    fun `2x1 以独立 provider 注册 桌面认得出是小部件`() {
        val provider = ComponentName(context, CompactStatusWidgetReceiver::class.java)
        // 桌面选择器靠 APPWIDGET_UPDATE intent-filter 认出小部件（Robolectric 把 manifest receiver
        // 放在 ResolveInfo.activityInfo，真机是 serviceInfo）。meta-data → 2×1 描述文件这里不解析，
        // 真机 `dumpsys appwidget` 核对。
        val pickable = context.packageManager
            .queryBroadcastReceivers(Intent(AppWidgetManager.ACTION_APPWIDGET_UPDATE), PackageManager.ResolveInfoFlags.of(0))
            .mapNotNull { it.activityInfo ?: it.serviceInfo }
        assertTrue(pickable.any { ComponentName(it.packageName, it.name) == provider })
    }
}
