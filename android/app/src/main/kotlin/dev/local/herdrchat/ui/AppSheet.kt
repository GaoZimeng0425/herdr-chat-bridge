package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** 高抽屉的高度：占状态栏以下的几成。 */
internal const val TALL_SHEET = 0.85f

/**
 * 底部抽屉标准件（DESIGN.md `app-sheet`）：下滑 / 点遮罩 / 返回键关。[dismissible] 为假时三样都关不掉。
 * [height] = 固定展示多高（占状态栏以下的几成），内容多少都不变；null = 照内容高。要滚的内容用 [SheetFrame] 摆。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppSheet(
    onDismiss: () -> Unit,
    height: Float? = null,
    dismissible: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    val canHide by rememberUpdatedState(dismissible)
    // 记住同一个函数：它是抽屉状态的 key，换了会把抽屉重置回没打开
    val confirm = remember { { value: SheetValue -> value != SheetValue.Hidden || canHide } }
    ModalBottomSheet(
        // 返回键被 confirmValueChange 拒了也照样回调，这里再拦一道
        onDismissRequest = { if (canHide) onDismiss() },
        // 让出状态栏要放在抽屉外面：放里面的话，M3 会边拖边收掉这段留白，标题不动、底部的键先被推出屏幕。
        // 用 statusBarsPadding：它在抽屉自己的窗口里取高度，在这里直接读 WindowInsets 拿到的是主窗口的
        modifier = Modifier.statusBarsPadding(),
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true, confirmValueChange = confirm),
        shape = S.confirmPanelTop,
        containerColor = C.Sheet,
        dragHandle = { SheetGrab() },
    ) {
        Column(if (height != null) Modifier.fillMaxHeight(height) else Modifier, content = content)
    }
}

/**
 * 定高抽屉里的一页：[header] 与 [footer]（底部按钮）连同把手是一整块，拖它们整个抽屉一起走；
 * 只有中间的 [body] 在滚。[list] = body 里那个列表的滚动状态：它有得滚时，滚到头也不带动抽屉。
 */
@Composable
internal fun SheetFrame(
    list: ScrollableState,
    header: @Composable () -> Unit,
    footer: @Composable () -> Unit,
    body: @Composable BoxScope.() -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        header()
        Box(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .nestedScroll(remember(list) { KeepScrollInside(list) })
                .padding(horizontal = 18.dp),
            content = body,
        )
        Box(Modifier.padding(start = 18.dp, top = 14.dp, end = 18.dp, bottom = 22.dp)) { footer() }
    }
}

/** 列表滚到头剩下的位移不交给抽屉。内容不够滚时不拦：那时拖中间等于拖抽屉。 */
private class KeepScrollInside(private val list: ScrollableState) : NestedScrollConnection {
    private val scrolls get() = list.canScrollForward || list.canScrollBackward

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
        if (scrolls) available else Offset.Zero

    override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity =
        if (scrolls) available else Velocity.Zero
}

/** 抽屉顶端把手（spacing.sheet-grab）。 */
@Composable
private fun SheetGrab() {
    Box(
        Modifier
            .padding(top = 10.dp, bottom = 12.dp)
            .size(S.sheetGrabWidth, S.sheetGrabHeight)
            .background(C.T3, CircleShape),
    )
}
