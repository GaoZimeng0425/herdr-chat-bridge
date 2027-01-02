package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.PaletteCommand
import dev.local.herdrchat.chat.commandScopeLabel
import dev.local.herdrchat.chat.filterCommands
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/**
 * 命令面板：`/` 或 `+` 触发的候选列表。**不自带容器**——由 [ComposerBar] 的 panel 槽画在
 * 输入栏同一个胶囊的上半截（用户 2026-12-02 定：与 Composer 等宽同材质、是同一个组件）；
 * blocked 让位确认卡。清单来自 Claude Code Mods `$.command.list()`，按原生序全量列出，
 * 每行左端一枚来源图标徽、右端一枚胶囊小签（内置 / 插件 / 技能 / MCP，用户 2026-12-03 定）；
 * 点选 = 补全名字不提交；过滤 = 前缀>子串。
 */
@Composable
internal fun CommandPalettePanel(
    state: CommandCatalogUi,
    query: String,
    onPick: (String) -> Unit,
    onRetry: () -> Unit,
) {
    // 内距与 Composer 输入行同款 5dp：面板行与 + / 输入 / 发送 那一行左右同宽（标记挂在内距之后，量到的是面板内容）
    Column(
        Modifier
            .fillMaxWidth()
            .padding(5.dp)
            .testTag(COMMAND_PALETTE_TAG),
    ) {
        when (state) {
            CommandCatalogUi.Idle -> {}
            CommandCatalogUi.Loading -> PaletteSkeleton()
            CommandCatalogUi.Failed -> PanelHint(
                "清单拉取失败 · 点此重试",
                hint = null,
                onTap = onRetry,
            )
            is CommandCatalogUi.Ready -> {
                if (state.commands.isEmpty()) {
                    PanelHint(
                        "无可用命令 · 点此刷新",
                        // 清单按会话上报（命令随会话而异）：别的会话重载过插件不算，必须说清是「这条会话」
                        hint = "这条会话还没上报命令清单：在它的终端里敲 /reload-plugins，几秒后点这里",
                        onTap = onRetry,
                    )
                } else {
                    val filtered = remember(state.commands, query) {
                        filterCommands(state.commands, query)
                    }
                    if (filtered.isEmpty()) {
                        PanelHint("无匹配命令", hint = null)
                    } else {
                        LazyColumn(Modifier.heightIn(max = PaletteListMax)) {
                            itemsIndexed(filtered, key = { index, command -> "$index:${command.name}" }) { _, command ->
                                CommandRow(
                                    command = command,
                                    onPick = { onPick(command.name) },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** 候选列的限高：再多就内滚。 */
private val PaletteListMax = 268.dp

/** 清单还没来时的骨架：几行「图标徽 + 名字与说明 + 小签」，内距同 [CommandRow]；高同满屏的候选列，放不下从下面裁，到了面板不跳。 */
@Composable
private fun PaletteSkeleton() {
    SkeletonArea(
        "命令清单加载中…",
        Modifier.fillMaxWidth().height(PaletteListMax).clipToBounds().wrapContentHeight(Alignment.Top, unbounded = true),
    ) {
        PaletteSkeletonRows.forEach { (name, description) ->
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                SkeletonBar(Modifier.width(S.iconBadge), height = S.iconBadge, raised = true)
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    SkeletonText(Modifier.fillMaxWidth(name), raised = true)
                    SkeletonText(Modifier.fillMaxWidth(description), raised = true)
                }
                SkeletonBar(Modifier.width(36.dp), height = S.skeletonLine, raised = true)
            }
        }
    }
}

/** 每行名字与说明各占多宽。 */
private val PaletteSkeletonRows = listOf(0.3f to 0.62f, 0.48f to 0.8f, 0.36f to 0.5f, 0.42f to 0.72f, 0.28f to 0.58f)

/** 来源 → 图标徽（与 [commandScopeLabel] 同一套来源词表；认不出的来源不出徽）。 */
private fun PaletteCommand.sourceIcon(): ImageVector? = when (scope) {
    "builtin" -> HerdrIcons.SourceBuiltin
    "plugin" -> HerdrIcons.SourcePlugin
    "user" -> HerdrIcons.SourceSkill
    "mcp" -> HerdrIcons.SourceMcp
    else -> null
}

/** 面板行：左端来源图标徽，中间 name + description 单行摘要，右端来源胶囊小签（内置 / 插件 / 技能 / MCP）。
 *  交互态裁形照总规矩 7（S.rowCard 同形）。 */
@Composable
private fun CommandRow(
    command: PaletteCommand,
    onPick: () -> Unit,
) {
    val label = commandScopeLabel(command.scope)
    Row(
        Modifier
            .fillMaxWidth()
            .clip(S.rowCard)
            .clickable(onClick = onPick)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        command.sourceIcon()?.let { icon -> IconBadge(icon, label) }
        Column(Modifier.weight(1f)) {
            Text(
                command.name,
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
                color = C.T1,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (command.description.isNotBlank()) {
                Text(
                    command.description,
                    fontSize = 11.5.sp,
                    color = C.T3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 1.dp),
                )
            }
        }
        label?.let { Tag(it, pill = true) }
    }
}

/** 面板单行提示（加载/失败/空态）；hint 是次行说明；onTap 非空即可点（重试/刷新）。 */
@Composable
private fun PanelHint(text: String, hint: String?, onTap: (() -> Unit)? = null) {
    Column(
        Modifier
            .fillMaxWidth()
            .then(
                if (onTap != null) {
                    Modifier
                        .clip(S.rowCard)
                        .clickable { onTap() }
                } else {
                    Modifier
                },
            )
            .padding(horizontal = 10.dp, vertical = 10.dp),
    ) {
        Text(text, fontSize = 13.sp, color = if (onTap != null) C.Tint else C.T2)
        if (hint != null) {
            Text(hint, fontSize = 10.5.sp, color = C.T3, modifier = Modifier.padding(top = 3.dp))
        }
    }
}

// —— Roborazzi 基线（@Preview 由 generateComposePreviewRobolectricTests 自动变截图回归）——

private val sampleCommands = listOf(
    PaletteCommand("compact", "压缩当前上下文", scope = "builtin"),
    PaletteCommand("grill-with-docs", "拷问打磨想法（有仓库版）", scope = "user"),
    PaletteCommand("slack:standup", "生成 Slack 站会总结", scope = "plugin"),
    PaletteCommand("docs:search", "检索内部文档", scope = "mcp"),
    PaletteCommand("regression-test", "修 bug 先写失败回归测试", scope = "user"),
)

/** 面板与 Composer 合成的胶囊（截图基线用）：面板开在 [state] 态，草稿 [draft]。 */
@Composable
private fun DockedPalettePreview(state: CommandCatalogUi, query: String, draft: String = "") {
    ComposerBar(
        draft = draft,
        onDraftChange = {},
        working = false,
        failed = false,
        elapsed = null,
        onSend = {},
        onInterrupt = {},
        onRetry = {},
        panel = {
            CommandPalettePanel(
                state = state,
                query = query,
                onPick = {},
                onRetry = {},
            )
        },
    )
}

/** 面板就绪态（与 Composer 同一个胶囊）：四类来源标签在右端。 */
@Preview
@Composable
internal fun CommandPaletteReadyPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ComposerBar(
                draft = "/",
                onDraftChange = {},
                working = false,
                failed = false,
                elapsed = null,
                onSend = {},
                onInterrupt = {},
                onRetry = {},
                panel = {
                    CommandPalettePanel(
                        state = CommandCatalogUi.Ready(sampleCommands),
                        query = "",
                        onPick = {},
                        onRetry = {},
                    )
                },
            )
        }
    }
}

/** 面板四态（各与 Composer 合成一个胶囊）：加载 / 失败重试 / 空清单 / 无匹配。 */
@Preview
@Composable
internal fun CommandPaletteStatesPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            DockedPalettePreview(CommandCatalogUi.Loading, "")
            DockedPalettePreview(CommandCatalogUi.Failed, "")
            DockedPalettePreview(CommandCatalogUi.Ready(emptyList()), "")
            DockedPalettePreview(CommandCatalogUi.Ready(sampleCommands), "zzz", draft = "/zzz")
        }
    }
}
