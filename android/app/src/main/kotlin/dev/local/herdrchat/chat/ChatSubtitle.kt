package dev.local.herdrchat.chat

/**
 * 会话头副标题（parity-1-discover 03）：「项目目录 · 模型」。模型为空只显示目录、目录为空只显示模型，
 * 两样都没有返回空串（调用方不出这一行）。模型是 bridge 给的短名，原样显示。
 */
fun chatSubtitle(cwd: String, model: String): String =
    listOf(projectDir(cwd), model.trim()).filter { it.isNotEmpty() }.joinToString(" · ")
