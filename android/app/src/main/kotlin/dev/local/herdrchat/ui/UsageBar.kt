package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import dev.local.herdrchat.chat.ContextTone
import dev.local.herdrchat.ui.theme.C

/**
 * 用量进度条标准件（DESIGN.md usage-bar）：`context-bar-track` 底轨 + 按 [ratio] 填充、按 [tone] 上色
 * （绿/黄/红，与会话卡上下文条同一套分档）。尺寸与圆角由 [modifier] 给：会话卡贴边 3dp 直角、
 * Inbox 小条 46×5dp 全圆、用量页整行 6dp 全圆、会话页输入框下面 46×5dp 全圆（ComposerStatusLine）——
 * 全圆的在调用处先 `clip(S.pill)`。
 */
@Composable
fun UsageBar(ratio: Float, tone: ContextTone, modifier: Modifier = Modifier) {
    Box(modifier.background(C.ContextBarTrack)) {
        if (ratio > 0f) Box(Modifier.fillMaxHeight().fillMaxWidth(ratio).background(tone.color()))
    }
}

/**
 * 本地钟：每 [everyMs] 毫秒重读一次 [clock]，让「还剩多久重置」「已重置」这类按时刻算的显示自己往前走。
 * 只重算显示，不向 bridge 取数；[everyMs] = 0 不走（预览与测试用）。
 */
@Composable
fun rememberTickingNow(everyMs: Long, clock: () -> Long): Long {
    val currentClock by rememberUpdatedState(clock)
    var nowMs by remember { mutableLongStateOf(currentClock()) }
    LaunchedEffect(everyMs) {
        while (everyMs > 0) {
            kotlinx.coroutines.delay(everyMs)
            nowMs = currentClock()
        }
    }
    return nowMs
}
