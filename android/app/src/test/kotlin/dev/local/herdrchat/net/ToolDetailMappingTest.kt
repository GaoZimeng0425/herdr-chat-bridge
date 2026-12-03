package dev.local.herdrchat.net

import bridge.v1.Bridge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 工具调用详情（tool-detail）的回复 → 渲染模型：状态缺省是「还没有结果」，段按种类换形状，认不出的种类按正文画。 */
class ToolDetailMappingTest {

    @Test
    fun `详情按段换形状 ok 缺省是没有结果 认不出的段种类按正文`() {
        val reply = Bridge.ProjectedToolDetailReply.newBuilder()
            .setName("Edit")
            .setSummary("WorkRows.kt")
            .addSections(Bridge.ProjectedToolSection.newBuilder().setKindValue(1).setTitle("文件").setText("/a/WorkRows.kt"))
            .addSections(
                Bridge.ProjectedToolSection.newBuilder().setKindValue(2).setTitle("改动").setText("@@ -1,2 +1,3 @@").setOmitted(12),
            )
            .addSections(Bridge.ProjectedToolSection.newBuilder().setKindValue(3).setTitle("失败").setText("boom"))
            .addSections(Bridge.ProjectedToolSection.newBuilder().setKindValue(4).setTitle("说明").setText("另存"))
            .addSections(Bridge.ProjectedToolSection.newBuilder().setKindValue(99).setTitle("新种类").setText("z"))
            .build()

        val mapped = ProtoMapping.toolDetail(reply)
        assertEquals("Edit", mapped.name)
        assertEquals("WorkRows.kt", mapped.summary)
        assertNull(mapped.ok)
        assertEquals(
            listOf(
                ToolDetailSection.Kind.Text,
                ToolDetailSection.Kind.Diff,
                ToolDetailSection.Kind.Failure,
                ToolDetailSection.Kind.Note,
                ToolDetailSection.Kind.Text,
            ),
            mapped.sections.map { it.kind },
        )
        assertEquals(listOf("文件", "改动", "失败", "说明", "新种类"), mapped.sections.map { it.title })
        assertEquals("@@ -1,2 +1,3 @@", mapped.sections[1].text)
        assertEquals(12L, mapped.sections[1].omitted)
    }

    @Test
    fun `带了状态就原样带过`() {
        fun withOk(ok: Boolean) =
            ProtoMapping.toolDetail(Bridge.ProjectedToolDetailReply.newBuilder().setOk(ok).build()).ok
        assertEquals(true, withOk(true))
        assertEquals(false, withOk(false))
    }
}
