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
 * 命令面板（cmdpal 02 票）：`/` 触发的候选列表，停靠输入栏上方（ConfirmPanel 同款
 * Sheet 底 + 26dp 顶圆角；blocked 让位确认卡）。点选 = 补全名字不提交（参数补完
 * 手动发——ZCode 范式）；长按 = 收藏/取消（星标即时反馈，spec 决策 5）；
 * 过滤 = 前缀>子串（决策 4）。空态/失败态文案带「新装 skill 需重启会话生效」
 * caveat（决策 7：Claude 的 skill 发现是会话启动扫描）。
 */
@Composable
internal fun CommandPalettePanel(
    state: CommandCatalogUi,
    query: String,
    source: String,
    favorites: List<FavoriteCommand>,
    onPick: (String) -> Unit,
    onToggleFavorite: (String) -> Unit,
    onRetry: () -> Unit,
) {
    Column(
        Modifier
            .fillMaxWidth()
            .background(C.Sheet, S.confirmPanelTop)
            .padding(horizontal = 18.dp, vertical = 10.dp),
    ) {
        when (state) {
            CommandCatalogUi.Idle -> {}
            CommandCatalogUi.Loading -> PanelHint("命令清单加载中…", null)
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
                                    favorited = favorites.any {
                                        it.name == command.name && it.source == source
                                    },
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
 * 快捷 chips 行（cmdpal 02 票）：输入栏上方 LazyRow（Index chips 既有范式；
 * S.chip 裁形）。默认显示收藏（按会话 source 过滤——spec 决策 5）；无收藏时
 * 一枚引导 chip 常驻（指向面板的长按收藏）。点按 = 面板同款补全不提交。
 */
@Composable
internal fun CommandChipsRow(names: List<String>, onPick: (String) -> Unit) {
    LazyRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 4.dp),
    ) {
        if (names.isEmpty()) {
            item(key = "__guide__") {
                Text(
                    "输入 / 选命令 · 长按收藏成快捷",
                    fontSize = 12.5.sp,
                    color = C.T3,
                    modifier = Modifier
                        .clip(S.chip)
                        .background(C.Surf, S.chip)
                        .padding(horizontal = 15.dp, vertical = 7.dp),
                )
            }
        } else {
            items(names, key = { it }) { name ->
                Text(
                    name,
                    fontSize = 12.5.sp,
                    color = C.T2,
                    modifier = Modifier
                        .clip(S.chip) // 总规矩 7：clip 先于 background/clickable
                        .background(C.Surf, S.chip)
                        .clickable { onPick(name) }
                        .padding(horizontal = 15.dp, vertical = 7.dp),
                )
            }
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
    FavoriteCommand("code-review", "claude"),
    FavoriteCommand("tdd", "claude"),
    FavoriteCommand("archify", "zcode"),
)

/** 面板就绪态：过滤（gr 前缀命中置顶）+ 收藏星标 + 引导脚注。 */
@Preview
@Composable
internal fun CommandPaletteReadyPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            CommandPalettePanel(
                state = CommandCatalogUi.Ready(sampleCommands),
                query = "gr",
                source = "claude",
                favorites = sampleFavorites,
                onPick = {},
                onToggleFavorite = {},
                onRetry = {},
            )
        }
    }
}

/** 面板四态：加载 / 失败重试（带 caveat）/ 空清单（带 caveat）/ 无匹配。 */
@Preview
@Composable
internal fun CommandPaletteStatesPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            CommandPalettePanel(
                CommandCatalogUi.Loading,
                "",
                "claude",
                emptyList(),
                {},
                {},
                {},
            )
            CommandPalettePanel(
                CommandCatalogUi.Failed,
                "",
                "claude",
                emptyList(),
                {},
                {},
                {},
            )
            CommandPalettePanel(
                CommandCatalogUi.Ready(emptyList()),
                "",
                "claude",
                emptyList(),
                {},
                {},
                {},
            )
            CommandPalettePanel(
                CommandCatalogUi.Ready(sampleCommands),
                "zzz",
                "claude",
                emptyList(),
                {},
                {},
                {},
            )
        }
    }
}

/** chips 行三态：有收藏（按 source 过滤）/ 无收藏引导 / 与输入栏组合（选中填入后）。 */
@Preview
@Composable
internal fun CommandChipsRowPreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            CommandChipsRow(chipsFor(sampleFavorites, "claude")) {}
            CommandChipsRow(emptyList()) {}
            ComposerBar(
                draft = applyCommand("/gr", "grill-with-docs", isZcode = false),
                onDraftChange = {},
                working = false, isZcode = false, blocked = false, failed = false, elapsed = null,
                onSend = {}, onInterrupt = {}, onRetry = {},
            )
        }
    }
}
