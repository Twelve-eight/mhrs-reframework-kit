# 15 — 多槽位专属场地共存、贴图/子场景加载防卡死与变体零 `common/` 隔离

本篇提炼自 `m60..m70` 多槽位高规格场地工程、`Q941616`（`m61_normal`）加载卡死法医级复盘与变体私有化隔离实践，所有规则均有确定性可复跑门禁支撑。

---

## 1. 多地图独立槽位（`m60..m70`）零冲突共存规范

1. **场地包职责解耦**：
   - 单个场地目录/ZIP 仅输出 `natives/stm/scene/<mXX>/`、`natives/stm/stage/<mXX>/`（以及双区图的 `natives/stm/sound/asset/newscene/questmap/mapXX/`），**严禁在单场地包中捆绑全局 `m10_boss_init_set.user.2`、`m41_boss_init_set.user.2`、`stage_name.msg.539100710` 或 `bgm_qt_*`**。
   - 多场地共存统一由顶层共存路由包生成单一 20+ 文件夹 `natives/stm/newscene/questmap/questmap.scn.20` 与按任务号路由的 `reframework/data/gu_stage_patch/config.json`。
2. **[gu_stage_patch.lua](../../lua/gu_stage_patch.lua) 跨任务句柄还原铁律**：
   - `snow.QuestMapManager` 按任务生命周期重建（回村销毁、出发新建）。**严禁跨任务缓存上一局的 `via.Folder` 对象指针（`ORIG_FOLDERS[a]`）**，否则回村后再接原版 `Map 10`/`Map 14` 任务时已销毁句柄的 `get_Name()` 返回 `nil`，会把新局 `_mapList[a]` 覆写为悬空指针。
   - 正确做法：仅按地图槽号记录原版文件夹名称字符串（`ORIG_FOLDER_NAMES[a]`，如 `"m21_normal"` / `"m41_normal"`），每次在当前 `mgr` 上实时调用 `resolve_folder(mgr, found, orig_name)` 非空后再 `set_Item`。

---

## 2. 场地构建三大静默加载卡死（`req=1` / `StageSceneLoader`）禁区

1. **禁区 A — `.tex.28` 严禁写入 `DXGI 77 / 78`（`BC3`）或 `28 / 29`（未压缩 RGBA8）**：
   - Rise PC 版 `TEX.28` 原生压缩格式白名单仅含 **`71/72` (`BC1`)、`80/81` (`BC4`)、`83/84` (`BC5`)、`95/96` (`BC6H`)、`98/99` (`BC7`)**（见姐妹仓 `rise-to-gu` 中的 `tex2dds.mjs`）。
   - 所有带透明通道的 `_albd` 与全部 Sobel 切线法线粗糙度 `_nrmr` 必须编码为 **`BC7`（`DXGI 99` sRGB / `DXGI 98` UNORM，如 BC7 Mode 6）**，遮罩 `_alp` 用 `BC1`（`71`）或 `BC4`（`80`），不透明 `_albd` 用 `BC1_SRGB`（`72`）。任何场地构建完毕**必须跑通集合校验门禁且退出码为 `0`**。
2. **禁区 B — 双区（`m41` 供体）场地严禁抹空含内层 `VFX` `via.Folder` 的 `*_effect_{default,night}.scn.20`，同时须将无文件夹的 `a00/a01_light.scn.20` 置空防供体雾网格残留**：
   - `m41` 的 `a00/m41_normal_a00_effect.scn.20`（`folders=3`）与 `a01/m41_normal_a01_effect.scn.20`（`folders=2`）均带 `StageSceneLoader (_StopOnReady: true)` 并声明子场景 `*_effect_Default.scn.20` 与 `*_effect_Night.scn.20`（每个子场景各含 1 个内层 `"VFX"` `via.Folder`）。若将 `a00/a01_effect_{default,night}.scn.20` 抹为 `128 B`（`folders=0`），`StageSceneLoader` 将在怪物加载前永久挂起；正确做法是保留其 `"VFX"` `via.Folder` 并将内部原版 `via.GameObject` 置 `v2=0, v3=0`。
   - 反之，`a00_light.scn.20` 与 `a01_light.scn.20` 均含 `0` 个 `via.Folder` 且无 `StageSceneLoader`，其中 `a01_light.scn.20` 挂载原版雾模 `m41a01_kiri.mesh`——必须统一覆写为 `128 B` `emptyScnBuf`（`a02..a05_*.scn.20` 在原版 `m41` 中本就是 `128 B` 空场景，保持 `128 B` 安全）。`verify-sets.mjs` `gateRsz` 已内置子场景文件夹与未随包舞台资产传递闭包硬门禁。
3. **禁区 C — 自定义任务 `_SupplyTbl` 必须在集合自带或原版 `SupplyData` 中可解析**：
   - 若自定义任务使用新增补给行（如熔岩岛 `319415`），集合必须同步携带追加该行的 `quest/supplydata/supplydata_mr.user.2`（校验器优先解析集合自带 `supplydata*.user.2` 并与原版求并集）；未携带自定义补给表的竞技场任务统一使用原版 `310003`。

---

## 3. 变体私有化零 `common/` 隔离流水线（`isolate-variant-common.mjs`）

当同一物种槽下新增自定义变体（如 `em081_04` 与原版电龙 `em081_00` 共存）时，直接覆盖 `enemy/em081/common/` 会污染原版同种怪物。使用隔离脚本完成私有化重指向：

1. 将修改过的 `emNNN.motfsm2.43`、`emNNN_action_{option,param}_data.user.2` 与 `act_tbl_user_data/{action,combo,routine}/*.user.2` 全部迁入 `enemy/emNNN/0Y/` 私有目录；
2. 重建 `emNNN_0Y.pfb.17`（同步重算 56 B PFB 头的 `goRefTbl/resTbl/udTbl/dataOff`、外层资源表与内层 RSZ `MotionFsm2Layer.v7` / `RSZUserDataInfo`）及变体 `ai_fsm_user_data` 引用；
3. **门禁职责明确分离**：`verify-sets.mjs` 负责优先发现 `enemy/emNNN/0Y/motion_fsm/*.motfsm2.*`（未找到时回退 `common/`）；而全集 `0` 条 `/common/`、`/00/`、`/02/`、`/07/` 泄漏的强拦截由独立发布门禁（如 `verify-unified-v5.mjs` Gate 0 与单怪发布校验门禁）执行。

```bash
node <workspace>/tools/newem/isolate-variant-common.mjs --selftest
# 期望：ISOLATE SELFTEST OK: 9 checks

node <workspace>/tools/newem/verify-sets.mjs --selftest
# 期望：SELFTEST OK: 56 cases
```

---

## 4. 实机部署前磁盘页文件余量与轻量备份准则

- **+12 GiB 页文件安全线**：`MonsterHunterRise.exe`（DX12）运行期会使系统页文件（`pagefile.sys`）所在磁盘动态增长约 `12 GiB`。因此进入实机测试前，页文件所在卷空闲空间**硬下限 `>= 28 GiB`（零后台构建写入）、推荐 `>= 32 GiB`**；低于 `28 GiB` 时先清 `<tmp>` 中间构建树再启动游戏。
- **备份排除探针巨型转储**：实机前备份 `reframework/` 到 `<backups>/` 时只备份 `autorun/`、`plugins/` 与小型配置 JSON，**严禁整树复制 `reframework/data/*_dump` / `*_probe` / `*_trace`**（单次可达 `3.7 GiB`）；发布产物坚持**单一已校验 `.zip` 真源 + `manifest.sha256.json`**，不长期并存百兆级未压缩镜像目录。

---

## 5. Stage v4 成品地图六大规范

全部 10 张专属决战场地（`m60` 熔岩岛、`m62` 灵峰、`m63` 极圈、`m64` 塔之秘境 GU、`m65` 遗群岭·山顶、`m66` 修雷德城、`m67` 龙之墓场、`m68` 禁足地、`m69` 遗迹平原、`m70` 溪流）统一基于共享舞台引擎构建并满足以下六条硬规范（完整渲染、Alpha 分类与无截断阻墙 BFS 细节见 [16-reframework-lifetime-and-stage-v4-rendering.md](16-reframework-lifetime-and-stage-v4-rendering.md)）：

1. **按原貌区分三类换区拓扑（严禁全图硬套悬崖大翔虫）**：
   - **6 走廊图**（`m62/m65/m66/m68/m69/m70`）：禁用 `QuestAreaMove`，在走廊出口设满足开区间 `cy < py < cy + h` 且 BFS 可达的 `WarpPoint`，距 `StartPoint`/`Camp`/`SupplyBox`/`Ec009` 边缘净距 `>= 3.0 m`；
   - **悬崖图**（`m60/m67`，`m64` 已升级为单区无缝跳下）：以 0.5m 无截断阻墙 BFS 求营地全部可步行缓坡最低面 `minCampY`，强制 `topY = cy + h <= minCampY - 1.5 m`；
   - **单区冰洞**（`m63`）：无 `WarpPoint`，5 盏冷冰蓝 `PointLight` 迁入冰洞 `<= 25 m` 内。
2. **`bothWall` 人怪双挡碰撞 + 墙体裁剪 `.ainvm.14`（废除 `playerOnlyWall`）**：全 10 图外墙一律设为 `bothWall`（强制 **`mat[7] === 0`**），杜绝怪物迈出悬崖踩隐形高台死锁；导航网格严格裁剪在 `bothWall` 内（**`navOut === 0`**、**`campLeak === 0`**），全部 `20/20` 刷点 `navDist == 0.00 m` 且距 `DROP >= 8.0 m`。
3. **精准 `MRL v34` Alpha 分类 + 清除地面雾板/原点摆件**：仅对经 Alpha 直方图证实的真实二值镂空道具套用 `Grass_Constant.mmtr`，实体营地材质一律用 `Default.mmtr`；剔除不透明雾/羽硬板、零位移局部原点道具与互斥双天空盒，废除 `r <= 180` 硬切；贴图严守 `DXGI 71/72/80/98/99`。
4. **单主定向光 + `StageSceneLoader` 递归闭环**：
   - `m41` 衍生 9 图废弃原版零偏移双定向光（`#13 v25=0.0`、`#10 v25=0.00001`），改配单主定向光（`v24=3, v25=0.01, v26=0.1`）消除全屏 Shadow Acne，且日夜 100% 隐藏原版天球；`m63` 走 `m21` 骨架 + `m04` 冰原光照/音频 + 5 盏冰蓝营地灯；
   - `m41` 衍生 `*_effect_{default,night}.scn.20` 保持合法原版 `efd_m41` 路径，递归核验全部 `StageSceneLoader` 子场景。
5. **营地原生虹色鬼火鸟 + 跨局单实例复用守卫**：全 10 图在 `a00` 原生放置 `ec009_08`；配套 [gu_arena_camp_spiribird.lua](../../lua/gu_arena_camp_spiribird.lua) 采用 `Sdk.cpp` 单永久 `via.Prefab` 跨局休眠复用、同局防重复 `set_Path` 与 `on_script_reset` 对称释放。
6. **主线程预热目的地 UI + `m61` 腾空 + 2D 诊断 PNG 视觉复审**：
   - [gu_deviant_ex_arena_quests.lua](../../lua/gu_deviant_ex_arena_quests.lua) 主线程预热并 `:add_ref_permanent()` 全部托管目的地字符串，热钩子零分配并用 `thread.get_hook_storage()` 精准覆盖柜台/看板；
   - `m61_normal` 完整腾空予独立兼容槽位共存，由顶层共存路由包统一路由；每次重建必须通过全量舞台审计及 2D 俯视诊断图视觉复审，并在实机多角度截屏与营地走通验收前保持 `[U]`。

```bash
node <workspace>/tools/stage/audit-stage-v3-all10.mjs
# 期望：10/10 PASS | m61 vacated=true
```
