package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionMenu
import dev.local.herdrchat.chat.closeTabLines
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.TabInfo
import dev.local.herdrchat.net.TabTerminal
import dev.local.herdrchat.ui.chat.SheetGrab
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/** 长按会话卡片开面板；null = 这里不提供（预览、测试），长按没反应。 */
val LocalSessionMenu = compositionLocalOf<((Agent) -> Unit)?> { null }

/** 长按会话卡片的面板（DESIGN.md session-action-sheet）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionActionSheet(
    menu: SessionMenu?,
    agents: List<Agent>,
    onPin: (terminal: String, pinned: Boolean) -> Unit,
    onAskClose: (terminal: String) -> Unit,
    onConfirmClose: () -> Unit,
    onDismiss: () -> Unit,
) {
    if (menu == null) return
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = S.confirmPanelTop,
        containerColor = C.Sheet,
        dragHandle = { SheetGrab() },
    ) {
        SessionActionContent(menu, agents, onPin, onAskClose, onConfirmClose, onDismiss)
    }
}

@Composable
internal fun SessionActionContent(
    menu: SessionMenu,
    agents: List<Agent>,
    onPin: (terminal: String, pinned: Boolean) -> Unit,
    onAskClose: (terminal: String) -> Unit,
    onConfirmClose: () -> Unit,
    onDismiss: () -> Unit,
) {
    val agent = agents.firstOrNull { it.terminal == menu.terminal }
    fun titleOf(terminal: String) = agents.firstOrNull { it.terminal == terminal }?.title
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 12.dp).navigationBarsPadding()) {
        Text(
            if (menu is SessionMenu.Confirm) "关闭标签页？" else titleOf(menu.terminal)?.ifBlank { null } ?: menu.terminal,
            fontSize = 14.5.sp,
            fontWeight = FontWeight.Medium,
            color = C.T1,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp),
        )
        when (menu) {
            is SessionMenu.Actions -> {
                val pinned = agent?.pinned == true
                ActionRow(if (pinned) "取消置顶" else "置顶") { onPin(menu.terminal, !pinned) }
                ActionRow("关闭标签页") { onAskClose(menu.terminal) }
            }
            is SessionMenu.Looking -> TabSkeleton()
            is SessionMenu.Confirm -> {
                closeTabLines(menu.tab, ::titleOf).forEach { line ->
                    Text(
                        line,
                        fontSize = 13.sp,
                        color = C.T2,
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 2.dp),
                    )
                }
                // 两键同确认卡：等宽玻璃胶囊，动手的那个字色 tint（总规矩 4、5：不用状态色）；关的途中键留在原地、写「正在关…」
                Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                    if (menu.closing) {
                        ConfirmChoice("正在关…", C.T2, Modifier.weight(1f), enabled = false, shimmer = true) {}
                    } else {
                        ConfirmChoice("取消", C.T1, Modifier.weight(1f), onClick = onDismiss)
                        ConfirmChoice("关闭", C.Tint, Modifier.weight(1f), onClick = onConfirmClose)
                    }
                }
            }
        }
    }
}

/** 正在问标签页里有什么时的骨架：几行说明 + 两个键，位置同确认态（说明最少三行）。 */
@Composable
private fun TabSkeleton() {
    SkeletonArea("正在看这个标签页里有什么…", Modifier.fillMaxWidth()) {
        listOf(0.72f, 0.56f, 0.34f).forEach {
            SkeletonText(Modifier.padding(horizontal = 12.dp, vertical = 2.dp).fillMaxWidth(it), raised = true)
        }
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(9.dp)) {
            // 键高同 ConfirmChoice：上下内距 12 + 一行字
            repeat(2) { SkeletonBar(Modifier.weight(1f), height = lineHeight() + 24.dp, raised = true) }
        }
    }
}

@Composable
private fun ActionRow(label: String, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 14.5.sp,
        color = C.T1,
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = 6.dp)
            .pillGlass(S.confirmChoice) // 选项 = 玻璃胶囊（总规矩 4），自带裁形
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 14.dp),
    )
}

private val previewAgents = listOf(Agent(terminal = "t1", title = "整理演示数据", state = "working"))

@Preview(widthDp = 360)
@Composable
internal fun SessionActionMenuPreview() = sheetPreview(SessionMenu.Actions("t1"))

private val previewTab = TabInfo(
    tab = "tb1",
    tabName = "2",
    spaceName = "演示项目",
    terminals = listOf(TabTerminal("t1", "claude-code", "working"), TabTerminal("t2")),
    subAgents = 1,
    closesSpace = true,
)

@Composable
private fun sheetPreview(menu: SessionMenu) {
    HerdrTheme {
        Column(Modifier.background(C.Sheet).padding(top = 16.dp)) {
            SessionActionContent(menu, previewAgents, { _, _ -> }, {}, {}, {})
        }
    }
}

@Preview(widthDp = 360)
@Composable
internal fun SessionCloseConfirmPreview() = sheetPreview(SessionMenu.Confirm("t1", previewTab))

/** 正在问标签页里有什么（骨架）与正在关（键写「正在关…」）。 */
@Preview(widthDp = 360)
@Composable
internal fun SessionCloseLookingPreview() = sheetPreview(SessionMenu.Looking("t1"))

@Preview(widthDp = 360)
@Composable
internal fun SessionClosingPreview() = sheetPreview(SessionMenu.Confirm("t1", previewTab, closing = true))
