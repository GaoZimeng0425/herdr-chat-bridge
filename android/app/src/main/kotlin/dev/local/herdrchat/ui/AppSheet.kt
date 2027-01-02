package dev.local.herdrchat.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.dokar.sheets.BottomSheetValue
import com.dokar.sheets.CoreBottomSheet
import com.dokar.sheets.CoreBottomSheetDefaults
import com.dokar.sheets.CoreBottomSheetDragHandle
import com.dokar.sheets.rememberBottomSheetState
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** 高抽屉的高度：占状态栏以下的几成。 */
internal const val TALL_SHEET = 0.85f

/**
 * 底部抽屉标准件（DESIGN.md `app-sheet`）：开源库 dokar3/sheets 套上本 app 的配色与圆角，手势、动画、遮罩都是库自带的。
 * [height] = 固定展示多高（占状态栏以下的几成）；null = 照内容高。[dismissible] 为假时下滑、点遮罩、返回键都关不掉。
 */
@Composable
fun AppSheet(
    onDismiss: () -> Unit,
    height: Float? = null,
    dismissible: Boolean = true,
    content: @Composable ColumnScope.() -> Unit,
) {
    val dismissed by rememberUpdatedState(onDismiss)
    val state = rememberBottomSheetState(confirmValueChange = { it != BottomSheetValue.Collapsed || dismissible })
    LaunchedEffect(state) {
        launch { state.expand() }
        snapshotFlow { state.visible }.first { it }
        snapshotFlow { state.visible }.first { !it }
        dismissed()
    }
    CoreBottomSheet(
        state = state,
        modifier = (if (height != null) Modifier.fillMaxHeight(height) else Modifier).widthIn(max = S.sheetMaxWidth),
        skipPeeked = true,
        shape = S.confirmPanelTop,
        backgroundColor = C.Sheet,
        behaviors = CoreBottomSheetDefaults.dialogSheetBehaviors(
            collapseOnBackPress = dismissible,
            collapseOnClickOutside = dismissible,
            navigationBarColor = C.Sheet,
        ),
        showAboveKeyboard = true,
        dragHandle = { CoreBottomSheetDragHandle(color = C.T3, barWidth = S.sheetGrabWidth, barHeight = S.sheetGrabHeight) },
    ) {
        Column(Modifier.fillMaxWidth(), content = content)
    }
}

/** 定高抽屉里的一页：[header] 与 [footer]（底部按钮）固定，只有中间的 [body] 在滚。 */
@Composable
internal fun SheetFrame(
    header: @Composable () -> Unit,
    footer: @Composable () -> Unit,
    body: @Composable BoxScope.() -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        header()
        Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 18.dp), content = body)
        Box(Modifier.padding(start = 18.dp, top = 14.dp, end = 18.dp, bottom = 22.dp)) { footer() }
    }
}
