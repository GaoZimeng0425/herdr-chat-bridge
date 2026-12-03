package dev.local.herdrchat.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import androidx.compose.runtime.Composable
import androidx.compose.ui.tooling.preview.Preview
import dev.local.herdrchat.chat.UiMessage
import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.net.Part
import kotlinx.coroutines.awaitCancellation
import java.io.ByteArrayOutputStream

private val pastedRef = ImageRef("u-img", 1, null, "image/png", 428_682)
private val shotRef = ImageRef("r-shot", 0, 1, "image/png", 374_649)
private val goneRef = ImageRef("r-gone", 0, 0, "image/jpeg", 1_468_006)

/** 一张固定画出来的「截图」（横向渐变底 + 一个圆角按钮），截图基线里图片加载后的样子。 */
private fun previewScreenshotPng(): ByteArray {
    val bitmap = Bitmap.createBitmap(600, 400, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    paint.shader = LinearGradient(0f, 0f, 600f, 400f, 0xFF1E3A5F.toInt(), 0xFF0F766E.toInt(), Shader.TileMode.CLAMP)
    canvas.drawRect(0f, 0f, 600f, 400f, paint)
    paint.shader = null
    paint.color = 0xFFF4F4F5.toInt()
    canvas.drawRoundRect(200f, 160f, 400f, 240f, 40f, 40f, paint)
    return ByteArrayOutputStream().use { out ->
        bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
        out.toByteArray()
    }
}

/**
 * 会话里的图片（message-model 08，DESIGN.md `chat-image`）：你粘贴的图还在取（占位框：图标 + 格式 · 大小）、
 * 工具看的截图已取到（等比放在固定框里）、一张取失败（点按重试）。
 */
@Preview(widthDp = 360, heightDp = 900)
@Composable
internal fun ChatImagesPreview() {
    val png = previewScreenshotPng()
    chatScreenPreview(
        previewAgent("idle"),
        UiMessage(id = "u-img", role = "user", ts = "", parts = listOf(Part.Text("[Image #1] 这个按钮的圆角对吗"), Part.Image(pastedRef))),
        UiMessage(id = "a1", role = "assistant", ts = "", parts = listOf(Part.Text("我截个图看看。"))),
        UiMessage(id = "r-shot", role = "assistant", ts = "", parts = listOf(Part.Image(shotRef))),
        UiMessage(id = "r-gone", role = "assistant", ts = "", parts = listOf(Part.Image(goneRef))),
        UiMessage(id = "a2", role = "assistant", ts = "", parts = listOf(Part.Text("圆角是 16dp，和设计一致。"))),
        loadImage = { _, ref ->
            when (ref) {
                shotRef -> png
                goneRef -> error("image_unavailable")
                else -> awaitCancellation()
            }
        },
    )
}
