package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C

/**
 * 悬浮玻璃胶囊 Tab 栏（DESIGN.md floating-tab-bar，android-pad 05 票用户拍板）：
 * 底部居中悬浮——不贴底（glass.tab-bottom 14dp）不贴左右，liquid glass 拟态
 * （GlassVeil 68% 黑 + 1dp 白 8% 描边；纯黑底上真 blur 不可见故拟态，要真
 * backdrop blur 引 Haze 再议）；列表内容穿行其下（悬浮不占布局位，列表自留
 * glass.list-clearance 底部余量保末项可点）；选中项=chip 语言（浅底黑字全圆
 * 小胶囊）。pad 双栏左栏底部胶囊行同款复用（02 票）。
 */
@Composable
fun FloatingTabBar(
    tabs: List<TabSpec>,
    selected: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier
            .clip(CircleShape) // 总规矩 7：clip 先于 background/clickable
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
            }
        }
    }
}

/** Tab 条目（图标 + 文字）。 */
data class TabSpec(val label: String, val icon: ImageVector)
