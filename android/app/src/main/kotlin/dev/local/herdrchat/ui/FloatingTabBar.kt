package dev.local.herdrchat.ui

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeChild
import dev.local.herdrchat.ui.theme.C

/**
 * 悬浮玻璃胶囊 Tab 栏（DESIGN.md floating-tab-bar，android-pad 05 票用户拍板）：
 * 底部居中悬浮——不贴底（glass.tab-bottom 14dp）不贴左右，liquid glass 拟态
 * （GlassVeil 68% 黑 + 1dp 白 8% 描边；纯黑底上真 blur 不可见故拟态，要真
 * backdrop blur 引 Haze 再议）；列表内容穿行其下（悬浮不占布局位，列表自留
 * glass.list-clearance 底部余量保末项可点）；选中项=chip 语言（浅底黑字全圆
 * 小胶囊）。pad 双栏左栏底部胶囊行同款复用（02 票）——trailing 槽容纳 ⚙ 设置钮。
 */
@Composable
fun FloatingTabBar(
    tabs: List<TabSpec>,
    selected: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    hazeState: HazeState? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    Row(
        modifier
            .clip(CircleShape) // 总规矩 7：clip 先于 hazeChild/background/clickable，防止 haze 露出矩形底
            .then(floatingTabGlass(hazeState))
            .background(C.GlassVeil, CircleShape)
            .border(1.dp, C.GlassStroke, CircleShape)
            .heightIn(min = 60.dp) // glass.tab-height：内容自适应但不低于 60
            .padding(horizontal = 10.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        tabs.forEachIndexed { index, tab ->
            val on = index == selected
            Row(
                Modifier
                    .clip(CircleShape)
                    .background(if (on) C.Light else Color.Transparent, CircleShape)
                    // Role.Tab + value：TalkBack 读出「已选中/未选中」（补齐弃 NavigationBar 丢的语义）
                    .toggleable(
                        value = on,
                        role = Role.Tab,
                        onValueChange = { onSelect(index) },
                    )
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    tab.icon,
                    // label 由旁边 Text 承担，置 null 避免双读
                    contentDescription = null,
                    tint = if (on) C.OnLight else C.T2,
                    modifier = Modifier.size(19.dp),
                )
                Text(
                    tab.label,
                    fontSize = 12.sp,
                    fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (on) C.OnLight else C.T2,
                )
                if (tab.badge > 0) TabBadge(tab.badge, tab.badgeDescription)
            }
        }
        trailing?.invoke()
    }
}

/**
 * 悬浮胶囊的 blur 层（收在 FloatingTabBar 的 clip(CircleShape) 之后，避免外部误挂到 clip 外露出矩形底）：
 * API 31+ 走 hazeChild 真背景模糊（veil tint 遮蔽 90% + 20dp blur）；API 30 只靠圆角内
 * GlassVeil。hazeState 传 null 跳过 blur 通道（Robolectric 预览基线走 veil 形保确定性，
 * 真机 blur 效果眼验）。
 */
private fun floatingTabGlass(hazeState: HazeState?): Modifier =
    if (hazeState != null && Build.VERSION.SDK_INT >= 31) {
        Modifier.hazeChild(
            hazeState,
            HazeStyle(
                backgroundColor = C.Bg,
                tints = listOf(HazeTint(Color.Black.copy(alpha = 0.90f))),
                blurRadius = 20.dp,
                noiseFactor = 0.04f,
            ),
        )
    } else {
        Modifier
    }

/**
 * Tab 条目（图标 + 文字 + 可选角标）。[badge] 为 0 不出角标；[badgeDescription] 是角标的无障碍读法
 * （如「3 个需要你」），tab 自身的 Role.Tab 与选中语义不受角标影响。
 */
data class TabSpec(
    val label: String,
    val icon: ImageVector,
    val badge: Int = 0,
    val badgeDescription: String = "",
)

/** 角标槽（DESIGN.md `tab-badge`，parity-1-discover 05）：状态红底黑字全圆小胶囊，>99 显「99+」。 */
@Composable
private fun TabBadge(count: Int, description: String) {
    Box(
        Modifier
            .clip(CircleShape)
            .background(C.Err, CircleShape)
            // spacing.tab-badge-min
            .defaultMinSize(minWidth = 16.dp, minHeight = 16.dp)
            .padding(horizontal = 4.dp)
            .then(if (description.isNotEmpty()) Modifier.semantics { contentDescription = description } else Modifier),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            if (count > 99) "99+" else count.toString(),
            fontSize = 10.5.sp,
            // 行高收紧：不收时主题行高把角标撑成竖椭圆，个位数应是 16dp 正圆
            lineHeight = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = C.OnLight,
            maxLines = 1,
        )
    }
}
