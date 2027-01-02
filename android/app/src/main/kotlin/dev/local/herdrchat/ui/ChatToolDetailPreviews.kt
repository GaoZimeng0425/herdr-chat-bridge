package dev.local.herdrchat.ui

import androidx.compose.runtime.Composable
import androidx.compose.ui.tooling.preview.Preview
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolDetailSection
import dev.local.herdrchat.ui.chat.ToolDetailContent
import dev.local.herdrchat.ui.chat.ToolDetailState
import dev.local.herdrchat.ui.theme.HerdrTheme

private val bashDetail = ToolDetail(
    name = "Bash",
    ok = true,
    sections = listOf(
        ToolDetailSection(ToolDetailSection.Kind.Text, "命令", "./gradlew testDebugUnitTest --tests 'dev.local.herdrchat.chat.*'"),
        ToolDetailSection(
            ToolDetailSection.Kind.Text,
            "输出",
            "BUILD SUCCESSFUL in 40s\n35 actionable tasks: 6 executed, 29 up-to-date\n\nChatStoreProjectedTest › 整串替换照画 … 通过",
        ),
        ToolDetailSection(ToolDetailSection.Kind.Text, "错误输出", "warning: unused variable 'x'"),
    ),
)

private val editDetail = ToolDetail(
    name = "Edit",
    ok = true,
    sections = listOf(
        ToolDetailSection(ToolDetailSection.Kind.Text, "文件", "/Users/demo/app/src/WorkRows.kt"),
        ToolDetailSection(
            ToolDetailSection.Kind.Diff,
            "改动",
            "@@ -120,3 +120,9 @@\n internal fun ToolLogRow(tool: Part.Tool, live: Boolean) {\n" +
                "-    var expanded by remember { mutableStateOf(false) }\n" +
                "+    var copied by remember { mutableStateOf(false) }\n" +
                "+    // 「已复制」只亮一下\n" +
                "     LaunchedEffect(copied) {",
        ),
    ),
)

@Composable
private fun toolDetailPreview(title: String, detail: ToolDetail) {
    HerdrTheme {
        ToolDetailContent(title = title, state = ToolDetailState.Loaded(detail), onBack = {}, onRetry = {})
    }
}

/** 工具调用详情（tool-detail，DESIGN.md `tool-detail`）两态：Bash 的命令 / 输出 / 错误输出，Edit 的文件 / 改动；手机 600 / pad 840。 */
@Preview(widthDp = 600, heightDp = 800)
@Composable
internal fun ToolDetailBashPreview600() = toolDetailPreview("跑一遍单测", bashDetail)

@Preview(widthDp = 840, heightDp = 800)
@Composable
internal fun ToolDetailBashPreview840() = toolDetailPreview("跑一遍单测", bashDetail)

@Preview(widthDp = 600, heightDp = 800)
@Composable
internal fun ToolDetailDiffPreview600() = toolDetailPreview("WorkRows.kt", editDetail)

@Preview(widthDp = 840, heightDp = 800)
@Composable
internal fun ToolDetailDiffPreview840() = toolDetailPreview("WorkRows.kt", editDetail)

/** 还没取到：骨架屏。 */
@Preview(widthDp = 390, heightDp = 420)
@Composable
internal fun ToolDetailLoadingPreview() = HerdrTheme {
    ToolDetailContent(title = "跑一遍单测", state = ToolDetailState.Loading, onBack = {}, onRetry = {})
}
