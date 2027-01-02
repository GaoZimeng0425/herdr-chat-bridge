package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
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
import dev.local.herdrchat.chat.sessionInfoRows
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.SessionInfo
import dev.local.herdrchat.ui.CardAction
import dev.local.herdrchat.ui.ErrorCard
import dev.local.herdrchat.ui.SkeletonArea
import dev.local.herdrchat.ui.SkeletonText
import dev.local.herdrchat.ui.rememberTickingNow
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.CancellationException

/**
 * 会话信息抽屉连同它的取数（session-info 02）：[open] 时弹出；打开那一刻取一次 bridge 那几项，开着时这条会话的
 * turn / 状态变了（Watch 推来的 [agent] 变化）再取一次，关着不取、无定时器。取失败时手上有上一次的结果就
 * 留着，一次都没取到过就在 Agent 那几行下面出报错卡。[load] 为 null = 只显示 Agent 那几行。
 */
@Composable
fun SessionInfoDrawer(
    open: Boolean,
    agent: Agent?,
    load: (suspend (terminal: String) -> SessionInfo)?,
    onDismiss: () -> Unit,
) {
    var info by remember(agent?.terminal) { mutableStateOf<SessionInfo?>(null) }
    // 头一次取还没有结果：bridge 那几行先摆骨架
    var pending by remember(agent?.terminal) { mutableStateOf(load != null) }
    var attempt by remember(agent?.terminal) { mutableIntStateOf(0) }
    LaunchedEffect(open, attempt) {
        // 上回没取到，这回重新打开或点了重试：再等一次
        if (open && info == null) pending = load != null
    }
    LaunchedEffect(open, attempt, agent?.terminal, agent?.turn, agent?.state) {
        val terminal = agent?.terminal
        if (open && terminal != null && load != null) {
            try {
                info = load(terminal)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // 保持已有显示；失败原因由取数方记日志
            }
            pending = false
        }
    }
    if (open && agent != null) {
        // 开着时跟着本地钟走：会话时长往前走，缓存到点自己翻成「已过期」
        val nowMs = rememberTickingNow(INFO_CLOCK_MS, System::currentTimeMillis)
        SessionInfoSheet(
            rows = sessionInfoRows(agent, info, nowMs),
            pending = pending,
            onRetry = if (load != null && !pending && info == null) ({ attempt++ }) else null,
            onDismiss = onDismiss,
        )
    }
}

/**
 * 会话信息抽屉（session-info 02，DESIGN.md session-info-sheet）：点会话页头部弹出；下滑 / 点遮罩 / 返回键关。
 * 行由纯函数 sessionInfoRows 给出，这里只负责画。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SessionInfoSheet(rows: List<InfoRow>, pending: Boolean, onRetry: (() -> Unit)?, onDismiss: () -> Unit) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        shape = S.confirmPanelTop,
        containerColor = C.Sheet,
        dragHandle = { SheetGrab() },
    ) {
        SessionInfoContent(rows, pending = pending, onRetry = onRetry)
    }
}

/** 抽屉顶端把手（spacing.sheet-grab）：会话信息抽屉与新建会话面板共用。 */
@Composable
internal fun SheetGrab() {
    Box(
        Modifier
            .padding(top = 10.dp, bottom = 12.dp)
            .size(S.sheetGrabWidth, S.sheetGrabHeight)
            .background(C.T3, CircleShape),
    )
}

/** 抽屉正文：标题 + 逐行键值（不加分割线）；[pending] = bridge 那几行还在取，先接几行骨架；[onRetry] 非空 = 没取到，接报错卡。 */
@Composable
fun SessionInfoContent(
    rows: List<InfoRow>,
    modifier: Modifier = Modifier,
    pending: Boolean = false,
    onRetry: (() -> Unit)? = null,
) {
    Column(
        modifier
            .fillMaxWidth()
            .testTag(SESSION_INFO_TAG)
            .padding(start = 18.dp, end = 18.dp, bottom = 22.dp),
    ) {
        Text("会话信息", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = C.T1)
        Column(Modifier.padding(top = 6.dp)) {
            rows.forEach { InfoLine(it) }
            if (pending) InfoSkeleton()
            if (onRetry != null) {
                ErrorCard("其余几项没取到", Modifier.padding(top = 8.dp), action = CardAction("重试", onRetry), compact = true)
            }
        }
    }
}

/** 还在取的几行：左标签右值各一条，行高同 [InfoLine]。 */
@Composable
private fun InfoSkeleton() {
    SkeletonArea("会话信息加载中…", Modifier.fillMaxWidth()) {
        InfoSkeletonValues.forEach { width ->
            Row(
                Modifier.fillMaxWidth().padding(vertical = S.infoRowV),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                SkeletonText(Modifier.width(52.dp), raised = true)
                SkeletonText(Modifier.width(width), raised = true)
            }
        }
    }
}

/** 各行的值占多宽（总 token / 会话时长 / 缓存命中 / 缓存到期 / 权限模式）。 */
private val InfoSkeletonValues = listOf(132.dp, 92.dp, 44.dp, 38.dp, 84.dp)

@Composable
private fun InfoLine(row: InfoRow) {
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
            maxLines = row.maxLines,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
}

const val SESSION_INFO_TAG = "session-info-sheet"

private const val INFO_CLOCK_MS = 30_000L

// —— Roborazzi 基线：全项（含跳过确认标红、技能折行）与只有 Agent 那几项 ——

@Composable
private fun sessionInfoPreview(rows: List<InfoRow>, pending: Boolean = false, onRetry: (() -> Unit)? = null) {
    HerdrTheme {
        SessionInfoContent(rows, Modifier.background(C.Sheet, S.confirmPanelTop).padding(top = 16.dp), pending, onRetry)
    }
}

@Preview(widthDp = 390)
@Composable
internal fun SessionInfoFull() = sessionInfoPreview(
    listOf(
        InfoRow("模型", "opus-5-5 · medium"),
        InfoRow("项目", "herdr-chat-bridge", maxLines = 2),
        InfoRow("分支", "feature/si-02-session-info-sheet", maxLines = 2),
        InfoRow("上下文", "73%（730k / 1M）"),
        InfoRow("总 token", "24.5M（输出 170k）"),
        InfoRow("压缩次数", "2 次"),
        InfoRow("会话时长", "27 小时 35 分"),
        InfoRow("缓存命中", "98.5%"),
        InfoRow("缓存到期", "17:38"),
        InfoRow("权限模式", "跳过所有确认", danger = true),
        InfoRow("后台", "1 个在跑"),
        InfoRow(
            "用过的技能",
            "tdd · diagnosing-bugs · grilling · code-review · writing-for-agents · to-spec · domain-modeling",
            maxLines = 3,
        ),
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

@Preview(widthDp = 390)
@Composable
internal fun SessionInfoPending() = sessionInfoPreview(
    listOf(
        InfoRow("模型", "sonnet-5-5 · low"),
        InfoRow("上下文", "18%（180k / 1M）"),
    ),
    pending = true,
)

@Preview(widthDp = 390)
@Composable
internal fun SessionInfoFailed() = sessionInfoPreview(
    listOf(
        InfoRow("模型", "sonnet-5-5 · low"),
        InfoRow("上下文", "18%（180k / 1M）"),
    ),
    onRetry = {},
)
