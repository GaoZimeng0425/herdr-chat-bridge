package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 收藏存储（02 票）：全局列表，toggle 翻转、Persist seam 落盘、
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

        store.toggle("code-review")
        assertTrue(store.isFavorite("code-review"))
        assertEquals(listOf(FavoriteCommand("code-review")), persist.saved)

        store.toggle("code-review")
        assertFalse(store.isFavorite("code-review"))
        assertTrue(persist.saved.isEmpty())
    }

    @Test
    fun restoreRehydratesFromPersistKeepingOrder() = kotlinx.coroutines.runBlocking {
        val persist = MemPersist().apply {
            initial = listOf(
                FavoriteCommand("code-review"),
                FavoriteCommand("archify"),
            )
        }
        val store = FavoriteStore(persist)
        assertEquals(
            listOf(FavoriteCommand("code-review"), FavoriteCommand("archify")),
            store.restore(),
        )
        assertTrue(store.isFavorite("archify"))
    }
}
