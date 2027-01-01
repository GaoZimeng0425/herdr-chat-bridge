package dev.local.herdrchat.chat

import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolDetailSection
import dev.local.herdrchat.net.ToolResult
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 工具呈现规则（对齐 T3 Code）：种类、行标签、整组汇总、可见性过滤。 */
class ToolPresentationTest {

    private fun tool(id: String, name: String, summary: String = "", ok: Boolean? = null) =
        Part.Tool(toolUseId = id, name = name, summary = summary, result = ok?.let { ToolResult(ok = it, preview = "out") })

    // —— 种类：Claude 内建工具与 MCP 工具名 ——

    @Test fun builtinToolKinds() {
        assertEquals(ToolKind.Command, toolKind("Bash"))
        assertEquals(ToolKind.Read, toolKind("Read"))
        assertEquals(ToolKind.Read, toolKind("NotebookRead"))
        assertEquals(ToolKind.Edit, toolKind("Edit"))
        assertEquals(ToolKind.Edit, toolKind("MultiEdit"))
        assertEquals(ToolKind.Search, toolKind("Grep"))
        assertEquals(ToolKind.Search, toolKind("Glob"))
        assertEquals(ToolKind.Web, toolKind("WebSearch"))
        assertEquals(ToolKind.Web, toolKind("WebFetch"))
        assertEquals(ToolKind.Agent, toolKind("Task"))
        assertEquals(ToolKind.Plan, toolKind("TodoWrite"))
        assertEquals(ToolKind.Ask, toolKind("AskUserQuestion"))
        assertEquals(ToolKind.Skill, toolKind("Skill"))
        assertEquals(ToolKind.Other, toolKind("SomethingNew"))
    }

    @Test fun mcpToolNameUsesLastSegment() {
        assertEquals(ToolKind.Read, toolKind("mcp__filesystem__read_file"))
        assertEquals(ToolKind.Command, toolKind("mcp__shell__execute"))
        // 没有运行时元数据，认不出的 MCP 工具如实归「其它」
        assertEquals(ToolKind.Other, toolKind("mcp__github__create_pull_request"))
    }

    // —— 行标签 ——

    @Test fun labelPrefersSummaryThenName() {
        assertEquals("读 ChatScreen.kt", toolLabel(tool("t1", "Read", "读 ChatScreen.kt")))
        assertEquals("Read", toolLabel(tool("t1", "Read", "  ")))
    }

    @Test fun labelCollapsesWhitespaceAndCapsLength() {
        assertEquals("a b c", compactLabel("  a\n\tb   c "))
        val long = "x".repeat(500)
        val label = compactLabel(long)
        assertEquals(200, label.length)
        assertEquals('…', label.last())
    }

    // —— 整组汇总：按优先级取前两类、再按首次出现序排，其余并成「另有 N 个操作」（T3 summarizeToolGroup）——

    @Test fun summaryTakesTwoKindsAndFoldsTheRest() {
        // 命令、修改优先级最高；读取、搜索各 1 次被并进「另有」
        val summary = toolGroupSummary(
            listOf(
                tool("a", "Bash"),
                tool("b", "Read"),
                tool("c", "Bash"),
                tool("d", "Edit"),
                tool("e", "Grep"),
            ),
        )
        assertEquals("跑 2 条命令、改 1 处文件，另有 2 个操作", summary)
    }

    @Test fun summaryOfTwoKindsHasNoRemainder() {
        assertEquals("跑 2 条命令、读 1 个文件", toolGroupSummary(listOf(tool("a", "Bash"), tool("b", "Read"), tool("c", "Bash"))))
    }

    @Test fun summarySinglePlanHasNoCount() {
        assertEquals("更新计划", toolGroupSummary(listOf(tool("a", "TodoWrite"))))
        assertEquals("更新计划 2 次", toolGroupSummary(listOf(tool("a", "TodoWrite"), tool("b", "TodoWrite"))))
    }

    // —— 可见性过滤 ——

    private val blocks = listOf(
        DisplayBlock.User(UiMessage(id = "u1", role = "user", ts = "", parts = emptyList())),
        DisplayBlock.Rich("a:0", "a", "先看现状"),
        DisplayBlock.Tools("tools:x", listOf(tool("x", "Read", ok = true))),
        DisplayBlock.Reasoning("reasoning:0:a", "a", "想一想"),
        DisplayBlock.Tools("tools:y,z", listOf(tool("y", "Bash", ok = false), tool("z", "Grep"))),
        DisplayBlock.Rich("b:0", "b", "结论"),
    )

    @Test fun showAllKeepsEverything() {
        assertEquals(blocks, visibleBlocks(blocks, ToolVisibility.ShowAll))
    }

    @Test fun hideSuccessfulDropsCallsOneByOne() {
        // 全成功的组整组消失；含失败、含进行中（没有结果）的组留着
        assertEquals(listOf("u1", "a:0", "reasoning:0:a", "tools:y,z", "b:0"), visibleBlocks(blocks, ToolVisibility.HideSuccessful).map { it.key })
        // 混合的组只藏掉成功的那一次
        val mixed = DisplayBlock.Tools("tools:w,v", listOf(tool("w", "Read", ok = true), tool("v", "Read")))
        assertEquals(listOf("v"), (visibleBlocks(listOf(mixed), ToolVisibility.HideSuccessful).single() as DisplayBlock.Tools).tools.map { it.toolUseId })
    }

    @Test fun hideAllDropsToolCallsButKeepsThinking() {
        assertEquals(listOf("u1", "a:0", "reasoning:0:a", "b:0"), visibleBlocks(blocks, ToolVisibility.HideAll).map { it.key })
    }

    @Test fun zenKeepsEachTurnsFinalAnswer() {
        assertEquals(listOf("u1", "b:0"), visibleBlocks(blocks, ToolVisibility.Zen).map { it.key })
    }

    @Test fun zenDoesNotSwallowEarlierTurns() {
        val twoTurns = listOf(
            blocks[0],
            blocks[1],
            blocks[2],
            blocks[5],
            DisplayBlock.User(UiMessage(id = "u2", role = "user", ts = "", parts = emptyList())),
            DisplayBlock.Rich("c:0", "c", "第二轮直接回答"),
        )
        // 第一轮留「结论」，第二轮没有工具调用、整段保留
        assertEquals(listOf("u1", "b:0", "u2", "c:0"), visibleBlocks(twoTurns, ToolVisibility.Zen).map { it.key })
    }

    @Test fun zenWithoutToolCallsKeepsEveryAnswer() {
        val noTools = blocks.filterNot { it is DisplayBlock.Tools }
        assertEquals(listOf("u1", "a:0", "b:0"), visibleBlocks(noTools, ToolVisibility.Zen).map { it.key })
    }

    @Test fun visibilityFallsBackToShowAll() {
        assertEquals(ToolVisibility.ShowAll, ToolVisibility.fromRaw(null))
        assertEquals(ToolVisibility.ShowAll, ToolVisibility.fromRaw("nonsense"))
        assertEquals(ToolVisibility.Zen, ToolVisibility.fromRaw("Zen"))
    }

    // —— 内联改动（moshi-parity 06）：改动类工具的卡点开先在行下看 diff ——

    @Test fun inlineDiffOnlyForLandedEditTools() {
        assertTrue(showsInlineDiff(tool("t1", "Edit", "改 ChatScreen.kt")))
        assertTrue(showsInlineDiff(tool("t1", "mcp__fs__apply_patch")))
        assertFalse("命令类不开内联", showsInlineDiff(tool("t1", "Bash")))
        assertFalse("读取类不开内联", showsInlineDiff(tool("t1", "Read")))
        // 进行中的卡没有调用号、取不到详情
        assertFalse(showsInlineDiff(tool("live:x1", "Edit", "改 a.ts")))
    }

    @Test fun inlineSectionsKeepOnlyDiffSectionsInOrder() {
        val file = ToolDetailSection(ToolDetailSection.Kind.Text, "文件", "a.ts")
        val diff1 = ToolDetailSection(ToolDetailSection.Kind.Diff, "改动", "- old\n+ new")
        val note = ToolDetailSection(ToolDetailSection.Kind.Note, "说明", "x")
        val diff2 = ToolDetailSection(ToolDetailSection.Kind.Diff, "改动", "@@ -1 +1 @@\n- a\n+ b")
        val detail = ToolDetail(name = "Edit", ok = true, sections = listOf(file, diff1, note, diff2))
        assertEquals(listOf(diff1, diff2), inlineDiffSections(detail))
        assertEquals(emptyList<ToolDetailSection>(), inlineDiffSections(ToolDetail("Edit", true, listOf(file))))
    }
}
