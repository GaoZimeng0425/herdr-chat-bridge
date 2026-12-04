package dev.local.herdrchat.chat

/**
 * 会话头副标题（parity-1-discover 03；分支 session-info 01；agent-adapters 02）：「agent 名 · 项目目录 · 分支 · 模型」。
 * 缺哪项不显示哪项、不留孤立分隔点，四样都没有返回空串（调用方不出这一行）。分支与模型是 bridge 给的值，原样显示；
 * agent 名按 hc 上报的种类（[AgentKind]）给，认不出的种类不出这一项。
 */
fun chatSubtitle(cwd: String, branch: String, model: String, app: String = ""): String =
    joinDotted(AgentKind.of(app)?.label.orEmpty(), projectDir(cwd), branch, model)
