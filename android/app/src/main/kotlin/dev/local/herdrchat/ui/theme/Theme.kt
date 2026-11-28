package dev.local.herdrchat.ui.theme

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp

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
