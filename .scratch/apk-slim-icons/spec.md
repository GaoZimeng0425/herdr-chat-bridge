# Spec: 砍掉 Material 图标库，给 Android 安装包瘦身

Status: done（2026-12-20；代码 ff 到 main `edac963` = `de62631` + 评审修改 `edac963`。两轴评审均 APPROVE-WITH-NITS：规范轴 4 条 P3——「逐字照搬」措辞已改成「转写、逐节点相同」，分支名改成与 worktree 目录同名，`.scratch` 材料已入库，DESIGN.md 跟代码同一个提交是有意的；规格轴 1 条 P2——HANDOFF 已在合并后补上。main 上干净构建的包 49,075,337 字节）

**起因**：用户 2026-12-20 问 debug 安装包「86m？为什么这么大？」。实测 83,039,251 字节（`stat`），其中方法代码 50.3 MB，`material-icons-extended` 一家占 24.4 MB（10660 个图标类），而应用只引用 31 枚图标。给了两刀（去图标库 / release 开代码裁剪），用户回「砍」——按建议先做这一刀；release 裁剪没拍板，不在本 spec。

**范围**
1. 新增 `android/app/src/main/kotlin/dev/local/herdrchat/ui/IconVectors.kt`：应用用到的 31 枚图标，从 AndroidX 图标库 1.7.8 的源码包（`material-icons-extended` 与 `material-icons-core` 各一部分）照搬路径数据，每条路径一段 SVG 路径字符串。
2. `ui/HerdrIcons.kt` 全部改指向 `IconVectors`；名字、类型（`ImageVector`）、语义不变。
3. `ui/SpacesScreen.kt`、`ui/ScanPairScreen.kt` 里两处直接写的 `Icons.AutoMirrored.Filled.ArrowBack` 改走 `HerdrIcons.Back`（本来就该收口）。
4. 删依赖：`app/build.gradle.kts` 的 `implementation(libs.androidx.compose.material.icons)` 与 `gradle/libs.versions.toml` 的 `androidx-compose-material-icons`。**不引任何图标库**（包括精简的 material-icons-core：实测 material3 1.4.0 既不编译期依赖它、也不运行期依赖它，之前能用纯属全量库捎带）。
5. `DESIGN.md`「组件组织 3 图标集中」改成现行规矩；HANDOFF 记一笔。

**不变的东西**：每枚图标的像素与语义——路径数据、填充、填充类型、描边参数、画布、左右翻转标记（3 枚 autoMirror）逐节点相同；`HerdrIcons` 的公开名字不变；截图基线一张不重录。

**Out of scope**：release 的 `isMinifyEnabled` / `isShrinkResources`；换图标样式；iOS / bridge；图标以外的大头（Compose 10.3 MB、AndroidX 5.3 MB、gRPC 5.1 MB）。

**验收标准与证据**
- 逐节点相同：临时测试 `IconVectorsParityTest`（31 对，逐属性比；依赖删掉前跑）2 条全绿。它抓到过一处真实差异（库里 `materialPath` 的描边默认值是线宽 1 / Bevel / 斜接比 1，不是 `addPath` 的默认值），照搬后才转绿；变异验证：去掉 3 处 `autoMirror = true` → 红，报的正是那 3 枚，还原后与备份逐字节相同。测试不进仓，副本在本目录。
- 全量 `spotlessCheck testDebugUnitTest`：632 条全绿（`app/build/test-results/testDebugUnitTest/*.xml` 合计），Roborazzi 截图比对全过、`git status` 里 0 张基线变动。
- 包大小：83,039,251 → 49,075,337 字节（两个 `app-debug.apk` 各 `stat -f %z`，前 = main `4769ed3` 的包，后 = 本分支的包）；dex 合计 80.2 MB → 47.4 MB、类 38451 → 27115（`dexsize.py` 按 DEX 表累加）。
- `rg 'androidx.compose.material.icons' android/app/src` 零命中。

**回滚钩子**：git 历史（恢复依赖两行与 `HerdrIcons.kt`）。

**以后怎么加图标**：照 `gen.py` 的办法——从 Google Maven 下同一版本的 `-sources.jar`，挑那一枚的 `Style.Name` 喂给脚本，输出并进 `IconVectors.kt`；要逐节点核对，把本目录的 `IconVectorsParityTest.kt.txt` 放回测试目录、临时加回 `material-icons-extended` 跑一次再删。别为了几枚图标引图标库。
