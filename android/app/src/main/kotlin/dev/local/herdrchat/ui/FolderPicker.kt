package dev.local.herdrchat.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Velocity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.local.herdrchat.chat.FolderBrowser
import dev.local.herdrchat.chat.FolderBrowserUi
import dev.local.herdrchat.chat.FolderListing
import dev.local.herdrchat.chat.ListFolders
import dev.local.herdrchat.ui.chat.ChatHeader
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S

/** 新建面板「目录」一节里进选择页的那一行。 */
@Composable
internal fun BrowseFoldersRow(modifier: Modifier = Modifier, onClick: () -> Unit) {
    FolderRow("浏览 Mac 上的文件夹…", HerdrIcons.Folder, modifier, onClick = onClick)
}

/**
 * 选 Mac 上的文件夹（DESIGN.md `folder-picker`）：新建面板里换上的一页。从 [start] 开始（空串 = 个人文件夹），
 * 点进下一级、回上一级，底部选定屏上这个文件夹。
 */
@Composable
internal fun FolderPicker(
    start: String,
    listFolders: ListFolders,
    onBack: () -> Unit,
    onPick: (path: String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val browser = remember { FolderBrowser(scope, load = listFolders) }
    val ui by browser.ui.collectAsState()
    // 转屏重建后回到刚才那一级
    var at by rememberSaveable { mutableStateOf(start) }
    LaunchedEffect(Unit) { browser.open(at) }
    LaunchedEffect(ui.listing) { ui.listing?.let { at = it.path } }
    BackHandler(onBack = onBack)

    // 高度固定：一级一级走时抽屉不跟着文件夹多少伸缩
    Column(Modifier.fillMaxWidth().fillMaxHeight(0.85f)) {
        val listing = ui.listing
        ChatHeader(
            title = listing?.name ?: "选择文件夹",
            subtitle = listing?.shownPath.orEmpty(),
            showBack = true,
            onBack = onBack,
        )
        Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = 18.dp)) {
            FolderPickerBody(ui, onOpen = browser::open, onRetry = browser::retry)
        }
        PrimaryButton(
            "选这个文件夹",
            enabled = listing != null && !ui.skeleton,
            modifier = Modifier.padding(start = 18.dp, top = 14.dp, end = 18.dp, bottom = 22.dp),
            // 下一级还在路上时屏上仍是上一级：这一下不算，免得选错
            onClick = { if (!ui.loading) listing?.let { onPick(it.path) } },
        )
    }
}

@Composable
private fun FolderPickerBody(ui: FolderBrowserUi, onOpen: (String) -> Unit, onRetry: () -> Unit) {
    val listing = ui.listing
    when {
        ui.skeleton -> FolderRowsSkeleton()
        listing != null -> Column {
            ui.problem?.let { ProblemCard(it, onRetry) }
            FolderList(listing, onOpen)
        }
        ui.problem != null -> Column(Modifier.fillMaxSize(), Arrangement.Center, Alignment.CenterHorizontally) {
            ProblemCard(ui.problem, onRetry)
            TextAction("从个人文件夹开始", onClick = { onOpen("") })
        }
    }
}

/** 列表滚到头剩下的位移不往外传：不然拉到顶再往下拉会把整个抽屉拖关，填好的都没了。 */
private object KeepScrollInside : NestedScrollConnection {
    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset = available

    override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity = available
}

@Composable
private fun FolderList(listing: FolderListing, onOpen: (String) -> Unit) {
    // 换了文件夹从头列，不留上一级滚到的位置
    key(listing.path) {
        LazyColumn(Modifier.fillMaxSize().nestedScroll(KeepScrollInside).fadingEdges(top = 0.dp)) {
            if (listing.parent.isNotEmpty()) {
                item(key = "..") { FolderRow("上一级", HerdrIcons.ExpandLess, deeper = false) { onOpen(listing.parent) } }
            }
            items(listing.folders, key = { "/$it" }) { name ->
                FolderRow(name, HerdrIcons.Folder) { onOpen(listing.child(name)) }
            }
            if (listing.folders.isEmpty()) {
                item(key = "empty") { EmptyCard("里面没有文件夹", Modifier.padding(vertical = 3.dp), icon = HerdrIcons.Folder, compact = true) }
            } else if (listing.truncated) {
                item(key = "note") { Note("太多了，只列了前 ${listing.folders.size} 个") }
            }
            // 滚到底时末行完整露在渐隐之上
            item(key = "end") { Box(Modifier.size(S.fadeListBottom)) }
        }
    }
}

@Composable
private fun FolderRow(
    text: String,
    icon: ImageVector,
    modifier: Modifier = Modifier,
    /** 点了往里走：行尾带 ›。 */
    deeper: Boolean = true,
    onClick: () -> Unit,
) {
    FolderRowShell(modifier, Modifier.pillGlass(S.confirmChoice).clickable(onClick = onClick)) {
        Icon(icon, null, tint = C.T2, modifier = Modifier.size(18.dp))
        Text(text, Modifier.weight(1f), fontSize = 13.5.sp, color = C.T1, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (deeper) Icon(HerdrIcons.Forward, null, tint = C.T3, modifier = Modifier.size(16.dp))
    }
}

@Composable
private fun FolderRowShell(modifier: Modifier = Modifier, material: Modifier, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier
            .fillMaxWidth()
            .padding(vertical = 3.dp)
            .then(material)
            .padding(horizontal = S.rowInnerH, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(S.gapInline),
        content = content,
    )
}

@Composable
private fun FolderRowsSkeleton() {
    SkeletonArea("文件夹加载中…", Modifier.clipToBounds()) {
        listOf(0.3f, 0.45f, 0.6f, 0.35f, 0.5f, 0.4f, 0.55f).forEach { width ->
            // 只描边不铺玻璃底：灰条落在玻璃底上看不见
            FolderRowShell(material = Modifier.border(1.dp, C.PillStroke, S.confirmChoice)) {
                SkeletonBar(Modifier.size(18.dp), height = 18.dp, raised = true, shape = S.childRow)
                SkeletonText(Modifier.fillMaxWidth(width), raised = true)
            }
        }
    }
}

@Composable
private fun ProblemCard(reason: String, onRetry: () -> Unit) =
    ErrorCard(reason, Modifier.padding(vertical = 3.dp), action = CardAction("重试", onRetry), compact = true)

@Composable
private fun Note(text: String) {
    Text(text, Modifier.fillMaxWidth().padding(vertical = 14.dp), fontSize = 12.sp, color = C.T3, textAlign = TextAlign.Center)
}
