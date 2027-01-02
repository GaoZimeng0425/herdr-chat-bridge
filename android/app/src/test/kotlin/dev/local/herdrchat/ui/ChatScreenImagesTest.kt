package dev.local.herdrchat.ui

import android.util.Base64
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.Agent
import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.net.Part
import dev.local.herdrchat.ui.chat.IMAGE_VIEWER_TAG
import dev.local.herdrchat.ui.chat.chatImageTag
import dev.local.herdrchat.ui.theme.HerdrTheme
import kotlinx.coroutines.CompletableDeferred
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.rules.TestRule
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * 会话页里的图片（message-model 08）：整串里只有引用；滑到那张图时才向 bridge 取；没取到时是占位框，框的大小取到前后不变（列表不跳）；
 * 取失败可点按重试；点开全屏看。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33], qualifiers = "w360dp-h800dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ChatScreenImagesTest {

    private val compose = createComposeRule()

    @get:Rule
    val rules: TestRule = RuleChain.outerRule(hostActivityRule()).around(compose)

    /** 1×1 的真 PNG。 */
    private val png = Base64.decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
        Base64.DEFAULT,
    )

    private val toolImage = ImageRef("r1", 0, 1, "image/png", 375_000)
    private val pasted = ImageRef("u9", 1, null, "image/png", 72)

    private fun user(id: String, text: String, vararg images: ImageRef) =
        UiMessage(id = id, role = "user", ts = "", parts = listOf(Part.Text(text)) + images.map { Part.Image(it) })

    private fun ai(id: String, vararg parts: Part) = UiMessage(id = id, role = "assistant", ts = "", parts = parts.toList())

    private fun show(messages: List<UiMessage>, load: suspend (String, ImageRef) -> ByteArray) {
        compose.setContent {
            HerdrTheme {
                ChatScreen(
                    snapshot = Snapshot(
                        agents = listOf(Agent(terminal = "t1", title = "会话", state = "idle")),
                        openTerminal = "t1",
                        messages = messages,
                    ),
                    draft = "",
                    onDraftChange = {},
                    onBack = {},
                    onSend = {},
                    onRetry = {},
                    onReopen = {},
                    onInterrupt = {},
                    onAnswer = { _, _ -> },
                    onAnswerQuestion = { _, _ -> },
                    onLoadEarlier = {},
                    onLoadThrough = { _, _ -> false },
                    loadSessionInfo = null,
                    modelSwitching = null,
                    loadImage = load,
                    loadToolDetail = null,
                )
            }
        }
        compose.waitForIdle()
    }

    @Test
    fun `滑到那张图才去取 取到后显示 取过的不再取`() {
        val fetched = mutableListOf<Pair<String, ImageRef>>()
        val messages = listOf(ai("a0", Part.Text("先截个图")), ai("r1", Part.Image(toolImage))) +
            (1..30).map { user("m$it", "第 $it 条消息") }
        show(messages) { terminal, ref ->
            fetched += terminal to ref
            png
        }
        assertEquals("停在底部时看不到图，不取", emptyList<Pair<String, ImageRef>>(), fetched)

        val list = compose.onNode(hasScrollAction())
        repeat(15) {
            list.performTouchInput { swipeDown() }
            compose.waitForIdle()
        }
        assertEquals(listOf("t1" to toolImage), fetched)
        compose.onNodeWithContentDescription(IMAGE_DESCRIPTION).assertIsDisplayed()
    }

    @Test
    fun `没取到时是占位框 写着格式与大小 取到前后框一样大`() {
        val gate = CompletableDeferred<ByteArray>()
        show(listOf(user("u9", "[Image #1] 看这张", pasted))) { _, _ -> gate.await() }

        compose.onNodeWithText("PNG · 72 B").assertIsDisplayed()
        val before = compose.onNodeWithTag(chatImageTag(pasted)).getBoundsInRoot()
        gate.complete(png)
        compose.waitForIdle()
        compose.onNodeWithContentDescription(IMAGE_DESCRIPTION).assertIsDisplayed()
        assertEquals(before, compose.onNodeWithTag(chatImageTag(pasted)).getBoundsInRoot())
    }

    @Test
    fun `取失败显示可重试 点按再取一次`() {
        var calls = 0
        show(listOf(ai("r1", Part.Image(toolImage)))) { _, _ ->
            calls++
            if (calls == 1) error("image_unavailable: 会话文件里找不到这张图") else png
        }
        compose.onNodeWithText(IMAGE_FAILED_LABEL).assertIsDisplayed()
        compose.onNodeWithTag(chatImageTag(toolImage)).performClick()
        compose.waitForIdle()
        assertEquals(2, calls)
        compose.onNodeWithContentDescription(IMAGE_DESCRIPTION).assertIsDisplayed()
    }

    @Test
    fun `点开已取到的图全屏看 点一下收起`() {
        show(listOf(ai("r1", Part.Image(toolImage)))) { _, _ -> png }
        compose.onNodeWithTag(chatImageTag(toolImage)).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag(IMAGE_VIEWER_TAG).assertIsDisplayed()
        compose.onNodeWithTag(IMAGE_VIEWER_TAG).performClick()
        compose.waitForIdle()
        compose.onNodeWithTag(IMAGE_VIEWER_TAG).assertDoesNotExist()
    }

    private companion object {
        const val IMAGE_DESCRIPTION = dev.local.herdrchat.ui.chat.IMAGE_DESCRIPTION
        const val IMAGE_FAILED_LABEL = dev.local.herdrchat.ui.chat.IMAGE_FAILED_LABEL
    }
}
