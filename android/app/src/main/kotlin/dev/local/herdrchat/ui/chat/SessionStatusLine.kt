package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionStatus
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.Tag
import dev.local.herdrchat.ui.UsageBar
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import kotlin.math.roundToInt

/**
 * 会话页头部的第二行（DESIGN.md `session-status-line`）：位置文字「项目目录 · 分支」· 模型（高亮小签）· effort ·
 * 上下文用量进度条 · 已用百分比 · 下箭头（[chevron]）。内容是纯函数 [dev.local.herdrchat.chat.sessionStatusFor]
 * 算好的 [SessionStatus]，缺哪项不显示哪项。
 *
 * 宽度分配（2026-12-20 用户定「顶部只有两行，其他放第二行」——一行里既要有位置文字、又要有进度条）：模型 / effort /
 * 百分比 / 箭头按内容定宽；位置文字最多用到「给进度条留下最小宽度」为止，超出单行省略；进度条吃掉余下全部宽度。
 * 两样都要伸缩，Row 的 weight 只能按比例分、分不匀，所以自己量。
 */
@Composable
fun SessionStatusLine(location: String, status: SessionStatus, chevron: Boolean, modifier: Modifier = Modifier) {
    val hasLocation = location.isNotEmpty()
    val hasModel = status.model.isNotEmpty()
    val hasEffort = status.effort.isNotEmpty()
    val usage = status.usage
    // 读屏在条上念「上下文已用 N%」；旁边写的百分比是同一个数——清掉它的语义，不重复念
    val percent = usage?.let { (it.ratio * 100).roundToInt() }
    SubcomposeLayout(modifier = modifier.padding(top = S.sessionStatusTop)) { constraints ->
        val gap = S.sessionStatusGap.roundToPx()

        // 没有哪一段时给它一个零尺寸的占位：subcompose 的内容为空时不出可放置物，后面 .first() 会抛。
        // 写全限定名：这个作用域里短名会撞上别的东西
        fun item(slot: Slot, shown: Boolean, within: Constraints, content: @Composable () -> Unit): Placeable =
            subcompose(slot) {
                if (shown) {
                    content()
                } else {
                    androidx.compose.foundation.layout.Spacer(Modifier.size(0.dp))
                }
            }.first().measure(within)

        val model = item(Slot.Model, hasModel, constraints) {
            Tag(status.model, Modifier.widthIn(max = S.sessionModelMax), highlight = true)
        }
        val effort = item(Slot.Effort, hasEffort, constraints) {
            Text(status.effort, fontSize = 11.sp, color = C.T2, maxLines = 1)
        }
        val percentText = item(Slot.Percent, percent != null, constraints) {
            Text("$percent%", fontSize = 11.sp, color = C.T2, maxLines = 1, modifier = Modifier.clearAndSetSemantics { })
        }
        val arrow = item(Slot.Chevron, chevron, constraints) {
            Icon(HerdrIcons.ExpandMore, contentDescription = null, tint = C.T3, modifier = Modifier.size(12.dp))
        }

        val shown = listOf(hasLocation, hasModel, hasEffort, usage != null, percent != null, chevron)
        val gaps = ((shown.count { it } - 1).coerceAtLeast(0)) * gap
        val fixedWidth = model.width + effort.width + percentText.width + arrow.width
        val barMin = S.sessionStatusBarMin.roundToPx()
        // 位置文字按内容定宽，但最多用到「给进度条留下最小宽度」为止
        val locationMax = (constraints.maxWidth - fixedWidth - gaps - barMin).coerceAtLeast(0)
        val locationText = item(Slot.Location, hasLocation, Constraints(maxWidth = locationMax)) {
            Text(
                location,
                fontSize = 12.sp,
                lineHeight = 16.sp,
                color = C.T2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        // 进度条吃掉余下全部宽度（没有读数时就没有这一段，不占位）
        val barWidth = if (usage == null) {
            0
        } else {
            (constraints.maxWidth - locationText.width - fixedWidth - gaps).coerceAtLeast(barMin)
        }
        val bar = item(Slot.Bar, usage != null, Constraints.fixed(barWidth, S.sessionStatusBarHeight.roundToPx())) {
            usage?.let {
                UsageBar(
                    it.ratio,
                    it.tone,
                    Modifier
                        .clip(S.pill)
                        .semantics { contentDescription = "上下文已用 $percent%" },
                )
            }
        }

        val items = listOf(
            locationText to hasLocation,
            model to hasModel,
            effort to hasEffort,
            bar to (usage != null),
            percentText to (percent != null),
            arrow to chevron,
        )
        val height = items.maxOf { (placeable, isShown) -> if (isShown) placeable.height else 0 }
        layout(constraints.maxWidth, height) {
            var x = 0
            items.forEach { (placeable, isShown) ->
                if (isShown) {
                    placeable.placeRelative(x, (height - placeable.height) / 2)
                    x += placeable.width + gap
                }
            }
        }
    }
}

/** 第二行里各段的量测槽（SubcomposeLayout 用）。 */
private enum class Slot { Location, Model, Effort, Bar, Percent, Chevron }
