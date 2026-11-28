package dev.local.herdrchat.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * 桌面状态小部件（4×2，方案 A「同构 Inbox」：黑底多卡、无组头——色点+排序即分组，
 * 2026-11-21 用户拍板）。Glance 行内元素做不了圆角，渲染层走经典 RemoteViews；
 * 数据通路不变：渲染最后已知快照，刷新走 Worker 短连接 + 15min 周期兜底。
 * 色值/圆角镜像 DESIGN.md token（xml 侧与 Theme.kt 同 commit 纪律）。
 * 尺寸是独立 provider（桌面选择器里各占一条），行为全在本类，子类只提供一个 ComponentName；
 * 两种尺寸共用一份布局，出几行由格子高度定（见 [WidgetRenderer.render]）。
 */
open class StatusWidgetReceiver : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        RefreshWorker.enqueuePeriodic(context) // widget 存在才排周期（onUpdate 只在有 widget 时触发）
        renderSoon(context)
    }

    /** launcher 报了格子尺寸（首摆/旋转/缩放）：行预算跟高度走，得重排。
     *  launcher 应用新视图后可能原样再报一次同样的尺寸——高度没变就不重排，免得自己跟自己转圈。 */
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, appWidgetId: Int, newOptions: Bundle) {
        val height = newOptions.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT)
        if (heightRenderedFor.put(appWidgetId, height) == height) return
        renderSoon(context)
    }

    private fun renderSoon(context: Context) {
        val pending = goAsync() // DataStore 读是挂起调用；goAsync 窗口（~10s）内完成绰绰有余
        CoroutineScope(Dispatchers.IO).launch {
            try {
                runCatching { WidgetRenderer.push(context) }
                    .onFailure { Log.w(TAG, "widget 重排失败", it) } // DataStore IOException 等不崩进程，但要留痕
            } finally {
                pending?.finish() // 不在系统广播派发里时（如 Robolectric 建部件）goAsync 给 null
            }
        }
    }

    override fun onEnabled(context: Context) {
        RefreshWorker.enqueue(context) // 添加即拉取：别让用户手点第一次
    }

    override fun onDisabled(context: Context) {
        // 周期任务跟着最后一个 widget 走，别常驻跑网络——两种尺寸共用一个，另一种还在桌面就不能撤
        if (installedSizes(context).isEmpty()) RefreshWorker.cancelPeriodic(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_REFRESH) {
            RefreshWorker.enqueue(context)
        } else {
            super.onReceive(context, intent)
        }
    }

    companion object {
        private const val TAG = "StatusWidget"
        const val ACTION_REFRESH = "dev.local.herdrchat.widget.ACTION_REFRESH"

        /** 各实例最近一次因尺寸变化重排时依据的高度（dp）。receiver 实例即用即弃，这份记忆只能挂在类上。 */
        private val heightRenderedFor = HashMap<Int, Int>()

        internal fun forgetRenderedHeights() = heightRenderedFor.clear()
    }
}

/** 2×1 紧凑档（04 票）：与 4×2 同一份布局同一套行为，格子小自然只出最急一行。 */
class CompactStatusWidgetReceiver : StatusWidgetReceiver()

/** 一种桌面尺寸：receiver + launcher 没报格子高度时的默认行预算（加一档 = 加一枚 + manifest 一个 receiver）。 */
enum class WidgetSize(val receiver: Class<out AppWidgetProvider>, val defaultRows: Int) {
    Regular(StatusWidgetReceiver::class.java, defaultRows = 4),
    Compact(CompactStatusWidgetReceiver::class.java, defaultRows = 1),
}

/** 桌面上还摆着的尺寸（推送扇出与周期任务的存亡都看它）。 */
fun installedSizes(
    context: Context,
    manager: AppWidgetManager = AppWidgetManager.getInstance(context),
): List<WidgetSize> = WidgetSize.entries.filter { manager.getAppWidgetIds(ComponentName(context, it.receiver)).isNotEmpty() }

/** RemoteViews 组装：onUpdate / Worker / app 前台写快照后共用一处。 */
object WidgetRenderer {

    suspend fun push(context: Context) = push(context, context.readWidgetState())

    /** 对桌面上摆着的每个实例各渲染一份并更新（行预算按各自的格子高度定）。 */
    fun push(context: Context, state: WidgetState?) {
        val manager = AppWidgetManager.getInstance(context)
        for (size in installedSizes(context, manager)) {
            for (id in manager.getAppWidgetIds(ComponentName(context, size.receiver))) {
                val height = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT).takeIf { it > 0 }
                manager.updateAppWidget(id, render(context, size, state, height))
            }
        }
    }

    /**
     * [heightDp] = launcher 给这个实例的高度下限（dp）：行预算 = 装得下的最多行数，不截断。
     * null = launcher 还没报（首次 onUpdate 常见，随后 onAppWidgetOptionsChanged 会补一拍）→ 用尺寸默认值。
     */
    fun render(context: Context, size: WidgetSize, state: WidgetState?, heightDp: Int? = null): RemoteViews {
        val rows = state?.rows.orEmpty()
        val budget = if (heightDp == null) Budget(size.defaultRows, summary = true) else fitBudget(context, state, rows, heightDp)
        return bind(context, budget, state, rows)
    }

    /** 行预算裁定：出几行 + 计数行留不留（两者一起定，定了就照这个渲染）。 */
    private class Budget(val rows: Int, val summary: Boolean)

    /** 装得下的最多行数：从满预算往下试，带计数行优先、其次同预算不带计数行（多一行胜过计数）；至少一行。 */
    private fun fitBudget(context: Context, state: WidgetState?, rows: List<WidgetRow>, heightDp: Int): Budget {
        val heightPx = (heightDp * context.resources.displayMetrics.density).roundToInt()
        val fullest = minOf(rows.size, rowIds.size)
        return (fullest downTo 1).firstNotNullOfOrNull { rowsShown ->
            listOf(true, false).firstOrNull { fits(context, rowsShown, state, rows, summary = it, heightPx) }
                ?.let { Budget(rowsShown, summary = it) }
        } ?: Budget(minOf(fullest, 1), summary = false) // 连一行都放不下：也只出一行（宁可裁底边，不铺满槽）
    }

    /** 这个预算的自然高度装不装得下——真实 inflate 后量（随字体缩放与字体度量自适应，不写死 dp）。 */
    private fun fits(
        context: Context,
        budget: Int,
        state: WidgetState?,
        rows: List<WidgetRow>,
        summary: Boolean,
        heightPx: Int,
    ): Boolean {
        val width = View.MeasureSpec.makeMeasureSpec(context.resources.displayMetrics.widthPixels, View.MeasureSpec.EXACTLY)
        val probe = bind(context, Budget(budget, summary), state, rows).apply(context, null)
        probe.measure(width, View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED))
        return probe.measuredHeight <= heightPx
    }

    /** 前 [Budget.rows] 行上卡，其余折叠进底部计数（不留计数时连计数也不出，给矮格子让位）。 */
    private fun bind(context: Context, budget: Budget, state: WidgetState?, rows: List<WidgetRow>): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_status)
        // 顶栏三态：未连接（从未有快照）/ 离线（有历史数据但拉取失败）/ 在线（数据年龄）
        val topText = when {
            state == null -> "未连接"
            state.online -> ageLabel(System.currentTimeMillis(), state.snapshotAt)
            else -> "离线 · " + ageLabel(System.currentTimeMillis(), state.snapshotAt)
        }
        views.setImageViewResource(R.id.online_dot, if (state?.online == true) R.drawable.dot_ok else R.drawable.dot_err)
        views.setTextViewText(R.id.age, topText)
        views.setOnClickPendingIntent(R.id.refresh, refreshPending(context))
        views.setOnClickPendingIntent(R.id.empty_text, openAppPending(context)) // 空态：文案行可点开 app（非全幅）

        for (i in rowIds.indices) {
            val row = rows.getOrNull(i)?.takeIf { i < budget.rows }
            val ids = rowIds[i]
            if (row == null) {
                views.setViewVisibility(ids.row, View.GONE)
                continue
            }
            views.setViewVisibility(ids.row, View.VISIBLE)
            views.setImageViewResource(ids.dot, dotOf(row.state))
            views.setTextViewText(ids.title, row.title.ifBlank { row.terminal })
            views.setTextViewText(ids.where, row.where)
            views.setOnClickPendingIntent(ids.row, openChatPending(context, i, row.terminal))
        }

        if (rows.isEmpty()) {
            // 空态文案区分：从未连过（引导查 app）/ 有连接但 0 agent（安好）
            views.setTextViewText(
                R.id.empty_text,
                when {
                    state == null -> "未连接 · 打开 app 检查"
                    state.online -> "全部安好"
                    else -> "离线 · 暂无数据"
                },
            )
        }
        views.setViewVisibility(R.id.empty_text, if (rows.isEmpty()) View.VISIBLE else View.GONE)
        val summaryText = if (budget.summary) summaryLabel(rows.drop(budget.rows)) else ""
        views.setTextViewText(R.id.summary, summaryText)
        views.setViewVisibility(R.id.summary, if (summaryText.isEmpty()) View.GONE else View.VISIBLE)
        return views
    }

    /** 无组头设计下的信息兜底：未进卡的行折叠成一行计数。 */
    private fun summaryLabel(rest: List<WidgetRow>): String {
        if (rest.isEmpty()) return ""
        val waiting = rest.count { it.state == "blocked" || it.state == "error" }
        val working = rest.count { it.state == "working" }
        val other = rest.size - waiting - working
        return buildList {
            if (waiting > 0) add("需要你 $waiting")
            if (working > 0) add("回复中 $working")
            if (other > 0) add("其他 $other")
        }.joinToString(" · ", prefix = "未展示 · ")
    }

    /** 状态→点色（对齐 ui.stateColor：working=tint、blocked/error=warn、idle/done=ok、未知=灰）。 */
    private fun dotOf(state: String?): Int = when (state) {
        "working" -> R.drawable.dot_tint
        "blocked", "error" -> R.drawable.dot_warn
        "idle", "done" -> R.drawable.dot_ok
        else -> R.drawable.dot_off
    }

    private fun openChatPending(context: Context, index: Int, terminal: String): PendingIntent {
        val intent = Intent().apply {
            setClassName(context.packageName, MainActivity::class.java.name)
            putExtra(MainActivity.EXTRA_TERMINAL, terminal)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        return PendingIntent.getActivity(context, 100 + index, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun openAppPending(context: Context): PendingIntent {
        val intent = Intent().apply {
            setClassName(context.packageName, MainActivity::class.java.name)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        return PendingIntent.getActivity(context, 200, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun refreshPending(context: Context): PendingIntent {
        val intent = Intent(context, StatusWidgetReceiver::class.java).apply { action = StatusWidgetReceiver.ACTION_REFRESH }
        return PendingIntent.getBroadcast(context, 1, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** 行槽 view id 单点（收编四个同形 when）。 */
    private class RowIds(val row: Int, val dot: Int, val title: Int, val where: Int)

    private val rowIds = arrayOf(
        RowIds(R.id.row0, R.id.row0_dot, R.id.row0_title, R.id.row0_where),
        RowIds(R.id.row1, R.id.row1_dot, R.id.row1_title, R.id.row1_where),
        RowIds(R.id.row2, R.id.row2_dot, R.id.row2_title, R.id.row2_where),
        RowIds(R.id.row3, R.id.row3_dot, R.id.row3_title, R.id.row3_where),
    )
}
