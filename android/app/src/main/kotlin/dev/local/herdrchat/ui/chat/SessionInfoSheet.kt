package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.InfoRow
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/**
 * 会话信息抽屉（session-info 02，DESIGN.md session-info-sheet）：点会话页头部弹出；下滑 / 点遮罩 / 返回键关。
 * 行由纯函数 sessionInfoRows 给出，这里只负责画。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionInfoSheet(rows: List<InfoRow>, onDismiss: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = S.confirmPanelTop,
        containerColor = C.Sheet,
        dragHandle = { SheetGrab() },
    ) {
        SessionInfoContent(rows)
    }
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

/** 抽屉正文：标题 + 逐行键值（不加分割线）。 */
@Composable
fun SessionInfoContent(rows: List<InfoRow>, modifier: Modifier = Modifier) {
    Column(
        modifier
            .fillMaxWidth()
            .testTag(SESSION_INFO_TAG)
            .padding(start = 18.dp, end = 18.dp, bottom = 22.dp),
    ) {
        Text("会话信息", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
        Column(Modifier.padding(top = 6.dp)) {
            rows.forEach { InfoLine(it) }
        }
    }
}

@Composable
private fun InfoLine(row: InfoRow) {
    // 只有技能一行可折到 3 行（技能多时整列看得全）；其余单行省略
    val maxLines = if (row.label == SKILLS_LABEL) 3 else 1
    Row(
        Modifier.fillMaxWidth().padding(vertical = S.infoRowV),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Text(row.label, fontSize = 13.sp, color = C.T2, maxLines = 1)
        Text(
            row.value,
            fontSize = 13.sp,
            color = if (row.danger) C.Err else C.T1,
            textAlign = TextAlign.End,
            maxLines = maxLines,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
}

const val SESSION_INFO_TAG = "session-info-sheet"
private const val SKILLS_LABEL = "用过的技能"

// —— Roborazzi 基线：全项（含跳过确认标红、技能折行）与只有 Agent 那几项 ——

@Composable
private fun sessionInfoPreview(rows: List<InfoRow>) {
    HerdrTheme {
        SessionInfoContent(rows, Modifier.background(C.Sheet, S.confirmPanelTop).padding(top = 16.dp))
    }
}

@Preview(widthDp = 390)
@Composable
internal fun SessionInfoFull() = sessionInfoPreview(
    listOf(
        InfoRow("模型", "opus-5-5 · medium"),
        InfoRow("分支", "feature/si-02-session-info-sheet"),
        InfoRow("上下文", "73%（730k / 1M）"),
        InfoRow("会话时长", "27 小时 35 分"),
        InfoRow("缓存命中", "98.5%"),
        InfoRow("权限模式", "跳过所有确认", danger = true),
        InfoRow("后台", "1 个在跑"),
        InfoRow("用过的技能", "tdd · diagnosing-bugs · grilling · code-review · writing-for-agents · to-spec · domain-modeling"),
    ),
)

@Preview(widthDp = 390)
@Composable
internal fun SessionInfoAgentOnly() = sessionInfoPreview(
    listOf(
        InfoRow("模型", "sonnet-5-5 · low"),
        InfoRow("上下文", "18%（180k / 1M）"),
    ),
)
