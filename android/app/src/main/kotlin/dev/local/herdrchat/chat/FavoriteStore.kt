package dev.local.herdrchat.chat

/**
 * 命令收藏（cmdpal 02 票）：全局列表，DraftStore 同款可注入持久层 seam
 * （生产 DataStore 适配在装配点写，单测注内存实现）。收藏是低频操作，
 * toggle 直接落盘（不搞草稿那种去抖）。曾带 source 维度（zcode 移除后单源）。
 */
class FavoriteStore(private val persist: Persist = Persist.NONE) {

    /** 持久化 seam：读 / 整表写（收藏量级小，整表覆盖足够）。 */
    interface Persist {
        suspend fun read(): List<FavoriteCommand>
        suspend fun write(favorites: List<FavoriteCommand>)

        companion object {
            /** 无持久化（测试/降级）：纯内存。 */
            val NONE = object : Persist {
                override suspend fun read(): List<FavoriteCommand> = emptyList()
                override suspend fun write(favorites: List<FavoriteCommand>) {}
            }
        }
    }

    private var items: List<FavoriteCommand> = emptyList()
    private var loaded = false

    /** 进程启动后首次访问时从持久层捞回（幂等）。 */
    suspend fun restore(): List<FavoriteCommand> {
        if (!loaded) {
            items = persist.read()
            loaded = true
        }
        return items
    }

    fun isFavorite(name: String): Boolean = items.any { it.name == name }

    /** 翻转一条收藏并落盘；返回新列表（内存即时，Snapshot 直接投影）。 */
    suspend fun toggle(name: String): List<FavoriteCommand> {
        items = if (isFavorite(name)) {
            items.filterNot { it.name == name }
        } else {
            items + FavoriteCommand(name)
        }
        persist.write(items)
        return items
    }
}
