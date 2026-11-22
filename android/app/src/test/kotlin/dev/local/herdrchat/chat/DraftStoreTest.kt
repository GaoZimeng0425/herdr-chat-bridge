package dev.local.herdrchat.chat

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test

/** 会话草稿（chatv2 01 票）：per-terminal 隔离 + 持久层恢复（进程重启存活）。
 *  update 只动内存（即时）；flush 才落盘（调用方去抖）——去抖窗口内杀进程最多丢
 *  一次盘写，内存与会话内体验不丢。 */
class DraftStoreTest {

    /** 内存持久层（DataStore 的测试替身）。 */
    private class MemPersist : DraftStore.Persist {
        val saved = mutableMapOf<String, String>()
        var writes = 0
        override suspend fun read(terminal: String): String? = saved[terminal]
        override suspend fun write(terminal: String, draft: String) {
            writes += 1
            saved[terminal] = draft
        }
        override suspend fun remove(terminal: String) {
            saved.remove(terminal)
        }
    }

    @Test
    fun `两会话草稿互不串`() {
        val store = DraftStore()
        store.update("tA", "给 A 的话")
        store.update("tB", "给 B 的")
        assertEquals("给 A 的话", store.draft("tA"))
        assertEquals("给 B 的", store.draft("tB"))
    }

    @Test
    fun `update 只动内存 flush 才落盘`() = runBlocking {
        val persist = MemPersist()
        val store = DraftStore(persist)
        store.update("tA", "第一版")
        store.update("tA", "第二版")
        assertEquals(0, persist.writes) // 未 flush 不写盘
        assertEquals("第二版", store.draft("tA")) // 内存即时
        store.flush("tA")
        assertEquals(1, persist.writes)
        assertEquals("第二版", persist.saved["tA"]) // 落的是内存最新值
    }

    @Test
    fun `flush 空草稿删键不写空串`() = runBlocking {
        val persist = MemPersist().apply { saved["tA"] = "旧的" }
        val store = DraftStore(persist)
        store.update("tA", "")
        store.flush("tA")
        assertEquals(0, persist.writes) // 空串 = 删键，不走 write
        assertEquals(null, persist.saved["tA"])
        assertEquals("", store.draft("tA"))
    }

    @Test
    fun `clear 内存与盘一起清`() = runBlocking {
        val persist = MemPersist()
        val store = DraftStore(persist)
        store.update("tA", "x")
        store.flush("tA")
        store.clear("tA")
        assertEquals(null, persist.saved["tA"])
        assertEquals("", store.draft("tA"))
    }

    @Test
    fun `内存未命中时从持久层恢复`() = runBlocking {
        val persist = MemPersist().apply { saved["tA"] = "重启前的草稿" }
        val store = DraftStore(persist)
        // 进程重启：内存空，restore 从持久层捞回
        assertEquals("重启前的草稿", store.restore("tA"))
        assertEquals("重启前的草稿", store.draft("tA")) // restore 后内存也热了
    }

    @Test
    fun `restore 命中内存不再查持久层`() = runBlocking {
        val persist = MemPersist().apply { saved["tA"] = "过期的" }
        val store = DraftStore(persist)
        store.update("tA", "新的")
        assertEquals("新的", store.restore("tA"))
        assertEquals(0, persist.writes)
    }
}
