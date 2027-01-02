package dev.local.herdrchat.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import dev.local.herdrchat.chat.FolderListing
import dev.local.herdrchat.chat.NEW_SPACE
import dev.local.herdrchat.chat.NewSessionDraft
import dev.local.herdrchat.net.Space
import dev.local.herdrchat.ui.theme.HerdrTheme
import io.grpc.Status
import io.grpc.StatusException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * 新建会话面板（new-space-and-session 03）的界面行为：列出哪些选项、什么时候能点创建、点下去交出去什么。
 * 创建走注入的回调，不碰网络；只读语义树，不比像素。
 * 行为都对着面板正文件测（底部抽屉容器里的点击在自动化环境里不生效，同会话信息抽屉的先例），容器只测开合。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
class CreateSessionSheetBehaviorTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain
        .outerRule(hostActivityRule())
        .around(compose)

    /** docs 与 bridge 在同一个目录：目录候选要去重。 */
    private val spaces = listOf(
        Space(name = "Octok", id = "sp1", folder = "/Users/x/octok-client", terminals = 3, agents = 2),
        Space(name = "bridge", id = "sp2", folder = "/Users/x/herdr-chat-bridge", terminals = 2, agents = 2),
        Space(name = "docs", id = "sp3", folder = "/Users/x/herdr-chat-bridge", terminals = 1, agents = 0),
    )

    private val drafts = mutableListOf<NewSessionDraft>()

    private fun show(preset: String? = null, submitting: Boolean = false) {
        compose.setContent {
            HerdrTheme {
                CreateSessionContent(
                    spaces,
                    preset = preset,
                    submitting = submitting,
                    listFolders = ::listFolders,
                    onCreate = { drafts += it },
                )
            }
        }
        compose.waitForIdle()
    }

    /** 假的 Mac：个人文件夹 /Users/x 里有 code，code 里有 app。 */
    private suspend fun listFolders(path: String): FolderListing {
        val at = path.ifEmpty { "/Users/x" }
        val folders = mapOf("/Users/x" to listOf("code"), "/Users/x/code" to listOf("app"), "/Users/x/code/app" to emptyList())
        val inside = folders[at] ?: throw StatusException(Status.NOT_FOUND.withDescription("no_folder: Mac 上没有这个文件夹"))
        return FolderListing(at, parent = at.substringBeforeLast('/'), home = "/Users/x", folders = inside)
    }

    private fun browse() {
        compose.onNodeWithText("新空间…").performClick()
        compose.onNodeWithText("浏览 Mac 上的文件夹…").performClick()
        compose.waitForIdle()
    }

    private fun createButton() = compose.onNodeWithText("创建")

    @Test
    fun `容器：面板没开时什么都不画`() {
        compose.setContent {
            HerdrTheme { CreateSessionSheet(ui = CreateSheetUi(open = false), spaces = spaces, listFolders = null, onDismiss = {}, onCreate = {}) }
        }
        compose.waitForIdle()
        compose.onNodeWithText("新建会话").assertDoesNotExist()
    }

    @Test
    fun `容器：面板开了才有标题`() {
        var ui by mutableStateOf(CreateSheetUi())
        compose.setContent {
            HerdrTheme { CreateSessionSheet(ui = ui, spaces = spaces, listFolders = null, onDismiss = {}, onCreate = {}) }
        }
        compose.waitForIdle()
        ui = CreateSheetUi(open = true)
        compose.waitForIdle()
        compose.onNodeWithText("新建会话").assertExists()
    }

    @Test
    fun `列出每个现有空间和「新空间…」 在空间内页点开时默认选中那个空间`() {
        show(preset = "sp2")
        compose.onNodeWithText("Octok").assertExists()
        compose.onNodeWithText("bridge").assertExists()
        compose.onNodeWithText("新空间…").assertExists()
        createButton().performClick()
        assertEquals(listOf("sp2"), drafts.map { it.target })
    }

    @Test
    fun `预选的空间已经不在列表里 就不预选 创建不可点`() {
        show(preset = "sp-gone")
        createButton().assertIsNotEnabled()
    }

    @Test
    fun `选现有空间点创建 交出去的是这个空间的身份 第一句为空`() {
        show()
        compose.onNodeWithText("Octok").performClick()
        createButton().performClick()
        assertEquals(listOf(NewSessionDraft(target = "sp1")), drafts)
    }

    @Test
    fun `没选放进哪 创建不可点`() {
        show()
        createButton().assertIsNotEnabled()
        assertTrue(drafts.isEmpty())
    }

    @Test
    fun `选新空间后出目录与名字 目录不填不能创建 目录候选是现有空间的目录去重 点一个就填进完整路径`() {
        show()
        compose.onNodeWithText("新空间…").performClick()
        createButton().assertIsNotEnabled()
        // 候选只剩两个（docs 与 bridge 同目录）
        compose.onNodeWithText("octok-client").assertExists()
        compose.onAllNodesWithText("herdr-chat-bridge").assertCountEquals(1)
        compose.onNodeWithText("herdr-chat-bridge").performClick()
        compose.onNode(hasSetTextAction() and hasText("/Users/x/herdr-chat-bridge")).assertExists()
        compose.onNodeWithText(FIRST_MESSAGE_HINT).performTextInput("先看一下 README")
        createButton().performClick()
        assertEquals(
            listOf(NewSessionDraft(target = NEW_SPACE, folder = "/Users/x/herdr-chat-bridge", name = "", firstMessage = "先看一下 README")),
            drafts,
        )
    }

    @Test
    fun `浏览文件夹 一级一级点进去 选定的填回目录 先填好的第一句还在`() {
        show()
        compose.onNodeWithText(FIRST_MESSAGE_HINT).performTextInput("开工")
        browse()
        compose.onNodeWithText("code").performClick()
        compose.onNodeWithText("app").performClick()
        compose.onNodeWithText("里面没有文件夹").assertExists()
        compose.onNodeWithText("选这个文件夹").performClick()
        createButton().performClick()
        assertEquals(listOf(NewSessionDraft(target = NEW_SPACE, folder = "/Users/x/code/app", firstMessage = "开工")), drafts)
    }

    @Test
    fun `浏览文件夹 能回上一级 返回不选就不改目录`() {
        show()
        browse()
        compose.onNodeWithText("code").performClick()
        compose.onNodeWithText("上一级").performClick()
        compose.onNodeWithText("个人文件夹").assertExists()
        compose.onNodeWithContentDescription("返回").performClick()
        compose.onNodeWithText(FOLDER_HINT).assertExists()
        createButton().assertIsNotEnabled()
    }

    @Test
    fun `浏览文件夹 手输的那个不存在 说原因 能改从个人文件夹开始`() {
        show()
        compose.onNodeWithText("新空间…").performClick()
        compose.onNodeWithText(FOLDER_HINT).performTextInput("/没有")
        compose.onNodeWithText("浏览 Mac 上的文件夹…").performClick()
        compose.onNodeWithText("Mac 上没有这个文件夹").assertExists()
        compose.onNodeWithText("重试").assertExists()
        compose.onNodeWithText("选这个文件夹").assertIsNotEnabled()
        compose.onNodeWithText("从个人文件夹开始").performClick()
        compose.onNodeWithText("code").assertExists()
    }

    @Test
    fun `目录也可以手输 以波浪线开头的原样交出去 名字可选`() {
        show()
        compose.onNodeWithText("新空间…").performClick()
        compose.onNodeWithText(FOLDER_HINT).performTextInput("~/code/new")
        compose.onNodeWithText(NAME_HINT).performTextInput("我的项目")
        createButton().performClick()
        assertEquals(listOf(NewSessionDraft(target = NEW_SPACE, folder = "~/code/new", name = "我的项目")), drafts)
    }

    @Test
    fun `提交中 创建不可点`() {
        show(preset = "sp1", submitting = true)
        createButton().assertIsNotEnabled()
        assertTrue(drafts.isEmpty())
    }
}
