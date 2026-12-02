# 独立新地图槽位架构、多图共存与熔岩岛（Ingle Isle）工程指南

> **升级说明**：多槽位（`m60..m70`）零冲突共存、跨任务 `ORIG_FOLDER_NAMES` 还原、以及贴图统一编码为 `BC1/BC7`（`DXGI 71/72/98/99`，停用旧 `DXGI 77/78` `BC3`）的最新规范以 [15-multi-slot-stages-and-variant-isolation.md](15-multi-slot-stages-and-variant-isolation.md) 为准。
>
> **适用范围**：在 Monster Hunter Rise: Sunbreak 中以**零原版地图覆写**的方式新增独立可游玩战斗场地（`m60` / `m61` 及后续自定义 3 字符地图 ID），以及独立地图槽位的技术架构、共存策略与反模式规避。所有 `[C]` 结论均直接核自离线 RSZ/MCOL/SHA-256 校验与 [gu_stage_patch.lua](../../lua/gu_stage_patch.lua) 运行时实现。

---

## 一、经验证的独立新地图槽位机制

### 1.1 四层解耦架构（数据侧 + 运行期零侵入） `[C]`

Rise 的地图编号受编译期枚举 `snow::QuestMapManager::MapNoType`（`0..16`，`Max = 17`）约束，但场景树与文件夹挂载完全数据驱动。标准独立新地图由四层组成：

| 层级 | 标准工具 / 文件 | 核心机制 `[C]` | 关键不变量与防呆约束 |
|---|---|---|---|
| **1. 场景注册层** | `questmap-add.mjs`（见姐妹仓 `rise-to-gu`） | 向 `natives/stm/newscene/questmap/questmap.scn.20`（原版 14 个 `via.Folder`）字节精确追加等长兄弟文件夹（如 `m60_normal`、`m61_normal`） | 必须保持 3 字符等长重命名，输出经 `rsz.mjs` 重解析 `cursorOk=true`；多地图共存时合并为多文件夹版本（同时含 `m60_normal` 与 `m61_normal` 等） |
| **2. 场景与舞台克隆层** | `stage-clone.mjs`、`stage-clone-verify.mjs`、`verify-input-tree.mjs` | 将原版基底树（`m21` 单区或 `m41` 双区）中的 3 字符地图 ID（UTF-16LE 固定 6 字节）**就地等长替换**为 `m60` / `m61`，不移动任何 SCN `T2/T3/T4` 或 RSZ 绝对偏移 | 输入树必须先校验最新 `patch_001` SHA-256（防旧基线 CRC 导致加载卡死于 `activateState=3`）；仅改写 UTF-16LE，绝不动 8-bit ASCII 二进制噪声 |
| **3. 小地图 GUI 克隆层** | `gui-map-clone.mjs`、`gui-map-clone-verify.mjs` | 将 3 位数字地图号（如 `010 -> 008`）对应的 `.gui.430033`、`.pfb.17`、`guimapscaledefinedata_*.user.2` 与 `_iam.tex.28` 就地等长克隆 | 仅修改含 `"map"` 语义的 UTF-16 路径串；`010 -> 008` 离线校验 `32 pass, 0 fail` `[C]` |
| **4. 运行期槽位重定向层** | [lua/gu_stage_patch.lua](../../lua/gu_stage_patch.lua) | `QuestMapManager` 仅在进入任务时实例化；在 `QuestMapManager.jump(mapNo)` pre-hook 中对 `_mapList`（17 项 `List<via.Folder>`）调用 `set_Item(mapNo, targetFolder)` 切换目标文件夹 | 仅改 `_MapNames` 无效（`_mapList` 启动时已建好）；采用 `quest_folder` 模式配合 `ORIG_FOLDER_NAMES` 字符串按名实时解析（禁跨局缓存 `via.Folder` 指针），仅对指定任务号切入自定义槽，其余原版任务自动无损恢复原版文件夹 |

### 1.2 空置槽位 `MapNo = 8` 事实与边界 `[C]`

- 实查全部 4 张零售任务表（`normalquestdata`、`normalquestdata_mr`、`dlquestdata`、`dlquestdata_mr`），**`MapNo = 8` 与 `MapNo = 6` 的原版任务数均为 `0`** `[C]`。
- 在零售 pak 中，`MapNo = 8` 的 5 个 `enemy/user_data/map_data/m08_*.user.2` 为 136 B 空桩，`gui/` 下仅有 `guimapscaledefinedata_008.user.2` 空桩（无窗口、无小地图贴图），因此向 `008` / `m08_*` 填充独立地图数据对原版任务**零影响** `[C]`。
- **注意音频边界**：由于零售 `MapNo = 8` 缺少原生音乐管理器绑定，直接走 `MapNo = 8` 触发 `snow.wwise.WwiseMusicManager.updateQuestMap` 时可能引发空指针异常（需要额外跳过原生音乐更新并依赖外挂音频插件）；而通过 `quest_folder` 在正常带音乐槽位（如 `MapNo = 14` / `10`）按任务号定向跳转 `m60_normal`，并绑定熔岩洞原版环境音 `env_m05.wcc`，可在**不触碰 `bgm_qt_*` 与 `music_manager_settings_data`** 的前提下原生兼容所有专属 BGM `[C]`。

### 1.3 离线与实机证据分级示例

| 交付形态 | 槽位与基底 | 离线门禁状态 | 实机验证状态 |
|---|---|---|---|
| **12 张单区斗技场 / 决战图 v1** | `m21 -> m60_normal`（单区，`BVHM-32` `.mcol`、单连通 `.ainvm`、`DXGI 72` `.tex.28`） | **`[C]` 12/12 全绿**（独立字节证伪 + 集合校验） | **`[C]` 12/12 实机全绿**（0 崩溃 / 0 穿模 / 0 卡怪） |
| **双区熔岩岛 v2 + 独立新任务 `940915`** | `m41 -> m60_normal`（双区高崖营地 `a00 Y=+569m` 单向跳崖 `WarpPoint` 至 `a01`、`env_m05.wcc`、动态塌陷岩盘、4 间歇泉、2 采集点） | **`[C]` 三路独立字节/几何/Lua 审计全绿** | 见 [15-multi-slot-stages-and-variant-isolation.md](15-multi-slot-stages-and-variant-isolation.md) 与 [16-reframework-lifetime-and-stage-v4-rendering.md](16-reframework-lifetime-and-stage-v4-rendering.md) 升级后 Stage v4/v5 实机三件套口径 |
| **独立第二槽位 `m61` 解耦原型 & 共存包** | `m61_normal`（69 文件）+ 16 文件夹 `questmap.scn.20` | **`[C]` 离线全绿**（`52/52` RSZ `cursorOk`、`42,697/42,697` MCOL `100%`、`0` 原版地图覆写、`0` `m60` 冲突、`0` 悬空引用） | `[U]`（注意其中若保留未压缩 `DXGI 29` 贴图须重编码为 BC7） |

---

## 二、多版本对比与四项必须严格规避的反模式 `[C]`

### 2.1 可复用设计要素对比

| 对比维度 | 单区原型 (`m21` 基底) | 双区完整版 (`m41` 基底) | 独立 `Map 8` 小地图方案 |
|---|---|---|---|
| **基底与营地动线** | `m21` 单区平地营地 | `m41` 双区高崖营地 `a00`（单向 `WarpPoint` 跳入 `a01`） | 高台营地 + 大翔虫飞入战场 |
| **音频与 BGM 兼容** | 借用 `Sound_Map21_night`（0 冲突） | 自建 `sound_map60_*` 绑定 `env_m05.wcc`（0 BGM 冲突） | Map 8 原生音乐空指针风险，须特殊规避 |
| **包体耦合风险** | 零冲突（仅占 `m60`） | 零冲突（`quest_folder` 仅限定向任务号，零原版任务改动） | 若焊死在全局 `patch_002.pak` 并混入怪物与 `stmresident.scn.20` 将造成强冲突 |

### 2.2 四项必须严格规避的反模式 `[C]`

1. **严禁使用硬编码 `re_chunk_000.pak.patch_002.pak` 单体大包混装**：绝不把地图、怪物资产、常驻场景 `stmresident.scn.20`、全局 `stage_name.msg.539100710` 与 `music_manager_settings_data.user.2` 焊死在同一个 `patch_002.pak` 中。独立地图应以纯净松散树（`natives/stm/scene/<mNN>/`、`stage/<mNN>/`）交付，共享 `questmap.scn.20` 与全局 `.msg` 必须保持可独立剥离/合并。
2. **严禁塞入非 BC 压缩的 `DXGI 29`（`R8G8B8A8_UNORM_SRGB`）或非曙光白名单的 `DXGI 77/78`（`BC3`）贴图**：未压缩纹理体积极大且无法被标准 BC 工具链解码；所有舞台贴图必须统一编码为曙光原生 BC 白名单格式（不透明漫反射 `DXGI 72` BC1、含透明漫反射 `DXGI 99` BC7、法线粗糙度 `DXGI 98` BC7、遮罩 `DXGI 71` BC1 / `80` BC4）。
3. **严禁直接照搬它图 `ec` 场景而不清理残留环境生物**：直接复制 `m20_ec_set_base` 会引入跨图 `scene/m20/normal/ec/*` 依赖与停放在高空 `Y = 178..209` 的未用浮空环境生物；新增翔虫/环境生物必须新建干净场景并做坐标边界与引用闭包校验。
4. **严禁放任 `.mdf2.23` 与 `.mesh` 材质序数错位（`ordinalOrder=false`）**：材质名集合一致但序数错位容易在不同加载路径或工具再加工时产生贴图错绑；标准管线必须强断言 `mesh.names[i] === mdf2.materials[i].name` 100% 序数对齐。

---

## 三、标准离线构建与验证命令示例

```bash
node <workspace>/tools/stage/verify-input-tree.mjs <stage-input-dir>/m21-newest --paths-from <paths.txt>
# 期望：逐文件比对最新 patch_001 SHA-256 并打印 VERDICT: OK，exit 0

node <workspace>/tools/stage/stage-clone-verify.mjs --src m21 --dst m61 --out <outDir> --in <stage-input-dir>/m21-newest
# 期望：执行 C1..C6 全量 RSZ 与偏移一致性检查并打印 9/9 checks pass, 0 fail，exit 0

node <workspace>/tools/stage/gui-map-clone-verify.mjs --out <outDir> --src 010 --dst 008
# 期望：逐字节校验三字符替换、容器解析与引用闭包，打印 VERIFY PASS: 32 pass, 0 fail，exit 0

node <workspace>/tools/stage/questmap-add.mjs <in.scn.20> <out.scn.20> m21_normal=m60_normal m21_normal=m61_normal
# 期望：输出 16 文件夹共存版 questmap.scn.20 并经 rsz.mjs 重解析 cursorOk=true，exit 0
```
