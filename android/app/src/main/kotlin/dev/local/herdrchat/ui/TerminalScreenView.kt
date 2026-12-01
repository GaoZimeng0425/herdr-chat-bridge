package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/** 普通程序子会话只读终端画面的 UI 状态（不自动轮询，只在进入和点刷新时读一次屏）。 */
sealed interface TerminalScreenUi {
    data object Loading : TerminalScreenUi
    data class Ready(val text: String, val refreshing: Boolean = false) : TerminalScreenUi
    data class Failed(val message: String) : TerminalScreenUi
}

/**
 * 普通程序子会话只读终端画面页（session-card-v2）：
 * - 顶栏：返回钮 + 标题（单行省略）+ 手动刷新钮
 * - 主体：等宽只读文本，支持横纵滚动与选中复制；不自动轮询、无输入框、无按键
 */
@Composable
fun TerminalScreenView(
    title: String,
    state: TerminalScreenUi,
    onRefresh: () -> Unit,
    onBack: () -> Unit,
) {
    val refreshing = state is TerminalScreenUi.Loading || (state is TerminalScreenUi.Ready && state.refreshing)
    Column(Modifier.fillMaxSize().background(C.Bg)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(HerdrIcons.Back, contentDescription = "返回", tint = C.T2)
            }
            Text(
                title,
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = C.T1,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            IconButton(
                onClick = onRefresh,
                enabled = !refreshing,
                modifier = Modifier.semantics { contentDescription = "刷新" },
            ) {
                if (refreshing) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(18.dp),
                        strokeWidth = 2.dp,
                        color = C.Tint,
                    )
                } else {
                    Icon(
                        HerdrIcons.Refresh,
                        contentDescription = null,
                        tint = C.T2,
                    )
                }
            }
        }

        Box(Modifier.weight(1f).fillMaxWidth()) {
            when (state) {
                TerminalScreenUi.Loading -> LoadingState("正在读取终端画面…")
                is TerminalScreenUi.Failed -> {
                    Column(
                        modifier = Modifier.fillMaxSize().padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Text(
                            state.message.ifBlank { "读取终端画面失败" },
                            fontSize = 13.sp,
                            color = C.T2,
                        )
                        Button(
                            onClick = onRefresh,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = C.Light,
                                contentColor = C.OnLight,
                            ),
                            modifier = Modifier.padding(top = 12.dp),
                        ) {
                            Text("重试")
                        }
                    }
                }
                is TerminalScreenUi.Ready -> {
                    if (state.text.isBlank()) {
                        EmptyState("（终端暂无输出）")
                    } else {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .padding(horizontal = 12.dp, vertical = 8.dp)
                                .clip(S.codeFrame)
                                .background(C.Card, S.codeFrame)
                                .border(1.dp, C.Border, S.codeFrame)
                                .verticalScroll(rememberScrollState())
                                .horizontalScroll(rememberScrollState())
                                .padding(12.dp),
                        ) {
                            SelectionContainer {
                                Text(
                                    state.text,
                                    fontFamily = FontFamily.Monospace,
                                    fontSize = Ty.captionSize,
                                    lineHeight = Ty.captionLine,
                                    color = C.T1,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
