package dev.local.herdrchat.ui

import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalMinimumInteractiveComponentSize
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.remember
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.SoftwareKeyboardController
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.R
import dev.local.herdrchat.chat.AgentKind
import dev.local.herdrchat.net.BridgeState
import dev.local.herdrchat.net.BridgeStatus
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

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

/**
 * 单选分段钮（DESIGN.md `segmented-choice`）：一行里选一个、选项名都短的单选——玻璃胶囊容器里若干段，
 * 选中段浅底黑字（与悬浮 Tab 栏同一个「选中 = chip 语言」），未选段 secondary 色。按压裁进段的全圆
 * （总规矩 7），无动画；无障碍是单选钮组。选项要说明时缩短名字、在下面灰字只说明选中的那一档（设置页「工具调用」）。
 */
@Composable
fun <T> SegmentedChoice(
    options: List<T>,
    selected: T,
    onSelect: (T) -> Unit,
    label: (T) -> String,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier
            .pillGlass()
            .padding(S.segmentOuter)
            .selectableGroup(),
        horizontalArrangement = Arrangement.spacedBy(S.segmentGap),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEach { option ->
            val on = option == selected
            Box(
                Modifier
                    .widthIn(min = S.segmentMin)
                    .clip(S.pill) // 总规矩 7：裁形在 background / selectable 之前
                    .background(if (on) C.Light else Color.Transparent, S.pill)
                    // 按压反馈取主题的 LocalIndication（纯色按压底）
                    .selectable(selected = on, role = Role.RadioButton) { onSelect(option) }
                    .padding(horizontal = S.segmentPaddingH, vertical = S.segmentPaddingV),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    label(option),
                    fontSize = 13.sp,
                    fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (on) C.OnLight else C.T2,
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/**
 * 滑动开关的样子（DESIGN.md `toggle-switch`）：开 = 浅底黑钮靠右（与分段钮选中段同一种「选中」），
 * 关 = 玻璃胶囊底灰钮靠左；瞬切无动画（M3 `Switch` 自带位移动画、关不掉，所以自绘）。只管画——点按与无障碍在整行上，见 `SwitchRow`。
 */
@Composable
fun ToggleSwitch(checked: Boolean, modifier: Modifier = Modifier) {
    Box(
        modifier
            .size(S.switchWidth, S.switchHeight)
            .then(if (checked) Modifier.background(C.Light, S.pill) else Modifier.pillGlass())
            .padding(S.switchInset),
        contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
    ) {
        Box(Modifier.size(S.switchThumb).background(if (checked) C.OnLight else C.T2, S.pill))
    }
}

/** 统一清除输入框焦点并收起软键盘。 */
internal fun dismissInput(
    focusManager: FocusManager,
    keyboardController: SoftwareKeyboardController?,
) {
    focusManager.clearFocus()
    keyboardController?.hide()
}

/**
 * 「输入框外面做任何操作都失焦」（「像 html 一样」，用户 2026-12-02 定）：手指在这片区域**一按下**就清除
 * 输入框焦点并收起软键盘——之后是点、是滑、是长按都一样，不看抬起、不看移动距离。网页里 `<input>`
 * 失去焦点就是这个语义：交互发生在别处，它就不再是焦点。
 *
 * 在 [PointerEventPass.Initial] 阶段观察按下、**不消费事件**，所以子元素的点击、长按复制与列表滚动照常。
 *
 * 清的是整个窗口的焦点（[FocusManager.clearFocus] 不分区域），所以：
 * - **别挂在输入框自己（及其所在容器）上**——只挂「外面」的区域；
 * - 这片区域里若另有要保住焦点的输入框（如 pad 左栏的搜索页），用 [enabled] 在它显示时关掉。
 * [onBlur] 经 [rememberUpdatedState] 捕获最新回调，手势节点不随重组重建。
 */
@Composable
fun Modifier.blurOnPress(enabled: Boolean = true, onBlur: () -> Unit = {}): Modifier {
    val focusManager = LocalFocusManager.current
    val keyboardController = LocalSoftwareKeyboardController.current
    val currentOnBlur = rememberUpdatedState {
        dismissInput(focusManager, keyboardController)
        onBlur()
    }
    // 必须接在 this 后面：这是 Modifier 的扩展，丢掉 this 会把调用点链上的布局修饰符一起丢掉
    return if (enabled) this.pressObserver(currentOnBlur) else this
}

private fun Modifier.pressObserver(onBlur: State<() -> Unit>): Modifier = pointerInput(onBlur) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        onBlur.value()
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

/** 分组小标题（列表分组/设置分区共用，统一间距）；[indent] 是左缩进，面板里贴边的分组传 0。 */
@Composable
fun SectionHeader(title: String, indent: Dp = 34.dp) {
    Text(
        title,
        fontSize = 11.5.sp,
        color = C.T3,
        modifier = Modifier.padding(start = indent, top = 18.dp, bottom = 8.dp),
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

/**
 * 描边小签（helpers / 排队小标，DESIGN.md `tag`）：默认 7dp 圆角、内距 6×1；
 * [pill] = 胶囊小签（全圆、内距 8×3——命令面板行的来源签，2026-12-03 用户定「右侧标签应该是胶囊形状」）。
 */
@Composable
fun Tag(text: String, modifier: Modifier = Modifier, pill: Boolean = false) {
    Text(
        text,
        fontSize = 10.5.sp,
        color = C.T2,
        modifier = modifier
            .border(1.dp, C.TagBorder, if (pill) S.pill else S.tag)
            .padding(horizontal = if (pill) 8.dp else 6.dp, vertical = if (pill) 3.dp else 1.dp),
    )
}

/**
 * 图标徽（DESIGN.md `icon-badge`）：24dp 全圆玻璃底（`glass-pill` 材质）里一枚 14dp 图标，标示一行的类别；
 * 不是按钮、没有按压态。第一个调用方 = 命令面板行的来源图标。
 */
@Composable
fun IconBadge(icon: ImageVector, contentDescription: String?, modifier: Modifier = Modifier) {
    Box(
        modifier
            .size(S.iconBadge)
            .pillGlass(),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription, tint = C.T2, modifier = Modifier.size(S.iconBadgeGlyph))
    }
}

/** 一个会话都没有时的空态文案（Inbox 与空词搜索页共用）：说清是没连上、hc 没通，还是真没有会话。 */
fun noSessionsText(snapshot: Snapshot): String = when {
    snapshot.connState == BridgeState.Ready && snapshot.bridgeStatus?.hcConnected == false ->
        "hc 未连接（到 Mac 上检查 Herdr 是否在运行）"
    snapshot.connState == BridgeState.Ready -> "暂无 agent（Herdr 里没有在跑的 Claude Code、omp 或 opencode）"
    snapshot.connState == BridgeState.Unauthorized -> "Mac 不认这台手机的令牌（在设置里断开，再扫一次配对二维码）"
    snapshot.connState == BridgeState.Connecting -> "还没连上 Mac，正在重试（看看 Mac 有没有开着、网络通不通）"
    else -> "未连接"
}

/** 一个会话都没有时整区的状态（Inbox 与空词搜索页共用）：列表还在来的路上是骨架屏，其余是 [noSessionsText] 空态。 */
@Composable
fun NoSessionsState(snapshot: Snapshot) {
    if (snapshot.listPending) SessionListSkeleton() else EmptyState(noSessionsText(snapshot))
}

/** 一个空间都没有时整区的状态：同 [NoSessionsState]；连上了、hc 也在，才说「暂无空间」。 */
@Composable
fun NoSpacesState(snapshot: Snapshot) {
    val connected = snapshot.connState == BridgeState.Ready && snapshot.bridgeStatus?.hcConnected != false
    when {
        snapshot.listPending -> SpaceListSkeleton()
        connected -> EmptyState("暂无空间")
        else -> EmptyState(noSessionsText(snapshot))
    }
}

/** 列表是不是还在来的路上：正在连，或刚连上、bridge 紧跟着列表发的状态还没到。 */
internal fun isListComing(connState: BridgeState, bridgeStatus: BridgeStatus?): Boolean =
    connState == BridgeState.Connecting || (connState == BridgeState.Ready && bridgeStatus == null)

/** 空列表该摆骨架屏：还在来的路上，也没等太久。 */
private val Snapshot.listPending: Boolean get() = isListComing(connState, bridgeStatus) && !listWaitedOut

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
 * 转圈 + 说明，整区居中（DESIGN.md loading-state）：只给「还没有内容可占位、又要等好几秒」的情形，说清在等什么——
 * 现在只有新建的会话等 Claude Code 启动。等内容用骨架屏（总规矩 8，`ui/Skeleton.kt`）。
 */
@Composable
fun LoadingState(text: String, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) { LoadingRow(text) }
}

/** 「转圈 + 说明」那一行，包裹内容：会话页顶部的悬浮胶囊直接用它。 */
@Composable
fun LoadingRow(text: String, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier,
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

/**
 * 36dp 空间头像（身份色底 + 首字，不挂点）：会话卡与顶部横幅共用（DESIGN.md SpaceAvatar）。
 * [app] = 这条会话的 agent 种类（hc 上报的原名）：手机认得出的种类在右下角叠 agent 小角标（agent-adapters 02），认不出不叠。
 */
@Composable
fun SpaceAvatar(spaceName: String, modifier: Modifier = Modifier, app: String = "") {
    Box(
        modifier = modifier
            .size(36.dp)
            .background(spaceIdentityColor(spaceName), S.avatar),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            spaceName.take(1).uppercase().ifBlank { "·" },
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            color = C.T1,
            maxLines = 1,
        )
        AgentKind.of(app)?.let { kind ->
            AgentBadge(kind, Modifier.align(Alignment.BottomEnd).offset(x = S.agentBadgeBleed, y = S.agentBadgeBleed))
        }
    }
}

/**
 * agent 小角标（DESIGN.md agent-badge）：近白圆底 + 黑色 agent 图形，叠在 36dp 头像右下角、右 / 下各出血 [S.agentBadgeBleed]。
 * 底与图形都是固定色（不跟卡片底色走）：在身份色的头像上和暗色卡片上对比度都在 17:1 以上。
 */
@Composable
fun AgentBadge(kind: AgentKind, modifier: Modifier = Modifier) {
    val glyph = when (kind) {
        AgentKind.ClaudeCode -> R.drawable.agent_badge_claude_code
        AgentKind.Omp -> R.drawable.agent_badge_omp
        AgentKind.Opencode -> R.drawable.agent_badge_opencode
    }
    Box(
        modifier = modifier
            .size(S.agentBadge)
            .background(C.T1, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            painterResource(glyph),
            contentDescription = kind.label,
            tint = C.Bg,
            modifier = Modifier.size(S.agentBadgeIcon),
        )
    }
}

/**
 * harness logo（DESIGN.md `harness-logo`）：会话页头部标「这条会话是哪个 agent 跑的」的品牌图形，品牌色原样、
 * 不带底（`res/drawable/logo_*.xml`：Claude Code 与 opencode 取自 svgl.app——opencode 用它的深色底版本；
 * svgl 上没有 omp，用 omp 仓库的官方图形）。与 [AgentBadge] 是同一批种类的另一套用法：那个是列表头像上的单色小角标。
 * 不是按钮、没有按压态。
 */
@Composable
fun HarnessLogo(kind: AgentKind, modifier: Modifier = Modifier) {
    val logo = when (kind) {
        AgentKind.ClaudeCode -> R.drawable.logo_claude_code
        AgentKind.Omp -> R.drawable.logo_omp
        AgentKind.Opencode -> R.drawable.logo_opencode
    }
    // tint 不指定 = 保留图形自己的品牌色
    Icon(
        painterResource(logo),
        contentDescription = kind.label,
        tint = Color.Unspecified,
        modifier = modifier.size(S.harnessLogo),
    )
}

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

// —— 表单件（new-space-and-session 03：新建会话面板与配对页共用）——

/**
 * 浮动操作按钮（DESIGN.md `fab`）：右下角的主按钮，浅底黑字全圆（总规矩 4），按压裁进圆（总规矩 7）。
 * 触达分层：外层是最小交互尺寸（48dp）的触达层，自己 clickable——只有真占布局位的可点节点才拿得住视觉圆外那一圈
 * （普通 clickable 的 48dp 兜底、minimumInteractiveComponentSize 都会让给底下被直接点中的列表行）；内层是 spacing.fab
 * 的视觉圆，按压反馈经共用的 InteractionSource 画在这里（外层 indication 置空），裁进圆。
 * 调用方 padding（fab-end / fab-bottom）量的是视觉圆，offset 把它推回去。
 * 悬浮不占布局位——所在列表的底部留白用 `S.listClearanceWithFab`，末项才滚得出它的范围。
 */
@Composable
fun Fab(onClick: () -> Unit, modifier: Modifier = Modifier) {
    val touchSize = LocalMinimumInteractiveComponentSize.current
    // 触达层比视觉圆大出的部分对半，就是 offset 要推回去的量；视觉圆不该大过最小交互尺寸，真大过了 offset 归零、不倒着推
    val touchInset = (touchSize - S.fab).coerceAtLeast(0.dp) / 2
    val interactions = remember { MutableInteractionSource() }
    Box(
        modifier
            .offset(x = touchInset, y = touchInset)
            .size(touchSize)
            .clickable(interactionSource = interactions, indication = null, onClickLabel = "新建会话", onClick = onClick)
            .semantics { contentDescription = "新建会话" },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(S.fab)
                .clip(CircleShape) // 总规矩 7：裁形在 background / indication 之前
                .background(C.Light, CircleShape)
                .indication(interactions, LocalIndication.current),
            contentAlignment = Alignment.Center,
        ) {
            Icon(HerdrIcons.Add, contentDescription = null, tint = C.OnLight, modifier = Modifier.size(S.fabGlyph))
        }
    }
}

/**
 * 玻璃浮动钮（DESIGN.md `floating-glyph`，moshi-parity 02）：压在内容之上的**次级**圆形按钮——悬浮玻璃材质
 * （glass.veil 底 + glass.stroke 描边，同悬浮 Tab 栏 / 「加载更早」胶囊），里面一枚 secondary 色图形；
 * 主按钮仍走 [Fab]（浅底黑字，总规矩 4）。触达分层与 [Fab] 同理：外层最小交互尺寸的触达层自己 clickable，
 * 内层 spacing.floating-glyph 的视觉圆画按压反馈、裁进圆（总规矩 7）。
 * 调用方给的 padding 量的是视觉圆（offset 把触达层多出的那一圈推回去）。
 */
@Composable
fun FloatingGlassButton(
    icon: ImageVector,
    onClick: () -> Unit,
    label: String,
    modifier: Modifier = Modifier,
) {
    val touchSize = LocalMinimumInteractiveComponentSize.current
    val touchInset = (touchSize - S.floatingGlyph).coerceAtLeast(0.dp) / 2
    val interactions = remember { MutableInteractionSource() }
    Box(
        modifier
            .offset(x = touchInset, y = touchInset)
            .size(touchSize)
            .clickable(interactionSource = interactions, indication = null, onClickLabel = label, onClick = onClick)
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size(S.floatingGlyph)
                .clip(CircleShape) // 总规矩 7：裁形在 background / indication 之前
                .background(C.GlassVeil, CircleShape)
                .border(1.dp, C.GlassStroke, CircleShape)
                .indication(interactions, LocalIndication.current),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, contentDescription = null, tint = C.T2, modifier = Modifier.size(S.floatingGlyphIcon))
        }
    }
}

/** 可点的一句次要文字（DESIGN.md `text-action`，「… · 点按重试」这类）：按压裁进圆角（总规矩 7）。 */
@Composable
fun TextAction(text: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    Text(
        text,
        fontSize = Ty.labelSize,
        color = C.T2,
        textAlign = TextAlign.Center,
        modifier = modifier.clip(S.childRow).clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 8.dp),
    )
}

/**
 * 整宽主按钮（DESIGN.md `primary-button`，抽屉底部用）：浅底黑字；不可点时是玻璃胶囊 + tertiary 字；
 * [submitting] = 提交中，键里转圈、不可点、照旧浅底黑字。
 */
@Composable
fun PrimaryButton(text: String, enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, submitting: Boolean = false) {
    val active = enabled || submitting
    Row(
        modifier
            .fillMaxWidth()
            .then(if (active) Modifier.clip(S.pill).background(C.Light, S.pill) else Modifier.pillGlass())
            .clickable(enabled = enabled && !submitting, onClick = onClick)
            .padding(vertical = 13.dp),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (submitting) {
            CircularProgressIndicator(modifier = Modifier.size(12.dp), strokeWidth = 1.5.dp, color = C.OnLight)
            Box(Modifier.size(8.dp))
        }
        Text(text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = if (active) C.OnLight else C.T3)
    }
}

/**
 * 文本输入框（DESIGN.md `text-field`）：M3 TextField 换皮——surface-row 底、text-field 16dp 圆角、无指示线、
 * 13sp primary；占位 12sp tertiary。单行默认；多行时至多 4 行（再长内滚）。目录这类路径用默认的路径键盘。
 */
@Composable
fun GhostField(
    value: String,
    hint: String,
    onChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    singleLine: Boolean = true,
    keyboardType: KeyboardType = KeyboardType.Uri,
) {
    TextField(
        value = value,
        onValueChange = onChange,
        modifier = modifier.fillMaxWidth(),
        singleLine = singleLine,
        maxLines = if (singleLine) 1 else 4,
        textStyle = TextStyle(fontSize = 13.sp, color = C.T1),
        placeholder = { Text(hint, fontSize = 12.sp, color = C.T3, maxLines = 1) },
        keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
        colors = TextFieldDefaults.colors(
            focusedContainerColor = C.Surf,
            unfocusedContainerColor = C.Surf,
            focusedIndicatorColor = Color.Transparent,
            unfocusedIndicatorColor = Color.Transparent,
            cursorColor = C.Tint,
        ),
        shape = S.textField,
    )
}
