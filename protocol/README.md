# protocol/

三端共享的协议样本。每个 `.json` 文件是 bridge → 手机方向的一帧完整消息，
android/ios 的单元测试直接读这里的文件解码，保证两端与 bridge 对同一份样本行为一致。

当前 fixtures 是按 `docs/protocol.md` 手写的种子样本。bridge 加 `--record-fixtures`
开发开关后，从这里开始用真实录制的帧替换（协议每次变更必须同步重录，见根 README）。
