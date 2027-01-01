package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.SessionCardItem
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme

/**
 * 标准件 Preview（DESIGN.md 组件组织第 4 条）：每个标准件带变体，
 * Roborazzi 的 generateComposePreviewRobolectricTests 把这些 Preview 自动变成截图回归测试
 * （recordRoborazziDebug 出基线，改坏即红）。
 */
@Preview
@Composable
internal fun ScreenHeaderPreview() {
    HerdrTheme { ScreenHeader(title = "Inbox") }
}

@Preview
@Composable
internal fun SectionHeaderPreview() {
    HerdrTheme { SectionHeader(title = "需要你") }
}

@Preview
@Composable
internal fun DotLabelPreview() {
    HerdrTheme {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            DotLabel(color = C.Warn, text = "blocked · 2")
            DotLabel(color = C.Ok, text = "done · 11")
        }
    }
}

@Preview
@Composable
internal fun TagPreview() {
    HerdrTheme { Tag(text = "waiting") }
}

/** 单选分段钮（DESIGN.md segmented-choice）：选中段浅底黑字，未选段 secondary 色。 */
@Preview
@Composable
internal fun SegmentedChoicePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            SegmentedChoice(
                options = listOf("小", "标准", "大", "特大"),
                selected = "标准",
                onSelect = {},
                label = { it },
            )
            SegmentedChoice(
                options = listOf("小", "标准", "大", "特大"),
                selected = "特大",
                onSelect = {},
                label = { it },
            )
        }
    }
}

/** 滑动开关（DESIGN.md toggle-switch）：开 = 浅底黑钮靠右，关 = 玻璃胶囊底灰钮靠左。 */
@Preview
@Composable
internal fun ToggleSwitchPreview() {
    HerdrTheme {
        Row(Modifier.background(C.Bg).padding(16.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            ToggleSwitch(checked = true)
            ToggleSwitch(checked = false)
        }
    }
}

/** 胶囊小签与图标徽（2026-12-03，命令面板行的来源标识）：四枚来源图标徽 + 胶囊签与默认描边签对照。 */
@Preview
@Composable
internal fun TagPillAndIconBadgePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg).padding(10.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                IconBadge(HerdrIcons.SourceBuiltin, "内置")
                IconBadge(HerdrIcons.SourcePlugin, "插件")
                IconBadge(HerdrIcons.SourceSkill, "技能")
                IconBadge(HerdrIcons.SourceMcp, "MCP")
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Tag(text = "插件", pill = true)
                Tag(text = "waiting")
            }
        }
    }
}

/** 列表渐隐（android-pad 03 票）：上下缘 fade，内容超出高度时可见。 */
@Preview
@Composable
internal fun FadingEdgesPreview() {
    HerdrTheme {
        Column(
            Modifier
                .background(C.Bg)
                .height(160.dp)
                .fadingEdges(),
        ) {
            for (i in 1..12) {
                Text("列表项 $i · 上下缘渐隐", fontSize = 14.sp, color = C.T1, modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp))
            }
        }
    }
}

/** 悬浮玻璃胶囊 Tab（android-pad 05 票）：穿行于列表之上、底部留隙。 */
@Preview
@Composable
internal fun FloatingTabBarPreview() {
    HerdrTheme {
        Box(Modifier.background(C.Bg).height(240.dp)) {
            Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp)) {
                for (i in 1..10) {
                    Text("穿行的列表项 $i", fontSize = 14.sp, color = C.T2, modifier = Modifier.padding(vertical = 10.dp))
                }
            }
            FloatingTabBar(
                tabs = listOf(
                    TabSpec("Inbox", HerdrIcons.Back),
                    TabSpec("Spaces", HerdrIcons.Send),
                    TabSpec("设置", HerdrIcons.Stop),
                ),
                selected = 0,
                onSelect = {},
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 14.dp),
            )
        }
    }
}

@Preview
@Composable
internal fun EmptyStatePreview() {
    HerdrTheme { EmptyState(text = "（暂无会话记录）") }
}

@Preview
@Composable
internal fun LoadingStatePreview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            Box(Modifier.fillMaxWidth().height(96.dp)) {
                LoadingState(text = "会话加载中…")
            }
            LoadingState(text = "命令清单加载中…", fill = false)
        }
    }
}

@Preview
@Composable
internal fun RowCardPreview() {
    HerdrTheme {
        Column {
            RowCard(avatarText = "O", onClick = {}) {
                Text("三张票修法核查")
                DotLabel(color = C.Ok, text = "done · turn 377")
            }
            RowCard(
                avatarText = "O",
                onClick = {},
                dim = true,
                avatarColor = spaceIdentityColor("Octok"),
            ) {
                Text("空空间置灰")
                DotLabel(color = C.T3, text = "0 agents")
            }
        }
    }
}

@Preview
@Composable
internal fun RowCardLongTextPreview() {
    HerdrTheme {
        RowCard(avatarText = "O", onClick = {}) {
            Text("AAA-12224、AAA-12039、AAA-12225 问题分析与三张票修法核查的漫长标题截断表现")
            DotLabel(color = C.Warn, text = "working · turn 21")
        }
    }
}

// —— 会话卡片 v2（session-card-v2）截图回归：四态状态标记 / 两行子会话 + tools 角标 / 三档用量条 /
// 超长文字单行截断。相对时间取 now − 89s（恒显「1 分钟前」，保截图确定性） ——

private fun cardAgent(
    t: String,
    title: String,
    state: String?,
    turn: Long = 0,
    seen: Long = 0,
    model: String = "",
    effort: String = "",
    branch: String = "",
    used: Long = 0,
    window: Long = 0,
    tools: Long = 0,
    parent: String = "",
    isAgent: Boolean = true,
    where: String = "herdr-chat-bridge / 1",
) = Agent(
    terminal = t, title = title, where = where, state = state,
    stateSince = System.currentTimeMillis() - 89_000,
    turn = turn, seen = seen, model = model, effort = effort, branch = branch,
    contextUsedTokens = used, contextWindowTokens = window, tools = tools,
    parent = parent, isAgent = isAgent,
)

/** 四态状态标记（无状态短字、头像不挂点）：需要你红点 / 回复中黄圆环 / 完成未读绿点 / 空闲灰圆环（同一尺寸）。 */
@Preview(widthDp = 600, heightDp = 400)
@Composable
internal fun SessionCardStatusMarks600Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            SessionCard(SessionCardItem(cardAgent("s1", "mods-05 执行", "blocked")), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("s2", "Mobile 端 Expo 项目", "working")), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("s3", "Curator 同步与收藏整理", "done", turn = 5, seen = 4)), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("s4", "整理 fixtures", "idle")), onOpen = {})
        }
    }
}

/** 两行子会话（agent 黄圆环 / 普通程序灰圆环）+ tools 角标；下一张钉「99+」与父会话不在时的孤儿卡。 */
@Preview(widthDp = 600, heightDp = 440)
@Composable
internal fun SessionCardChildren600Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            SessionCard(
                SessionCardItem(
                    cardAgent("p1", "mods-05-thinking.md 执行", "blocked", model = "opus-5-5", effort = "medium", branch = "main", tools = 2),
                    children = listOf(
                        cardAgent("c1", "build · swift build -c release", null, parent = "p1", isAgent = false, where = ""),
                        cardAgent("c2", "reviewer · 两轴评审", "working", parent = "p1"),
                    ),
                ),
                onOpen = {},
            )
            SessionCard(
                SessionCardItem(
                    cardAgent("p2", "Mobile 端 React Native/Expo 项目", "working", model = "opus-5-5", effort = "high", tools = 140),
                    children = listOf(cardAgent("c3", "aaa-12459-variants", "working", parent = "p2")),
                ),
                onOpen = {},
            )
            SessionCard(
                SessionCardItem(cardAgent("c9", "orphan · 父会话已结束的普通程序", null, parent = "gone", isAgent = false)),
                onOpen = {},
            )
        }
    }
}

/** 三档用量条（<50% 绿 / 50–80% 黄 / ≥80% 红）+ 第三行「分支 · 模型 · effort」（缺项不留分隔点，分离 HEAD 为短提交号）；窗口为 0 不出条、三项都空不出行。 */
@Preview(widthDp = 600, heightDp = 500)
@Composable
internal fun SessionCardContextTiers600Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            SessionCard(SessionCardItem(cardAgent("k1", "低用量", "idle", model = "sonnet-5-5", effort = "low", branch = "main", used = 180_000, window = 1_000_000)), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("k2", "过半", "working", model = "opus-5-5", effort = "high", branch = "feature/si-01-git-branch", used = 650_000, window = 1_000_000)), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("k3", "快满了", "working", model = "opus-5-5", effort = "medium", used = 900_000, window = 1_000_000)), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("k4", "未知模型只有 effort", "done", turn = 2, seen = 2, model = "", effort = "medium", branch = "0123456", used = 1_500, window = 0)), onOpen = {})
            SessionCard(SessionCardItem(cardAgent("k5", "都没有", "idle")), onOpen = {})
        }
    }
}

/** 超长文字全部单行截断（390 宽）：title / 空间 · tab / 分支 · 模型 · effort / 子会话名。 */
@Preview(widthDp = 390, heightDp = 260)
@Composable
internal fun SessionCardLongText390Preview() {
    HerdrTheme {
        Column(Modifier.background(C.Bg)) {
            SessionCard(
                SessionCardItem(
                    cardAgent(
                        "L1",
                        "AAA-12224、AAA-12039、AAA-12225 问题分析与三张票修法核查的漫长标题截断表现",
                        "working",
                        model = "opus-5-5-very-long-suffix-for-truncation-check",
                        effort = "max-reasoning-effort-long-label",
                        branch = "feature/a-very-long-branch-name-for-truncation",
                        where = "herdr-chat-bridge-with-a-very-long-space-name / 票05 思考与消息即时显示的超长 tab 名",
                        tools = 3,
                    ),
                    children = listOf(
                        cardAgent("L2", "一个名字特别特别长的子会话用来验证单行截断而不是把卡片撑高", "working", parent = "L1"),
                        cardAgent("L3", "cargo test --all-features --release -- --nocapture && swift build -c release", null, parent = "L1", isAgent = false),
                    ),
                ),
                onOpen = {},
            )
        }
    }
}
