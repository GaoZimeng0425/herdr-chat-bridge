package dev.local.herdrchat.widget

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.R
import kotlinx.coroutines.runBlocking

/**
 * 小部件行列表的数据源（2026-12-03 用户拍板「改为滚动」）：RemoteViews 里能滑的只有集合视图，
 * 桌面经本服务向 [WidgetListFactory] 要「共几行、第 N 行长什么样」。两种尺寸共用这一个数据源。
 */
class WidgetListService : RemoteViewsService() {

    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory = WidgetListFactory(applicationContext)

    companion object {
        /** 适配器身份：data 必须有且唯一，桌面按它区分不同数据源的列表。 */
        fun intent(context: Context): Intent = Intent().apply {
            setClassName(context, WidgetListService::class.java.name)
            data = Uri.parse("herdr://widget/rows")
        }
    }
}

/** 快照 → 行列表。桌面取数时回调（binder 线程，阻塞读盘没问题）：每次都读最新快照，不自己缓存。 */
class WidgetListFactory(private val context: Context) : RemoteViewsService.RemoteViewsFactory {

    private var rows: List<WidgetRow> = emptyList()

    override fun onCreate() = Unit

    override fun onDataSetChanged() {
        rows = runBlocking { context.readWidgetState().displayedRows() } // 离线快照不算数：连不上列表就是空的
    }

    override fun onDestroy() = Unit

    override fun getCount() = rows.size

    override fun getViewAt(position: Int): RemoteViews {
        val row = rows[position]
        return RemoteViews(context.packageName, R.layout.widget_row).apply {
            setImageViewResource(R.id.row_dot, dotOf(row.state))
            setTextViewText(R.id.row_title, row.title.ifBlank { row.terminal })
            setTextViewText(R.id.row_where, row.where)
            setOnClickFillInIntent(R.id.row, Intent().putExtra(MainActivity.EXTRA_TERMINAL, row.terminal))
            // 行点击 = 模板（WidgetRenderer.render 里的 setPendingIntentTemplate）+ 这里补终端名
        }
    }

    override fun getItemId(position: Int) = position.toLong()

    override fun hasStableIds() = false

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount() = 1
}
