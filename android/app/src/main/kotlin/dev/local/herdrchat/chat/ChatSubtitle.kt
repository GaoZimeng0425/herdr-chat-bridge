package dev.local.herdrchat.chat

/**
 * 会话头副标题（parity-1-discover 03；分支 session-info 01）：「项目目录 · 分支」。
 * 缺哪项不显示哪项、不留孤立分隔点，两样都没有返回空串（调用方不出这一行）。分支是 bridge 给的值，原样显示。
 * agent 名与模型 2026-12-19 起不在这里：agent 由头部的 harness logo 标识、模型在输入框下面的状态行里（见 [sessionStatusFor]）。
 */
fun chatSubtitle(cwd: String, branch: String): String = joinDotted(projectDir(cwd), branch)
