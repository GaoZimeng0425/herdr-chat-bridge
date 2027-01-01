package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.LoadingRow
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.delay

/** 距顶部还剩这么多块以内就自动拉取更早一页，滑到顶之前就开始加载，不撞墙停顿。 */
internal const val LOAD_EARLIER_PREFETCH_ITEMS = 2

/** 顶部自动加载判断的快照输入。 */
internal data class AutoLoadInput(
    val moreHistory: Boolean,
    val loadingEarlier: Boolean,
    val totalItems: Int,
    val firstVisibleIndex: Int,
    val pageToken: String,
    val lastAttemptedToken: String?,
)

/**
 * 顶部自动触发「加载更早」的纯判断：有更早、不在加载中、列表已有内容、首可见项进入顶部阈值，
 * 且当前游标尚未尝试过（防止网络失败时原地死循环狂发请求）。
 */
internal fun shouldAutoLoadEarlier(
    input: AutoLoadInput,
): Boolean =
    input.moreHistory &&
        !input.loadingEarlier &&
        input.totalItems > 0 &&
        input.firstVisibleIndex <= LOAD_EARLIER_PREFETCH_ITEMS &&
        input.pageToken != input.lastAttemptedToken

/**
 * 会话列表顶部自动翻页：滑到顶部阈值内自动触发 [onLoadEarlier]，同游标失败后不再原地死循环，等用户再次滚动停下才允许重试。
 * 前插保位交给 Compose 按 key 追踪（列表顶部不塞虚拟头项，`LazyListScrollPosition` 同帧按 key 找到原首可见块的新下标、
 * 像素偏移不变）；翻页从整份投影里往前取，不再有跨页合并（message-model 07），所以不需要额外的锚点补偿。
 */
@Composable
internal fun AutoLoadEarlier(
    listState: LazyListState,
    moreHistory: Boolean,
    loadingEarlier: Boolean,
    pageToken: String,
    onLoadEarlier: () -> Unit,
) {
    val moreState = rememberUpdatedState(moreHistory)
    val loadingState = rememberUpdatedState(loadingEarlier)
    val tokenState = rememberUpdatedState(pageToken)
    val loadState = rememberUpdatedState(onLoadEarlier)

    var lastAttemptedToken by remember(listState) { mutableStateOf<String?>(null) }

    // 用户再次滚动停下且非加载中：放开同游标重试闸门（如刚才网络失败）
    LaunchedEffect(listState) {
        var wasScrolling = false
        snapshotFlow { listState.isScrollInProgress }.collect { scrolling ->
            if (wasScrolling && !scrolling && !loadingState.value) {
                lastAttemptedToken = null
            }
            wasScrolling = scrolling
        }
    }

    // 触顶自动加载：只观察关键状态，不因单条正文流式变长反复跑
    LaunchedEffect(listState) {
        snapshotFlow {
            AutoLoadInput(
                moreHistory = moreState.value,
                loadingEarlier = loadingState.value,
                totalItems = listState.layoutInfo.totalItemsCount,
                firstVisibleIndex = listState.firstVisibleItemIndex,
                pageToken = tokenState.value,
                lastAttemptedToken = lastAttemptedToken,
            )
        }.collect { input ->
            if (shouldAutoLoadEarlier(input)) {
                lastAttemptedToken = input.pageToken
                loadState.value()
            }
        }
    }
}

/** 重开这么久还没拿到新内容才出提示：平时一闪就回来，不打扰。 */
private const val REFRESH_BADGE_DELAY_MS = 1_000L

/**
 * 画面是上一次的、新内容还没回来：顶部悬浮轻提示，消息原样留着、位置不动。
 * [failed] = 没更新成，点一下重试。外形同 [HistoryLoadingBadge]。
 */
@Composable
internal fun RefreshBadge(failed: Boolean, onRetry: () -> Unit, modifier: Modifier = Modifier) {
    var due by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(REFRESH_BADGE_DELAY_MS)
        due = true
    }
    if (!due) return
    if (!failed) {
        LoadingRow("更新中…", modifier.floatingPill())
        return
    }
    Text(
        "没更新成 · 点按重试",
        fontSize = 13.sp,
        color = C.T2,
        modifier = modifier.floatingPill(onClick = onRetry),
    )
}

/** 悬浮胶囊：压在滚动正文上，走遮蔽配方；可点时按压反馈裁在胶囊里。 */
private fun Modifier.floatingPill(onClick: (() -> Unit)? = null): Modifier = this
    .padding(top = 8.dp)
    .clip(S.pill)
    .background(C.GlassVeil, S.pill)
    .border(1.dp, C.GlassStroke, S.pill)
    .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
    .padding(horizontal = 14.dp, vertical = 8.dp)

/** 加载历史的提示出来了至少留这么久：一页常常一眨眼就回来，闪一下看不清。 */
private const val HISTORY_BADGE_MIN_MS = 800L

/**
 * 加载历史时固定在消息区顶部的提示（滑到顶自动翻、点指示条补到很早的那句都出）：不进入 LazyColumn 槽位，
 * 出现 / 消失零挤压消息位置。压在滚动正文之上故走遮蔽配方（DESIGN.md `glass.veil` + `glass.stroke` 裁 `S.pill`）。
 * [loads] = 翻过几次：一页在一帧之内就回来时 [loading] 看着没变过，靠它照样出满 [HISTORY_BADGE_MIN_MS]。
 */
@Composable
internal fun HistoryLoadingBadge(loading: Boolean, loads: Int, modifier: Modifier = Modifier) {
    val loadsBefore = remember { loads }
    var fresh by remember { mutableStateOf(false) }
    LaunchedEffect(loads) {
        if (loads == loadsBefore && !loading) return@LaunchedEffect
        fresh = true
        delay(HISTORY_BADGE_MIN_MS)
        fresh = false
    }
    if (loading || fresh) LoadingRow("正在加载历史消息…", modifier.floatingPill())
}
