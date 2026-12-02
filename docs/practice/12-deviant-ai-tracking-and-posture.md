# 特殊个体姿态契约、双源追踪架构与离线门禁工程手册

> **适用范围**：为 Monster Hunter Rise: Sunbreak 编写独立自制怪物内容模组（紫毒姬 `em001_03`、黑炎王 `em002_04`、铠裂 `em020_04`、荒钩爪 `em032_04`、白疾风 `em037_04`、金雷公 `em057_04`、青电主 `em081_04` 等）时，关于**地面/空中姿态契约、高速猎人对抗追踪、空中 IK 与根转向、弹壳消费匹配、以及全 AI 图可达性门禁**的统一工程规范。本文承接 [10-combat-fidelity-and-reachability-gates.md](10-combat-fidelity-and-reachability-gates.md) 与 [11-dreadqueen-motion-port-pitfalls.md](11-dreadqueen-motion-port-pitfalls.md)，所有 `[C]` 结论均直接核自源码、二进制动作/状态机字节与实机日志，未实机或未直接解码字节的机制推断严格标 `[B]` / `[U]`。

---

## 一、地面与空中姿态契约（经典动作源 -> 宿主动作机）

### 1.1 为什么空中原点片段与空对地落招严禁直放地面 `mode014` 池 `[C]`

在经典怪物动作源与宿主 `em001_00` 骨架约定中，**地面起手动作**与**滞空原点动作**采用两套完全不同的竖直坐标系：

| 类别 | 典型动作片段（`em001_04` 示例） | `Root.y` / `CogRelY` 编码约定 `[C]` | 脚部 `L/R_Foot_00.y` 范围 `[C]` | 误入地面 `mode014` 池（`stance_param=0`）的实测后果 |
|---|---|---|---|---|
| **地面起手（`GND`）** | `0:5`、`0:7`、`2:2`、`2:3/2:4`、`4:5`、`4:49`、`4:51`、`9:2`、`9:3` | `Root.y = 0`，`CogRelY ≈ +2.27..+4.08 m` | `[+0.09..+0.95 m]` | 正常贴地起手，可安全放入地面池 |
| **空中原点（`FLY`）** | `4:6`（173f）、`4:50`/`4:52`（229f）、`4:55`（219f）、`9:4`（129f）、`9:5`（39f）、`4:9+4:98`（175f） | 以当前滞空高度为原点：`CogRelY ≈ -1.31..+1.47 m`（`4:6` 恒 `0.00 m`，`4:98` 下潜 `-3.415 m`） | **`[-5.40..-2.60 m]`**（悬挂/翻滚于 `Root` 之下） | 首帧即埋地或翻滚时触发 `stance=0` 地面吸附/碰撞，出现钻地、脚掌黏沙或重心剧烈跳变 |
| **空对地回旋终结（`AIR->GND`）** | `9:6`（217f，紧接 `9:4 -> 9:5`） | 空中俯冲收尾并带 `guCodeYaw f14..26 (-120°)` | 仅在接续滞空段后自然落脚 | 脱离前置起飞段直放地面池时姿态高度/起手接缝失真 |
| **空对地落地（`LAND`）** | `4:7`（139f，`2:30002` / `2:30008`） | `CogRelY: +5.00 m -> +2.75 m`（空中回落地面） | 首帧悬空，末帧着地 | 独立作为地面起手时，首帧重心凭空拔高 `+2.2 m` 瞬移 |

**核心铁律 `[C]`**：
1. 任何空中原点片段（`4:6`、`4:50`、`4:52`、`4:55`、`9:4`、`9:5`、`4:9+4:98`）与空对地收尾/落地片段（`4:7`、`9:6`），**严禁**作为独立单段招式放进地面 `mode014`（或大师级地面 `mode300`）选招池。
2. 经典动作 `4:49`（`2:30011`）与 `4:51`（`2:30013`）仅为**地面下蹲起跳蓄力段**（121f，`CogY: 2.27 -> 3.56 m`），本身不包含后空翻；若只配单段 `Phase00`（如旧 `act_911`），实机会原地蹲跳 2 秒后直接取消进后跳 `[C]`。

### 1.2 标准多段状态机链配方与 `cogYOffset` + `stance_param=1` 规则

从地面起手、经由空中翻滚、再落回地面的完整招式，必须组装为**“地面起跳 (`stance=0`) -> 空中主段 (`stance=1` + `cogYOffset` 高度桥接 + `noFloorClamp: true`) -> 地面收尾/落地 (`stance=0`)”**的多段 `em001.motfsm2.43` 状态链：

| 招式链配方 | 典型来源与用途 | Phase 序列与 `EnemyStanceSet.stance_param` | `cogYOffset` 高度桥接与接缝规则 |
|---|---|---|---|
| **`4:5 -> 4:6 -> 4:7`** | 标准原地空翻（`7:9` / `GuUnit7_9`） | `P0`: `4:5` (`stance=0`) -> `P1`: `4:6` (`stance=1`) -> `P2`: `4:7` (`stance=0`) | `P0` 末帧 `CogY=4.08 m`；`P1` 用 `smoothstep` 桥接 `[4.08 -> 5.00 m]` 并开启 `noFloorClamp: true`；`P2` 首帧 `5.00 m -> 2.75 m` 落地 |
| **`4:49 -> 4:50 -> 4:7`** | 紫毒姬地面毒空翻 A `[C]` | `P0`: `2:30011` (`4:49`, `stance=0`) -> `P1`: `2:30012` (`4:50`, `stance=1`) -> `P2`: `2:30002` (`4:7`, `stance=0`) | `P0` 末帧 `CogY=3.56 m`；`P1` 配置 `cogYOffset: { curve: "smoothstep", knots: [[0, 3.56], [0.15, 4.5], [0.85, 4.5], [1, 5.0]] }` + `noFloorClamp: true`；`P2` 接 `5.00 m -> 2.75 m` |
| **`4:51 -> 4:52 -> 4:7`** | 紫毒姬重型毒空翻 B（镜像 `4:49 -> 4:50 -> 4:7`） | `P0`: `2:30013` (`4:51`, `stance=0`) -> `P1`: `2:30014` (`4:52`, `stance=1`) -> `P2`: `2:30002` (`4:7`, `stance=0`) | `P1` 同样使用 `cogYOffset` 桥接 `[0, 3.56] .. [1, 5.0]` + `noFloorClamp: true`，保证相邻阶段 `|ΔCogY| <= 1.25 m` |
| **`0:7 -> 9:3 -> 4:52 -> 4:7`** | 突进接空中回旋空翻（`7:253` `[C]`） | `P0`: `0:7` 突进 (`stance=0`) -> `P1`: `9:3` 垫步起势 (`stance=0`) -> `P2`: `4:52` 空中翻滚 (`stance=1`) -> `P3`: `4:7` 落地 (`stance=0`) | `P0/P1` 保持地面重心；`P2` 切 `stance=1` + `cogYOffset` 平滑衔接 `P1` 末帧与 `4:7` 首帧 `5.00 m`；`P3` 恢复 `stance=0` |
| **`TakeOff -> 9:4 -> 9:5 -> 9:6`** | 超级后空翻毒波大回旋（`7:252`） | 地面起手/升空（`0:7->0:8->4:19` 或起飞段，`stance=0`）-> `9:4` (`stance=1`) -> `9:5` (`stance=1`) -> `9:6` (`stance=0`, `guCodeYaw f14..26 -120°`) | `9:4`/`9:5` 必须带 `stance=1`、`noFloorClamp: true` 与匹配首尾高度的 `cogYOffset`；严禁让 `9:4`/`9:5` 继承 `stance=0` |

**三条强制实现细则 `[C]`**：
1. **姿态切换闭环**：多段链首个地面起手与最终地面收尾为 `stance_param = 0`，所有空中翻滚/滞空中间段显式写入 `EnemyStanceSet(stance_param = 1)`；同时严禁保留供体上的 `EnemyOffStanceStageCollisionSetting`、`EnemySafeLanding`、`EnemyPosAccelSet`、`EnemyGroundCheck`。
2. **`legIkMatchGu` 同步叠加 `cogYOffset`**：在 `retarget-x.mjs` 中，`legIkMatchGu` 计算 3D CCD 脚部目标时必须加上当帧 `cogYOffsetCurve[f]`，否则 `cogYOffset` 抬升躯干 `+3.5..+5.0 m` 后腿骨仍追地面原点，会导致腿部被拉长 3–4 米。
3. **顶层 AI 姿态池分离 (`EnemyBTCStanceStatus(1)`) `[B]`**：宿主怪物行为树在顶层按 `EnemyBTCStanceStatus(1)`（滞空态判定）严格分流**地面常规/大师池（`mode014` / `mode300`）**与**滞空常规/大师池（`mode013` / `mode301`）**。纯滞空直出招式只能挂入 `EnemyBTCStanceStatus(1)` 之后的飞行池（`mode013` / `mode301`），绝不混入 `mode014` / `mode300`；原版带 `Root.y` 起降曲线的宿主槽位（如 `1:33` `5.00->0.00`、`1:62` `0->4.87`、`9:2` `0->4.50`、`9:4/9:5` `4.50->0`）必须使用 `rootPolicy: "host-absolute"` 保留原版竖直转移曲线并配合反向 `cogYOffset` 平滑过渡 `[C]`。

---

## 二、双源对抗高速猎人的追踪架构（经典 6 层 + 宿主 4 件套）

Sunbreak 猎人具备翔虫高速位移与铁虫丝技绕后能力；若仅用静态面向出招，怪物会连续对空气挥空（实机曾录得 21 次自定义出招 `0` 命中 `[C]`）。所有特殊个体必须融合**经典源 6 层设计语义**与**宿主 MR/霸主 4 件套引擎原语**。

### 2.1 经典源 `em001_04` 6 层追踪语义

| 层级 | 经典机制 | 证据等级 | 在宿主侧的对应落地方式 |
|---|---|---|---|
| **1. 窄锥预转向** | 正面定向招式起手前使用约 `±14.1°` 窄夹角预对正，超出即先转体再出招 | `[B]` | AI `em001_act_*` 前置 `EnemyTargetLRAngleCheck` + `em001_act_014.user`（`Move/CombatTurn`），配合 `EnemyTurnTargetRangeTrack` 吸收 `<= 45°..180°` 残差 |
| **2. 空中弧线绕飞追击** | 滞空段（`4:16..4:19` 相关滞空追击）沿弧线持续修正航向，压制猎人横跑 | `[B]` | 宿主飞行槽 `EnemyTurnTargetTrack`（`0.5°..1.5°/f`）+ `EnemyTurnTargetRangeTrack`（`30°..180°`）+ `EnemyDynamicHomingDistPosAddTrack` |
| **3. 侧翼零转身反击** | 目标处于 `14.1°..164.5°` 左右侧翼时，无需停顿原地转身，直接触发左/右侧专属空翻与甩尾（`7:80/83`、`7:88/89`、`7:90/91`、`7:4/7:12`） | 招式链路 `[C]` / 角度阈值 `[B]` | AI 侧使用 `EnemyTargetLRCheck` 分派左右对称反击招式与攻击后防绕背复查，缩短反应死区 |
| **4. 招中多窗口重瞄** | 多段/连发招式在每次释放前重新锁定目标（如 `7:66` `4:18` 三连爆炎咬、以及 `7:239/240/241 -> 7:242` 多段连招每段重瞄） | 连招链路 `[C]` / 帧窗 `[B]` | 宿主剪辑轨插入 `EnemyRefreshTargetPosTrack` + 分段 `EnemyTurnTargetRangeTrack` |
| **5. 突进拦截提前取消** | 龙车接近或越过目标时提前截断滑行并衔接终结技 | `[B]` | 宿主 `EnemyTurnTargetRangeTrack`（`ProcContTurn`）+ 连招距离分支 / 状态机条件跳转 |
| **6. 动态步幅缩放 (`0.5x..2.0x`)** | 如 `7:242` 依据当前与猎人的实时距离在 `0.5x..2.0x` 间动态缩放根位移，防止近身冲过头或中距打空 | `[B]` | 宿主 `EnemyDynamicHomingDistPosAddTrack` 与 `EnemyMotTransIndividualScaleTrack` |

### 2.2 宿主 `em001_00` MR + `em001_07` 霸主 4 件套原语 `[C]` / `[B]`

在 Rise/Sunbreak 引擎中，追踪由**剪辑轨（CLIP）+ 状态机（FSM）+ 行为树（AI）**三层协同完成：

1. **剪辑轨 1 — `EnemyRefreshTargetPosTrack`（招中刷新目标坐标）**：
   - 典型宿主供体：`VAN09:111 t5` `[B]`；门禁校验规则 `A6_REFRESH_TRACK` `[C]`。
   - 用途：在长前摇或三连发招式（如 `4:18` 三连咬、多段空翻）的各段释出前刷新目标位置，防止后续追踪轨仍锁定第 0 帧的过时坐标。
2. **剪辑轨 2 — `EnemyTurnTargetRangeTrack`（前摇区间精准转向） `[C]`**：
   - **四个经字节验证的原版供体**：
     - `TURN_A180C`（`VAN02:61 t3`）：`_turnAng = 180.0°`、`_passAfterProcType = ProcContTurn (1)`——适用于突进、飞扑、冲撞，目标擦身越过仍继续追踪。
     - `TURN_B180`（`VAN02:132 t3`）：`_turnAng = 180.0°`、`_passAfterProcType = ProcNone (0)`——适用于原地强锁定瞬咬/起手，目标绕过即停转，防止原地陀螺鬼畜。
     - `TURN_C80`（`VAN09:31 t2`）：`_turnAng = 80.0°`、`_passAfterProcType = ProcNone (0)`——适用于火球、吐息、砸尾、空翻前摇的平滑对准。
     - `TURN_D45`（`VAN09:92 t2`）：`_turnAng = 45.0°`、`_passAfterProcType = ProcNone (0)`——适用于极短前摇或进入 `guCodeYaw` 旋转前的微调。
   - **关键解码陷阱（`f64@param+16`） `[C]`**：旧版 `clip-edit.mjs` 曾将 `typeId=10` 按 `u32 / 4294967296` 打印，而整数 IEEE-754 双精度浮点（`45.0`、`80.0`、`180.0`）的低 32 位全为 `0x00000000`，导致旧日志把所有原版 `_turnAng` 误印成 `0`！校验角度必须直接读取原始 8 字节 `buf.readDoubleLE(param.at + 16)`。
   - **嫁接双步铁律与禁重叠约束 `[C]`**：
     - `clip-track-add.mjs add ... --window=w0:w1` 只改尾部单元，**必须**紧接着用 `retime` 同步改写键帧与参数帧。
     - 转向窗 `[w0, w1]` 必须**严格结束于**首次有效命中帧之前、弹壳生成帧之前、且**严禁与 `guCodeYaw` 帧段重叠**（例如 `2:30016` 转向 `[0,28]` < `guCodeYaw [80,130]`；`9:209` 转向 `[0,38]` < `guCodeYaw [118,144]`；`2:219`/`2:30019` 转向 `[0,9]` < `guCodeYaw [14,26]`；全帧旋转招 `2:51`/`2:53`/`9:95` 禁止加转向轨）。
3. **剪辑轨 3 — `EnemyDynamicHomingDistPosAddTrack`（动态距离补正位移）**：
   - 典型宿主供体：`VAN09:122 t1`、`VAN02:141 t3`、`VAN09:111 t2` `[B]`。
   - 用途：按与猎人的实时水平距动态叠加前移/追踪补偿，弥补翔虫拉开的距离差（注意驻足地面槽禁用，见 §4.2 `A8_FORBID_DYNAMIC_HOMING`）。
4. **剪辑轨 4 + 状态机 + AI 协同**：
   - **`EnemyMotTransIndividualScaleTrack` `[B]`**：按轴向动态缩放根位移，配合上述 3 条轨形成完整 4 件套。
   - **FSM `Phase00` `EnemyCalcBlendRatioFromAngle` `[C]`**：复制自 `Move/CombatTurn/Phase00`（`50:28..31`）或 `Attack/DashBite/Phase00`（`50:40..43`）。**关键防呆**：仅对直接按 `_ActionNo` 进入、绕过 `act_9XX` 的连招目标前置 `Phase00`；不要对已走 `act_9XX` 条件预转向的招式再叠加无条件 `Phase00`，否则会出现连续两次 50 帧原地转向的迟钝感。
   - **AI `EnemyTargetLRAngleCheck` / `EnemyTargetLRCheck` 与攻击后防绕背复查 `[C]`/`[B]`**：
     - 自定义单招表基于原版 `em001_act_062.user.2` 克隆：`State 0 -> State 4`（跳过距离检查直进 `EnemyTargetLRAngleCheck`），目标在正面锥内立即出招，在侧后方则先调 `em001_act_014.user`（`Move/CombatTurn`）再出招。
     - 结合 `EnemyTargetLRCheck`（左右方位判定）分派左右不对称侧翼反击，并在长招收尾的连段表中加入攻击后防绕背复查，阻断猎人贴背无限白嫖 `[B]`。

---

## 三、空中 IK、根转向与弹壳消费三大深坑

### 3.1 `retarget-x.mjs` `noFloorClamp` 与纯哈希骨骼查找 `[C]`

1. **空中 IK 地板钳制坑**：
   - `ikTargetsOf` 原先无条件对每一帧执行 `lift = Math.max(0, p.plane - fkC[f][1])`，并对 `p.runs` 内的着地段强行钉死在站立平面 `p.plane (+0.16..+0.17 m)`。
   - 对空中原点动作（脚部自然垂落至 `-3.0..-5.4 m`），该逻辑会把 `L/R_Leg_IK2.y` 强拉至 `+0.16 m`（`max|FK-IK| = 3.23..5.56 m`，实机表现为滞空或后空翻时双腿被折进腹腔）。
   - **必须同时满足三处逻辑 `[C]`**：
     - `pairNoFloorClamp = !!(pair.noFloorClamp || (caseJson.ikAllowAirborneNegative && !(plantRuns.L.length || plantRuns.R.length)))`；
     - 仅在 `!pairNoFloorClamp` 时执行 `lift` 钳制**与** `p.runs` 钉脚循环；
     - 仅在 `r._noFloorClamp` 或 `noPlant && caseJson.ikAllowAirborneNegative` 时将 `ikTargetBelow` 置为 `SKIP`，地面动作的 `ikTargetBelow <= 0.05 m` 硬门禁 100% 保持严格生效；并在 `legIkMatchGu` CCD 结束后同步从新 `worldQ` 重算 `build.ikQ`。
2. **严禁骨骼数组下标回退——必须严格按哈希查找（`x.hash === row.hash`） `[C]`**：
   - `.mot` 轨道行按骨骼名 Murmur3 哈希（`row.hash`）索引，与骨架数组下标无一一对应关系。
   - 所有解算器与门禁均强制写为 `listBones.find((x) => x.hash === row.hash)`；绝不允许写 `?? listBones[row.index]` 之类的下标回退，否则会把 `Cog`/`L_Foot_00`/`L_Leg_IK2` 错读到无关骨骼，制造全绿假象。

### 3.2 Bank 00/01/02/09 混合树（Bank 50）根转向（Root Yaw）陷阱 `[C]`

- **根因**：`rootRotPolicy: "bind"` 会将原版 `±90°`/`±180°` 转向叶节点的 `Root ch1` 全部清零；早期 `GU_CODE_YAW_MAP` 又按源动作键全局写入 `"0:11": +90°`、`"0:12": -90°`，导致 **79 个跨 Bank 00/01/02/09 的混合树槽位**出现系统性转向反转与归零：
  - `0°` 正前锚点（`0:39`、`0:42`、`0:52`、`0:55`、`0:81`）被错误注入 `±90°`——猎人在正前方时 `Move/CombatTurn` (`50:28..31`) 反而**背过身转走 90°**；
  - `±180°` 后向叶节点（`0:54`、`0:57`、`2:66/67`、`9:7/10`、`1:143/145`）残留在 `0°`——猎人在身后时怪物**完全不转身**。
- **强制规范**：
  1. **严禁**在全局 `GU_CODE_YAW_MAP` 中映射 `0:11` / `0:12`；
  2. 所有 Bank 50 消费的 `0°` 锚点显式标 `guCodeYaw: null`，所有 `±90°` / `±180°` 叶节点按槽位显式标定 `guCodeYaw`（`±16384` / `±32768` BAM）与原版对齐的起止帧；
  3. **严禁**不配 `guCodeYaw` 而仅改 `rootRotPolicy: "keep"`（会导致 `Cog` 反向拧麻花）；
  4. 离线门禁必须解码全部转向叶节点 `Root ch1` 积分有符号偏航角，要求与原版偏差 `<= 5.0°`。

### 3.3 宿主控制器弹壳轨匹配与 `EmSpecies` `ShellPacking` 桥接 `[C]`

自定义实体的投射物（火球、三连火球、高能吐息等）同时受制于**两道硬门槛**，缺一即哑火：

1. **第一道：动作剪辑轨类必须匹配宿主控制器类**：
   - `em001_03`（`EmType 769`）挂载于 `em001.Em001_00Character` `[C]`。
   - `snow.shell.Em001_00ShellManager` 仅消费 **`snow.enemy.Em001_00_CreateEmShell000Track`**（`EmShell000_ID`: `FireBall=0`, `ThreeWayFireBall=1`, `HighPowerFireBall=2`, `FlyFireBall=3`, `MU_RapidNapalm_000=4`，RE Engine TDB v71 enum），对霸主专属 **`Em001_07_CreateEmShell035Track`**（`PoisonThorn=7000`，仅属 `Em001_07ShellManager`）完全静默忽略。
   - **修复规范**：
     - 所有自定义火球槽（`2:210`、`2:30009`、`2:30021`、`2:30024`）清除无效 `035` 轨，改从原版 `VAN02:76 t1`（单发 `FireBall`）或 `VAN09:19 t1..t3`（三向 `ThreeWayFireBall`）嫁接 `Em001_00_CreateEmShell000Track` 并清零 `_TiredCreateDisable = 0`；
     - 所有共享吐息槽（`2:76/81/86/87/88/89`、`9:19`、`9:31`、`100:139`）必须同步拉长 `clip0.frames` 并将发射帧重定时到实际伸头张口喷吐帧（同时覆盖载荷共享对 `[76,81]`、`[86,88]`、`[87,89]`！），清零 `_TiredCreateDisable = 0`。
2. **第二道：`EmSpecies` `ShellPacking` 运行期桥接（见 [gu_deviant_gimmicks.lua](../../lua/gu_deviant_gimmicks.lua)）**：
   - 宿主实体编码 `EmType = (variant << 8) | genus`，高字节同时作为 `snow.enemy.EnemyDef.EmSpecies`。
   - 零售 `shellmanager.scn.20` 的 `EnemyShellManagerBase<T>.ShellPacking` 仅对 `EmSpecies` **`0 / 1 / 2 / 5 / 7 / 8`**（原种/亚种/稀少种/原种2/霸主/怪异克服）配置了弹壳预制体槽；自定义实体的 `variant = 3`（`769` `em001_03`）与 `variant = 4`（`10xx`）均无对应 `ShellPacking`。
   - 必须保持运行期 `EmSpecies` 桥接（将 `get_EnemySpecies()` 返回值及 `Em*ShellManager` 含 `EmSpecies` 参数的调用由 `3 / 4` 重映射至源物种 `0`），否则即使剪辑轨类型与帧号 100% 正确，所有火球仍会在 `ShellManager` 层返回 `NULL`。

---

## 四、历史盲区复盘与强制离线门禁

### 4.1 曾命中过的四大系统性失效模式复盘 `[C]`

| 失效模式 | 实机表现 | 真实根因 | 旧离线检查为何漏报 | 固化防线 |
|---|---|---|---|---|
| **1. 空翻黏地与空中折腿** | `2:30011` 原地蹲沙取消；`100:142` / `1:37` 双腿折进胸腹 | ① `4:49` 仅起跳蓄力段被单段绑定到 `act_911`；② `retarget-x.mjs` `ikTargetsOf` 与 `p.runs` 无条件将空中脚掌钳制到 `+0.16 m` | 旧门禁只查固定白名单槽位，不查全 AI 可达链；且 `ikTargetBelow` 强迫空中槽被钳制才能过检 | 多段链 `4:49->4:50->4:7` + `noFloorClamp` 双分支豁免 + `A1..A5` |
| **2. 空中坐标错配与起降断层** | `1:33->1:34` 瞬跌 `-4.78 m` 入地；`9:2->9:3` 跌 `-3.06 m`；`100:141` 飞高 `+5.1 m` | `rootPolicy: "gu-only"` + `rootOriginZero: true` 抹平了原版起降 `Root.y` 转移，且地面原点与空中原点配对混用 | 旧几何门禁未按起飞/滞空/落地分类校验 `Root.y` 转移量与相邻阶段 `|ΔCogY|` | 按 `GND/FLY/TO/LAND` 四类标定 `rootPolicy: "host-absolute"` 与 `cogYOffset` + `A4_SEAM_CONTINUITY` |
| **3. 全线火球哑火与喷吐错帧** | 自定义火球零发射；共享火球在缩头或收招时吐出 | 自定义槽误嫁 `Em001_07_CreateEmShell035Track`；共享槽 `clip0.frames` 未同步拉长且漏掉载荷共享对 `[81,88,89]`；自定义 `EmSpecies=3/4` 缺 `ShellPacking` | 旧校验仅检查 `/CreateEmShell\d+Track$/` 正则存在，未按宿主控制器限定 `000Track`，未校验张口帧与 `_TiredCreateDisable` | 强制 `Em001_00_CreateEmShell000Track` + `clip0.frames` & 共享对同步 + `EmSpecies` `3/4 -> 0` 桥接 |
| **4. 21 连击全挥空（零追踪）** | 连续 9 招不转身、正前方反而转走 90°、身后转 0° | Layer 0 79 个 Bank 50 转向叶偏航反转/归零；Layer 1 自定义槽 0 条转向轨（且旧 `clip-edit` 将 `f64` 误显为 `0`）；Layer 2 `act_904..927` 无角度检查桩 | 旧门禁未查 `act_9XX` 是否含 `AngleCheck`/`CombatTurn` | 79 槽有符号偏航回归门 + `f64` 原始读数 + `act_062` 模板 + `A6` 追踪轨覆盖门 |

### 4.2 全 AI 图可达性与姿态连续性门禁 `[C]`

为彻底消灭“白名单漏网 + 单槽假绿”，全图可达门禁实现**零白名单盲区的全图遍历与运动学硬断言**：

1. **全图 BFS 可达遍历**：从全部地面 `mode*` 入口出发，递归追踪所有 `ActionTableData`（`_Category 0 -> act`, `1 -> combo`）、`outerUd`、`rszUd`（含 `EnemyTargetLRCheck` / `EnemyTargetLRAngleCheck` 子引用）与内联字串，收集每一个实际可达的 `_ActionNo >= 20000`，并用 `FORBIDDEN_GROUND_TABLE` 拦截禁入地面池的空中表。
2. **状态机顺序解析**：经 `Attack/ActNoSwitchState` 解析至每个 `Attack/Gu*` 的有序 `Phase00..PhaseNN`，跟踪继承的 `EnemyStanceSet.stance_param`、还原真实 `(bank, slot)`、识别 Bank 50 预转向段，并零容忍拦截 4 类禁用 FSM 动作（`FORBIDDEN_FSM_ACTION`）。
3. **纯哈希全帧 FK 与八大核心断言**：严格按 `x.hash === row.hash` 解码每段全部帧，执行：
   - **`A1_GROUNDED_ENTRY`**：首非转向段必须 `stance === 0`、`startCogY in [1.80, 3.80]`、`startFootY in [-0.15, 1.20]`；
   - **`A2_GROUNDED_EXIT`**：末非转向段必须 `stance === 0`、`endCogY in [1.80, 3.80]`、`endFootY in [-0.25, 1.00]`；
   - **`A3_GROUND_POSTURE`**：地面 `stance === 0` 阶段必须 `invertedFrames === 0`（无倒立）、`minCogY >= 1.30`、`minFootY >= -0.45`；自含空中翻滚槽位（已烘焙本地 `CogY 2.40..5.00 m` 且 `Root Y = 0`）豁免倒立与脚底阈值，但仍强制受 `minCogY >= 1.30` 与 `A5` 约束；
   - **`A4_SEAM_CONTINUITY` + `A7_WORLD_Y_CONTINUITY`**：除本地 `|ΔCogY| <= 1.25 m` 外，按 RE Engine `EnemyStanceSet(1)` 附加 `~+4.5 m` 飞行高度计入世界高度 `worldY = CogY + (stance === 1 ? 4.5 : 0)`，严禁 `|ΔworldY| > 1.25 m`（彻底杜绝已烘焙空中 `CogY` 叠加 `stance: 1` 导致的单帧 `±4.5 m` 双倍高度瞬移）；
   - **`A5_AIR_IK_CLAMP`**：对全部 `stance === 1` **以及** `SELF_CONTAINED_AIR_FLIPS` 阶段强制要求 `maxIkFkDiff <= 0.08 m`；
   - **`A6_REFRESH_TRACK`**：断言指定重点槽位在 `clip 0` 有效帧窗内存在激活的 `EnemyRefreshTargetPosTrack`；
   - **`A8_FORBID_DYNAMIC_HOMING`**：对地面可达招式与全部历史位移槽位（14 槽）强制 `EnemyDynamicHomingDistPosAddTrack == 0`——在驻足动作上嫁接 `DynamicHoming` 会拖着双脚横向滑冰；
   - **`A8_TAILSPIN_TIMING`**：对共享载荷的 180° 甩尾四槽（`2:51`/`52`/`53`/`54`）强制 `motFrames <= 125`、`clip0.frames <= 125` 且全部 `EnemyHitAttackTrack` 窗落在实测 `Tail_06` 峰值甩尾区间 `[18..80]`（当前 `[24..64]`，`60–71 m/s`），防慢动作回潮及裁帧后判定窗滞留收招段。
4. **必须配套负控验证（见 [09-evidence-discipline.md](09-evidence-discipline.md)）**：每次启用或升级门禁后，必须对已知缺陷基线跑一遍**必败负控**，确认门禁非零抛出对应规则号后再放行正控构建。

### 4.3 飞龙类青电主 `em081_04` 新增跨实体复用铁律 `[C]`

1. **飞行态 `stance_param = 1` 零双倍抬升 + `rootOriginZero: true`**：
   - 宿主引擎在 `EnemyStanceSet(stance_param = 1)` 下已自动将实体原点抬至悬停高度，原版飞行攻击均以 `worldRootY = 0`、`worldCogY ∈ [-0.5..+1.3 m]` 制作；因此对 `stance = 1` 飞行攻击**严禁**叠加 `+4 m` `cogYOffset`（会二次抬升至 8–9 m 彻底打空）。
   - 若某动作库骨架含非零 `bindRootT.y`（如 `+0.547 m`），重定向自定义槽时必须显式传 `rootOriginZero: true`。
2. **飞行 AI 预转向与起降生命周期闭环（`E1b_FLIGHT_LIFECYCLE`）**：
   - 飞行模式（如 `mode811..818`）的攻击表严禁克隆含地面 `ActionSetMove(5014)`（内置 `StanceSet(0)`）的地面表；必须克隆原版飞行转向表（如 `em081_act_074.user.2` -> `ActionSetFly(5006)` `FlyCombatTurn`）。
   - 飞行模式必须可达专属降落表（`ActionSetFly(5003)` `Fly/Landing`），地面模式必须可达起飞表，形成起降闭环防永久滞空死锁。
3. **镜像空袭根位移显式开关（`retarget-x.mjs` `mirrorX: true`）**：
   - 当左/右镜像空袭在源中仅共享单侧根位移片段（如 `9:17` 复用 `9:98` 的 `-6.35 m` 横移）时，在 `pair.guRootMotion` 传 `mirrorX: true`，保持逐厘米对称（`+6.35 m` vs `-6.35 m`）且零污染非镜像槽位。
4. **洁净极简供体 + 多波次 `_HitIdGroup` 解冲突 + 组去重 RCOL 放大**：
   - 新增自定义槽优先克隆仅含 `Root + 单 AttackTrack` 的极简原版槽，杜绝继承幽灵 `180°` 转向与 `_RSID = -1` 弹壳；
   - 同一槽内多波次判定与多发弹壳必须按波分配互异 `_HitIdGroup`（`Group00 / Group01 / Group02 / Group03`），防止后段被引擎命中去重表吞段；
   - RCOL 攻击碰撞半径放大必须按 `group` 去重（防共享组复利膨胀），并设硬上限（`<= 2.80 m`）。
5. **跨实体分级门禁与 Lua 独立 VM 单测**：
   - 通用确定性底座门禁 `deviant-universal-gate.mjs`（`U1..U7`：`motsim`、判定窗 `>= 18f`、`RefreshTargetPos @ f0`、安全前摇转向、`_TiredCreateDisable = 0`、`userdata-halves` 100%）；
   - 专项全图门禁 `em081-reach-gate.mjs`（`E0..E9 + E1b`，含 20 槽转向解扭、飞行起降闭环与离线 Lua 5.3 VM 单测）。

### 4.4 标准离线复核命令示例

```bash
node <workspace>/tools/newem/build-em001-l5-v2.mjs --verify
# 期望：SHA-256、7/7 motlist motsim 0 errors、41/41 非零剪辑块、弹壳/转向/几何滑移门禁全绿，exit 0

node <workspace>/tools/newem/em081-reach-gate.mjs --tree <staging-tree>/em081-boltreaver
# 期望：E0..E9 + E1b 全部 PASS（0 失败）且 exit 0

node tools/audit-lua-hooks.mjs lua/
# 期望：AUDIT PASS: 0 issues across 17 Lua file(s) (engine=lua53-ast)
```
