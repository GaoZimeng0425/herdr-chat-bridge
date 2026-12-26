package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import kotlin.math.abs

/** 按住不动这么久就算「按住」，开始边滑边看。 */
private const val RAIL_HOLD_MILLIS = 200L

/**
 * 指示条触摸带上的手势，纵坐标以带的顶为零（px）：
 * - 手指落下先来 [onPress]；很快抬起 = 点一下，来 [onTap]；
 * - 按住不动或上下一拖 = 边滑边看，手指每到一处来 [onScrub]（可以滑出带外），松手来 [onRelease]；
 *   不管怎么收场（松手、被系统收走）最后都来 [onEnd]；
 * - 先往横向动的不管，手指事件不吃：系统返回手势照常。
 */
internal suspend fun PointerInputScope.railGestures(
    onPress: (Float) -> Unit,
    onTap: () -> Unit,
    onScrub: (Float) -> Unit,
    onRelease: () -> Unit,
    onEnd: () -> Unit,
) = awaitEachGesture {
    val down = awaitFirstDown()
    onPress(down.position.y)
    when (val start = withTimeoutOrNull(RAIL_HOLD_MILLIS) { decide(down) } ?: Start.Scrub(down)) {
        is Start.Tap -> {
            start.change.consume()
            onTap()
        }
        is Start.Scrub -> try {
            if (follow(start.change, onScrub)) onRelease()
        } finally {
            onEnd()
        }
        Start.Ignore -> Unit
    }
}

private sealed interface Start {
    data class Tap(val change: PointerInputChange) : Start

    data class Scrub(val change: PointerInputChange) : Start

    data object Ignore : Start
}

/** 手指落下之后是哪一种：抬起（点）、上下拖（看）、横着走或被别人拿走（不管）。 */
private suspend fun AwaitPointerEventScope.decide(down: PointerInputChange): Start {
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id }
        if (change == null || change.isConsumed) return Start.Ignore
        if (!change.pressed) return Start.Tap(change)
        val moved = change.position - down.position
        if (moved.getDistance() > viewConfiguration.touchSlop) {
            return if (abs(moved.y) > abs(moved.x)) Start.Scrub(change) else Start.Ignore
        }
    }
}

/** 跟着手指直到抬起（回 true）或被系统收走（回 false）；这期间的事件都吃掉。 */
private suspend fun AwaitPointerEventScope.follow(first: PointerInputChange, onScrub: (Float) -> Unit): Boolean {
    var change = first
    while (true) {
        onScrub(change.position.y)
        change.consume()
        val next = awaitPointerEvent().changes.firstOrNull { it.id == first.id }
        if (next == null || next.isConsumed) return false
        if (!next.pressed) {
            next.consume()
            return true
        }
        change = next
    }
}
