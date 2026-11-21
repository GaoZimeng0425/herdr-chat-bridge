package dev.local.herdrchat.net

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.NotFoundException
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.HybridBinarizer

/**
 * Y 平面（相机亮度图）的旋转与 QR 解码：纯 JVM 无 Android 依赖，可单测
 * （AGENTS 易碎逻辑规矩：字节级几何 + 解析独立成模块）。
 *
 * 旋转语义对齐 CameraX ImageProxy.imageInfo.rotationDegrees：
 * 「顺时针旋该角度后图像才 upright」，故 rotateCw 一律顺时针。
 */
data class YPlane(val data: ByteArray, val width: Int, val height: Int, val stride: Int)

object QrDecode {

    /** 顺时针旋转 90/180/270（0 原样返回）。 */
    fun rotateCw(plane: YPlane, degrees: Int): YPlane {
        val (data, w, h, stride) = plane
        return when (((degrees % 360) + 360) % 360) {
            90 -> {
                // (x, y) -> (h-1-y, x)：新图宽 h 高 w，紧凑无 padding
                val out = ByteArray(data.size)
                for (y in 0 until h) {
                    for (x in 0 until w) {
                        out[x * h + (h - 1 - y)] = data[y * stride + x]
                    }
                }
                YPlane(out, h, w, h)
            }
            180 -> {
                val out = ByteArray(data.size)
                for (y in 0 until h) {
                    for (x in 0 until w) {
                        out[(h - 1 - y) * stride + (w - 1 - x)] = data[y * stride + x]
                    }
                }
                YPlane(out, w, h, stride)
            }
            270 -> {
                // (x, y) -> (y, w-1-x)：新图宽 h 高 w，紧凑无 padding
                val out = ByteArray(data.size)
                for (y in 0 until h) {
                    for (x in 0 until w) {
                        out[y + (w - 1 - x) * h] = data[y * stride + x]
                    }
                }
                YPlane(out, h, w, h)
            }
            else -> plane
        }
    }

    /** QR 解码；NotFoundException（没对准码）是常态，返回 null 不抛。 */
    fun decode(plane: YPlane): String? {
        val source = PlanarYUVLuminanceSource(
            plane.data,
            plane.stride,
            plane.height,
            0,
            0,
            plane.width,
            plane.height,
            false,
        )
        return try {
            reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text
        } catch (_: NotFoundException) {
            null
        } finally {
            reader.reset()
        }
    }

    private val reader = MultiFormatReader().apply {
        setHints(
            mapOf(
                DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
                DecodeHintType.TRY_HARDER to true,
            ),
        )
    }
}
