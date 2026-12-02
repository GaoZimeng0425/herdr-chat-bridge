package dev.local.herdrchat.ui

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.onNodeWithTag

/**
 * 按坐标取色（截图回归之外的像素级断言用）：Robolectric 下 captureToImage 会超时，改把整扇
 * 窗口画进 Bitmap；坐标取语义节点的 boundsInWindow，与窗口位图同一坐标系。
 */
internal fun AndroidComposeTestRule<*, *>.renderWindow(): Bitmap {
    var bitmap: Bitmap? = null
    runOnUiThread {
        val root = activity.window.decorView
        bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
    }
    return checkNotNull(bitmap)
}

internal fun AndroidComposeTestRule<*, *>.nodeRect(tag: String): Rect =
    onNodeWithTag(tag).fetchSemanticsNode().boundsInWindow

/** [rect] 内按比例取一点（0..1，相对 [rect] 的宽高）的像素。 */
internal fun Bitmap.pixelAt(rect: Rect, fx: Float, fy: Float): Int =
    getPixel((rect.left + fx * rect.width).toInt(), (rect.top + fy * rect.height).toInt())
