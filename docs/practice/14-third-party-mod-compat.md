# 14. 第三方独立怪物/地图模组零冲突兼容指南

> **适用场景**：需要将第三方独立怪物或地图内容包（例如独立物种包、自定义任务插件、独立地图包）与本框架（[gu_newem_inject.lua](../../lua/gu_newem_inject.lua) + `entities.json` + 高槽 PAK + 隔离部署）共存时，务必按本流程审计、隔离与验证，**严禁直接解压覆盖 `<game-dir>`**。

---

## 1. 六大冲突面排查清单

在动任何文件之前，先离线解包到 `<tmp>/`，逐项核对以下 6 个冲突面：

| 冲突面 | 典型风险 | 零冲突处置原则 |
|---|---|---|
| **1. `EnemyTypeIndex` 撞槽** | 第三方包常把单只独立怪硬编码在首个空闲索引 `116`，且在 `stmresident.scn.20`、`*_boss_init_set_data.user.2`、猎人笔记脚本、`tag_em_name*.msg` 多处写死。 | 统一以 `entities.json` 分配的槽位为准：丢弃第三方独立注册脚本与 `stmresident.scn.20`；用 RSZ 写入器将 `*_boss_init_set_data.user.2` 的 `_EnemyType` 改为目标槽位，并同步修改其猎人笔记脚本中的 `_emID`；在 `entities.json` 对应条目补齐 `shell_types_extra`、`_BaseSize`、`_Rank`、`_UseMemoryValue`。 |
| **2. PAK 槽位与加载优先级** | 第三方包常命名为 `re_chunk_000.pak.patch_002.pak`，既覆盖用户已有 `patch_002.pak`，又会被更高编号的 `patch_005.pak` 压掉。 | **绝不覆盖 `patch_001..005.pak`**。提取其已审计通过的独立资产打包为下一个空闲高优先级槽（如 `re_chunk_000.pak.patch_006.pak`），利用 `patch_006 > patch_005` 覆盖占位资产而不碰任何既有 pak。 |
| **3. 启动期全局表与 `LotDataManager` 崩溃** | 第三方 pak 内常夹带 `monsterlottabledata_mr.user.2`（直接含新 `EmType` 导致启动期 `LotDataManager` 数组越界崩溃）、`system_difficulty_rate_data.user.2`（全局篡改任务倍率）、原版未改动的冗余物种目录。 | 打包高槽 pak 前做**白名单筛选 + 黑名单必败校验**：剔除 `stmresident.scn.20`、`monsterlottabledata*.user.2`、`system_difficulty_rate_data.user.2`、`tag_em_name*.msg`、`stage_name.msg` 及与零售包逐字节相同的冗余目录；由 [gu_newem_inject.lua](../../lua/gu_newem_inject.lua) 在扩表后安全注入运行时条目。 |
| **4. 独立地图槽位与 `questmap.scn.20` 共存** | 多个模组同时使用 `m60_normal` 或散装 `questmap.scn.20` 会导致互相覆盖。 | 将第三方地图资产迁入独立槽（如 `m61_normal` 见 [13-independent-map-slots-and-ingle-isle.md](13-independent-map-slots-and-ingle-isle.md)），用合并后的多文件夹 `questmap.scn.20` 原子替换旧路由表，并把 [gu_stage_patch.lua](../../lua/gu_stage_patch.lua) 的地图重定向严格限定到对应任务号。 |
| **5. 任务 JSON BOM 与散装集门禁** | Windows 编辑器保存的 `.json` 常带 UTF-8 BOM（`0xEF 0xBB 0xBF`），会被 `JSON.parse` 门禁拒收；且散装高阶贴图若不符合标准格式可改入 pak。 | 暂存阶段自动剥离 UTF-8 BOM；全部散装文件、Lua、DLL、JSON 纳入独立部署集合管理，保证 `overlaps between deployed sets: 0` 且可一键回滚。 |
| **6. 跨版本 C++ REFramework 插件 ABI 风险** | 第三方 `.dll` 插件（如音频/任务加载器）可能基于较新的 `dinput8.dll` 编译；在旧版 `dinput8.dll` 上调用带托管委托/回调参数的引擎方法（如 `WwiseContainerApp.trigger(UInt32, Action`1)`）可能把栈指针写入托管字段，数毫秒后触发 GC `c0000005`。 | 默认保留用户现有 `dinput8.dll` 不动；将纯装饰性 C++ 插件（如独立 BGM DLL）与核心玩法脚本解耦，实机若出现 GC/引擎崩溃优先按第 2 节精确定位并可单独剔除，不连累主体游玩。 |

---

## 2. 跨版本 C++ 插件触发 GC `c0000005` 崩溃的快速定位法

若进任务瞬间在 `MonsterHunterRise.exe + 0x4187e96`（`mov rax, [rcx+8]`，调用栈经 `dinput8.dll` → `0x4187f4a` → `0x41881d2` → `0x4187c06` → `0x4187e96`）崩溃，这是 **RE 引擎 GC 标记遍历读到损坏托管引用** 的典型特征：

1. **看崩溃前最后几毫秒的 `re2_framework_log.txt`**：定位最后调用托管方法的原生插件或 Lua Hook。
2. **用崩溃寄存器 `R12` 与 `R8` 反算被污染对象的精确托管类名**：
   - GC 遍历指令在 `0x4187e0d..0x4187e19` 按 `typeImpl` 步长 `0x30`（48 B）寻址：`implIdx = (R12 - R8 - 0x28) / 0x30`。
   - 查 `typeImpl`（基址 `0xc2b7ce0`）得到对象名与 TDB 类型号，再用 TDB 成员查询工具列出其字段偏移（对照 `RSI - R15`）：

```bash
node <workspace>/tools/tdb-members.mjs snow.wwise.WwiseContainerApp
# 期望：输出 snow.wwise.WwiseContainerApp 的字段与全部 trigger 方法 RVA 列表且 exit 0
```

3. **查 `reframework_crash.dmp` 线程栈范围**：若崩溃寄存器 `RDI` 落在某线程栈附近，即可确认是栈地址被误写入托管引用字段（例如 `<>c__DisplayClass26_0` 的 `+0x10 endOfEventCallback`），直接移除肇事插件即可立即恢复稳定运行。

---

## 3. 兼容包离线验收与原子部署命令示例

所有第三方兼容包交付前必须完成以下离线验证（零写入 `<game-dir>`），确认游戏进程退出后再原子部署：

```bash
node <workspace>/tools/newem/rebuild-pak.mjs verify <path-to-patch_006.pak>
# 期望：输出 ROUNDTRIP <N>/<N> identical 且 FAILURES 0，exit 0

node <workspace>/tools/newem/verify-sets.mjs <manifest1.json> <manifest2.json>
# 期望：末行输出 GATES OK: <N> set(s)，exit 0

node <workspace>/tools/newem/deploy-set.mjs status
# 期望：打印已部署集合清单，确认 overlaps between deployed sets: 0
```

回滚时仅需回滚新增兼容集并移除新增的高槽 `patch_00N.pak`，绝不影响用户既有 `patch_001..005.pak`、自有 mod 与存档。
