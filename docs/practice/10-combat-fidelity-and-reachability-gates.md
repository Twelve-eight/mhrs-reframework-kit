# 战斗还原度分级、大师级可达性与可观测性门禁

> 缘起：实机测试多实体整合包时，曾暴露两类系统性盲区：
> 1. Boss 动作显示 HUD（[gu_em_motion_hud.lua](../../lua/gu_em_motion_hud.lua)）未适配新增自定义实体，屏显全为 `[no labels]`，无法分辨自定义与原版招式；
> 2. 实际 M★6 战斗中 `0 / 55` 次选招、`0 / 103` 次动作切换命中自定义槽位，且横向复查发现 5/7 存在大师级 AI 路由断裂、6/7 共享招式替换数为 0、批产自定义招共用同一 `HitDataId`/`Shell` 且零 VFX/SE，远不符合完整战斗体验宣称。

本规范将上述教训固化为**四层完成度口径**、**四条硬门禁**与**同类横向复查纪律**。

---

## 1. 严禁跨层级宣称：四层完成度口径（L1–L4）

对外说明（`modinfo.ini`、Issue/README、交付报告）必须按每只怪的实测层级如实标注，**严禁将 L1/L2 包装成完整的战斗体验**：

| 层级 | 定义 | 最低 `[C]` 证据门槛 |
| :--- | :--- | :--- |
| **L1 结构完整** | 零重叠实装、外观/图标/文本/BGM、`.motlist` `motsim` 0 错、FSM 无禁令动作、原版兄弟零退化 | 结构门禁 PASS |
| **L2 大师级可达 + 可观测** | M★6 主路由（含全部带电/飞行子模式）端到端可达自定义招式；`gu_em_motion_hud/labels.json` 覆盖该个体全部 Bank 与自定义槽 | MR 路由门禁 + HUD 标签门禁 PASS |
| **L3 招式与数值校准** | 共享基础招式按需替换；逐招语义筛选与多段 FSM 拼接；按源 `attackdata` 独立配置 `HitDataId`/判定帧/属性异常/专属 `Shell`/VFX/SE；`meat_data` + `datatune` + `condition_damage_data` 校准 | 逐招审定清单 + 离线字节校验（`uniqueHitIds > 1`, `vfxTracks > 0`, `seTracks > 0`, `replacedShared > 0`） |
| **L4 专属机制 + 实机闭环** | 标志性特殊机制（如断尾降毒、破翼解闪、超带电、真带电、双壳、蒸汽爆破、裂伤、延迟爆破）全部落地，且实机日志录得正例触发 | 实机 AI/动作 HUD + 机制脚本正例日志 |

---

## 2. 四条强制离线门禁（写入构建与校验管线）

### 门禁 A：大师级（MR）AI 端到端可达性门禁
* 仅检查 `act_*.user.2 -> option/param -> FSM` 是**假绿**——必须从每个自定义个体的 `*_same_main_master.user.2`（及 `stand_electrification_master_routine` / `fly_electrification_master_routine` 等全部主战斗 hub）出发，顺着实际引用的 `modeNNN -> *_main.user.2 -> range*.user.2 -> act_*.user.2 -> _ActionNo >= 20000` 完整走通。
* **阻断条件**：任意个体在大师级任意主战斗模式中，自定义招式可达数为 `0` 即 FAIL。
* 运行命令示例：
```bash
node <workspace>/tools/newem/verify-unified-v3.mjs
```
期望：每个个体打印 `PASS <emXXX_NN>: MR AI reachable across <k>/<k> master combat modes` 且退出码 `0`。

### 门禁 B：Boss 动作 HUD 标签覆盖门禁
* [gu_em_motion_hud.lua](../../lua/gu_em_motion_hud.lua) 消费的 `labels.json` 必须作为打包管线的一等产物自动重建，禁止手维护过期文件。
* **阻断条件**：打包目录缺少 `reframework/data/gu_em_motion_hud/labels.json`，或任一自定义 `EmType` 缺失，或任一 `30000+` 自定义槽位未标为 `GU-new` 即 FAIL。
* 运行命令示例：
```bash
node <workspace>/tools/newem/build-motion-labels.mjs --root "<mod-pack>"
```
期望：输出全部自定义个体的 `GU / GU-new / vanilla` 统计并写入 `labels.json`，退出码 `0`。

### 门禁 C：REFramework Lua Hook 静态审计门禁
* 每次修改或新增 `reframework/autorun/*.lua` 前后必须执行静态 AST 扫描，阻断 `sdk.hook` 判 `nil` 假阴性、post-hook 裸调 `retval:call(...)`、单重载 `get_method("makeQuestList_Normal")`、缺少严格 `:add_ref_permanent()` 固定、以及钩子回调内调用 `sdk.create_managed_string()` 五类已知缺陷。
* 运行命令（本仓库可直接运行）：
```bash
node tools/audit-lua-hooks.mjs --selftest
node tools/audit-lua-hooks.mjs lua/
```
期望：自测打印 `SELFTEST PASS`，目标目录打印 `AUDIT PASS: 0 issues` 且退出码 `0`。

### 门禁 D：禁止机械批产掩盖还原度缺口
* 批产脚本若仅做到“单供体 `HitDataId` + 单供体 `Shell` + 0 VFX/SE + 0 共享招式替换”，**只能记为 L2 占位原型**，不得替代逐怪 L3 精修，并在校验输出末尾强制打印 L1–L4 真实缺口矩阵，防止自我欺骗。

---

## 3. 同类问题自动横向复查纪律

每当在实机或离线中确诊**任意 1 处缺陷**（无论是 Lua hook 写法、AI 路由、RSZ 偏移还是贴图/骨骼映射），在提交修复前必须自动执行：
1. **代码仓横向扫描**：用统一检查脚本扫遍所有兄弟脚本与全部同类实体；
2. **已部署产物横向比对**：同时核查其余自定义实体是否存在相同失配；
3. **一次修净并固化门禁**：修完所有同源实例后，把检查规则补进统一校验脚本或独立审计器，杜绝同类回潮。
