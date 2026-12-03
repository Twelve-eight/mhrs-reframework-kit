# 16 — REFramework 跨局托管生命周期、Stage v4/v5 渲染拓扑与翼膜蒙皮避坑

本篇提炼自大规模实机事故复盘后的 Tier 0 + Tier 1 全面重构与多轮零上下文独立审查，记录所有跨项目高复用底层契约与可复跑门禁。

---

## 1. REFramework 跨局托管对象生命周期与 `Sdk.cpp` 引用语义

### 1.1 为何 `:add_ref()` 跨局缓存导致第二局 `+0x4167e53` 必崩

- 二进制核验实证：`snow.gui.GuiHud_QuestTarget.setupNormalQuest` 在调用 `MessageManager.getEnemyNameMessage` 后执行对称的 `+0x278e3ab call addRef(+1)` → `via.gui.Text.set_Message` → `+0x278e3db call release(-1)`（净变化 `0`）。
- 依 REFramework `Sdk.cpp` 引用计数契约：`:add_ref()` 仅附加受常规作用域释放影响的弱持久引用；一旦在任务返回据点销毁 HUD 场景期间原托管 `System.String*` 被释放清零对象头（`[obj+0] == 0`），第二局钩子若继续从 Lua 表返回该缓存指针，便会在 `release()` 内部解引用 `mov rcx, [rax]`（`RAX = 0`）触发 `0xc0000005` 秒崩。
- 同理，在非主线程工作线程钩子（如名称/任务文本查询热钩子）内惰性调用 `sdk.create_managed_string()` 存在跨线程分配与生命周期竞态。

### 1.2 跨局托管字符串与 `via.Prefab` 单实例复用铁律

1. **托管字符串缓存（[gu_newem_inject.lua](../../lua/gu_newem_inject.lua)、[gu_deviant_ex_arena_quests.lua](../../lua/gu_deviant_ex_arena_quests.lua)、[gu_deviant_quests.lua](../../lua/gu_deviant_quests.lua)、[gu_stage_patch.lua](../../lua/gu_stage_patch.lua)）**：
   - 在主线程初始化阶段（`re.on_frame` 预热或切局健康检查）统一调用 `sdk.create_managed_string(...)` 并立即成对调用 **`:add_ref_permanent()`**；
   - 热钩子内零分配，仅只读查表并在主线程周期性健康检查中核验对象头活性（`s:read_qword(0) ~= 0` 与类型防 ABA 核验）。
2. **`via.Prefab` 跨局复用（[gu_arena_camp_spiribird.lua](../../lua/gu_arena_camp_spiribird.lua)）**：
   - 依 REFramework `Sdk.cpp` 语义，已调用 `:add_ref_permanent()` 的对象调用普通 `:release()` **不会降为 `0`**；若每局退局仅 `:release()` 并置 `nil`、下局再新建，则每局永久泄漏 1 个 `via.Prefab`。
   - 正确做法：全会话只创建 1 个永久 `via.Prefab`（先赋值缓存再调 `set_Path` 防止抛错丢句柄，且用路径一致性守卫防止同局重试重复 `set_Path`），退局时仅调用 `set_Standby(false)` 休眠复用；**仅在 `re.on_script_reset` 内执行对称释放**：先 `obj:release()`，再检查 `if rc and rc > 0 then obj:force_release() end`。
3. **跨局陈旧对象指针清零（[gu_em061_04_snowbaron.lua](../../lua/gu_em061_04_snowbaron.lua) 等）**：
   - 凡按地址缓存 `EnemyCharacterBase` 或场景对象句柄的脚本，必须维护 `poll_quest_lifecycle()` / `reset_session_state()`，在 `isActiveQuest() == false`、任务号切换、`EnemyManager == nil`、`getBossEnemyCount() <= 0` 与 `on_script_reset` 全部清空缓存；绝不在后一局无目标怪时回退解引用上局已销毁指针。
4. **`via.GameObject` 非 `via.Component` 查找铁律**：
   - `via.GameObject` 不是 `via.Component` 子类，`scene:findComponents(sdk.typeof("via.GameObject"))` 永远返回空表；遍历场景节点必须查询 `sdk.typeof("via.Transform")` 后逐项调用 `:get_GameObject()`。

### 1.3 可复跑离线门禁（`lua53-ast` 全调用图审计）

本仓库提供零第三方依赖的 Lua 5.3 AST 钩子审计器（[tools/audit-lua-hooks.mjs](../../tools/audit-lua-hooks.mjs) + [tools/lua53-ast.mjs](../../tools/lua53-ast.mjs)）：

```bash
node tools/audit-lua-hooks.mjs --selftest
# 期望：SELFTEST PASS: 76/76 checks, engine=lua53-ast

node tools/audit-lua-hooks.mjs lua/
# 期望：AUDIT PASS: 0 issues across 17 Lua file(s) (engine=lua53-ast)
```

---

## 2. Stage v4 渲染光照、源 `MRL v34` Alpha 分类与几何清理

### 2.1 光照阴影与天空盒（消除全屏 Shadow Acne 斑马纹）

1. **`m41` 供体定向光缺陷**：原版 `m41_normal_common.scn.20` 的 `DirectionalLight#13` 参数为 `v19=3000.0`（3 km 视锥）、`v24=1`（单级联）、`v25=0.0`（零法线偏移），`#10` 的 `v25=0.00001`，依赖预烘焙静态阴影 `.sst`；一旦清空 `v43(sst)=""` 便炸出全屏动态阴影自遮挡（斑马条纹）与怪物背光黑死。
2. **Stage v4 统一标准（`patchM41LightingAndSky`）**：禁用多余定向光，统一配置单主定向光（`v24=3`, `v25=0.01`, `v26=0.1`），并在日间（`_Default`）与夜间（`_Night`）公共场景中 100% 隐藏原版天空盒与云层（含 `com_sky_*`）。
3. **`m21` 供体营地灯光重定位（`m63` 极圈）**：零售 `m21_normal_common.scn.20` 的 9 盏暖橙点光源（`v3=[1.0, 0.467, 0.2]`）坐标位于 `60–78 m` 外的旧火山营地；构建冰洞营地时必须关闭 4 盏火炬灯并将 5 盏活跃 `PointLight` 迁入真实冰洞营地 `<= 25 m` 内，色彩（`via.render.PointLight.v3` 浮点 RGB 三元组）调为冷冰蓝 `[0.76, 0.90, 1.0]`。

### 2.2 `MRL v34` 材质 Alpha 语义二分（严禁盲用 `alphaPct > 0.4`）

- 源 `_BM` 贴图的 Alpha 通道在不少实体建筑/营地贴图中承载的是高光或旧管线权重，**并非透明裁切**；盲目按 `alphaPct > 0.4` 套用 `Dissolve_Transparent.mmtr` 会把营地棚顶与石地抠成镂空透白。
- **正确判据**：结合 `MRL v34` 标志位（`u28 & 0x108000`）与贴图 Alpha 直方图区分——仅对真实二值镂空道具（如 `m65_canp01` `a0=42.0%, mid=3.3%`、`m67_balloon01/02`、`m69_canp03`）使用 `Grass_Constant.mmtr`；其余实体营地/岩壁/地表材质一律保持不透明 `Default.mmtr`。
- **必清伪几何**：剔除会被渲染成不透明浅蓝硬板吞脚的地面雾/羽层（`m68` `hane01`、`m64` `Flow_A` 与 `rMin < 75 && yMin <= 3.5` 的 `kiri|moya|dust` 雾片）、零位移塞入原点的局部摆件（`a01`/`a20`）、互斥双天空盒（`sky00`/`sky01`）与无顶点色 `XfBAN` 共面贴花；废除按 `r <= 180` 硬切跨边界三角面。

---

## 3. 三类换区拓扑、无截断阻墙 BFS 与 `bothWall` 碰撞契约

严禁把所有场地一刀切硬套跳崖模板；必须按原貌与实际几何分三类实现：

| 拓扑类型 | 适用场地 | `WarpPoint` 与大翔虫契约 | 硬门禁阈值 |
|---|---|---|---|
| **走廊触边换区（6 图）** | `m62, m65, m66, m68, m69, m70` | 禁用 `QuestAreaMove`；`WarpPoint` 置于走廊出口，满足引擎开区间 `cy < py < cy + h` 且 BFS 可达 | 距 `StartPoint` / `Camp` / `SupplyBox` / `Ec009` 边缘净距 `dist2D - r >= 3.0 m`（防开箱误触） |
| **悬崖跃下换区（2 图）** | `m60, m67`（注：`m64` 已于 §7 升级为 `m21` 单区无缝跳下） | 保留崖边跳下或大翔虫入场；对全部可步行营地缓坡做 **0.5 m 无截断阻墙 BFS** 求最低可步行面 `minCampY` | `topY = cy + h <= minCampY - 1.5 m`（防沿崖边走动误触发） |
| **单区冰洞营地（1 图）** | `m63` | 营地与主场地无缝相连，无 `WarpPoint` | 5 盏冷蓝 `PointLight` 位于冰洞营地 `<= 25 m` 内 |

- **全 10 图通用碰撞与布点硬约束**：
  1. 悬崖/场地外墙一律设 `bothWall` 人怪双挡，**`mat[7]`（`playerOnlyWall`）严格为 `0`**，杜绝怪物迈出可见悬崖踩隐形高台死锁；
  2. 导航网格由 `bothWall` 墙体裁剪，强制 **`navOut === 0`**、**`campLeak === 0`**；
  3. 全部 `20/20` Boss 刷点（`VENUE_SPAWNS` 与 `m41_boss_init_set.user.2`）严格落在导航网内部（`navDist == 0.00 m`）且距 `DROP` 落点 `>= 8.0 m`；伤害区距全部刷点与落点 `>= 2.0 m`；
  4. 非 `m64` 图隐藏原生 Rise 帐篷防重影；帐篷可进入标记（`_IsAccessible`）与运行时配置一致。
- **离线视觉核验必做**：每次重建场地后，生成 2D 俯视诊断图（叠绘红墙 `bothWall`、蓝网 `ainvm`、绿点 `START`/`DROP`、黄圈 `WARP`、橙点 `B*`、青框小地图），逐图目视检查叠字/压墙/贴脸，再复跑全量硬化审计。

---

## 4. 飞龙翼膜蒙皮负向实证：为何朴素 `--skin=host` 不可行

在评估黑炎王 `em002_04` `4:2` 待机翼膜姿态时，基于真实 LBS 顶点蒙皮与主成分分析（PCA）对比了三组模型：

- 原版 `em002_00`：`40/56` 活跃翼指/翼膜骨骼，左翼 `L_PCA s1 = 0.82`，`>5x` 极端拉伸三角面 **`0`**；
- 初版 `em002_04`：`8/56` 活跃翼骨骼，`s1 = 1.62`，`>5x` 拉伸面 `36`（攻击 `1:1`：`4`）；
- 朴素 `gu2mesh.mjs --skin=host --skin-smooth=2`：仅提升至 `12/56` 活跃翼骨骼（`s1 = 1.44`），却令 **`>5x` 拉伸撕裂面翻倍恶化至 `88`（攻击 `1:1` 由 `4` 恶化至 `40`，最大 `8.16x`）**。

**结论与规矩**：对飞龙类细长翼指骨架，严禁直接套用无姿态预对齐的 `--skin=host` 最近邻权重迁移；任何网格蒙皮改动必须先过 LBS 极端拉伸三角计数与主翼骨激活率对比，恶化即安全否决。

---

## 5. Stage v5 禁足地原貌保真、独立 `068` 无冲突小地图与纯单怪发布卫生

1. **`m41` 27-GUID 确定性脱钩与渲染字段真相**：
   - 反汇编实锤 `DirectionalLight.v38 = Partition`（CSM 分割比）、`Mesh.v35 = DrawShadowCast`、`SpotLight.v21 = ShadowEnable`；`patchM41LightingAndSky` 确定性重签 27 个关键 `GameObjectInfo` GUID 切断 `m41` `.tmlbld.43011` 每帧复活 `DirLight_Stage`/`com_sky_Night`，并统一设 `SpotLight.v21=0`、`Mesh.v35=0`、禁用 `a00_effect` 悬浮火光及昼间任务 `_BaseTime=11`。
2. **双面薄片保留绕序、禁足地 `PGRS` 真 3D 草丛、`k01m01` 巨岩与 `SDL` ZXY 旗帜**：
   - 共享几何管线改用 `orientedTriKey` 保留正反双面、`filterInteriorLowStepWalls` 滤除场内低矮台阶；禁足地 `m68` 实装 957 株 `PGRS` 真 3D 弯曲草丛、中央苔藓巨岩 `k01m01`（1,487 面 + 360° MCOL + 导航挖洞 + `boss_1,1` 迁至 `[-52.0, -0.011, -132.0]`）、9 营地 + 4 高塔 `SDL`（`mOrder=4 ZXY`）旗帜、`kinkei00` `m[13]/m[23]` 崖裙与营地底部封堵。
3. **无冲突 `068` 独立小地图（`MapNo = 14` 热切，零触碰 `Map 008`）**：
   - `build-minimap-068.mjs` 纠正 Tegra X1 `gobHeight=8` 反交错生成 `1024×1024 DXGI 99 BC7_SRGB` 的 `map_068_iam.tex.28` 与 6 份 `068` GUI/Prefab（对标 `m68` MCOL 实测 `a00 IoU=0.8280`, `a01 IoU=0.9838`），由 [gu_stage_patch.lua](../../lua/gu_stage_patch.lua) 按任务号前置热切并在退局/重置时幂等复原 `041` + `set_Standby(false)`。
4. **纯单怪发布包硬卫生门槛**：
   - 严禁打包冗余的 `stage_name.msg.539100710`（覆盖 Map 008 冲突）与 `m41_boss_init_set.user.2`；
   - 压缩包内路径坚持纯 ASCII 或显式置 ZIP GPBF Bit 11（`0x0800`），避免 Windows `tar.exe` 裸 GBK 编码导致跨区域清单失配；
   - staging 副本按单怪结构化裁剪运行时脚本（零他怪逻辑/笔记/UI 漏出，仓库源脚本零破坏），并通过全量变异阴性对照校验。

---

## 6. 飞龙类 L5-v5 工业化对标契约（35k 网格 × Apex 壳体 × 蒙特卡洛 AI）

针对飞龙类大翼展怪物，建立可直接复用的 v5 范式：

1. **外观与蒙皮**：直接复用骨架 100% 同构的 35,323 顶 `em002_07.mesh` + `em_FIEMI_Wingdamage.mmtr`（`Metallic=1, Film_Blend=0.35`）与真 4K `DXGI 99 BC7_UNORM_SRGB` 重绘 `ALBD`（`0 BC1`，头/颈/翼/体/尾 `darkGDom == 0.00%`，`grad1 = 14.77`）；全量插值 `Wing_04/16` 与 `Film_00..16`（`frozenAux == 0`）、归零 `.chain.48` 112B 步长重力（`gy=[0,0,0,0]`）；LBS 门禁区分纯 `wing` 翼膜（`<= 3.5x`）与 `Tail_01↔Film_16` 接缝（`<= 4.5x`）且全局 `>5.0x == 0`。
2. **原生 Apex 壳体路由与零原版污染**：二进制核验 `0x2e9ac05..0x2e9ac60`（`ShellManagerBase.createShell`）实证 `ShellID 7000..7999` 按 `ShellID / 1000 == 7` 直读 `_NushiShellPacking[ShellID - 7000]` 与 `species` 无关；在 `entities.json` 为 `em002_04` 配置 `shell_types_extra=[5]`（`Em002_07ShellManager`）并构建 27 元素超集 `epvs_04` + `epvs-mot_07` `epvc_04`，即可零改动零售 `/07/` 并杜绝跨怪 `shellmanager.scn.20` 污染。
3. **Rise 空中高度契约与真实二进制蒙特卡洛 AI 门禁**：
   - `Stance(1)` 空中招 `startRootY ∈ [+3.5..+5.0m]`，`5:30013 (4:41) -> 5:30016 (4:46)` 在 `motfsm2` 构成两段原子滑翔收尾，Banks `00..04` 100% 保持干净并清退死库 Bank `100`；
   - 联合门禁校验 `G1..G5`（LBS/冻结骨、`.chain.48`、3D 静态猎人 `2..15m` 命中 + `VFXRangeTrack`/Apex 壳体、10,000 步真实 `.user.2` 状态机蒙特卡洛、`tailLBS`/`FootSkate`/双层肉质/`datatune`）。

---

## 7. 反斑马条纹、高清 PBR、Track-B 导航对齐与玩家异常 ABI 真相

1. **全 10 图反斑马条纹与高清 PBR 闭环**：
   - **法线防条纹根因与几何门禁**：地板斑马纹的根因包括远景/近景共顶点反法线双面地板（`revTwinFloor`）、过宽的 `v52` 阴影 OBB 与 `DirectionalLight` 级联参数；现统一对近/远景全部网格启用 `dedupHorizFloor: true`（阈值放宽至 `|ny| > 0.45`），紧缩 `v52` OBB 至 `100%` 包络 `.ainvm.14 + stagepoint.user.2`（`0` 漏点），实测 `155,468` LOD0 三角面 `revTwinFloor(|ny|>0.45) == 0`。
   - **`.mdf2.23 -> .tex.28` 闭包门禁**：`isSky`（`enkei|kumo`）所有分支（含 `Grass_Constant`）统一绑定 `NULL_NRMR` 且不落盘孤儿 `_nrmr.tex.28`；舞台审计校验本地 `.mdf2.23 -> .tex.28` 缺失与孤儿双闭环。
   - **`m64` 塔之秘境 `m21` 单区无缝跳下 + `064` 小地图**：升级为 `Map 10` 单区无缝跳下（`0` `WarpPoint`/`QuestAreaMove`、零营地空气墙与场内障碍），配套 `064` 独立小地图 `{map:10, code:"64", wide:85, height:101, scale:170}`。
2. **双轨地图导航真相与零原版污染 Track-B 对齐（[gu_stage_patch.lua](../../lua/gu_stage_patch.lua)）**：
   - 经二进制与 TDB v71 实证：轨道 A（`QuestMapManager._mapList[MapNo]` → `StageFolder`）承载地形/MCOL/NAV；轨道 B（`EnemyManager._mapUserDataPrefab[MapNo]` → `EnemyManagerMapUserData`）按 `MapNo` 固定加载原版 `m10`/`m41` 导航点（`blockCenter`、`insideMove`、`gateway`、`blockMove`），导致 9/10 自定义场地导航点偏出墙外或严重偏心。
   - 离线从各场地真实 `.ainvm.14` 算得 `10/10` 严格在网内导航点写入 `gu_stage_patch/config.json`（`folder_enemy_nav`），由 [gu_stage_patch.lua](../../lua/gu_stage_patch.lua) 在 `EnemyManager.instantiateMapUserData` Post-Hook 按任务号热改、在 `unloadAllMapUserData` Pre-Hook（及异常退场 fail-closed 活体组件校验 + `on_script_reset`）精确复原原版快照，实现零原版污染。
3. **原生肉质双钩与玩家火异常/技能耐性 x64 ABI 真相（[gu_deviant_gimmicks.lua](../../lua/gu_deviant_gimmicks.lua)）**：
   - 肉质层切换改走 `EnemyCharacterBase::getMeatAdjustValue`（`0x1374100`）→ `EnemyMeatData::getMeatValue`（`0x1156d50`，内置 `_MeatGroupInfo.Count` 越界检查）安全双钩，严格匹配各部位破坏索引（紫毒姬 `datatune[4]=_PartsGroup 6` 一阶段断尾降级、黑炎王 `datatune[0]=Back` 软化 `38/38/45` WEX）。
   - 二进制核验实证：零售 `setFireL`（`0x206d19b`）写入 `_FireLDurationTimer`（`+0x8d4`）的单位为 **60fps 帧数**（`900.0f` = 15s，故 20s 须写 `1200.0f` 并清零 `_FireDamageTimer` `+0x8ec`）；`PlayerQuestBase::isDebuffPrevention`（`0x2132a30`）**仅查定时 Buff**（`PlayerData+0xdc`），且 `getDamageElementDebuffTime`（`0x1e69c60`）对属性异常耐性（`SkillId = 72`）仅缩放 Lv1/Lv2、对 **Lv3 直接透传原值**——因此脚本施加属性异常时必须显式检查 `get_player_skill_lv(pl, 72) >= 3`、`fire_res >= 20`、`isDebuffPrevention()`、格挡与 `checkMuteki()`（`0x20732d0`）/`isDie()`（`0x656a10`）。
   - [gu_arena_camp_spiribird.lua](../../lua/gu_arena_camp_spiribird.lua) 对 `via.GameObject` 销毁前须持 `add_ref()`/`release()` 平衡、退局（`status ~= 2`）禁调 `destroy`、且仅在 `get_Valid() == true`（严格 fail-closed）时允许局中 `on_script_reset` 销毁。
