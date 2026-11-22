package dev.local.herdrchat.chat

/**
 * 会话草稿（chatv2 01 票）：per-terminal 隔离（两会话互不串）+ 可注入持久层
 * （DataStore 适配在生产装配点写，单测注内存实现——进程重启后 restore 捞回）。
 * 空草稿 = 清空语义（内存清 + 持久层删，不写空串）。
 */
class DraftStore(private val persist: Persist = Persist.NONE) {

    /** 持久化 seam：读 / 写 / 删（DataStore preferences 按 terminal 建 key）。 */
    interface Persist {
        suspend fun read(terminal: String): String?
        suspend fun write(terminal: String, draft: String)
        suspend fun remove(terminal: String)

        companion object {
            /** 无持久化（测试/降级）：纯内存。 */
            val NONE = object : Persist {
                override suspend fun read(terminal: String): String? = null
                override suspend fun write(terminal: String, draft: String) {}
                override suspend fun remove(terminal: String) {}
            }
        }
    }

    private val drafts = mutableMapOf<String, String>()

    /** 当前草稿（内存热值；进程刚起时为空串，restore 后才有）。 */
    fun draft(terminal: String): String = drafts[terminal] ?: ""

    /** 内存未命中 → 持久层捞回并热身（openChat 时调）。 */
    suspend fun restore(terminal: String): String {
        if (!drafts.containsKey(terminal)) {
            drafts[terminal] = persist.read(terminal) ?: ""
        }
        return drafts[terminal]!!
    }

    /** 更新草稿：空串 = 清空（不落空串到持久层）。 */
    suspend fun update(terminal: String, draft: String) {
        drafts[terminal] = draft
        if (draft.isEmpty()) persist.remove(terminal) else persist.write(terminal, draft)
    }

    /** 发送成功后清空。 */
    suspend fun clear(terminal: String) {
        drafts[terminal] = ""
        persist.remove(terminal)
    }
}
