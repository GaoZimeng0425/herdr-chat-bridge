package dev.local.herdrchat.chat

import io.grpc.Status
import io.grpc.StatusException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/** 新建会话的提交逻辑（new-space-and-session 03）：面板里填的 → 请求 → bridge → 一句结果。网络调用换成假的。 */
class SessionCreationTest {

    @Test
    fun `放进现有空间 只带空间身份和第一句 目录与名字不跟着走`() {
        val request = NewSessionDraft(target = "sp1", folder = "/x", name = "n", firstMessage = "  先看一下  ").toRequest()
        assertEquals(NewSessionRequest.InSpace("sp1", "先看一下"), request)
    }

    @Test
    fun `新空间 目录必填 名字与第一句可空 首尾空白去掉`() {
        val request = NewSessionDraft(target = NEW_SPACE, folder = " ~/code/app ", name = " App ", firstMessage = "  ").toRequest()
        assertEquals(NewSessionRequest.NewSpace("~/code/app", "App", ""), request)
    }

    @Test
    fun `没选位置 或新空间没填目录 翻不出请求`() {
        assertNull(NewSessionDraft().toRequest())
        assertNull(NewSessionDraft(target = NEW_SPACE, folder = "  ").toRequest())
    }

    @Test
    fun `提交成功 交回新会话的终端地址`() = runBlocking {
        val sent = mutableListOf<NewSessionRequest>()
        val creation = SessionCreation {
            sent += it
            "t9"
        }
        val outcome = creation.submit(NewSessionDraft(target = "sp1"))
        assertEquals(listOf<NewSessionRequest>(NewSessionRequest.InSpace("sp1", "")), sent)
        assertEquals(CreateSessionOutcome.Created("t9"), outcome)
    }

    @Test
    fun `没选位置就不发请求 直接说没建成`() = runBlocking {
        var calls = 0
        val creation = SessionCreation {
            calls++
            "t9"
        }
        assertEquals(CreateSessionOutcome.Failed("还没选放进哪"), creation.submit(NewSessionDraft()))
        assertEquals(0, calls)
    }

    @Test
    fun `bridge 说没建成 原因去掉前缀 原样带给用户`() = runBlocking {
        val creation = SessionCreation {
            throw StatusException(Status.FAILED_PRECONDITION.withDescription("create_session_failed: Mac 上的 Herdr 没开"))
        }
        assertEquals(CreateSessionOutcome.Failed("Mac 上的 Herdr 没开"), creation.submit(NewSessionDraft(target = "sp1")))
    }

    @Test
    fun `bridge 说填的内容不合法 机器前缀同样不带给用户`() = runBlocking {
        val creation = SessionCreation {
            throw StatusException(Status.INVALID_ARGUMENT.withDescription("bad_request: 新空间目录要以 / 或 ~ 开头"))
        }
        assertEquals(
            CreateSessionOutcome.Failed("新空间目录要以 / 或 ~ 开头"),
            creation.submit(NewSessionDraft(target = NEW_SPACE, folder = "code/x")),
        )
    }

    @Test
    fun `bridge 没说原因 按状态码说人话 连不上也算没建成`() = runBlocking {
        val old = SessionCreation { throw StatusException(Status.UNIMPLEMENTED) }
        assertEquals(CreateSessionOutcome.Failed("Mac 上的 bridge 还是旧版，不支持新建会话"), old.submit(NewSessionDraft(target = "sp1")))

        val gone = SessionCreation { throw StatusException(Status.UNAVAILABLE) }
        assertEquals(CreateSessionOutcome.Failed("连不上 Mac，稍后再试"), gone.submit(NewSessionDraft(target = "sp1")))

        val offline = SessionCreation { throw IOException("socket closed") }
        assertEquals(CreateSessionOutcome.Failed("连不上 Mac，稍后再试"), offline.submit(NewSessionDraft(target = "sp1")))
    }

    @Test
    fun `取消异常原样往上抛 不吞成失败`() {
        val creation = SessionCreation { throw CancellationException("取消") }
        val thrown: Throwable? = runBlocking {
            try {
                creation.submit(NewSessionDraft(target = "sp1"))
                null
            } catch (e: CancellationException) {
                e
            }
        }
        assertTrue("应当抛取消异常", thrown is CancellationException)
    }

    @Test
    fun `草稿认得出自己选的是新空间`() {
        assertTrue(NewSessionDraft(target = NEW_SPACE).isNewSpace)
        assertEquals(false, NewSessionDraft(target = "sp1").isNewSpace)
    }
}
