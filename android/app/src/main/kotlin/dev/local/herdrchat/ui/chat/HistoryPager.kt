package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.DisplayBlock
import dev.local.herdrchat.ui.pillGlass
import dev.local.herdrchat.ui.theme.C

/** 距顶部还剩这么多块以内就自动拉取更早一页，滑到顶之前就开始加载，不撞墙停顿。 */
internal const val LOAD_EARLIER_PREFETCH_ITEMS = 2

/** 跨页合并导致原首可见块 key 消失时的锚点恢复目标。 */
internal data class PrependAnchorRecovery(val index: Int, val scrollOffset: Int)

/**
 * 顶部自动触发「加载更早」的纯判断：有更早、不在加载中、列表已有内容、首可见项进入顶部阈值，
 * 且当前游标尚未尝试过（防止网络失败时原地死循环狂发请求）。
 */
internal fun shouldAutoLoadEarlier(
    moreHistory: Boolean,
    loadingEarlier: Boolean,
    totalItems: Int,
    firstVisibleIndex: Int,
    pageToken: String,
    lastAttemptedToken: String?,
    threshold: Int = LOAD_EARLIER_PREFETCH_ITEMS,
): Boolean =
    moreHistory &&
        !loadingEarlier &&
        totalItems > 0 &&
        firstVisibleIndex <= threshold &&
        pageToken != lastAttemptedToken

/**
 * 头部前插更早历史后的锚点兜底计算：
 * - 普通情况（原首可见块 key 仍存在于 [newBlocks]）：返回 null——因为列表顶部不再塞虚拟头项，
 *   Compose 原生 `LazyListScrollPosition.updateScrollPositionIfTheFirstItemWasMoved` 会在同帧 layout
 *   里按 key 精确追踪到新下标、保持像素偏移不变，无需额外干预。
 * - 跨页合并情况（前插页末尾的 Tools / Reasoning 与旧首块合并导致旧 key 消失，或旧首块被过滤）：
 *   找出它并入的新块（或紧随其后的未合并块），交由调用方同步 `requestScrollToItem` 兜住视口不跳顶。
 */
internal fun findPrependRecovery(
    prevBlocks: List<DisplayBlock>,
    newBlocks: List<DisplayBlock>,
    firstVisibleIndex: Int,
    firstVisibleOffset: Int,
): PrependAnchorRecovery? {
    if (prevBlocks.isEmpty() || newBlocks.isEmpty()) return null
    if (firstVisibleIndex !in prevBlocks.indices) return null
    // 首块 key 没变 → 不是头部前插（多半是尾部追加或原地更新）
    if (newBlocks.first().key == prevBlocks.first().key) return null

    val anchor = prevBlocks[firstVisibleIndex]
    // 原锚点 key 仍精确存在 → Compose 原生按 key 追踪，像素级保位
    if (newBlocks.any { it.key == anchor.key }) return null

    // 确认确实是「前插」（旧列表尾段仍留在新列表里），避免换会话/清空重置误判
    val oldTailPresent = prevBlocks.any { old -> newBlocks.any { it.key == old.key } }
    if (!oldTailPresent) return null

    val mergedIndex = when (anchor) {
        is DisplayBlock.Tools -> {
            val anchorToolIds = anchor.tools.map { it.toolUseId }.toSet()
            newBlocks.indexOfFirst { block ->
                block is DisplayBlock.Tools && block.tools.any { it.toolUseId in anchorToolIds }
            }
        }
        is DisplayBlock.Reasoning -> {
            val targetLast = anchor.lastMessageId.ifBlank { anchor.messageId }
            newBlocks.indexOfFirst { block ->
                block is DisplayBlock.Reasoning &&
                    (block.lastMessageId == targetLast || block.messageId == anchor.messageId)
            }
        }
        else -> -1
    }
    if (mergedIndex >= 0) {
        return PrependAnchorRecovery(index = mergedIndex, scrollOffset = firstVisibleOffset)
    }

    // 兜底：沿旧可见顺序找第一个仍存在于新列表里的块
    for (i in (firstVisibleIndex + 1) until prevBlocks.size) {
        val nextKey = prevBlocks[i].key
        val idx = newBlocks.indexOfFirst { it.key == nextKey }
        if (idx >= 0) return PrependAnchorRecovery(index = idx, scrollOffset = 0)
    }
    return null
}

/**
 * 会话列表顶部自动翻页与前插保位：
 * 1. 滑到顶部阈值内自动触发 [onLoadEarlier]，同游标失败后不再原地死循环，等用户再次滚动停下才允许重试；
 * 2. 头部前插更早历史时，若跨页合并令原锚点 key 消失，同帧同步 `requestScrollToItem` 保持视口不动。
 */
@Composable
internal fun AutoLoadEarlier(
    listState: LazyListState,
    blocks: List<DisplayBlock>,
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

    // 跨页合并锚点兜底：在组合提交完、同帧 layout 之前同步校正，不闪顶
    val prevHolder = remember(listState) { BlockSnapshotHolder(blocks) }
    val recovery = if (prevHolder.blocks !== blocks) {
        findPrependRecovery(
            prevBlocks = prevHolder.blocks,
            newBlocks = blocks,
            firstVisibleIndex = listState.firstVisibleItemIndex,
            firstVisibleOffset = listState.firstVisibleItemScrollOffset,
        )
    } else {
        null
    }
    SideEffect {
        prevHolder.blocks = blocks
        if (recovery != null) {
            listState.requestScrollToItem(recovery.index, recovery.scrollOffset)
        }
    }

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
            TriggerInput(
                moreHistory = moreState.value,
                loadingEarlier = loadingState.value,
                totalItems = listState.layoutInfo.totalItemsCount,
                firstVisibleIndex = listState.firstVisibleItemIndex,
                pageToken = tokenState.value,
                lastAttemptedToken = lastAttemptedToken,
            )
        }.collect { input ->
            if (
                shouldAutoLoadEarlier(
                    moreHistory = input.moreHistory,
                    loadingEarlier = input.loadingEarlier,
                    totalItems = input.totalItems,
                    firstVisibleIndex = input.firstVisibleIndex,
                    pageToken = input.pageToken,
                    lastAttemptedToken = input.lastAttemptedToken,
                )
            ) {
                lastAttemptedToken = input.pageToken
                loadState.value()
            }
        }
    }
}

private class BlockSnapshotHolder(var blocks: List<DisplayBlock>)

private data class TriggerInput(
    val moreHistory: Boolean,
    val loadingEarlier: Boolean,
    val totalItems: Int,
    val firstVisibleIndex: Int,
    val pageToken: String,
    val lastAttemptedToken: String?,
)

/** 顶部悬浮的「加载更早…」轻提示：不进入 LazyColumn 槽位，出现/消失零挤压消息位置。 */
@Composable
internal fun EarlierLoadingBadge(modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .padding(top = 8.dp)
            .pillGlass()
            .padding(horizontal = 12.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        CircularProgressIndicator(
            modifier = Modifier.size(12.dp),
            strokeWidth = 1.5.dp,
            color = C.Tint,
        )
        Text("加载更早…", fontSize = 11.5.sp, color = C.T2)
    }
}
