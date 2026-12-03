package dev.local.herdrchat.ui

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import org.junit.Assert.assertTrue

/** 按完整文字取节点的语义边界（合并树）：可点容器里的文字命中的是整个容器。 */
internal fun AndroidComposeTestRule<*, *>.boundsOf(text: String): Rect =
    onNodeWithText(text).fetchSemanticsNode().boundsInRoot

/** 这几段文字都完整排版（没有被裁、没有省略号），且右缘不超出屏幕。 */
internal fun AndroidComposeTestRule<*, *>.assertTextsFitOnScreen(vararg texts: String) {
    val rootRight = onRoot().fetchSemanticsNode().boundsInRoot.right
    for (text in texts) {
        onNodeWithText(text, useUnmergedTree = true).assertNotTruncated()
        val right = boundsOf(text).right
        assertTrue("「$text」右缘 $right 超出屏幕 $rootRight", right <= rootRight)
    }
}

/**
 * 文字完整排版：每行都排在字框内、没有被省略号吃掉、高度不超。不用 `hasVisualOverflow`——它拿字框宽
 * 去比排版时的宽度上界，按内容自适应宽的文字会恒为真。
 */
internal fun SemanticsNodeInteraction.assertNotTruncated(): List<TextLayoutResult> {
    val results = mutableListOf<TextLayoutResult>()
    performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
    assertTrue("应能取到排版结果", results.isNotEmpty())
    for (result in results) {
        assertTrue("文字应完整显示、无截断: \"${result.layoutInput.text}\" ${result.size}", !result.isTruncated())
    }
    return results
}

private fun TextLayoutResult.isTruncated(): Boolean {
    if (lineCount == 0) return true
    for (line in 0 until lineCount) {
        if (isLineEllipsized(line)) return true
        if (getLineRight(line) > size.width + 0.5f || getLineLeft(line) < -0.5f) return true
    }
    return multiParagraph.height > size.height + 0.5f
}

/** 这段文字排版时用的 Density 的 fontScale（文字不在树上时为 null）——用来读「主题此刻实际给文字的缩放」。 */
internal fun AndroidComposeTestRule<*, *>.textDensityFontScale(text: String): Float? {
    val config = onAllNodes(hasText(text), useUnmergedTree = true).fetchSemanticsNodes().firstOrNull()?.config ?: return null
    val key = SemanticsActions.GetTextLayoutResult
    if (!config.contains(key)) return null
    val results = mutableListOf<TextLayoutResult>()
    config[key].action?.invoke(results)
    return results.firstOrNull()?.layoutInput?.density?.fontScale
}
