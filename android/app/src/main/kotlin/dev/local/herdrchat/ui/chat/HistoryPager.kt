package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.DisplayBlock
import dev.local.herdrchat.ui.LoadingState
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** 距顶部还剩这么多块以内就自动拉取更早一页，滑到顶之前就开始加载，不撞墙停顿。 */
internal const val LOAD_EARLIER_PREFETCH_ITEMS = 2

/** 跨页合并导致原首可见块 key 消失时的锚点恢复目标。 */
internal data class PrependAnchorRecovery(val index: Int, val scrollOffset: Int)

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
 * 头部前插更早历史后的锚点兜底计算：
 * - 普通情况（原首可见块 key 仍存在于 [newBlocks]）：返回 null——因为列表顶部不再塞虚拟头项，
 *   Compose 原生 `LazyListScrollPosition.updateScrollPositionIfTheFirstItemWasMoved` 会在同帧 layout
 *   里按 key 精确追踪到新下标、保持像素偏移不变，无需额外干预。
 * - 跨页合并情况（前插页末尾的 Tools / Reasoning 与旧首块合并导致旧 key 消失，哪怕旧页只有这 1 块）：
 *   先按全局唯一 toolUseId / messageId 找它并入的新块，直接保留原偏移；未命中时确认确为头部前插再回退到下一可见块。
 *
 * 临时兜底：消息投影层重构后翻页改为从整份投影里往前取，不再有跨页合并（.scratch/message-model/findings.md
 * 第六节 Q8），届时删掉本函数，只留 Compose 按 key 追踪；在那之前别往这里再加数据层补丁。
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

    // 先查跨页合并：toolUseId / messageId 跨页稳定唯一，哪怕旧页仅有这 1 块也能精准命中合并后的新块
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

    // 非跨页合并：确认旧列表尾段仍留在新列表里（防换会话/清空重置误判），回退到下一个仍存在的可见块
    val oldTailPresent = prevBlocks.any { old -> newBlocks.any { it.key == old.key } }
    if (!oldTailPresent) return null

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
 * 2. 头部前插更早历史时，若跨页合并令原锚点 key 消失，在 SideEffect 里同步 `requestScrollToItem` 保持视口不动
 *    （放在 SideEffect 而非组合体里：不订阅滚动状态，滚动期间零多余重组，且仍在同帧 layout 之前生效）。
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

    val prevHolder = remember(listState) { BlockSnapshotHolder(blocks) }
    SideEffect {
        val prev = prevHolder.blocks
        prevHolder.blocks = blocks
        if (prev !== blocks) {
            val recovery = findPrependRecovery(
                prevBlocks = prev,
                newBlocks = blocks,
                firstVisibleIndex = listState.firstVisibleItemIndex,
                firstVisibleOffset = listState.firstVisibleItemScrollOffset,
            )
            if (recovery != null) {
                listState.requestScrollToItem(recovery.index, recovery.scrollOffset)
            }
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

private class BlockSnapshotHolder(var blocks: List<DisplayBlock>)

/**
 * 顶部悬浮的「加载更早…」轻提示：不进入 LazyColumn 槽位，出现/消失零挤压消息位置。
 * 压在滚动正文之上故走遮蔽配方（DESIGN.md `glass.veil` + `glass.stroke` 裁 `S.pill`），
 * 内部复用标准件 [LoadingState]（compact 变体），不私写转圈。
 */
@Composable
internal fun EarlierLoadingBadge(modifier: Modifier = Modifier) {
    LoadingState(
        text = "加载更早…",
        compact = true,
        modifier = modifier
            .padding(top = 8.dp)
            .clip(S.pill)
            .background(C.GlassVeil, S.pill)
            .border(1.dp, C.GlassStroke, S.pill)
            .padding(horizontal = 12.dp, vertical = 5.dp),
    )
}
