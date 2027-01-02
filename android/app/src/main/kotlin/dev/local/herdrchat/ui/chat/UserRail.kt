package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.RailFit
import dev.local.herdrchat.chat.UserMark
import dev.local.herdrchat.chat.markAt
import dev.local.herdrchat.chat.railFade
import dev.local.herdrchat.chat.railFit
import dev.local.herdrchat.chat.railStart
import dev.local.herdrchat.chat.railStartHeld
import dev.local.herdrchat.ui.markdown.motionless
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.roundToInt

internal const val RAIL_TAG = "user-rail"

/** 按住时浮出来的那句话的测试标记。 */
internal const val RAIL_PEEK_TAG = "user-rail:peek"

/** 离目标超过这么多块就先瞬移到跟前，只滑最后一段。 */
private const val JUMP_ANIMATE_ITEMS = 3

/** 跳的半路上列表又变了（顶部载进更早的一页）最多重来几次。 */
private const val JUMP_ATTEMPTS = 4

/** 历史补到了、列表还没跟上时最多等这么久。 */
private const val LOADED_SETTLE_MS = 2_000L

/**
 * 会话页左缘的指示条（DESIGN.md `user-rail`）：一句你说过的话一条短横线，点一条跳过去。
 * 还没载入的那句先经 [loadThrough]（收那句的 key，补到了返回 true）把历史补到它；等的时候又点了别的就改去那句，
 * 自己滑开、回了底部或发了话就不跳了（历史照样接上）。
 * 只有这里读滚动位置，且换了一句才重组：滚动不带动整列消息。
 */
@Composable
internal fun UserRail(
    marks: List<UserMark>,
    follower: TailFollower,
    modifier: Modifier = Modifier,
    loadThrough: suspend (key: String) -> Boolean,
) {
    if (marks.size < 2) return
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val listState = follower.listState
    val latestMarks by rememberUpdatedState(marks)
    val reading by remember(follower) {
        derivedStateOf {
            if (follower.atLatest) latestMarks.lastIndex else markAt(latestMarks, listState.firstVisibleItemIndex)
        }
    }
    val latestLoadThrough by rememberUpdatedState(loadThrough)
    var jumping by remember(follower) { mutableStateOf<Job?>(null) }
    // 换了会话：还在等的那次跳不算数了
    DisposableEffect(follower) { onDispose { jumping?.cancel() } }
    RailContent(marks, reading, modifier) { key ->
        fun loadedIndex(): Int? = latestMarks.firstOrNull { it.key == key }?.index
        jumping?.cancel()
        jumping = scope.launch {
            if (loadedIndex() == null) {
                val moves = follower.userMoves
                if (!latestLoadThrough(key)) return@launch
                withTimeoutOrNull(LOADED_SETTLE_MS) { snapshotFlow { loadedIndex() }.first { it != null } } ?: return@launch
                if (follower.userMoves != moves) return@launch
            }
            follower.jump { stopAt(motionless(context), ::loadedIndex) }
        }
    }
}

/**
 * 让 [target] 那一块停在可视范围顶上；离得远先瞬移到跟前，只滑最后一段，[motionless] 时直接到位。
 * [target] 每次现问：滑到顶会自动载入更早的一页，半路上载进来下标就整个往后挪了，按旧下标会停错地方。
 */
private suspend fun LazyListState.stopAt(motionless: Boolean, target: () -> Int?) {
    repeat(JUMP_ATTEMPTS) {
        val index = target() ?: return
        val away = index - firstVisibleItemIndex
        if (motionless) {
            scrollToItem(index)
        } else {
            if (abs(away) > JUMP_ANIMATE_ITEMS) {
                scrollToItem((index - if (away > 0) JUMP_ANIMATE_ITEMS else -JUMP_ANIMATE_ITEMS).coerceAtLeast(0))
            }
            animateScrollToItem(index)
        }
        if (target() == index) return
    }
}

/** 正按着边滑边看：手指在哪一句（[at]），按下时那一段从哪一句摆起（[from]）。记 key 不记下标：中途列表会长。 */
private data class Scrub(val at: String, val from: String)

/** 指示条本体：只画画和认手势，跳由调用方做（[onJump] 收那句话的 key）。[reading] = 正在读第几句。 */
@Composable
internal fun RailContent(
    marks: List<UserMark>,
    reading: Int,
    modifier: Modifier = Modifier,
    onJump: (key: String) -> Unit,
) {
    BoxWithConstraints(modifier) {
        val fit = with(LocalDensity.current) {
            railFit(
                count = marks.size,
                available = maxHeight.toPx() * S.RAIL_HEIGHT_FRACTION,
                preferred = S.railSpacing.roundToPx(),
                tightest = S.railMinSpacing.roundToPx(),
            )
        }
        if (fit != null) RailTicks(marks, reading.coerceIn(0, marks.lastIndex), fit, constraints.maxHeight, onJump)
    }
}

@Composable
private fun RailTicks(marks: List<UserMark>, reading: Int, fit: RailFit, available: Int, onJump: (String) -> Unit) {
    var scrub by remember { mutableStateOf<Scrub?>(null) }
    fun indexOf(key: String?): Int? = marks.indexOfFirst { it.key == key }.takeIf { it >= 0 }

    // 按着的时候亮手指指的那一句，那一段也不跟着阅读位置挪
    val held = indexOf(scrub?.at)
    val lit = held ?: reading
    val start = indexOf(scrub?.from)?.let { railStartHeld(it, lit, marks.size, fit.shown) }
        ?: railStart(lit, marks.size, fit.shown)
    val top = (available - fit.spacing * fit.shown) / 2
    val density = LocalDensity.current
    val pitch = with(density) { fit.spacing.toDp() }
    // 话少时整列只有几十 dp 高，手指落不准：上下各多接一截
    val reach = with(density) { S.railReach.roundToPx() }.coerceAtMost(top)

    Box(
        Modifier
            .offset { IntOffset(0, top - reach) }
            .width(S.railTouchWidth)
            // 贴着屏幕边：不让系统的「从边上滑进来返回」把手指抢走
            .systemGestureExclusion()
            .railTouch(marks, start, fit.spacing, reach, onScrub = { scrub = it }, onJump = onJump)
            .padding(vertical = with(density) { reach.toDp() }),
    ) {
        Column(Modifier.testTag(RAIL_TAG)) {
            for (position in 0 until fit.shown) {
                val mark = marks[start + position]
                key(mark.key) {
                    RailTick(
                        mark = mark,
                        on = start + position == lit,
                        spacing = pitch,
                        fade = railFade(position, start, fit.shown, marks.size),
                        onClick = { onJump(mark.key) },
                    )
                }
            }
        }
    }
    if (held != null) RailPeek(marks[held].text, centerY = top + fit.spacing * (held - start) + fit.spacing / 2)
}

/** 触摸带的手势接到指示条上：手指的高度换成第几句，换一句轻震一下。 */
@Composable
private fun Modifier.railTouch(
    marks: List<UserMark>,
    start: Int,
    spacing: Int,
    /** 第一条上面、最后一条下面多接的那一截（px） */
    reach: Int,
    onScrub: (Scrub?) -> Unit,
    onJump: (String) -> Unit,
): Modifier {
    val haptics = LocalHapticFeedback.current
    val latest by rememberUpdatedState(Triple(marks, start, spacing))
    val latestReach by rememberUpdatedState(reach)
    val latestOnJump by rememberUpdatedState(onJump)
    return pointerInput(Unit) {
        /** 从第 [from] 句往下数 [y] 这么高是哪一句；滑出带外接着往前、往后数。 */
        fun keyAt(y: Float, from: Int): String {
            val (shown, _, pitch) = latest
            return shown[(from + floor((y - latestReach) / pitch).toInt()).coerceIn(0, shown.lastIndex)].key
        }

        var pressed: String? = null
        var held: Scrub? = null
        railGestures(
            // 点的是哪一句按下时就定：按下会收起键盘，抬手前这一列可能已经挪了
            // 点在多接的那一截里算最靠边的那一条
            onPress = { y ->
                val edge = latestReach.toFloat()
                pressed = keyAt(y.coerceIn(edge, (size.height - edge - 1).coerceAtLeast(edge)), latest.second)
            },
            onTap = { pressed?.let(latestOnJump) },
            onScrub = { y ->
                val from = held?.from ?: latest.first[latest.second].key
                val at = keyAt(y, latest.first.indexOfFirst { it.key == from }.coerceAtLeast(0))
                if (at != held?.at) haptics.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                held = Scrub(at, from)
                onScrub(held)
            },
            // 用手上记的那句：抬手可能赶在重组之前
            onRelease = { held?.let { latestOnJump(it.at) } },
            onEnd = {
                held = null
                onScrub(null)
            },
        )
    }
}

/** 一条短横线，占 [spacing] 高。触摸归整条带管；这里给读屏和键盘一个能按的目标。 */
@Composable
private fun RailTick(mark: UserMark, on: Boolean, spacing: Dp, fade: Float, onClick: () -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val lit = on || focused
    Box(
        Modifier
            .width(S.railTouchWidth)
            .height(spacing)
            .semantics {
                contentDescription = "跳到：${mark.text}"
                role = Role.Button
                selected = on
                onClick {
                    onClick()
                    true
                }
            }
            .onKeyEvent {
                val press = it.key == Key.Enter || it.key == Key.DirectionCenter || it.key == Key.NumPadEnter
                if (press && it.type == KeyEventType.KeyUp) onClick()
                press
            }
            .onFocusChanged { focused = it.isFocused }
            .focusable(),
        contentAlignment = Alignment.CenterStart,
    ) {
        Box(
            Modifier
                .padding(start = S.railInset)
                .size(width = if (lit) S.railTickCurrentWidth else S.railTickWidth, height = S.railTickHeight)
                .alpha(fade)
                .background(if (lit) C.T1 else C.T3, S.pill),
        )
    }
}

/** 按住时手指旁边浮出的那句话开头，一行，中心对着 [centerY]（px）；贴着对话区不出界。 */
@Composable
private fun RailPeek(text: String, centerY: Int) {
    Text(
        text,
        fontSize = Ty.bodySize,
        color = C.T1,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .layout { measurable, constraints ->
                val left = S.railTouchWidth.roundToPx()
                val room = (constraints.maxWidth - left - S.railPeekEnd.roundToPx()).coerceAtLeast(0)
                val peek = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0, maxWidth = room))
                val y = (centerY - peek.height / 2f).roundToInt()
                layout(constraints.maxWidth, constraints.maxHeight) {
                    peek.place(left, y.coerceIn(0, (constraints.maxHeight - peek.height).coerceAtLeast(0)))
                }
            }
            .testTag(RAIL_PEEK_TAG)
            // 身后有字，底是实的
            .clip(S.railPeek)
            .background(C.Card, S.railPeek)
            .border(1.dp, C.GlassStroke, S.railPeek)
            .padding(horizontal = 12.dp, vertical = 8.dp),
    )
}

private fun previewMarks(count: Int) = (1..count).map { UserMark(it, "u$it", "第 $it 句演示提问") }

@Composable
private fun RailPreview(count: Int, reading: Int, peek: String? = null) = HerdrTheme {
    Box(Modifier.background(C.Bg).size(240.dp, 400.dp)) {
        RailContent(previewMarks(count), reading) {}
        peek?.let { RailPeek(it, centerY = with(LocalDensity.current) { 200.dp.roundToPx() }) }
    }
}

@Preview(widthDp = 240, heightDp = 400)
@Composable
internal fun UserRailFewPreview() = RailPreview(count = 4, reading = 3)

@Preview(widthDp = 240, heightDp = 400)
@Composable
internal fun UserRailManyPreview() = RailPreview(count = 200, reading = 199)

@Preview(widthDp = 240, heightDp = 400)
@Composable
internal fun UserRailMiddlePreview() = RailPreview(count = 200, reading = 100, peek = "第 101 句演示提问，这一句长到要截断才放得下")
