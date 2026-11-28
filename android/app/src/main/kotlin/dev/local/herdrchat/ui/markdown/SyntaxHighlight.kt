package dev.local.herdrchat.ui.markdown

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString

/**
 * 代码块语法高亮：单遍线性扫描，不建语法树。T3 Code 手机端用的是原生高亮引擎，这里取
 * 同一套 GitHub Dark 配色，覆盖注释 / 字符串 / 数字 / 关键字 / 函数调用五类。
 *
 * 是手写扫描器而不是一条大正则：正则遇到没闭合的块注释起始符或 HTML 注释会退化成平方级
 * （3 万字符实测 1–2.7 秒），而它跑在组合期的主线程上。扫描器对任何输入都只走一遍。
 */
object MdSyntax {
    val comment = Color(0xFF8B949E)
    val string = Color(0xFFA5D6FF)
    val number = Color(0xFF79C0FF)
    val keyword = Color(0xFFFF7B72)
    val function = Color(0xFFD2A8FF)

    /** 超过这个长度就不再高亮：流式里的超长输出不值得扫。 */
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

    private val NUMBER = Regex("""(?:0[xX][0-9a-fA-F_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)[fFlLuU]*""")

    private val commentStyle = SpanStyle(color = comment)
    private val stringStyle = SpanStyle(color = string)
    private val numberStyle = SpanStyle(color = number)
    private val keywordStyle = SpanStyle(color = keyword)
    private val functionStyle = SpanStyle(color = function)

    /** 语言标记：围栏后面的第一段（`js title="a.js"` → `js`），原样大小写，供代码块头部显示。 */
    fun languageTag(language: String): String = language.trim().substringBefore(' ')

    private fun usesHashComments(language: String) = languageTag(language).lowercase() in hashCommentLanguages
    private fun usesMarkupComments(language: String) = languageTag(language).lowercase() in markupLanguages
    private fun usesSqlComments(language: String) = languageTag(language).lowercase() == "sql"

    private fun asciiLetter(c: Char) = c in 'a'..'z' || c in 'A'..'Z' || c == '_'
    private fun wordChar(c: Char) = asciiLetter(c) || c in '0'..'9'

    /**
     * 给 [code] 着色。[language] 是围栏后的语言标记，只决定注释符（`#` 只在 shell / python 一类
     * 语言里算注释，`<!-- -->` 只在标记语言里算，`--` 只在 SQL 里算）。超长或为空时原样返回。
     *
     * 每个位置的优先级：注释 > 字符串 > 数字 > 关键字 > 函数调用。没闭合的字符串与块注释
     * 不着色，也不吞掉后面的内容（散文里的撇号不能让整行失去高亮）。
     */
    fun highlight(code: String, language: String): AnnotatedString {
        if (code.isEmpty() || code.length > MAX_CHARS) return AnnotatedString(code)
        val hashComments = usesHashComments(language)
        val markupComments = usesMarkupComments(language)
        val sqlComments = usesSqlComments(language)
        return buildAnnotatedString {
            append(code)
            val n = code.length
            var i = 0
            // 见过一次没闭合的块注释，后面就不可能再有闭合符——不再逐个重找
            var blockComments = true
            var markupCommentsOpen = true
            // 行内没闭合的引号：到行尾为止，同一种引号不再当字符串起点
            var doubleQuoteDeadUntil = -1
            var singleQuoteDeadUntil = -1

            fun span(style: SpanStyle, start: Int, end: Int) = addStyle(style, start, end.coerceAtMost(n))
            fun lineEnd(from: Int): Int = code.indexOf('\n', from).let { if (it < 0) n else it }

            while (i < n) {
                val c = code[i]
                val next = if (i + 1 < n) code[i + 1] else ' '
                when {
                    c == '/' && next == '*' && blockComments -> {
                        val end = code.indexOf("*/", i + 2)
                        if (end >= 0) {
                            span(commentStyle, i, end + 2)
                            i = end + 2
                        } else {
                            blockComments = false
                            i++
                        }
                    }
                    c == '/' && next == '/' -> {
                        val end = lineEnd(i)
                        span(commentStyle, i, end)
                        i = end
                    }
                    c == '#' && hashComments -> {
                        val end = lineEnd(i)
                        span(commentStyle, i, end)
                        i = end
                    }
                    c == '-' && next == '-' && sqlComments -> {
                        val end = lineEnd(i)
                        span(commentStyle, i, end)
                        i = end
                    }
                    c == '<' && markupComments && markupCommentsOpen && code.startsWith("<!--", i) -> {
                        val end = code.indexOf("-->", i + 4)
                        if (end >= 0) {
                            span(commentStyle, i, end + 3)
                            i = end + 3
                        } else {
                            // 见过一次没闭合的，后面不可能再有闭合符
                            markupCommentsOpen = false
                            i++
                        }
                    }
                    c == '"' && i >= doubleQuoteDeadUntil || c == '\'' && i >= singleQuoteDeadUntil || c == '`' -> {
                        val end = stringEnd(code, i)
                        if (end > 0) {
                            span(stringStyle, i, end)
                            i = end
                        } else {
                            // 行内引号没闭合：记住到行尾为止都不再找，撇号多的散文不至于每处都重扫一行
                            val dead = lineEnd(i)
                            if (c == '"') {
                                doubleQuoteDeadUntil = dead
                            } else if (c == '\'') {
                                singleQuoteDeadUntil = dead
                            }
                            i++
                        }
                    }
                    c in '0'..'9' && (i == 0 || !wordChar(code[i - 1])) -> {
                        val match = NUMBER.matchAt(code, i)
                        // 数字后面紧跟字母或数字不算数字（`42px`），与原先的词边界一致
                        val end = match?.range?.last?.plus(1) ?: i
                        if (match != null && (end == n || !wordChar(code[end]))) {
                            span(numberStyle, i, end)
                            i = end
                        } else {
                            i++
                        }
                    }
                    asciiLetter(c) -> {
                        var j = i + 1
                        while (j < n && wordChar(code[j])) j++
                        val word = code.substring(i, j)
                        when {
                            word in keywords -> span(keywordStyle, i, j)
                            else -> {
                                var k = j
                                while (k < n && code[k].isWhitespace()) k++
                                if (k < n && code[k] == '(') span(functionStyle, i, j)
                            }
                        }
                        i = j
                    }
                    else -> i++
                }
            }
        }
    }

    /** 从 [start] 处的引号找字符串的结束位置（不含转义）；没闭合返回 -1。 */
    private fun stringEnd(code: String, start: Int): Int {
        val quote = code[start]
        var j = start + 1
        while (j < code.length) {
            val d = code[j]
            if (d == '\\') {
                // 转义只认「反斜杠 + 同一行的下一个字符」；反斜杠贴着行尾等于没闭合
                if (j + 1 < code.length && code[j + 1] != '\n') {
                    j += 2
                    continue
                }
                return -1
            }
            if (d == quote) return j + 1
            // 单双引号的字符串不能跨行
            if (d == '\n' && quote != '`') return -1
            j++
        }
        return -1
    }
}

/** 给代码着色；[language] 是围栏后的语言标记。超长或为空时原样返回。 */
fun highlightCode(code: String, language: String): AnnotatedString = MdSyntax.highlight(code, language)
