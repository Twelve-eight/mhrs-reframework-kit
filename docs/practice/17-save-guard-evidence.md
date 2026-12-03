# 17 · 存档越界守卫、容量边界与反汇编证据手册（Save Guard Evidence）

> 适用对象：在 **Monster Hunter Rise: Sunbreak (PC / Steam, TDB v71)** 上使用 [`lua/gu_sb_index_guard.lua`](../../lua/gu_sb_index_guard.lua) 与 [`lua/gu_newem_inject.lua`](../../lua/gu_newem_inject.lua) 注册独立自定义实体槽位（`EnemyTypeIndex 116..127`）的模组开发者与审计人员。

---

## 1. 独立公开仓的诚实证据分级说明

遵循本仓库的实证纪律（见 [`09-evidence-discipline.md`](09-evidence-discipline.md)），本文明确区分两类事实的证据等级：

- **`[C]` Confirmed（本仓库可直接复跑核实）**：
  - [`lua/gu_sb_index_guard.lua`](../../lua/gu_sb_index_guard.lua) 对 6 个显式签名写者的钩子定义、`design_cap = 116` 前置 fail-closed 拦写逻辑、`_G.GU_SB_INDEX_GUARD` 运行期状态导出与未完成安装时的 UI 强告警；
  - [`lua/gu_newem_inject.lua`](../../lua/gu_newem_inject.lua) 对 `entities.json` 的 `pcall` 容错校验、`#ENTITIES <= 12`（严格限制在 `116..127`）硬上限、实装模式对 `_G.GU_SB_INDEX_GUARD.active == true` 的强耦合门禁与 `grow_gui_display_lists = false` 默认安全策略；
  - `npm test` 与 `node tools/audit-lua-hooks.mjs lua/` 的全量离线 AST 与合规验证。
- **`[U]` Unverified in Standalone Repo（本无资产公开仓内标注为待独立复核）**：
  - 下文列出的全部 **PC Steam TDB v71 字段偏移、数组物理长度、x64 反汇编 RVA、指令序列与堆相邻关系**均整理自离线 PC TDB v71 与可执行映像反汇编分析；本公开仓**不包含任何零售游戏二进制、内存转储或 TDB 导出文件**，因此在本独立仓语境下统一按 **`[U]`** 标注。任何读者如需独立复证，均须使用自身合法持有的游戏主程序与 REFramework TDB 导出自行核对。

---

## 2. 核心架构边界：存档数组 vs. 单会话运行期数组

在 RE Engine（MHRS TDB v71）中，`snow.enemy.EnemyDef.EnemyTypeIndex` 的原版枚举终点为 `115`（`TotalNum = 116`、`IndexInvalid = 65535`，枚举命名可达 `EnemyIndex159`）`[U]`。按 `EnemyTypeIndex` 索引的数组必须严格拆分为两类处理：

| 类别 | 生命周期与序列化 | 处理策略 | 负责脚本 |
|---|---|---|---|
| **存档数组（Save-File Arrays）** | 持久化写入玩家存档文件；改变长度会破坏存档反序列化结构 | **严禁扩容**；在所有未做边界检查的 `System.Void` 写入口前置 fail-closed 拦截 `idx >= 116` | [`lua/gu_sb_index_guard.lua`](../../lua/gu_sb_index_guard.lua) |
| **运行期数组（Per-Session Runtime Arrays）** | 仅存于进程内存，退出游戏或脚本重载后自动复原，不改变存档形状 | 仅在运行期按需克隆/扩容至 `116 + N`（`N <= 12`），且使用 `:add_ref_permanent()` 固定托管句柄 | [`lua/gu_newem_inject.lua`](../../lua/gu_newem_inject.lua) |

### 2.1 为何统一采用 `design_cap = 116` 而非 `120` `[C]/[U]`

1. **物理长度存在两档上限 `[U]`**：
   - `snow.HunterRecordManager` / `HunterReocrdSaveData`（保留 TDB 原始拼写 `Reocrd`）中的狩猎/捕获计数与体长极值数组物理长度为 **`120`**（`System.UInt32[120]` / `System.Single[120]`）；
   - `snow.BitSetFlag<EnemyTypeIndex>` 物理分配 `4 x System.UInt32` = **`128` 位**（由 `init(120)` 向上取整至 4 个字；`idx <= 127` 落在字界内，`idx >= 128` 越界）；
   - `snow.gui.GuiMonsterList.EmMonsterListSaveData` 的照片与新发现标记数组物理长度仅为 **`116`**（`[116]` 直接落到相邻托管数组的对象头上）。
2. **`design_cap = 116` 的工程语义 `[C]`**：
   - 原版大型/小型怪索引严格落在 `0..115`（`TotalNum = 116`）；
   - 将 6 个存档写守卫统一收紧至 `design_cap = 116`，既能防止 `GuiMonsterList` 在 `116` 即刻写坏相邻对象头，也能防止自定义实体（`116..127`）污染 `HunterRecord` 中 `116..119` 的预留槽位，从而实现**自定义实体对存档数组零写入**；
   - `lua/gu_newem_inject.lua` 同时将实体数量硬限制在 `<= 12`（索引 `116..127`），确保即使在非存档位集合上下文中也绝不突破 `128`-bit `BitSetFlag` 天花板。

### 2.2 存档相关内存布局汇总 `[U]`

| 持有类型 | 字段与偏移（x64 TDB v71 `[U]`） | 元素类型与长度 | 越界后果与防护归属 |
|---|---|---|---|
| `snow.HunterRecordManager` | `TempEnemyHuntingCount` (`+0x90` / `+144`)、`TempMysteryEnemyHuntingCount` (`+0x98` / `+152`)、`TempEnemyCaptureCount` (`+0xB8` / `+184`) | `System.UInt32[120]` | `>= 120` 无检查写坏相邻堆对象；守卫在 `>= 116` 拦截 |
| `snow.HunterRecordManager` | `TempEnemySizeMin` (`+0xC8` / `+200`)、`TempEnemySizeMax` (`+0xD0` / `+208`) | `System.Single[120]` | `>= 120` 无检查写坏相邻堆对象；守卫在 `>= 116` 拦截 |
| `HunterReocrdSaveData`（`_SaveData` `+0x70` / `+112`） | `EnemyHuntingCount` (`+0x138`)、`MysteryEnemyHuntingCount` (`+0x140`)、`EnemyCaptureCount` (`+0x150`)、`EnemySizeMin` (`+0x158`)、`EnemySizeMax` (`+0x160`) | `UInt32[120]` / `Single[120]` | 同步写入存档对象；守卫在 `>= 116` 拦截 |
| `HunterReocrdSaveData` / `HunterRecordManager` | `EnemyFindFlag._Flag`、`TempEnemyFirstFindFlag._Flag`、`EnemyFindFlagTemp._Flag`（及存档 `+0xE8..+0x130` 的 10 个 `BitSetFlag`） | `4 x UInt32`（`128` 位） | `>= 128` 按 `idx >> 5` 无检查越界写；守卫在 `>= 116` 拦截，小地图未发现图标改由 `isEnemyIconNotHide` 钩子安全代答 |
| `snow.gui.GuiMonsterList.EmMonsterListSaveData` | `_NewFlagLvArray`、`OpenLv[116]`；`_PhotoSwitchFlagArray`、`Boolean[116]`；`_PhotoIndexArray`、`Int32[116]`；`_PhotoUniqueIDArray`、`Guid[116]` | 固定 `116` 格 | `[116]` 直接覆盖相邻托管数组对象头；照片写者由守卫在 `>= 116` 拦截，其余写者原生带边界检查 |
| `snow.data.GuildCardData`（联机房间 4 实例） | `EnemyHuntingCount` (`+0x218`)、`MysteryEnemyHuntingCount` (`+0x220`)、`EnemyCaptureCount` (`+0x228`)、`EnemySizeMin/Max` (`+0x230/+0x238`) | `UInt32[120]` / `Single[120]` | 无按索引直写入口，数据经 `copyTo` 从 `HunterRecord` 复制；拦住上游 `HunterRecord` 写者即可避免传播 |

### 2.3 运行期数组分工（非存档，由 `gu_newem_inject.lua` 管理） `[C]/[U]`

- **`EnemyConvertIndex`**（Step 1）：`Dictionary<EmTypes, EnemyTypeIndex>` 映射自定义 `EmTypes -> 116..127`。
- **`TABLES`**（Step 2/3）：`EnemyManager`、`LotDataManager` 等单例上的运行期定长数组与 `List<T>`，按需扩至 `116 + N`（全部新分配托管数组严格 `:add_ref_permanent()`）。
- **`ETI_ARRAYS`**（Step 4）：按位置索引的运行期 `116` 格数组，包含 `LotDataManager` 的 5 个报酬表数组（`getItemLotTable` / `getPartsBreakItemLotTable` 均不做长度检查 `[U]`）、`UserDictionaryManager` 的 4 个 `_EnemyExist*` 数组，以及每局重建的 `QuestManager._EnemyCountData`（按帧监测重建后重新扩容并深拷贝槽位元素）。
- **`snow.data.OtItemPouch`**（Step 5，经 `DataManager._OtItemPouch`）：持有 6 个运行期 `System.UInt32[116]` 随从掠夺/抽奖计数器（`+0x20 <LotHagiTableCount>`、`+0x28 <LotBundoriTableCount>`、`+0x30 <NormalLotCountList>`、`+0x38 <SupportTypeLotCountList>`、`+0x40 <SupportActionLotCountList>`、`+0x60 <HazaiLotCountList>`）`[U]`。原生写者 `tryAddTableCount`（RVA `0x335d5c0` `[U]`）仅比对计数值上限后即执行 `inc dword [arr + idx*4 + 20h]`，不检查数组长度 `+0x1C`；若未扩容，写入 `[116]` 会直接递增相邻数组的对象头导致存档退出阶段堆释放崩溃。该 6 个字段非存档序列化结构，由 `gu_newem_inject.lua` 周期检查并扩至 `116 + N`。
- **`snow.GuiEnemyDisplayList`（默认关闭）**：`CONFIG.grow_gui_display_lists = false` `[C]`。若强行扩容，公会名片第 16–18 页会拿 `idx >= 116` 索引固定 `116` 格 UI/存档数组导致 `0xC0000005` 崩溃 `[U]`。

---

## 3. `TARGETS` 全部 6 个 `System.Void` 写者钩子清单与反汇编证据

所有 6 个目标均采用完整参数签名精确匹配（`td:get_method("name(Type, ...)")`），且返回类型均为 **`System.Void`**（实例方法 `static = false`），因此前置钩子返回 `sdk.PreHookResult.SKIP_ORIGINAL` 时无需 post-hook 伪造返回值，完全满足 REFramework ABI 安全要求 `[C]`。

| `#` | 键名 (`key`) | 所属类型与完整签名 | 索引参数来源 | 关联存档结构与物理容量 `[U]` | 静态守卫上限 | x64 反汇编 RVA 与无界写入行为 `[U]` |
|---|---|---|---|---|---|---|
| 1 | `counteEnemy` | `snow.HunterRecordManager.counteEnemy(EnemyTypeIndex, EmEndType, Boolean, Boolean)` | `param 1` (`args[3]`) | `Temp*` + `_SaveData` 讨伐/怪异讨伐/捕获计数（`UInt32[120]`） | `116` | RVA `0x1df8620`：在 `0x1df871b` / `0x1df873f` / `0x1df875b` 对 save `+0x138` / `+0x150` / `+0x140` 执行 `inc dword [arr+idx*4+20h]`，仅检查计数值上限 `9999`，无数组边界检查 |
| 2 | `updateEnemySize` | `snow.HunterRecordManager.updateEnemySize(EnemyTypeIndex, EmTypes, Single, Boolean)` | `param 1` (`args[3]`) | `TempEnemySizeMin/Max` + `_SaveData.EnemySizeMin/Max`（`Single[120]`） | `116` | RVA `0x1f43200`：向 save `+0x158` / `+0x160` 写入体长浮点值，仅比较大小极值，无数组边界检查 |
| 3 | `findEnemy` | `snow.HunterRecordManager.findEnemy(EnemyTypeIndex, Boolean)` | `param 1` (`args[3]`) | `EnemyFindFlag._Flag` / `TempEnemyFirstFindFlag._Flag` / `EnemyFindFlagTemp._Flag`（`4 x UInt32 = 128` 位） | `116` | 经内部写路径调用 `_subfindEnemy` / `BitSetFlag.Set`（`0xfb5940`），按 `idx >> 5` 置位，无位长检查 |
| 4 | `_subfindEnemy` | `snow.HunterRecordManager._subfindEnemy(EnemyTypeIndex, Boolean)` | `param 1` (`args[3]`) | 同上（`128` 位 `BitSetFlag`） | `116` | RVA `0x1dc6580`：直接调用 `BitSetFlag.Set`（RVA `0xfb5940`）按 `idx >> 5` 写位标记，无长度边界检查 |
| 5 | `deleteMonsterCustomPhoto` | `snow.gui.GuiMonsterList.deleteMonsterCustomPhoto(System.Int32)` | `param 1` (`args[3]`, `em_index`) | `_PhotoSwitchFlagArray` / `_PhotoIndexArray` / `_PhotoUniqueIDArray`（三组 `116` 格数组） | `116` | RVA `0x3486660`：`0x3486668: movsxd rdx, r8d`，随后在 `0x348667a` / `0x348668e` 无检查索引三组 `116` 格照片数组；`>= 116` 即越界 |
| 6 | `setMonsterCustomPhotoIndex` | `snow.gui.GuiMonsterList.setMonsterCustomPhotoIndex(System.Int32, System.Guid)` | `resolve_index(self)` 读取 `getCurrentMonsterInfo()._emID`（`+0x10`），**非** `param 1` (`photo_index`) | 同上（三组 `116` 格照片数组） | `116` | 内部 RVA `0x352b9f0`：通过 `getCurrentMonsterInfo()`（`0x34a0780`）读取 `r15 = [rdx+10h]`（`_emID`），于 `0x352bc30`/`0x352bc45`/`0x352bcc1`/`0x352bcd6` 无检查写入三组 `116` 格照片数组，并于 `0x352bd11: mov [rbx+38h], r15d` 存入相册条目供后续删除路径复用。外层转发入口 `snow.gui.GuiManager.setMonsterCustomPhotoIndex`（RVA `0x4139a0..0x413a02`，全长 27 条指令，返回 `System.Void`）本身不写任何照片数组，仅在 `0x4139f8` 直接 `call 0x352b9f0` 转发，因此钩住内层 `GuiMonsterList` 即完整覆盖该链路 |

> **`setMonsterCustomPhotoIndex` 的显式 Fail-Closed 取舍 `[C]`**：若当前无选中条目或 `getCurrentMonsterInfo()` / `_emID` 无法解析为整数，守卫会在主动模式（`dry_run = false`）下 fail-closed 拦写并计入 `error_skip`（日志 `GUARD error-skip`）。这在极端读取异常时会暂时阻止该次照片设置（含原版怪），但绝不放行可能写坏存档堆的越界写操作。

---

## 4. 刻意不挂钩的方法清单与豁免依据

不扫描整类方法表、仅钩上述 6 个写者是刻意的稳定性设计（早期全类扫描曾产生约 40 个含热基类/构造器的钩子并引发启动退出或卡死）。以下类别经逐项核查确认**无需挂钩**：

1. **纯只读查询方法 `[U]`**：
   - `HunterRecordManager` 的 `isFindEnemy`、`isEnemyHunt*`、`is*Crown`、`isCrownEnable` 等仅执行读取，不会改写存档数组。
2. **仅写标量字段的方法 `[U]`**：
   - `HunterRecordManager.updateMostHuntingEnemyTypeIndex` 仅更新单个标量字段 `TempMostHuntMonster`，不索引任何按 `EnemyTypeIndex` 排列的数组。
3. **原生已带严格 `116` 边界检查的狩猎笔记写者 `[U]`**：
   - `snow.gui.GuiMonsterList.setMonsterNewMark(EnemyTypeIndex, OpenLv)`（RVA `0x809410`）与 `setMonsterCustomPhotoShow(EnemyTypeIndex, Boolean)`（RVA `0x80dea0`）入口第一条检查即为 `cmp r8d, 74h; jge ret`（`0x74 = 116`），原版逻辑会自动丢弃 `>= 116` 的写入。
4. **原生循环硬止于 `0..115` 的汇总入口 `[U]`**：
   - `snow.HunterRecordManager.countEnemy()`（RVA `0x1df7400..0x1df7a2c`）于 `0x1df7452` 执行 `xor ebp, ebp` 初始化循环变量 `0`，循环体内各路计数与位标记调用（`0x1df796b: mov r8d, ebp; call 0xfb5940`）仅使用 `ebp` 作为下标，循环尾在 `0x1df798c: inc ebp` 后执行 `0x1df799e: cmp ebp, 74h; jl 0x1df7460`（严格遍历 `0..115`），随后仅累加总讨伐/捕获标量（`+0x168`/`+0x16c`，上限 `9999`）即返回（`0x1df7a2c`），永不访问 `>= 116`。
5. **原生已带边界检查或并非按 `EnemyTypeIndex` 索引的其它数组 `[U]`**：
   - `snow.otomo.OtomoEnemyExpAllData._Data`（长度 `116`）：写路径 `addOtomoQuestExp`（RVA `0x1dc7f70`）自带 `cmp esi, [arr+1Ch]; jge` 长度检查（且运行期副本可由 `gu_newem_inject.lua` 扩容）；
   - `ItemPopLotTableUserData._Param`（`117`，按采集点与地图类型遍历）、`WwiseSituationVoiceManager._ServantVoiceOnce`（`120`，按 `_ActionSituation` 枚举索引）、`snow.ai.ServantChatListPartyData._PartyInfos`（`120`，非怪物索引）均与 `EnemyTypeIndex` 无关。

---

## 5. 运行期硬耦合与 Fail-Closed 边界（`v1.0.1`） `[C]`

1. **精确的 Fail-Closed 边界**：
   - 在 `gu_sb_index_guard.lua` 中，任何无法解析为整数的索引参数、任何 hook 内异常、或 `idx >= design_cap (116)` 均**强制 fail-closed**（`dry_run = false` 时返回 `SKIP_ORIGINAL`）；
   - 仅当 `idx < 116` 已通过静态 `design_cap` 校验、且 `stores` 字段链暂时无法解析出实时数组长度时，才允许原版索引 `0..115` 放行并记录一次 `GUARD unknown live cap` 诊断日志。
2. **双脚本硬耦合握手（`_G.GU_SB_INDEX_GUARD`）**：
   - `gu_sb_index_guard.lua` 在加载时、每次 `install_pending()` 后及 `gave_up` 翻转时实时发布 `_G.GU_SB_INDEX_GUARD`，仅当 `enabled == true`、`dry_run == false`、`installed == #ALL`（`#ALL > 0`）、`missing == 0` 且 `hook_errors == 0` 时 `active` 才为 `true`；若存在未解析目标或 `gave_up == true`，UI 将高亮列出未解析目标键名并警告禁止在主存档上保存。
   - `gu_newem_inject.lua` 在**实装模式**（`CONFIG.enabled == true and CONFIG.dry_run == false`）下强制校验 `_G.GU_SB_INDEX_GUARD.active == true`：
     - 兼容 REFramework `autorun/` 字母序加载顺序（`gu_newem_inject.lua` 早于 `gu_sb_index_guard.lua`）：若守卫尚未加载则等待启动宽限窗口（180 帧），若守卫已加载且处于有效重试期则持续等待直至 `active == true` 或 `gave_up == true`；
     - 若超出宽限窗口仍缺失守卫，或守卫被禁用、处于 `dry_run`、或已 `gave_up`，则实装注入与全部实装钩子均**fail-closed 拒绝执行**，记录单次拒绝日志并在 REFramework UI 中显著告警；
     - `dry_run = true` 仍可独立用于只读巡检，不触发任何运行期写入。
3. **日志文件清理提示**：
   - 各脚本在每次游戏会话会向 `reframework/data/<script>/log_<session>.json` 写入会话日志；长期游玩后可按需定期清理旧日志文件，不会影响任何模组配置或游戏存档。
