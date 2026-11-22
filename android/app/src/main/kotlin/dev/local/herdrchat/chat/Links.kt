package dev.local.herdrchat.chat

/**
 * 链接白名单（chatv2 01 票，spec 决策 7）：AI 消息里仅 http(s) 链接可点，其余协议
 * （file://、自定义 scheme）渲染为纯文本——Android 上 UriHandler 开自定义协议会炸
 * ActivityNotFound。两层防线：本文件做 markdown 文本层改写（不可点视觉），点击层由
 * AiRich 的 LocalOnLinkClicked 白名单兜底（裸 autolink 等非 []() 形态）。
 */

/** 仅 http(s) 可点（相对路径 / 无 scheme / 其它协议一律 false）。 */
fun isClickableLink(url: String): Boolean =
    url.startsWith("http://", ignoreCase = true) || url.startsWith("https://", ignoreCase = true)

/** `[文本](dest)` / `![alt](dest)` 且 dest 带 scheme、非 http(s) → 剥成纯文本（图片落 alt）。
 *  只改确定形状：无 scheme 的相对链接、不成对的括号方括号原样保留（易碎逻辑纪律）。 */
private val mdLink = Regex("""(!?)\[([^\[\]]*)]\((\w[\w+.-]*:[^)\s]*)\)""")

fun sanitizeMarkdownLinks(md: String): String =
    mdLink.replace(md) { m ->
        val (bangIgnored, label, dest) = m.destructured
        if (isClickableLink(dest)) m.value else label
    }
