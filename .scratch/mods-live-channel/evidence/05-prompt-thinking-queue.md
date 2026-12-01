# 票 05 实测：用户输入、思考片段、排队（2026-12-01）

实验台 `scripts/mods-spike/spike.py` 的 `p05`（默认模型 Opus 5.5 与 `--model sonnet` 各一次）、`p05q`、`p05q2`（`--gap 0` 与 `--gap 4`）。
接收端只绑回环、场景结束即关；实验会话已按会话号 `cleanup --yes` 清掉。时间戳是接收端收到的毫秒钟（`t_rx`）。
下面每段是从 `timeline.jsonl` 里摘的行（Mods 上报的事件名 ¦ 时刻 ¦ 摘要；DRV = 实验台自己的动作；`chunk` = turn.step 片段，正文片段略去）。

## 结论

1. **思考片段在本机是空的**：Opus 5.5 与 Sonnet 5.5 的 `turn.step` 思考片段都是 `{"kind":"thinking","text":""}`，落盘的思考行 `thinking` 也是空串（只带签名）。
   片段种类计数：Opus 一次 `{"engine":35,"text":153,"tool":1,"input":6,"stop":5,"thinking":2}`；Sonnet 一次 `{"engine":28,"text":177,"stop":4,"thinking":3}`。
2. **用户输入**：`prompt.submit` 给原文（经 hc 发的带 `<hc from=…>` 外壳，与文件里的字符串相同），之后 `session.append`（门 `prompt`，`content` 是一个 text 块的数组）——文件里是字符串。两者间隔：p05 四次 236 / 180 / 236 / 115 毫秒；p05q2 两次 3.4 / 7.7 秒（当时机器负载均值约 50，另一个会话在编译）。
3. **回复进行中发的一句（排队）**：`prompt.submit` 带着正在进行的那一轮的 `turnId`；随后 `queue` 门有一条 user 记录，**不进文件**；这一轮 `turn.complete` 之后才由 `prompt` 门落成一行（文件里 `promptSource:"queued"`）。
4. **两句连发**：几乎同时发的两句被输入框拼成**一次** `prompt.submit`（一行落盘）；相隔 4 秒的两句是两次 `prompt.submit`、都带第一轮的 `turnId`，第一轮结束后**各落一行**（相隔约 0.6 秒），再一起答。

## p05（Opus 5.5，默认模型）

```
DRV ¦ 1796118790402 ¦ turn.sent T1-思考
DRV ¦ 1796118790402 ¦ send 请先仔细思考，再只回复一个数字：17 乘以 23 再减去 19 等于多少？
prompt.submit ¦ 1796118791808 ¦ {"text":"<hc from=\"t1nv\">请先仔细思考，再只回复一个数字：17 乘以 23 再减去 19 等于多少？</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796118792044 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"c5136d14-c47a-4b13-b45f-8ae9a1baaa19","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">请先仔细思考，再只回复一个数字：17 乘以 23 再减去 19 等于多少？</
turn.start ¦ 1796118792110 ¦ {"text":"<hc from=\"t1nv\">请先仔细思考，再只回复一个数字：17 乘以 23 再减去 19 等于多少？</hc>","turnId":"35026204-69f2-4cf8-8dcb-359909e8bb8c"}
session.append ¦ 1796118794437 ¦ {"phase":"pre","door":"queue","msgType":"user","uuid":"60cfb630-42de-4302-aa8a-1c41cea779e8","content":"[{\"type\":\"text\",\"text\":\"<event kind=\\\"repl-eval\\\" at=\\\"2026-12-01T09:53:14.423Z\
session.append ¦ 1796118794457 ¦ {"phase":"pre","door":"queue","msgType":"user","uuid":"26561ad6-0c19-4ea9-99cd-fc5c94a3badd","content":"[{\"type\":\"text\",\"text\":\"<event kind=\\\"repl-eval\\\" at=\\\"2026-12-01T09:53:14.423Z\
turn.complete ¦ 1796118795553 ¦ {"answer":"372","durationMs":3799,"isAborted":false,"turnId":"35026204-69f2-4cf8-8dcb-359909e8bb8c","reason":"answer","usage":{"input_tokens":4,"output_tokens":64,"cache_read_input_tokens":59939,"ca
DRV ¦ 1796118795553 ¦ turn.done T1-思考
DRV ¦ 1796118797055 ¦ turn.sent T2-长回复
DRV ¦ 1796118797055 ¦ send 这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 25，每行格式「数字. 一句 12 字左右的中文短句」，直接输出。
prompt.submit ¦ 1796118797291 ¦ {"text":"<hc from=\"t1nv\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 25，每行格式「数字. 一句 12 字左右的中文短句」，直接输出。</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796118797471 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"03c612e8-9bee-4ab7-8243-d4008836591e","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到
turn.start ¦ 1796118797495 ¦ {"text":"<hc from=\"t1nv\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 25，每行格式「数字. 一句 12 字左右的中文短句」，直接输出。</hc>","turnId":"6cdc8fa6-858d-4fb8-884d-d9faa793e734"}
chunk ¦ 1796118798868 ¦ {"kind":"thinking","index":0,"text":"","ref":3}
DRV ¦ 1796118799893 ¦ send 排队的第二句：只回复 好
prompt.submit ¦ 1796118800121 ¦ {"text":"<hc from=\"t1nv\">排队的第二句：只回复 好</hc>","wait":false,"origin":{"kind":"composer"},"turnId":"6cdc8fa6-858d-4fb8-884d-d9faa793e734"}
session.append ¦ 1796118800273 ¦ {"phase":"pre","door":"queue","msgType":"user","uuid":"6440e348-92ca-44b7-aa58-303a23b1737b","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队的第二句：只回复 好</hc>\"}]","keys":["message"
turn.complete ¦ 1796118805667 ¦ {"answer":"1. 清晨的阳光洒满了整个小院\n2. 窗外的鸟儿正在欢快地歌唱\n3. 一杯热茶让人感到格外温暖\n4. 微风轻轻吹过金黄的麦田里\n5. 孩子们在操场上开心地奔跑\n6. 老人坐在树下慢慢地下象棋\n7. 远处的山峰被白云轻轻环绕\n8. 小猫蜷缩在沙发上安静睡觉\n9. 雨后的街道显得格外地清新\n10. 书架上摆满了各种有趣的书\n11. 夜晚的星空美丽得令人陶醉
DRV ¦ 1796118805667 ¦ turn.done T2-长回复
session.append ¦ 1796118805690 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"60b0cf6a-bcc3-4c9f-a364-90685bb7f7ff","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队的第二句：只回复 好</hc>\"}]","keys":["message
turn.start ¦ 1796118805702 ¦ {"text":"<hc from=\"t1nv\">排队的第二句：只回复 好</hc>","turnId":"252cdaa2-21cb-4a99-9200-211c00059a99"}
turn.complete ¦ 1796118806850 ¦ {"answer":"好","durationMs":1172,"isAborted":false,"turnId":"252cdaa2-21cb-4a99-9200-211c00059a99","reason":"answer","usage":{"input_tokens":4,"output_tokens":3,"cache_read_input_tokens":46087,"cache
prompt.submit ¦ 1796118813917 ¦ {"text":"<hc from=\"t1nv\">/exit</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796118814229 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"4e99ab2d-2f89-4068-a47f-3de20177630a","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">/exit</hc>\"}]","keys":["message","door
turn.start ¦ 1796118814255 ¦ {"text":"<hc from=\"t1nv\">/exit</hc>","turnId":"2e00ba26-762a-4c07-8ee6-da3dc1d89326"}
chunk ¦ 1796118815472 ¦ {"kind":"thinking","index":0,"text":"","ref":3}
turn.complete ¦ 1796118816636 ¦ {"answer":"这条 `/exit` 是经 hc 从 t1nv 转发来的，只是普通文本，没有当作命令执行，会话还开着。我没法自己结束会话。如果要退出，请直接在这个 tab 的输入框里输入 `/exit`。","durationMs":2734,"isAborted":false,"turnId":"2e00ba26-762a-4c07-8ee6-da3dc1d89326","reason
```

## p05q2 --gap 0（几乎同时发两句）

```
DRV ¦ 1796122777651 ¦ turn.sent Q2-长回复
DRV ¦ 1796122777651 ¦ send 这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。
prompt.submit ¦ 1796122788429 ¦ {"text":"<hc from=\"t1nv\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796122791851 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"2cf4221d-7b26-462d-a902-5fd2b1fba4f8","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到
turn.start ¦ 1796122793181 ¦ {"text":"<hc from=\"t1nv\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。</hc>","turnId":"96654e25-6b7f-4894-b78d-6dd02089a54b"}
DRV ¦ 1796122807018 ¦ send 排队一：只回复 甲
DRV ¦ 1796122807365 ¦ send 排队二：只回复 乙
prompt.submit ¦ 1796122808243 ¦ {"text":"<hc from=\"t1nv\">排队一：只回复 甲</hc><hc from=\"t1nv\">排队二：只回复 乙</hc>","wait":false,"origin":{"kind":"composer"},"turnId":"96654e25-6b7f-4894-b78d-6dd02089a54b"}
session.append ¦ 1796122810215 ¦ {"phase":"pre","door":"queue","msgType":"user","uuid":"65f66a0d-7dc1-48ca-9d83-12eec7cf073d","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队一：只回复 甲</hc><hc from=\\\"t1nv\\\">排队二：
turn.complete ¦ 1796122836632 ¦ {"answer":"1. 清晨的阳光洒在窗台上，暖意融融。\n2. 一杯热茶在手，心情格外平静安然。\n3. 街角的小店飘出刚出炉的面包香。\n4. 孩子们在操场上奔跑，笑声不断。\n5. 微风吹过树梢，叶子沙沙作响。\n6. 地铁里人来人往，各自奔向远方。\n7. 图书馆的角落里，有人在安静读书。\n8. 雨后的空气清新，带着泥土的味道。\n9. 老人坐在公园长椅上晒着太阳。\n10. 一
DRV ¦ 1796122836633 ¦ turn.done Q2-长回复
session.append ¦ 1796122839029 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"a20a5da6-56e3-4507-bff4-d28cbac1a4e0","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队一：只回复 甲</hc><hc from=\\\"t1nv\\\">排队二
turn.start ¦ 1796122839694 ¦ {"text":"<hc from=\"t1nv\">排队一：只回复 甲</hc><hc from=\"t1nv\">排队二：只回复 乙</hc>","turnId":"e72843fa-67d3-4a48-8219-779e6b25983e"}
turn.complete ¦ 1796122842482 ¦ {"answer":"甲\n乙","durationMs":5366,"isAborted":false,"turnId":"e72843fa-67d3-4a48-8219-779e6b25983e","reason":"answer","usage":{"input_tokens":2,"output_tokens":38,"cache_read_input_tokens":45488,"c
prompt.submit ¦ 1796122857354 ¦ {"text":"<hc from=\"t1nv\">/exit</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796122859553 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"ffb8f867-a923-4a68-8f91-749ccdf07e70","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">/exit</hc>\"}]","keys":["message","door
turn.start ¦ 1796122859626 ¦ {"text":"<hc from=\"t1nv\">/exit</hc>","turnId":"579bad59-1db7-4ae8-82f9-9bc57d368611"}
turn.complete ¦ 1796122863005 ¦ {"answer":"通过 hc 转发来的 `/exit` 在我这里只是普通文字，不是命令，所以这个会话不会结束。要结束会话，请直接在本 tab 的输入框里输入 `/exit`。","durationMs":6078,"isAborted":false,"turnId":"579bad59-1db7-4ae8-82f9-9bc57d368611","reason":"answer","usag
```

## p05q2 --gap 4（同一轮里相隔 4 秒发两句）

```
DRV ¦ 1796122952705 ¦ turn.sent Q2-长回复
DRV ¦ 1796122952705 ¦ send 这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。
prompt.submit ¦ 1796122960294 ¦ {"text":"<hc from=\"t1nv\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796122968040 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"307e58f6-6e71-4354-b595-ce48e9df8925","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到
turn.start ¦ 1796122971006 ¦ {"text":"<hc from=\"t1nv\">这是一次通道测试：不要读写任何文件、不要用任何技能、不要派子代理。从 1 数到 60，每行格式「数字. 一句 20 字左右的中文短句」，直接输出。</hc>","turnId":"aa9f43ce-56f8-445d-b512-cc75fa9936ec"}
DRV ¦ 1796122977755 ¦ send 排队一：只回复 甲
prompt.submit ¦ 1796122978670 ¦ {"text":"<hc from=\"t1nv\">排队一：只回复 甲</hc>","wait":false,"origin":{"kind":"composer"},"turnId":"aa9f43ce-56f8-445d-b512-cc75fa9936ec"}
DRV ¦ 1796122982012 ¦ send 排队二：只回复 乙
session.append ¦ 1796122982277 ¦ {"phase":"pre","door":"queue","msgType":"user","uuid":"9f5e4ba7-048e-4197-b202-c3b599488cbf","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队一：只回复 甲</hc>\"}]","keys":["message","d
prompt.submit ¦ 1796122982597 ¦ {"text":"<hc from=\"t1nv\">排队二：只回复 乙</hc>","wait":false,"origin":{"kind":"composer"},"turnId":"aa9f43ce-56f8-445d-b512-cc75fa9936ec"}
session.append ¦ 1796122992263 ¦ {"phase":"pre","door":"queue","msgType":"user","uuid":"baae52f5-004c-47b0-8e6e-2a1db83a1416","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队二：只回复 乙</hc>\"}]","keys":["message","d
turn.complete ¦ 1796123009191 ¦ {"answer":"1. 清晨的阳光洒在窗台上，屋里渐渐暖和起来。\n2. 一杯热茶冒着白气，让人心里格外踏实。\n3. 街角的面包店飘出香味，路人纷纷驻足。\n4. 小猫蜷在沙发上打盹，尾巴轻轻摆动着。\n5. 公交车准时到站，乘客们有序地上下车。\n6. 公园里的老人在打太极，动作舒缓从容。\n7. 风吹过树梢沙沙作响，像在低声细语。\n8. 孩子们背着书包，蹦蹦跳跳地去上学。\n9. 
DRV ¦ 1796123009193 ¦ turn.done Q2-长回复
session.append ¦ 1796123011220 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"a1c9e024-1af0-4068-abba-cb05778afe03","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队一：只回复 甲</hc>\"}]","keys":["message","
session.append ¦ 1796123011841 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"05944939-3b3e-4d0a-a6ee-52258692b877","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">排队二：只回复 乙</hc>\"}]","keys":["message","
turn.start ¦ 1796123012321 ¦ {"text":"<hc from=\"t1nv\">排队二：只回复 乙</hc>","turnId":"1fdc76be-3f5d-441f-8807-a83aeba15af7"}
turn.complete ¦ 1796123017244 ¦ {"answer":"甲\n\n乙","durationMs":7957,"isAborted":false,"turnId":"1fdc76be-3f5d-441f-8807-a83aeba15af7","reason":"answer","usage":{"input_tokens":4,"output_tokens":7,"cache_read_input_tokens":45438,"
prompt.submit ¦ 1796123030525 ¦ {"text":"<hc from=\"t1nv\">/exit</hc>","wait":false,"origin":{"kind":"composer"}}
session.append ¦ 1796123032907 ¦ {"phase":"pre","door":"prompt","msgType":"user","uuid":"dab1154b-54e0-4014-9ba2-ec1d770884f8","content":"[{\"type\":\"text\",\"text\":\"<hc from=\\\"t1nv\\\">/exit</hc>\"}]","keys":["message","door
turn.start ¦ 1796123033893 ¦ {"text":"<hc from=\"t1nv\">/exit</hc>","turnId":"abff3c97-24dc-4d55-b317-bead5f1c5e75"}
turn.complete ¦ 1796123038424 ¦ {"answer":"这条 `/exit` 是通过 hc 转发来的，到我这里只是一段普通文字，不会执行，所以这个会话还开着。要结束会话，请直接在本 tab 的输入框里输入 `/exit`。","durationMs":8655,"isAborted":false,"turnId":"abff3c97-24dc-4d55-b317-bead5f1c5e75","reason":"answer",
```
