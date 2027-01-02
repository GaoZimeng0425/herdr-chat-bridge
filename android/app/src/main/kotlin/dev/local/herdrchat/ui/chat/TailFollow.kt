package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.lazy.LazyListItemInfo
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.platform.LocalDensity
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.map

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
 * 内容区的底边，和 [LazyListItemInfo.offset] 同一个坐标系。
 * 不能直接拿 viewportEndOffset 当底边：列表带底部预留（contentPadding 的 bottom，渐隐那一段）时，
 * 滚到头那一刻末项的底边在 viewportEndOffset 之上，差的正是那段预留。
 */
private val LazyListLayoutInfo.contentEnd: Int
    get() = viewportEndOffset - afterContentPadding

/** [item] 的底边探出内容区底边多少（负数 = 还没到底）。 */
private fun LazyListLayoutInfo.beyondEnd(item: LazyListItemInfo): Int = item.offset + item.size - contentEnd

internal fun LazyListState.tail(): Tail {
    val info = layoutInfo
    val last = info.visibleItemsInfo.lastOrNull() ?: return Tail.UnlaidOut
    if (last.index != info.totalItemsCount - 1) return Tail.Below
    return Tail.InView(info.beyondEnd(last).coerceAtLeast(0))
}

/**
 * 跟随列表末尾（mods-live-channel 03）：进行中的正文从底下长出来，长过视口后要一直贴着它的尾部；
 * 用户往上翻看旧消息时不跟着拉回底部。
 *
 * - **跟不跟**：只在一次**用户的**滚动停下来时改——末项底下藏着的不超过 `spacing.follow-slack`
 *   （[S.followSlack]）就继续跟，否则停，直到用户翻回底部。内容变长不算（贴着底部时每次长出的
 *   都不止这一点）。
 * - **什么时候跟**：[contentKey] 变了（新片段、新块、新消息）。会话转空闲时末条消息多出的段底距、
 *   底下冒出的耗时小签不算——它们落在列表底部的预留里，不该把正文往上顶。
 * - **自己发了一句**（[comeBackKeys] 里出现了新的占位）：不管刚才翻到哪，回到末尾接着跟——发完要看得见自己那条。
 * - **底部区变高**（多行草稿、确认卡、命令面板、键盘）：列表铺在它底下、按它的高度留白，留白一变，停在末尾的继续贴底；
 *   翻上去看旧消息的不动。看量出来的布局而不是某个入参：键盘升起时高度逐帧在变。
 * - **跟多少**：看量出来的布局，底下探出多少就拨多少；末项被上面新落的块整个顶出视口时，一段一段
 *   拨到它进来再贴底。所以进行中的块落盘成正式消息时列表不动——同一个下标、一样高。
 * - 一律瞬移，不起位移动画（DESIGN.md「无动画」）；拨动不起 scroll 作用域，所以不会被当成一次
 *   「滚动停下来」去重新裁定跟不跟。
 * - 用户的惯性还没停时不抢。
 * - 点左缘指示条跳走（[TailFollower.jump]）：跳的路上不跟；停下后只有真到了底才接着跟，不往下贴——差一点点到底也不贴，
 *   贴了会把跳到的那句顶出去。
 * - 进入会话的首屏落点由列表初值定，不跟。
 * - **重开带回来的整串**（[arrival].version 变了）里有新内容：离开时停在底部才跟到新的末尾，否则原地不动——包括
 *   「进来就停在一条很长的回复开头、没滚过」。从列表点进来的（[ListArrival.fromEntry]）先画的是上一次的内容，
 *   还没滚过就重新落到末项，同第一次进来。内容没变则什么都不改。
 */
@Composable
internal fun FollowListTail(
    follower: TailFollower,
    contentKey: Any?,
    comeBackKeys: Set<String>,
    arrival: ListArrival,
    landing: () -> Landing,
) {
    val listState = follower.listState
    val landingKey = remember(listState) { contentKey }
    val currentArrival by rememberUpdatedState(arrival)
    val currentLanding by rememberUpdatedState(landing)
    LaunchedEffect(listState) {
        // 只认「滚动 → 停下」这个边沿：首次读取不算一次停下，进入会话的落点不参与裁定
        // （落在一条高过屏幕的旧回复开头时，看起来「离底很远」，但那不是用户翻走的）
        var wasScrolling = false
        snapshotFlow { listState.isScrollInProgress }.collect { scrolling ->
            if (scrolling) follower.onScrollStarted()
            if (wasScrolling && !scrolling) follower.onScrollStopped()
            wasScrolling = scrolling
        }
    }
    LaunchedEffect(listState) {
        // 首个量出来的值是落点本身，之后的变化才跟
        snapshotFlow { listState.layoutInfo }
            .filter { it.totalItemsCount > 0 }
            .map { it.afterContentPadding }
            .distinctUntilChanged()
            .drop(1)
            .collect { follower.onBottomInsetChanged() }
    }
    LaunchedEffect(listState, contentKey, comeBackKeys, arrival.version) {
        // 不赌效果体与新布局的先后：实测效果体排在同帧布局之后，但那不是契约——顺序反过来会读到旧布局，
        // 末行少露一段、到下一段才补上。等一帧的代价是每次跟随晚 16 毫秒
        withFrameNanos { }
        follower.onComeBackKeys(comeBackKeys)
        val relanded = follower.onListArrived(currentArrival, contentKey, currentLanding)
        if (relanded) withFrameNanos { }
        if (relanded || contentKey == landingKey) follower.onLanded() else follower.onContentChanged()
    }
}

@Composable
internal fun rememberTailFollower(listState: LazyListState, arrival: ListArrival, contentKey: Any?): TailFollower {
    val slack = with(LocalDensity.current) { S.followSlack.toPx() }
    return remember(listState) { TailFollower(listState, slack, arrival.version, contentKey) }
}

/** 最近到的那份整串：[version] 每到一份加一；[fromEntry] = 从列表点进来要的，不是锁屏回来、断线重连。 */
internal data class ListArrival(val version: Int = 0, val fromEntry: Boolean = false)

/** 进入会话时列表落在哪：末项下标与偏移。 */
internal data class Landing(val index: Int, val offset: Int)

/** 列表末尾的跟随状态，规则见 [FollowListTail]。 */
@Stable
internal class TailFollower(
    val listState: LazyListState,
    private val slack: Float,
    private var seenVersion: Int,
    private var seenContent: Any?,
) {
    private var following by mutableStateOf(true)

    /** 正在滚、还没裁定跟不跟。 */
    private var moving by mutableStateOf(false)

    /**
     * 停在底：真的到底了，或正跟着末尾。只看「到没到底」不够——每来一段新内容，拨过去之前总有一帧没到底。
     */
    val atLatest: Boolean
        get() = !listState.canScrollForward || (following && !moving)

    /** 上一次看到的本地占位（自己发的消息）。 */
    private var knownComeBackKeys: Set<String> = emptySet()

    /** 刚跳到位、跟不跟已经定了：随后看见的那次「停下」不再裁定。 */
    private var landed = false

    /** 上一次停下时真的停在底部。和 [following] 差在进会话的落点：停在一条很长的回复开头时在跟、但没到底。 */
    private var restedAtTail = true

    /** 进来以后用户还没滚过。 */
    private var untouched = true

    /** 用户自己换地方看的次数（滑动、回底部、发了一句）：在等历史补齐的那次跳据此认出人已经去了别处。 */
    var userMoves = 0
        private set

    /** 进会话的落点量出来了：记下到没到底。 */
    fun onLanded() {
        if (!moving) restedAtTail = listState.nearBottom(slack)
    }

    /** 内容或整串变了：是重开带回来的新内容就按 [FollowListTail] 的规则裁定。返回有没有重新落到末项。 */
    fun onListArrived(arrival: ListArrival, content: Any?, landing: () -> Landing): Boolean {
        val reopened = arrival.version != seenVersion && content != seenContent
        seenVersion = arrival.version
        seenContent = content
        if (!reopened) return false
        val relands = arrival.fromEntry && untouched && !listState.isScrollInProgress
        if (relands) {
            val (index, offset) = landing()
            listState.requestScrollToItem(index, offset)
        } else if (!restedAtTail) {
            following = false
        }
        return relands
    }

    fun onScrollStarted() {
        moving = true
        landed = false
        untouched = false
        userMoves++
    }

    /** 一次滚动停下来：按落点裁定还跟不跟。 */
    fun onScrollStopped() {
        moving = false
        if (landed) return
        following = listState.nearBottom(slack)
        restedAtTail = following
        if (following) followToTail()
    }

    /**
     * 跳到别处去看（[scroll] 里滚）。自己裁定，不等「滚动 → 停下」那个边沿：一步到位的跳（系统关了动画）
     * 开始与结束挤在同一刻，边沿看不见，就会还当作在跟、被下一段新内容拉回底部。
     */
    suspend fun jump(scroll: suspend LazyListState.() -> Unit) {
        following = false
        listState.scroll()
        following = !listState.canScrollForward
        restedAtTail = following
        untouched = false
        moving = false
        landed = true
    }

    /**
     * 「跳到底部」钮（moshi-parity 02）：不管翻到哪，瞬移回末项尾部并恢复跟底——之后新内容照常贴着底部走。
     * 先 snap 到末项（一步到位，不逐屏拨），末项高过视口时再把它的尾部拨进来；停下后的那次「滚动停了」
     * 不再裁定（否则末项高过视口时会被判成「离底远」而停跟）。
     */
    suspend fun returnToTail() {
        userMoves++
        val last = listState.layoutInfo.totalItemsCount - 1
        if (last >= 0) listState.scrollToItem(last)
        followToTail()
        following = true
        moving = false
        landed = true
        untouched = false
    }

    /**
     * 自己发了一句（或重发）：不管刚才翻到哪，回到末尾——发完要看得见自己那条。
     * 出现了上一刻不在列表里的占位才算：占位被正式消息替换只会让集合变小（哪怕「最后一条占位」
     * 因此换成了更早的那条），那不是新发送。
     */
    fun onComeBackKeys(keys: Set<String>) {
        val fresh = keys - knownComeBackKeys
        knownComeBackKeys = keys
        if (fresh.isEmpty()) return
        userMoves++
        following = true
        followToTail()
    }

    fun onContentChanged() {
        if (listState.isScrollInProgress) return
        if (following) followToTail()
    }

    /** 底部留白变了：上一次停在末尾的才贴回去（停在一条长回复开头的不算）。 */
    fun onBottomInsetChanged() {
        if (!listState.isScrollInProgress && following && restedAtTail) followToTail()
    }

    /** 瞬移到末项尾部。 */
    private fun followToTail() {
        // 末项被顶出视口：一段一段往前拨，直到它进入组合范围
        val step = listState.layoutInfo.viewportSize.height.toFloat()
        while (listState.tail() is Tail.Below && listState.canScrollForward) listState.dispatchRawDelta(step)
        val tail = listState.tail()
        if (tail is Tail.InView && tail.hidden > 0) listState.dispatchRawDelta(tail.hidden.toFloat())
        restedAtTail = true
    }
}

/** 滚动刚停下来、或落点已经过了一帧时调用——那时布局量出来了。 */
private fun LazyListState.nearBottom(slack: Float): Boolean {
    val info = layoutInfo
    val last = info.visibleItemsInfo.lastOrNull() ?: return false
    // 停在列表中间时最后一个可见项不是末项——那是离底远，不是贴底
    return last.index == info.totalItemsCount - 1 && info.beyondEnd(last) <= slack
}
