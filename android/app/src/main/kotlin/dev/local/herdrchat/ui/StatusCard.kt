package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/*
 * 加载、报错、空白的标准件（DESIGN.md 总规矩 8）。加载只有两种：骨架屏（ui/Skeleton.kt）和这里的浮动提示；
 * 报错一律 ErrorCard，空白一律 EmptyCard。各处不再私写居中的灰字。
 */

/** 卡上的那个键（重试 / 刷新 / 手动输入）。 */
data class CardAction(val label: String, val onClick: () -> Unit)

/** 整区摆一张卡：居中；键盘弹起、字号放大装不下时可以滚。[bottom] = 底部让给悬浮件的高。 */
@Composable
fun CardArea(bottom: Dp = 16.dp, content: @Composable () -> Unit) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 24.dp, top = 16.dp, end = 24.dp, bottom = bottom),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) { content() }
}

/** 报错卡（DESIGN.md `error-card`）：[title] 说出了什么事，[detail] 说原因或怎么办，能重来就给 [action]。[compact] = 嵌在面板里的横条。 */
@Composable
fun ErrorCard(
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    action: CardAction? = null,
    compact: Boolean = false,
) = StatusCard(HerdrIcons.Warning, C.Err, title, detail, action, compact, modifier)

/** 空白卡（DESIGN.md `empty-card`）：[title] 说这里没有什么，[detail] 说怎么才会有。[compact] 同 [ErrorCard]。 */
@Composable
fun EmptyCard(
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    icon: ImageVector = HerdrIcons.Inbox,
    action: CardAction? = null,
    compact: Boolean = false,
) = StatusCard(icon, C.T2, title, detail, action, compact, modifier)

@Composable
private fun StatusCard(
    icon: ImageVector,
    tint: Color,
    title: String,
    detail: String?,
    action: CardAction?,
    compact: Boolean,
    modifier: Modifier,
) {
    if (compact) {
        CompactCard(icon, tint, title, detail, action, modifier)
    } else {
        FullCard(icon, tint, title, detail, action, modifier)
    }
}

@Composable
private fun FullCard(icon: ImageVector, tint: Color, title: String, detail: String?, action: CardAction?, modifier: Modifier) {
    Column(
        modifier
            .widthIn(max = S.statusCardMax)
            .fillMaxWidth()
            .clip(S.rowCard)
            .background(C.Surf, S.rowCard)
            .padding(horizontal = 20.dp, vertical = 22.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(Modifier.size(S.statusCardIcon).background(C.Surf2, S.pill), contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
        }
        Text(
            title,
            fontSize = 14.5.sp,
            fontWeight = FontWeight.Medium,
            color = C.T1,
            textAlign = TextAlign.Center,
            modifier = Modifier.padding(top = 12.dp),
        )
        if (detail != null) {
            Text(
                detail,
                fontSize = 12.5.sp,
                lineHeight = 19.sp,
                color = C.T2,
                textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
        if (action != null) {
            Text(
                action.label,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = C.OnLight,
                modifier = Modifier
                    .padding(top = 16.dp)
                    .clip(S.pill) // 总规矩 7
                    .background(C.Light, S.pill)
                    .clickable(role = Role.Button, onClick = action.onClick)
                    .padding(horizontal = 28.dp, vertical = 11.dp),
            )
        }
    }
}

/** 横条：整条可点（键只是写明会做什么），按压裁进圆角。实心底、不描边——别和玻璃胶囊的按键混了；也因此能直接压在正文上。 */
@Composable
private fun CompactCard(icon: ImageVector, tint: Color, title: String, detail: String?, action: CardAction?, modifier: Modifier) {
    Row(
        modifier
            .fillMaxWidth()
            .clip(S.rowCard) // 总规矩 7：裁形在 clickable 之前
            .background(C.Surf2, S.rowCard)
            .then(if (action != null) Modifier.clickable(role = Role.Button, onClick = action.onClick) else Modifier)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(16.dp))
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 13.sp, lineHeight = 19.sp, color = C.T1)
            if (detail != null) Text(detail, fontSize = 11.5.sp, lineHeight = 17.sp, color = C.T2)
        }
        if (action != null) Text(action.label, fontSize = 13.sp, color = C.Tint)
    }
}

/**
 * 浮动的加载提示（DESIGN.md `loading-toast`）：压在内容上方居中的一颗玻璃胶囊，「转圈 + 说明」。内容已经在屏上、
 * 只是在补或更新时用；要等好几秒、得说清在等什么时，和骨架屏一起用。
 */
@Composable
fun LoadingToast(text: String, modifier: Modifier = Modifier) {
    Row(
        modifier
            .padding(top = 8.dp)
            .clip(S.pill)
            .background(C.GlassVeil, S.pill)
            .border(1.dp, C.GlassStroke, S.pill)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = C.Tint)
        Text(text, fontSize = 13.sp, color = C.T2)
    }
}

@Preview(widthDp = 360)
@Composable
internal fun StatusCardsPreview() = HerdrTheme {
    Column(
        Modifier.background(C.Bg).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        LoadingToast("正在加载历史消息…")
        ErrorCard("会话加载失败", detail = "连不上 Mac", action = CardAction("重试") {})
        EmptyCard("还没有会话", detail = "Herdr 里没有在跑的 Claude Code、omp 或 opencode")
        ErrorCard("没更新成", detail = "现在看到的是上一次的内容", action = CardAction("重试") {}, compact = true)
        EmptyCard("无匹配命令", icon = HerdrIcons.Search, compact = true)
    }
}
