package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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

@Preview
@Composable
internal fun SourceBadgePreview() {
    HerdrTheme {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            SourceBadge(source = "zcode")
            SourceBadge(source = "claude")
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
