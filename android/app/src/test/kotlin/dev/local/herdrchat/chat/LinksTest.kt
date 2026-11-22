package dev.local.herdrchat.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 链接白名单（chatv2 01 票，spec 决策 7）：仅 http(s) 可点；其余协议 markdown 预处理
 *  成纯文本（自定义 scheme 在 Android 点了会炸 ActivityNotFound）。 */
class LinksTest {

    @Test fun httpAndHttpsAreClickable() {
        assertTrue(isClickableLink("http://example.com"))
        assertTrue(isClickableLink("https://example.com/a?b=1"))
    }

    @Test fun otherSchemesAreNotClickable() {
        assertFalse(isClickableLink("file:///tmp/a.txt"))
        assertFalse(isClickableLink("obsidian://open?vault=x"))
        assertFalse(isClickableLink("javascript:alert(1)"))
        assertFalse(isClickableLink("example.com/no-scheme"))
        assertFalse(isClickableLink(""))
    }

    @Test fun nonHttpInlineLinkBecomesPlainText() {
        assertEquals(
            "看这个笔记",
            sanitizeMarkdownLinks("看[这个笔记](obsidian://open?vault=x)"),
        )
    }

    @Test fun httpInlineLinkUntouched() {
        val md = "看[文档](https://docs.example.com/a)和[内部](http://10.0.0.1/x)"
        assertEquals(md, sanitizeMarkdownLinks(md))
    }

    @Test fun nonHttpImageFallsBackToAltText() {
        assertEquals(
            "本地截图",
            sanitizeMarkdownLinks("![本地截图](file:///tmp/shot.png)"),
        )
    }

    @Test fun bareAutolinkAndNormalTextUntouched() {
        // 裸 URL（非 []() 形态）不归本函数管——点击层 LocalOnLinkClicked 拦截兜底
        val md = "见 https://example.com 与 file:///tmp/a.txt"
        assertEquals(md, sanitizeMarkdownLinks(md))
    }

    @Test fun adjacentLinksEachHandled() {
        assertEquals(
            "甲 和 [文档](https://e.com)",
            sanitizeMarkdownLinks("[甲](file:///a) 和 [文档](https://e.com)"),
        )
    }

    @Test fun emptyLinkDestAndParensInTextUntouched() {
        // 空目标 `[]()`、括号不成 URI 形态、无 () 的方括号都不动（易碎逻辑：只改确定形状）
        val md = "数组 a[0] (重要) 和 []() 结尾"
        assertEquals(md, sanitizeMarkdownLinks(md))
    }
}
