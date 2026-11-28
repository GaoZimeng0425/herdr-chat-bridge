package dev.local.herdrchat.ui.markdown

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString

/**
 * 代码块语法高亮：单遍正则，不建语法树（T3 Code 手机端用的是原生高亮引擎；这里取
 * 同一套 GitHub Dark 配色，覆盖注释 / 字符串 / 数字 / 关键字 / 函数调用五类）。
 */
object MdSyntax {
    val comment = Color(0xFF8B949E)
    val string = Color(0xFFA5D6FF)
    val number = Color(0xFF79C0FF)
    val keyword = Color(0xFFFF7B72)
    val function = Color(0xFFD2A8FF)

    /** 超过这个长度就不再高亮：流式里的超长输出不值得正则开销。 */
    const val MAX_CHARS = 30_000

    private val hashCommentLanguages =
        setOf("sh", "bash", "zsh", "shell", "console", "python", "py", "yaml", "yml", "toml", "ruby", "rb", "r", "makefile", "dockerfile", "perl", "pl", "elixir")
    private val markupLanguages = setOf("html", "xml", "svg", "vue", "jsx", "tsx", "markdown", "md")

    private val keywords = setOf(
        "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "def", "delete", "do", "else", "enum",
        "export", "extends", "fn", "for", "fun", "from", "func", "function", "if", "impl", "import", "in", "interface", "let",
        "loop", "match", "mod", "module", "mut", "new", "not", "null", "of", "package", "private", "pub", "public",
        "raise", "return", "select", "self", "static", "struct", "super", "switch", "then", "throw", "trait", "try",
        "type", "unsafe", "use", "val", "var", "where", "while", "with", "yield", "true", "false",
    )

    private fun pattern(language: String): Regex {
        val lang = language.trim().substringBefore(' ').lowercase()
        val comments = buildList {
            add("""/\*[\s\S]*?\*/""")
            add("""//[^\n]*""")
            if (lang in hashCommentLanguages) add("""#[^\n]*""")
            if (lang in markupLanguages) add("""<!--[\s\S]*?-->""")
            if (lang == "sql") add("""--[^\n]*""")
        }.joinToString("|")
        val words = keywords.joinToString("|") { Regex.escape(it) }
        return Regex(
            "(?<$GROUP_COMMENT>$comments)" +
                "|(?<$GROUP_STRING>\"(?:\\\\.|[^\"\\\\\n])*\"|'(?:\\\\.|[^'\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`)" +
                "|(?<$GROUP_NUMBER>\\b(?:0[xX][0-9a-fA-F_]+|\\d[\\d_]*(?:\\.\\d[\\d_]*)?(?:[eE][+-]?\\d+)?)[fFlLuU]*\\b)" +
                "|(?<$GROUP_KEYWORD>\\b(?:$words)\\b)" +
                "|(?<$GROUP_FUNCTION>\\b[A-Za-z_][A-Za-z0-9_]*(?=\\s*\\())",
        )
    }

    private const val GROUP_COMMENT = "c"
    private const val GROUP_STRING = "s"
    private const val GROUP_NUMBER = "n"
    private const val GROUP_KEYWORD = "k"
    private const val GROUP_FUNCTION = "f"
    val colors = listOf(
        GROUP_COMMENT to comment,
        GROUP_STRING to string,
        GROUP_NUMBER to number,
        GROUP_KEYWORD to keyword,
        GROUP_FUNCTION to function,
    )

    private val cache = object : LinkedHashMap<String, Regex>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Regex>?): Boolean = size > 32
    }

    @Synchronized
    internal fun regexFor(language: String): Regex = cache.getOrPut(language.trim().substringBefore(' ').lowercase()) { pattern(language) }
}

/** 给代码着色；[language] 是围栏后的语言标记（可空）。超长或无法识别时原样返回。 */
fun highlightCode(code: String, language: String): AnnotatedString {
    if (code.isEmpty() || code.length > MdSyntax.MAX_CHARS) return AnnotatedString(code)
    val regex = MdSyntax.regexFor(language)
    return buildAnnotatedString {
        append(code)
        for (match in regex.findAll(code)) {
            val color = MdSyntax.colors.firstNotNullOfOrNull { (group, col) ->
                match.groups[group]?.let { col }
            } ?: continue
            addStyle(SpanStyle(color = color), match.range.first, match.range.last + 1)
        }
    }
}
