package dev.local.herdrchat.ui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import com.composables.core.BottomSheet
import com.composables.core.SheetDetent
import com.composables.core.rememberBottomSheetState
import com.composeunstyled.Modal
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** 高抽屉的高度：占状态栏以下的几成。 */
internal const val TALL_SHEET = 0.85f

/**
 * 底部抽屉标准件（DESIGN.md `app-sheet`）：下滑 / 点遮罩 / 返回键关。[dismissible] 为假时三样都关不掉。
 * [height] = 固定展示多高（占状态栏以下的几成），内容多少都不变；null = 照内容高。要滚的内容用 [SheetFrame] 摆。
 *
 * 拖动用开源的 Compose Unstyled，不用 M3 的 ModalBottomSheet：M3 松手时不认往上甩，离开原位 56dp 就关，改不了。
 * 它自带的 ModalBottomSheet 外壳也不用：返回键会绕过 [dismissible]，点了就立刻回调、看不到收起的过程。
 */
@Composable
fun AppSheet(
    onDismiss: () -> Unit,
    height: Float? = null,
    dismissible: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    val canHide by rememberUpdatedState(dismissible)
    val dismissed by rememberUpdatedState(onDismiss)
    Modal {
        val scope = rememberCoroutineScope()
        val state = rememberBottomSheetState(
            initialDetent = SheetDetent.Hidden,
            animationSpec = spring(Spring.DampingRatioNoBouncy, Spring.StiffnessMediumLow, visibilityThreshold = 1f),
            // 松手时在甩就听甩的方向；没甩才看位置，过半才关
            positionalThreshold = { distance -> distance / 2 },
            confirmDetentChange = { it != SheetDetent.Hidden || canHide },
        )
        val close: () -> Unit = { if (canHide) scope.launch { state.animateTo(SheetDetent.Hidden) } }
        val risen = { state.progress(SheetDetent.Hidden, SheetDetent.FullyExpanded) }
        // 转屏重建回来时抽屉已经是升起的
        var ready by remember { mutableStateOf(state.currentDetent != SheetDetent.Hidden) }
        LaunchedEffect(state) {
            if (!ready) {
                // 量好尺寸之前 progress 报 1；这时升起会没有动画、直接停在屏外
                snapshotFlow(risen).first { it < 1f }
                ready = true
                // 单开一个协程：打开途中被拖住或关掉，只取消这段动画
                launch { state.animateTo(SheetDetent.FullyExpanded) }
            }
            snapshotFlow { state.offset }.first { it >= 1f }
            // 看位置，不看 isIdle：升起途中碰一下，松手那一刻 isIdle 为真、currentDetent 也还是 Hidden
            snapshotFlow { state.currentDetent == SheetDetent.Hidden && state.offset < 1f }.first { it }
            dismissed()
        }
        BackHandler(onBack = close)
        Scrim(shown = { if (ready) risen() else 0f }, enabled = dismissible, onClick = close)
        BoxWithConstraints(Modifier.fillMaxSize().statusBarsPadding()) {
            // 高度按没有键盘时算，键盘弹出后放不下才变矮
            val fixed = if (height != null) Modifier.height(maxHeight * height) else Modifier
            Box(Modifier.fillMaxSize().imePadding()) {
                BottomSheet(
                    state = state,
                    modifier = Modifier.widthIn(max = S.sheetMaxWidth).fillMaxWidth().semantics { paneTitle = "抽屉" },
                    shape = S.confirmPanelTop,
                    backgroundColor = C.Sheet,
                ) {
                    Column(
                        fixed.fillMaxWidth().navigationBarsPadding(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        SheetGrab()
                        Column(Modifier.fillMaxWidth(), content = content)
                    }
                }
            }
        }
    }
}

/** 抽屉后面压暗的一层：深浅跟着抽屉升起多少走。 */
@Composable
private fun Scrim(shown: () -> Float, enabled: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .fillMaxSize()
            .pointerInput(onClick) { detectTapGestures { onClick() } }
            .semantics {
                if (enabled) {
                    contentDescription = "关闭面板"
                    onClick {
                        onClick()
                        true
                    }
                }
            }
            .drawBehind { drawRect(Color.Black, alpha = SCRIM_ALPHA * shown().coerceIn(0f, 1f)) },
    )
}

private const val SCRIM_ALPHA = 0.32f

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

/**
 * 列表滚到顶后手指再往下拉的位移不交给抽屉。内容不够滚时不拦：那时拖中间等于拖抽屉。
 * 惯性的位移不能收：收了列表以为还在滚，到头后空跑，紧接着的点击会被当成「按停」吞掉。
 */
private class KeepScrollInside(private val list: ScrollableState) : NestedScrollConnection {
    private val scrolls get() = list.canScrollForward || list.canScrollBackward

    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset =
        if (scrolls && source == NestedScrollSource.UserInput && available.y > 0f) available else Offset.Zero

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
