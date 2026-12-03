package dev.local.herdrchat.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.tooling.preview.Preview
import dev.local.herdrchat.chat.LiveBlock
import dev.local.herdrchat.net.LiveEvent.BlockKind
import dev.local.herdrchat.net.ProjectedCursor

/**
 * 你说的话的占位（message-model 05，新消息模型）：回复中途说的那句以灰色「等待中」挂在最末尾——Claude 正在写的正文
 * （光标贴着它）之后；被 Claude 接收后才出现在它被插入的位置。
 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun ChatProjectedWaitingPreview() {
    chatScreenPreview(
        previewAgent("working"),
        previewUser("跑一下测试"),
        liveBlocks = listOf(
            LiveBlock("b1", BlockKind.TEXT, "好，先跑单元测试，再看覆盖率"),
            LiveBlock("b2", BlockKind.USER_INPUT, "跑完告诉我结果", waiting = true),
        ),
        replying = true,
        projectedCursor = ProjectedCursor(replying = true, anchor = ProjectedCursor.Anchor.LiveBlock("b1")),
    )
}
