package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.ToolVisibility
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.FontScale
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

internal const val FONT_SCALE_PREVIEW_TAG = "font-scale-preview"

/** 设置（定稿 B ⑧）：无线分组、开放行；断开 = 玻璃胶囊红字行。 */
@Composable
fun SettingsScreen(
    snapshot: Snapshot,
    onConnect: (String, String) -> Unit,
    onDisconnect: () -> Unit,
    onScanPair: () -> Unit,
    toolVisibility: ToolVisibility = ToolVisibility.ShowAll,
    onToolVisibilityChange: (ToolVisibility) -> Unit = {},
    newMessageModel: Boolean = false,
    onNewMessageModelChange: (Boolean) -> Unit = {},
    fontScale: FontScale = FontScale.Standard,
    onFontScaleChange: (FontScale) -> Unit = {},
) {
    // 分组变多后小屏装不下：整页可滚
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        ScreenHeader("设置")

        val conn = connIndicator(snapshot.connState, snapshot.bridgeStatus)
        SetRow {
            Box(Modifier.size(8.dp).background(conn.tone.color(), RoundedCornerShape(4.dp)))
            Text("连接状态", fontSize = 14.5.sp, color = C.T1, modifier = Modifier.padding(start = 12.dp))
            Box(Modifier.weight(1f))
            Text(conn.label, fontSize = 12.5.sp, color = C.T2)
        }
        SetRow {
            Text("地址", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(snapshot.url.ifBlank { "—" }, fontSize = 10.5.sp, color = C.T2)
        }
        SetRow {
            Text("版本", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(versionsLine(snapshot.bridgeStatus), fontSize = 12.5.sp, color = C.T2)
        }
        SetRow {
            Text("token", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text("●●●●●●●●", fontSize = 12.5.sp, color = C.T2)
        }
        // 换 Mac / token 变更时重新走扫码；trailing 可点文字反馈裁进圆角（总规矩 7）
        SetRow {
            Text("重新配对", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(
                "扫码 ›",
                fontSize = 12.5.sp,
                color = C.T2,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable { onScanPair() }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }

        Row(
            Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)
                .pillGlass() // 玻璃胶囊按钮；总规矩 7：裁形在 clickable 之前
                .clickable { onDisconnect() }
                .padding(vertical = 15.dp),
            horizontalArrangement = Arrangement.Center,
        ) {
            Text("断开连接", fontSize = 14.5.sp, color = C.Err)
        }

        // 字体大小：label 在左、分段钮在右（用户 2026-12-02 定「选择应该是 toggle button」，不逐行打勾）；
        // 下面一段会话正文实时预览。与系统字体大小叠乘，即刻全局生效
        LabelControlRow(
            label = { SetLabel("字体大小") },
            control = {
                SegmentedChoice(
                    options = FontScale.entries,
                    selected = fontScale,
                    onSelect = onFontScaleChange,
                    label = { it.label },
                )
            },
        )
        Box(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp)
                .clip(S.rowCard)
                .background(C.Surf)
                .padding(horizontal = 14.dp, vertical = 12.dp),
        ) {
            Text(
                "这是一段会话正文预览，切换档位后立刻生效。",
                fontSize = Ty.bodySize,
                lineHeight = Ty.bodyLine,
                color = C.T1,
                modifier = Modifier.testTag(FONT_SCALE_PREVIEW_TAG),
            )
        }
        SetHint("全局缩放文字，与系统字体大小叠乘。")

        // 聊天里的工具调用（对齐 T3 Code）：四档单选；审批、提问、错误始终显示
        SectionHeader("聊天里的工具调用")
        ToolVisibility.entries.forEach { visibility ->
            SetRow(onClick = { onToolVisibilityChange(visibility) }) {
                Text(visibility.label, fontSize = 14.5.sp, color = C.T1)
                Box(Modifier.weight(1f))
                Text(visibility.hint, fontSize = 12.5.sp, color = C.T2, modifier = Modifier.padding(end = 10.dp))
                if (visibility == toolVisibility) {
                    Icon(HerdrIcons.Check, contentDescription = "已选中", tint = C.Tint, modifier = Modifier.size(18.dp))
                }
            }
        }
        SetHint("隐藏 agent 执行的命令、修改与搜索；审批、提问与失败提示始终显示。")

        // 新消息模型（message-model 02）：默认关；开着时打开会话按 bridge 投影层的整串画（本阶段没有实时，新回复重开才看得到）
        SectionHeader("试验")
        SetRow(onClick = { onNewMessageModelChange(!newMessageModel) }) {
            Text("新消息模型（试验）", fontSize = 14.5.sp, color = C.T1)
            Box(Modifier.weight(1f))
            Text(if (newMessageModel) "开" else "关", fontSize = 12.5.sp, color = C.T2, modifier = Modifier.padding(end = 10.dp))
            if (newMessageModel) {
                Icon(HerdrIcons.Check, contentDescription = "已开启", tint = C.Tint, modifier = Modifier.size(18.dp))
            }
        }
        SetHint("打开会话时按新的消息顺序显示最近 300 条历史（暂不能往上翻）；新回复要重新打开会话才看得到。")

        SectionHeader("关于")
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text("herdr chat · 协议 bridge.v1（gRPC）", fontSize = 12.5.sp, color = C.T2)
        }
        // 滚到底时页尾露出悬浮胶囊之上（同列表页的 listClearance）
        Spacer(Modifier.height(S.listClearance))
    }
}

@Composable
internal fun SetRow(onClick: (() -> Unit)? = null, content: @Composable androidx.compose.foundation.layout.RowScope.() -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 2.dp)
            // 可点的行（单选项）：反馈裁进行卡圆角（总规矩 7）；纵向内距留在裁形内让按压底包住整行
            .then(if (onClick != null) Modifier.clip(S.rowCard).clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/** 设置行的 label（14.5sp primary，单行）。 */
@Composable
private fun SetLabel(text: String) {
    Text(text, fontSize = 14.5.sp, color = C.T1, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

/** 一组设置下方的灰字说明（tertiary 12.5sp，左右缩进 30）。 */
@Composable
private fun SetHint(text: String) {
    Box(Modifier.fillMaxWidth().padding(horizontal = 30.dp)) {
        Text(text, fontSize = 12.5.sp, color = C.T3)
    }
}

/**
 * 「label 在左、控件在右」的设置行，内外距同 [SetRow]。并排放不下时（窄屏 + 大字号）改成上下排：
 * label 整行在上、控件靠右在下——宁可多占一行，也不挤坏控件。
 */
@Composable
private fun LabelControlRow(label: @Composable () -> Unit, control: @Composable () -> Unit) {
    Layout(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 2.dp)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        content = {
            label()
            control()
        },
    ) { measurables, constraints ->
        val gap = 12.dp.roundToPx()
        val labelMeasurable = measurables[0]
        val controlMeasurable = measurables[1]
        // 先用 intrinsic 宽度判断并排放不放得下：同一个 Measurable 在一趟布局里只能 measure 一次
        val fitsInline =
            labelMeasurable.maxIntrinsicWidth(Constraints.Infinity) + gap + controlMeasurable.maxIntrinsicWidth(Constraints.Infinity) <=
                constraints.maxWidth
        if (fitsInline) {
            val wrapContent = Constraints(maxWidth = constraints.maxWidth)
            val label = labelMeasurable.measure(wrapContent)
            val control = controlMeasurable.measure(wrapContent)
            val height = maxOf(label.height, control.height)
            layout(constraints.maxWidth, height) {
                label.placeRelative(0, (height - label.height) / 2)
                control.placeRelative(constraints.maxWidth - control.width, (height - control.height) / 2)
            }
        } else {
            val fullWidth = Constraints(maxWidth = constraints.maxWidth)
            val label = labelMeasurable.measure(fullWidth.copy(minWidth = constraints.maxWidth))
            val control = controlMeasurable.measure(fullWidth)
            val height = label.height + gap + control.height
            layout(constraints.maxWidth, height) {
                label.placeRelative(0, 0)
                control.placeRelative(constraints.maxWidth - control.width, label.height + gap)
            }
        }
    }
}

@Preview(widthDp = 360, heightDp = 900)
@Composable
internal fun SettingsNewMessageModelOnPreview() {
    HerdrTheme {
        Box(Modifier.background(C.Bg)) {
            SettingsScreen(
                snapshot = Snapshot(url = "100.64.0.1:7790"),
                onConnect = { _, _ -> },
                onDisconnect = {},
                onScanPair = {},
                newMessageModel = true,
            )
        }
    }
}
