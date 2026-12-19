package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty

/**
 * 块下方的微标注行（DESIGN.md `block-meta`）：靠右一行，这一块的时间在前、turn 耗时签在后，中间一个「·」。
 * 两样都没有时（没有 ts 的块、也不是 turn 尾块）什么都不画、不占位。
 */
@Composable
internal fun BlockMetaLine(time: String?, turn: String?, modifier: Modifier = Modifier) {
    if (time == null && turn == null) return
    Row(
        modifier.fillMaxWidth().padding(top = S.blockMetaTop),
        horizontalArrangement = Arrangement.End,
    ) {
        if (time != null) MetaText(time)
        if (time != null && turn != null) MetaText(META_DOT)
        if (turn != null) MetaText(turn)
    }
}

@Composable
private fun MetaText(text: String) {
    Text(text, fontSize = Ty.microSize, lineHeight = Ty.captionLine, color = C.T3)
}

/** 时间与耗时签之间的分隔（前后各一个空格）。 */
internal const val META_DOT = " · "
