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

    @Test fun placeholderBlockedWinsOverFailed() {
        // blocked+failed：按钮是 Stop（打断），「点发送重试」文案会误导——重试入口在
        // 消息列表 Failed 占位上；blocked 等待确认文案让位（04 票 Spec 评审 P3）
        assertEquals(
            "等待确认中…",
            composerPlaceholder(failed = true, working = false, blocked = true, elapsed = null),
        )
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

    @Test fun placeholderIdleDefault() {
        assertEquals("发一句话…", composerPlaceholder(failed = false, working = false, elapsed = null))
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

    // —— blocked（04 票停靠式）：输入可编辑不可发，停止键分支保留（仍可打断）——

    @Test fun blockedShowsStopEvenWithDraft() {
        // 发送禁发：blocked 时不变成发送键（点了也不会发），保留停止键分支可打断
        assertEquals(ComposerButton.Stop, composerButton(working = false, draftBlank = false, blocked = true))
    }

    @Test fun blockedPlaceholderWinsOverWorking() {
        // blocked 让位等待确认文案（2026-11-22 grill 拍板，决策 8）；working 同 true
        // 钉分支序（状态单值下 blocked 与 working 互斥，此处为防御分支的排序钉）
        assertEquals(
            "等待确认中…",
            composerPlaceholder(failed = false, working = false, blocked = true, elapsed = null),
        )
        assertEquals(
            "等待确认中…",
            composerPlaceholder(failed = false, working = true, blocked = true, elapsed = "9s"),
        )
    }

    @Test fun notBlockedUnchangedBehavior() {
        // blocked=false：01 票语义原样（回归钉）
        assertEquals(ComposerButton.Send, composerButton(working = false, draftBlank = false, blocked = false))
        assertEquals(ComposerButton.Stop, composerButton(working = true, draftBlank = true, blocked = false))
        assertEquals(
            "发一句话…",
            composerPlaceholder(failed = false, working = false, blocked = false, elapsed = null),
        )
    }
}
