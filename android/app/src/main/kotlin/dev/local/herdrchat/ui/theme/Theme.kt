package dev.local.herdrchat.ui.theme

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * Grok 风深色主题（prototype/hifi-grok.html 定稿落地）：
 * 纯黑底；不画分割线（留白分组）；圆角 16-22；AI 回复无气泡底；
 * tint 只用于勾/选中/链接；状态色只做小点。
 */
object C {
    val Bg = Color(0xFF000000)
    val Surf = Color(0xFF17171B) // 行强调底 / 工具簇 / 确认面板
    val Surf2 = Color(0xFF1F1F24) // 用户气泡 / 选项按钮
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

    // 悬浮玻璃件（DESIGN.md glass token，pad 05 票：Haze 接入后 veil 降至「微微看到背后」）
    val GlassVeil = Color(0xE6000000) // 悬浮胶囊底 ≈90% 黑（用户拍板：透明度 10%=遮蔽 90%，微见背后）
    val GlassStroke = Color(0x14FFFFFF) // 1dp 描边 白 8%

    // 会话页消息样式（2026-11-28 对齐 T3 Code 手机端暗色主题；DESIGN.md md 色表）
    val Card = Color(0xFF111111) // md.card：代码块底 / 表头底 / 行按下底
    val Border = Color(0xFF191919) // md.border：边框、引用竖线、分隔线
    val Bubble = Color(0xFF161616) // md.user-bubble：用户气泡底
    val FgMuted = Color(0xFF838383) // md.foreground-muted：工具行标签、引用、行内代码
    val Link = Color(0xFF3B70F1) // md.link
    val Danger = Color(0xFFFF6467) // md.danger：失败的工具、退出码
    val Success = Color(0xFF34D399) // md.success：「已复制」
}

/**
 * 形状 token（DESIGN.md rounded 表的收编起点，ui-press-state 01 票）：
 * 逐票收编中——已收 row-card；chip 18dp/avatar 12dp 等仍内联（DESIGN.md 已知偏差
 * 段记账，动到时迁入）。改圆角=本对象+DESIGN.md rounded 表同一个 commit。
 */
object S {
    val rowCard = RoundedCornerShape(16.dp) // rounded.row-card（行卡壳：会话行/空间行/断开行；面板行交互裁形同用）
    val chip = RoundedCornerShape(18.dp) // rounded.chip（chips 18dp——cmdpal 02 起从内联迁入第一处）
    val confirmPanelTop = RoundedCornerShape(26.dp, 26.dp, 0.dp, 0.dp) // rounded.confirm-panel-top（底部停靠卡：确认卡/命令面板；cmdpal 02 起收编）
    val confirmChoice = RoundedCornerShape(14.dp) // rounded.confirm-choice（确认卡内的作答键 / 选择题选项行与文本框；stateless-bridge 11 收编）
    val tag = RoundedCornerShape(7.dp) // rounded.tag（描边小签；stateless-bridge 11 从 Common.Tag 内联迁入）
    val screenScrollMax = 160.dp // screen-scroll-max：读屏兜底卡的屏幕原文限高（stateless-bridge 12）
    val questionScrollMax = 380.dp // question-panel 内滚上限（多题超高在卡内滚，提交键常驻可见）
    val fadeListTop = 20.dp // fade.list-top：列表上缘渐隐
    val fadeListBottom = 28.dp // fade.list-bottom：列表下缘渐隐（fadingEdges 的刻度；聊天列表底部预留要盖过它）
    val chatListBottom = fadeListBottom + 6.dp // spacing.chat-list-bottom：聊天列表底部预留（渐隐高度 + 余量 6，滚到底时末块完整露出渐隐之上）

    // 会话页消息样式尺寸（DESIGN.md md 尺寸表；数值取自 T3 Code 手机端）
    val codeFrame = RoundedCornerShape(8.dp) // rounded.md-code-frame：代码块 / 表格外框
    val toolRowPress = RoundedCornerShape(6.dp) // rounded.md-tool-row：工具行按下底
    val userBubble = RoundedCornerShape(20.dp) // rounded.user-bubble（四角同圆）
    val toolIconSlot = 24.dp // md.tool-icon-slot：工具行图标格（图标本身 14dp）
    val toolRowMin = 32.dp // md.tool-row-min：工具行最小高
    val toolGap = 1.dp // md.tool-gap：工具行间距
    val toolGroupMax = 256.dp // md.tool-group-max：展开后的工具列表限高（超出内滚）
    val toolDetailMax = 240.dp // md.tool-detail-max：单次调用详情限高
    val thinkingMax = 384.dp // md.thinking-max：思考文本限高
    val edgeFade = 12.dp // md.edge-fade：内滚区域上下缘渐隐
    val codeHeaderMin = 32.dp // md.code-header-min：代码块头部栏最小高
}

/** 会话页文字刻度（DESIGN.md typography 的 md 行；数值取自 T3 Code 手机端 MOBILE_TYPOGRAPHY）。 */
object Ty {
    val microSize = 11.sp // md.micro：「已复制」、代码块语言名
    val captionSize = 12.sp // md.caption：等宽——命令、工具输出
    val captionLine = 16.sp
    val labelSize = 13.sp // md.label：次要标签（「展开」）
    val rowSize = 14.sp // md.row：工具行标签、思考文本、用户消息
    val rowLine = 19.sp
    val bodySize = 16.sp // md.body：markdown 正文
    val bodyLine = 23.sp
    val h1 = 21.sp // md.h1–h6：标题
    val h2 = 19.sp
    val h3 = 17.sp
    val h4 = 15.sp
    val codeSize = 13.sp // md.code：代码块正文
    val codeLine = 19.sp
}

@Composable
fun HerdrTheme(content: @Composable () -> Unit) {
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
        content = content,
    )
}
