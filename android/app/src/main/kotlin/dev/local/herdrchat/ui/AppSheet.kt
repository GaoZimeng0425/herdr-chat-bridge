package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ColumnScope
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
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/**
 * 底部抽屉标准件（DESIGN.md `app-sheet`）：下滑 / 点遮罩 / 返回键关。[dismissible] 为假时三样都关不掉。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AppSheet(onDismiss: () -> Unit, dismissible: Boolean = true, content: @Composable ColumnScope.() -> Unit) {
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
        content = content,
    )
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
