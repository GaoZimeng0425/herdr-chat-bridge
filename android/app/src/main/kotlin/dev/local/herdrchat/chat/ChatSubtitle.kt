package dev.local.herdrchat.chat

/**
 * 会话头副标题（parity-1-discover 03；分支 session-info 01）：「项目目录 · 分支 · 模型」。
 * 缺哪项不显示哪项、不留孤立分隔点，三样都没有返回空串（调用方不出这一行）。分支与模型是 bridge 给的值，原样显示。
 */
fun chatSubtitle(cwd: String, branch: String, model: String): String = joinDotted(projectDir(cwd), branch, model)
