# 失败模式活跃速查表（5 大域高危坑点 → 硬判据/门禁）

> **说明**：本速查表保留 46 条活跃高频/高危条目（沿用原 `#NN` 编号以便跨手册引用），按 5 大工程领域归组为“坑点 → 硬判据/门禁”速查卡；早期一次性环境与旧工具链条目已剔除。

---

## 一、二进制容器与引擎字段契约

- **#29 自定义 `motlist` `tailClipPtr = 0x0` 致无判定/无特效/无霸体结束**
  - 坑点：在旧 `motlist` 上仅做 `splicePayloads` 继承旧尾部表 `0x0` 空剪辑指针，动作播放但全轨道失活。
  - 硬判据/门禁：始终基于干净原版 `motlist` 重建并补非零剪辑块；构建后校验全部自定义槽位 `100%` 非零 `tailClipPtr`。
- **#35 单材质塌缩致特征材质槽 0 顶点（0 像素死代码）**
  - 坑点：`gu2mesh.mjs` 将全部子网格折入单一主体材质（如 `body_00`），使 Lua/MDF2 驱动的特征材质（如 `eye_00`）顶点数为 `0`。
  - 硬判据/门禁：网格构建保留并独立拆分特征材质子网；通用门禁要求受驱动特征材质顶点数 `> 0`。
- **#39 `*_boss_init_set_data.user.2` `_EnemyType` 与 `entities.json.index` 错位致瞬崩（`0xC0000005`）**
  - 坑点：`QuestManager.lotBossSetInfoIndex`（`0x2b017d6`）按 `entities.json.index` 检索 `_EnemyBossInitLotData`，错位命中空槽解引用 `NULL+0x18`。
  - 硬判据/门禁：通过 `U11_BOSS_INIT_INDEX` 校验，强制全实体 `_EnemyType === entities.json.index` 且 `fails = 0`。
- **#40 `.scn.20` `t2`/`t3` 字符串偏移写原始 `0` 致 `QuestMapManager` 永久卡死 `ActivateState=3`**
  - 坑点：清空 SST 或声音节点时保留 `t2`/`t3` 数组槽位却写偏移 `0`，引擎资源装载器无限等待空句柄。
  - 硬判据/门禁：压实重排 `t2`/`t3` 并保 16B 对齐（奇项尾补 `0u64`）；门禁（`C2_ZERO_OFFSET_T2_T3`）强制 `realZeroEntries === 0`。
- **#46 CLIP 三大静默破坏：空 Root 自循环栈溢出、`tbl+8` 踩 `cell-pad`、重建归零 trailing cell**
  - 坑点：空 Root 首插未置 `childIndex=1` 触发 `0xc00000fd` 栈溢出；旧 `clip-edit.mjs` 误读 `tbl+8`（应 `tbl+16`）踩坏 `cell-pad`；重建只改 key 未同步 trailing cell。
  - 硬判据/门禁：使用已修复的 `clip-track-add.mjs`/`clip-edit.mjs`（见姐妹仓 `rise-to-gu`），严禁为凑阈值盲改已验证流畅的 `motlist`；运行 `motsim.mjs` 与 `U13_CLIP_STRICT_ZERO_PAD` 强制 `0` 环路、`0` 非零 `cell-pad`。
- **#47 `MDF2 UseDamage=1 + NullMSK1` 纯色漆弹 & 扩张公会名片越界 `>116` 崩溃**
  - 坑点：`UseDamage=1` 配全白 `NullMSK1.tex` 将怪物染成纯色塑料；[gu_newem_inject.lua](../../lua/gu_newem_inject.lua) 扩张 `sort/boss` 列表超原生 `116` 上限致翻页 `0xc0000005`（`+0x4167e56`）。
  - 硬判据/门禁：校验 `U14_MDF2_NO_SOLID_DAMAGE_MASK` 确保 `UseDamage=0`、`grow_gui_display_lists=false`、`design_cap=116` 并停用裸写内存的 notes 脚本。
- **#54 AI `.user.2` 资源引用存在有向环致 `via::Resource::checkReady` 栈溢出（`0xc00000fd`）**
  - 坑点：`via::Resource::checkReady` 与 `UserDataResource::isChildrenReady` 互调且无环检测，`act <-> combo` 互指环在加载期立即爆栈（`+0x7511340`）。
  - 硬判据/门禁：AI 表强制严格拓扑降序 DAG；发布门禁（`U_DAG_RESOURCE_ACYCLIC`）强制 3 色 DFS `cycles = 0`。
- **#55 裁剪场景漏重映射 `RequestSetCollider.v4`（`Data` 型隐藏物理索引）致加载 `0xc0000005` 崩**
  - 坑点：RSZ 类型表将 `via.physics.RequestSetCollider.v4` 标为不透明 4B `Data`，裁剪后 `writeScn` 未重映射致自指或越界索引崩于 `RequestSetCollider`。
  - 硬判据/门禁：裁剪脚本必须显式重映射物理索引；门禁核验 `RequestSetCollider.v4`/`Colliders.v5`/`Collider.{v2,v3,v4}` `0` 错类与越界。
- **#56 AI 例程表写入 RSZ `crc=0x0` 及缺失外部 `UserData` 致静默卡死（`valid=false, req=1`）**
  - 坑点：误把外层 USR 头 `crc=0` 写入内层 RSZ `instanceTable`（应为真实类型 CRC 如 `0xa94e0905`）并引用不存在 `.user`，引擎静默拒载锁死 `isEndLoadQuest() == false`。
  - 硬判据/门禁：门禁强制 `0` 零 CRC、`0` 规范 CRC 失配、`0` 悬空 `UserData`。
- **#64 复用 `shellmanager.scn.20` 混入他怪 `/04/` 污染、单怪包混全局文件与裸 GBK ZIP**
  - 坑点：跨怪 `shellmanager.scn.20` 残留 40 条他怪路径污染原版雄火龙；单怪包误带 `stage_name.msg`/`m41_boss_init_set`；Windows `tar.exe -a` 写裸 GBK 中文条目且未置 GPBF Bit 11。
  - 硬判据/门禁：构建与验收门禁强制零售白名单差分、ASCII/UTF-8 Bit 11 ZIP 及单怪零全局冲突。
- **#66 `BC1` 5-6-5 量化放绿叠加 1K 升采样致暗黑甲壳发绿发糊**
  - 坑点：`BC1` 6-bit 绿通道在暗灰黑区域批量产生 `darkGDom` 暗绿杂斑，1K 升采样 `ALBD` 锐度严重塌陷。
  - 硬判据/门禁：强制 `0 BC1`（`ALBD`/`EMI` 用 `DXGI 99 BC7_UNORM_SRGB`，`NRRT` 用 `DXGI 98 BC7_UNORM`），核查分区 `darkGDomPct == 0`、`grad1` 锐度并 3D 离线目视。

---

## 二、动作 / 运动学 / LBS / 动作源对账

- **#27 `poseMode: "mesh-fit"` 致尾巴垂直插地 `-3.8..-6.8m`、双翼反折且旧门禁假绿**
  - 坑点：共线尾骨上用质心构 `Reff` 算出 `58..106 deg` 伪仰角，且 `dirErr`/`angErr` 乘回 `Reff` 自消。
  - 硬判据/门禁：停用 `mesh-fit`，切换 `poseMode: "unbend-rig"` + `unmappedChildPolicy: "bind"`（见 [11-dreadqueen-motion-port-pitfalls.md](11-dreadqueen-motion-port-pitfalls.md)）；核验地面 `minMeshY >= -1.10m`、`Tail_06 >= -0.35m`。
- **#28 `bonemap.scale` / 腿骨比 / 缺 `guCodeYaw` 致脚滑（`>5 cm/f`）与转身溜冰（`15..43 cm/f`）**
  - 坑点：非米制缩放、腿段长差异叠加源 LMT 零 `usage=3` 根转向轨（原版由代码注入转向）。
  - 硬判据/门禁：配置 `cogBase: "gu-absolute"`, `cogScale: 0.01`, `footPlant: "none"`, `legIkMatchGu: true` + 逐招 `pair.guCodeYaw`；离线验证确保 `codeYawControl465` 滑移 `< 1 cm/f`。
- **#30 空中动作误塞地面池起手钻地 & 纯 Root 轨单播呈 T-pose**
  - 坑点：空中动作以 `CogY ≈ 0` 编写，地面播放必然下潜穿地；纯 Root 轨（`4:98`/`1:96..99`）仅含 `bone=255` 曲线无身体骨。
  - 硬判据/门禁：空中招严格隔离至滞空态，纯 Root 轨仅作 `guRootMotion` 叠加禁单播；按 [11-dreadqueen-motion-port-pitfalls.md](11-dreadqueen-motion-port-pitfalls.md) 第 3–4 节在 3D 预览器核验。
- **#49 `guCodeYaw` 旋转窗错位、转身叶/降落槽张冠李戴与旋转后位移积分反向**
  - 坑点：`guCodeYaw` 窗偏移真实反旋窗、`0/180 deg` 叶配错、降落缓冲槽被起跳前摇覆写，及 `retarget-x.mjs` 旋转后局部增量误叠前滑。
  - 硬判据/门禁：全量计算贴地脚掌滑移量、对齐源动作真实反旋窗并对照原版 Rise FSM 职责校验槽位位移方向与末帧高度。
- **#50 仅查 `Cog/Foot` 骨骼原点漏查 `Tail_00..06` LBS 蒙皮厚度与 `.chain` 重力致穿模**
  - 坑点：忽略 Rise 多 1 节尾巴、粗尾锤下半径（`-0.59m`）与 `.chain.48` 尾链 `gravity=-2.0`/`modelColCount=0`，漏放地面态空翻与尾锤深插地板。
  - 硬判据/门禁：在 `retarget-x.mjs` 启用带尾锤安全余量的 Tail Floor Clamp、收紧 `.chain` 重力并抬高地面烘焙空翻 `cogYOffset`；在 reach gate（及姐妹仓 `kinematics-lbs-audit.mjs`）固化 `Tail_*` 真实 LBS 顶点最低 Y 扫描。
- **#51 攻击判定未做逐招真值对账致派生招直出、早开 28f 与 Phase00 误挂判定**
  - 坑点：未核对源状态机与 `attackdata`，将仅接龙车的 `2:30020` 拆作站立直出且扩成全身判定、`2:30016` 早开 28f、`Somersault` Phase00 误挂判定。
  - 硬判据/门禁：逐招核验① 触发前提（独立 vs 派生）、② 精确起止帧（含 Phase00 0 判定）、③ 生效部位（仅头 vs 全身），缺对账不放行。
- **#67 飞龙遗漏辅助翼骨（`Wing_04/16`/`Film_00..16`）与 `.chain.48` 112B 重力未归零致针刺与翼膜拖地**
  - 坑点：翼指映射偏位、Bank 05 残留冻结辅助翼骨轨道且 `.chain.48` 重力达 `gy = -15..-30`；另须区分纯翼膜子网与 `Tail_01<->L_Film_16` `body` 接缝边。
  - 硬判据/门禁：通过 `G1_WING_LBS_AND_AUX`、`G2_CHAIN48_GRAVITY`（及 `chain48.mjs`）强制纯翼膜 `wingMem <= 3.5x`、接缝 `wingSeam <= 4.5x`、全局 `>5.0x == 0`、`frozenAux == 0`、`wingspan >= 19.0m`、`gy == 0.0`。
- **#71 稀疏抽帧漏检 3–4f `Film_16` `S^3` 对跖点翻转撕裂与 `Tail_00` 覆写；补给箱错填 `Trap Tool`**
  - 坑点：`step = floor(maxF/16)` 跳过 `dot(wDTail, wDArm0)` 过零引发的 `58 deg` 瞬时翻转（接缝拉爆 `6.76x`）及内层 `Tail_00` 覆写；补给箱 `319412` 错填 `68157466 (Trap Tool)` 而非 `68157950 (EZ Pitfall Trap)`。
  - 硬判据/门禁：强制 `step = 1` 全帧逐帧扫描、在 `Cog` 局部空间连续 `S^3` 提升 + `minK = 3->2->1` 尾钳保护 `Tail_00`；发布校验严查 `supplydata_mr` 道具 ID 对齐零售 `itemname.msg`。
- **#72 紫毒姬派生终结技 `4:66` (`2:30026`, f6 瞬发) 与空降恢复 `4:11` (`2:30023`) 泄作独立起手**
  - 坑点：将冲刺急停派生终结技 `4:66`（id=11/10 冲刺咬头+躯干于 `f[6..36]` 激活）泄入 4 处地面起手池致 0.10s 无前摇冲撞咬（另注：第三方玩家 MotionID 插件读的是猎人，怪物动作须以 [gu_em_motion_hud.lua](../../lua/gu_em_motion_hud.lua) 日志为准）。
  - 硬判据/门禁：门禁（`A10_NO_PHASE0_INSTANT_HITBOX_OR_ENDER_LEAK`）禁绝终结槽独立起手并强制非转向 Phase-0 `minPhase0HitStart >= 12`。

---

## 三、AI / FSM / EPV / 壳体跨文件闭包

- **#23 大师级（M★6）`*_master*.user.2` 未接通自定义招式致 AI 0 命中**
  - 坑点：只接下位 `same_main` 或多状态怪 16 个模式中的 1 个兜底态，大师级例程表仍指原版 `mode001..018`。
  - 硬判据/门禁：生成变体私有 `*_master*.user.2` + `mode8XX`；校验全部主战斗模式 `MR AI reachable`。
- **#36 用 `actCursor++ % N` 轮询替 AI 池、丢角度预转向并全局锁死低追踪角**
  - 坑点：机械轮询抹平距离分带与怒态分化，归零 `EnemyTargetLRAngleCheck` + 锁死 `_turnAng` 致绕背高频挥空。
  - 硬判据/门禁：参照 [12-deviant-ai-tracking-and-posture.md](12-deviant-ai-tracking-and-posture.md)，必须具备 5 距离 × 3 状态差异权重池、窄锥预转向（`40..60 deg`）与分级追踪角。
- **#37 VFX / Wwise SE 单供体盖章或同 3 ID 换序循环（伪多样性）**
  - 坑点：用单 `VFXRangeTrack` 或同一 `SoundTriggerTracks` 复读满表，静态计数过关但实机声画雷同。
  - 硬判据/门禁：按招式语义从宿主真实动作库分组抽取多源触发器，硬要求 Bank 05 自定义槽唯一 VFX 供体 `>= 3`（推荐 `>= 4`）、唯一 Wwise SE 触发器 `>= 6`（推荐 `>= 8`）。
- **#45 边缘打包回填未改 `00 -> subXX` 的 `*_main.user.2` 散文件一刀切断变体 AI 树**
  - 坑点：从零售 pak 抽取 `emNNN_00_main.user.2` 改名覆盖却漏路径重写，`LooseFileLoader2` 高优先级覆盖 `patch_005.pak`，致原版 AI 强驱变体动库引发悬停/发呆。
  - 硬判据/门禁：回填优先读已重写包并 BFS 补齐传递闭包；门禁（`U15_NO_VANILLA_AI_FSM_LEAK`）强制 4 高危目录 `/00/` 泄漏 `= 0` 且 `*_main.user.2` 闭环直达变体 `mode*` 与 `*_mot.uvar.3`。
- **#48 切换变体 EPV 容器漏核跨文件壳体闭包致 `HighPowerFireBall` 全程隐身**
  - 坑点：霸主 `epvs_07` 缺少强力火球请求的 `250-1/6/7/8/11` 五个元素，单文件合法但实机火球透明仅剩判定球。
  - 硬判据/门禁：为变体建合并超集 `epvc`/`epvs`；运行 `shell-epv-closure-gate.mjs`（见姐妹仓 `rise-to-gu`）跨文件解析 `CreateEmShell*Track -> shellmanager.scn.20 -> *_effect.user.2 -> epvc/epvs`，强制缺失 `(containerID, elementID)` 为 `0`。
- **#65 Bank 05 `VFXRangeTrack` 指缺槽 `50-3` / 缺骨 `EM_Laser` 及 `ShellID/1000==7` 路由契约**
  - 坑点：动作引用 `epvs-mot_07` 不存在的 `50-3` 与缺骨 `EM_Laser` 致黑炎王零火焰；反汇编证实 `species==4` 路由 `ShellManagerType=5`，`ShellID 7000..7999` 无条件读 `_NushiShellPacking[ShellID-7000]`。
  - 硬判据/门禁：配超集 `epvs/epvc` 与 `shell_types_extra=[5]`；运行 `shell-epv-closure-gate.mjs` 与 `G3_REACH_SHELL_VFX` 禁绝 `50-3`/`EM_Laser`/`FireBurnerRunner01`/`_RSID=-1` 且 `miss=0`。
- **#68 AI `acttblgroup_data` 自锁位移、`act_042` 挟持 `Fly(29..31)` 与忽视 `Stance(1) Root.y=+4m`**
  - 坑点：禁用组放错致 `9,406` 次 State 0 自锁，克隆 `act_042` 夹带绕圈/强降，旧门禁将空中招 `startRootY` 压死 `<=0.15m` 致半空瞬坠。
  - 硬判据/门禁：运行 `G4_AI_STATIC_MONTE_CARLO` 10,000 步状态机蒙特卡洛强制攻击占比 `>= 75%`、起降 `<= 18%`、`selfBlocked == 0`、全招覆盖及 `Stance(1)` `startRootY in [+3.5..+5.0m]`。
- **#74 黑炎王割裂连招、误用 `cat=1` 纯音效 `van05:72` 吞 VFX、`retime` 毁 25 哨兵键与 `9:9` 反转/`9:99` Track 1 遗漏**
  - 坑点：砍断多段连招致尾帧歪斜频触发 `50:28/29` 急转自取消；克隆 `van05:72` 继承 `CLIP+0x24` `cats=[1,1]`（`0=Gameplay, 1=Sound, 2=VFX`）吞光 VFX 且 `retime` 破坏 `VFXRangeTrack` 25 个 `[0..-1]` 哨兵键；空中双倍叠高 `+4m`、反转 `9:9` 后撤、漏 `9:99` Track 1 及 `minK=1` 撕裂翼根。
  - 硬判据/门禁：改用 `van05:110` 三轨供体（`K=3, cats=[0,1,2]`）、只改 `EffectId` 保 25 哨兵键、原子多段 FSM `Phase01+` `0f` 硬切；由 `P2-G1..G5` 与 `shell-epv-closure-gate.mjs` 强制锁死。

---

## 四、场地渲染 / 光照 / 拓扑 / 碰撞

- **#32 封闭洞窟射线贴地对法线取 `Math.abs(ny)` 把天花板误判为地面**
  - 坑点：向下射线命中 `ny = -0.96..-1.0` 洞顶时 `Math.abs` 将营地陈设全部刷上洞顶 `+9.5..+12m`。
  - 硬判据/门禁：贴地函数强制过滤严格向上法线 `an.ny >= minNy`（禁 `Math.abs`）；核验营地玩法点向上法线 `>= +0.80` 且净空 `>= 2.4m`。
- **#33 隐藏 `.scn.20` 天空/云网格按固定步长（`j >= i - 4`）回溯漏藏宿主 `GameObject`**
  - 坑点：`via.GameObject` 与 `via.render.Mesh` 可隔 `5..16` 个实例，定长回溯漏藏 `com_sky_*`/`com_cloud_*`。
  - 硬判据/门禁：按 `via.GameObject.v0` 名称直接匹配并双覆盖 `common_{default,night}.scn.20`；门禁强制 `activeSkyCloudLeaks === 0`。
- **#34 跳崖 `WarpPoint` 触发圆柱只检 walkable cells、漏检陡坡三角面且边缘外缩**
  - 坑点：放过崖壁三角面穿插且半径过小致慢走跌崖漏触发传送自由落体 `570m`。
  - 硬判据/门禁：圆柱半径覆至崖口内侧（`edgeToCylRim <= -2.0m`）并对全 `.mcol.13020` 三角面做零穿插与开区间校验（`warpV4`）。
- **#41 清空 `Sound_MapXX_day.scn.20` 为 128B 未改写 `manager` 昼间 GUID 致 `0x11ece6f` 空指针崩**
  - 坑点：`WwiseEnvironmentSceneManager.EnvironmentSceneData.start` 查找昼间 GUID `e0985555c00b1d47a750bca3d9fdb06b` 后无判空解引用 `[rdi+0x18]`。
  - 硬判据/门禁：将该 GUID 重指向 `Sound_MapXX_night.scn.20` 有效 GUID `31dd9f7f0e305f42ad05d5841b134319`；门禁（`C3_SOUND_MANAGER_GUID`）强制缺失 GUID 为 `0`。
- **#58 沿用 `m41` 双 `DirectionalLight`（`v24=1, v25=0`）清空 `sst` 致全屏 Shadow Acne 斑马纹**
  - 坑点：原版 `m41` `DirLight_Stage` 靠静态 SST 遮掩 `3000m` 单级联零偏移阴影，清空 `v43=""` 后动态阴影瞬间炸出全屏条纹与背光黑死。
  - 硬判据/门禁：彻底停用 `DirLight_Stage` 并将主光 `DirLight_BC` 对齐零条纹标杆参数（`lightingV4`/`lightingShadowV5`）。
- **#59 Stage 零变换堆叠 `.mod`、`alphaPct` 误套 `Dissolve_Transparent` 与雾片赋不透明材质**
  - 坑点：源 `_BM` 贴图 Alpha 存高光被误抠镂空，雾/羽层变成吞脚蓝硬板，`XfBAN` 无顶点色共面狂闪，局部原点道具与互斥双天空硬叠。
  - 硬判据/门禁：按 MRL v34 `(shaderHash, u28)` 权威分类（见 [16-reframework-lifetime-and-stage-v4-rendering.md](16-reframework-lifetime-and-stage-v4-rendering.md)）；门禁（`materialsV4`）强制 `0 Dissolve_Transparent`、`0` 实体误切、`0` 割地雾片。
- **#60 无视原生换区拓扑/营地包围盒、手猜坐标与悬崖外墙错设 `playerOnlyWall`**
  - 坑点：平地通道图硬套跳崖、手猜坐标埋入岩石/睡垫，`mat[7]` 只挡猎人致 Boss 迈出悬崖悬空死锁 36s。
  - 硬判据/门禁：用 `SIS\0` 解码器对齐营地/换区、外墙强制 `bothWall`（`mat[7] == 0`）并做墙体裁剪单连通导航（`mat7Tris === 0`、`navOut === 0`）。
- **#62 `m41` `.tmlbld` 按 16B GUID 每帧复活 `DirLight_Stage`/覆盖夜空，及误判 `v38`/`Mesh.v35`/`SpotLight.v21`**
  - 坑点：`DirLight.v38` 是 4 级 CSM `Partition`（非环境色）、`Mesh.v35` 是 `DrawShadowCast`、`SpotLight.v21` 是 `ShadowEnable`；未重签 27 个 GO GUID 时 `.tmlbld` 每帧覆写光照。
  - 硬判据/门禁：在 `patchM41LightingAndSky` 确定性重签 27 GUID、置 `SpotLight.v21=0`/`Mesh.v35=0`、昼间任务 `_BaseTime == 11`（`lightingShadowV5`）。
- **#63 去重丢绕序吃掉双面帐篷、漏清 `a00_effect` 悬浮火光、场内低矮台阶磕绊与 `^glass` 误判冰面**
  - 坑点：无向面去重误删单面 `Default.mmtr` 帐篷背面；`a00_effect` 残火光；`<0.45m` 场内台阶磕绊；`^glass` 把禁足地草皮误判冰面。
  - 硬判据/门禁：共享管线强制 `orientedTriKey`、`filterInteriorLowStepWalls`、`disableAllSceneGameObjects`（保 `StageSceneLoader`）。
- **#73 `m41` 场地悬空 `v52` OBB（`Y=+605m`）、`v20=1`、`T2` 残留 `.sst`（`v44` 为 NO-OP）、朝上 `sunQuat` 及 `BC_Shaft`/`Probe_B`/`PostEffectZoneData`**
  - 坑点：`DirLight_BC.v52` 留在 `+605m` 孤立 `a01` 叠加 `v20=1`；`T2` 仍预载 `m41_*_SST.sst` 而 `v44` 反汇编证实为空桩 NO-OP（`0x55280`/`0x54290`）；`sunQuat` `q*(+Z).y > 0`、`BC_Shaft`/`LightShaft*` 与 `PostEffectZoneData` `#11/#12` 仍启、`Probe_B` 未同步致 `m68` 阴影条纹顽固不消。
  - 硬判据/门禁：落地干净 `T2` 压实、全覆正交 `v52` OBB、`v20=0`、`q*(+Z).y <= 0`、`BC_Shaft`/`LightShaft*` 全关、`Probe_A+B` 同步及 `patchPostEffectZoneDataUsr`，并用黄金标杆全 60 字段白名单差分强制 `0` 标杆外漂移。

---

## 五、REFramework 跨局生命周期与实机验收

- **#25 `sdk.hook()` 成功返 `nil`、post-hook `retval` 须转托管对象、双重载须 `get_methods()`**
  - 坑点：对 `sdk.hook` 返回值判空误报 `HookId 0`；直接操作裸指针 `retval` 或单 `get_method()` 漏钩 `makeQuestList_Normal` 重载致静默失效。
  - 硬判据/门禁：移除 `sdk.hook` 返回判空、post-hook 显式 `sdk.to_managed_object(retval)`、重载遍历 `get_methods()`；运行 [tools/audit-lua-hooks.mjs](../../tools/audit-lua-hooks.mjs) 强制 `AUDIT PASS: 0 issues`。
- **#42 错钩 0 调用者 `setupEnemyBossInitSetPosRot`、复调 `to_managed_object` 及 `ValueType` 副本写失效**
  - 坑点：普通任务真实写 Boss 坐标的是 `setupQuestEnemyPosition`（`0x2b49140`）；对 `REManagedObject` 复调 `to_managed_object` 返 `nil`；改 `ValueType` 副本静默丢失致 Boss 刷进虚空。
  - 硬判据/门禁：挂 `setupQuestEnemyPosition` 后置钩，按实锤偏移直接 `write_float(0x20..0x28)`/`(0x30..0x3c)` 写 `BossSetParam` 并保 `_BlockNo`（见 [gu_deviant_ex_arena_quests.lua](../../lua/gu_deviant_ex_arena_quests.lua)）。
- **#43 青熊骨架 `SubType 1..4` 触发教程激活锁致红兜 `em060_04` 卡死 `_RegisterReserveEnemyList`（`bosses=0`）**
  - 坑点：宿主复用 `SubType 1..4` 标教程青熊（`+0x604`），`TutorialState <= 0` 时 `isActivateWaitUnique` 永真；且 `ChangeSetSubType` 早于 `EnemyType` 赋值。
  - 硬判据/门禁：在 [gu_em060_04_redhelm.lua](../../lua/gu_em060_04_redhelm.lua) 仅限 `EmType == 1084` 四点守卫 `set_TutorialType(0)`（`ChangeSetSubType` / `isActivateWaitUnique` / `doStart` / 轮询）。
- **#44 `EmSpecies` 64 位指针按 `(iv & 0xFF) == 4` 误判篡改 NULL 致瞬崩 + 锁屏 `ResolutionOption` 漂移**
  - 坑点：未验参数类型名 `snow.enemy.EnemyDef.EmSpecies` 与完整 `iv == 4` 时，低字节恰为 `0x04` 的对象指针被改写为 NULL 瞬崩；锁屏退出会改写 `ResolutionOption`。
  - 硬判据/门禁：[gu_em060_04_redhelm.lua](../../lua/gu_em060_04_redhelm.lua)/[gu_em082_04_soulseer.lua](../../lua/gu_em082_04_soulseer.lua) 严校参数全名与 `iv == 4`；运行 [tools/audit-lua-hooks.mjs](../../tools/audit-lua-hooks.mjs) 与配置守卫。
- **#52 `QuestManager.onQuestReturn()` 提前 12s 强拆存活 Boss Prefab + 16 怪无差别 `burst()` 不卸载致第 3 局崩**
  - 坑点：`onQuestReturn` 仅启 12s 归还倒计时而 `unloadEnemyPrefabIndex` 立即关 `Standby`；[gu_newem_inject.lua](../../lua/gu_newem_inject.lua) 若每局对全部自定义实体调 `requestLoadShellPrefabs` 却不卸载未登场怪，会泄漏句柄。
  - 硬判据/门禁：移除 `onQuestReturn`/`notifyReset` 提前卸载与无差别 `burst()`，按当前任务配对加载/卸载；实机必过 `3x (进图 -> 重置 -> 再进图)` 守恒验证。
- **#57 跨局缓存 `sdk.create_managed_string()` 裸调 `:add_ref()` 致连开第 2 局于 `release()` (`+0x4167e53`) 秒崩**
  - 坑点：仅调 `:add_ref()` 的缓存字符串在返村销毁 HUD 时被释放清零 `[obj+0]=0`（见 [gu_newem_inject.lua](../../lua/gu_newem_inject.lua)、[gu_deviant_ex_arena_quests.lua](../../lua/gu_deviant_ex_arena_quests.lua)、[gu_deviant_quests.lua](../../lua/gu_deviant_quests.lua)、[gu_stage_patch.lua](../../lua/gu_stage_patch.lua)），第 2 局 HUD `release()` 立即空指针崩。
  - 硬判据/门禁：主线程初始化预建并成对调用 `:add_ref_permanent()`、返回前验指针头非空；运行 `node tools/audit-lua-hooks.mjs lua/`（`0` 处裸 `:add_ref()`）并实机必测同进程二局连开。
- **#61 仅凭自动化探针日志（`endq=true, bosses=1`）不截屏、不走营地换区、不测跨局连开即签发布**
  - 坑点：脚本与结构全绿放行灾难级渲染、埋地陈设与跨局秒崩。
  - 硬判据/门禁：任何地图/怪物宣称实机可发布必具实机三件套① 多视角截屏视觉审验、② 营地至主场地实走闭环、③ 同进程两局连开返村复进；缺任一项仅标 `[U]`（详见 [16-reframework-lifetime-and-stage-v4-rendering.md](16-reframework-lifetime-and-stage-v4-rendering.md)）。
- **#69 Lua 同文件内 `local function` 前向引用静默编译为全局 `nil` 逃过语法检查致运行期崩溃**
  - 坑点：[gu_deviant_gimmicks.lua](../../lua/gu_deviant_gimmicks.lua) 曾在声明前调用 `local function to_num`，Lua 词法作用域将其编译为 `_G.to_num`（`nil`），纯语法检查零报错。
  - 硬判据/门禁：辅助 `local function` 必须前置声明（或先 `local fn` 前向声明）；配套 AST 词法作用域检查 + 离线 Lua 5.3 VM 单测与阴性对照。
