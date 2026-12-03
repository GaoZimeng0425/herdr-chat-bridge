package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.UsageWindowRow
import dev.local.herdrchat.chat.usagePageFor
import dev.local.herdrchat.net.AccountUsage
import dev.local.herdrchat.net.UsageWindow
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.delay
import java.time.ZoneId

/**
 * 用量页（session-info 03，照 parity-wireframe C4）：点 Inbox 标题行的小条进入。
 * 额度用完时顶部警告；5 小时 / 7 天两个窗口各一行（已用百分比 + 重置剩余时间 + 进度条）；
 * 「额度恢复时提醒我」开关（本票只存设置）；页尾写读数的测得时刻。
 *
 * 剩余时间是本地钟算的：页面开着时每 [refreshEveryMs] 重算一次显示（只重算文字，不向 bridge 取数；0 = 不重算，测试用）。
 */
@Composable
fun UsageScreen(
    usage: AccountUsage?,
    reminder: Boolean,
    onReminderChange: (Boolean) -> Unit,
    onBack: () -> Unit,
    refreshEveryMs: Long = 30_000,
    clock: () -> Long = System::currentTimeMillis,
    zone: ZoneId = ZoneId.systemDefault(),
) {
    var nowMs by remember { mutableLongStateOf(clock()) }
    LaunchedEffect(refreshEveryMs) {
        while (refreshEveryMs > 0) {
            delay(refreshEveryMs)
            nowMs = clock()
        }
    }
    Column(Modifier.fillMaxSize()) {
        Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp)) {
            IconButton(onClick = onBack) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回", tint = C.T2)
            }
            Text("用量", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
        }
        if (usage == null) {
            EmptyState("还没有用量数据：任一会话向 Claude 发出一次请求后出现")
            return@Column
        }
        val page = usagePageFor(usage, nowMs, zone)
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            page.warning?.let { warning ->
                Text("⚠ $warning", fontSize = 13.sp, color = C.Err, modifier = Modifier.padding(horizontal = 30.dp, vertical = 8.dp))
            }
            SectionHeader("Claude 额度")
            page.rows.forEach { UsageWindowLine(it) }
            Text(
                page.updatedText + "（来自 Claude Code 最近一次请求）",
                fontSize = 12.sp,
                color = C.T3,
                modifier = Modifier.padding(horizontal = 30.dp, vertical = 6.dp),
            )
            SectionHeader("提醒")
            SetRow(onClick = { onReminderChange(!reminder) }) {
                Text("额度恢复时提醒我", fontSize = 14.5.sp, color = C.T1)
                Box(Modifier.weight(1f))
                Text(if (reminder) "开" else "关", fontSize = 12.5.sp, color = C.T2, modifier = Modifier.padding(end = 10.dp))
                if (reminder) {
                    Icon(HerdrIcons.Check, contentDescription = "已开启", tint = C.Tint, modifier = Modifier.size(18.dp))
                }
            }
        }
    }
}

/** 一个窗口：标题 + 「47% · 1 小时 8 分后重置」，下面一条全圆进度条（按用量分档上色）。 */
@Composable
private fun UsageWindowLine(row: UsageWindowRow) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 30.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(row.title, fontSize = 14.5.sp, color = C.T1, modifier = Modifier.weight(1f))
            Text("${row.percent}% · ${row.resetText}", fontSize = 12.5.sp, color = if (row.exhausted) C.Err else C.T2)
        }
        Box(
            Modifier
                .fillMaxWidth()
                .height(S.usageBarHeight)
                .clip(S.pill)
                .background(C.ContextBarTrack),
        ) {
            if (row.ratio > 0f) Box(Modifier.fillMaxHeight().fillMaxWidth(row.ratio).background(row.tone.color()))
        }
    }
}

// 预览用固定时刻与时区（2026-12-03 14:00 上海），截图基线不随真实时间漂移
private const val PREVIEW_NOW = 1_796_277_600_000L
private val previewZone = ZoneId.of("Asia/Shanghai")

private fun previewUsage(fiveHour: Double): AccountUsage = AccountUsage(
    windows = listOf(
        UsageWindow("five_hour", fiveHour, PREVIEW_NOW + 68 * 60_000L + 30_000),
        UsageWindow("seven_day", 64.0, PREVIEW_NOW + 58 * 3_600_000L + 5 * 60_000L),
    ),
    measuredAtMs = PREVIEW_NOW - 3 * 60_000L,
)

@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun UsageScreenPreview() {
    HerdrTheme {
        Box(Modifier.background(C.Bg)) {
            UsageScreen(usage = previewUsage(47.0), reminder = false, onReminderChange = {}, onBack = {}, refreshEveryMs = 0, clock = { PREVIEW_NOW }, zone = previewZone)
        }
    }
}

@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun UsageScreenExhaustedPreview() {
    HerdrTheme {
        Box(Modifier.background(C.Bg)) {
            UsageScreen(usage = previewUsage(100.0), reminder = true, onReminderChange = {}, onBack = {}, refreshEveryMs = 0, clock = { PREVIEW_NOW }, zone = previewZone)
        }
    }
}

@Preview(widthDp = 360, heightDp = 120)
@Composable
internal fun InboxHeaderUsageChipPreview() {
    HerdrTheme {
        Box(Modifier.background(C.Bg)) {
            // 小条按真实时钟判断重置：重置时刻给 0（未知），预览不随时间变
            InboxScreen(
                Snapshot(accountUsage = AccountUsage(listOf(UsageWindow("five_hour", 83.0, 0)), measuredAtMs = PREVIEW_NOW)),
                onOpen = {},
            )
        }
    }
}
