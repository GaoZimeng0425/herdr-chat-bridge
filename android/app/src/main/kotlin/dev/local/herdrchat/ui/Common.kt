package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusManager
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.SoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

// —— 通用 UI 小组件（各屏共用，样式单点） ——

/**
 * 列表上下缘渐隐（android-pad 03 票收编标准件；spike/pad-proto 53916bd 已验证）：
 * 真 alpha mask——Offscreen 合成 + DstIn，等价 CSS mask-image 线性渐变，不依赖背景色
 * （比 chips 行的「叠背景色渐变」手法通用）。刻度=DESIGN.md fade 表（S.fadeListTop /
 * fadeListBottom）；内容高度不超两段 fade 之和时不处理（短列表不整段透明）。
 */
fun Modifier.fadingEdges(top: Dp = S.fadeListTop, bottom: Dp = S.fadeListBottom): Modifier =
    graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            val t = top.toPx()
            val b = bottom.toPx()
            drawContent()
            if (size.height > t + b) {
                drawRect(
                    brush = Brush.verticalGradient(
                        0f to Color.Transparent,
                        t / size.height to Color.Black,
                        1f - b / size.height to Color.Black,
                        1f to Color.Transparent,
                    ),
                    blendMode = BlendMode.DstIn,
                )
            }
        }

/**
 * 玻璃胶囊控件材质（DESIGN.md glass.pill）：半透明提亮底 + 1dp 发丝描边，裁形在前（总规矩 7）——
 * 调用方在其后接 clickable / padding，按压反馈就裁进胶囊圆角。这些控件都落在平黑底 / Sheet 底上，
 * 背后没有内容可模糊，所以不走 Haze（那是悬浮 Tab 栏的「遮蔽」配方），只靠提亮底 + 描边立住轮廓；不加颗粒。
 */
fun Modifier.pillGlass(shape: Shape = S.pill): Modifier =
    clip(shape)
        .background(C.PillFill, shape)
        .border(1.dp, C.PillStroke, shape)

/** 统一清除输入框焦点并收起软键盘。 */
internal fun dismissInput(
    focusManager: FocusManager,
    keyboardController: SoftwareKeyboardController?,
) {
    focusManager.clearFocus()
    keyboardController?.hide()
}

/**
 * 轻触这一片区域就清除输入框焦点并收起软键盘（「点别处 blur」标准件，2026-12-02 用户拍板）。
 * 在 [PointerEventPass.Initial] 阶段观察按下与抬起、**不消费事件**，所以子元素的点击、长按复制与
 * 列表滚动照常工作；移动超过 touchSlop 的（滚动、滑动）不算轻触，不触发。
 *
 * 清的是整个窗口的焦点（[FocusManager.clearFocus] 不分区域）——所以**别挂在带输入框的内容上**
 * （会把那块输入框自己的焦点清掉）；那种区域要么不挂，要么用 [enabled] 在它显示时关掉。
 * [onTap] 经 [rememberUpdatedState] 捕获最新回调，手势节点不随重组重建。
 */
@Composable
fun Modifier.clearFocusOnTap(enabled: Boolean = true, onTap: () -> Unit = {}): Modifier {
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val currentOnTap = rememberUpdatedState {
        dismissInput(focusManager, keyboardController)
        onTap()
    }
    // 必须接在 this 后面：这是 Modifier 的扩展，丢掉 this 会把调用点链上的布局修饰符一起丢掉
    return if (enabled) this.tapObserver(currentOnTap) else this
}

private fun Modifier.tapObserver(onTap: State<() -> Unit>): Modifier = pointerInput(onTap) {
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        val up = waitForUpOrCancellation(pass = PointerEventPass.Initial)
        if (up != null && (up.position - down.position).getDistance() <= viewConfiguration.touchSlop) {
            onTap.value()
        }
    }
}

/** 页面大标题（Inbox/Spaces/设置）。 */
@Composable
fun ScreenHeader(title: String, trailing: (@Composable () -> Unit)? = null) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 19.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
        trailing?.invoke()
    }
}

/** 分组小标题（列表分组/设置分区共用，统一间距）。 */
@Composable
fun SectionHeader(title: String) {
    Text(
        title,
        fontSize = 11.5.sp,
        color = C.T3,
        modifier = Modifier.padding(start = 34.dp, top = 18.dp, bottom = 8.dp),
    )
}

/** 状态小点 + 文案（会话行右侧/会话页顶栏/连接状态共用）。 */
@Composable
fun DotLabel(color: Color, text: String, dotSize: Int = 7) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(dotSize.dp).background(color, RoundedCornerShape(50)))
        Text("  $text", fontSize = 11.sp, color = C.T2)
    }
}

/** 描边小签（helpers / 排队小标）。 */
@Composable
fun Tag(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        fontSize = 10.5.sp,
        color = C.T2,
        modifier = modifier
            .border(1.dp, Color(0xFF303036), S.tag)
            .padding(horizontal = 6.dp, vertical = 1.dp),
    )
}

/** 一个会话都没有时的空态文案（Inbox 与空词搜索页共用）：说清是没连上、hc 没通，还是真没有会话。 */
fun noSessionsText(snapshot: Snapshot): String = when {
    snapshot.connState == BridgeState.Ready && snapshot.bridgeStatus?.hcConnected == false ->
        "hc 未连接（到 Mac 上检查 Herdr 是否在运行）"
    snapshot.connState == BridgeState.Ready -> "暂无 agent（Herdr 里没有在跑的 Claude）"
    else -> "未连接"
}

/** 一个会话都没有时整区的状态（Inbox 与空词搜索页共用）：连接中是加载态，其余是 [noSessionsText] 空态。 */
@Composable
fun NoSessionsState(snapshot: Snapshot) {
    if (snapshot.connState == BridgeState.Connecting) LoadingState("连接中…") else EmptyState(noSessionsText(snapshot))
}

/** 空态占位。 */
@Composable
fun EmptyState(text: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(text, fontSize = 13.sp, color = C.T2)
        }
    }
}

/**
 * 标准加载态（DESIGN.md loading-state）：16dp tint 转圈 + 13sp 次要说明文字。
 * [fill] 为 true 用于整区居中（会话快照、终端读屏、Inbox 连接中）；false 用于面板内紧凑行（命令面板）。
 */
@Composable
fun LoadingState(
    text: String,
    modifier: Modifier = Modifier,
    fill: Boolean = true,
) {
    val content: @Composable () -> Unit = {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            CircularProgressIndicator(
                modifier = Modifier.size(16.dp),
                strokeWidth = 2.dp,
                color = C.Tint,
            )
            Text(text, fontSize = 13.sp, color = C.T2)
        }
    }
    if (fill) {
        Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) { content() }
    } else {
        Box(
            modifier
                .fillMaxWidth()
                .padding(horizontal = 10.dp, vertical = 10.dp),
            contentAlignment = Alignment.CenterStart,
        ) { content() }
    }
}

// —— space 身份色（DESIGN.md identity-palette，同名稳定） ——

private val IdentityPalette = listOf(
    Color(0xFF2E6E7E),
    Color(0xFF3D5A99),
    Color(0xFF3E7D4E),
    Color(0xFF8C5A2E),
    Color(0xFF8C4A6B),
    Color(0xFF6B4A8C),
    Color(0xFF994A44),
    Color(0xFF6E7A2E),
)

fun spaceIdentityColor(spaceName: String): Color =
    IdentityPalette[spaceName.sumOf { it.code } % IdentityPalette.size]

// —— 状态与时间的共享映射 ——

fun stateShort(state: String?): String = when (state) {
    "working" -> "回复中"
    "idle" -> "空闲"
    "done" -> "完成"
    "blocked" -> "待确认"
    "error" -> "出错"
    else -> "—"
}

fun stateColor(state: String?): Color = when (state) {
    "working" -> C.Tint
    "idle", "done" -> C.Ok
    "blocked", "error" -> C.Warn
    else -> C.T3
}

fun relTime(ms: Long): String {
    if (ms <= 0) return ""
    val diff = System.currentTimeMillis() - ms
    return when {
        diff < 60_000 -> "刚刚"
        diff < 3_600_000 -> "${diff / 60_000} 分钟前"
        diff < 86_400_000 -> "${diff / 3_600_000} 小时前"
        else -> "${diff / 86_400_000} 天前"
    }
}
