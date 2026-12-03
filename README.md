# mhrs-reframework-kit

**Clean-Room REFramework Lua Runtime Framework, Zero-Dependency Lua 5.3 AST Hook Auditor & RE Engine Modding Handbooks for Monster Hunter Rise: Sunbreak**

面向 **《怪物猎人 崛起：曙光》（Monster Hunter Rise: Sunbreak, PC / RE Engine）** 独立自制内容扩展模组的 **REFramework Lua 运行时框架、零依赖 Lua 5.3 AST 钩子静态审计器与脱敏版工程实践手册**（纯 MIT 洁净室实现、零零售资产、零第三方依赖）。

---

## Companion Repository / 姐妹仓库分工

本仓库与 [`Twelve-eight/rise-to-gu`](https://github.com/Twelve-eight/rise-to-gu) 形成**离线资产层 + 运行期控制层**互补架构：

| Repository / 仓库 | Layer / 职责层级 | Core Contents / 核心内容 |
|---|---|---|
| **`Twelve-eight/mhrs-reframework-kit`** *(this repo)* | **Runtime Layer + Static Lua AST Auditor + Engineering Handbooks** | 17 份生产级 REFramework Lua 运行时脚本（独立槽位注入、存档越界保护与硬耦合握手、多槽位舞台路由与 Track-B 导航对齐、跨局托管对象生命周期管理、战斗机制控制器）、零依赖 Lua 5.3 AST 钩子审计器（`tools/audit-lua-hooks.mjs` + `tools/lua53-ast.mjs`）、10 篇脱敏 RE Engine 工程实践手册 |
| [`Twelve-eight/rise-to-gu`](https://github.com/Twelve-eight/rise-to-gu) | **Offline Binary Format, Conversion & 6D Asset Audit Layer** | `.mcol.13020` / `.ainvm.14` / `.mesh` / `.tex.28` / `.mdf2` / `.motlist.528` / `CLIP` / `.rcol` / `RSZ` / `.chain.48` 离线二进制解析、构建与 6 维离线资产审计工具链 |

---

## Architecture Overview / 仓库架构总览

```text
mhrs-reframework-kit/
├── lua/                         # 17 production REFramework autorun Lua scripts
├── tools/
│   ├── lua53-ast.mjs            # Clean-room zero-dependency Lua 5.3 lexer & AST parser
│   └── audit-lua-hooks.mjs      # Static 5-rule REFramework Lua hook & lifetime auditor
├── tests/
│   └── run-all.mjs              # Unified offline test suite (AST selftest + 17 Lua audit + compliance)
└── docs/practice/               # 10 sanitized RE Engine engineering handbooks (08–17) + index
```

---

## Production REFramework Lua Modules (`lua/`, 17 Scripts) / 17 份生产级脚本清单

所有 17 份脚本均遵循统一安全纪律：顶层/配置级开关、全部钩子体 `pcall` 包裹并带连续错误熔断器（`MAX_ERRORS = 5` 自动停用）、零热基类逐帧钩子、跨局托管分配严格 `:add_ref_permanent()` 且热钩子零分配，并通过 `node tools/audit-lua-hooks.mjs lua/` **0 issues** 全量 AST 校验。

### Core Runtime & Safety Infrastructure / 核心运行时与安全底座

| Script | Responsibility / 核心职责 | Safety Guarantee / 安全承诺 |
|---|---|---|
| [`lua/gu_sb_index_guard.lua`](lua/gu_sb_index_guard.lua) | **Fail-Closed Save Guard (`EnemyTypeIndex >= 116`)** — 显式签名拦截 `HunterRecordManager` 与 `GuiMonsterList` 全部 6 个无界存档写者，绝不扩张存档数组（证据见 [`docs/practice/17-save-guard-evidence.md`](docs/practice/17-save-guard-evidence.md)） | 默认启用主动防护（`dry_run = false`）并导出 `_G.GU_SB_INDEX_GUARD`；任何无法解析的索引或 `idx >= 116` 强制 fail-closed 拦截（当 `stores` 暂无法解析实时长度时允许原版 `idx < 116` 放行）；挂钩未全就绪时在 UI 列出未解析目标并告警禁止主存档保存 |
| [`lua/gu_newem_inject.lua`](lua/gu_newem_inject.lua) | **Independent Custom Entity Slot Injector (`116..127`)** — 读取并校验 `entities.json`（硬上限 `<= 12` 实体），运行期注入 `EnemyConvertIndex`、位置/键值数组、运行时 `.user`、弹壳字典、多语言名称与图标钩子，零文件覆写（运行期内存扩展，退局/脚本重载自动复原） | 默认 `CONFIG.enabled = false`、`dry_run = true`；实装模式硬校验 `_G.GU_SB_INDEX_GUARD.active == true`（兼容 `autorun/` 加载顺序并支持启动宽限等待，缺失/禁用/`dry_run`/`gave_up` 时 fail-closed 拒执）；`entities.json` 解析异常或超限时强制降级关闭；`grow_gui_display_lists = false` 防公会名片越界；主线程预热 `:add_ref_permanent()` 托管名称，按局配对卸载 Prefab |
| [`lua/gu_newem_seq_filter.lua`](lua/gu_newem_seq_filter.lua) | **Sequence Filter Bridge** — 在 `EnemySequenceController::setupFilterBit_Game` 中按 `entities.json` 仅将已声明自定义 `EmTypes` 映射至源过滤 ID | 运行期动态发现参数位置，兼容 REFramework sol userdata 容器；原版怪物与其他第三方模组零触碰 |
| [`lua/gu_stage_patch.lua`](lua/gu_stage_patch.lua) | **Multi-Slot Stage Router & Track-B Nav Aligner** — 在 `QuestMapManager.jump` 中按任务号定向切换 `m60..m70` 舞台文件夹、热切独立小地图，并在 `EnemyManager.instantiateMapUserData` 对齐 Track-B 导航点 | 无配置或 `enabled ~= true` 时完全静默；跨局仅缓存 `ORIG_FOLDER_NAMES` 字符串而非易失 `via.Folder` 指针；退局与 `on_script_reset` 自动无损复原原版快照 |
| [`lua/gu_arena_camp_spiribird.lua`](lua/gu_arena_camp_spiribird.lua) | **Cross-Quest Safe Camp Rainbow Spiribird** — 为单区自定义竞技场任务在锁定的初始营地坐标前按需补刷 1 只原生虹色鬼火鸟（`ec009_08.pfb`） | 三重幂等防重刷（原生场景扫描 + 猎人属性上限检测 + 双区高崖高度守卫）；全会话复用单一永久 `via.Prefab`，`on_script_reset` 对称释放 |

### Combat Mechanics, Quest Boards & Diagnostics / 战斗机制、任务面板与可观测性

| Script | Responsibility / 核心职责 | Safety Guarantee / 安全承诺 |
|---|---|---|
| [`lua/gu_deviant_gimmicks.lua`](lua/gu_deviant_gimmicks.lua) | **Data-Driven Deviant Combat Mechanics & `EmSpecies` Shell Bridge** — 实现多只自定义特殊个体的部位破坏肉质切换、毒雾/黑炎/双壳/蒸汽/裂伤等机制，以及 `Em%03d_00ShellManager` `EmSpecies` 弹壳桥 | 零输入自动化、零强制动作；支持 `gu_newem/slot_roles.json` 外置槽位映射；原版怪物由 `VANILLA_EMTYPE_GUARD` 白名单严格隔离 |
| [`lua/gu_deviant_ex_arena_quests.lua`](lua/gu_deviant_ex_arena_quests.lua) | **18 Custom Arena Quests (M★6)** — 纯增量注册 18 个专属竞技场任务，主线程预热 `:add_ref_permanent()` 目的地 UI 覆盖与 `setupQuestEnemyPosition` 坐标注入 | 严禁触碰 `< 300000` 村任务或任何原版任务行；热钩子零 `create_managed_string` 分配；幂等防重复注册 |
| [`lua/gu_deviant_quests.lua`](lua/gu_deviant_quests.lua) | **Standalone Master Rank Custom Quests (M★6)** — 纯增量注册独立大师级狩猎委托与多语言任务文本 | 零村任务改动、零输入自动化、主线程预热托管字符串 |
| [`lua/gu_manual_deviant_menu.lua`](lua/gu_manual_deviant_menu.lua) | **Opt-In Manual Quest Mapper** — 可选 REFramework UI 菜单，用于手动游玩时按需将大师/怪异调查任务目标映射为自定义个体 | 默认 `auto_mr = false`、`auto_anom = false`（完全 opt-in，零静默劫持原版任务）；严禁触碰 `< 300000` 村任务 |
| [`lua/gu_em_motion_hud.lua`](lua/gu_em_motion_hud.lua) | **Read-Only Boss Motion Source HUD** — 实时显示并记录 Boss 当前 Layer-0 动作槽位来源（`GU-new` / `GU-shared` / `Rise`）及统计计数 | 100% 只读观测脚本（5 Hz 轮询，仅任务内激活）；UI 可一键启停绘制与 JSON 记录 |

### Dedicated Custom-Entity Controllers (7 Scripts) / 7 份独立特殊个体控制器

| Script | Target Custom Entity (`EmType`) | Core Runtime Behaviour / 核心机制 |
|---|---|---|
| [`lua/gu_em019_04_stonefist.lua`](lua/gu_em019_04_stonefist.lua) | Stonefist Hermitaur (`em019_04`, `1043`) | 巨螯防御态远程弹肉质偏转（`0.15x`）+ 音爆破防/绊倒动作减速恢复窗口（`0.78x`） |
| [`lua/gu_em057_04_truecharge.lua`](lua/gu_em057_04_truecharge.lua) | Thunderlord Zinogre (`em057_04`, `1081`) | 帧率无关墙钟真带电状态梯、破角/倒地即时放电与安全快照式 `via.render.Mesh` 材质驱动 |
| [`lua/gu_em060_04_redhelm.lua`](lua/gu_em060_04_redhelm.lua) | Redhelm Arzuros (`em060_04`, `1084`) | `Em060_00ShellManager` `EmSpecies` 桥接、青熊 `SubType 1..4` 教程激活锁解除（`set_TutorialType(0)`）与怒态前爪动作速率校准 |
| [`lua/gu_em061_04_snowbaron.lua`](lua/gu_em061_04_snowbaron.lua) | Snowbaron Lagombi (`em061_04`, `1085`) | 举大雪球窗口音爆弹易伤覆写（`isEnableSoundDamageBase`）与主线程安全大硬直倒地队列，跨局清零句柄缓存 |
| [`lua/gu_em079_04_nightcloak.lua`](lua/gu_em079_04_nightcloak.lua) | Nightcloak Malfestio (`em079_04`, `1103`) | 主玩家混乱 180° 移动输入反转（保留右摇杆视角与攻击键，支持 5 种道具及重击解除）+ 3 态光学迷彩与目标相机锁定屏蔽 |
| [`lua/gu_em081_04_overcharge.lua`](lua/gu_em081_04_overcharge.lua) | Boltreaver Astalos (`em081_04`, `1105`) | 帧率无关青电超带电状态梯、只读 `Em081ElectricPart` 蓄电监测、部位硬直青→绿降级与安全快照式材质驱动 |
| [`lua/gu_em082_04_soulseer.lua`](lua/gu_em082_04_soulseer.lua) | Soulseer Mizutsune (`em082_04`, `1106`) | 泡沫感知蓝眼觉醒状态（65s 上限）、`Em082_00ShellManager` 弹壳物种桥、觉醒速度/伤害倍率与退局材质复原 |

---

## Static Lua 5.3 AST Auditor (`tools/audit-lua-hooks.mjs`) / 静态钩子审计器

基于随仓内置的纯 ESM 零依赖 Lua 5.3 语法级解析器 [`tools/lua53-ast.mjs`](tools/lua53-ast.mjs)（负责词法与语法树构建，不做 `goto`/`break`/label/vararg 语义校验），[`tools/audit-lua-hooks.mjs`](tools/audit-lua-hooks.mjs) 通过词法作用域、SDK 别名与方括号下标追踪（如 `local s = sdk; local h = s["hook"]`）、常量折叠、钩子包装器不动点发现、文件内调用图可达性分析，以及空目录/零文件输入 fail-closed 非零退出门禁，静态拦截 5 类 REFramework 静默失效与跨局崩溃反模式：

1. **`SDK_HOOK_RETVAL_CHECK`**：`sdk.hook(...)` 成功时返回 `nil`，禁止出现在任何消费返回值的表达式位置或 `hook_ok(...)` 中；
2. **`SINGLE_OVERLOAD_MAKE_QUEST_LIST`**：禁止对双重载方法 `makeQuestList_Normal` 调用单查找 `get_method(...)`（应遍历 `get_methods()`）；
3. **`RAW_RETVAL_DEREF`**：拦截 post-hook 原始裸指针第一参数（任意形参名，含经局部 wrapper 转发的回调）未先经 `sdk.to_managed_object(...)` 即调用 `:call`/`:get_field`/`:set_field`/`:get_size`/`:get_element`；
4. **`MANAGED_STRING_NO_PERM_REF` / `MANAGED_ALLOC_NO_PERM_REF`**：要求全部 `sdk.create_managed_string` / `create_managed_array` / `create_instance` / `create_userdata` 严格对**同一变量**调用 `:add_ref_permanent()`，拒绝弱 `:add_ref()`、两行式 `or var` 静默回退、丢弃 `safe()` 返回值、死分支（含 `1 == 2` / `not true` 常量折叠）、未调用闭包与变量别名逃逸；
5. **`HOOK_LAZY_MANAGED_STRING`**：拦截可从任意 `sdk.hook(...)` / `pcall(sdk.hook, ...)` / 局部 wrapper / 延迟注册钩子经文件内调用图到达的 `sdk.create_managed_string(...)`（必须改在主线程预热缓存）。

---

## Quick Start & Verification / 快速上手与离线验证

### Deployment Order (Mandatory for Live Custom Entities) / 运行期部署硬前置
1. **Step 1 — 必须先部署并启用 [`lua/gu_sb_index_guard.lua`](lua/gu_sb_index_guard.lua)（保持默认 `dry_run = false`）**：在 `reframework/autorun/` 中务必先行放入 `gu_sb_index_guard.lua` 并确认其在 UI 中显示全部 6 个写者就绪（`active=true`）。[`lua/gu_newem_inject.lua`](lua/gu_newem_inject.lua) 在实装模式（`enabled = true, dry_run = false`）下会在运行期强制核验 `_G.GU_SB_INDEX_GUARD.active == true`；若未部署、被禁用、处于 `dry_run` 或 `gave_up`，实装注入与实装钩子将 fail-closed 拒绝执行（`dry_run = true` 仍可用于只读巡检）。
2. **Step 2 — 再按需部署其余运行时脚本与内容包配置**：将配套内容包的 `entities.json`（上限 `12` 个自定义实体，对应 `EnemyTypeIndex 116..127`）与 `inject_config.json` 放入 `reframework/data/gu_newem/`，并在备份测试存档上启动游戏。
3. **Maintenance Note — 会话日志清理**：各脚本会在 `reframework/data/<script>/` 下按会话生成 `log_<session>.json`；长期运行后文件会逐步累积，可随时按需清理旧日志，不影响配置与存档。

### Offline Verification / 离线测试与静态审计

Requires **Node.js 18+** (`npm install` is **not** required — zero external npm dependencies).

```bash
# Run the full offline test suite (AST selftest + 17 Lua scripts + guard-coupling + compliance + link check)
npm test

# Audit all 17 bundled production Lua scripts directly
npm run audit:lua

# Audit your own REFramework autorun directory (exits non-zero on empty dir or any issue)
node tools/audit-lua-hooks.mjs <game-dir>/reframework/autorun
```

---

## Known Engine Couplings & Honest Verification Boundaries / 已知引擎耦合与验证边界

遵循实证纪律（见 [`docs/practice/09-evidence-discipline.md`](docs/practice/09-evidence-discipline.md)），以下引擎耦合与证据边界公开披露：

### Known Engine Couplings / 已知引擎耦合 `[C]`
1. **Target Runtime & TDB Version**：全部脚本面向 **Monster Hunter Rise: Sunbreak PC (Steam, TDB v71)** 与 `praydog/REFramework`。跨主版本或非 PC 平台若类型布局/方法签名变动，需重新核对。
2. **Retail `ShellManager` & `EmSpecies` Coupling**：
   - `gu_newem_inject.lua` 默认内置示例条目（`769 = em001_03`）携带 `shell_types_extra = { 2 }`（对应零售 `Em001_07ShellManager`），`entities.json` 亦支持按实体声明 `shell_types_extra`（如 `5` 对应 `Em002_07ShellManager`）；
   - `gu_deviant_gimmicks.lua` 同时监听 `snow.enemy.Em001_00_CreateEmShell000Track` 与 `snow.enemy.Em001_07_CreateEmShell035Track`，并对 `Em%03d_00ShellManager` 执行 `EmSpecies`（`3/4 -> 0`）运行时桥接，原因是零售 `EnemyShellManagerBase<T>.ShellPacking` 仅预置物种槽 `0/1/2/5/7/8`。
3. **x64 Raw Field / Array Offsets**：`gu_newem_inject.lua`、`gu_deviant_ex_arena_quests.lua` 与 `gu_deviant_quests.lua` 在写入原始值数组与 `BossSetParam` 坐标/朝向时依赖 RE Engine x64 内存偏移（托管数组数据起始 `+0x20`、`BossSetParam` `+0x20..+0x28` / `+0x30..+0x3c`）。
4. **Save Capacity Cap (`EnemyTypeIndex >= 116`)**：零售 `HunterRecordManager` 物理存档数组上限 `120`、`BitSetFlag` 为 `128` 位、`GuiMonsterList` 照片数组与 `EnemyTypeIndex.TotalNum` 上限 `116`（完整字段与反汇编证据见 [`docs/practice/17-save-guard-evidence.md`](docs/practice/17-save-guard-evidence.md)）。`gu_sb_index_guard.lua` 在无法解析索引或 `idx >= 116` 时强制 fail-closed 拦写（当 `stores` 暂无法解析实时长度时允许原版 `idx < 116` 放行），`gu_newem_inject.lua` 实装模式强制耦合 `_G.GU_SB_INDEX_GUARD.active == true`、硬上限 `<= 12` 自定义实体（`116..127`）并默认关闭 `grow_gui_display_lists`；仍强烈建议在备份测试存档上游玩自定义实体。
5. **Coexistence with Native C++ Plugins**：`gu_newem_inject.lua` 针对 `RiseQuestLoader.dll` 对 `getBossEnemyIconFrame` 的原生 MinHook 跳板做了兼容处理（保留 `ICON_PASSTHROUGH_EMTYPES = { [1031] = true }` 并同步挂接未被跳板的 `getEnemyIconFrame` 与 `getEnemyIconState`）。

### Evidence Boundary / `[C]` 与 `[U]` 诚实边界
- **`[C]` Confirmed（本仓库可直接复跑核实）**：
  - `tools/audit-lua-hooks.mjs --selftest` 全量内置对抗用例（**76/76**，覆盖非法转义、SDK 别名/方括号下标/词法遮蔽、死分支与调用图可达性）在内置零依赖 `lua53-ast` 引擎下通过，且 CLI 对空目录/零文件或缺失路径 fail-closed 返回退出码 `2`；
  - `lua/` 全部 17 份生产 Lua 脚本经 `tools/audit-lua-hooks.mjs` 审查为 `0 issues`，且静态验证 `gu_sb_index_guard.lua` 导出 `_G.GU_SB_INDEX_GUARD`、`gu_newem_inject.lua` 校验 `_G.GU_SB_INDEX_GUARD`；
  - 全仓库经阳性对照合规扫描确认 0 命中：覆盖结构化本机磁盘路径（Windows 盘符 / POSIX 用户主目录）、Steam `userdata/<id>` 路径、私有工作区引用、copyleft 协议标识、Steam DLL 引用、通用密钥/令牌模式（`SECRET_OR_TOKEN_PATTERN`）、二进制资产魔数/扩展名，以及 `0` 失效本地 Markdown 链接。
- **`[U]` Unverified in Standalone Repo（本仓库独立运行不包含）**：
  - 本仓库**不含任何零售游戏文件、自定义 `.pak`/`.mesh`/`.motlist`/`.user.2` 资产或 `entities.json` 资产包**，因此单独复制本仓库脚本进入游戏不会直接生成完整自定义怪物或场地；手册中引用的 TDB v71 偏移与 x64 反汇编 RVA（见 [`docs/practice/17-save-guard-evidence.md`](docs/practice/17-save-guard-evidence.md)）在本无资产公开仓内亦按 `[U]` 标注；
  - 任何自定义内容包的最终游戏内稳定性与视觉体验，仍需按 [`docs/practice/16-reframework-lifetime-and-stage-v4-rendering.md`](docs/practice/16-reframework-lifetime-and-stage-v4-rendering.md) 完成实机三件套验收（多视角视觉核查、营地至主场地走通、同进程多局连开守恒）。

---

## Engineering Handbooks (`docs/practice/`) / 脱敏工程实践手册

完整目录见 [`docs/practice/README.md`](docs/practice/README.md)，收录 10 篇经脱敏处理的通用 RE Engine 模组工程手册（`08`–`17`），覆盖 46 条活跃失败模式、证据分级纪律、L1–L4 战斗还原口径、骨骼重定向与追踪架构、零覆写独立地图槽位、第三方模组兼容、REFramework `Sdk.cpp` 跨局生命周期契约，以及存档越界守卫反汇编与容量边界证据。

---

## Acknowledgements & License / 鸣谢与协议

- **REFramework** (`praydog/REFramework`, *MIT License*) — 本仓库全部 Lua 运行时脚本与静态 AST 审计规则均面向 REFramework Lua SDK 生态设计，特此向 `praydog` 与 REFramework 开源社区致谢。
- Released under the [MIT License](LICENSE). Copyright (c) 2026 Twelve-eight.
- This repository contains **zero retail game assets**, **zero personal/local paths**, **zero DRM/unlock code**, and **zero external npm dependencies**.
