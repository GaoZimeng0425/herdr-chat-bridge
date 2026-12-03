package dev.local.herdrchat.ui.chat

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.local.herdrchat.chat.toolLabel
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.net.ToolDetail
import dev.local.herdrchat.net.ToolDetailSection
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.markdown.Mono
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** 详情页此刻的样子：还在取、取到了、取失败（可点按重试）。 */
sealed interface ToolDetailState {
    data object Loading : ToolDetailState

    data class Loaded(val detail: ToolDetail) : ToolDetailState

    data object Failed : ToolDetailState
}

internal const val TOOL_DETAIL_TAG = "tool-detail"
internal const val TOOL_DETAIL_LIST_TAG = "tool-detail-list"
internal const val TOOL_DETAIL_CHUNK_TAG = "tool-detail-chunk"
internal const val TOOL_DETAIL_RETRY_TAG = "tool-detail-retry"
internal const val TOOL_DETAIL_LOADING_TAG = "tool-detail-loading"
internal const val TOOL_DETAIL_RETRY_LABEL = "拿不到这次调用的详情 · 点按重试"

/** 一块正文至多这么多字（长文分块：一块一个文字件，几万字的段不塞进一个 Text）。 */
internal const val DETAIL_CHUNK_CHARS = 2_000

/** 整份详情的纯文本（复制用）：每段「标题 + 正文」，段间空一行。 */
internal fun detailText(detail: ToolDetail): String =
    detail.sections.joinToString("\n\n") { "${it.title}\n${it.text}" }

/**
 * 长文分块：每块至多 [maxChars] 字，按行切、不丢行；一行比一块还长的从块首起硬切。空串也给一块（调用方不用判空）。
 */
internal fun detailChunks(text: String, maxChars: Int = DETAIL_CHUNK_CHARS): List<String> {
    val chunks = mutableListOf<String>()
    val current = StringBuilder()
    fun flush() {
        if (current.isNotEmpty()) {
            chunks += current.toString()
            current.setLength(0)
        }
    }
    for (line in text.split('\n')) {
        var rest = line
        if (rest.length >= maxChars) {
            flush()
            while (rest.length >= maxChars) {
                chunks += rest.substring(0, maxChars)
                rest = rest.substring(maxChars)
            }
        }
        if (current.isNotEmpty() && current.length + 1 + rest.length > maxChars) flush()
        if (current.isNotEmpty()) current.append('\n')
        current.append(rest)
    }
    if (current.isNotEmpty() || chunks.isEmpty()) chunks += current.toString()
    return chunks
}

/** 改动段的一块：逐行着色——加的行 md-success、删的行 md-danger、`@@` 行头 tint，其余不动（用文字件自己的颜色）。 */
internal fun diffText(chunk: String): AnnotatedString = buildAnnotatedString {
    val lines = chunk.split('\n')
    lines.forEachIndexed { index, line ->
        val start = length
        append(line)
        val color = when {
            line.startsWith("+") -> C.Success
            line.startsWith("-") -> C.Danger
            line.startsWith("@@") -> C.Tint
            else -> null
        }
        if (color != null) addStyle(SpanStyle(color = color), start, length)
        if (index < lines.lastIndex) append('\n')
    }
}

/** 列表里的一行：段标题，或一段正文的一块。 */
private sealed interface DetailRow {
    val key: String

    data class Title(override val key: String, val title: String, val kind: ToolDetailSection.Kind, val first: Boolean) : DetailRow

    data class Chunk(override val key: String, val text: String, val kind: ToolDetailSection.Kind) : DetailRow
}

/** 整份详情摊成列表的行：每段 = 标题 + 若干块。 */
private fun detailRows(detail: ToolDetail): List<DetailRow> =
    detail.sections.flatMapIndexed { index, section ->
        listOf<DetailRow>(DetailRow.Title("t$index", section.title, section.kind, first = index == 0)) +
            detailChunks(section.text).mapIndexed { c, chunk -> DetailRow.Chunk("s$index-$c", chunk, section.kind) }
    }

/**
 * 整屏的工具调用详情（DESIGN.md `tool-detail`）：打开即按调用号取一次，关掉再开重取；返回键 / 返回箭头收起。
 * 承载同 image-viewer（整屏 bg 对话框），画面在 [ToolDetailContent]。
 */
@Composable
internal fun ToolDetailDialog(
    tool: Part.Tool,
    terminal: String,
    load: suspend (terminal: String, toolUseId: String) -> ToolDetail,
    onClose: () -> Unit,
) {
    var attempt by remember(tool.toolUseId) { mutableIntStateOf(0) }
    var state by remember(tool.toolUseId) { mutableStateOf<ToolDetailState>(ToolDetailState.Loading) }
    LaunchedEffect(tool.toolUseId, attempt) {
        state = ToolDetailState.Loading
        state = try {
            ToolDetailState.Loaded(load(terminal, tool.toolUseId))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            ToolDetailState.Failed
        }
    }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        ToolDetailContent(
            title = toolLabel(tool),
            state = state,
            onBack = onClose,
            onRetry = { attempt++ },
            modifier = Modifier.safeDrawingPadding(),
        )
    }
}

/**
 * 详情页的画面：顶栏（返回 + 工具标签 +「工具名 · 状态」小字 +「已复制」+ 复制钮）与三态同一块地方——
 * 取的时候「加载中…」、取到了分段正文、拿不到「点按重试」。与对话框承载分开，截图基线直接拍它。
 */
@Composable
internal fun ToolDetailContent(
    title: String,
    state: ToolDetailState,
    onBack: () -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(copied) {
        if (copied) {
            delay(COPIED_FEEDBACK_MS)
            copied = false
        }
    }
    val context = LocalContext.current
    val detail = (state as? ToolDetailState.Loaded)?.detail
    Column(modifier.fillMaxSize().background(C.Bg).testTag(TOOL_DETAIL_TAG)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 6.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) { Icon(HerdrIcons.Back, "返回", tint = C.T2) }
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    fontSize = 13.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    color = C.T1,
                )
                if (detail != null) StatusLine(detail)
            }
            if (copied) {
                Text(
                    "已复制",
                    modifier = Modifier.padding(end = 4.dp),
                    fontSize = Ty.microSize,
                    fontWeight = FontWeight.Medium,
                    color = C.Success,
                )
            }
            if (detail != null) {
                IconButton(onClick = {
                    copyText(context, detailText(detail))
                    copied = true
                }) {
                    Icon(HerdrIcons.Copy, "复制", tint = C.T2)
                }
            }
        }
        when (state) {
            ToolDetailState.Loading -> Centered("加载中…", C.T3, onTap = null, tag = TOOL_DETAIL_LOADING_TAG)
            ToolDetailState.Failed -> Centered(TOOL_DETAIL_RETRY_LABEL, C.T2, onTap = onRetry, tag = TOOL_DETAIL_RETRY_TAG)
            is ToolDetailState.Loaded -> Sections(detail!!)
        }
    }
}

/** 「工具名 · 状态」：状态 = 成功 / 失败（md-danger）/ 没有结果。 */
@Composable
private fun StatusLine(detail: ToolDetail) {
    val status = when (detail.ok) {
        true -> "成功"
        false -> "失败"
        null -> "没有结果"
    }
    Text(
        buildAnnotatedString {
            append("${detail.name} · ")
            val start = length
            append(status)
            if (detail.ok == false) addStyle(SpanStyle(color = C.Danger), start, length)
        },
        fontSize = 12.sp,
        lineHeight = 16.sp,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        color = C.T2,
    )
}

/** 居中的一行（加载中 / 点按重试）；[onTap] 给了才可点，按压裁 6dp 圆角（总规矩 7）。 */
@Composable
private fun Centered(text: String, color: Color, onTap: (() -> Unit)?, tag: String) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val base = Modifier.testTag(tag)
        if (onTap != null) {
            Text(
                text,
                fontSize = Ty.labelSize,
                color = color,
                modifier = base.clip(S.toolRowPress).clickable(onClick = onTap).padding(horizontal = 12.dp, vertical = 8.dp),
            )
        } else {
            Text(text, fontSize = Ty.labelSize, color = color, modifier = base)
        }
    }
}

/** 分段正文：按先后竖排，段标题 + 正文块；列表懒加载，几万字也只组合看得到的那几块。 */
@Composable
private fun Sections(detail: ToolDetail) {
    val rows = remember(detail) { detailRows(detail) }
    LazyColumn(
        Modifier.fillMaxSize().testTag(TOOL_DETAIL_LIST_TAG),
        contentPadding = PaddingValues(start = 18.dp, top = 6.dp, end = 18.dp, bottom = 24.dp),
    ) {
        items(rows, key = { it.key }) { row ->
            when (row) {
                is DetailRow.Title -> Text(
                    row.title,
                    fontSize = Ty.microSize,
                    fontWeight = FontWeight.Medium,
                    color = if (row.kind == ToolDetailSection.Kind.Failure) C.Danger else C.T3,
                    modifier = Modifier.padding(
                        top = if (row.first) 0.dp else S.toolDetailSectionGap,
                        bottom = S.toolDetailTitleGap,
                    ),
                )
                is DetailRow.Chunk -> {
                    val text = remember(row.key, row.text) {
                        if (row.kind == ToolDetailSection.Kind.Diff) diffText(row.text) else AnnotatedString(row.text)
                    }
                    Text(
                        text,
                        fontFamily = Mono,
                        fontSize = Ty.captionSize,
                        lineHeight = Ty.captionLine,
                        color = when (row.kind) {
                            ToolDetailSection.Kind.Text, ToolDetailSection.Kind.Failure -> C.T1
                            ToolDetailSection.Kind.Diff, ToolDetailSection.Kind.Note -> C.T2
                        },
                        modifier = Modifier.fillMaxWidth().testTag(TOOL_DETAIL_CHUNK_TAG),
                    )
                }
            }
        }
    }
}
