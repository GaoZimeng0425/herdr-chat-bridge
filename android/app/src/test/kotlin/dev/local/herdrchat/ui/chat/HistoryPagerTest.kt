package dev.local.herdrchat.ui.chat

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 顶部自动加载更早的纯逻辑测试。 */
class HistoryPagerTest {

    @Test
    fun `滚到顶部阈值内且有更早且未尝试过当前游标时触发加载`() {
        assertTrue(
            shouldAutoLoadEarlier(
                AutoLoadInput(
                    moreHistory = true,
                    loadingEarlier = false,
                    totalItems = 30,
                    firstVisibleIndex = 2,
                    pageToken = "c1",
                    lastAttemptedToken = null,
                ),
            ),
        )
        assertTrue(
            shouldAutoLoadEarlier(
                AutoLoadInput(
                    moreHistory = true,
                    loadingEarlier = false,
                    totalItems = 30,
                    firstVisibleIndex = 0,
                    pageToken = "c2",
                    lastAttemptedToken = "c1",
                ),
            ),
        )
    }

    @Test
    fun `没有更早或在途或远离顶部或同游标失败未复位时不触发`() {
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(false, false, 30, 0, "c1", null)))
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, true, 30, 0, "c1", null)))
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, false, 0, 0, "c1", null)))
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, false, 30, 3, "c1", null)))
        // 同一个游标已经尝试过（如网络失败）时不死循环重发
        assertFalse(shouldAutoLoadEarlier(AutoLoadInput(true, false, 30, 0, "c1", "c1")))
    }
}
