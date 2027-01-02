package dev.local.herdrchat.chat

import io.grpc.Status
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch

/** Mac 上一个文件夹里有哪些子文件夹（folder-picker）。 */
data class FolderListing(
    /** 绝对路径。 */
    val path: String,
    /** 上一级；空串 = 已经是最上面。 */
    val parent: String,
    /** 用户的个人文件夹，显示时缩写成 ~。 */
    val home: String,
    val folders: List<String>,
    /** 太多了，没列全。 */
    val truncated: Boolean = false,
) {
    /** 这个文件夹叫什么；个人文件夹与最上面那级各有说法。 */
    val name: String
        get() = when (path) {
            home -> "个人文件夹"
            "/" -> "整台 Mac"
            else -> path.substringAfterLast('/')
        }

    /** 给人看的路径：个人文件夹缩写成 ~。 */
    val shownPath: String
        get() = if (path == home || path.startsWith("$home/")) "~" + path.removePrefix(home) else path

    fun child(name: String): String = if (path == "/") "/$name" else "$path/$name"
}

data class FolderBrowserUi(
    /** 屏上这个文件夹；往下点时它先留着，等新的到了再换。 */
    val listing: FolderListing? = null,
    val loading: Boolean = false,
    /** 等得久了（或还什么都没有）：换成骨架。 */
    val skeleton: Boolean = false,
    /** 没打开成的原因，给用户看的一句。 */
    val problem: String? = null,
)

/** 在 Mac 的文件夹里一级一级走（folder-picker）。[load] 按路径取一个文件夹，空串 = 个人文件夹。 */
class FolderBrowser(
    private val scope: CoroutineScope,
    private val skeletonAfterMs: Long = SKELETON_AFTER_MS,
    private val load: suspend (path: String) -> FolderListing,
) {
    private val _ui = MutableStateFlow(FolderBrowserUi())
    val ui: StateFlow<FolderBrowserUi> = _ui

    private var job: Job? = null
    private var target = ""

    fun open(path: String) {
        target = path
        job?.cancel()
        val shown = _ui.value.listing
        _ui.value = FolderBrowserUi(shown, loading = true, skeleton = shown == null)
        job = scope.launch {
            // 多半几十毫秒就到：先不动，免得每点一级都闪一下骨架
            val slow = launch {
                delay(skeletonAfterMs)
                _ui.value = _ui.value.copy(skeleton = true)
            }
            val settled = try {
                FolderBrowserUi(load(path))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                FolderBrowserUi(shown, problem = folderFailureReason(e.grpcStatus() ?: Status.UNAVAILABLE))
            } finally {
                slow.cancel()
            }
            _ui.value = settled
        }
    }

    fun retry() = open(target)

    private companion object {
        const val SKELETON_AFTER_MS = 300L
    }
}

/** bridge 在失败原因前加的机器前缀（协议头部状态码表）。 */
private val FOLDER_PREFIXES = listOf("no_folder: ", "folder_unreadable: ", "folder_timeout: ", "bad_request: ")

internal fun folderFailureReason(status: Status): String {
    val said = status.description.orEmpty()
    FOLDER_PREFIXES.firstOrNull(said::startsWith)?.let { return said.removePrefix(it) }
    return when (status.code) {
        Status.Code.UNIMPLEMENTED -> "Mac 上的 bridge 还是旧版，不能浏览文件夹"
        Status.Code.UNAVAILABLE, Status.Code.DEADLINE_EXCEEDED -> "连不上 Mac，稍后再试"
        else -> "没打开（${status.code}）"
    }
}
