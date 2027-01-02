package dev.local.herdrchat.chat

import dev.local.herdrchat.awaitUntil
import io.grpc.Status
import io.grpc.StatusException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.ConcurrentHashMap

/** 在 Mac 的文件夹里一级一级走（folder-picker）。取文件夹换成假的，想什么时候回就什么时候回。 */
class FolderBrowserTest {

    private val pending = ConcurrentHashMap<String, CompletableDeferred<FolderListing>>()

    private fun listing(path: String) =
        FolderListing(path, parent = path.substringBeforeLast('/'), home = "/Users/x", folders = listOf("a", "b"))

    private fun answer(path: String) = pending.getValue(path).complete(listing(path))

    private fun fail(path: String, status: Status) = pending.getValue(path).completeExceptionally(StatusException(status))

    private fun browse(skeletonAfterMs: Long = 60_000, body: (FolderBrowser) -> Unit) {
        val scope = CoroutineScope(Dispatchers.Default.limitedParallelism(1))
        try {
            body(FolderBrowser(scope, skeletonAfterMs) { path -> pending.getOrPut(path) { CompletableDeferred() }.await() })
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `头一次打开先摆骨架 到了换上`() = browse { browser ->
        browser.open("/Users/x")
        assertTrue(browser.ui.value.skeleton)
        awaitUntil("发出请求") { pending.containsKey("/Users/x") }
        answer("/Users/x")
        awaitUntil("到了") { browser.ui.value == FolderBrowserUi(listing("/Users/x")) }
    }

    @Test
    fun `点进下一级 没到之前留着原来的 不闪骨架`() = browse { browser ->
        browser.open("/Users/x")
        awaitUntil("发出请求") { pending.containsKey("/Users/x") }
        answer("/Users/x")
        awaitUntil("到了") { !browser.ui.value.loading }

        browser.open("/Users/x/a")
        awaitUntil("发出请求") { pending.containsKey("/Users/x/a") }
        assertEquals("/Users/x", browser.ui.value.listing?.path)
        assertTrue(browser.ui.value.loading)
        assertFalse(browser.ui.value.skeleton)
    }

    @Test
    fun `等久了换骨架`() = browse(skeletonAfterMs = 20) { browser ->
        browser.open("/Users/x")
        awaitUntil("发出请求") { pending.containsKey("/Users/x") }
        answer("/Users/x")
        awaitUntil("到了") { !browser.ui.value.loading }
        browser.open("/Users/x/a")
        awaitUntil("换骨架") { browser.ui.value.skeleton }
    }

    @Test
    fun `打不开 说原因 原来那级还在 重试的是打不开的那个`() = browse { browser ->
        browser.open("/Users/x")
        awaitUntil("发出请求") { pending.containsKey("/Users/x") }
        answer("/Users/x")
        awaitUntil("到了") { !browser.ui.value.loading }

        browser.open("/Users/x/a")
        awaitUntil("发出请求") { pending.containsKey("/Users/x/a") }
        fail("/Users/x/a", Status.NOT_FOUND.withDescription("no_folder: Mac 上没有这个文件夹"))
        awaitUntil("失败") { browser.ui.value.problem != null }
        assertEquals("Mac 上没有这个文件夹", browser.ui.value.problem)
        assertEquals("/Users/x", browser.ui.value.listing?.path)
        assertFalse(browser.ui.value.loading)

        pending.clear()
        browser.retry()
        assertNull(browser.ui.value.problem)
        awaitUntil("重试") { pending.containsKey("/Users/x/a") }
    }

    @Test
    fun `连着点了两处 只认后点的`() = browse { browser ->
        browser.open("/a")
        awaitUntil("发出请求") { pending.containsKey("/a") }
        browser.open("/b")
        awaitUntil("发出请求") { pending.containsKey("/b") }
        answer("/b")
        answer("/a")
        awaitUntil("到了") { !browser.ui.value.loading }
        assertEquals("/b", browser.ui.value.listing?.path)
    }

    @Test
    fun `旧 bridge 与连不上 说人话`() {
        assertEquals(
            "Mac 上的 bridge 还是旧版，不能浏览文件夹",
            folderFailureReason(Status.UNIMPLEMENTED.withDescription("Method not found")),
        )
        assertEquals("连不上 Mac，稍后再试", folderFailureReason(Status.UNAVAILABLE.withDescription("未连接")))
    }

    @Test
    fun `名字与路径 个人文件夹缩写 最上面那级拼路径不多一道斜杠`() {
        val home = listing("/Users/x")
        assertEquals("个人文件夹", home.name)
        assertEquals("~", home.shownPath)
        assertEquals("~/code/app", listing("/Users/x/code/app").shownPath)
        assertEquals("app", listing("/Users/x/code/app").name)
        assertEquals("/Users/xy", listing("/Users/xy").shownPath)
        assertEquals("/Applications", FolderListing("/", "", "/Users/x", emptyList()).child("Applications"))
        assertEquals("/Users/x/code", home.child("code"))
    }
}
