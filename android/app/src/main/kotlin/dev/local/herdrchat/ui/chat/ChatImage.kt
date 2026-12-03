package dev.local.herdrchat.ui.chat

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import dev.local.herdrchat.net.ImageRef
import dev.local.herdrchat.ui.HerdrIcons
import dev.local.herdrchat.ui.theme.C
import dev.local.herdrchat.ui.theme.S
import dev.local.herdrchat.ui.theme.Ty
import kotlinx.coroutines.CancellationException
import java.util.Locale

/** 一张图此刻的样子（message-model 08）：还没取到（占位框）、取到了、取失败（可点按重试）。 */
sealed interface ImageState {
    data object Loading : ImageState

    data class Loaded(val bitmap: ImageBitmap) : ImageState

    data object Failed : ImageState
}

/**
 * 一个会话页里的图片（message-model 08）：按引用向 bridge 取、解码、在会话页开着时留着。只有图片框进入组合（列表滑到它）
 * 时才取，同一张同一时刻只取一次；取失败停在失败态，等点按重试，不自动重试。[load] 为 null（预览 / 不取图的场合）时一直是占位。
 * 解码好的图最多留 [MAX_LOADED_IMAGES] 张：超了放掉最早取到的（回到占位，再滑到时重取），截图多的长会话不至于撑爆内存。
 */
@Stable
class ChatImages(private val load: (suspend (ImageRef) -> ByteArray)?) {
    private val states = mutableStateMapOf<ImageRef, ImageState>()
    private val inFlight = mutableSetOf<ImageRef>()

    /** 已取到的图，按取到的先后排（最早的在前）。 */
    private val loadedOrder = ArrayDeque<ImageRef>()

    fun state(ref: ImageRef): ImageState = states[ref] ?: ImageState.Loading

    /** 还没取过（或点了重试）就取；取到解不出图也算失败。图片框离开组合时协程被取消，下次滑到再取。 */
    suspend fun ensure(ref: ImageRef) {
        val fetch = load ?: return
        if (states[ref] != null || !inFlight.add(ref)) return
        try {
            val bitmap = decode(fetch(ref))
            if (bitmap == null) states[ref] = ImageState.Failed else keep(ref, bitmap)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            states[ref] = ImageState.Failed
        } finally {
            inFlight.remove(ref)
        }
    }

    private fun keep(ref: ImageRef, bitmap: ImageBitmap) {
        states[ref] = ImageState.Loaded(bitmap)
        loadedOrder.remove(ref)
        loadedOrder.addLast(ref)
        while (loadedOrder.size > MAX_LOADED_IMAGES) states.remove(loadedOrder.removeFirst())
    }

    /** 点按重试：回到占位，图片框的取图效果随之重来。 */
    fun retry(ref: ImageRef) {
        states.remove(ref)
    }

    companion object {
        /** 预览 / 截图基线用：各张图停在给定的样子。 */
        fun preview(states: Map<ImageRef, ImageState>): ChatImages = ChatImages(null).also { it.states.putAll(states) }

        /** 解码时把长边压到 [MAX_DECODE_EDGE] 以内（手机屏上用不着更大，省内存）。 */
        private fun decode(bytes: ByteArray): ImageBitmap? {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / sample > MAX_DECODE_EDGE) sample *= 2
            val options = BitmapFactory.Options().apply { inSampleSize = sample }
            return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.asImageBitmap()
        }

        private const val MAX_DECODE_EDGE = 2048

        /** 不取图的场合（预览、没有图片来源的气泡）：一直是占位。 */
        val Placeholder = ChatImages(null)
    }
}

/** 一个会话页最多留几张解码好的图（每张长边 ≤ 2048，最坏约 16 MB）。 */
internal const val MAX_LOADED_IMAGES = 24

internal const val IMAGE_DESCRIPTION = "图片（点开全屏）"
internal const val IMAGE_FAILED_LABEL = "图片加载失败 · 点按重试"
internal const val IMAGE_VIEWER_TAG = "image-viewer"

internal fun chatImageTag(ref: ImageRef) = "chat-image:${ref.rowId}:${ref.block}:${ref.inner ?: "-"}"

/** 占位框上的「格式 · 大小」：PNG · 72 B / JPEG · 366 KB / PNG · 1.4 MB。 */
internal fun imageLabel(ref: ImageRef): String {
    val format = ref.mediaType.substringAfter("image/").uppercase(Locale.ROOT).ifBlank { "图片" }
    val size = when {
        ref.bytes < 1024 -> "${ref.bytes} B"
        ref.bytes < 1024 * 1024 -> "${ref.bytes / 1024} KB"
        else -> String.format(Locale.ROOT, "%.1f MB", ref.bytes / (1024.0 * 1024.0))
    }
    return "$format · $size"
}

/**
 * 会话里的一张图（DESIGN.md `chat-image`）：固定大小的圆角框（chat-image 尺寸、md-card 底、md-border 发丝边框），
 * 取到前后框一样大——列表不跳。占位 = 图标 + 「格式 · 大小」；取到 = 图等比放在框里（Fit）；失败 = 图标 + 「点按重试」。
 * 进入组合即取（列表滑到它）；点已取到的图全屏看（`image-viewer`）。按压裁进圆角（总规矩 7）。
 */
@Composable
fun ChatImage(ref: ImageRef, images: ChatImages, modifier: Modifier = Modifier) {
    val state = images.state(ref)
    LaunchedEffect(ref, state) {
        if (state == ImageState.Loading) images.ensure(ref)
    }
    var viewing by remember(ref) { mutableStateOf(false) }
    Box(
        modifier
            .testTag(chatImageTag(ref))
            .size(S.chatImageWidth, S.chatImageHeight)
            .clip(S.codeFrame)
            .background(C.Card)
            .border(1.dp, C.Border, S.codeFrame)
            .clickable(enabled = state != ImageState.Loading) {
                when (state) {
                    is ImageState.Loaded -> viewing = true
                    ImageState.Failed -> images.retry(ref)
                    ImageState.Loading -> Unit
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        when (state) {
            is ImageState.Loaded -> Image(
                bitmap = state.bitmap,
                contentDescription = IMAGE_DESCRIPTION,
                contentScale = ContentScale.Fit,
                modifier = Modifier.fillMaxSize(),
            )
            ImageState.Loading -> ImageNote(HerdrIcons.Image, imageLabel(ref))
            ImageState.Failed -> ImageNote(HerdrIcons.BrokenImage, IMAGE_FAILED_LABEL)
        }
    }
    val loaded = state as? ImageState.Loaded
    if (viewing && loaded != null) ImageViewer(loaded.bitmap, onClose = { viewing = false })
}

/** 一块里连着的几张图（工具看的、或你一次粘贴的几张）：竖排，间距 6。 */
@Composable
fun ChatImageColumn(refs: List<ImageRef>, images: ChatImages, modifier: Modifier = Modifier) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (ref in refs) ChatImage(ref, images)
    }
}

@Composable
private fun ImageNote(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(icon, contentDescription = null, tint = C.T3, modifier = Modifier.size(20.dp))
        Text(label, fontSize = Ty.microSize, color = C.T3, modifier = Modifier.padding(horizontal = 12.dp))
    }
}

/**
 * 全屏看图（DESIGN.md `image-viewer`）：黑底整屏，图等比放满；双指缩放（1–5 倍）与拖动；点一下或返回键收起。无动画。
 */
@Composable
private fun ImageViewer(bitmap: ImageBitmap, onClose: () -> Unit) {
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        var scale by remember { mutableFloatStateOf(1f) }
        var offset by remember { mutableStateOf(Offset.Zero) }
        Box(
            Modifier
                .fillMaxSize()
                .background(C.Bg)
                .testTag(IMAGE_VIEWER_TAG)
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        scale = (scale * zoom).coerceIn(1f, MAX_ZOOM)
                        offset = if (scale == 1f) Offset.Zero else offset + pan
                    }
                }
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, onClick = onClose),
        ) {
            Image(
                bitmap = bitmap,
                contentDescription = null,
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        scaleX = scale
                        scaleY = scale
                        translationX = offset.x
                        translationY = offset.y
                    },
            )
        }
    }
}

private const val MAX_ZOOM = 5f
