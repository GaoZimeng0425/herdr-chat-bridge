package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.LocalTextStyle
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.ui.markdown.mdShimmer
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/*
 * 骨架屏标准件（DESIGN.md `skeleton`，总规矩 8「等内容先用骨架屏」）：照真内容的位置与尺寸摆灰条，到了原地换上。
 * 各处的骨架用这里的条和微光拼，不私写灰块。
 */

/** 扫过骨架的亮带有多亮：大片色块，比文字上的微光淡得多。 */
private const val SKELETON_HIGHLIGHT = 0.1f

/** 骨架屏上那道淡淡的亮带，挂在整片骨架上。 */
@Composable
fun Modifier.skeletonShimmer(): Modifier = mdShimmer(SKELETON_HIGHLIGHT, S.skeletonShimmer, slanted = false)

/** 一片骨架：带微光，里面的灰条读屏一律不念，只念 [label]（如「命令清单加载中…」）。 */
@Composable
fun SkeletonArea(
    label: String,
    modifier: Modifier = Modifier,
    verticalArrangement: Arrangement.Vertical = Arrangement.Top,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier.clearAndSetSemantics { contentDescription = label }.skeletonShimmer(),
        verticalArrangement = verticalArrangement,
        content = content,
    )
}

/** 一条灰条（宽由 [modifier] 给）：正文一行 = skeleton-line，小字一行 = skeleton-line-small。[raised] = 摆在卡片或面板底上，用亮一档的灰。 */
@Composable
fun SkeletonBar(modifier: Modifier = Modifier, height: Dp = S.skeletonLine, raised: Boolean = false, shape: Shape = S.pill) {
    Box(modifier.height(height).background(if (raised) C.SkeletonRaised else C.Skeleton, shape))
}

/** 一行文字的骨架：占满真文字那一行的高（[line] 缺省 = 没单独设行高的 Text 用的那个，跟着字号缩放走），灰条居中；宽由 [modifier] 给。 */
@Composable
fun SkeletonText(
    modifier: Modifier = Modifier,
    line: TextUnit = LocalTextStyle.current.lineHeight,
    height: Dp = S.skeletonLineSmall,
    raised: Boolean = false,
) {
    Box(modifier.height(lineHeight(line)), contentAlignment = Alignment.Center) {
        SkeletonBar(Modifier.fillMaxWidth(), height = height, raised = raised)
    }
}

/** 一行文字有多高。 */
@Composable
internal fun lineHeight(line: TextUnit = LocalTextStyle.current.lineHeight): Dp = with(LocalDensity.current) { line.toDp() }

/** 几行等宽小字（终端画面、工具详情、内联改动）：[widths] = 每行占多宽，行高同 md-caption。 */
@Composable
fun SkeletonCodeLines(widths: List<Float>, raised: Boolean = false) {
    Column { widths.forEach { SkeletonText(Modifier.fillMaxWidth(it), line = Ty.captionLine, raised = raised) } }
}

/** 会话列表（Inbox、搜索页、空间内页）连接中的骨架：一条分组标题 + 几张会话卡。 */
@Composable
fun SessionListSkeleton() = CardListSkeleton("会话列表加载中…") {
    SkeletonText(Modifier.padding(start = 34.dp, top = 18.dp, bottom = 8.dp).width(36.dp))
    repeat(SKELETON_CARDS) { index ->
        CardSkeleton(Alignment.Top) {
            SkeletonBar(Modifier.padding(top = 2.dp).width(S.contextRing), height = S.contextRing, raised = true)
            CardSkeletonLines(index, listOf(0.62f, 0.44f, 0.52f))
            SkeletonText(Modifier.padding(top = 2.dp, start = 8.dp).width(40.dp), raised = true)
        }
    }
}

/** 空间列表连接中的骨架：几张空间行卡片。 */
@Composable
fun SpaceListSkeleton() = CardListSkeleton("空间列表加载中…") {
    repeat(SKELETON_CARDS) { index ->
        CardSkeleton(Alignment.CenterVertically) {
            SkeletonBar(Modifier.width(S.contextRing), height = S.contextRing, raised = true, shape = S.avatar)
            CardSkeletonLines(index, listOf(0.4f, 0.66f))
            SkeletonBar(Modifier.width(S.skeletonLineSmall), height = S.skeletonLineSmall, raised = true)
        }
    }
}

/** 一列卡片的骨架：比视口高就从下面裁掉。 */
@Composable
private fun CardListSkeleton(label: String, content: @Composable ColumnScope.() -> Unit) {
    Box(Modifier.fillMaxSize().clipToBounds()) {
        SkeletonArea(label, Modifier.fillMaxWidth().wrapContentHeight(Alignment.Top, unbounded = true), content = content)
    }
}

/** 一张卡：外壳与内距同 RowCard / SessionCard。 */
@Composable
private fun CardSkeleton(verticalAlignment: Alignment.Vertical, content: @Composable RowScope.() -> Unit) {
    Row(
        Modifier.rowCardShell().padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = verticalAlignment,
        horizontalArrangement = Arrangement.spacedBy(13.dp),
        content = content,
    )
}

/** 卡片中间几行字：首行是标题，[widths] = 各占多宽；隔一张卡短一点，免得几张卡一模一样。 */
@Composable
private fun RowScope.CardSkeletonLines(card: Int, widths: List<Float>) {
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        widths.forEachIndexed { index, width ->
            SkeletonText(
                Modifier.fillMaxWidth(if (card % 2 == 0) width else width * 0.8f),
                height = if (index == 0) S.skeletonLine else S.skeletonLineSmall,
                raised = true,
            )
        }
    }
}

/** 摆得比最高的手机还高。 */
private const val SKELETON_CARDS = 14

@Preview(widthDp = 360, heightDp = 420)
@Composable
internal fun SessionListSkeletonPreview() = HerdrTheme { Box(Modifier.background(C.Bg)) { SessionListSkeleton() } }

@Preview(widthDp = 360, heightDp = 300)
@Composable
internal fun SpaceListSkeletonPreview() = HerdrTheme { Box(Modifier.background(C.Bg)) { SpaceListSkeleton() } }
