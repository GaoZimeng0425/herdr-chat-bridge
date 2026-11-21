package dev.local.herdrchat.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.R

/**
 * 桌面状态小部件（4×2，方案 A「同构 Inbox」：黑底多卡、无组头——色点+排序即分组，
 * 2026-11-21 用户拍板）。Glance 行内元素做不了圆角，渲染层走经典 RemoteViews；
 * 数据通路不变：渲染最后已知快照，刷新走 Worker 短连接 + 15min 周期兜底。
 * 色值/圆角镜像 DESIGN.md token（xml 侧与 Theme.kt 同 commit 纪律）。
 */
class StatusWidgetReceiver : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        RefreshWorker.enqueuePeriodic(context) // widget 存在才排周期（onUpdate 只在有 widget 时触发）
        val pending = goAsync() // DataStore 读是挂起调用；goAsync 窗口（~10s）内完成绰绰有余
        CoroutineScope(Dispatchers.IO).launch {
            try {
                WidgetRenderer.push(context)
            } finally {
                pending.finish()
            }
        }
    }

    override fun onEnabled(context: Context) {
        RefreshWorker.enqueue(context) // 添加即拉取：别让用户手点第一次
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_REFRESH) RefreshWorker.enqueue(context)
        else super.onReceive(context, intent)
    }

    companion object {
        const val ACTION_REFRESH = "dev.local.herdrchat.widget.ACTION_REFRESH"
    }
}

/** RemoteViews 组装：onUpdate / Worker / app 前台写快照后共用一处。 */
object WidgetRenderer {

    private const val ROWS = 4

    suspend fun push(context: Context) {
        val views = bind(context, context.readWidgetState())
        val manager = AppWidgetManager.getInstance(context)
        val ids = manager.getAppWidgetIds(ComponentName(context, StatusWidgetReceiver::class.java))
        for (id in ids) manager.updateAppWidget(id, views)
    }

    private fun bind(context: Context, state: WidgetState?): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_status)
        val rows = state?.rows.orEmpty()
        // 顶栏三态：未连接（从未有快照）/ 离线（有历史数据但拉取失败）/ 在线（数据年龄）
        val topText = when {
            state == null -> "未连接"
            state.online -> ageLabel(System.currentTimeMillis(), state.snapshotAt)
            else -> "离线 · " + ageLabel(System.currentTimeMillis(), state.snapshotAt)
        }
        views.setImageViewResource(R.id.online_dot, if (state?.online == true) R.drawable.dot_ok else R.drawable.dot_err)
        views.setTextViewText(R.id.age, topText)
        views.setOnClickPendingIntent(R.id.refresh, refreshPending(context))

        for (i in 0 until ROWS) {
            val row = rows.getOrNull(i)
            val rowId = rowViewId(i)
            if (row == null) {
                views.setViewVisibility(rowId, android.view.View.GONE)
                continue
            }
            views.setViewVisibility(rowId, android.view.View.VISIBLE)
            views.setImageViewResource(dotViewId(i), dotOf(row.state))
            views.setTextViewText(titleViewId(i), row.title.ifBlank { row.terminal })
            views.setTextViewText(whereViewId(i), row.where)
            views.setOnClickPendingIntent(rowId, openChatPending(context, i, row.terminal))
        }

        val empty = rows.isEmpty()
        if (empty) {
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
        views.setViewVisibility(R.id.empty_text, if (empty) android.view.View.VISIBLE else android.view.View.GONE)
        views.setViewVisibility(R.id.summary, if (empty) android.view.View.GONE else android.view.View.VISIBLE)
        views.setTextViewText(R.id.summary, summaryLabel(rows))
        return views
    }

    /** 无组头设计下的信息兜底：未进卡的行折叠成一行计数。 */
    private fun summaryLabel(all: List<WidgetRow>): String {
        val rest = all.drop(ROWS)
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

    /** 状态→点色（映射对齐 ui.stateColor：working=tint、blocked/error=warn、其余=ok）。 */
    private fun dotOf(state: String?): Int = when (state) {
        "working" -> R.drawable.dot_tint
        "blocked", "error" -> R.drawable.dot_warn
        else -> R.drawable.dot_ok
    }

    private fun openChatPending(context: Context, index: Int, terminal: String): PendingIntent {
        val intent = Intent().apply {
            setClassName(context.packageName, MainActivity::class.java.name)
            putExtra("terminal", terminal)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        return PendingIntent.getActivity(context, 100 + index, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun refreshPending(context: Context): PendingIntent {
        val intent = Intent(context, StatusWidgetReceiver::class.java).apply { action = StatusWidgetReceiver.ACTION_REFRESH }
        return PendingIntent.getBroadcast(context, 1, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun rowViewId(i: Int) = when (i) { 0 -> R.id.row0; 1 -> R.id.row1; 2 -> R.id.row2; else -> R.id.row3 }
    private fun dotViewId(i: Int) = when (i) { 0 -> R.id.row0_dot; 1 -> R.id.row1_dot; 2 -> R.id.row2_dot; else -> R.id.row3_dot }
    private fun titleViewId(i: Int) = when (i) { 0 -> R.id.row0_title; 1 -> R.id.row1_title; 2 -> R.id.row2_title; else -> R.id.row3_title }
    private fun whereViewId(i: Int) = when (i) { 0 -> R.id.row0_where; 1 -> R.id.row1_where; 2 -> R.id.row2_where; else -> R.id.row3_where }
}
