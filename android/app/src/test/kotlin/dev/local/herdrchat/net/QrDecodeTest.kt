package dev.local.herdrchat.net

import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test
import java.util.Arrays

class QrDecodeTest {

    // —— 旋转几何：标记像素走位（CameraX 语义 = 顺时针）——

    /** 按坐标取像素（各自用自己的行距），绕开 padding 的字节布局差异。 */
    private operator fun YPlane.get(x: Int, y: Int): Byte = data[y * stride + x]

    @Test fun rotateCw90MovesTopLeftToTopRight() {
        // 3 宽 × 2 高，行距 5 带 padding；左上角像素标记 9
        val data = ByteArray(2 * 5)
        data[0] = 9
        val out = QrDecode.rotateCw(YPlane(data, width = 3, height = 2, stride = 5), 90)
        assertEquals(2, out.width)
        assertEquals(3, out.height)
        // CW90：(x=0,y=0) → 新(h-1-y=1, x=0) = 右上角
        assertEquals(9.toByte(), out[1, 0])
    }

    @Test fun rotateCw90FourTimesIsIdentity() {
        val plane = numbered(4, 3, stride = 6)
        var current = plane
        repeat(4) { current = QrDecode.rotateCw(current, 90) }
        // 几何回到原样（旋转后的行距是紧凑的，不等于原 padding 行距，按坐标比）
        assertEquals(plane.width, current.width)
        assertEquals(plane.height, current.height)
        for (y in 0 until plane.height) {
            for (x in 0 until plane.width) assertEquals(plane[x, y], current[x, y])
        }
    }

    @Test fun rotateCw270UndoesRotateCw90() {
        val plane = numbered(5, 2, stride = 9)
        val out = QrDecode.rotateCw(QrDecode.rotateCw(plane, 90), 270)
        for (y in 0 until plane.height) {
            for (x in 0 until plane.width) assertEquals(plane[x, y], out[x, y])
        }
    }

    @Test fun zeroDegreesReturnsSameInstance() {
        val plane = numbered(2, 2, stride = 2)
        assertSame(plane, QrDecode.rotateCw(plane, 0))
    }

    // —— 解码往返：zxing 编码器生成 QR → 涂进带 padding 的 Y 平面 → 旋转 → 解回 ——

    @Test fun decodesQrAfterCw90Rotation() {
        val text = "herdr-pair-roundtrip"
        assertEquals(text, QrDecode.decode(QrDecode.rotateCw(qrPlane(text), 90)))
    }

    @Test fun decodesQrAfterCw270Rotation() {
        val text = "herdr-pair-roundtrip"
        assertEquals(text, QrDecode.decode(QrDecode.rotateCw(qrPlane(text), 270)))
    }

    /** 每格填 (行×10+列)，旋转后按映射逐格断言用。 */
    private fun numbered(width: Int, height: Int, stride: Int): YPlane {
        val data = ByteArray(stride * height)
        for (y in 0 until height) {
            for (x in 0 until width) data[y * stride + x] = (y * 10 + x).toByte()
        }
        return YPlane(data, width, height, stride)
    }

    /** 真二维码涂进 Y 平面：模块放大 2 倍、行距带 padding、静区 4 模块。 */
    private fun qrPlane(text: String): YPlane {
        val matrix = QRCodeWriter().encode(
            text,
            BarcodeFormat.QR_CODE,
            0,
            0,
            mapOf(EncodeHintType.MARGIN to 4),
        )
        val scale = 2
        val width = matrix.width * scale
        val stride = width + 7 // 行距 ≠ 宽：覆盖 padding 路径
        val data = ByteArray(stride * matrix.height * scale)
        Arrays.fill(data, 255.toByte()) // 底全白，静区靠它
        for (y in 0 until matrix.height) {
            for (x in 0 until matrix.width) {
                val value = if (matrix.get(x, y)) 0 else 255 // zxing：true = 黑
                for (dy in 0 until scale) {
                    for (dx in 0 until scale) {
                        data[(y * scale + dy) * stride + (x * scale + dx)] = value.toByte()
                    }
                }
            }
        }
        return YPlane(data, width, matrix.height * scale, stride)
    }
}
