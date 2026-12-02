package dev.local.herdrchat.net

import bridge.v1.Bridge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * chat 流上的实时内容（mods-live-channel 01）：proto 里新加的 live 事件六种全部映射到渲染模型，
 * 快照带出 mods_connected；认不出的形状归 null（易碎逻辑纪律：对端更新不崩）。
 */
class LiveEventMappingTest {

    private fun live(build: Bridge.ChatLive.Builder.() -> Unit) =
        Bridge.ChatEvent.newBuilder()
            .setLive(Bridge.ChatLive.newBuilder().setTerminal("t1").also(build))
            .build()

    private val answer = ChatMessage(
        id = "m2",
        terminal = "t1",
        role = "assistant",
        ts = "t",
        parts = listOf(Part.Text("你好")),
    )

    private val protoAnswer = Bridge.ChatMessage.newBuilder()
        .setId("m2").setTerminal("t1").setRole(Bridge.Role.ROLE_ASSISTANT).setTs("t")
        .addParts(Bridge.Part.newBuilder().setText("你好"))
        .build()

    @Test
    fun `started 带出临时块 id 种类 工具名与说明只有工具块才有`() {
        val text = live {
            started = Bridge.LiveBlockStarted.newBuilder().setBlockId("b1").setKind(Bridge.LiveBlockKind.LIVE_BLOCK_KIND_TEXT).build()
        }
        assertEquals(
            BridgeEvent.ChatLive("t1", LiveEvent.Started("b1", LiveEvent.BlockKind.TEXT, toolName = "", summary = "")),
            ProtoMapping.chatEvent(text, "t1"),
        )

        val tool = live {
            started = Bridge.LiveBlockStarted.newBuilder().setBlockId("b2").setKind(Bridge.LiveBlockKind.LIVE_BLOCK_KIND_TOOL)
                .setToolName("Bash").setSummary("ls -la").build()
        }
        assertEquals(
            BridgeEvent.ChatLive("t1", LiveEvent.Started("b2", LiveEvent.BlockKind.TOOL, toolName = "Bash", summary = "ls -la")),
            ProtoMapping.chatEvent(tool, "t1"),
        )
        val queued = live {
            started = Bridge.LiveBlockStarted.newBuilder().setBlockId("b3").setKind(Bridge.LiveBlockKind.LIVE_BLOCK_KIND_USER_INPUT)
                .setQueued(true).build()
        }
        assertEquals(
            BridgeEvent.ChatLive("t1", LiveEvent.Started("b3", LiveEvent.BlockKind.USER_INPUT, toolName = "", summary = "", queued = true)),
            ProtoMapping.chatEvent(queued, "t1"),
        )
        assertEquals(LiveEvent.BlockKind.THINKING, kindOf(Bridge.LiveBlockKind.LIVE_BLOCK_KIND_THINKING))
        assertEquals(LiveEvent.BlockKind.USER_INPUT, kindOf(Bridge.LiveBlockKind.LIVE_BLOCK_KIND_USER_INPUT))
    }

    private fun kindOf(kind: Bridge.LiveBlockKind): LiveEvent.BlockKind? =
        (
            ProtoMapping.chatEvent(live { started = Bridge.LiveBlockStarted.newBuilder().setBlockId("b").setKind(kind).build() }, "t1")
                as? BridgeEvent.ChatLive
            )?.live?.let { (it as LiveEvent.Started).kind }

    @Test
    fun `delta 往指定块追加文本`() {
        val delta = live { delta = Bridge.LiveTextDelta.newBuilder().setBlockId("b1").setText("你好").build() }
        assertEquals(BridgeEvent.ChatLive("t1", LiveEvent.Delta("b1", "你好")), ProtoMapping.chatEvent(delta, "t1"))

        // terminal 一律取流上下文：事件里自带的是 t1，不读
        assertEquals(BridgeEvent.ChatLive("t9", LiveEvent.Delta("b1", "你好")), ProtoMapping.chatEvent(delta, "t9"))
    }

    @Test
    fun `commit 撤掉的临时块与正式消息都在 append 与 update 分得清`() {
        val append = live {
            commit = Bridge.LiveCommit.newBuilder().addDropBlockIds("b1").setAppend(protoAnswer).build()
        }
        assertEquals(
            BridgeEvent.ChatLive("t1", LiveEvent.Commit(dropBlockIds = listOf("b1"), message = answer, overwrite = false)),
            ProtoMapping.chatEvent(append, "t1"),
        )

        val update = live {
            commit = Bridge.LiveCommit.newBuilder().addDropBlockIds("b1").addDropBlockIds("b2").setUpdate(protoAnswer).build()
        }
        assertEquals(
            BridgeEvent.ChatLive("t1", LiveEvent.Commit(dropBlockIds = listOf("b1", "b2"), message = answer, overwrite = true)),
            ProtoMapping.chatEvent(update, "t1"),
        )
    }

    @Test
    fun `drop turn_done mods_state 各自映射`() {
        val drop = live { drop = Bridge.LiveDrop.newBuilder().addBlockIds("b1").addBlockIds("b2").build() }
        assertEquals(BridgeEvent.ChatLive("t1", LiveEvent.Drop(listOf("b1", "b2"))), ProtoMapping.chatEvent(drop, "t1"))

        val done = live { turnDone = Bridge.LiveTurnDone.getDefaultInstance() }
        assertEquals(BridgeEvent.ChatLive("t1", LiveEvent.TurnDone), ProtoMapping.chatEvent(done, "t1"))

        val state = live { modsState = Bridge.LiveModsState.newBuilder().setConnected(true).build() }
        assertEquals(BridgeEvent.ChatLive("t1", LiveEvent.ModsState(connected = true)), ProtoMapping.chatEvent(state, "t1"))
        val gone = live { modsState = Bridge.LiveModsState.newBuilder().setConnected(false).build() }
        assertEquals(BridgeEvent.ChatLive("t1", LiveEvent.ModsState(connected = false)), ProtoMapping.chatEvent(gone, "t1"))
    }

    @Test
    fun `认不出的实时事件归 null`() {
        // 没带种类（对端以后新增的分支）、块种类不认识（未填或对端新增）、commit 没带正式消息
        assertNull(ProtoMapping.chatEvent(live {}, "t1"))
        assertNull(
            ProtoMapping.chatEvent(
                live { started = Bridge.LiveBlockStarted.newBuilder().setBlockId("b1").build() },
                "t1",
            ),
        )
        assertNull(kindOf(Bridge.LiveBlockKind.LIVE_BLOCK_KIND_UNSPECIFIED))
        // 线上不认识的枚举值（对端以后新增的块种类）：要用数值构造，UNRECOGNIZED 常量本身塞不进构造器
        assertNull(
            ProtoMapping.chatEvent(
                live { started = Bridge.LiveBlockStarted.newBuilder().setBlockId("b").setKindValue(99).build() },
                "t1",
            ),
        )
        assertNull(ProtoMapping.chatEvent(live { commit = Bridge.LiveCommit.newBuilder().addDropBlockIds("b1").build() }, "t1"))
    }

    @Test
    fun `快照带出 mods_connected 缺省为 false`() {
        fun snapshot(setMods: Boolean) = Bridge.ChatEvent.newBuilder()
            .setSnapshot(
                Bridge.ChatSnapshot.newBuilder().addMessages(Bridge.ChatMessage.newBuilder().setId("m1"))
                    .also { if (setMods) it.setModsConnected(true) },
            )
            .build()

        assertTrue((ProtoMapping.chatEvent(snapshot(true), "tA") as BridgeEvent.ChatSnapshot).modsConnected)
        assertFalse((ProtoMapping.chatEvent(snapshot(false), "tA") as BridgeEvent.ChatSnapshot).modsConnected)
    }

    @Test
    fun `对端以后新增的事件种类当未知事件跳过 不解包失败`() {
        // 手拼线上字节：ChatEvent 的 8 号字段（长度 0 的子消息）——现在的协议里没有它。
        // 这次加 live 之后，旧版 Android 就是靠这一条不受影响。
        val newer = Bridge.ChatEvent.parseFrom(byteArrayOf(0x42, 0x00))
        assertEquals(Bridge.ChatEvent.KindCase.KIND_NOT_SET, newer.kindCase)
        assertNull(ProtoMapping.chatEvent(newer, "t1"))
    }
}
