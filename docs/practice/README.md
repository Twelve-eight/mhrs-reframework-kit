# RE Engine 模组工程实践手册（`docs/practice/`）

本目录收录面向 **Monster Hunter Rise: Sunbreak (RE Engine)** 独立自制内容模组的 10 篇脱敏通用工程实践手册（`08`–`17`），涵盖失败模式速查、证据纪律、战斗还原与可达性门禁、动作重定向与姿态契约、独立地图槽位共存、第三方模组兼容、REFramework 跨局托管对象生命周期与 Stage 渲染拓扑，以及存档越界守卫反汇编与容量边界证据。

> **文档范围说明（Scope Note）**：手册 `08`–`16` 正文中提及的部分历史离线脚本名或方案文件名属于外部离线资产制作流程，**不包含在本运行期专用仓库内**；离线二进制格式解析与资产转换工具链位于配套姐妹仓库 [`Twelve-eight/rise-to-gu`](https://github.com/Twelve-eight/rise-to-gu)。

## 手册索引

| 文档 | 核心主题与适用场景 |
|---|---|
| [08-failure-modes.md](08-failure-modes.md) | 5 大域 46 条高频/高危失败模式速查表（容器契约、运动学/LBS、AI/FSM/EPV、场地光照碰撞、REFramework 生命周期） |
| [09-evidence-discipline.md](09-evidence-discipline.md) | 证据分级纪律（`[C]/[B]/[I]/[U]`）、三档验证强度、十一类常见误判与结论落盘模板 |
| [10-combat-fidelity-and-reachability-gates.md](10-combat-fidelity-and-reachability-gates.md) | L1–L4 四层完成度口径、大师级（MR）AI 可达性、HUD 标签与 Lua Hook 静态审计四条硬门禁 |
| [11-dreadqueen-motion-port-pitfalls.md](11-dreadqueen-motion-port-pitfalls.md) | 重蒙皮骨骼动画重定向避坑规范（`unbend-rig`、`legIkMatchGu`、代码注入 `RootYaw`、空中/地面池隔离与非零剪辑块） |
| [12-deviant-ai-tracking-and-posture.md](12-deviant-ai-tracking-and-posture.md) | 地面/空中多段姿态链契约、双源追踪架构、空中 IK 豁免、Bank 50 转向解扭与 `EmSpecies` 弹壳桥接 |
| [13-independent-map-slots-and-ingle-isle.md](13-independent-map-slots-and-ingle-isle.md) | 零原版覆写独立地图槽位（`m60`/`m61`）四层解耦架构、空置槽位 `MapNo = 8` 边界与常见反模式 |
| [14-third-party-mod-compat.md](14-third-party-mod-compat.md) | 第三方独立怪物/地图/C++ 插件六大冲突面排查、GC `0xC0000005` 崩溃定位与隔离回滚规范 |
| [15-multi-slot-stages-and-variant-isolation.md](15-multi-slot-stages-and-variant-isolation.md) | 多槽位场地共存（`m60..m70`）、TEX/子场景加载防卡死禁区、变体零 `common/` 私有化隔离与 Stage 规范 |
| [16-reframework-lifetime-and-stage-v4-rendering.md](16-reframework-lifetime-and-stage-v4-rendering.md) | REFramework `Sdk.cpp` 跨局托管生命周期（`:add_ref_permanent()` 与单实例 `via.Prefab` 复用）、Stage 光照/MRL Alpha 分类、Track-B 导航对齐与玩家异常 ABI 真相 |
| [17-save-guard-evidence.md](17-save-guard-evidence.md) | 存档数组与运行期数组边界、6 个 `System.Void` 写者反汇编 RVA 证据、刻意豁免方法依据与 `_G.GU_SB_INDEX_GUARD` 硬耦合契约 |

## 证据分级口径

手册正文中沿用以下四档证据标签：

- **`[C]` Confirmed（已核实）**：直接来自可复跑命令、实测二进制字节/反汇编、或实机观测日志。
- **`[B]` Bounded / Baseline（已有产物/有界基线）**：盘上已有离线产物或有界局部观察，但尚未完成端到端反例或实机闭环。
- **`[I]` Inferred（推理）**：基于已知结构与相邻现象的合理推导，需显式写明前提。
- **`[U]` Unverified（待核验）**：尚未经实机或一手字节核实的条目，禁止按定论宣称。

## 配套本地验证命令

本仓库自带零依赖 Lua 5.3 AST 钩子审计器与合规回归套件：

```bash
npm test
# 期望：AST 审计器 --selftest 全绿、lua/ 下全部 17 份生产 Lua 0 issues、阳性对照隐私/合规扫描 0 泄漏，exit 0

node tools/audit-lua-hooks.mjs lua/
# 期望：AUDIT PASS: 0 issues across 17 Lua file(s) (engine=lua53-ast)
```

> 离线二进制格式解析与资产互转工具（如 `.mcol`/`.ainvm`/`.motlist`/`.rcol`/`.chain.48`/6 维离线审计器）位于配套姐妹仓库 [`Twelve-eight/rise-to-gu`](https://github.com/Twelve-eight/rise-to-gu)。
