package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** 列表末项相对内容区的位置，从量出来的布局上读。 */
internal sealed interface Tail {
    /** 还没量出来。 */
    data object UnlaidOut : Tail

    /** 末项在内容区里；[hidden] = 它底下还没露出来的高度（0 = 完整露出在底部预留之上）。 */
    data class InView(val hidden: Int) : Tail

    /** 末项不在组合范围里——上面落了很高的块，把它整个顶出了视口。 */
    data object Below : Tail
}

/**
 * 内容区的底边，和 [androidx.compose.foundation.lazy.LazyListItemInfo.offset] 同一个坐标系。
 * 不能直接拿 viewportEndOffset 当底边：列表带底部预留（contentPadding 的 bottom，渐隐那一段）时，
 * 滚到头那一刻末项的底边在 viewportEndOffset 之上，差的正是那段预留。
 */
private val LazyListLayoutInfo.contentEnd: Int
    get() = viewportEndOffset - afterContentPadding

internal fun LazyListState.tail(): Tail {
    val info = layoutInfo
    val last = info.visibleItemsInfo.lastOrNull() ?: return Tail.UnlaidOut
    if (last.index != info.totalItemsCount - 1) return Tail.Below
    return Tail.InView((last.offset + last.size - info.contentEnd).coerceAtLeast(0))
}

/** 松手时末项底下藏着不超过这么点的，照样算贴着底部、继续跟随。 */
private val FollowSlack = 32.dp

/**
 * 跟随列表末尾（mods-live-channel 03）：进行中的正文从底下长出来，长过视口后要一直贴着它的尾部；
 * 用户往上翻看旧消息时不跟着拉回底部。
 *
 * - **跟不跟**：只在一次滚动停下来时改——末项底下藏着的不超过 [FollowSlack] 就继续跟，否则停，
 *   直到用户自己翻回底部。内容变长不算（贴着底部时每次长出的都不止这一点）。
 * - **什么时候跟**：只在 [contentKey] 变了时（新片段、新块、新消息），和原来「列表变了才滚」同一个
 *   口径。会话转空闲时末条消息多出的段底距、底下冒出的耗时小签不算——它们落在列表底部的预留里，
 *   不该把正文往上顶。
 * - **跟多少**：看量出来的布局（[tail]），不看是哪个事件触发的：末项底下长出了多少就滚多少；末项
 *   被上面新落的块整个顶出视口时直接找过去。所以进行中的块落盘成正式消息时列表不动——同一项、
 *   一样高。
 * - 用户的手指还在列表上、或惯性没停时不抢。
 * - 进入会话的首屏落点由列表初值定，不跟。
 */
@Composable
internal fun FollowListTail(listState: LazyListState, lastIndex: Int, contentKey: Any?) {
    val slack = with(LocalDensity.current) { FollowSlack.toPx() }
    val lastIndexState = rememberUpdatedState(lastIndex)
    val scope = rememberCoroutineScope()
    val follower = remember(listState) { TailFollower(listState, slack, lastIndexState, scope) }
    val landingKey = remember(listState) { contentKey }
    LaunchedEffect(listState) {
        snapshotFlow { listState.isScrollInProgress }.collect { scrolling ->
            if (!scrolling) follower.onScrollStopped()
        }
    }
    LaunchedEffect(listState, contentKey) {
        if (contentKey != landingKey) follower.onContentChanged()
    }
}

private class TailFollower(
    val listState: LazyListState,
    val slack: Float,
    val lastIndex: State<Int>,
    val scope: CoroutineScope,
) {
    var following = true

    /** 我们自己起的跟随滚动（可能还在跑）；null = 没有。 */
    private var ours: Job? = null

    /** 一次滚动停下来（用户的，或我们自己的）。 */
    fun onScrollStopped() {
        following = listState.nearBottom(slack)
        if (following) followToTail()
    }

    fun onContentChanged() {
        // 用户正拖着、或惯性还没停：不抢
        if (listState.isScrollInProgress && ours?.isActive != true) return
        if (following) followToTail()
    }

    private fun followToTail() {
        val next = when (val tail = listState.tail()) {
            is Tail.InView -> if (tail.hidden > 0) scope.launch { listState.animateScrollBy(tail.hidden.toFloat()) } else null
            Tail.Below -> scope.launch { listState.animateScrollToItem(lastIndex.value) }
            Tail.UnlaidOut -> null
        }
        if (next != null) {
            ours?.cancel()
            ours = next
        }
    }
}

private fun LazyListState.nearBottom(slack: Float): Boolean {
    // 末项完整露出（内容比视口短、没法再往前翻的也算）
    if (!canScrollForward) return true
    // 停在列表中间时最后一个可见项不是末项——那是离底远，不是贴底
    val info = layoutInfo
    val last = info.visibleItemsInfo.last()
    return last.index == info.totalItemsCount - 1 &&
        last.offset + last.size - info.contentEnd <= slack
}
