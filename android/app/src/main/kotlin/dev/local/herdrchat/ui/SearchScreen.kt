package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.searchSessions
import dev.local.herdrchat.chat.searchSpaces
import dev.local.herdrchat.chat.spaceKey
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.HerdrTheme
import dev.local.herdrchat.ui.theme.S

private const val ENTRY_PLACEHOLDER = "搜索会话、空间、目录"

/** 搜索框外形（DESIGN.md search-box）：surface-row 底 + input-field 圆角整条裁形。 */
private fun Modifier.searchBoxShape(): Modifier = clip(S.inputField).background(C.Surf)

/** Inbox 标题下常驻的搜索入口（只读）：整条可点，进搜索页。 */
@Composable
fun SearchEntry(onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .searchBoxShape()
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = "搜索会话和空间" }
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(HerdrIcons.Search, contentDescription = null, tint = C.T3, modifier = Modifier.size(16.dp))
        Text(ENTRY_PLACEHOLDER, fontSize = 14.sp, color = C.T3, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * 搜索页（parity-1-discover 04）：返回钮 + 输入框；结果分「会话」（会话卡片，Inbox 同序摊平、带子会话）
 * 与「空间」（空间行）两组。空词 = 全部列表。点会话 / 子会话交给 [onOpen]（去向同 Inbox），点空间交给 [onOpenSpace]；
 * 回车只收起键盘，不跳转。
 */
@Composable
fun SearchScreen(
    snapshot: Snapshot,
    onBack: () -> Unit,
    onOpen: (Agent) -> Unit,
    onOpenSpace: (String) -> Unit,
    initialQuery: String = "",
    autoFocus: Boolean = true,
) {
    var query by rememberSaveable { mutableStateOf(initialQuery) }
    val sessions = searchSessions(snapshot.agents, query)
    val spaces = searchSpaces(snapshot.spaces, query)

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = 6.dp, end = 16.dp, top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconButton(onClick = onBack) {
                Icon(HerdrIcons.Back, contentDescription = "返回", tint = C.T2)
            }
            SearchField(query = query, onQueryChange = { query = it }, autoFocus = autoFocus, modifier = Modifier.weight(1f))
        }

        if (sessions.isEmpty() && spaces.isEmpty()) {
            // 空词也空、或两张表本来就空 = 根本没有数据：沿用 Inbox 的说法（没连上 / hc 没通 / 没会话），不说「没搜到」
            val noData = snapshot.agents.isEmpty() && snapshot.spaces.isEmpty()
            if (query.isBlank() || noData) {
                NoSessionsState(snapshot)
            } else {
                CardArea(bottom = S.listClearance) { EmptyCard("没有匹配的会话或空间", detail = "换个词试试", icon = HerdrIcons.Search) }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fadingEdges(),
                // 悬浮胶囊留隙（glass.list-clearance；pad 左栏胶囊穿行其下）
                contentPadding = PaddingValues(bottom = S.listClearance),
            ) {
                if (sessions.isNotEmpty()) {
                    item(key = "h:sessions") { SectionHeader("会话") }
                    items(sessions, key = { "s:" + it.agent.terminal }) { card -> SessionCard(item = card, onOpen = onOpen) }
                }
                if (spaces.isNotEmpty()) {
                    item(key = "h:spaces") { SectionHeader("空间") }
                    // key 用空间的身份：重名的空间是两行，按名字做 key 会撞
                    items(spaces, key = { "p:" + spaceKey(it) }) { space -> SpaceRow(space, onClick = { onOpenSpace(spaceKey(space)) }) }
                }
            }
        }
    }
}

/** 搜索页顶部输入框：进页自动聚焦弹键盘；回车（搜索键）只收起键盘；有词时右端清除钮。 */
@Composable
private fun SearchField(query: String, onQueryChange: (String) -> Unit, autoFocus: Boolean, modifier: Modifier = Modifier) {
    val focusRequester = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    // 只在第一次进页时聚焦弹键盘：从会话返回搜索页（状态随返回栈恢复）不再弹，免得盖住刚才的结果
    var focusedOnce by rememberSaveable { mutableStateOf(false) }
    if (autoFocus && !focusedOnce) {
        LaunchedEffect(Unit) {
            focusRequester.requestFocus()
            keyboard?.show()
            focusedOnce = true
        }
    }
    Row(
        modifier.searchBoxShape().padding(start = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Icon(HerdrIcons.Search, contentDescription = null, tint = C.T3, modifier = Modifier.size(16.dp))
        BasicTextField(
            value = query,
            onValueChange = onQueryChange,
            modifier = Modifier.weight(1f).focusRequester(focusRequester),
            singleLine = true,
            cursorBrush = SolidColor(C.Tint),
            textStyle = TextStyle(fontSize = 14.sp, color = C.T1),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { keyboard?.hide() }),
            decorationBox = { field ->
                Box(Modifier.heightIn(min = 40.dp), contentAlignment = Alignment.CenterStart) {
                    if (query.isEmpty()) {
                        Text(ENTRY_PLACEHOLDER, fontSize = 14.sp, color = C.T3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    field()
                }
            },
        )
        if (query.isNotEmpty()) {
            Box(
                // 40dp 与输入框同高：有词 / 没词时输入框不跳高
                Modifier
                    .size(40.dp)
                    .clip(CircleShape) // 总规矩 7：按压裁进圆形
                    .clickable(role = Role.Button) { onQueryChange("") }
                    .semantics { contentDescription = "清除" },
                contentAlignment = Alignment.Center,
            ) {
                Icon(HerdrIcons.Clear, contentDescription = null, tint = C.T2, modifier = Modifier.size(16.dp))
            }
        }
    }
}

// —— Roborazzi 基线：全部列表（带子会话）/ 有词过滤 / 空态，600 宽；autoFocus 关掉免光标闪烁 ——

/** 搜索预览假数据：pad 预览的会话再挂两个子会话（一个普通程序、一个 agent）。PadShell 的搜索预览同用。 */
internal fun searchPreviewSnapshot(): Snapshot {
    val base = padPreviewSnapshot()
    return base.copy(
        agents = base.agents + listOf(
            Agent(terminal = "c1", title = "build server", where = "LAB / 1", space = "LAB", parent = "t4", isAgent = false),
            Agent(terminal = "c2", title = "review subagent", where = "LAB / 1", space = "LAB", parent = "t4", state = "working"),
        ),
    )
}

@Composable
private fun searchPreview(query: String) {
    HerdrTheme {
        Box(Modifier.fillMaxSize().background(C.Bg)) {
            SearchScreen(searchPreviewSnapshot(), onBack = {}, onOpen = {}, onOpenSpace = {}, initialQuery = query, autoFocus = false)
        }
    }
}

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun SearchAll600() = searchPreview("")

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun SearchQuery600() = searchPreview("build")

@Preview(widthDp = 600, heightDp = 832)
@Composable
internal fun SearchNoMatch600() = searchPreview("zzz")
