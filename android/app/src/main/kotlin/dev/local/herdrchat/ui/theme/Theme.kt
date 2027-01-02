package dev.local.herdrchat.ui.theme

import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LocalRippleConfiguration
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.invalidateDraw
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * Grok 风深色主题（prototype/hifi-grok.html 定稿落地）：
 * 纯黑底；不画分割线（留白分组）；圆角 16-22；AI 回复无气泡底；
 * tint 只用于勾/选中/链接；状态色只做小点。
 */
object C {
    val Bg = Color(0xFF000000)
    val Surf = Color(0xFF17171B) // 行强调底 / 确认面板 / 输入栏
    val Surf2 = Color(0xFF1F1F24) // 选项按钮
    val Sheet = Color(0xFF131316) // 底部 sheet / composer 覆盖层
    val Tint = Color(0xFF7AB6FF)
    val Ok = Color(0xFF4ADE80)
    val Warn = Color(0xFFFBBF24)
    val Err = Color(0xFFF87171)
    val T1 = Color(0xFFF4F4F5)
    val T2 = Color(0xFF9B9BA3)
    val T3 = Color(0xFF5F5F66)
    val Light = Color(0xFFF4F4F5) // 主按钮/发送键（浅色底黑字）
    val OnLight = Color(0xFF000000)
    val TagBorder = Color(0xFF303036) // tag-border：描边小签的边框（2026-12-03 动到 Tag 时从内联收编）

    // 悬浮玻璃件（DESIGN.md glass token，pad 05 票：Haze 接入后 veil 降至「微微看到背后」）
    val GlassVeil = Color(0xE6000000) // 悬浮胶囊底 ≈90% 黑（用户拍板：透明度 10%=遮蔽 90%，微见背后）
    val GlassStroke = Color(0x14FFFFFF) // 1dp 描边 白 8%
    val FrostShade = Color(0x73000000) // frost.tint 下层：黑 45%
    val FrostLift = Color(0x0FFFFFFF) // frost.tint 上层：白 6%
    val PressOverlay = Color(0x14FFFFFF) // press-overlay：按压态均匀纯色叠层（白 8%，替代 Android 12+ 系统噪点波纹）

    // 玻璃胶囊控件（DESIGN.md glass.pill；作答键 / 选项行 / 输入栏 / 次按钮）：都落在平黑底或
    // Sheet 底上，背后没有内容可模糊——所以是「提亮」配方（半透明底 + 发丝描边），不是悬浮 Tab 栏的「遮蔽」配方
    val PillFill = Color(0x14FFFFFF) // glass.pill-fill：白 8%
    val PillStroke = Color(0x29FFFFFF) // glass.pill-stroke：白 16%（比底亮一档，描边才看得见）

    // 会话页消息样式（2026-11-28 对齐 T3 Code 手机端暗色主题；DESIGN.md md 色表）
    val Card = Color(0xFF111111) // md.card：代码块底 / 表头底 / 行按下底
    val Border = Color(0xFF191919) // md.border：边框、引用竖线、分隔线
    val Bubble = Color(0xFF161616) // md.user-bubble：用户气泡底
    val WaitingAlpha = 0.5f // components.user-bubble-waiting：等待中占位（message-model 05）整只气泡的不透明度（叠在 Bubble 与正文色上）
    val FgMuted = Color(0xFF838383) // md.foreground-muted：工具行标签、思考预览
    val FgSecondary = Color(0xFFC6C6C6) // md.foreground-secondary：AI 消息里的行内代码（T3 取 foreground-secondary；弱化灰真机偏暗，按反馈提亮）
    val Link = Color(0xFF3B70F1) // md.link
    val Danger = Color(0xFFFF6467) // md.danger：失败的工具、退出码
    val Success = Color(0xFF34D399) // md.success：「已复制」

    // 会话卡片 v2 专用色（session-card-v2；DESIGN.md 同步）
    val ToolsBadgeBg = Color(0x38FB923C) // tools-badge-bg：淡橘半透明底（专用、非状态色）
    val ToolsBadgeFg = Color(0xFFFDBA74) // tools-badge-fg：浅橘字（专用、非状态色）
    val ContextBarTrack = Color(0xFF24242A) // context-bar-track：底部 3dp 用量进度条轨道
    val Skeleton = Color(0xFF1F1F24) // skeleton：骨架屏的灰条与气泡（黑底上看得见、不抢眼）
    val SkeletonRaised = Color(0xFF2A2A31) // skeleton-raised：摆在卡片 / 面板底上的灰条（亮一档才看得见）
    val ChildConnector = Color(0xFF3A3A42) // child-connector：子会话圆角竖折连线
}

/**
 * 形状 token（DESIGN.md rounded 表的收编起点，ui-press-state 01 票）：
 * 逐票收编中——改圆角=本对象+DESIGN.md rounded 表同一个 commit。
 */
object S {
    val rowCard = RoundedCornerShape(16.dp) // rounded.row-card（行卡壳：会话行/空间行；面板行交互裁形同用）
    val avatar = RoundedCornerShape(12.dp) // rounded.avatar（36dp 方圆角头像）
    val childRow = RoundedCornerShape(6.dp) // rounded.child-row（子会话行点击裁形；session-card-v2）
    val inputField = RoundedCornerShape(24.dp) // rounded.input-field（输入坞：Composer 一体化容器，命令面板打开时合成同一个胶囊 / 搜索框；parity-1-discover 04 起收编）
    val confirmPanelTop = RoundedCornerShape(26.dp, 26.dp, 0.dp, 0.dp) // rounded.confirm-panel-top（底部停靠卡：确认卡 / 选择题卡；cmdpal 02 起收编，命令面板 2026-12-02 起并入输入坞不再用）
    val confirmChoice = RoundedCornerShape(14.dp) // rounded.confirm-choice（多行的选择题选项行与文本框；单行作答键走 pill）
    val pill = CircleShape // rounded.pill：全圆胶囊（单行作答键 / 断开连接 / 次按钮；glass-pill 材质默认裁形）
    val tag = RoundedCornerShape(7.dp) // rounded.tag（描边小签；stateless-bridge 11 从 Common.Tag 内联迁入）
    val questionScrollMax = 380.dp // question-panel 内滚上限（多题超高在卡内滚，提交键常驻可见）
    val listClearance = 88.dp // glass.list-clearance：列表底部给悬浮胶囊留的空隙（Inbox / Spaces / 空间详情 / 搜索页）
    val fab = 40.dp // spacing.fab：浮动操作按钮的视觉外径（全圆；2026-12-19 用户嫌 56 大缩到 48，12-20 定 28，12-28 用户嫌小定 40；触达层另算，见 Common.kt Fab）
    val fabGlyph = 20.dp // spacing.fab-glyph：按钮里的「+」（与输入栏的 + 同大）
    val floatingGlyph = 36.dp // spacing.floating-glyph：玻璃浮动钮的视觉外径（全圆；次级，压在内容之上；触达层另算，见 Common.kt FloatingGlassButton；moshi-parity 02）
    val floatingGlyphIcon = 18.dp // spacing.floating-glyph-icon：玻璃浮动钮里的图形
    val jumpBottomEnd = 16.dp // spacing.jump-bottom-end：会话页「跳到底部」钮的视觉圆距消息区右缘
    val jumpBottomInset = 10.dp // spacing.jump-bottom-inset：同上，距消息区底边（渐隐那一段之上）
    val fabEnd = 16.dp // spacing.fab-end：按钮视觉圆距屏幕（或 pad 左栏）右缘（触达层比它再往外多 4dp）
    val fabBottom = listClearance // spacing.fab-bottom：按钮视觉圆底边 = 悬浮胶囊之上再空 14（胶囊底距 14 + 高 60 + 空隙 14；触达层再往下多 4dp，离胶囊顶还有 10dp）
    val listClearanceWithFab = fabBottom + fab + 14.dp // spacing.list-clearance-with-fab：带浮动按钮的列表底部预留（末项完整滚出按钮范围；new-space-and-session 03）
    val rowInnerH = 12.dp // spacing.row-inner：选项行内距，横向（DESIGN.md 既有 token，new-space-and-session 03 收编）
    val rowInnerV = 10.dp // spacing.row-inner：同上，纵向
    val gapInline = 13.dp // spacing.gap-inline：头像槽与内容列的间距（同上收编）
    val textField = RoundedCornerShape(16.dp) // rounded.text-field：文本输入框圆角
    val fadeListTop = 20.dp // fade.list-top：列表上缘渐隐
    val fadeListBottom = 28.dp // fade.list-bottom：列表下缘渐隐（fadingEdges 的刻度）
    val frostBlur = 24.dp // frost.blur：磨砂玻璃的模糊半径
    val frostFade = 16.dp // frost.fade：通栏顶栏下沿的渐隐
    val chatListStart = 24.dp // spacing.chat-list-start：聊天列表左内距，比右边宽，让开指示条
    val chatListSide = 18.dp // spacing.chat-list-side：聊天列表左右内距（骨架屏同用）
    val chatListBottom = 6.dp // spacing.chat-list-bottom：聊天列表末块与底部区之间的余量（另加底部区实测高度）

    // spacing.user-rail-*：会话页左缘指示条
    val railTouchWidth = 36.dp
    val railInset = 4.dp
    val railTickWidth = 8.dp
    val railTickCurrentWidth = 12.dp
    val railTickHeight = 2.dp
    val railSpacing = 12.dp
    val railMinSpacing = 6.dp
    val railReach = 24.dp // 触摸带在整列上下各多接的一截
    val railPeekEnd = 16.dp // 按住时浮出的卡片离对话区右缘至少这么远
    val railPeek = RoundedCornerShape(12.dp)
    const val RAIL_HEIGHT_FRACTION = 0.6f

    val skeletonLine = 12.dp // spacing.skeleton-line：骨架屏一条文字的高（全圆）
    val skeletonLineSmall = 8.dp // spacing.skeleton-line-small：一条小字的高（在真文字那一行的高度里居中）
    val skeletonLineGap = 11.dp // spacing.skeleton-line-gap：同一段里行与行的间距（连同条高 = md-body 行高 23）
    val skeletonBlockGap = 24.dp // spacing.skeleton-block-gap：块与块的间距
    val skeletonBubble = 42.dp // spacing.skeleton-bubble：骨架屏一只用户气泡的高（一行字的气泡）
    val skeletonShimmer = 160.dp // spacing.skeleton-shimmer：扫过骨架的亮带宽
    val followSlack = 32.dp // spacing.follow-slack：会话页跟随列表末尾——一次滚动停下来时末项底下藏着不超过这么多就继续跟（TailFollow）
    val blockMetaTop = 2.dp // spacing.block-meta-top：块下方微标注行（时间 / turn 耗时签）与块的距离（message-time）
    val usageChipBarWidth = 46.dp // spacing.usage-chip-bar：Inbox 标题行用量小条里的进度条宽（session-info 03）
    val usageChipBarHeight = 5.dp // spacing.usage-chip-bar：同上，条高（全圆）
    val usageBarHeight = 6.dp // spacing.usage-bar-height：用量页每个窗口的进度条高（全圆；session-info 03）
    val sheetMaxWidth = 640.dp // 底部抽屉最宽（pad 上居中），同 M3 默认
    val sheetGrabWidth = 36.dp // spacing.sheet-grab：底部抽屉顶端拖拽把手宽（全圆；session-info 02）
    val sheetGrabHeight = 4.dp // spacing.sheet-grab：同上，把手高
    val infoRowV = 8.dp // spacing.info-row：会话信息抽屉每行上下内距（session-info 02）
    val statusCardMax = 320.dp // spacing.status-card-max：报错卡 / 空白卡最大宽
    val statusCardIcon = 40.dp // spacing.status-card-icon：卡上图标的圆底
    val contextRing = 36.dp // spacing.context-ring：会话卡左侧上下文环的外径（占原空间头像的位置；moshi-parity 04 换掉底部 3dp 横条）
    val contextRingStroke = 3.dp // spacing.context-ring-stroke：上下文环的线宽（轨道与弧同宽，弧圆头）
    val identityDot = 8.dp // spacing.identity-dot：会话卡第二行行首的空间身份点（头像换成环后身份色挪到这里；同名同色）
    val statusIndicatorBox = 12.dp // spacing.status-indicator：会话卡右侧状态标记占位格
    val toolsBadgeMin = 18.dp // spacing.tools-badge-min：tools 圆形角标最小宽高
    val iconBadge = 24.dp // spacing.icon-badge：图标徽外径（命令面板行的来源图标，全圆玻璃底）
    val iconBadgeGlyph = 14.dp // spacing.icon-badge-glyph：图标徽里的图标
    val agentBadge = 16.dp // spacing.agent-badge：agent 小角标外径（叠在 36dp 头像右下角；agent-adapters 02）
    val agentBadgeIcon = 11.dp // spacing.agent-badge-icon：角标里的 agent 图形（盒）
    val agentBadgeBleed = 2.dp // spacing.agent-badge-bleed：角标超出头像右 / 下边缘的量
    val harnessLogo = 20.dp // spacing.harness-logo：会话页头部标题块最左边的 harness 品牌图形外框（图形等比放进这个方块；harness-logo）
    val harnessGap = 8.dp // spacing.harness-gap：harness logo 与右边两行文字的间距
    val headerSubTop = 3.dp // spacing.header-sub-top：头部第二行与标题行的距离
    val composerStatusSide = 40.dp // spacing.composer-status-side：状态行托盘离屏幕两侧（比输入框两边各窄一个圆角）
    val composerTrayRadius = 14.dp // rounded.composer-tray：托盘下面两角
    val composerTray = RoundedCornerShape(bottomStart = composerTrayRadius, bottomEnd = composerTrayRadius)
    val composerStatusPadX = 12.dp // spacing.composer-status-pad：状态行可点区的左右内距
    val composerStatusPadY = 4.dp // spacing.composer-status-pad：同上，上下内距
    val composerStatusGap = 8.dp // spacing.composer-status-gap：状态行各项之间的间距
    val childConnectorRadius = 7.dp // spacing.child-connector：子会话竖折底左圆角
    val childConnectorStroke = 1.5.dp // spacing.child-connector：子会话竖折线宽
    val childRowIndent = 20.dp // spacing.child-connector：子会话行左侧竖折缩进

    val segmentMin = 52.dp // spacing.segment-min：分段钮每段最小宽（Common.SegmentedChoice；长标签各段自行撑宽）
    val segmentOuter = 4.dp // spacing.segment-outer：分段钮玻璃胶囊容器内距
    val segmentGap = 2.dp // spacing.segment-gap：分段钮段间距
    val segmentPaddingH = 12.dp // spacing.segment-padding：分段钮段内距，横向
    val segmentPaddingV = 8.dp // spacing.segment-padding：分段钮段内距，纵向

    val switchWidth = 44.dp // spacing.switch-track：滑动开关轨道宽（Common.ToggleSwitch）
    val switchHeight = 26.dp // spacing.switch-track：滑动开关轨道高
    val switchThumb = 18.dp // spacing.switch-thumb：滑动开关圆钮直径
    val switchInset = 4.dp // spacing.switch-inset：圆钮离轨道边

    // 会话页消息样式尺寸（DESIGN.md md 尺寸表；数值取自 T3 Code 手机端）
    val codeFrame = RoundedCornerShape(8.dp) // rounded.md-code-frame：代码块 / 表格外框
    val toolRowPress = RoundedCornerShape(5.25.dp) // rounded.md-tool-row：工具行 / 「展开」行按下底（rounded-md）
    val userBubble = RoundedCornerShape(20.dp) // rounded.user-bubble（四角同圆）
    val chatImageWidth = 280.dp // spacing.chat-image：会话里图片框的宽（message-model 08；父级更窄时随父级收窄）
    val chatImageHeight = 200.dp // spacing.chat-image：图片框的高（固定：取到前后一样大，列表不跳）

    // 以下几行换算自 T3 的 Tailwind 类名：T3 配置的 rem = 14（metro.config.js），不是网页默认的 16
    val toolIconSlot = 21.dp // md.tool-icon-slot：工具行图标格（h-6；图标本身 14dp）
    val toolIconGap = 5.25.dp // md.tool-icon-gap：图标格与标签的间距（gap-1.5）
    val toolRowMin = 28.dp // md.tool-row-min：工具行最小高（min-h-8）
    val toolMarkSlot = 14.dp // md.tool-mark-slot：行尾「✕ / 箭头」的占位格（h-4；图标本身 11dp）
    val thinkingIndent = 24.5.dp // md.thinking-indent：思考文本相对行头的左缩进（ml-7）
    val toolRowPadding = 1.75.dp // md.tool-row-padding：行的左右内边距（px-0.5）
    val toolMarkGap = 1.dp // md.tool-mark-gap：行尾「✕」与箭头之间的间距（gap-px 是字面 1px）
    val toolGap = 1.dp // md.tool-gap：工具行间距
    val toolGroupMax = 256.dp // md.tool-group-max：展开后的工具列表限高（超出内滚）
    val toolDetailSectionGap = 14.dp // spacing.tool-detail-section-gap：工具详情页段与段之间的距离（tool-detail）
    val toolDetailTitleGap = 4.dp // spacing.tool-detail-title-gap：工具详情页段标题到正文的距离（tool-detail）
    val thinkingMax = 336.dp // md.thinking-max：思考文本限高（max-h-96）
    val edgeFade = 12.dp // md.edge-fade：内滚区域上下缘渐隐（只在内容溢出时出现）
    val codeHeaderMin = 32.dp // md.code-header-min：代码块头部栏最小高
    val userFoldHeight = 176.dp // md.user-fold-height：用户消息折叠后露出的高度
    val userFoldThreshold = 352.dp // md.user-fold-threshold：用户消息总高达到它才可折叠
    val userFoldFade = 24.5.dp // md.user-fold-fade：折叠底部的渐隐高度（h-7）
    val userShowMoreTop = 5.25.dp // md.user-show-more-top：「展开全文 / 收起」行上距（mt-1.5）
    val userBubblePaddingH = 12.25.dp // md.user-bubble-padding：用户气泡内边距，横向（px-3.5）
    val userBubblePaddingV = 8.75.dp // 纵向（py-2.5）
    val userShowMoreMin = 38.5.dp // md.user-show-more-min：「展开」行最小高（min-h-11），上距 5.25
}

/** 会话页文字刻度（DESIGN.md typography 的 md 行；数值取自 T3 Code 手机端 MOBILE_TYPOGRAPHY）。 */
object Ty {
    val microSize = 11.sp // md.micro：「已复制」
    val captionSize = 12.sp // md.caption：等宽——工具调用详情的正文（tool-detail）
    val captionLine = 16.sp
    val ringNumberSize = 11.sp // typography.ring-number：会话卡上下文环心的已用百分比（semibold；moshi-parity 04）
    val labelSize = 13.sp // md.label：次要标签（「展开」）
    val rowSize = 14.sp // md.row：工具行标签、进行中的思考预览
    val rowLine = 19.sp
    val bodySize = 16.sp // md.body：markdown 正文（AI 与用户消息）
    val bodyLine = 23.sp
    val h1 = 21.sp // md.h1–h6：标题
    val h2 = 19.sp
    val h3 = 17.sp
    val h4 = 15.sp
    val codeSize = bodySize * 0.9f // md.code：代码块正文（T3：正文的 0.9 倍）
    val codeLine = bodyLine // 行高同正文
    val codeLabelSize = bodySize * 0.9f * 0.85f // 代码块头部栏的语言名（T3：正文 ×0.9 ×0.85）
}

/**
 * 均匀纯色按压反馈：按下即叠 [C.PressOverlay]，松手/取消即消——无扩散动画，也不走
 * Android 12+ 系统 RippleDrawable 的 sparkle 噪点 shader（纯黑底上会显出细碎雪花纹）。
 * 配合外层 `.clip(shape)`（DESIGN.md 总规矩 7）自动裁进组件圆角。
 */
internal object FlatPressIndication : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource): DelegatableNode =
        FlatPressNode(interactionSource)

    override fun equals(other: Any?): Boolean = other === this

    override fun hashCode(): Int = System.identityHashCode(this)
}

private class FlatPressNode(
    private val interactionSource: InteractionSource,
) : Modifier.Node(), DrawModifierNode {
    private var pressed = false

    override fun onAttach() {
        pressed = false
        coroutineScope.launch {
            var pressCount = 0
            interactionSource.interactions.collect { interaction ->
                when (interaction) {
                    is PressInteraction.Press -> pressCount++
                    is PressInteraction.Release, is PressInteraction.Cancel ->
                        pressCount = (pressCount - 1).coerceAtLeast(0)
                }
                val nowPressed = pressCount > 0
                if (pressed != nowPressed) {
                    pressed = nowPressed
                    invalidateDraw()
                }
            }
        }
    }

    override fun onDetach() {
        pressed = false
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        if (pressed) {
            drawRect(color = C.PressOverlay)
        }
    }
}

/**
 * 字体大小档位（设置页「字体大小」）：在 app 内再缩放一档，与系统字体大小叠乘。口径同系统的
 * 「字体大小」：只缩文字（sp），间距与图标（dp）不动。
 */
enum class FontScale(val label: String, val scale: Float) {
    Small("小", 0.875f),
    Standard("标准", 1.0f),
    Large("大", 1.15f),
    ExtraLarge("特大", 1.35f),
    ;

    companion object {
        fun fromRaw(raw: String?): FontScale = entries.firstOrNull { it.name == raw } ?: Standard
    }

    /**
     * 把本档倍率叠到 [density] 的 sp ↔ dp **换算结果**上；标准档原样返回，不触发多余重组。
     * 不能按 fontScale 线性重算：Android 14+ 系统字体放大后 sp→dp 是非线性的（大字号放大得少），
     * 各档只在系统给的换算上乘倍率，缩放比例才不随字号漂移、四档才严格单调。
     */
    fun applyTo(density: Density): Density =
        if (this == Standard) density else ScaledDensity(density, scale)
}

/** 在原 [Density] 的文字换算结果上乘 [scale]；dp 的换算与 dp 密度原样交给原对象。 */
private class ScaledDensity(
    private val base: Density,
    private val scale: Float,
) : Density {
    override val density: Float get() = base.density
    override val fontScale: Float get() = base.fontScale * scale

    override fun TextUnit.toDp(): Dp = with(base) { this@toDp.toDp() } * scale
    override fun TextUnit.toPx(): Float = with(base) { this@toPx.toPx() } * scale
    override fun TextUnit.roundToPx(): Int = (with(base) { this@roundToPx.toPx() } * scale).roundToInt()
    override fun Dp.toSp(): TextUnit = with(base) { (this@toSp / scale).toSp() }
    override fun Dp.toPx(): Float = with(base) { this@toPx.toPx() }
    override fun Dp.roundToPx(): Int = with(base) { this@roundToPx.roundToPx() }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HerdrTheme(fontScale: FontScale = FontScale.Standard, content: @Composable () -> Unit) {
    val base = LocalDensity.current
    val scaled = remember(fontScale, base) { fontScale.applyTo(base) }
    CompositionLocalProvider(LocalDensity provides scaled) {
        MaterialTheme(
            colorScheme = darkColorScheme(
                background = C.Bg,
                surface = C.Bg,
                surfaceVariant = C.Surf,
                secondaryContainer = C.Surf2,
                primary = C.Tint,
                onPrimary = C.OnLight,
                error = C.Err,
                onBackground = C.T1,
                onSurface = C.T1,
            ),
        ) {
            // 必须在 MaterialTheme 内部覆写：MaterialTheme 自己会提供默认 M3 ripple（Android 12+ 带雪花噪点与波纹动画）
            CompositionLocalProvider(
                LocalIndication provides FlatPressIndication,
                LocalRippleConfiguration provides null,
                content = content,
            )
        }
    }
}
