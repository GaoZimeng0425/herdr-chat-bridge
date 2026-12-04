# 06: omp 历史

**What to build:** 点开 omp 会话能看到完整历史：bridge 打开会话时整读一次 omp 的会话文件，经 omp 词典翻成中立行，用户气泡、正文、思考、
工具卡（bash 执行、文件改动）、提示行照 Claude 的样子画；加载更早可用。

来源：`.scratch/agent-adapters/spec.md`（omp 适配器的历史、中立行与词典）。

**Blocked by:** 05（omp 探头：装与报到）。

**Touches:** omp 会话文件读取；omp 词典的历史侧（omp 的记录类型 → 中立行）；omp 适配器的历史；Fixtures 里 omp 的录制。

**Status:** ready-for-agent

- [ ] Fixtures 里有至少 3 条真实 omp 会话的脱敏录制（含 bash 执行、文件改动、压缩、分支）；缺失时测试大声死
- [ ] 词典一致性测试加 omp 一份：与 Claude 那份是「同一段对话」，整串相同
- [ ] omp 会话记录里认不出的类型跳过不报错（AGENTS.md 硬规则）
- [ ] 整读一次、驻留内存；翻页与加载更早从内存投影里取，不读文件、没有定时器
- [ ] 回环：打开 omp 会话，首条整串与加载更早正确；适配器状态 = 正常
- [ ] 性能：打开大一点的 omp 会话首屏与 Claude 同量级
- [ ] 真机：点开一条真实 omp 会话，历史与 omp 终端里看到的一致（用户气泡、工具卡、结果）
