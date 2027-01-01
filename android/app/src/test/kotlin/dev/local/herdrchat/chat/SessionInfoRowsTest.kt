package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.SessionInfo
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.ZoneOffset

/** 会话信息抽屉的行规则（session-info 02，DESIGN.md session-info-sheet）。 */
class SessionInfoRowsTest {

    private val now = 1_763_643_600_000L + (27 * 60 + 35) * 60_000L // 起点后 27 小时 35 分

    private val full = Agent(
        terminal = "t1",
        cwd = "/Users/me/Learn/herdr-chat-bridge",
        model = "opus-5-5",
        effort = "medium",
        branch = "main",
        contextUsedTokens = 730_000,
        contextWindowTokens = 1_000_000,
        tools = 1,
    )

    private val info = SessionInfo(
        startedAtMs = 1_763_643_600_000L,
        inputTokens = 200_000,
        cacheReadTokens = 197_000,
        permissionMode = "bypassPermissions",
        skills = listOf("tdd", "diagnosing-bugs", "grilling"),
        outputTokens = 1_500,
        compactions = 2,
        cacheExpiresAtMs = now + 25 * 60_000L,
    )

    @Test
    fun everyItemInPrototypeOrder() {
        assertEquals(
            listOf(
                InfoRow("模型", "opus-5-5 · medium"),
                InfoRow("项目", "herdr-chat-bridge", maxLines = 2),
                InfoRow("分支", "main", maxLines = 2),
                InfoRow("上下文", "73%（730k / 1M）"),
                InfoRow("总 token", "201k（输出 1k）"),
                InfoRow("压缩次数", "2 次"),
                InfoRow("会话时长", "27 小时 35 分"),
                InfoRow("缓存命中", "98.5%"),
                InfoRow("缓存到期", "17:00"),
                InfoRow("权限模式", "跳过所有确认", danger = true),
                InfoRow("后台", "1 个在跑"),
                InfoRow("用过的技能", "tdd · diagnosing-bugs · grilling", maxLines = 3),
            ),
            sessionInfoRows(full, info, now, ZoneOffset.UTC),
        )
    }

    @Test
    fun expiredCacheSaysSoAndOldBridgeOmitsOutput() {
        assertEquals(
            listOf(InfoRow("总 token", "200k"), InfoRow("缓存命中", "50.0%"), InfoRow("缓存到期", "已过期")),
            sessionInfoRows(
                Agent(terminal = "t1"),
                SessionInfo(inputTokens = 200_000, cacheReadTokens = 100_000, cacheExpiresAtMs = now),
                now,
                ZoneOffset.UTC,
            ),
        )
    }

    @Test
    fun missingItemsAreDroppedNotBlank() {
        // bridge 那几项还没回来（或取失败）：只出 Agent 已有的几行
        assertEquals(
            listOf(InfoRow("模型", "opus-5-5")),
            sessionInfoRows(Agent(terminal = "t1", model = "opus-5-5"), null, now),
        )
        // 全是零值：一行都不出
        assertEquals(emptyList<InfoRow>(), sessionInfoRows(Agent(terminal = "t1"), SessionInfo(), now))
    }

    @Test
    fun contextWithoutWindowShowsUsedOnly() {
        assertEquals(
            listOf(InfoRow("上下文", "45k 已用")),
            sessionInfoRows(Agent(terminal = "t1", contextUsedTokens = 45_200), null, now),
        )
    }

    @Test
    fun tokenCountsAreCompact() {
        assertEquals("980", compactTokens(980))
        assertEquals("730k", compactTokens(730_400))
        assertEquals("1M", compactTokens(1_000_000))
        assertEquals("1.2M", compactTokens(1_234_567))
    }

    @Test
    fun durationReadsInHoursAndMinutes() {
        assertEquals("不到 1 分钟", sessionDuration(59_000))
        assertEquals("35 分", sessionDuration(35 * 60_000L))
        assertEquals("2 小时 0 分", sessionDuration(2 * 3_600_000L))
        assertEquals("27 小时 35 分", sessionDuration((27 * 60 + 35) * 60_000L))
    }

    @Test
    fun permissionModesHaveChineseNamesAndOnlyBypassIsDanger() {
        val rows = listOf("default", "acceptEdits", "plan", "auto", "bypassPermissions", "somethingNew").map {
            sessionInfoRows(Agent(terminal = "t1"), SessionInfo(permissionMode = it), now).single()
        }
        assertEquals(
            listOf(
                InfoRow("权限模式", "默认（逐项确认）"),
                InfoRow("权限模式", "自动接受编辑"),
                InfoRow("权限模式", "计划模式"),
                InfoRow("权限模式", "自动模式"),
                InfoRow("权限模式", "跳过所有确认", danger = true),
                InfoRow("权限模式", "somethingNew"),
            ),
            rows,
        )
    }

    @Test
    fun cacheRateNeedsInputAndStartInFutureIsDropped() {
        // 没有输入 token：不出缓存命中；起点在「现在」之后（时钟偏差）：不出时长
        assertEquals(
            emptyList<InfoRow>(),
            sessionInfoRows(Agent(terminal = "t1"), SessionInfo(startedAtMs = now + 5_000, cacheReadTokens = 3), now),
        )
    }
}
