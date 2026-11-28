package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolResult
import dev.local.herdrchat.ui.chat.ThinkingBlock
import dev.local.herdrchat.ui.chat.ToolLogGroup
import dev.local.herdrchat.ui.chat.ToolLogRow
import dev.local.herdrchat.ui.chat.UserBubble
import dev.local.herdrchat.ui.markdown.MarkdownContent
import dev.local.herdrchat.ui.markdown.MdCodeFrame
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

// —— 消息样式各件的 Roborazzi 基线（对齐 T3 Code 手机端，2026-11-28）——
// @Preview 由 generateComposePreviewRobolectricTests 自动变截图回归，基线在 test resources。

private val GALLERY = """
## 标题二级

正文 16sp，**粗体**靠字重区分，`行内代码` 等宽无底色，[链接](https://example.com) 不带下划线。

- 无序列表第一项
- 无列表第二项，带 `code`

1. 有序列表
2. 第二项

> 引用块：左侧竖线，文字与正文同色。

| 列一 | 列二 |
|------|------|
| a | b |
| c | d |

---

```kotlin
// 语法高亮
fun greet(name: String): Int {
    val message = "hi ${'$'}name"
    println(message)
    return 42
}
```

结束段落。
""".trimIndent()

/** markdown 各组件一览：标题、粗体、行内代码、链接、两种列表、引用、表格、分隔线、代码块。 */
@Preview(widthDp = 360, heightDp = 640)
@Composable
internal fun MarkdownGalleryPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(horizontal = 18.dp, vertical = 8.dp)) {
            MarkdownContent(GALLERY)
        }
    }
}

/** 代码块：头部栏（语言名 / 换行 / 复制）+ 等宽正文；长行默认横向滚动不折行。 */
@Preview(widthDp = 360, heightDp = 360)
@Composable
internal fun CodeFramePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(horizontal = 18.dp, vertical = 8.dp)) {
            MdCodeFrame(
                code = "sh ./gradlew assembleDebug --no-daemon  # 这一行很长很长很长很长很长很长很长很长，默认不折行、可以左右滚动",
                language = "shell",
            )
            MdCodeFrame(code = "SELECT * FROM users;", language = "sql")
        }
    }
}

private fun tool(id: String, name: String, summary: String, result: ToolResult? = null) =
    Part.Tool(toolUseId = id, name = name, summary = summary, result = result)

private val done = ToolResult(ok = true, preview = "BUILD SUCCESSFUL in 40s\n35 actionable tasks: 6 executed, 29 up-to-date")
private val failed = ToolResult(ok = false, preview = "error: unresolved reference: foo\n    val x = foo()")

private val group = listOf(
    tool("a", "Bash", "跑一遍单测", done),
    tool("b", "Read", "读 ChatScreen.kt", ToolResult(ok = true)),
    tool("c", "Grep", "找 StreamingCursor 的引用", ToolResult(ok = true)),
    tool("d", "Edit", "改 ChatScreen.kt 的列表初值", ToolResult(ok = true)),
    tool("e", "Bash", "编译验证", failed),
)

/** 工作日志三层：单次调用（行即全部）/ 组头汇总 / 展开后的逐行（一行点开看输出）。 */
@Preview(widthDp = 360, heightDp = 620)
@Composable
internal fun ToolLogPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(horizontal = 18.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ToolLogRow(tool("x", "WebSearch", "查 Compose LazyList 初值行为", ToolResult(ok = true)), live = false)
            ToolLogGroup(tools = group, working = false)
            ToolLogGroup(tools = group, working = false, initiallyExpanded = true)
            ToolLogRow(tool("y", "Bash", "跑一遍单测", done), live = false, initiallyExpanded = true)
            ToolLogRow(tool("z", "Bash", "编译验证", failed), live = false, initiallyExpanded = true)
        }
    }
}

/** 进行中：组头显示当前在跑的那件事并带微光；单次调用同理。 */
@Preview(widthDp = 360, heightDp = 220)
@Composable
internal fun ToolLogLivePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(horizontal = 18.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ToolLogGroup(tools = group + tool("f", "Bash", "跑一遍单测"), working = true)
            ToolLogGroup(tools = listOf(tool("p", "Bash", "跑一遍单测")), working = true)
            ToolLogGroup(tools = group.dropLast(1), working = true)
        }
    }
}

/** 思考块：进行中文本摊开；结束后收起成一行。 */
@Preview(widthDp = 360, heightDp = 300)
@Composable
internal fun ThinkingBlocksPreview() {
    val thought = (1..12).joinToString("\n\n") { "第 $it 段思考：考虑布局、间距与两源精度差的取舍，逐项排查候选方案。" }
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(horizontal = 18.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            ThinkingBlock(text = "先确认协议里已有的字段，再决定要不要动服务端。", streaming = true)
            ThinkingBlock(text = thought, streaming = false)
            ThinkingBlock(text = "", streaming = false)
        }
    }
}

/** 用户气泡：短消息 / 过长消息默认折叠并给「展开」。 */
@Preview(widthDp = 360, heightDp = 520)
@Composable
internal fun UserBubblesPreview() {
    val long = (1..30).joinToString("\n") { "第 $it 行：这是一条很长的用户消息，用来展示折叠。" }
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(horizontal = 18.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            UserBubble(UiMessage(id = "s", role = "user", ts = "", parts = listOf(Part.Text("把 `make-signing-cert.sh` 改成 10 年期稳定自签证书\n顺便把 `build.sh` 的回退去掉"))), showQueued = false, onRetry = {})
            UserBubble(UiMessage(id = "l", role = "user", ts = "", parts = listOf(Part.Text(long))), showQueued = false, onRetry = {})
        }
    }
}
