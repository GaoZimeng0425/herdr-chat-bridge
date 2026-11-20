package dev.local.herdrchat.widget

import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.action.ActionParameters
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import dev.local.herdrchat.MainActivity
import dev.local.herdrchat.ui.stateColor
import dev.local.herdrchat.ui.theme.C

/**
 * 桌面状态小部件：哪个 session 在等待（需要你）一眼可见。
 * 数据通路见 .scratch/android-widget/spec.md——渲染最后已知快照，刷新走 Worker 短连接。
 * 色值走 Theme.kt 的 C（DESIGN.md 单点）；强调只靠排序 + 状态点，不加底色（总规矩 2）。
 */
class StatusWidget : GlanceAppWidget() {
    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val state = context.readWidgetState()
        provideContent { WidgetContent(state) }
    }
}

class StatusWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = StatusWidget()
}

@Composable
private fun WidgetContent(state: WidgetState?) {
    if (state == null || state.rows.isEmpty()) {
        EmptyContent()
        return
    }
    Column(
        GlanceModifier.fillMaxSize().background(ColorProvider(C.Surf)).cornerRadius(16.dp).padding(12.dp),
    ) {
        HeaderRow(state)
        Spacer(GlanceModifier.height(8.dp))
        // 需要你已在 widgetRows 排序时置顶（复用 Inbox 序）
        for (row in state.rows) {
            AgentRow(row)
            Spacer(GlanceModifier.height(6.dp))
        }
    }
}

@Composable
private fun HeaderRow(state: WidgetState) {
    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Dot(if (state.online) C.Ok else C.Err)
        Spacer(GlanceModifier.width(6.dp))
        Text(
            ageLabel(System.currentTimeMillis(), state.snapshotAt),
            style = TextStyle(color = ColorProvider(C.T3), fontSize = 11.5.sp),
            modifier = GlanceModifier.defaultWeight(),
        )
        Text(
            "刷新",
            style = TextStyle(color = ColorProvider(C.T2), fontSize = 11.5.sp),
            modifier = GlanceModifier.clickable(actionRunCallback<RefreshAction>()),
        )
    }
}

@Composable
private fun AgentRow(row: WidgetRow) {
    Row(
        GlanceModifier.fillMaxWidth().clickable(openChat(row.terminal)),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Dot(stateColor(row.state))
        Spacer(GlanceModifier.width(8.dp))
        Column(GlanceModifier.defaultWeight()) {
            Text(
                row.title.ifBlank { row.terminal },
                style = TextStyle(color = ColorProvider(C.T1), fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                maxLines = 1,
            )
            if (row.where.isNotBlank()) {
                Text(row.where, style = TextStyle(color = ColorProvider(C.T3), fontSize = 11.sp), maxLines = 1)
            }
        }
        if (row.state == "blocked" || row.state == "error") {
            Text("需要你", style = TextStyle(color = ColorProvider(C.Warn), fontSize = 10.5.sp))
        }
    }
}

@Composable
private fun EmptyContent() {
    Column(
        GlanceModifier.fillMaxSize().background(ColorProvider(C.Surf)).cornerRadius(16.dp).padding(12.dp)
            .clickable(openApp()),
        verticalAlignment = Alignment.CenterVertically,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("打开 app 完成配对", style = TextStyle(color = ColorProvider(C.T3), fontSize = 12.sp))
    }
}

@Composable
private fun Dot(color: Color) {
    // 圆角对 glance 内部元素无效（cornerRadius 只作用于 widget 根），方点真机验证后再调
    Box(GlanceModifier.size(7.dp).background(ColorProvider(color))) {}
}

private fun openChat(terminal: String) = actionStartActivity(
    Intent().apply {
        setClassName("dev.local.herdrchat", MainActivity::class.java.name)
        putExtra("terminal", terminal)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
    },
)

private fun openApp() = actionStartActivity(
    Intent().apply {
        setClassName("dev.local.herdrchat", MainActivity::class.java.name)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    },
)

/** 刷新按钮：只负责排 Worker（网络不在 broadcast 窗口里跑，防 ANR）。 */
class RefreshAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        RefreshWorker.enqueue(context)
    }
}
