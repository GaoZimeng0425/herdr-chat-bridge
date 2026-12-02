package dev.local.herdrchat.ui

import android.content.Context
import android.content.ContextWrapper
import android.widget.Toast
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * 全局单点 Toast 行为：连续触发多次时新提示先 cancel 旧提示，绝不排进系统队列串行播放。
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
class AppToastTest {

    private class FakeToast(val text: String, val duration: Int, val events: MutableList<String>) : AppToast.Handle {
        var shown = false
        var cancelled = false
        override fun show() {
            shown = true
            events += "show:$text"
        }

        override fun cancel() {
            cancelled = true
            events += "cancel:$text"
        }
    }

    private val events = mutableListOf<String>()
    private val created = mutableListOf<FakeToast>()
    private val receivedContexts = mutableListOf<Context>()

    @Before
    fun setUp() {
        AppToast.reset()
        AppToast.factory = { context, text, duration ->
            receivedContexts += context
            FakeToast(text.toString(), duration, events).also { created += it }
        }
    }

    @After
    fun tearDown() {
        AppToast.reset()
    }

    @Test
    fun `连续弹出十次时每次先取消上一条 最终只保留最新一条`() {
        val app = RuntimeEnvironment.getApplication()
        repeat(10) { i ->
            AppToast.show(app, "已复制-$i")
        }

        assertEquals(10, created.size)
        // 前 9 条全被取消，第 10 条仍保持展示
        for (i in 0 until 9) {
            assertTrue("第 $i 条应该已展示", created[i].shown)
            assertTrue("第 $i 条应在新提示到来前被取消", created[i].cancelled)
        }
        assertTrue(created[9].shown)
        assertFalse(created[9].cancelled)

        // 严格顺序：show:0 -> cancel:0 -> show:1 -> cancel:1 -> ... -> show:9
        val expected = buildList {
            for (i in 0 until 10) {
                if (i > 0) add("cancel:已复制-${i - 1}")
                add("show:已复制-$i")
            }
        }
        assertEquals(expected, events)
        assertEquals(Toast.LENGTH_SHORT, created.last().duration)
    }

    @Test
    fun `传入非 Application Context 时回落到 applicationContext 避免泄漏 Activity`() {
        val app = RuntimeEnvironment.getApplication()
        val wrapped = object : ContextWrapper(app) {}

        AppToast.show(wrapped, "测试")

        assertEquals(1, receivedContexts.size)
        assertSame(app, receivedContexts.single())
    }
}
