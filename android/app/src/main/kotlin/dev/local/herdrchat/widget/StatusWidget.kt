package dev.local.herdrchat.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

/**
 * 桌面状态小部件（方案 A「同构 Inbox」：黑底多卡、无组头——色点+排序即分组，
 * 2026-11-21 用户拍板）。Glance 行内元素做不了圆角，渲染层走经典 RemoteViews；
 * 数据通路不变：渲染最后一份快照（连不上就清空报错、不留旧数据），刷新走 Worker 短连接 + 15min 周期兜底。
 * 色值/圆角镜像 DESIGN.md token（xml 侧与 Theme.kt 同 commit 纪律）。
 * 尺寸是独立 provider（桌面选择器里各占一条），行为全在本类，子类只提供一个 ComponentName；
 * 两种尺寸共用一份布局：顶栏固定，下面是可滚动的行列表（2026-12-03 用户拍板「改为滚动」，
 * 替掉按格子高度裁定行数 + 「未展示」计数行），格子多高都滑得到全部会话。
 */
open class StatusWidgetReceiver : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        RefreshWorker.enqueuePeriodic(context) // widget 存在才排周期（onUpdate 只在有 widget 时触发）
        renderSoon(context)
    }

    private fun renderSoon(context: Context) {
        val pending = goAsync() // DataStore 读是挂起调用；goAsync 窗口（~10s）内完成绰绰有余
        CoroutineScope(Dispatchers.IO).launch {
            try {
                WidgetRenderer.push(context) // 读快照 / 渲染的失败都在里面留痕，不往调用方抛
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
        if (installedWidgets(context).isEmpty()) RefreshWorker.cancelPeriodic(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_REFRESH) {
            RefreshWorker.enqueue(context)
        } else {
            super.onReceive(context, intent)
        }
    }

    companion object {
        const val ACTION_REFRESH = "dev.local.herdrchat.widget.ACTION_REFRESH"
    }
}

/** 2×1 紧凑档（04 票）：与 4×2 同一份布局同一套行为，格子小就靠滑。 */
class CompactStatusWidgetReceiver : StatusWidgetReceiver()

/** 一种桌面尺寸（receiver + 桌面选择器里的一条；加一档 = 加一枚 + manifest 一个 receiver）。 */
enum class WidgetSize(val receiver: Class<out AppWidgetProvider>) {
    Regular(StatusWidgetReceiver::class.java),
    Compact(CompactStatusWidgetReceiver::class.java),
}

/** 桌面上摆着的实例，按尺寸分组（推送扇出与周期任务的存亡都看它）。 */
fun installedWidgets(
    context: Context,
    manager: AppWidgetManager = AppWidgetManager.getInstance(context),
): Map<WidgetSize, IntArray> = WidgetSize.entries
    .associateWith { manager.getAppWidgetIds(ComponentName(context, it.receiver)) }
    .filterValues { it.isNotEmpty() }

/** RemoteViews 组装：onUpdate / Worker / app 前台写快照后共用一处。 */
object WidgetRenderer {

    private const val TAG = "WidgetRenderer"

    /** 读快照 → 推送。失败一律留痕不抛：调用方里有前台 app 的协程，不能让 widget 把它带崩。 */
    suspend fun push(context: Context) {
        val state = runCatching { context.readWidgetState() }
            .getOrElse {
                if (it is CancellationException) throw it // 取消照常外传：吞了会把被取消的协程当成正常完成
                Log.w(TAG, "读 widget 快照失败", it)
                return // 读不到就别动桌面上的旧内容
            }
        push(context, state)
    }

    /** 对桌面上摆着的每个实例各更新一份（两种尺寸同一份布局）。 */
    fun push(context: Context, state: WidgetState?) {
        runCatching {
            val manager = AppWidgetManager.getInstance(context)
            val views = render(context, state)
            for (id in installedWidgets(context, manager).values.flatMap(IntArray::toList)) {
                manager.updateAppWidget(id, views)
                // 行数据由 WidgetListService 读盘，列表自己不知道快照变了
                manager.notifyAppWidgetViewDataChanged(id, R.id.rows)
            }
        }.onFailure { Log.w(TAG, "widget 重排失败", it) }
    }

    /** 顶栏 + 行列表 + 点击模板；出不出列表由快照是不是「在线且有会话」决定——连不上一律清空报错。 */
    fun render(context: Context, state: WidgetState?): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_status)
        val now = System.currentTimeMillis()
        // 顶栏：未连接（从未有快照）/ 离线（连不上，带上次成功的时刻）/ 在线（带数据时刻）
        views.setTextViewText(
            R.id.age,
            when {
                state == null -> "未连接"
                state.online -> "更新 ${snapshotTimeLabel(now, state.snapshotAt)}"
                state.snapshotAt > 0 -> "离线 · 上次 ${snapshotTimeLabel(now, state.snapshotAt)}"
                else -> "离线"
            },
        )
        views.setImageViewResource(R.id.online_dot, if (state?.online == true) R.drawable.dot_ok else R.drawable.dot_err)
        views.setOnClickPendingIntent(R.id.refresh, refreshPending(context))
        views.setOnClickPendingIntent(R.id.empty_text, openAppPending(context)) // 空态：文案行可点开 app（非全幅）

        views.setRemoteAdapter(R.id.rows, WidgetListService.intent(context))
        views.setPendingIntentTemplate(R.id.rows, openChatPending(context))

        val rows = state.displayedRows()
        if (rows.isEmpty()) {
            // 空态文案：从未连过（引导查 app）/ 有连接但 0 agent（安好）/ 连不上（报错，不留旧数据）
            views.setTextViewText(
                R.id.empty_text,
                when {
                    state == null -> "未连接 · 打开 app 检查"
                    state.online -> "全部安好"
                    else -> "连不上 Mac · 点「刷新」重试"
                },
            )
        }
        views.setViewVisibility(R.id.rows, if (rows.isEmpty()) View.GONE else View.VISIBLE)
        views.setViewVisibility(R.id.empty_text, if (rows.isEmpty()) View.VISIBLE else View.GONE)
        return views
    }

    /** 行点击的模板：桌面把行上的 fill-in（终端名）合进来再启动。必须可变——不可变会把 fill-in 丢掉；组件已写死，可变只放开 extras。 */
    internal fun openChatPending(context: Context): PendingIntent {
        val intent = Intent().apply {
            setClassName(context.packageName, MainActivity::class.java.name)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        return PendingIntent.getActivity(context, 300, intent, PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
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
}

/** 状态→点色（对齐 ui.stateColor：working=tint、blocked/error=warn、idle/done=ok、未知=灰）。 */
internal fun dotOf(state: String?): Int = when (state) {
    "working" -> R.drawable.dot_tint
    "blocked", "error" -> R.drawable.dot_warn
    "idle", "done" -> R.drawable.dot_ok
    else -> R.drawable.dot_off
}
