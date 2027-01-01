package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionActivity
import dev.local.herdrchat.chat.statusMarkFor
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.StatusMarkView
import dev.local.herdrchat.ui.pillGlass
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/**
 * 活动 pill（DESIGN.md `activity-pill`，moshi-parity 07）：会话页头部标题右边的一颗玻璃胶囊——机器人图形 + 在跑的数
 * （子代理与后台命令），点开列这条会话名下的子会话与后台命令（[ActivitySheet]）。有在跑的事才出（`activityFor`）。
 */
@Composable
internal fun ActivityPill(count: Int, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .padding(start = 6.dp)
            .pillGlass()
            .clickable(onClickLabel = "在跑的事", onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Icon(HerdrIcons.ToolAgent, contentDescription = null, tint = C.T2, modifier = Modifier.size(14.dp))
        Text("$count", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
    }
}

/**
 * 「在跑的事」面板（moshi-parity 07，对标 Moshi 的 Agents and shells 面板）：承载与外形同 `session-info-sheet`
 * （M3 ModalBottomSheet + Sheet 底 + confirm-panel-top + sheet-grab），标题「在跑的事」。先列直接子会话——每行
 * 子会话类型图标（agent = 机器人 / 普通程序 = 终端）+ 名 + 四态状态标记，整行可点、点了打开那条会话并收起面板
 * （agent 进会话页，普通程序进只读终端画面，同列表卡片的分法）；子会话之外 bridge 还报着在跑的数时，末行
 * 「另有 N 个后台命令在跑」（命令本身协议里没有逐条，只给计数）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ActivitySheet(activity: SessionActivity, onOpenChild: (Agent) -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = S.confirmPanelTop,
        containerColor = C.Sheet,
        dragHandle = { SheetGrab() },
    ) {
        ActivityContent(activity, onOpenChild)
    }
}

/** 面板正文：标题 + 子会话行 + 后台命令行（不加分割线，总规矩 3）。 */
@Composable
internal fun ActivityContent(activity: SessionActivity, onOpenChild: (Agent) -> Unit, modifier: Modifier = Modifier) {
    Column(
        modifier
            .fillMaxWidth()
            .padding(start = 18.dp, end = 18.dp, bottom = 22.dp),
    ) {
        Text("在跑的事", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
        Column(Modifier.padding(top = 6.dp)) {
            activity.children.forEach { child ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(S.childRow) // 总规矩 7：整行可点裁形
                        .clickable(onClickLabel = "打开${child.title.ifBlank { child.terminal }}") { onOpenChild(child) }
                        .padding(horizontal = 8.dp, vertical = S.infoRowV),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        imageVector = if (child.isAgent) HerdrIcons.SubAgent else HerdrIcons.SubProgram,
                        contentDescription = if (child.isAgent) "子会话" else "终端程序",
                        tint = C.T3,
                        modifier = Modifier.size(14.dp),
                    )
                    Spacer(Modifier.width(10.dp))
                    Text(
                        child.title.ifBlank { child.terminal },
                        fontSize = 13.sp,
                        color = C.T1,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    StatusMarkView(statusMarkFor(child), compact = true)
                }
            }
            if (activity.backgroundCommands > 0) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = S.infoRowV),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(HerdrIcons.ToolCommand, contentDescription = null, tint = C.T3, modifier = Modifier.size(14.dp))
                    Spacer(Modifier.width(10.dp))
                    Text("另有 ${activity.backgroundCommands} 个后台命令在跑", fontSize = 13.sp, color = C.T2, maxLines = 1)
                }
            }
        }
    }
}

// —— Roborazzi 基线：有子会话 + 后台命令 ——

@Preview(widthDp = 600)
@Composable
internal fun ActivityContent600() {
    HerdrTheme {
        ActivityContent(
            SessionActivity(
                children = listOf(
                    Agent(terminal = "c1", title = "查签名体系", state = "working", isAgent = true),
                    Agent(terminal = "c2", title = "跑测试", state = "done", isAgent = true),
                    Agent(terminal = "c3", title = "vite dev", isAgent = false),
                ),
                backgroundCommands = 2,
            ),
            onOpenChild = {},
            modifier = Modifier.background(C.Sheet),
        )
    }
}
