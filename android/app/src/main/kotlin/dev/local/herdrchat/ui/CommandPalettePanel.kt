package dev.local.herdrchat.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.FavoriteCommand
import dev.local.herdrchat.chat.PaletteCommand
import dev.local.herdrchat.chat.applyCommand
import dev.local.herdrchat.chat.chipsFor
import dev.local.herdrchat.chat.filterCommands
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

/**
 * 命令面板（cmdpal 02 票）：`/` 或 `+` 触发的候选列表。**不自带容器**——由 [ComposerBar] 的
 * panel 槽画在输入栏同一个胶囊的上半截（用户 2026-12-02 定：与 Composer 等宽同材质、是同一个
 * 组件；原先贴屏幕边的 Sheet 与输入栏毫无关系，已删）；blocked 让位确认卡。点选 = 补全名字
 * 不提交（参数补完手动发——ZCode 范式）；长按 = 收藏/取消（星标即时反馈，spec 决策 5）；
 * 过滤 = 前缀>子串（决策 4）。空态/失败态文案带「新装 skill 需重启会话生效」
 * caveat（决策 7：Claude 的 skill 发现是会话启动扫描）。
 */
@Composable
internal fun CommandPalettePanel(
    state: CommandCatalogUi,
    query: String,
    favorites: List<FavoriteCommand>,
    onPick: (String) -> Unit,
    onToggleFavorite: (String) -> Unit,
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
            CommandCatalogUi.Loading -> LoadingState("命令清单加载中…", fill = false)
            CommandCatalogUi.Failed -> PanelHint(
                "清单拉取失败 · 点此重试",
                // caveat 是「清单=磁盘实况」的空态语义，失败态挂它会错位
                hint = null,
                onTap = onRetry,
            )
            is CommandCatalogUi.Ready -> {
                if (state.commands.isEmpty()) {
                    PanelHint("无可用 skill", hint = "新装 skill 需重启会话生效")
                } else {
                    val filtered = remember(state.commands, query) {
                        filterCommands(state.commands, query)
                    }
                    if (filtered.isEmpty()) {
                        PanelHint("无匹配 skill", hint = null)
                    } else {
                        Column(
                            Modifier
                                .heightIn(max = 268.dp)
                                .verticalScroll(rememberScrollState()),
                        ) {
                            filtered.forEach { command ->
                                CommandRow(
                                    command = command,
                                    favorited = favorites.any { it.name == command.name },
                                    onPick = { onPick(command.name) },
                                    onToggleFavorite = { onToggleFavorite(command.name) },
                                )
                            }
                        }
                        // 截断如实告知（filterCommands 有上限；无上限重数一次只为计数）
                        val matchTotal = remember(state.commands, query) {
                            filterCommands(state.commands, query, limit = Int.MAX_VALUE).size
                        }
                        // 引导脚注：长按收藏是隐藏手势，面板常驻一行提示
                        Text(
                            if (matchTotal > filtered.size) {
                                "还有 ${matchTotal - filtered.size} 条未显示 · 点选补全 · 长按收藏"
                            } else {
                                "点选补全 · 长按收藏"
                            },
                            fontSize = 10.5.sp,
                            color = C.T3,
                            modifier = Modifier.padding(top = 6.dp, start = 10.dp),
                        )
                    }
                }
            }
        }
    }
}

/** 面板行：name（+scope 小签）+ description 单行摘要；已收藏星标在尾。
 *  交互态裁形照总规矩 7（S.rowCard 同形）。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CommandRow(
    command: PaletteCommand,
    favorited: Boolean,
    onPick: () -> Unit,
    onToggleFavorite: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(S.rowCard)
            .combinedClickable(onClick = onPick, onLongClick = onToggleFavorite)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    command.name,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = C.T1,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                // user 是绝对多数不标；project/system 提示清单口径（proto scope 原词表）
                when (command.scope) {
                    "project" -> Tag("项目")
                    "system" -> Tag("系统")
                }
            }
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
        if (favorited) {
            Icon(HerdrIcons.Star, "已收藏", tint = C.T3, modifier = Modifier.size(14.dp))
        }
    }
}

/** 面板单行提示（加载/失败/空态）；hint 是次行 caveat；onTap 非空即可点（失败重试）。 */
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

/**
 * 快捷 chips 行（cmdpal 02 票）：输入栏上方 LazyRow（S.chip 裁形），首尾与输入坞外缘对齐
 * （contentPadding 16dp = 输入坞的左右边距）。只显示收藏（全局列表——spec 决策 5）；无收藏时整行不出现——
 * `/` 入口提示在输入栏占位符（2026-11-28 真机反馈：引导胶囊多余）。
 * 点按 = 面板同款补全不提交。
 */
@Composable
internal fun CommandChipsRow(names: List<String>, onPick: (String) -> Unit) {
    if (names.isEmpty()) return
    LazyRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 4.dp),
    ) {
        items(names, key = { it }) { name ->
            Text(
                name,
                fontSize = 12.5.sp,
                color = C.T2,
                modifier = Modifier
                    .pillGlass(S.chip) // 总规矩 7：裁形在 clickable 之前
                    .clickable { onPick(name) }
                    .padding(horizontal = 15.dp, vertical = 7.dp),
            )
        }
    }
}

// —— Roborazzi 基线（cmdpal 02 票：面板弹出/过滤/选中填入/chips 行；@Preview 由
// generateComposePreviewRobolectricTests 自动变截图回归，基线在 test resources）——

private val sampleCommands = listOf(
    PaletteCommand("code-review", "两轴代码评审：Standards + Spec", scope = "project"),
    PaletteCommand("grill-with-docs", "拷问打磨想法（有仓库版）", scope = "project"),
    PaletteCommand("grill-me", "stateless 拷问", scope = "user"),
    PaletteCommand("regression-test", "修 bug 先写失败回归测试", scope = "project"),
    PaletteCommand("tdd", "红绿切片驱动", scope = "user"),
    PaletteCommand("to-spec", "出规格", scope = "system"),
)

private val sampleFavorites = listOf(
    FavoriteCommand("code-review"),
    FavoriteCommand("tdd"),
    FavoriteCommand("archify"),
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
                favorites = emptyList(),
                onPick = {},
                onToggleFavorite = {},
                onRetry = {},
            )
        },
    )
}

/** 面板就绪态（与 Composer 同一个胶囊）：过滤（gr 前缀命中置顶）+ 收藏星标 + 引导脚注。 */
@Preview
@Composable
internal fun CommandPaletteReadyPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            ComposerBar(
                draft = "/gr",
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
                        query = "gr",
                        favorites = sampleFavorites,
                        onPick = {},
                        onToggleFavorite = {},
                        onRetry = {},
                    )
                },
            )
        }
    }
}

/** 面板四态（各与 Composer 合成一个胶囊）：加载 / 失败重试 / 空清单（带 caveat）/ 无匹配。 */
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

/** chips 行：有收藏 / 无收藏（整行不出现）/ 与输入栏组合（选中填入后）。 */
@Preview
@Composable
internal fun CommandChipsRowPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            CommandChipsRow(chipsFor(sampleFavorites)) {}
            CommandChipsRow(emptyList()) {}
            ComposerBar(
                draft = applyCommand("/gr", "grill-with-docs"),
                onDraftChange = {},
                working = false,
                failed = false,
                elapsed = null,
                onSend = {},
                onInterrupt = {},
                onRetry = {},
            )
        }
    }
}
