package dev.local.herdrchat.widget

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.GradientDrawable
import android.view.View
import android.widget.TextView
import androidx.datastore.preferences.core.edit
import androidx.test.core.app.ApplicationProvider
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.WorkManagerTestInitHelper
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.R
import dev.local.herdrchat.awaitUntil
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowAppWidgetManager
import java.util.Calendar

/**
 * 桌面状态小部件（Robolectric 真实 inflate RemoteViews + 真实 WorkManager）：
 * 某快照 → 桌面上实际显示什么；推送与周期任务随「桌面上摆着哪些尺寸」怎么走。
 * 行列表的内容本身（共几行、每行长什么样）在 WidgetListFactoryTest。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w411dp-h915dp-xxhdpi")
class StatusWidgetTest {

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val shadow: ShadowAppWidgetManager
        get() = shadowOf(AppWidgetManager.getInstance(context))

    @Before
    fun setUp() {
        // Robolectric 建小部件会走真实生命周期（onEnabled → Worker.enqueue），WorkManager 得先在；
        // DataStore 单例里残留的快照是进程级的，测试间要清
        WorkManagerTestInitHelper.initializeTestWorkManager(context)
        runBlocking { context.widgetStore.edit { it.clear() } }
    }

    private fun row(t: String, state: String) =
        WidgetRow(terminal = t, title = "$t 标题", where = "SPACE / 1", state = state)

    /** 五行数据，已是 Inbox 序：需要你 ×2 → 回复中 → 空闲 → 完成。 */
    private fun fiveRows() = WidgetState(
        online = true,
        rows = listOf(row("t1", "blocked"), row("t2", "error"), row("t3", "working"), row("t4", "idle"), row("t5", "done")),
    )

    /** 渲染并 inflate 成真实视图树（launcher 做的就是这一步）。 */
    private fun render(state: WidgetState?): View = WidgetRenderer.render(context, state).apply(context, null)

    /** 摆一个小部件（走真实生命周期），并等 onUpdate 的异步首渲染落地——免得它和测试里的推送抢着写。 */
    private fun placeWidget(size: WidgetSize): Int {
        val id = shadow.createWidget(size.receiver, R.layout.widget_status)
        awaitUntil("onUpdate 首渲染") { shadow.getViewFor(id).findViewById<TextView>(R.id.empty_text)?.text == "未连接 · 打开 app 检查" }
        return id
    }

    private fun View.text(id: Int): String = findViewById<TextView>(id).text.toString()

    private fun View.visibility(id: Int): Int = findViewById<View>(id).visibility

    // —— 渲染：固定顶栏 + 可滚动的行列表（格子多高都滑得到全部会话，不再按高度裁定行数）——

    @Test
    fun `有会话时出可滚动的行列表 行列表接上了数据源与点击模板`() {
        val compact = placeWidget(WidgetSize.Compact)
        WidgetRenderer.push(context, fiveRows())

        val view = shadow.getViewFor(compact)
        assertEquals(View.VISIBLE, view.visibility(R.id.rows))
        assertEquals(View.GONE, view.visibility(R.id.empty_text))
        // 桌面靠 remote adapter 向 WidgetListService 要行、靠点击模板把行上的终端名送到会话页，两样都得接在行列表上。
        // Robolectric 的宿主视图走不到真机的应用路径（remote adapter 接不上），接线只能从 RemoteViews 登记的动作核
        val views = WidgetRenderer.render(context, fiveRows())
        val actions = RemoteViewsInternals.actionNamesOn(views, R.id.rows)
        assertTrue("行列表上的动作：$actions", actions.containsAll(setOf("SetRemoteViewsAdapterIntent", "SetPendingIntentTemplate")))
    }

    @Test
    fun `从未连过 列表让位给提示文案`() {
        val view = render(null)
        assertEquals(View.GONE, view.visibility(R.id.rows))
        assertEquals("未连接 · 打开 app 检查", view.text(R.id.empty_text))
        assertEquals(View.VISIBLE, view.visibility(R.id.empty_text))
        assertEquals("未连接", view.text(R.id.age))
    }

    @Test
    fun `在线但没有 agent 显示全部安好`() {
        val view = render(WidgetState(online = true))
        assertEquals(View.GONE, view.visibility(R.id.rows))
        assertEquals("全部安好", view.text(R.id.empty_text))
    }

    @Test
    fun `离线不留旧数据 清空并报连不上 顶栏报上次成功的时刻`() {
        // 2026-12-03 用户拍板：连不上（比如 Pad 上的 Tailscale 被杀）小部件就应该为空、应该报错，不保留上一份数据
        val view = render(
            WidgetState(online = false, snapshotAt = todayAt(20, 58), rows = listOf(row("t1", "blocked"))),
        )
        assertEquals(View.GONE, view.visibility(R.id.rows))
        assertEquals(View.VISIBLE, view.visibility(R.id.empty_text))
        assertEquals("连不上 Mac · 点「刷新」重试", view.text(R.id.empty_text))
        assertEquals("离线 · 上次 20:58", view.text(R.id.age))
    }

    @Test
    fun `离线且从没成功过 顶栏只报离线`() {
        val view = render(WidgetState(online = false, snapshotAt = 0))
        assertEquals("离线", view.text(R.id.age))
        assertEquals("连不上 Mac · 点「刷新」重试", view.text(R.id.empty_text))
    }

    @Test
    fun `顶栏报快照的绝对时刻 而不是会过期的相对年龄`() {
        // RemoteViews 不会自己重绘：相对年龄「刚刚」会一直挂着，数据其实已经放了几分钟
        // （2026-12-03 用户反馈「widget 一直显示老数据」）。绝对时刻是静态文字，不会说谎。
        val view = render(WidgetState(online = true, snapshotAt = todayAt(20, 58), rows = listOf(row("t1", "working"))))
        assertEquals("更新 20:58", view.text(R.id.age))
    }

    @Test
    fun `行列表的数据源指向 WidgetListService 且带唯一 data`() {
        // 桌面按 intent 的 data 区分不同数据源的列表，没有 data 会跟别的列表串缓存
        val intent = WidgetListService.intent(context)
        assertEquals(ComponentName(context, WidgetListService::class.java), intent.component)
        assertNotNull(intent.data)
    }

    @Test
    fun `行列表服务以 BIND_REMOTEVIEWS 权限注册 桌面才绑得上`() {
        val info = context.packageManager.getServiceInfo(ComponentName(context, WidgetListService::class.java), PackageManager.ComponentInfoFlags.of(0))
        assertEquals("android.permission.BIND_REMOTEVIEWS", info.permission)
    }

    // —— 用色：承载正文的文字用 secondary（对齐 app 的 DotLabel / EmptyState）——
    // tertiary 在黑底上对比度只有约 3:1，06 票真机反馈「黑底 + 黑字什么都看不清」

    @Test
    fun `顶栏 空态文案用 secondary 色`() {
        val secondary = 0xFF9B9BA3.toInt()
        val filled = render(fiveRows())
        assertEquals(secondary, filled.findViewById<TextView>(R.id.age).currentTextColor)
        val empty = render(state = null)
        assertEquals(secondary, empty.findViewById<TextView>(R.id.empty_text).currentTextColor)
    }

    @Test
    fun `容器底在白壁纸上也承得住正文色`() {
        // 容器是半透明的：落在它上面的字（顶栏 / 空态）实际坐在「容器叠壁纸」上，壁纸越浅越糊
        // （2026-12-03 用户反馈「透明背景看不清文字」：黑 45% 时白壁纸上 secondary 对比度只有约 1.2:1）。
        // 按最坏的纯白壁纸合成，对 secondary 正文色至少 4.5:1（WCAG AA 正文线）。
        val view = render(null)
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

    /** 今天某时刻的毫秒值：渲染按设备时区取时分，测试也按设备时区造时间。 */
    private fun todayAt(hour: Int, minute: Int): Long = Calendar.getInstance().apply {
        set(Calendar.HOUR_OF_DAY, hour)
        set(Calendar.MINUTE, minute)
        set(Calendar.SECOND, 0)
        set(Calendar.MILLISECOND, 0)
    }.timeInMillis

    // —— 推送：桌面上摆了哪种就更新哪种 ——

    @Test
    fun `推送对桌面上每种尺寸各更新一份 列表与空态互相让位`() {
        val regular = placeWidget(WidgetSize.Regular)
        val compact = placeWidget(WidgetSize.Compact)

        WidgetRenderer.push(
            context,
            WidgetState(online = true, rows = listOf(row("t1", "blocked"), row("t2", "working"))),
        )

        for (id in listOf(regular, compact)) {
            assertEquals(View.VISIBLE, shadow.getViewFor(id).visibility(R.id.rows))
            assertEquals(View.GONE, shadow.getViewFor(id).visibility(R.id.empty_text))
        }

        WidgetRenderer.push(context, WidgetState(online = true)) // 会话全下线：列表让位给空态

        for (id in listOf(regular, compact)) {
            assertEquals(View.GONE, shadow.getViewFor(id).visibility(R.id.rows))
            assertEquals("全部安好", shadow.getViewFor(id).text(R.id.empty_text))
        }

        WidgetRenderer.push(context, WidgetState(online = false, snapshotAt = todayAt(20, 58), rows = listOf(row("t1", "blocked")))) // 连不上

        for (id in listOf(regular, compact)) {
            assertEquals(View.GONE, shadow.getViewFor(id).visibility(R.id.rows))
            assertEquals("连不上 Mac · 点「刷新」重试", shadow.getViewFor(id).text(R.id.empty_text))
        }
    }

    @Test
    fun `点行直达会话的模板必须可变 且落在 MainActivity`() {
        // 行上的 fill-in（终端名）要合进模板的 extras 才直达得了；不可变的 PendingIntent 会把 fill-in 丢掉
        val template = WidgetRenderer.openChatPending(context)

        assertEquals(false, shadowOf(template).isImmutable)
        assertEquals(MainActivity::class.java.name, shadowOf(template).savedIntent.component?.className)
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
