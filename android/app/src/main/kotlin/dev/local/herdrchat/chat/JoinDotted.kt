package dev.local.herdrchat.chat

/** 非空项（去首尾空白）以「 · 」拼接，缺项不留孤立分隔点；会话卡片第三行与会话页副标题共用（session-info 01）。 */
fun joinDotted(vararg parts: String): String = parts.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" · ")
