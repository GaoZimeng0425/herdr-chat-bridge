package dev.local.herdrchat.net

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * 消费仓库根目录 protocol/fixtures/ 的样本帧，与 iOS 端测试、bridge 侧共用同一份文件。
 */
class FrameTest {
    private val json = Json { ignoreUnknownKeys = true }

    // Gradle 单元测试工作目录 = 模块目录 android/app
    private val fixturesDir: File
        get() = File(System.getProperty("user.dir")).resolve("../../protocol/fixtures")

    private fun fixture(name: String): String = fixturesDir.resolve(name).readText()

    @Test
    fun `decode agents fixture`() {
        val frame = json.decodeFromString<ServerFrame>(fixture("agents.json"))
        val agents = frame as ServerFrame.Agents
        assertEquals(2, agents.agents.size)
        assertEquals("t16y", agents.agents.first().terminal)
        assertEquals("working", agents.agents.first().state)
        assertEquals(true, agents.agents.first().hasTranscript)
    }

    @Test
    fun `decode chat append fixture`() {
        val frame = json.decodeFromString<ServerFrame>(fixture("chat.append.json"))
        val append = frame as ServerFrame.ChatAppend
        assertEquals("user", append.message.role)
        assertEquals(1, append.message.parts.size)
        assertEquals("把登录页的按钮改成 loading 态", (append.message.parts.single() as Part.Text).text)
    }

    @Test
    fun `decode chat update fixture with tool part`() {
        val frame = json.decodeFromString<ServerFrame>(fixture("chat.update.json"))
        val update = frame as ServerFrame.ChatUpdate
        val tool = update.message.parts.filterIsInstance<Part.Tool>().single()
        assertEquals("Edit", tool.name)
        assertEquals(true, tool.result?.ok)
    }

    @Test
    fun `decode prompt fixture`() {
        val frame = json.decodeFromString<ServerFrame>(fixture("prompt.json"))
        val prompt = frame as ServerFrame.Prompt
        assertEquals(3, prompt.options.size)
        assertEquals(listOf("1", "enter"), prompt.options.first().keys)
    }

    @Test
    fun `encode client auth frame uses t discriminator`() {
        val encoded = json.encodeToString<ClientFrame>(ClientFrame.Auth(token = "secret", client = "android/0.1.0"))
        assertTrue(encoded.contains(""""t":"auth""""))
    }

    @Test
    fun `encode 静态接口类型带 t 直接传具体实例不带 t（kotlinx 坑，必须显式泛型）`() {
        // 变量静态类型是 ClientFrame → 走 polymorphic，写 t
        val staticTyped: ClientFrame = ClientFrame.Auth(token = "x", client = "y")
        val s = json.encodeToString(staticTyped)
        assertTrue("静态接口类型缺 t: $s", """"t":"auth"""" in s)
        // 直接传具体实例 → reified T=具体类 → 不写 t（真机踩过的坑，BridgeClient 必须显式 <ClientFrame>）
        val direct = json.encodeToString(ClientFrame.ChatSend(rid = 1, terminal = "tA", text = "hi"))
        assertFalse("直接传实例竟带 t？", """"t":"chat.send"""" in direct)
    }
}
