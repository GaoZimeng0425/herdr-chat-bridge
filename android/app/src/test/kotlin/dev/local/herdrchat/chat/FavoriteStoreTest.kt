package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 收藏存储（02 票）：全局列表（name+source），toggle 翻转、Persist seam 落盘、
 *  restore 捞回——DraftStore 同款形态。 */
class FavoriteStoreTest {

    private class MemPersist : FavoriteStore.Persist {
        var saved: List<FavoriteCommand> = emptyList()
        var initial: List<FavoriteCommand> = emptyList()
        override suspend fun read(): List<FavoriteCommand> = initial
        override suspend fun write(favorites: List<FavoriteCommand>) {
            saved = favorites
        }
    }

    @Test
    fun toggleAddsThenRemoves() = kotlinx.coroutines.runBlocking {
        val persist = MemPersist()
        val store = FavoriteStore(persist)
        store.restore()

        store.toggle("code-review", "claude")
        assertTrue(store.isFavorite("code-review", "claude"))
        assertEquals(listOf(FavoriteCommand("code-review", "claude")), persist.saved)

        store.toggle("code-review", "claude")
        assertFalse(store.isFavorite("code-review", "claude"))
        assertTrue(persist.saved.isEmpty())
    }

    @Test
    fun favoriteIsSourceScoped() = kotlinx.coroutines.runBlocking {
        val store = FavoriteStore()
        store.restore()
        store.toggle("archify", "zcode")
        // 同名不同源互不影响（清单按源展示）
        assertFalse(store.isFavorite("archify", "claude"))
        assertTrue(store.isFavorite("archify", "zcode"))
    }

    @Test
    fun restoreRehydratesFromPersistKeepingOrder() = kotlinx.coroutines.runBlocking {
        val persist = MemPersist().apply {
            initial = listOf(
                FavoriteCommand("code-review", "claude"),
                FavoriteCommand("archify", "zcode"),
            )
        }
        val store = FavoriteStore(persist)
        assertEquals(
            listOf(FavoriteCommand("code-review", "claude"), FavoriteCommand("archify", "zcode")),
            store.restore(),
        )
        assertTrue(store.isFavorite("archify", "zcode"))
    }
}
