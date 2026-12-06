package dev.local.herdrchat.chat

import io.grpc.Status
import io.grpc.StatusException
import io.grpc.StatusRuntimeException
import kotlinx.coroutines.CancellationException

/** 「放进哪」里「新空间…」那一项的身份（面板草稿用，不是任何空间的身份）。 */
const val NEW_SPACE = "new-space"

/** bridge 在「没建成」的错误信息前加的前缀（协议头部状态码表）。 */
private const val CREATE_FAILED_PREFIX = "create_session_failed: "

/** bridge 在「填的内容不合法」的错误信息前加的前缀（同一张表；面板不拦的格式由 bridge 拦，比如相对路径）。 */
private const val BAD_REQUEST_PREFIX = "bad_request: "

/** 新建会话面板里填的内容（new-space-and-session 03）。 */
data class NewSessionDraft(
    /** 放进哪个现有空间（它的身份，见 [spaceKey]）；选「新空间…」时是 [NEW_SPACE]；没选为空串。 */
    val target: String = "",
    /** 新空间的目录（只有选「新空间…」时用）；以 ~ 开头的由 bridge 展开。 */
    val folder: String = "",
    /** 新空间的名字，可空（Herdr 按目录名叫它）。 */
    val name: String = "",
    /** 随启动一起发的第一句，可空。 */
    val firstMessage: String = "",
) {
    val isNewSpace: Boolean get() = target == NEW_SPACE
}

/** 交给 bridge 的新建请求：已经去过首尾空白、定好放进哪。 */
sealed interface NewSessionRequest {
    /** 随启动一起发的第一句；空串 = 不发。 */
    val firstMessage: String

    data class InSpace(val spaceId: String, override val firstMessage: String) : NewSessionRequest

    data class NewSpace(val folder: String, val name: String, override val firstMessage: String) : NewSessionRequest
}

sealed interface CreateSessionOutcome {
    /** 建成了：新会话的终端地址。 */
    data class Created(val terminal: String) : CreateSessionOutcome

    /** 没建成：[reason] 是一句给用户看的话（Mac 上的 Herdr 没开、目录无效……）。 */
    data class Failed(val reason: String) : CreateSessionOutcome
}

/** 草稿 → 请求；还没选放进哪、或新空间没填目录时为 null（不发请求）。 */
fun NewSessionDraft.toRequest(): NewSessionRequest? {
    val first = firstMessage.trim()
    if (isNewSpace) {
        val dir = folder.trim()
        if (dir.isEmpty()) return null
        return NewSessionRequest.NewSpace(dir, name.trim(), first)
    }
    if (target.isBlank()) return null
    return NewSessionRequest.InSpace(target, first)
}

/** 把 bridge 的失败翻成一句给用户看的话：有原因就去掉机器前缀原样带，没有就按状态码说。 */
internal fun createFailureReason(status: Status): String {
    status.description.orEmpty().removePrefix(CREATE_FAILED_PREFIX).removePrefix(BAD_REQUEST_PREFIX).trim().takeIf { it.isNotEmpty() }?.let { return it }
    return when (status.code) {
        Status.Code.UNIMPLEMENTED -> "Mac 上的 bridge 还是旧版，不支持新建会话"
        Status.Code.UNAVAILABLE, Status.Code.DEADLINE_EXCEEDED -> "连不上 Mac，稍后再试"
        else -> "没建成（${status.code}）"
    }
}

/**
 * 新建会话的提交逻辑：把面板里填的翻成请求、交给 bridge、把结果翻成「建成了」或「没建成 + 原因」。
 * 网络调用由调用方注入（[send] 回新会话的终端地址；测试换成假的）——Android 测试里没有假 bridge，
 * 整条链测不了，能测的这一段都在这里。
 */
class SessionCreation(private val send: suspend (NewSessionRequest) -> String) {

    suspend fun submit(draft: NewSessionDraft): CreateSessionOutcome {
        val request = draft.toRequest() ?: return CreateSessionOutcome.Failed("还没选放进哪")
        return try {
            CreateSessionOutcome.Created(send(request))
        } catch (e: CancellationException) {
            throw e
        } catch (e: StatusException) {
            CreateSessionOutcome.Failed(createFailureReason(e.status))
        } catch (e: StatusRuntimeException) {
            CreateSessionOutcome.Failed(createFailureReason(e.status))
        } catch (e: Exception) {
            CreateSessionOutcome.Failed(createFailureReason(Status.UNAVAILABLE))
        }
    }
}
