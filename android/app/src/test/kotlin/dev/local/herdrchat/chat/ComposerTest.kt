package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Test

/** 发送键三态 + 占位符文案 + 已工作计时（chatv2 01 票，spec 决策 1/2/8）。 */
class ComposerTest {

    // —— 发送键三态：showStop = working && 空草稿 ——

    @Test fun idleBlankShowsSend() {
        assertEquals(ComposerButton.Send, composerButton(working = false, draftBlank = true))
    }

    @Test fun idleWithDraftShowsSend() {
        assertEquals(ComposerButton.Send, composerButton(working = false, draftBlank = false))
    }

    @Test fun workingBlankShowsStop() {
        assertEquals(ComposerButton.Stop, composerButton(working = true, draftBlank = true))
    }

    @Test fun workingWithDraftShowsSendAsQueue() {
        assertEquals(ComposerButton.Send, composerButton(working = true, draftBlank = false))
    }

    // —— 占位符：发送失败 > working（计时 + 排队提示合一）> 默认 ——

    @Test fun placeholderFailedNext() {
        assertEquals("发送失败，点发送重试", composerPlaceholder(failed = true, working = false, elapsed = null))
    }

    @Test fun placeholderWorkingShowsTimerAndQueueHint() {
        assertEquals(
            "已工作 3m05s · 继续输入将排队",
            composerPlaceholder(failed = false, working = true, elapsed = "3m05s"),
        )
    }

    @Test fun placeholderWorkingWithoutAnchorShowsQueueHintOnly() {
        // 旧 bridge 无迁移锚（stateSince=0）：不显计时，排队提示保留
        assertEquals("继续输入将排队…", composerPlaceholder(failed = false, working = true, elapsed = null))
    }

    @Test fun placeholderIdleHintsSlashCommands() {
        // 入口提示进占位符（2026-11-28 真机反馈：输入栏上方不再摆引导胶囊）
        assertEquals("发一句话 · 输入 / 选命令", composerPlaceholder(failed = false, working = false, elapsed = null))
    }

    // —— 已工作计时文案：s / m:ss / h:mm；锚缺失 → null；未来时刻夹到 0 ——

    @Test fun elapsedSeconds() {
        assertEquals("42s", workingElapsed(nowMs = 10_042_000, sinceMs = 10_000_000))
    }

    @Test fun elapsedMinutes() {
        assertEquals("3m05s", workingElapsed(nowMs = 10_000_000 + (3 * 60 + 5) * 1000, sinceMs = 10_000_000))
    }

    @Test fun elapsedHours() {
        assertEquals("1h07m", workingElapsed(nowMs = 10_000_000 + (3600 + 7 * 60) * 1000, sinceMs = 10_000_000))
    }

    @Test fun elapsedNullWithoutAnchor() {
        assertEquals(null, workingElapsed(nowMs = 10_000_000, sinceMs = 0))
    }

    @Test fun elapsedClampsFutureClockSkew() {
        assertEquals("0s", workingElapsed(nowMs = 9_999_000, sinceMs = 10_000_000))
    }
}
