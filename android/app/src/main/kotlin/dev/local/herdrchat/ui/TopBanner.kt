package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.Banner
import dev.local.herdrchat.chat.BannerKind
import dev.local.herdrchat.chat.TopSlot
import dev.local.herdrchat.chat.show
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import kotlinx.coroutines.delay

/** 横幅停留时长：不点就自己消失。 */
private const val BANNER_VISIBLE_MS = 5_000L

/**
 * 根布局顶部的全局插槽（parity-1-discover 05，DESIGN.md `top-banner`）：内容全部来自 [slot]（应用状态），
 * 这里只负责摆放——悬浮在整屏之上、不挤压下方内容，pad 上横跨两栏。演示条（02）之后也挂这里。
 *
 * 横幅：[onOpenBanner] = 用户点了它（调用方打开该会话）；[onDismissBanner] 带横幅的 id——点击与 5 秒到时都发，
 * id 认领保证被替换掉的旧横幅不会撤下新的。计时按 id 重启：新来的替换旧的即重新计 5 秒。
 */
@Composable
fun TopSlotHost(
    slot: TopSlot,
    onOpenBanner: (Banner) -> Unit,
    onDismissBanner: (id: Long) -> Unit,
    modifier: Modifier = Modifier,
) {
    val shown = slot.banner ?: return
    val dismiss by rememberUpdatedState(onDismissBanner)
    LaunchedEffect(shown.id) {
        delay(BANNER_VISIBLE_MS)
        dismiss(shown.id)
    }
    TopBanner(
        banner = shown.banner,
        onClick = {
            onDismissBanner(shown.id)
            onOpenBanner(shown.banner)
        },
        // spacing.banner-outer
        modifier = modifier
            .fillMaxWidth()
            .windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
            .padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

/** 一条横幅：空间头像 + 标题 / 事件文案 + 状态点；整卡可点，按压裁进圆角（总规矩 7）。 */
@Composable
fun TopBanner(banner: Banner, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier
            .clip(S.rowCard)
            .background(C.GlassVeil, S.rowCard)
            .border(1.dp, C.GlassStroke, S.rowCard)
            .clickable(onClick = onClick)
            // spacing.row-inner
            .padding(horizontal = 12.dp, vertical = 10.dp),
        // spacing.gap-inline
        horizontalArrangement = Arrangement.spacedBy(13.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        SpaceAvatar(banner.space)
        Column(Modifier.weight(1f)) {
            Text(
                banner.title,
                fontSize = 14.5.sp,
                fontWeight = FontWeight.Medium,
                color = C.T1,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                banner.kind.text,
                fontSize = 12.sp,
                color = C.T2,
                maxLines = 1,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
        Box(
            Modifier
                .size(8.dp)
                .background(if (banner.kind == BannerKind.Done) C.Ok else C.Err, CircleShape),
        )
    }
}

// —— Roborazzi 基线：三种文案 × 600 / 840（横幅悬浮在页面之上）——

private val previewBanners = listOf(
    Banner(terminal = "t2", title = "处理登录弹窗", space = "MEETING", kind = BannerKind.NeedsYou),
    Banner(terminal = "t4", title = "调研 grpc-swift-2 的流式取消语义与 h2c 明文连接的兼容性", space = "LAB", kind = BannerKind.Error),
    Banner(terminal = "t3", title = "整理 fixtures", space = "LAB", kind = BannerKind.Done),
)

@Composable
private fun bannerPreview() {
    HerdrTheme {
        Box(Modifier.fillMaxSize().background(C.Bg)) {
            Column(Modifier.padding(top = 4.dp)) {
                previewBanners.forEachIndexed { i, b ->
                    TopSlotHost(slot = TopSlot().show(b, id = i.toLong()), onOpenBanner = {}, onDismissBanner = {})
                }
            }
        }
    }
}

@Preview(widthDp = 600, heightDp = 300)
@Composable
internal fun TopBanner600() = bannerPreview()

@Preview(widthDp = 840, heightDp = 300)
@Composable
internal fun TopBanner840() = bannerPreview()
