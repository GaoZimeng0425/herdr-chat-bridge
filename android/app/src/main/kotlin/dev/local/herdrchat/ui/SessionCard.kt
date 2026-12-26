package dev.local.herdrchat.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.ContextTone
import dev.local.herdrchat.chat.ContextUsage
import dev.local.herdrchat.chat.SessionCardItem
import dev.local.herdrchat.chat.StatusMark
import dev.local.herdrchat.chat.contextUsageFor
import dev.local.herdrchat.chat.formatCardMeta
import dev.local.herdrchat.chat.formatToolsCount
import dev.local.herdrchat.chat.formatWhere
import dev.local.herdrchat.chat.statusMarkFor
import dev.local.herdrchat.chat.whereSpace
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import kotlin.math.roundToInt

/**
 * 会话卡片 v2（Inbox / 空间详情 / pad 左列共用，session-card-v2）：
 * - 左：36dp 空间首字母头像（空间身份色，不再挂点）
 * - 中：第一行 title / 第二行「空间 / tab」（纯数字显 #N）/ 第三行深灰小字「分支 · 模型 · effort」/
 *   单层子会话行（圆角竖折连线，每行独立可点）——全部单行省略、绝不折行
 * - 右：相对时间 / 四态状态标记（未读由绿点表达，无状态短字）/ 浅橘圆形 tools 角标
 * - 底：贴边 3dp 上下文用量进度条（裁进 16dp 卡片圆角；窗口为 0 不显示）
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SessionCard(
    item: SessionCardItem,
    onOpen: (Agent) -> Unit,
    modifier: Modifier = Modifier,
) {
    val agent = item.agent
    val menu = LocalSessionMenu.current
    val spacePrefix = whereSpace(agent.where)
    val whereText = formatWhere(agent.where)
    val metaText = formatCardMeta(agent.branch, agent.model, agent.effort)
    val timeText = relTime(agent.stateSince)
    val toolsText = formatToolsCount(agent.tools)
    val usage = contextUsageFor(agent.contextUsedTokens, agent.contextWindowTokens)

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp)
            .clip(S.rowCard) // 总规矩 7：按压反馈与底部 3dp 进度条都裁进 16dp 圆角
            .background(C.Surf, S.rowCard),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .combinedClickable(
                    onClick = { onOpen(agent) },
                    onLongClickLabel = if (menu != null) "置顶或关闭" else null,
                    // 子会话里的普通程序既置不了顶、也没有自己的标签页
                    onLongClick = menu?.takeIf { agent.isAgent }?.let { open -> { open(agent) } },
                )
                .padding(
                    start = cardInnerPadding,
                    end = cardInnerPadding,
                    top = 10.dp,
                    bottom = if (item.children.isEmpty()) 10.dp else 6.dp,
                ),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(cardInlineGap),
        ) {
            // 左栏：空间头像（不挂点；认得出的 agent 右下角叠小角标）
            SpaceAvatar(spacePrefix, Modifier.padding(top = 2.dp), app = agent.app)

            // 中栏：三行文字（全部单行截断）
            Column(Modifier.weight(1f)) {
                Text(
                    agent.title.ifBlank { agent.cwd.ifBlank { agent.terminal } },
                    fontSize = 14.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = C.T1,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (whereText.isNotEmpty()) {
                    Text(
                        whereText,
                        fontSize = 12.sp,
                        color = C.T2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 3.dp),
                    )
                }
                if (metaText.isNotEmpty()) {
                    Text(
                        metaText,
                        fontSize = 11.sp,
                        color = C.T3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 3.dp),
                    )
                }
            }

            // 右栏：相对时间 / 状态标记 / tools 角标（左留 8dp：中栏省略号不贴时间）
            Column(
                horizontalAlignment = Alignment.End,
                verticalArrangement = Arrangement.spacedBy(5.dp),
                modifier = Modifier.padding(top = 2.dp, start = 8.dp),
            ) {
                if (timeText.isNotEmpty()) {
                    Text(
                        timeText,
                        fontSize = 11.sp,
                        color = C.T3,
                        maxLines = 1,
                    )
                }
                StatusMarkView(statusMarkFor(agent), compact = false)
                if (toolsText != null) {
                    ToolsBadge(toolsText)
                }
            }
        }

        // 子会话区与父卡主区同级：每行整宽（含连线缩进区）独立点击，避免点连线区误开父会话；
        // 起点对齐中栏 = 由主区的横向结构推导
        if (item.children.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = childBlockStart, end = cardInnerPadding, bottom = 10.dp),
            ) {
                item.children.forEachIndexed { idx, child ->
                    ChildSessionRow(
                        child = child,
                        isLast = idx == item.children.lastIndex,
                        onClick = { onOpen(child) },
                    )
                }
            }
        }

        if (usage != null) {
            ContextUsageBar(usage)
        }
    }
}

/** 子会话行：外层画圆角竖折连线（不裁断上下衔接），内层整宽独立点击（裁进 S.childRow）。 */
@Composable
private fun ChildSessionRow(
    child: Agent,
    isLast: Boolean,
    onClick: () -> Unit,
) {
    val connectorColor = C.ChildConnector
    val strokeWidth = S.childConnectorStroke
    val cornerRadius = S.childConnectorRadius

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .drawBehind {
                val x = 5.dp.toPx()
                val midY = size.height / 2f
                val r = cornerRadius.toPx().coerceAtMost(midY)
                val endX = x + 9.dp.toPx()
                val stroke = Stroke(width = strokeWidth.toPx(), cap = StrokeCap.Butt)

                // 上半垂直段 + 圆角折向右（连接父行/上一子行）
                val branch = Path().apply {
                    moveTo(x, -4.dp.toPx())
                    lineTo(x, midY - r)
                    quadraticTo(x, midY, x + r, midY)
                    lineTo(endX, midY)
                }
                drawPath(branch, color = connectorColor, style = stroke)

                // 非末行继续向下延伸竖线，衔接下一个子会话行
                if (!isLast) {
                    drawLine(
                        color = connectorColor,
                        start = Offset(x, midY - r),
                        end = Offset(x, size.height + 2.dp.toPx()),
                        strokeWidth = strokeWidth.toPx(),
                    )
                }
            },
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(S.childRow) // 总规矩 7：子会话行整宽独立点击裁形
                .clickable(onClick = onClick)
                .padding(start = S.childRowIndent, end = 2.dp, top = 3.dp, bottom = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Icon(
                imageVector = if (child.isAgent) HerdrIcons.SubAgent else HerdrIcons.SubProgram,
                contentDescription = if (child.isAgent) "子会话" else "终端程序",
                tint = C.T3,
                modifier = Modifier.size(12.dp),
            )
            Text(
                child.title.ifBlank { child.terminal },
                fontSize = 12.sp,
                lineHeight = 16.sp,
                style = LocalTextStyle.current.copy(lineHeightStyle = tightSingleLine),
                color = C.T2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            StatusMarkView(statusMarkFor(child), compact = true)
        }
    }
}

/** 单行小字的紧致行高：首末行的行高余量裁掉、字形居中——行高不随回退字体的行距漂移。 */
private val tightSingleLine = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.Both)

/** 父卡主区的横向结构（DESIGN.md spacing：row-inner / avatar / gap-inline）。子会话区的起点由它推导，改间距不会漂移。 */
private val cardInnerPadding = 12.dp
private val cardAvatarSize = 36.dp
private val cardInlineGap = 13.dp
private val childBlockStart = cardInnerPadding + cardAvatarSize + cardInlineGap

/** 四态状态标记（同一尺寸）：需要你红实心点 / 回复中黄圆环 / 完成未读绿实心点 / 其余灰圆环。 */
@Composable
fun StatusMarkView(mark: StatusMark, compact: Boolean = false) {
    val slot = if (compact) 9.dp else S.statusIndicatorBox
    val label = when (mark) {
        StatusMark.NeedsYou -> "需要你"
        StatusMark.Working -> "回复中"
        StatusMark.DoneUnread -> "未读"
        StatusMark.Quiet -> "空闲"
    }
    Box(
        modifier = Modifier
            .size(slot)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.size(slot)) {
            // 四态同一外径（2026-12-02 用户拍板）：实心点与圆环外沿对齐
            val d = (if (compact) 6.5.dp else 8.dp).toPx()
            val stroke = (if (compact) 1.25.dp else 1.5.dp).toPx()
            when (mark) {
                StatusMark.NeedsYou -> drawCircle(color = C.Err, radius = d / 2f)
                StatusMark.DoneUnread -> drawCircle(color = C.Ok, radius = d / 2f)
                StatusMark.Working -> drawCircle(color = C.Warn, radius = (d - stroke) / 2f, style = Stroke(width = stroke))
                StatusMark.Quiet -> drawCircle(color = C.T3, radius = (d - stroke) / 2f, style = Stroke(width = stroke))
            }
        }
    }
}

/** 浅橘圆形 tools 角标：只有数字（>99 为 99+），专用色非状态色。 */
@Composable
fun ToolsBadge(text: String) {
    Box(
        modifier = Modifier
            .defaultMinSize(minWidth = S.toolsBadgeMin, minHeight = S.toolsBadgeMin)
            .background(C.ToolsBadgeBg, CircleShape)
            .padding(horizontal = 5.dp)
            .semantics { contentDescription = "并行工具 $text" },
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text,
            fontSize = 10.5.sp,
            lineHeight = 12.sp,
            fontWeight = FontWeight.SemiBold,
            style = LocalTextStyle.current.copy(lineHeightStyle = tightSingleLine),
            color = C.ToolsBadgeFg,
            maxLines = 1,
        )
    }
}

/** 卡片底部贴边 3dp 上下文用量进度条：按用量上色（绿/黄/红），由外层卡片 clip 裁进底圆角。 */
@Composable
private fun ContextUsageBar(usage: ContextUsage) {
    // 读屏念出用量（「上下文已用 N%」）；没有窗口（usage 为 null）时整条不出现
    val percent = (usage.ratio * 100).roundToInt()
    UsageBar(
        usage.ratio,
        usage.tone,
        Modifier
            .fillMaxWidth()
            .height(S.contextBarHeight)
            .semantics { contentDescription = "上下文已用 $percent%" },
    )
}

/** 用量分档的颜色（上下文进度条与账户用量小条 / 用量页共用）：绿 / 黄 / 红。 */
internal fun ContextTone.color(): Color = when (this) {
    ContextTone.Low -> C.Ok
    ContextTone.Medium -> C.Warn
    ContextTone.High -> C.Err
}
