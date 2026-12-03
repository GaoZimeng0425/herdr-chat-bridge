package dev.local.herdrchat.ui.chat

import android.util.Base64
import dev.local.herdrchat.net.ImageRef
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** 会话页的图片留存（message-model 08 评审返修）：解码好的图最多留 [MAX_LOADED_IMAGES] 张，超了先放掉最早取到的，滑回去再取。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [33])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ChatImagesTest {

    private val png = Base64.decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
        Base64.DEFAULT,
    )

    private fun ref(i: Int) = ImageRef("r$i", 0, null, "image/png", 72)

    @Test
    fun `取到的图超过上限 先放掉最早取到的 再滑到时重新取`() = runBlocking {
        val fetched = mutableListOf<ImageRef>()
        val images = ChatImages { ref ->
            fetched += ref
            png
        }
        val refs = (0..MAX_LOADED_IMAGES).map(::ref)
        refs.forEach { images.ensure(it) }

        assertEquals(ImageState.Loading, images.state(refs.first()))
        assertTrue(refs.drop(1).all { images.state(it) is ImageState.Loaded })

        images.ensure(refs.first())
        assertEquals(refs + refs.first(), fetched)
        assertTrue(images.state(refs.first()) is ImageState.Loaded)
        assertEquals("再取回第一张，放掉的是此时最早的第二张", ImageState.Loading, images.state(refs[1]))
    }
}
