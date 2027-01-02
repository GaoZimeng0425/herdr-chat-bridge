package dev.local.herdrchat.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.ListFolders
import dev.local.herdrchat.chat.NEW_SPACE
import dev.local.herdrchat.chat.NewSessionDraft
import dev.local.herdrchat.chat.projectDir
import dev.local.herdrchat.chat.spaceKey
import dev.local.herdrchat.chat.spacesInDisplayOrder
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.chat.scrollEdges
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** 新建面板的界面状态（AppViewModel 持有，new-space-and-session 03）。 */
data class CreateSheetUi(
    val open: Boolean = false,
    /** 在空间内页点开时默认选中的那个空间的身份；null = 不预选。 */
    val preset: String? = null,
    /** 已经交给 bridge、还没回音：创建键不可点，面板也不让关。 */
    val submitting: Boolean = false,
)

/** 三个输入框的占位文字（行为测试按它们找输入框，不把文案写死在测试里）。 */
internal const val FOLDER_HINT = "~/code/我的项目"
internal const val NAME_HINT = "不填按目录名"
internal const val FIRST_MESSAGE_HINT = "想让 Claude 先做什么（可选）"

/**
 * 新建会话面板（DESIGN.md create-session-sheet）：Inbox / Spaces / 空间内页的浮动「+」点开。
 * 创建经 [onCreate] 交给调用方；没建成时调用方只提示、不关面板，填的内容都还在。
 */
@Composable
fun CreateSessionSheet(
    ui: CreateSheetUi,
    spaces: List<Space>,
    listFolders: ListFolders?,
    onDismiss: () -> Unit,
    onCreate: (NewSessionDraft) -> Unit,
) {
    if (!ui.open) return
    AppSheet(onDismiss, height = TALL_SHEET, dismissible = !ui.submitting) {
        CreateSessionContent(spaces, preset = ui.preset, submitting = ui.submitting, listFolders = listFolders, onCreate = onCreate)
    }
}

/**
 * 列表页右下角的浮动「+」连同它呼出的新建面板：三处列表页（手机的 Tab 页、pad 左栏、单栏的空间内页）
 * 是同一种装配。面板开着时页面切不走，所以 [showFab] 为假的页面（搜索页不放按钮）上面面板必然是关着的。
 */
@Composable
fun BoxScope.CreateSessionEntry(
    ui: CreateSheetUi,
    spaces: List<Space>,
    /** 看 Mac 上一个文件夹里的子文件夹（folder-picker）；null = 不给浏览入口（预览 / 测试）。必传：漏接时编译即报。 */
    listFolders: ListFolders?,
    onOpen: () -> Unit,
    onDismiss: () -> Unit,
    onCreate: (NewSessionDraft) -> Unit,
    showFab: Boolean = true,
) {
    if (showFab) {
        Fab(
            onClick = onOpen,
            modifier = Modifier
                .align(Alignment.BottomEnd)
                .padding(end = S.fabEnd, bottom = S.fabBottom),
        )
    }
    CreateSessionSheet(ui, spaces, listFolders, onDismiss, onCreate)
}

/** 面板正文：放进哪 → （新空间才有）目录与名字 → 第一句 → 创建。标题与「创建」固定，只有中间滚。 */
@Composable
internal fun CreateSessionContent(
    spaces: List<Space>,
    preset: String?,
    submitting: Boolean,
    listFolders: ListFolders?,
    onCreate: (NewSessionDraft) -> Unit,
) {
    // 预选的空间得还在列表里（它可能已经没了）；面板每次打开都是新的，状态不从上次带过来
    var target by rememberSaveable {
        mutableStateOf(preset?.takeIf { key -> key == NEW_SPACE || spaces.any { spaceKey(it) == key } } ?: "")
    }
    var folder by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var firstMessage by rememberSaveable { mutableStateOf("") }
    val newSpace = target == NEW_SPACE
    val canCreate = target.isNotBlank() && (!newSpace || folder.isNotBlank()) && !submitting
    // 目录候选 = 现有空间的目录去重（有的空间目录取不到）
    val folders = spaces.map { it.folder }.filter { it.isNotBlank() }.distinct()

    val scroll = rememberScrollState()
    var picking by rememberSaveable { mutableStateOf(false) }
    if (picking && listFolders != null) {
        FolderPicker(
            start = folder.trim(),
            listFolders = listFolders,
            onBack = { picking = false },
            onPick = {
                folder = it
                picking = false
            },
        )
        return
    }
    SheetFrame(
        list = scroll,
        header = {
            Text(
                "新建会话",
                Modifier.fillMaxWidth().padding(start = 18.dp, end = 18.dp, bottom = 6.dp),
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = C.T1,
            )
        },
        footer = {
            PrimaryButton(
                "创建",
                enabled = canCreate,
                submitting = submitting,
                onClick = { onCreate(NewSessionDraft(target = target, folder = folder, name = name, firstMessage = firstMessage)) },
            )
        },
    ) {
        Column(Modifier.fillMaxSize().scrollEdges(scroll).verticalScroll(scroll)) {
            SectionHeader("放进哪", indent = 0.dp)
            spacesInDisplayOrder(spaces).forEach { space ->
                SpaceChoice(
                    selected = target == spaceKey(space),
                    title = space.name,
                    subtitle = if (space.agents == 0L) "没有在跑的会话" else "${space.agents} 个会话",
                    onClick = { target = spaceKey(space) },
                    avatar = { SpaceAvatar(space.name) },
                )
            }
            SpaceChoice(
                selected = newSpace,
                title = "新空间…",
                subtitle = "选一个目录，可以起个名字",
                onClick = { target = NEW_SPACE },
                avatar = {
                    Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) {
                        IconBadge(HerdrIcons.Add, contentDescription = null)
                    }
                },
            )
            if (newSpace) {
                SectionHeader("目录", indent = 0.dp)
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items(folders, key = { it }) { candidate ->
                        FolderChip(projectDir(candidate), selected = folder == candidate, onClick = { folder = candidate })
                    }
                }
                if (listFolders != null) BrowseFoldersRow(Modifier.padding(top = 10.dp)) { picking = true }
                GhostField(folder, FOLDER_HINT, onChange = { folder = it }, modifier = Modifier.padding(top = 10.dp))
                SectionHeader("空间名", indent = 0.dp)
                GhostField(name, NAME_HINT, onChange = { name = it }, keyboardType = KeyboardType.Text)
            }
            SectionHeader("第一句", indent = 0.dp)
            GhostField(
                firstMessage,
                FIRST_MESSAGE_HINT,
                onChange = { firstMessage = it },
                singleLine = false,
                keyboardType = KeyboardType.Text,
            )
        }
    }
}

/**
 * 单选行（本面板私有，出现第二个调用方再提成标准件）：`glass-pill` 材质 + `confirm-choice` 圆角全宽，
 * 左头像槽、中 title / 副标题、右单选记号；选中 = 记号实心并转 tint、title 转 tint（同选择题选项行）。
 */
@Composable
private fun SpaceChoice(
    selected: Boolean,
    title: String,
    subtitle: String,
    onClick: () -> Unit,
    avatar: @Composable () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 3.dp)
            .pillGlass(S.confirmChoice)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = S.rowInnerH, vertical = S.rowInnerV),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.gapInline),
    ) {
        avatar()
        Column(Modifier.weight(1f)) {
            Text(
                title,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (selected) C.Tint else C.T1,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(subtitle, fontSize = 11.5.sp, color = C.T2, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        RadioMark(selected)
    }
}

/** 单选记号：16dp 圆，未选空心（tertiary 1.5dp 线）、选中 tint 实心。 */
@Composable
private fun RadioMark(selected: Boolean) {
    Box(
        Modifier
            .size(16.dp)
            .background(if (selected) C.Tint else Color.Transparent, CircleShape)
            .then(if (selected) Modifier else Modifier.border(1.5.dp, C.T3, CircleShape)),
    )
}

/** 目录候选小胶囊（chip 语言，同悬浮 Tab 栏的选中项）：未选玻璃胶囊、选中浅底黑字。 */
@Composable
private fun FolderChip(label: String, selected: Boolean, onClick: () -> Unit) {
    Box(
        Modifier
            .clip(S.pill) // 总规矩 7
            .background(if (selected) C.Light else C.PillFill, S.pill)
            .border(1.dp, C.PillStroke, S.pill)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 8.dp),
    ) {
        Text(label, fontSize = 12.sp, color = if (selected) C.OnLight else C.T2, maxLines = 1)
    }
}
