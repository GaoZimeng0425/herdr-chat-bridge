package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.markdown.mdShimmer
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/** 骨架里的一轮：你的气泡占多宽，回复每一行占多宽（都是列宽的比例）。 */
private data class SkeletonTurn(val said: Float, val reply: List<Float>)

/** 摆得比最高的手机还高：上面多出来的裁掉，不留一截空白。 */
private val SkeletonTurns = listOf(
    SkeletonTurn(said = 0.7f, reply = listOf(0.92f, 0.97f, 0.85f, 0.44f)),
    SkeletonTurn(said = 0.38f, reply = listOf(0.96f, 0.9f, 0.58f)),
    SkeletonTurn(said = 0.46f, reply = listOf(0.94f, 0.88f, 0.97f, 0.52f)),
    SkeletonTurn(said = 0.62f, reply = listOf(0.9f, 0.96f, 0.38f)),
    SkeletonTurn(said = 0.34f, reply = listOf(0.95f, 0.86f, 0.92f, 0.9f, 0.6f)),
)

/** 扫过骨架的亮带有多亮：大片色块，比文字上的微光淡得多。 */
private const val SKELETON_HIGHLIGHT = 0.1f

/**
 * 第一次打开会话、内容还没回来时的骨架屏（DESIGN.md `chat-skeleton`）：照会话的样子摆几轮灰条——右边你的气泡、
 * 左边回复的几行字——同真内容一样贴着底，到了原地换上。读屏读作「会话加载中…」。
 */
@Composable
internal fun ChatSkeleton(modifier: Modifier = Modifier) {
    Box(
        modifier
            .fillMaxSize()
            .clipToBounds()
            .clearAndSetSemantics { contentDescription = "会话加载中…" },
    ) {
        Column(
            Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                // 比对话区高就从上面裁掉，最底下那轮总是完整的
                .wrapContentHeight(Alignment.Bottom, unbounded = true)
                .padding(start = 18.dp, end = 18.dp, bottom = S.chatListBottom)
                .mdShimmer(SKELETON_HIGHLIGHT, S.skeletonShimmer, slanted = false),
            verticalArrangement = Arrangement.spacedBy(S.skeletonBlockGap),
        ) {
            SkeletonTurns.forEach { turn ->
                Box(
                    Modifier
                        .align(Alignment.End)
                        .fillMaxWidth(turn.said)
                        .height(S.skeletonBubble)
                        .background(C.Skeleton, S.userBubble),
                )
                Column(verticalArrangement = Arrangement.spacedBy(S.skeletonLineGap)) {
                    turn.reply.forEach { width ->
                        Box(Modifier.fillMaxWidth(width).height(S.skeletonLine).background(C.Skeleton, S.pill))
                    }
                }
            }
        }
    }
}

@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatSkeletonPreview() = HerdrTheme { Box(Modifier.background(C.Bg)) { ChatSkeleton() } }
