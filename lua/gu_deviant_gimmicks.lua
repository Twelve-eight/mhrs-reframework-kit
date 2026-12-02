--[[ gu_deviant_gimmicks.lua - Authentic GU Deviant Combat Mechanics (L4.2, Offline-verified SDK signatures).

Primary-source citations (RE Engine TDB v71 & RSZ metadata):
  - EmTypes (formula base + variant*256):
      769  = em001_03 Dreadqueen Rathian   (EmType001_00 = 1,  variant 3)
      1026 = em002_04 Dreadking Rathalos   (EmType002_00 = 2,  variant 4)
      1044 = em020_04 Rustrazor Ceanataur  (EmType020_00 = 20, variant 4)
      1056 = em032_04 Grimclaw Tigrex      (EmType032_00 = 32, variant 4)
      1061 = em037_04 Silverwind Nargacuga (EmType037_00 = 37, variant 4)
      (1081 = em057_04 Thunderlord & 1105 = em081_04 Boltreaver live in dedicated controllers)
  - ConditionDamageType (TDB enum):
      Flash = 3, Blast = 5, FallTrap = 12, ShockTrap = 13
  - DebuffType (TDB enum):
      None = 0, Fire = 1, Thunder = 2, Water = 3, Poison = 8, NoxiousPoison = 9,
      Bomb = 10 (Blastblight), DefenceDown = 15, Bleeding = 22
  - AttackElement (TDB enum):
      None = 0, Fire = 1, Thunder = 2, Water = 3
  - EnemyMotSpeedType (TDB enum):
      UniqueEnergy = 5
  - Part groups from RSZ datatunes (verified from deployed *_datatune.user.2 [C]):
      em001_03_datatune.user.2: EnemyPartsBreakData[0]=g0(Head), [1]=g1(Back), [2]=g2(Wing L), [3]=g3(Wing R), [4]=g6(Stage-1 Tail Break);
                                EnemyPartsLossData[0]._PartsGroup = 6 (Stage-2 Tail Sever)
      em002_04_datatune.user.2: EnemyPartsBreakData[0]=g0(Back), [1]=g1(Wing L), [2]=g2(Wing R), [3]=g6(Head);
                                EnemyPartsLossData[0]._PartsGroup = 7 (Tail Sever)
      em020_04_datatune.user.2: EnemyPartsBreakData _PartsGroup = 2, 8, 9 (Shell), 5, 6 (Claw)
      em032_04_datatune.user.2: EnemyPartsBreakData _PartsGroup = 0 (Head), 2, 3 (Claw)
  - SDK / TDB v71 methods (types_20261125_043517.json & mhrise-image.bin [C]):
      snow.enemy.EnemyManager: getBossEnemyCount(), getBossEnemy(System.Int32)
      snow.enemy.EnemyCharacterBase:
        get_EnemyType(), getPartsBreakLevels(),
        getMeatAdjustValue(snow.enemy.EnemyDef.Meat, snow.enemy.EnemyDef.MeatAttr, snow.enemy.EnemyDef.PartsGroup) [RVA 0x1374100],
        requestEffect(System.UInt32, System.UInt32, via.vec3, via.Quaternion) [RVA 0x13f82e0],
        setEffectScale(via.effect.script.CreatedEffectContainer, System.Single),
        onRestrictActivateConditionDamage(snow.enemy.EnemyDef.ConditionDamageType),
        offRestrictActivateConditionDamage(snow.enemy.EnemyDef.ConditionDamageType),
        setPartsLossBase(snow.enemy.EnemyDef.PartsGroup, System.Boolean),
        isAngerLead(), getMotionBankID_Layer(System.Int32), getMotionID_Layer(System.Int32),
        setEnemyMotSpeed(snow.enemy.EnemyDef.EnemyMotSpeedType, System.Single),
        resetEnemyMotSpeed(snow.enemy.EnemyDef.EnemyMotSpeedType)
      snow.enemy.EnemyMeatData:
        getMeatValue(meatSlot, meatGroupIndex, attr) [RVA 0x1156d50, built-in _MeatGroupInfo.Count bounds check]
      snow.enemy.Em001_00_CreateEmShell000Track / Em001_07_CreateEmShell035Track:
        createShell(snow.enemy.EnemyCreateShellTrack.ShellCreateInfo)
      snow.player.PlayerQuestBase:
        checkCalcDamage_DamageSide(snow.DamageReceiver.HitInfo) [live-proven in gu_sb_hit_probe.lua & gu_dmg_probe.lua]
  - AttackRSData fields (BaseHitAttackRSData RSZ metadata):
      <Damage>k__BackingField / _BaseDamage (S32), _Power (U8),
      <AttackElement>k__BackingField / _BaseAttackElement (S32),
      <AttackElementValue>k__BackingField / _BaseAttackElementValue (U8),
      <DebuffType>k__BackingField / _BaseDebuffType (S32),
      <DebuffValue>k__BackingField / _BaseDebuffValue (U8),
      <DebuffSec>k__BackingField / _BaseDebuffSec (F32),
      <DebuffType2>k__BackingField / _BaseDebuffType2 (S32),
      <DebuffValue2>k__BackingField / _BaseDebuffValue2 (U8),
      <DebuffSec2>k__BackingField / _BaseDebuffSec2 (F32)

Safety discipline:
  - Every hook body is pcall-wrapped with automatic self-disable after 5 errors.
  - Zero hot base-class per-frame hooks; boss state polling runs at 2 Hz (every 0.5 s).
  - Pure combat-mechanic script: zero input automation, zero auto-warp, zero force-action.
]]

local TAG = "[gu_deviant_gimmicks]"
local LOG_PATH = "gu_deviant_gimmicks/state.json"

local EMTYPE_DREADQUEEN  = 769   -- em001_03
local EMTYPE_DREADKING   = 1026  -- em002_04
local EMTYPE_RUSTRAZOR   = 1044  -- em020_04
local EMTYPE_GRIMCLAW    = 1056  -- em032_04
local EMTYPE_SILVERWIND  = 1061  -- em037_04
local EMTYPE_THUNDERLORD = 1081  -- em057_04 (dedicated controller: gu_em057_04_truecharge.lua)
local EMTYPE_BOLTREAVER  = 1105  -- em081_04 (dedicated controller: gu_em081_04_overcharge.lua)

local COND_FLASH     = 3
local COND_FALL_TRAP = 12

local DEBUFF_NONE           = 0
local DEBUFF_FIRE           = 1
local DEBUFF_THUNDER        = 2
local DEBUFF_WATER          = 3
local DEBUFF_POISON         = 8
local DEBUFF_NOXIOUS_POISON = 9
local DEBUFF_BOMB           = 10
local DEBUFF_DEFENCE_DOWN   = 15
local DEBUFF_BLEED          = 22

local ELEM_NONE  = 0
local ELEM_FIRE  = 1
local ELEM_WATER = 3

local MOT_SPEED_UNIQUE_ENERGY = 5 -- EnemyMotSpeedType.UniqueEnergy (Enums_Internal.hpp:45769)

local EM001_HEAD_BREAK_IDX = 0          -- em001_03_datatune.user.2 EnemyPartsBreakData[0] (_PartsGroup=0, Head -> meatSlot 0 L1)
local EM001_BACK_BREAK_IDX = 1          -- em001_03_datatune.user.2 EnemyPartsBreakData[1] (_PartsGroup=1, Back -> meatSlot 3 L1)
local EM001_WING_BREAK_IDX_L = 2        -- em001_03_datatune.user.2 EnemyPartsBreakData[2] (_PartsGroup=2)
local EM001_WING_BREAK_IDX_R = 3        -- em001_03_datatune.user.2 EnemyPartsBreakData[3] (_PartsGroup=3)
local EM001_TAIL_BREAK_IDX = 4          -- em001_03_datatune.user.2 EnemyPartsBreakData[4] (_PartsGroup=6, Stage-1 Tail Break -> meatSlot 6/7 L1 + Poison downgrade)
local EM001_TAIL_BREAK_SPARSE_IDX = 6   -- sparse _PartsGroup=6 fallback when getPartsBreakLevels() len > 6
local EM001_TAIL_PARTS_GROUP = 6        -- em001_03_datatune.user.2 EnemyPartsLossData[0] (_PartsGroup=6, Stage-2 Tail Sever)
local EM_ACT_CATEGORY_ATTACK = 4        -- snow.enemy.EnemyDef.EmActCategory.Attack (Enums_Internal.hpp:61538, ActReg:108)
local SKILL_BLIGHT_RESISTANCE = 72      -- Pl_EquipSkill_071 = 72 (0x48, mhrise-image.bin getDamageElementDebuffTime @ 0x1e69c60)
local SKILL_POISON_RESISTANCE = 73      -- Pl_EquipSkill_072 = 73 (playerskill_name.msg.539100710 entry 73: Poison Resistance)
local ITEM_ANTIDOTE = 68157453          -- I_Normal_0013 (ItemId.txt, gu_em079_04_nightcloak.selftest.mjs:334)
local ITEM_HERBAL_MEDICINE = 68157915   -- I_Normal_0475 (ItemId.txt, gu_em079_04_nightcloak.lua:74)
local ITEM_HERBAL_POWDER = 68157916     -- I_Normal_0476 (ItemId.txt, gu_em079_04_nightcloak.lua:75)
local EM002_BACK_BREAK_IDX = 0          -- em002_04_datatune.user.2 EnemyPartsBreakData[0] (_PartsGroup=0, Back -> meatSlot 2 L1 38/38/45 WEX!)
local EM002_WING_BREAK_IDX_L = 1        -- em002_04_datatune.user.2 EnemyPartsBreakData[1] (_PartsGroup=1)
local EM002_WING_BREAK_IDX_R = 2        -- em002_04_datatune.user.2 EnemyPartsBreakData[2] (_PartsGroup=2)
local EM002_HEAD_BREAK_IDX = 3          -- em002_04_datatune.user.2 EnemyPartsBreakData[3] (_PartsGroup=6, Head -> meatSlot 0 L1 55/50/35)
local EM002_HEAD_BREAK_SPARSE_IDX = 6   -- sparse _PartsGroup=6 fallback when getPartsBreakLevels() len > 6
local EM002_TAIL_PARTS_GROUP = 7        -- em002_04_datatune.user.2 EnemyPartsLossData[0] (_PartsGroup=7)
-- Verified EPVS container/element IDs from epvc/epvs_0004_em001_03 & epvc/epvs_0004_em002_04 [C]
local DQ_CLOUD_EFX_CID = 250
local DQ_CLOUD_EFX_EID = 35             -- epvs_em001_03 250-35: efd_0004_em001_07_0011.efx (purple poison thorn/mist)
local DK_ROCK_EFX_CID  = 250
local DK_ROCK_RING_EID = 602            -- epvs_em002_04 250-602: efd_0004_em002_07_0103.efx (blackflame warning ring)
local DK_ROCK_CORE_EID = 510            -- epvs_em002_04 250-510: efd_0004_em002_07_0021.efx (molten blackflame core)
local DK_ROCK_BOOM_EID = 601            -- epvs_em002_04 250-601: efd_0004_em002_07_0101.efx (blackflame nuke explosion)
local MEAT_STACK_MAX_DEPTH = 8
local DK_SHELL_TOKENS = {
    "百竜必殺技", "高出力", "回り込み放射", "チャージ噛みつき", "大技の予兆",
    "火球", "爆発", "バーナー", "ブレス", "炎幕", "fireball",
}
local DK_HEAVY_BLACKFLAME_TOKENS = {
    "百竜必殺技", "高出力", "回り込み放射", "大技の予兆", "チャージ噛みつき",
    "火球着弾爆発", "爆発", "炎幕",
}
local DK_TAIL_TOKENS = {
    "尻尾", "尾", "tail", "tailsweep", "tail_sweep",
}
local EM020_SHELL_BREAK_IDXS = { 2, 8, 9 }       -- sparse _PartsGroup-indexed fallback
local EM020_SHELL_BREAK_DENSE_IDXS = { 0, 3, 4 } -- dense EnemyPartsBreakData[0..4] (g2, g8, g9; excludes Claw L[1] & Claw R[2])
local EM032_CLAW_BREAK_IDX_L = 2       -- sparse _PartsGroup-indexed fallback (_PartsGroup=2)
local EM032_CLAW_BREAK_IDX_R = 3       -- sparse _PartsGroup-indexed fallback (_PartsGroup=3)
local EM032_CLAW_BREAK_DENSE_IDX_L = 1 -- dense em032_04_datatune.user.2 EnemyPartsBreakData[1] (Claw L g2)
local EM032_CLAW_BREAK_DENSE_IDX_R = 2 -- dense em032_04_datatune.user.2 EnemyPartsBreakData[2] (Claw R g3)

-- Active L5-v3 Bank 05 slot allowlists (defaults; optionally overridden at startup by gu_newem/slot_roles.json)
local EM032_ACTIVE_SLOTS = {
    [32801] = true, [32802] = true, [32803] = true, [32804] = true,
    [32805] = true, [32806] = true, [32807] = true, [32808] = true,
    [32809] = true, [32810] = true, [32811] = true, [32812] = true,
    [32813] = true, [32815] = true, [32816] = true, [32818] = true,
}
local RUSTRAZOR_WATER_MOTS = { [30004] = true, [30005] = true }
local RUSTRAZOR_BLADE_MOTS = {
    [30001] = true, [30002] = true, [30003] = true, [30006] = true,
    [30007] = true, [30008] = true, [30009] = true, [30010] = true,
    [30011] = true, [30012] = true, [30014] = true,
}
local RUSTRAZOR_GLAVENUS_TRIGGER_MOTS = { [30001] = true, [30002] = true }
local EM032_ROAR_SLOTS = { ["8:127"] = true }
-- Dreadking (1026) tail-sever fire-tail weakening slots (default GU 9:1 = 5:30010; remappable via slot_roles.json)
local DK_TAIL_WEAKEN_SLOTS = {
    ["5:30010"] = true,
}

-- Dreadqueen (769) authentic MHGU lingering poison cloud spawn windows (tail whip / somersault / tail-drag only, strictly frame >= min_f > 0).
-- Fictional wind/roar detonation has been completely removed (disproved by MHGU ARM32 0xd11c98 [C]).
local DQ_POISON_CLOUD_SLOTS = {
    ["2:51"]    = { min_f = 50, max_f = 130 },
    ["2:53"]    = { min_f = 50, max_f = 130 },
    ["2:215"]   = { min_f = 15, max_f = 45 },
    ["2:218"]   = { min_f = 12, max_f = 36 },
    ["2:30016"] = { min_f = 45, max_f = 160 },
    ["2:30019"] = { min_f = 35, max_f = 140 },
    ["9:95"]    = { min_f = 35, max_f = 150 },
    ["9:209"]   = { min_f = 60, max_f = 220 },
}
-- Dreadking (1026) G-rank 5:30009 staggered -45/0/+35 deg triangle blackflame lava rocks (f118/f170/f232 -> near-simultaneous detonation)
local DK_TRIPLE_ROCK_BANK = 5
local DK_TRIPLE_ROCK_MOT  = 30009
local DK_TRIPLE_ROCK_STAGES = {
    { idx = 1, min_f = 114, max_f = 165, angle_deg = -45.0, dist = 10.5, fuse = 4.8, blast_r = 9.5,  tag = "triple_L(-45)" },
    { idx = 2, min_f = 166, max_f = 227, angle_deg =   0.0, dist = 12.5, fuse = 3.9, blast_r = 11.0, tag = "triple_C(0)" },
    { idx = 3, min_f = 228, max_f = 280, angle_deg =  35.0, dist = 10.5, fuse = 2.9, blast_r = 9.5,  tag = "triple_R(+35)" },
}
-- Dreadking (1026) single delayed blackflame lava rock motions (ttl=4.2s)
local DK_SINGLE_ROCK_SLOTS = {
    ["5:30011"] = { min_f = 8,  max_f = 32,  angle_deg = 0.0, dist = 11.0, fuse = 4.2, blast_r = 10.0, aerial = true, tag = "single_takeoff" },
    ["5:30012"] = { min_f = 62, max_f = 110, angle_deg = 0.0, dist = 12.0, fuse = 4.2, blast_r = 10.0, aerial = true, tag = "single_airbreath" },
}
local SLOT_ROLES_LOADED_FROM_FILE = false

local function is_lua_array(raw)
    if type(raw) ~= "table" then return false end
    local n = #raw
    if n == 0 then return false end
    local total = 0
    for k, v in pairs(raw) do
        total = total + 1
        if type(k) ~= "number" or k < 1 or k > n or math.floor(k) ~= k then
            return false
        end
        if type(v) == "boolean" then
            return false
        end
    end
    return total == n
end

local function parse_slot_key_set(raw)
    if type(raw) ~= "table" then return nil end
    local out = {}
    local count = 0
    if is_lua_array(raw) then
        for _, v in ipairs(raw) do
            if type(v) == "string" and v:match("^%d+:%d+$") then
                out[v] = true
                count = count + 1
            end
        end
    else
        for k, v in pairs(raw) do
            if v == true and type(k) == "string" and k:match("^%d+:%d+$") then
                out[k] = true
                count = count + 1
            end
        end
    end
    if count > 0 then return out end
    return nil
end

local function parse_mot_id_set(raw)
    if type(raw) ~= "table" then return nil end
    local out = {}
    local count = 0
    if is_lua_array(raw) then
        for _, v in ipairs(raw) do
            if type(v) == "string" and v:match("^%d+:%d+$") then
                out[v] = true
                count = count + 1
            else
                local n = tonumber(v)
                if n ~= nil and math.floor(n) == n then
                    out[n] = true
                    count = count + 1
                end
            end
        end
    else
        for k, v in pairs(raw) do
            if v == true then
                if type(k) == "string" and k:match("^%d+:%d+$") then
                    out[k] = true
                    count = count + 1
                else
                    local n = tonumber(k)
                    if n ~= nil and math.floor(n) == n then
                        out[n] = true
                        count = count + 1
                    end
                end
            end
        end
    end
    if count > 0 then return out end
    return nil
end

local function match_bank_mot(set, bank, mot, default_bank)
    if set == nil or bank == nil or mot == nil then return false end
    if set[tostring(bank) .. ":" .. tostring(mot)] == true then return true end
    if bank == default_bank and set[mot] == true then return true end
    return false
end

local function load_slot_roles()
    if not (json and type(json.load_file) == "function") then
        return false
    end
    local ok, tbl = pcall(json.load_file, "gu_newem/slot_roles.json")
    if not ok or type(tbl) ~= "table" then
        return false
    end
    local applied = false
    local dk_tail = parse_slot_key_set(tbl.DK_TAIL_WEAKEN_SLOTS or tbl.dk_tail_weaken_slots)
    if dk_tail ~= nil then
        DK_TAIL_WEAKEN_SLOTS = dk_tail
        applied = true
    end
    local rr_water = parse_mot_id_set(tbl.RUSTRAZOR_WATER_MOTS or tbl.rustrazor_water_mots)
    if rr_water ~= nil then
        RUSTRAZOR_WATER_MOTS = rr_water
        applied = true
    end
    local rr_blade = parse_mot_id_set(tbl.RUSTRAZOR_BLADE_MOTS or tbl.rustrazor_blade_mots)
    if rr_blade ~= nil then
        RUSTRAZOR_BLADE_MOTS = rr_blade
        applied = true
    end
    local rr_trig = parse_mot_id_set(tbl.RUSTRAZOR_GLAVENUS_TRIGGER_MOTS or tbl.rustrazor_glavenus_trigger_mots)
    if rr_trig ~= nil then
        RUSTRAZOR_GLAVENUS_TRIGGER_MOTS = rr_trig
        applied = true
    elseif rr_blade ~= nil then
        local synced = {}
        local sc = 0
        for k, v in pairs(RUSTRAZOR_GLAVENUS_TRIGGER_MOTS) do
            if v == true and (rr_blade[k] == true or rr_blade["5:" .. tostring(k)] == true) then
                synced[k] = true
                sc = sc + 1
            end
        end
        RUSTRAZOR_GLAVENUS_TRIGGER_MOTS = (sc > 0) and synced or rr_blade
    end
    local dq_cloud = parse_slot_key_set(tbl.DQ_POISON_CLOUD_SLOTS or tbl.dq_poison_cloud_slots)
    if dq_cloud ~= nil then
        local next_clouds = {}
        for k in pairs(dq_cloud) do
            next_clouds[k] = DQ_POISON_CLOUD_SLOTS[k] or { min_f = 20, max_f = 180 }
        end
        DQ_POISON_CLOUD_SLOTS = next_clouds
        applied = true
    end
    local gc_active = parse_mot_id_set(tbl.EM032_ACTIVE_SLOTS or tbl.em032_active_slots)
    if gc_active ~= nil then
        EM032_ACTIVE_SLOTS = gc_active
        applied = true
    end
    local gc_roar = parse_slot_key_set(tbl.EM032_ROAR_SLOTS or tbl.em032_roar_slots)
    if gc_roar ~= nil then
        EM032_ROAR_SLOTS = gc_roar
        applied = true
    end
    SLOT_ROLES_LOADED_FROM_FILE = applied
    return applied
end

load_slot_roles()
-- Dreadqueen (769) legal em001_03 FSM ground-attack reroutes for pure poison-scatter moves after Stage-2 tail sever
local DQ_SCATTER_REROUTE_TAIL_CUT = {
    [20017] = 20023, -- GuDread2306_GU -> GuDread_4_16_Breath (3-Way Fireball)
    [5002]  = 20023, -- legacy GuDread2306 -> GuDread_4_16_Breath
    [20034] = 20037, -- GuDread_254_PoisonRun -> GuDread_7_19_DashLunge
    [20040] = 20020, -- GuDread_252_SuperSomersault -> GuDread_4_8_HeavyBite (HighPowerFireBall)
}

local CONFIG = {
    enabled = true,
    meat_layer_override = true,
    newem_shell_species_bridge = true,
    dreadqueen_tail_sever = true,
    dreadqueen_deadly_poison = true,
    dreadqueen_highpower_fireball = true,
    dreadqueen_wing_flash = true,
    dreadqueen_poison_crystals = true,
    dreadqueen_poison_res_lv3_downgrade = true,
    dreadqueen_antidote_two_step = false, -- MHGU authentic: 1 Antidote cures Deadly Poison; 2-step is optional hardcore override
    dreadqueen_action_reroute = false,    -- default OFF: avoids overriding native em001_03 AI FSM ActionNos unless explicitly opted in
    dq_mesh_breath = true,                -- verified MDF2 shader params, skips ^eye, pause-safe snapshot restore
    dreadqueen_enraged_glow = true,       -- alias synced with dq_mesh_breath
    dq_crystal_aura_radius = 3.25,        -- MHGU unbroken tail poison smoke cloud radius (3.25 m)
    dq_crystal_broken_radius = 2.20,      -- MHGU Stage-1 tail-broken shrunk poison smoke cloud radius (2.20 m)
    dq_crystal_ttl_sec = 7.5,             -- MHGU lingering poison cloud lifetime (450f = 7.50 s)
    dq_crystal_pulse_sec = 1.0,           -- MHGU poison cloud pulse interval (1.0 s)
    dq_crystal_cap = 2,                   -- MHGU cap = 2 FIFO (newest evicts oldest)
    dreadking_wing_flash = true,
    dreadking_nuke_threat = true,
    dreadking_head_blackflame = true,
    dreadking_tail_weaken = true,
    dreadking_blackflame_rocks = true,
    dk_rock_cap = 3,                      -- cap = 3 FIFO (supports G-rank 5:30009 -45/0/+35 triangle)
    dk_rock_single_ttl_sec = 4.2,         -- 5:30011 / 5:30012 single delayed blackflame lava rock fuse
    dk_rock_cooldown_sec = 8.0,           -- anti-spam cooldown between single rock casts
    dk_rock_triple_cooldown_sec = 12.0,   -- anti-spam cooldown between 5:30009 triple casts
    dk_mesh_breath = true,                -- Dreadking enraged obsidian/crimson rim & emissive breath glow (skips ^eye)
    dreadking_hud_notify = true,
    silverwind_calm_pitfall = true,
    silverwind_enraged_scale = true,
    grimclaw_steam_pressure = true,
    gc_mesh_glow = false,                 -- default OFF: prevents unconditional runtime shader alpha override on Grimclaw
    rustrazor_dual_shell = true,
    poll_interval_sec = 0.5,
    rustrazor_phase_sec = 45.0,
}

local STATE = {
    config = CONFIG,
    meat_layer_overrides = 0,
    slot_roles = {
        loaded_from_file = SLOT_ROLES_LOADED_FROM_FILE,
        dk_tail_weaken_slots = DK_TAIL_WEAKEN_SLOTS,
        rustrazor_water_mots = RUSTRAZOR_WATER_MOTS,
        rustrazor_blade_mots = RUSTRAZOR_BLADE_MOTS,
        rustrazor_glavenus_trigger_mots = RUSTRAZOR_GLAVENUS_TRIGGER_MOTS,
        dq_poison_cloud_slots = DQ_POISON_CLOUD_SLOTS,
        em032_active_slots = EM032_ACTIVE_SLOTS,
        em032_roar_slots = EM032_ROAR_SLOTS,
    },
    enemies = {},
    species_present = {},
    dreadqueen_tail_severed_any = false,
    dreadking_tail_severed_any = false,
    dk_hud_notice = {
        msg = "",
        expires_t = 0.0,
        tag = "",
    },
    dk_notices_sent = 0,
    dk_rocks = {},
    dk_rock_next_id = 0,
    dk_rock_last_tick_t = 0,
    dk_rock_last_hit_t = -10.0,
    dq_deadly_poison = {
        armed = false,
        active = false,
        tier = 0,
        arm_t = 0,
        last_written = nil,
        dir = 0,
        interval_est = 0,
        pending_res_lv3_sec = nil,
        pending_res_lv3_t = 0,
        antidote_step_dur = nil,
        antidote_step_t = 0,
        -- Default 1.0 = seconds (matching AttackRSData._BaseDebuffSec).
        -- Runtime auto-calibration in tick_dq_deadly_poison upgrades dur_scale to 60.0 if native _PoisonDurationTimer > 120.
        dur_scale = 1.0,
        unit_calibrated = false,
        mp_note = "master-player authoritative; remote clients need local script install for 2.5x timer & Poison Res Lv3 parity",
    },
    dq_crystals = {},
    dq_crystal_next_id = 0,
    dq_crystal_aura = {
        in_aura = false,
        buildup = 0.0,
        active_tier = 0,
        nearest_dist = nil,
        last_tick_t = 0,
    },
    species_bridge = {
        getter_hooked = false,
        mgr_methods_hooked = 0,
        scope = "none",
        getter_overrides = 0,
        mgr_arg_overrides = 0,
        hooked_methods = 0,
    },
    stats = {
        meat_layer_overrides = 0,
        dq_tail_stage1_breaks = 0,
        dq_poison_downgrades = 0,
        dq_shells_suppressed = 0,
        dq_deadly_poison_arms = 0,
        dq_deadly_poison_ticks = 0,
        dq_fireball_boosts = 0,
        dq_crystals_spawned = 0,
        dq_crystal_tier_upgrades = 0,
        dq_crystal_aura_procs = 0,
        dq_poison_res_lv3_downgrades = 0,
        dq_antidote_downgrades = 0,
        dq_antidote_full_cures = 0,
        dq_herbal_full_cures = 0,
        dq_action_reroutes = 0,
        dq_glow_updates = 0,
        dk_glow_updates = 0,
        dk_nuke_escalations = 0,
        dk_head_blackflame_hits = 0,
        dk_tail_weaken_hits = 0,
        dk_back_breaks = 0,
        dk_wing_breaks = 0,
        dk_head_breaks = 0,
        dk_tail_severs = 0,
        dk_rocks_spawned = 0,
        dk_rocks_detonated = 0,
        dk_rock_hits = 0,
        efx_spawned = 0,
        sw_enraged_hits = 0,
        gc_steam_hits = 0,
        rr_water_hits = 0,
        rr_bleed_hits = 0,
        rr_phase_switches = 0,
    },
    events = {},
    errors = {},
    hook_errs = {},
    hooks_installed = {},
    last_poll = 0,
    last_flush = 0,
    dirty = false,
}

_G.GU_DEVIANT_GIMMICKS = STATE

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    return nil, r
end

local TYPE_ECB = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.enemy.EnemyCharacterBase") end) or nil
local TYPE_ESB = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.shell.EnemyShellBase") end) or nil

local function get_component(go, typeof_t)
    if not go or not typeof_t then return nil end
    return safe(function() return go:call("getComponent(System.Type)", typeof_t) end)
end

local function is_enemy_tired(enemy)
    if not enemy then return false end
    local sp = safe(function() return enemy:call("get_StaminaParam") end)
    return sp ~= nil and safe(function() return sp:call("isEnable") end) == true
end

local function to_num(v)
    if type(v) == "number" then return v end
    if type(v) == "boolean" then return v and 1 or 0 end
    if v ~= nil and type(v) ~= "string" then
        local m = safe(function() return v:get_field("m_value") end)
        if type(m) == "number" then return m end
    end
    return tonumber(tostring(v))
end

local function is_parts_lost(enemy, parts_group)
    if not enemy or parts_group == nil then return false end
    local dp = safe(function() return enemy:call("get_DamageParam") end)
    if dp ~= nil then
        if safe(function() return dp:call("isPartsLoss", parts_group) end) == true then
            return true
        end
        if safe(function() return dp:call("get_PartsLoss", parts_group) end) == true then
            return true
        end
        local loss_arr = safe(function() return dp:get_field("_PartsLoss") end)
            or safe(function() return dp:get_field("PartsLoss") end)
        if loss_arr ~= nil then
            local len = to_num(safe(function() return loss_arr:get_size() end))
                or to_num(safe(function() return loss_arr:get_Count() end))
            if len == nil or (parts_group >= 0 and parts_group < len) then
                local v = safe(function() return loss_arr:get_element(parts_group) end)
                if v == nil then v = safe(function() return loss_arr[parts_group] end) end
                if v == true or (to_num(v) or 0) > 0 then return true end
            end
        end
    end
    if safe(function() return enemy:call("isPartsLoss", parts_group) end) == true then
        return true
    end
    return false
end

local function clamp_int(v, lo, hi)
    local n = math.floor(v + 0.5)
    if lo ~= nil and n < lo then n = lo end
    if hi ~= nil and n > hi then n = hi end
    return n
end

local function record_event(msg)
    STATE.events[#STATE.events + 1] = { t = os.clock(), msg = msg }
    if #STATE.events > 120 then table.remove(STATE.events, 1) end
    STATE.dirty = true
    pcall(log.info, TAG .. " " .. msg)
end

-- Main-thread ONLY HUD/chat notification helper for Dreadking (1026) tactical part breaks.
local function dk_broadcast_notice(tag, msg)
    record_event(msg)
    if not CONFIG.dreadking_hud_notify then return end
    STATE.dk_hud_notice.msg = msg
    STATE.dk_hud_notice.tag = tostring(tag or "")
    STATE.dk_hud_notice.expires_t = os.clock() + 5.5
    STATE.dk_notices_sent = (STATE.dk_notices_sent or 0) + 1
    STATE.dirty = true
    if sdk and type(sdk.get_managed_singleton) == "function" then
        local cm = safe(function() return sdk.get_managed_singleton("snow.gui.ChatManager") end)
        if cm ~= nil then
            safe(function() cm:call("reqAddChatInfomation", msg, 0) end)
        end
    end
end

local function draw_dk_hud_notice()
    if not CONFIG.enabled or not CONFIG.dreadking_hud_notify then return end
    local n = STATE.dk_hud_notice
    if not n or n.msg == "" then return end
    if os.clock() >= (n.expires_t or 0) then
        n.msg = ""
        n.tag = ""
        n.expires_t = 0.0
        return
    end
    if imgui and type(imgui.begin_window) == "function" then
        safe(function()
            if type(imgui.set_next_window_pos) == "function" then
                imgui.set_next_window_pos({ 420, 96 }, 4)
            end
            imgui.begin_window("##gu_dreadking_notice", true, 1 + 2 + 4 + 32 + 64)
            if type(imgui.text_colored) == "function" then
                imgui.text_colored(n.msg, 0xFF4488FF)
            elseif type(imgui.text) == "function" then
                imgui.text(n.msg)
            end
            if type(imgui.end_window) == "function" then
                imgui.end_window()
            end
        end)
    end
end

local function record_error(key, err)
    STATE.hook_errs[key] = (STATE.hook_errs[key] or 0) + 1
    if #STATE.errors < 40 then
        STATE.errors[#STATE.errors + 1] = { t = os.clock(), key = key, err = tostring(err) }
    end
    if STATE.hook_errs[key] >= 5 then
        record_event("hook '" .. key .. "' auto-disabled after 5 errors: " .. tostring(err))
    end
    STATE.dirty = true
end

local function flush_state(force)
    local now = os.clock()
    if STATE.dirty and (force or (now - STATE.last_flush) >= 1.5) then
        STATE.dirty = false
        STATE.last_flush = now
        pcall(json.dump_file, LOG_PATH, {
            config = CONFIG,
            hooks = STATE.hooks_installed,
            meat_layer_overrides = STATE.meat_layer_overrides,
            dreadqueen_tail_severed_any = STATE.dreadqueen_tail_severed_any,
            species_bridge = STATE.species_bridge,
            stats = STATE.stats,
            enemies = STATE.enemies,
            events = STATE.events,
            errors = STATE.errors,
        })
    end
end

local function enemy_key(e)
    return safe(function() return tostring(e:get_address()) end) or tostring(e)
end

local function get_emtype(e)
    return to_num(safe(function() return e:call("get_EnemyType") end))
end

local MEAT_LAYER_BY_ADDR = {}

local function get_or_init_entry(e, emtype)
    local k = enemy_key(e)
    local st = STATE.enemies[k]
    if not st or st.emtype ~= emtype then
        st = {
            emtype = emtype,
            meat_layers = {},
            -- Dreadqueen (769)
            dq_tail_broken = false,
            dq_tail_broken_announced = false,
            dq_head_broken_announced = false,
            dq_back_broken_announced = false,
            tail_severed = false,
            poison_downgrades = 0,
            dq_glow_phase = 0.0,
            dq_glow_active = false,
            dq_crystal_last_frame = nil,
            dq_crystal_last_bank = nil,
            dq_crystal_last_mot = nil,
            dq_cloud_last_spawn_t = -10.0,
            dq_cloud_last_key = nil,
            -- Dreadking (1026) & Dreadqueen (769) wing flash gate + Dreadking back/head/tail/blackflame/rock tracking
            flash_restricted = nil,
            wing_l = 0,
            wing_r = 0,
            nuke_escalations = 0,
            dk_back_break = 0,
            dk_back_broken = false,
            dk_back_broken_announced = false,
            dk_head_break = 0,
            dk_head_broken = false,
            dk_wing_broken_announced = false,
            dk_head_broken_announced = false,
            dk_tail_severed = false,
            dk_tail_severed_announced = false,
            dk_pending_tail_notice = false,
            dk_head_blackflame_hits = 0,
            dk_tail_weaken_hits = 0,
            dk_glow_phase = 0.0,
            dk_glow_active = false,
            dk_rock_last_frame = nil,
            dk_rock_last_bank = nil,
            dk_rock_last_mot = nil,
            dk_triple_fired = nil,
            dk_triple_last_cast_t = -20.0,
            dk_single_last_spawn_t = -20.0,
            dk_single_last_key = nil,
            -- Silverwind (1061)
            pitfall_restricted = nil,
            enraged_hits = 0,
            -- Grimclaw (1056)
            enraged = false,
            steam_pressure = 0.0,
            steam_armour_active = false,
            claw_l = 0,
            claw_r = 0,
            damage_scale = 1.0,
            steam_hits = 0,
            mot_speed_active = false,
            last_mot_bank = nil,
            last_mot_id = nil,
            last_mot_frame = nil,
            -- Rustrazor (1044)
            shell_phase = "gravios",
            shell_break_sum = 0,
            phase_start_t = os.clock(),
            phase_elapsed = 0.0,
            last_poll_t = os.clock(),
            last_anim_key = nil,
            lvls_len_logged = false,
            phase_switches = 0,
            water_hits = 0,
        }
        STATE.enemies[k] = st
    end
    local raw_addr = e and safe(function() return e:get_address() end) or nil
    if raw_addr ~= nil then
        MEAT_LAYER_BY_ADDR[raw_addr] = st.meat_layers
    end
    return st
end

local function get_break_levels_len(arr)
    if arr == nil then return nil end
    return to_num(safe(function() return arr:get_size() end))
        or to_num(safe(function() return arr:get_Count() end))
end

local function read_break_level(arr, idx)
    if arr == nil or idx == nil or idx < 0 then return 0 end
    local len = get_break_levels_len(arr)
    if len ~= nil and idx >= len then return 0 end
    local v = safe(function() return arr:get_element(idx) end)
    if v == nil then
        v = safe(function() return arr[idx] end)
    end
    return to_num(v) or 0
end

local function read_motion(enemy)
    if not enemy then return nil, nil end
    local bank = to_num(safe(function() return enemy:call("getMotionBankID_Layer", 0) end))
    local mot = to_num(safe(function() return enemy:call("getMotionID_Layer", 0) end))
    return bank, mot
end

-- Pause-safe active motion frame reader (SDK-verified: get_RefMotion()->getLayer(0)->get_Frame() and getMotionNowFrame_Layer(0))
local function read_motion_frame(enemy)
    if not enemy then return nil end
    local f = to_num(safe(function() return enemy:call("getMotionNowFrame_Layer", 0) end))
    if f ~= nil then return f end
    local mot_comp = safe(function() return enemy:call("get_RefMotion") end)
    if not mot_comp then return nil end
    local layer = safe(function() return mot_comp:call("getLayer", 0) end)
    if not layer then return nil end
    return to_num(safe(function() return layer:call("get_Frame") end))
end

-- Grimclaw (1056) via.render.Mesh Crimson-Vein Enraged Glow (skips ^eye, zero steady-frame writes, restores snapshots)
local GC_MESH_CACHE = {}
local GC_FLOAT1_SET = { Emissive_Intensity = true, redMetal_intensity = true }
local GC_FLOAT4_SET = { rimColor = true, control_Emissive_color = true }
local GC_MESH_PRESETS = {
    rage_warm = {
        f1 = { Emissive_Intensity = 1.2, redMetal_intensity = 1.25 },
        f4 = { rimColor = { 0.72, 0.16, 0.08, 0.88 }, control_Emissive_color = { 0.78, 0.14, 0.06, 0.65 } },
    },
    rage_peak = {
        f1 = { Emissive_Intensity = 2.6, redMetal_intensity = 1.65 },
        f4 = { rimColor = { 0.98, 0.12, 0.05, 1.0 }, control_Emissive_color = { 1.0, 0.10, 0.04, 0.95 } },
    },
}

local function gc_make_vec4(arr)
    if arr == nil then return nil end
    if Vector4f and type(Vector4f.new) == "function" then
        return safe(function() return Vector4f.new(arr[1], arr[2], arr[3], arr[4]) end)
    end
    return arr
end

local function gc_snapshot_vec4(v)
    if v == nil then return nil end
    if type(v) == "table" and v[1] ~= nil then return { v[1], v[2], v[3], v[4] } end
    local x = to_num(safe(function() return v.x end))
    local y = to_num(safe(function() return v.y end))
    local z = to_num(safe(function() return v.z end))
    local w = to_num(safe(function() return v.w end))
    if x ~= nil and y ~= nil and z ~= nil and w ~= nil then
        return { x, y, z, w }
    end
    return nil
end

local function gc_ensure_mesh_cache(e, k)
    local cached = GC_MESH_CACHE[k]
    if cached ~= nil then return cached end
    local mesh = safe(function() return e:get_field("<RefMesh>k__BackingField") end)
    if not mesh then
        local go = safe(function() return e:call("get_GameObject") end)
        if go then
            local t = safe(sdk.typeof, "via.render.Mesh")
            if t then mesh = safe(function() return go:call("getComponent(System.Type)", t) end) end
        end
    end
    if not mesh then return nil end
    if safe(function() return mesh:call("get_MaterialReady") end) == false then return nil end
    local mat_num = to_num(safe(function() return mesh:call("get_MaterialNum") end))
    if not mat_num or mat_num <= 0 then return nil end
    local mats, total = {}, 0
    for mi = 0, mat_num - 1 do
        local mname = tostring(safe(function() return mesh:call("getMaterialName", mi) end) or "")
        if not mname:lower():find("^eye") then
            local vnum = to_num(safe(function() return mesh:call("getMaterialVariableNum", mi) end)) or 0
            local f1, f4, bf1, bf4, any_v = {}, {}, {}, {}, false
            for vi = 0, vnum - 1 do
                local vname = safe(function() return mesh:call("getMaterialVariableName", mi, vi) end)
                if type(vname) == "string" then
                    if GC_FLOAT1_SET[vname] then
                        f1[vname] = vi
                        local orig = to_num(safe(function() return mesh:call("getMaterialFloat", mi, vi) end))
                        if orig ~= nil then bf1[vname] = orig end
                        any_v = true; total = total + 1
                    elseif GC_FLOAT4_SET[vname] then
                        f4[vname] = vi
                        local orig4 = gc_snapshot_vec4(safe(function() return mesh:call("getMaterialFloat4", mi, vi) end))
                        if orig4 ~= nil then bf4[vname] = orig4 end
                        any_v = true; total = total + 1
                    end
                end
            end
            if any_v then
                mats[#mats + 1] = { idx = mi, name = mname, f1 = f1, f4 = f4, bf1 = bf1, bf4 = bf4 }
            end
        end
    end
    local entry = { mesh = (total > 0) and mesh or nil, mats = mats, active_preset = "calm" }
    GC_MESH_CACHE[k] = entry
    return entry
end

local function is_valid_mesh(mesh)
    if mesh == nil then return false end
    if sdk and type(sdk.is_managed_object) == "function" then
        if safe(function() return sdk.is_managed_object(mesh) end) ~= true then return false end
    end
    return safe(function() return mesh:call("get_Valid") end) == true
end

local function gc_apply_mesh_preset(e, k, preset_name)
    local is_restore = (preset_name == nil or preset_name == "calm")
    if not is_restore and not CONFIG.gc_mesh_glow then return 0 end
    local c = is_restore and GC_MESH_CACHE[k] or ((e ~= nil) and gc_ensure_mesh_cache(e, k) or GC_MESH_CACHE[k])
    if not c or not c.mesh or #c.mats == 0 then return 0 end
    if not is_valid_mesh(c.mesh) then return 0 end
    local target_preset = is_restore and "calm" or preset_name
    if c.active_preset == target_preset then return 0 end
    local writes = 0
    if target_preset == "calm" then
        for _, m in ipairs(c.mats) do
            for vname, vi in pairs(m.f1) do
                if m.bf1[vname] ~= nil and pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, m.bf1[vname]) end) then
                    writes = writes + 1
                end
            end
            for vname, vi in pairs(m.f4) do
                local v4 = gc_make_vec4(m.bf4[vname])
                if v4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, v4) end) then
                    writes = writes + 1
                end
            end
        end
    else
        local preset = GC_MESH_PRESETS[target_preset]
        if not preset then return 0 end
        for _, m in ipairs(c.mats) do
            for vname, vi in pairs(m.f1) do
                if preset.f1[vname] ~= nil and pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, preset.f1[vname]) end) then
                    writes = writes + 1
                end
            end
            for vname, vi in pairs(m.f4) do
                local v4 = gc_make_vec4(preset.f4[vname])
                if v4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, v4) end) then
                    writes = writes + 1
                end
            end
        end
    end
    c.active_preset = target_preset
    return writes
end

local function gc_restore_all_meshes(clear_only, live_keys)
    if clear_only ~= true then
        for k, c in pairs(GC_MESH_CACHE) do
            if (live_keys == nil or live_keys[k]) and c and c.mesh and c.active_preset ~= "calm" and is_valid_mesh(c.mesh) then
                gc_apply_mesh_preset(nil, k, "calm")
            end
        end
    end
    GC_MESH_CACHE = {}
end

-- Dreadqueen (769) & Dreadking (1026) via.render.Mesh Breathing Enraged Glow (DQ P0-8 & DK P2-1).
-- Uses verified em001_03.mdf2.23 & em002_04.mdf2.23 shader parameters (control_intensity, redMetal_intensity,
-- madaraEMI_intensity, Emissive_Intensity, rimColor, control_Emissive_color), skips ^eye, verifies field existence
-- & baseline snapshot before any write, 100% pause-safe snapshot restore.
local DQ_MESH_CACHE = {}
local DK_MESH_CACHE = {}
local BREATH_FLOAT1_SET = { control_intensity = true, redMetal_intensity = true, madaraEMI_intensity = true, Emissive_Intensity = true }
local BREATH_FLOAT4_SET = { rimColor = true, control_Emissive_color = true }

local function breath_ensure_mesh_cache(cache_tbl, e, k)
    if k == nil then return nil end
    local cached = cache_tbl[k]
    if cached ~= nil then return cached end
    if not e then return nil end
    local mesh = safe(function() return e:get_field("<RefMesh>k__BackingField") end)
        or safe(function() return e:call("get_RefMesh") end)
    if not mesh then
        local go = safe(function() return e:call("get_GameObject") end)
        if go and sdk and type(sdk.typeof) == "function" then
            local t = safe(sdk.typeof, "via.render.Mesh")
            if t then mesh = safe(function() return go:call("getComponent(System.Type)", t) end) end
        end
    end
    if not mesh then return nil end
    if safe(function() return mesh:call("get_MaterialReady") end) == false then return nil end
    local mat_num = to_num(safe(function() return mesh:call("get_MaterialNum") end))
    if not mat_num or mat_num <= 0 then return nil end
    local mats, total = {}, 0
    for mi = 0, mat_num - 1 do
        local mname = tostring(safe(function() return mesh:call("getMaterialName", mi) end) or "")
        if not mname:lower():find("^eye") then
            local vnum = to_num(safe(function() return mesh:call("getMaterialVariableNum", mi) end)) or 0
            local f1, f4, bf1, bf4, any_v = {}, {}, {}, {}, false
            for vi = 0, vnum - 1 do
                local vname = safe(function() return mesh:call("getMaterialVariableName", mi, vi) end)
                if type(vname) == "string" then
                    if BREATH_FLOAT1_SET[vname] then
                        local orig = to_num(safe(function() return mesh:call("getMaterialFloat", mi, vi) end))
                        if orig ~= nil then
                            f1[vname] = vi
                            bf1[vname] = orig
                            any_v = true; total = total + 1
                        end
                    elseif BREATH_FLOAT4_SET[vname] then
                        local orig4 = gc_snapshot_vec4(safe(function() return mesh:call("getMaterialFloat4", mi, vi) end))
                        if orig4 ~= nil then
                            f4[vname] = vi
                            bf4[vname] = orig4
                            any_v = true; total = total + 1
                        end
                    end
                end
            end
            if any_v then
                mats[#mats + 1] = { idx = mi, name = mname, f1 = f1, f4 = f4, bf1 = bf1, bf4 = bf4 }
            end
        end
    end
    local entry = { mesh = (total > 0) and mesh or nil, mats = mats, active = false, last_q = nil }
    cache_tbl[k] = entry
    return entry
end

local function lerp(a, b, t) return a + (b - a) * t end

local function breath_apply_mesh(cache_tbl, cfg_enabled, stat_key, palette_fn, e, k, phase)
    if phase ~= nil and not cfg_enabled then return 0 end
    local c = (e ~= nil) and breath_ensure_mesh_cache(cache_tbl, e, k) or cache_tbl[k]
    if not c or not c.mesh or #c.mats == 0 then return 0 end
    if not is_valid_mesh(c.mesh) then return 0 end
    if phase == nil then
        if not c.active then return 0 end
        local writes = 0
        for _, m in ipairs(c.mats) do
            for vname, vi in pairs(m.f1) do
                if m.bf1[vname] ~= nil and pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, m.bf1[vname]) end) then
                    writes = writes + 1
                end
            end
            for vname, vi in pairs(m.f4) do
                local v4 = gc_make_vec4(m.bf4[vname])
                if v4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, v4) end) then
                    writes = writes + 1
                end
            end
        end
        c.active = false
        c.last_q = nil
        return writes
    end
    local s = 0.5 + 0.5 * math.sin(phase)
    local q = math.floor(s * 20.0 + 0.5)
    if c.active and c.last_q == q then return 0 end
    local t = q / 20.0
    local f1_vals, f4_vals = palette_fn(t)
    local writes = 0
    for _, m in ipairs(c.mats) do
        for vname, vi in pairs(m.f1) do
            if f1_vals[vname] ~= nil and pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, f1_vals[vname]) end) then
                writes = writes + 1
            end
        end
        for vname, vi in pairs(m.f4) do
            local v4 = gc_make_vec4(f4_vals[vname])
            if v4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, v4) end) then
                writes = writes + 1
            end
        end
    end
    c.active = true
    c.last_q = q
    if writes > 0 and stat_key then
        STATE.stats[stat_key] = (STATE.stats[stat_key] or 0) + 1
    end
    return writes
end

local function dq_breath_palette(t)
    return {
        control_intensity = lerp(0.85, 1.85, t),
        redMetal_intensity = lerp(1.25, 1.65, t),
        madaraEMI_intensity = lerp(0.65, 1.35, t),
        Emissive_Intensity = lerp(0.90, 2.10, t),
    }, {
        rimColor = { lerp(0.48, 0.88, t), lerp(0.06, 0.10, t), lerp(0.72, 0.62, t), lerp(0.85, 1.00, t) },
        control_Emissive_color = { lerp(0.52, 0.92, t), lerp(0.05, 0.08, t), lerp(0.78, 0.58, t), lerp(0.65, 0.95, t) },
    }
end

local function dk_breath_palette(t)
    return {
        control_intensity = lerp(0.80, 1.75, t),
        redMetal_intensity = lerp(1.20, 1.65, t),
        madaraEMI_intensity = lerp(0.70, 1.40, t),
        Emissive_Intensity = lerp(1.15, 2.35, t),
    }, {
        rimColor = { lerp(0.82, 1.00, t), lerp(0.06, 0.14, t), lerp(0.02, 0.04, t), lerp(0.65, 1.00, t) },
        control_Emissive_color = { lerp(0.85, 1.00, t), lerp(0.08, 0.18, t), lerp(0.02, 0.04, t), lerp(0.65, 0.95, t) },
    }
end

local function dq_apply_mesh_breath(e, k, phase)
    return breath_apply_mesh(DQ_MESH_CACHE, CONFIG.dq_mesh_breath and CONFIG.dreadqueen_enraged_glow, "dq_glow_updates", dq_breath_palette, e, k, phase)
end

local function dk_apply_mesh_breath(e, k, phase)
    return breath_apply_mesh(DK_MESH_CACHE, CONFIG.dk_mesh_breath, "dk_glow_updates", dk_breath_palette, e, k, phase)
end

local function dq_restore_all_meshes(clear_only, live_keys)
    if clear_only ~= true then
        for k, c in pairs(DQ_MESH_CACHE) do
            if (live_keys == nil or live_keys[k]) and c and c.mesh and c.active and is_valid_mesh(c.mesh) then
                dq_apply_mesh_breath(nil, k, nil)
            end
        end
    end
    DQ_MESH_CACHE = {}
end

local function dk_restore_all_meshes(clear_only, live_keys)
    if clear_only ~= true then
        for k, c in pairs(DK_MESH_CACHE) do
            if (live_keys == nil or live_keys[k]) and c and c.mesh and c.active and is_valid_mesh(c.mesh) then
                dk_apply_mesh_breath(nil, k, nil)
            end
        end
    end
    DK_MESH_CACHE = {}
end

local function read_vec3_xyz(v)
    if v == nil then return nil end
    local x = to_num(safe(function() return v.x end))
    local y = to_num(safe(function() return v.y end))
    local z = to_num(safe(function() return v.z end))
    if x ~= nil and y ~= nil and z ~= nil then return { x = x, y = y, z = z } end
    return nil
end

local function read_obj_pos(obj)
    if not obj then return nil end
    local p = read_vec3_xyz(safe(function() return obj:call("get_Pos") end))
    if p then return p end
    local p2 = read_vec3_xyz(safe(function() return obj:call("get_Position") end))
    if p2 then return p2 end
    local go = safe(function() return obj:call("get_GameObject") end) or obj
    local tr = go and safe(function() return go:call("get_Transform") end) or nil
    if tr then
        local tp = read_vec3_xyz(safe(function() return tr:call("get_Position") end))
        if tp then return tp end
    end
    return nil
end

local function dist3(a, b)
    if not a or not b then return math.huge end
    local dx = a.x - b.x
    local dy = a.y - b.y
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function dist_xz(a, b)
    if not a or not b then return math.huge end
    local dx = a.x - b.x
    local dz = a.z - b.z
    return math.sqrt(dx * dx + dz * dz)
end

local function make_vec3(x, y, z)
    if Vector3f and type(Vector3f.new) == "function" then
        local v = safe(function() return Vector3f.new(x, y, z) end)
        if v ~= nil then return v end
    end
    if ValueType and type(ValueType.new) == "function" and sdk and type(sdk.find_type_definition) == "function" then
        local td = safe(sdk.find_type_definition, "via.vec3")
        local v = td and safe(function() return ValueType.new(td) end) or nil
        if v ~= nil then
            pcall(function() v.x = x; v.y = y; v.z = z end)
            return v
        end
    end
    return { x = x, y = y, z = z }
end

local function make_identity_quat()
    if ValueType and type(ValueType.new) == "function" and sdk and type(sdk.find_type_definition) == "function" then
        local td = safe(sdk.find_type_definition, "via.Quaternion")
        local q = td and safe(function() return ValueType.new(td) end) or nil
        if q ~= nil then
            pcall(function() q.x = 0.0; q.y = 0.0; q.z = 0.0; q.w = 1.0 end)
            return q
        end
    end
    if Quaternion and type(Quaternion.new) == "function" then
        local q = safe(function() return Quaternion.new(1.0, 0.0, 0.0, 0.0) end)
        if q ~= nil then return q end
    end
    return { x = 0.0, y = 0.0, z = 0.0, w = 1.0 }
end

-- Verified AxisZ / Quaternion forward XZ extractor (matching gu_arena_camp_spiribird.lua:185-199)
local function read_obj_forward_xz(obj)
    local fx, fz = 0.0, 1.0
    if obj then
        local go = safe(function() return obj:call("get_GameObject") end) or obj
        local tr = go and safe(function() return go:call("get_Transform") end) or nil
        if tr then
            local axis = safe(function() return tr:call("get_AxisZ") end)
            local ax = axis and to_num(safe(function() return axis.x end)) or nil
            local az = axis and to_num(safe(function() return axis.z end)) or nil
            if ax ~= nil and az ~= nil then
                fx, fz = ax, az
            else
                local rot = safe(function() return tr:call("get_Rotation") end)
                local rx = rot and to_num(safe(function() return rot.x end)) or nil
                local ry = rot and to_num(safe(function() return rot.y end)) or nil
                local rz = rot and to_num(safe(function() return rot.z end)) or nil
                local rw = rot and to_num(safe(function() return rot.w end)) or nil
                if rx ~= nil and ry ~= nil and rz ~= nil and rw ~= nil then
                    fx = 2.0 * (rx * rz + rw * ry)
                    fz = 1.0 - 2.0 * (rx * rx + ry * ry)
                end
            end
        end
    end
    local len = math.sqrt(fx * fx + fz * fz)
    if len > 1e-4 then return fx / len, fz / len end
    return 0.0, 1.0
end

-- Main-thread ONLY world-coordinate EFX helper using SDK-verified EnemyCharacterBase:requestEffect(u32, u32, via.vec3, via.Quaternion) [C]
local function spawn_world_efx(enemy, cid, eid, pos, scale)
    if not enemy or not pos then return nil end
    local v3 = make_vec3(pos.x, pos.y, pos.z)
    local q = make_identity_quat()
    local c = safe(function()
        return enemy:call("requestEffect(System.UInt32, System.UInt32, via.vec3, via.Quaternion)", cid, eid, v3, q)
    end)
    if c ~= nil then
        if scale ~= nil then
            safe(function() enemy:call("setEffectScale", c, scale) end)
        end
        STATE.stats.efx_spawned = (STATE.stats.efx_spawned or 0) + 1
    end
    return c
end

local function finish_world_efx(c)
    if c == nil then return end
    local done = safe(function() c:call("finishAll"); return true end)
    if not done then
        safe(function() c:call("killAll") end)
    end
end

-- Primary source [C]: Pl_EquipSkill_071 = 72 (Blight Resistance, 0x48 @ 0x1e69c60), Pl_EquipSkill_072 = 73 (Poison Resistance)
-- PlayerBase.get_PlayerSkillList() -> PlayerSkillList (getSkillData / getSkill / _PlayerSkillData)
local function get_player_skill_lv(pl, skill_id)
    if not pl or skill_id == nil then return 0 end
    local direct = to_num(safe(function() return pl:call("getSkillLv", skill_id) end))
    if direct ~= nil then return direct end
    local sl = safe(function() return pl:call("get_PlayerSkillList") end)
        or safe(function() return pl:get_field("_refPlayerSkillList") end)
    if not sl then return 0 end
    local sd = safe(function() return sl:call("getSkillData", skill_id) end)
    if sd ~= nil then
        local lv = to_num(safe(function() return sd:get_field("SkillLv") end))
        if lv ~= nil then return lv end
    end
    local arr = safe(function() return sl:call("get_PlayerSkillData") end)
        or safe(function() return sl:get_field("_PlayerSkillData") end)
    if arr ~= nil then
        local n = to_num(safe(function() return arr:get_size() end))
            or to_num(safe(function() return arr:get_Count() end))
            or (type(arr) == "table" and #arr or 0)
        if n > 0 then
            for i = 0, math.min(n - 1, 63) do
                local item = safe(function() return arr:get_element(i) end) or safe(function() return arr[i] end)
                if item ~= nil then
                    local sid = to_num(safe(function() return item:get_field("SkillId") end))
                    if sid == skill_id then
                        return to_num(safe(function() return item:get_field("SkillLv") end)) or 0
                    end
                end
            end
        end
    end
    return 0
end

local function get_player_poison_res_lv(pl)
    return get_player_skill_lv(pl, SKILL_POISON_RESISTANCE)
end

local function reset_dq_crystals()
    for _, c in ipairs(STATE.dq_crystals) do
        finish_world_efx(c.efx)
        c.efx = nil
    end
    STATE.dq_crystals = {}
    local a = STATE.dq_crystal_aura
    a.in_aura = false
    a.buildup = 0.0
    a.active_tier = 0
    a.nearest_dist = nil
end

local function prune_dq_crystals()
    local kept = {}
    for _, c in ipairs(STATE.dq_crystals) do
        if (c.ttl or 0) > 0 then
            kept[#kept + 1] = c
        else
            finish_world_efx(c.efx)
            c.efx = nil
        end
    end
    STATE.dq_crystals = kept
end

local function dq_register_crystal(owner, st, info)
    if not CONFIG.dreadqueen_poison_crystals then return nil end
    if st and st.tail_severed then return nil end
    prune_dq_crystals()
    local pos = (info and (read_vec3_xyz(safe(function() return info:call("get_Pos") end))
        or read_vec3_xyz(safe(function() return info:get_field("_Pos") end))
        or read_obj_pos(info)))
        or (owner and read_obj_pos(owner))
        or { x = 0.0, y = 0.0, z = 0.0 }
    local tail_brk = (st and st.dq_tail_broken == true) or false
    -- MHGU tiering: Stage-1 tail broken drops cloud to Tier 1 (Standard Poison) & radius 2.20m;
    -- intact tail: Enraged = Tier 3 (Deadly), Calm = Tier 2 (Noxious), Tired = Tier 1 (Standard), radius 3.25m.
    local tier = 2
    if tail_brk then
        tier = 1
    elseif st and st.enraged then
        tier = 3
    elseif owner and is_enemy_tired(owner) then
        tier = 1
    end
    local cap = math.max(1, CONFIG.dq_crystal_cap or 2)
    while #STATE.dq_crystals >= cap do
        local evicted = table.remove(STATE.dq_crystals, 1)
        if evicted then
            finish_world_efx(evicted.efx)
            evicted.efx = nil
        end
    end
    local radius = tail_brk and (CONFIG.dq_crystal_broken_radius or 2.20) or (CONFIG.dq_crystal_aura_radius or 3.25)
    STATE.dq_crystal_next_id = STATE.dq_crystal_next_id + 1
    local rec = {
        id = STATE.dq_crystal_next_id,
        pos = pos,
        tier = tier,
        radius = radius,
        ttl = CONFIG.dq_crystal_ttl_sec or 7.5,
        pulse_accum = 0.0,
        spawned_t = os.clock(),
        owner_key = owner and enemy_key(owner) or "dq",
        efx = nil,
        efx_pending = true,
    }
    STATE.dq_crystals[#STATE.dq_crystals + 1] = rec
    if st then st.dq_cloud_last_spawn_t = rec.spawned_t end
    STATE.stats.dq_crystals_spawned = STATE.stats.dq_crystals_spawned + 1
    STATE.dirty = true
    return rec
end

local function dq_upgrade_crystals_on_enrage(owner_k)
    if not CONFIG.dreadqueen_poison_crystals then return 0 end
    local st_owner = owner_k and STATE.enemies[owner_k] or nil
    if st_owner and (st_owner.dq_tail_broken or st_owner.tail_severed) then return 0 end
    local upgraded = 0
    for _, c in ipairs(STATE.dq_crystals) do
        if (owner_k == nil or c.owner_key == owner_k) and c.tier < 3 then
            c.tier = math.min(3, c.tier + 1)
            upgraded = upgraded + 1
        end
    end
    if upgraded > 0 then
        STATE.stats.dq_crystal_tier_upgrades = STATE.stats.dq_crystal_tier_upgrades + upgraded
        record_event(string.format("Dreadqueen (769) enraged: upgraded %d active poison cloud(s) +1 tier", upgraded))
    end
    return upgraded
end

-- Poison timer unit helpers: default 1.0 = seconds (consistent with AttackRSData._BaseDebuffSec and
-- em001-dreadqueen-gimmicks.selftest.mjs); automatically scaled to 60fps frames if native _PoisonDurationTimer > 120.
local function dq_poison_dur(sec)
    local dp = STATE.dq_deadly_poison
    return sec * ((dp and dp.dur_scale) or 1.0)
end

local function dq_poison_tick_init()
    local dp = STATE.dq_deadly_poison
    if dp and dp.interval_est and dp.interval_est > 10.0 then
        return dp.interval_est
    end
    return (dp and dp.dur_scale and dp.dur_scale > 1.0) and dp.dur_scale or 1.0
end

local function dq_inflict_poison_tier(pl, tier, reason)
    if not pl or tier == nil or tier <= 0 then return false end
    local res_lv = get_player_poison_res_lv(pl)
    local cur_dur = to_num(safe(function() return pl:get_field("_PoisonDurationTimer") end)) or 0.0
    local cur_lv = to_num(safe(function() return pl:get_field("_PoisonLv") end)) or 0
    local dp = STATE.dq_deadly_poison
    if tier >= 3 then
        -- GU 0x2f4498: Poison Resistance Lv3 downgrades Tier 3 Deadly Poison -> Tier 2 Noxious Poison (1.0x)
        if CONFIG.dreadqueen_poison_res_lv3_downgrade and res_lv >= 3 then
            dp.armed = false
            dp.active = false
            dp.tier = 2
            dp.last_written = nil
            dp.dir = 0
            pcall(function() pl:set_field("_PoisonLv", 2) end)
            pcall(function() pl:set_field("_PoisonDurationTimer", math.max(cur_dur, dq_poison_dur(12.0))) end)
            if cur_dur <= 0 then pcall(function() pl:set_field("_PoisonDamageTimer", dq_poison_tick_init()) end) end
            STATE.stats.dq_poison_res_lv3_downgrades = STATE.stats.dq_poison_res_lv3_downgrades + 1
            record_event("Dreadqueen (769) " .. tostring(reason) .. " Tier-3 Deadly Poison -> downgraded to 1.0x Noxious Poison by Poison Res Lv3")
            return true
        end
        pcall(function() pl:set_field("_PoisonLv", 2) end)
        pcall(function() pl:set_field("_PoisonDurationTimer", math.max(cur_dur, dq_poison_dur(14.0))) end)
        if cur_dur <= 0 then pcall(function() pl:set_field("_PoisonDamageTimer", dq_poison_tick_init()) end) end
        dp.armed = true
        dp.active = true
        dp.tier = 3
        dp.arm_t = os.clock()
        dp.antidote_step_dur = nil
        STATE.stats.dq_deadly_poison_arms = STATE.stats.dq_deadly_poison_arms + 1
        STATE.dirty = true
        return true
    elseif tier == 2 then
        if res_lv >= 3 then return false end
        pcall(function() pl:set_field("_PoisonLv", math.max(cur_lv, 2)) end)
        pcall(function() pl:set_field("_PoisonDurationTimer", math.max(cur_dur, dq_poison_dur(10.0))) end)
        if cur_dur <= 0 then pcall(function() pl:set_field("_PoisonDamageTimer", dq_poison_tick_init()) end) end
        return true
    else
        if res_lv >= 3 then return false end
        pcall(function() pl:set_field("_PoisonLv", math.max(cur_lv, 1)) end)
        pcall(function() pl:set_field("_PoisonDurationTimer", math.max(cur_dur, dq_poison_dur(10.0))) end)
        if cur_dur <= 0 then pcall(function() pl:set_field("_PoisonDamageTimer", dq_poison_tick_init()) end) end
        return true
    end
end

-- Dreadking (1026) Delayed Blackflame Lava Rock Tracker (DK P0-2):
-- Cap = 3 FIFO, pause-safe countdown, G-rank 5:30009 -45/0/+35 deg staggered triangle (4.8s/3.9s/2.9s),
-- single 5:30011/5:30012 (4.2s), verified world-space EFX (250-602 ring + 250-510 core -> 250-601 burst),
-- fair ~85-95 MV equivalent detonation damage + 20s Fireblight (1.0s multi-rock blast i-frame, zero 210 MV instakill).
local function reset_dk_rocks()
    for _, r in ipairs(STATE.dk_rocks) do
        finish_world_efx(r.efx_ring)
        finish_world_efx(r.efx_core)
        r.efx_ring = nil
        r.efx_core = nil
    end
    STATE.dk_rocks = {}
    STATE.dk_rock_last_tick_t = 0
    STATE.dk_rock_last_hit_t = -10.0
end

local function prune_dk_rocks()
    local kept = {}
    for _, r in ipairs(STATE.dk_rocks) do
        if not r.detonated and (r.fuse or 0) > 0 then
            kept[#kept + 1] = r
        else
            finish_world_efx(r.efx_ring)
            finish_world_efx(r.efx_core)
            r.efx_ring = nil
            r.efx_core = nil
        end
    end
    STATE.dk_rocks = kept
end

local function dk_spawn_rock(enemy, st, angle_deg, dist_m, fuse_sec, blast_r, aerial, tag, pl_pos)
    if not CONFIG.dreadking_blackflame_rocks or not enemy then return nil end
    prune_dk_rocks()
    local bpos = read_obj_pos(enemy)
    if not bpos then return nil end
    local fx, fz = read_obj_forward_xz(enemy)
    local rad = math.rad(angle_deg or 0.0)
    local c_ang, s_ang = math.cos(rad), math.sin(rad)
    local rx = fx * c_ang + fz * s_ang
    local rz = -fx * s_ang + fz * c_ang
    local gy = bpos.y
    if aerial then
        gy = (pl_pos and pl_pos.y) or math.max(0.0, bpos.y - 4.0)
    end
    local pos = {
        x = bpos.x + rx * (dist_m or 11.0),
        y = gy,
        z = bpos.z + rz * (dist_m or 11.0),
    }
    local cap = math.max(1, CONFIG.dk_rock_cap or 3)
    while #STATE.dk_rocks >= cap do
        local evicted = table.remove(STATE.dk_rocks, 1)
        if evicted then
            finish_world_efx(evicted.efx_ring)
            finish_world_efx(evicted.efx_core)
            evicted.efx_ring = nil
            evicted.efx_core = nil
        end
    end
    STATE.dk_rock_next_id = (STATE.dk_rock_next_id or 0) + 1
    local rec = {
        id = STATE.dk_rock_next_id,
        pos = pos,
        angle_deg = angle_deg or 0.0,
        fuse = fuse_sec or 4.2,
        fuse_max = fuse_sec or 4.2,
        blast_r = blast_r or 10.0,
        tag = tostring(tag or "blackflame_rock"),
        owner_key = enemy_key(enemy),
        spawned_t = os.clock(),
        detonated = false,
        efx_ring = spawn_world_efx(enemy, DK_ROCK_EFX_CID, DK_ROCK_RING_EID, pos, 1.0),
        efx_core = spawn_world_efx(enemy, DK_ROCK_EFX_CID, DK_ROCK_CORE_EID, pos, 1.15),
        efx_refresh_accum = 0.0,
    }
    STATE.dk_rocks[#STATE.dk_rocks + 1] = rec
    STATE.stats.dk_rocks_spawned = (STATE.stats.dk_rocks_spawned or 0) + 1
    STATE.dirty = true
    record_event(string.format("Dreadking (1026) spawned blackflame rock #%d (%s, angle=%.0fdeg, fuse=%.1fs, r=%.1fm)",
        rec.id, rec.tag, rec.angle_deg, rec.fuse, rec.blast_r))
    return rec
end

-- Exact x64-verified engine unit for PlayerQuestBase._FireLDurationTimer (+0x8d4):
-- retail setFireL @ 0x206d19b loads 900.0f (15.0s @ 60fps) via getDamageElementDebuffTime and zeroes _FireDamageTimer (+0x8ec).
local DK_ROCK_FIREBLIGHT_FRAMES = 1200.0 -- 20.0s @ 60fps, passed through getDamageElementDebuffTime (auto-respects Blight Res Lv1/2)

local function dk_apply_rock_detonation_hit(pl, rock)
    if not pl or not rock then return false end
    local now = os.clock()
    if (now - (STATE.dk_rock_last_hit_t or -10.0)) < 1.8 then
        return false -- 1.8s knockdown blast i-frame prevents simultaneous/jittered triangle multi-hit instakill
    end
    -- Respect carted / invincible / dodge i-frame states (PlayerQuestBase::isDie @ 0x656a10, checkMuteki @ 0x20732d0)
    if safe(function() return pl:call("isDie") end) == true then
        return false
    end
    if safe(function() return pl:call("checkMuteki") end) == true then
        STATE.dk_rock_last_hit_t = now
        dk_broadcast_notice("rock_evade", "【黑炎王】回避了黑炎熔岩弹冲击！")
        return false
    end
    local is_guarding = (safe(function() return pl:get_field("_IsGuardPrevFrame") end) == true)
        or (safe(function() return pl:call("get_IsGuardActionDuration") end) == true)

    local pd = safe(function() return pl:call("get_PlayerData") end)
    local cur_hp = pd and (to_num(safe(function() return pd:call("get__vital") end))
        or to_num(safe(function() return pd:get_field("_r_Vital") end))) or nil
    local def = to_num(safe(function() return pl:call("calcTotalDefence") end))
        or (pd and to_num(safe(function() return pd:get_field("_Defence") end)))
        or 750.0
    local fire_res = 0.0
    if pd then
        local res_arr = safe(function() return pd:get_field("_ResistanceElement") end)
        if res_arr then
            local fr = to_num(safe(function() return res_arr:get_element(0) end))
                or to_num(safe(function() return res_arr[0] end))
            if fr ~= nil then fire_res = fr end
        end
    end

    if cur_hp ~= nil and cur_hp > 0 then
        -- Standard MH defense + fire resistance scaling (~85-95 MV MR equivalent, clamped 18..95 HP; guard chip 25%; floor 1.0 HP)
        local def_mult = 80.0 / (80.0 + math.max(1.0, def))
        local fire_mult = math.max(0.55, math.min(1.35, 1.0 - fire_res * 0.01))
        local dmg = math.max(18, math.min(95, math.floor(500.0 * def_mult * fire_mult + 0.5)))
        if is_guarding then
            dmg = math.max(4, math.floor(dmg * 0.25 + 0.5))
        end
        local next_hp = math.max(1.0, cur_hp - dmg)
        local wrote = safe(function() pd:call("set__vital", next_hp); return true end)
        if not wrote then
            safe(function() pd:set_field("_r_Vital", math.floor(next_hp)) end)
        else
            local cur_rv = to_num(safe(function() return pd:get_field("_r_Vital") end))
            if cur_rv ~= nil then
                local cap_rv = math.floor(next_hp + dmg * 0.5)
                if cur_rv > cap_rv then
                    safe(function() pd:set_field("_r_Vital", cap_rv) end)
                end
            end
        end
    end

    -- Fireblight (20s = 1200 frames @ 60fps, decoupled from Dreadqueen poison scale!):
    -- Respects guard, Fire Res >= 20, Blight Resistance Lv3 (skillId=72; getDamageElementDebuffTime @ 0x1e69c60 only scales Lv1/2),
    -- timed isDebuffPrevention buff (@ 0x2132a30), and Blight Resistance Lv1/2 scaling via getDamageElementDebuffTime.
    local blight_res_lv = get_player_skill_lv(pl, SKILL_BLIGHT_RESISTANCE)
    local blight_immune = is_guarding
        or (fire_res >= 20.0)
        or (blight_res_lv >= 3)
        or (safe(function() return pl:call("isDebuffPrevention") end) == true)
    if not blight_immune then
        local fire_frames = to_num(safe(function() return pl:call("getDamageElementDebuffTime", DK_ROCK_FIREBLIGHT_FRAMES) end))
            or DK_ROCK_FIREBLIGHT_FRAMES
        if fire_frames > 0.0 then
            local cur_fire = to_num(safe(function() return pl:get_field("_FireLDurationTimer") end)) or 0.0
            pcall(function() pl:set_field("_FireLDurationTimer", math.max(cur_fire, fire_frames)) end)
            if cur_fire <= 0.0 then
                pcall(function() pl:set_field("_FireDamageTimer", 0.0) end)
            end
        end
    end

    STATE.dk_rock_last_hit_t = now
    STATE.stats.dk_rock_hits = (STATE.stats.dk_rock_hits or 0) + 1
    if is_guarding then
        dk_broadcast_notice("rock_guard", "【黑炎王】格挡黑炎熔岩弹冲击！")
    elseif blight_immune then
        dk_broadcast_notice("rock_detonate", "【黑炎王】黑炎熔岩弹引爆！（耐性免疫火异常）")
    else
        dk_broadcast_notice("rock_detonate", "【黑炎王】黑炎熔岩弹引爆！承受火焰冲击与火属性异常！")
    end
    return true
end

local function draw_dk_rock_hud()
    if not CONFIG.enabled or not CONFIG.dreadking_hud_notify then return end
    if #STATE.dk_rocks == 0 then return end
    local pm = sdk and sdk.get_managed_singleton and sdk.get_managed_singleton("snow.player.PlayerManager") or nil
    local pl = pm and safe(function() return pm:call("findMasterPlayer") end) or nil
    local pl_pos = pl and read_obj_pos(pl) or nil
    local parts = {}
    local min_fuse = 99.0
    for idx, r in ipairs(STATE.dk_rocks) do
        local f = math.max(0.0, r.fuse or 0.0)
        if f < min_fuse then min_fuse = f end
        local d_str = ""
        if pl_pos and r.pos then
            d_str = string.format(" %.1fm", dist_xz(pl_pos, r.pos))
        end
        parts[#parts + 1] = string.format("#%d: %.1fs%s", idx, f, d_str)
        if draw and type(draw.world_to_screen) == "function" and type(draw.text) == "function" and r.pos then
            local sp = safe(function() return draw.world_to_screen(make_vec3(r.pos.x, r.pos.y + 1.2, r.pos.z)) end)
            if sp and sp.x ~= nil and sp.y ~= nil then
                local col = (f <= 1.2) and 0xFF3333FF or 0xFF33AAFF
                pcall(draw.text, string.format("[黑炎岩 %.1fs]", f), sp.x, sp.y, col)
            end
        end
    end
    local banner = "【黑炎熔岩弹倒计时】 " .. table.concat(parts, "  |  ")
    local color = (min_fuse <= 1.2) and 0xFF3333FF or 0xFF44AAFF
    if draw and type(draw.text) == "function" then
        pcall(draw.text, banner, 420, 72, color)
    end
end

local function str_has_any(s, needles)
    if type(s) ~= "string" or s == "" then return false end
    local lo = s:lower()
    for _, pat in ipairs(needles) do
        if lo:find(pat, 1, true) then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- 1. Dreadqueen Tail-Sever Detector (event-driven hook on setPartsLossBase)
-- ---------------------------------------------------------------------------
local function install_parts_loss_hook()
    local td = sdk.find_type_definition("snow.enemy.EnemyCharacterBase")
    if not td then return false end
    local m = td:get_method("setPartsLossBase(snow.enemy.EnemyDef.PartsGroup, System.Boolean)")
        or td:get_method("setPartsLossBase")
    if not m then return false end

    sdk.hook(m,
        function(args)
            if not CONFIG.enabled or (not CONFIG.dreadqueen_tail_sever and not CONFIG.dreadking_tail_weaken) then return end
            if (STATE.hook_errs.parts_loss or 0) >= 5 then return end
            local ok, err = pcall(function()
                local enemy = sdk.to_managed_object(args[2])
                if not enemy then return end
                local emtype = get_emtype(enemy)
                local grp = to_num(sdk.to_int64(args[3]))
                local raw_loss = args[4]
                local is_loss = (raw_loss == true) or ((to_num(safe(function() return sdk.to_int64(raw_loss) end)) or 0) ~= 0)
                if not is_loss then return end
                if emtype == EMTYPE_DREADQUEEN and CONFIG.dreadqueen_tail_sever and grp == EM001_TAIL_PARTS_GROUP then
                    local st = get_or_init_entry(enemy, emtype)
                    if not st.tail_severed then
                        st.tail_severed = true
                        st.dq_tail_broken = true
                        st.meat_layers[6] = 1
                        st.meat_layers[7] = 1
                        STATE.species_present[emtype] = true
                        STATE.dreadqueen_tail_severed_any = true
                        record_event("Dreadqueen (769) Stage-2 tail severed (PartsGroup=6): stopping new poison clouds, melee Poison(8) downgrade & tail meat Layer 1 active")
                    end
                elseif emtype == EMTYPE_DREADKING and CONFIG.dreadking_tail_weaken and grp == EM002_TAIL_PARTS_GROUP then
                    local st = get_or_init_entry(enemy, emtype)
                    if not st.dk_tail_severed then
                        st.dk_tail_severed = true
                        st.tail_severed = true
                        st.dk_pending_tail_notice = true
                        STATE.dreadking_tail_severed_any = true
                        record_event("Dreadking (1026) tail severed (PartsGroup=7): weakening fire-tail sweeps & fireblight")
                    end
                end
            end)
            if not ok then record_error("parts_loss", err) end
        end,
        function(retval) return retval end
    )
    return true
end

-- ---------------------------------------------------------------------------
-- 1b. Real Two-Layer Meat Softening Double-Hook Stack (DQ P0-1 & DK P0-3)
--     Disassembly-verified [C] (mhrise-image.bin):
--       1) snow.enemy.EnemyCharacterBase:getMeatAdjustValue (RVA 0x1374100, 20B prologue)
--            args[2]=this, args[3]=meatSlot(int), args[4]=attr
--            calls vtable+0x380 (getMeatGroupIndex, 3B stub -> NEVER hook!) then EnemyMeatData:getMeatValue
--       2) snow.enemy.EnemyMeatData:getMeatValue (RVA 0x1156d50, 18B prologue, built-in _MeatGroupInfo.Count bounds check)
--            args[2]=EnemyMeatData, args[3]=meatSlot, args[4]=meatGroupIndex(0 or 1), args[5]=attr
-- ---------------------------------------------------------------------------
local fallback_meat_stack = {}
local fallback_meat_overflow = { n = 0 }
local function get_meat_stack()
    local hst = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
    if hst then
        hst.gu_meat_stack = hst.gu_meat_stack or {}
        hst.gu_meat_overflow = hst.gu_meat_overflow or { n = 0 }
        return hst.gu_meat_stack, hst.gu_meat_overflow
    end
    return fallback_meat_stack, fallback_meat_overflow
end

local function install_meat_layer_hooks()
    local td_ecb = sdk.find_type_definition("snow.enemy.EnemyCharacterBase")
    local td_md  = sdk.find_type_definition("snow.enemy.EnemyMeatData")
    if not td_ecb or not td_md then return false, false end
    local m_adj = td_ecb:get_method("getMeatAdjustValue(snow.enemy.EnemyDef.Meat, snow.enemy.EnemyDef.MeatAttr, snow.enemy.EnemyDef.PartsGroup)")
        or td_ecb:get_method("getMeatAdjustValue")
    local m_val = td_md:get_method("getMeatValue")
    if not m_adj or not m_val then return false, false end

    sdk.hook(m_adj,
        function(args)
            local stack, ovf = get_meat_stack()
            if #stack >= MEAT_STACK_MAX_DEPTH then
                ovf.n = (ovf.n or 0) + 1
                return
            end
            local entry = false
            if CONFIG.enabled and CONFIG.meat_layer_override and (STATE.hook_errs.meat_adjust or 0) < 5 then
                if STATE.species_present[EMTYPE_DREADQUEEN] or STATE.species_present[EMTYPE_DREADKING] then
                    local ok, err = pcall(function()
                        local enemy = sdk.to_managed_object(args[2])
                        if not enemy then return end
                        local emtype = get_emtype(enemy)
                        if emtype ~= EMTYPE_DREADQUEEN and emtype ~= EMTYPE_DREADKING then return end
                        local raw_slot = to_num(safe(sdk.to_int64, args[3])) or to_num(args[3])
                        if raw_slot == nil then return end
                        local slot = raw_slot & 0xFFFFFFFF
                        local st = STATE.enemies[enemy_key(enemy)]
                        local layer_map = (st and st.meat_layers)
                            or MEAT_LAYER_BY_ADDR[safe(function() return enemy:get_address() end)]
                        local layer = layer_map and layer_map[slot] or nil
                        if layer ~= nil and layer > 0 then
                            entry = { slot = slot, layer = layer }
                        end
                    end)
                    if not ok then record_error("meat_adjust", err) end
                end
            end
            stack[#stack + 1] = entry
        end,
        function(retval)
            local stack, ovf = get_meat_stack()
            if (ovf.n or 0) > 0 then
                ovf.n = ovf.n - 1
            elseif #stack > 0 then
                stack[#stack] = nil
            end
            return retval
        end
    )

    sdk.hook(m_val,
        function(args)
            if not CONFIG.enabled or not CONFIG.meat_layer_override then return end
            if (STATE.hook_errs.meat_value or 0) >= 5 then return end
            local stack = get_meat_stack()
            local top = stack[#stack]
            if type(top) ~= "table" or top.layer == nil then return end
            local ok, err = pcall(function()
                local raw_slot = to_num(safe(sdk.to_int64, args[3])) or to_num(args[3])
                if raw_slot == nil then return end
                if (raw_slot & 0xFFFFFFFF) == top.slot then
                    args[4] = sdk.to_ptr(top.layer)
                    STATE.meat_layer_overrides = (STATE.meat_layer_overrides or 0) + 1
                    STATE.stats.meat_layer_overrides = (STATE.stats.meat_layer_overrides or 0) + 1
                    STATE.dirty = true
                end
            end)
            if not ok then record_error("meat_value", err) end
        end,
        nil
    )
    return true, true
end

-- ---------------------------------------------------------------------------
-- 2. Dreadqueen Poison Cloud Spawn + Stage-2 Tail-Sever Shell Suppression
--    (EmShell035 PoisonThorn + EmShell000 _ShellID>=5)
--    Fireballs (EmShell000 _ShellID 0..4) remain untouched after tail sever!
-- ---------------------------------------------------------------------------
local function resolve_dq_from_shell_args(args)
    local track = sdk.to_managed_object(args[2])
    local owner_go = track and safe(function() return track:call("get_Owner") end)
    local owner = get_component(owner_go, TYPE_ECB)
    if owner then
        if get_emtype(owner) == EMTYPE_DREADQUEEN then
            local st = get_or_init_entry(owner, EMTYPE_DREADQUEEN)
            if not st.tail_severed and is_parts_lost(owner, EM001_TAIL_PARTS_GROUP) then
                st.tail_severed = true
                STATE.dreadqueen_tail_severed_any = true
            end
            return owner, st, st.tail_severed == true
        end
        return nil, nil, false
    end
    local mgr = sdk.get_managed_singleton("snow.enemy.EnemyManager")
    if mgr then
        local cnt = to_num(safe(function() return mgr:call("getBossEnemyCount") end)) or 0
        local dq_enemy, dq_st, dq_count = nil, nil, 0
        for i = 0, cnt - 1 do
            local b = safe(function() return mgr:call("getBossEnemy", i) end)
            if b then
                local et = get_emtype(b)
                -- Never risk swallowing or misattributing a vanilla/subspecies/apex Rathian (em001_00/02/07) shell
                if et == 1 or et == 513 or et == 1793 then
                    return nil, nil, false
                end
                if et == EMTYPE_DREADQUEEN then
                    dq_count = dq_count + 1
                    dq_enemy = b
                    dq_st = get_or_init_entry(b, EMTYPE_DREADQUEEN)
                    if not dq_st.tail_severed and is_parts_lost(b, EM001_TAIL_PARTS_GROUP) then
                        dq_st.tail_severed = true
                    end
                end
            end
        end
        -- In dual-Dreadqueen quests (e.g. Q940411), if track:get_Owner() was nil, do not misattribute between twins.
        if dq_count == 1 and dq_enemy and dq_st then
            return dq_enemy, dq_st, dq_st.tail_severed == true
        end
    end
    return nil, nil, false
end

local function install_dq_shell_hook(type_name, err_key, min_shell_id)
    local td = sdk.find_type_definition(type_name)
    if not td then return false end
    local m = td:get_method("createShell(snow.enemy.EnemyCreateShellTrack.ShellCreateInfo)")
        or td:get_method("createShell")
    if not m then return false end

    sdk.hook(m,
        function(args)
            if not CONFIG.enabled then return end
            if not CONFIG.dreadqueen_tail_sever and not CONFIG.dreadqueen_poison_crystals then return end
            if (STATE.hook_errs[err_key] or 0) >= 5 then return end
            local skip = false
            local ok, err = pcall(function()
                local track = sdk.to_managed_object(args[2])
                local info = sdk.to_managed_object(args[3])
                if min_shell_id ~= nil then
                    local sid = info and to_num(safe(function() return info:call("get_ShellID") end))
                    if sid == nil and track then
                        sid = to_num(safe(function() return track:get_field("_ShellID") end))
                    end
                    if sid == nil or sid < min_shell_id then return end
                end
                local dq_enemy, dq_st, is_severed = resolve_dq_from_shell_args(args)
                if dq_enemy == nil then return end
                if CONFIG.dreadqueen_tail_sever and is_severed then
                    skip = true
                    STATE.stats.dq_shells_suppressed = STATE.stats.dq_shells_suppressed + 1
                    STATE.dirty = true
                elseif CONFIG.dreadqueen_poison_crystals then
                    dq_register_crystal(dq_enemy, dq_st, info)
                end
            end)
            if not ok then
                record_error(err_key, err)
                return
            end
            if skip then
                return sdk.PreHookResult.SKIP_ORIGINAL
            end
        end,
        function(retval) return retval end
    )
    return true
end

-- ---------------------------------------------------------------------------
-- 2a. Dreadqueen (769) #8 Tail-Cut / Max-Crystal Dynamic Action Rerouting (GU r1=11/12/13)
--     Hooks EnemyCharacterBase.setActionCode(EmActCategory, UInt16) strictly for
--     emtype == 769 & category == Attack(4), rerouting pure crystal-scatter moves
--     only to verified legal em001_03 FSM ground-attack ActionNos.
-- ---------------------------------------------------------------------------
local function install_dq_action_reroute_hook()
    local td = sdk.find_type_definition("snow.enemy.EnemyCharacterBase")
    if not td then return false end
    local m = td:get_method("setActionCode(snow.enemy.EnemyDef.EmActCategory, System.UInt16)")
        or td:get_method("setActionCode")
    if not m then return false end

    sdk.hook(m,
        function(args)
            if not CONFIG.enabled then return end
            if not CONFIG.dreadqueen_action_reroute and not CONFIG.dreadqueen_poison_crystals then return end
            if (STATE.hook_errs.dq_action_reroute or 0) >= 5 then return end
            local ok, err = pcall(function()
                local enemy = sdk.to_managed_object(args[2])
                if not enemy then return end
                local emtype = get_emtype(enemy)
                if emtype ~= EMTYPE_DREADQUEEN then return end
                local cat = to_num(sdk.to_int64(args[3]))
                local act_no = to_num(sdk.to_int64(args[4]))
                if cat ~= nil then cat = cat & 0xFFFFFFFF end
                if act_no ~= nil then act_no = act_no & 0xFFFF end
                if cat ~= EM_ACT_CATEGORY_ATTACK or act_no == nil then return end

                local st = get_or_init_entry(enemy, emtype)
                if not st.tail_severed and is_parts_lost(enemy, EM001_TAIL_PARTS_GROUP) then
                    st.tail_severed = true
                    st.dq_tail_broken = true
                    STATE.dreadqueen_tail_severed_any = true
                end
                if CONFIG.dreadqueen_action_reroute then
                    local next_act = act_no
                    if st.tail_severed and DQ_SCATTER_REROUTE_TAIL_CUT[act_no] then
                        next_act = DQ_SCATTER_REROUTE_TAIL_CUT[act_no]
                    end
                    if next_act ~= act_no then
                        args[4] = sdk.to_ptr(next_act)
                        STATE.stats.dq_action_reroutes = STATE.stats.dq_action_reroutes + 1
                        record_event(string.format("Dreadqueen (769) action reroute (tail-severed): Attack %d -> %d", act_no, next_act))
                    end
                end
            end)
            if not ok then record_error("dq_action_reroute", err) end
        end,
        function(retval) return retval end
    )
    return true
end

-- ---------------------------------------------------------------------------
-- 2a-2. Dreadqueen (769) #7 Two-Step Antidote vs Instant Herbal Medicine/Powder Cure
--       Hooks snow.player.PlayerQuestBase.useItem(ContentsIdSystem.ItemId)
--       (verified ItemIds: Antidote=68157453, Herbal Medicine=68157915, Herbal Powder=68157916)
-- ---------------------------------------------------------------------------
local function install_dq_item_hook()
    local pq = sdk.find_type_definition("snow.player.PlayerQuestBase")
    if not pq then return false end
    local targets = {}
    local methods = safe(function() return pq:get_methods() end)
    if type(methods) == "table" and #methods > 0 then
        for _, m in ipairs(methods) do
            if safe(function() return m:get_name() end) == "useItem" then
                local ps = safe(function() return m:get_param_types() end) or {}
                if #ps == 0 then
                    targets[#targets + 1] = m
                else
                    for _, p in ipairs(ps) do
                        local pn = safe(function() return p:get_full_name() end) or ""
                        if pn:find("ItemId", 1, true) then
                            targets[#targets + 1] = m
                            break
                        end
                    end
                end
            end
        end
    end
    if #targets == 0 then
        local mu = safe(function() return pq:get_method("useItem(snow.data.ContentsIdSystem.ItemId)") end)
            or safe(function() return pq:get_method("useItem") end)
        if mu then targets[#targets + 1] = mu end
    end
    if #targets == 0 then return false end

    local hooked = 0
    for _, m in ipairs(targets) do
        local ok_h = pcall(sdk.hook, m,
            function(args)
                local hst = thread and thread.get_hook_storage and thread.get_hook_storage()
                if hst then hst.dq_antidote_pl = nil; hst.dq_antidote_dur = nil end
                if not CONFIG.enabled then return end
                if (STATE.hook_errs.dq_item or 0) >= 5 then return end
                if not STATE.species_present[EMTYPE_DREADQUEEN] then return end
                local ok, err = pcall(function()
                    local pl = sdk.to_managed_object(args[2])
                    if pl and safe(function() return pl:call("isMasterPlayer") end) == false then return end
                    local item_id = nil
                    for _, idx in ipairs({ 3, 4 }) do
                        local raw = args[idx]
                        if raw ~= nil then
                            local iv = to_num(safe(sdk.to_int64, raw)) or to_num(raw)
                            if iv ~= nil then
                                local id32 = iv & 0xFFFFFFFF
                                if id32 == ITEM_ANTIDOTE or id32 == ITEM_HERBAL_MEDICINE or id32 == ITEM_HERBAL_POWDER then
                                    item_id = id32
                                    break
                                end
                            end
                        end
                    end
                    if item_id == nil then return end
                    local dp = STATE.dq_deadly_poison
                    if item_id == ITEM_HERBAL_MEDICINE or item_id == ITEM_HERBAL_POWDER then
                        dp.armed = false
                        dp.active = false
                        dp.tier = 0
                        dp.last_written = nil
                        dp.dir = 0
                        dp.interval_est = 0
                        dp.antidote_step_dur = nil
                        STATE.stats.dq_herbal_full_cures = STATE.stats.dq_herbal_full_cures + 1
                        record_event("Dreadqueen (769): Herbal cure (item " .. tostring(item_id) .. ") cleared Deadly Poison in 1 step")
                    elseif item_id == ITEM_ANTIDOTE then
                        local cur_dur = pl and to_num(safe(function() return pl:get_field("_PoisonDurationTimer") end)) or 0
                        local cur_lv = pl and to_num(safe(function() return pl:get_field("_PoisonLv") end)) or 0
                        if CONFIG.dreadqueen_antidote_two_step and dp.armed and (dp.active or (cur_dur > 0 and cur_lv >= 2)) then
                            local saved_dur = math.max(dq_poison_dur(6.0), cur_dur)
                            dp.armed = false
                            dp.active = false
                            dp.tier = 2
                            dp.last_written = nil
                            dp.dir = 0
                            dp.interval_est = 0
                            dp.antidote_step_dur = saved_dur
                            dp.antidote_step_t = os.clock()
                            if hst then
                                hst.dq_antidote_pl = pl
                                hst.dq_antidote_dur = saved_dur
                            end
                            STATE.stats.dq_antidote_downgrades = STATE.stats.dq_antidote_downgrades + 1
                            record_event(string.format("Dreadqueen (769): 1st Antidote downgraded Deadly Poison (2.5x) -> Noxious Poison (1.0x, %.1fs left); drink 2nd Antidote or Herbal to cure", saved_dur))
                        elseif dp.armed or (cur_dur > 0 and cur_lv >= 1) then
                            dp.armed = false
                            dp.active = false
                            dp.antidote_step_dur = nil
                            dp.tier = 0
                            dp.last_written = nil
                            dp.dir = 0
                            dp.interval_est = 0
                            STATE.stats.dq_antidote_full_cures = STATE.stats.dq_antidote_full_cures + 1
                            record_event("Dreadqueen (769): Antidote cured poison completely")
                        end
                    end
                end)
                if not ok then record_error("dq_item", err) end
            end,
            function(retval)
                local hst = thread and thread.get_hook_storage and thread.get_hook_storage()
                local pl = hst and hst.dq_antidote_pl or nil
                local saved_dur = hst and hst.dq_antidote_dur or nil
                if hst then hst.dq_antidote_pl = nil; hst.dq_antidote_dur = nil end
                if pl ~= nil and saved_dur ~= nil then
                    pcall(function()
                        pl:set_field("_PoisonLv", 2)
                        pl:set_field("_PoisonDurationTimer", saved_dur)
                        pl:set_field("_PoisonDamageTimer", dq_poison_tick_init())
                    end)
                end
                return retval
            end
        )
        if ok_h then hooked = hooked + 1 end
    end
    return hooked > 0
end

-- ---------------------------------------------------------------------------
-- 2b. Custom Entity EmSpecies Shell-Packing Bridge
--     Custom entities (e.g. em001_03, EmType 769 = (3<<8)|1, EmSpecies=3) do not
--     have dedicated slots in EnemyShellManagerBase`1.ShellPacking (only 0/1/2/5/7/8).
--     Maps custom EmTypes from gu_newem/entities.json (+ fallback 769 -> 0) to
--     src_species for get_EnemySpecies() and Em%03d_00ShellManager EmSpecies args,
--     strictly leaving vanilla entities (e.g. 1, 513, 1793) untouched.
-- ---------------------------------------------------------------------------
local SPECIES_BRIDGE_ERR_CAP = 8
local VANILLA_EMTYPE_GUARD = {
    [1] = true,    -- em001_00 Rathian
    [513] = true,  -- em001_02 Gold Rathian
    [1793] = true, -- em001_07 Apex Rathian
    [2] = true,    -- em002_00 Rathalos
    [514] = true,  -- em002_02 Silver Rathalos
    [1794] = true, -- em002_07 Apex Rathalos
    [20] = true,   -- em020_00 Shogun Ceanataur
    [32] = true,   -- em032_00 Tigrex
    [37] = true,   -- em037_00 Nargacuga
    [549] = true,  -- em037_02 Lucent Nargacuga
    [57] = true,   -- em057_00 Zinogre
    [1849] = true, -- em057_07 Apex Zinogre
    [81] = true,   -- em081_00 Astalos
}
local species_et_cache = {}
local species_et_cache_n = 0

local function record_bridge_error(key, err)
    local cnt = (STATE.hook_errs[key] or 0) + 1
    STATE.hook_errs[key] = cnt
    if #STATE.errors < 40 then
        STATE.errors[#STATE.errors + 1] = { t = os.clock(), key = key, err = tostring(err) }
    end
    if cnt == SPECIES_BRIDGE_ERR_CAP then
        record_event("species_bridge hook '" .. key .. "' auto-disabled after " .. tostring(SPECIES_BRIDGE_ERR_CAP) .. " errors: " .. tostring(err))
    end
    STATE.dirty = true
end

local function emtype_of_addr(addr)
    if addr == nil or addr == 0 then return -1 end
    local cached = species_et_cache[addr]
    if cached ~= nil then return cached end
    local obj = safe(sdk.to_managed_object, addr)
    local et = obj and get_emtype(obj) or nil
    if et ~= nil and et >= 0 then
        if species_et_cache_n >= 256 then
            species_et_cache = {}
            species_et_cache_n = 0
        end
        species_et_cache[addr] = et
        species_et_cache_n = species_et_cache_n + 1
        return et
    end
    return -1
end

local function collect_methods_chain(type_name, max_depth)
    local td = sdk.find_type_definition(type_name)
    if td == nil then return nil end
    local out, cur, depth = {}, td, 0
    local limit = max_depth or 4
    while cur ~= nil and depth < limit do
        local owner = safe(function() return cur:get_full_name() end) or "?"
        for _, m in ipairs(safe(function() return cur:get_methods() end) or {}) do
            local mname = safe(function() return m:get_name() end) or "?"
            local ps = {}
            for k, p in ipairs(safe(function() return m:get_param_types() end) or {}) do
                ps[k] = safe(function() return p:get_full_name() end) or "?"
            end
            out[#out + 1] = {
                owner = owner,
                name = mname,
                params = ps,
                static = safe(function() return m:is_static() end) == true,
                m = m,
            }
        end
        cur = safe(function() return cur:get_parent_type() end)
        depth = depth + 1
    end
    return out
end

local function install_newem_shell_species_bridge()
    local NEW_SPECIES = {}
    local SAME_GENUS = {}
    local loaded_from_entities = false

    if json and type(json.load_file) == "function" then
        local ok_ent, ent_list = pcall(json.load_file, "gu_newem/entities.json")
        if ok_ent and type(ent_list) == "table" and #ent_list > 0 then
            for _, e in ipairs(ent_list) do
                if type(e) == "table" then
                    local et = tonumber(e.emtype)
                    if et ~= nil and not VANILLA_EMTYPE_GUARD[et] and ((et >> 8) & 0xFF) ~= 0 then
                        loaded_from_entities = true
                        local src_s = tostring(e.src or "")
                        local dst_s = tostring(e.dst or "")
                        local sg_str, sv_str = src_s:match("^em(%d%d%d)_(%d%d)$")
                        local dg_str = dst_s:match("^em(%d%d%d)_")
                        local src_species = tonumber(sv_str) or 0
                        local dst_genus = tonumber(dg_str) or (et & 0xFF)
                        local src_genus = tonumber(sg_str)
                        NEW_SPECIES[et] = {
                            src_species = src_species,
                            genus = dst_genus,
                        }
                        if src_genus ~= nil and dst_genus ~= nil and src_genus == dst_genus then
                            SAME_GENUS[dst_genus] = true
                        end
                    end
                end
            end
        end
    end

    -- Fallbacks for custom Deviants ONLY when entities.json is missing or empty
    if not loaded_from_entities then
        NEW_SPECIES[EMTYPE_DREADQUEEN] = { src_species = 0, genus = 1 }
        SAME_GENUS[1] = true
        NEW_SPECIES[EMTYPE_DREADKING] = { src_species = 0, genus = 2 }
        SAME_GENUS[2] = true
        NEW_SPECIES[EMTYPE_SILVERWIND] = { src_species = 0, genus = 37 }
        SAME_GENUS[37] = true
        NEW_SPECIES[EMTYPE_THUNDERLORD] = { src_species = 0, genus = 57 }
        SAME_GENUS[57] = true
        NEW_SPECIES[1105] = { src_species = 0, genus = 81 }
        SAME_GENUS[81] = true
        NEW_SPECIES[1103] = { src_species = 0, genus = 79 }
    end

    local hooked_count = 0
    local getter_hooked = false
    local mgr_hooked_count = 0

    -- (a) Hook snow.enemy.EnemyCharacterBase:get_EnemySpecies() (0-arg)
    local ecb_methods = collect_methods_chain("snow.enemy.EnemyCharacterBase", 4) or {}
    local m_get_species = nil
    for _, x in ipairs(ecb_methods) do
        if x.name == "get_EnemySpecies" and #x.params == 0 and not x.static then
            m_get_species = x.m
            break
        end
    end
    if m_get_species ~= nil then
        local ok_h = pcall(sdk.hook, m_get_species,
            function(args)
                local st = thread and thread.get_hook_storage and thread.get_hook_storage()
                if st then st.gu_sb_addr = nil end
                if not CONFIG.enabled or not CONFIG.newem_shell_species_bridge then return end
                if (STATE.hook_errs.species_getter or 0) >= SPECIES_BRIDGE_ERR_CAP then return end
                local ok, err = pcall(function()
                    if st then st.gu_sb_addr = sdk.to_int64(args[2]) end
                end)
                if not ok then record_bridge_error("species_getter", err) end
            end,
            function(retval)
                local st = thread and thread.get_hook_storage and thread.get_hook_storage()
                local addr = st and st.gu_sb_addr or nil
                if st then st.gu_sb_addr = nil end
                if addr == nil or addr == 0 then return retval end
                if not CONFIG.enabled or not CONFIG.newem_shell_species_bridge then return retval end
                if (STATE.hook_errs.species_getter or 0) >= SPECIES_BRIDGE_ERR_CAP then return retval end
                local out = retval
                local ok, err = pcall(function()
                    local et = emtype_of_addr(addr)
                    if et < 0 or VANILLA_EMTYPE_GUARD[et] then return end
                    local entry = NEW_SPECIES[et]
                    if entry == nil then return end
                    local orig_raw = sdk.to_int64(retval)
                    if orig_raw == nil then return end
                    local orig = orig_raw & 0xFF
                    if orig ~= entry.src_species then
                        out = sdk.to_ptr(entry.src_species)
                        STATE.species_bridge.getter_overrides = STATE.species_bridge.getter_overrides + 1
                        STATE.dirty = true
                    end
                end)
                if not ok then
                    record_bridge_error("species_getter", err)
                    return retval
                end
                return out
            end
        )
        if ok_h then
            hooked_count = hooked_count + 1
            getter_hooked = true
        end
    end

    -- (b) Hook Em%03d_00ShellManager methods taking an EmSpecies parameter
    local genus_list = {}
    for g in pairs(SAME_GENUS) do
        genus_list[#genus_list + 1] = g
    end
    table.sort(genus_list)

    local hooked_keys = {}
    local genus_td_cache = {}
    local function resolve_mgr_genus(arg_this)
        if not arg_this then return nil end
        local obj = safe(sdk.to_managed_object, arg_this)
        if not obj then return nil end
        local td = safe(function() return obj:get_type_definition() end)
        if not td then return nil end
        local cached = genus_td_cache[td]
        if cached ~= nil then return cached > 0 and cached or nil end
        local fn = safe(function() return td:get_full_name() end) or ""
        local g = tonumber(fn:match("Em(%d%d%d)_"))
        genus_td_cache[td] = g or -1
        return g
    end

    for _, genus in ipairs(genus_list) do
        local tn = string.format("snow.shell.Em%03d_00ShellManager", genus)
        local mlist = collect_methods_chain(tn, 4) or {}
        for _, x in ipairs(mlist) do
            if x.name ~= ".ctor" and x.name ~= ".cctor" and x.name ~= "Finalize" then
                local sp_indices = {}
                for k, p in ipairs(x.params) do
                    if p:find("EmSpecies", 1, true) then
                        sp_indices[#sp_indices + 1] = k
                    end
                end
                if #sp_indices > 0 then
                    local dedup_key = x.owner .. "::" .. x.name .. "(" .. table.concat(x.params, ",") .. ")"
                    if not hooked_keys[dedup_key] then
                        local owner_genus = tonumber(x.owner:match("Em(%d%d%d)_"))
                        if owner_genus ~= nil or not x.static then
                            hooked_keys[dedup_key] = true
                            local base = x.static and 1 or 2
                            local err_key = "species_mgr_" .. string.format("%03d", owner_genus or genus) .. "_" .. x.name .. "_" .. tostring(#x.params)
                            local ok_m = pcall(sdk.hook, x.m,
                                function(args)
                                    if not CONFIG.enabled or not CONFIG.newem_shell_species_bridge then return end
                                    if (STATE.hook_errs[err_key] or 0) >= SPECIES_BRIDGE_ERR_CAP then return end
                                    local ok, err = pcall(function()
                                        local g = owner_genus or resolve_mgr_genus(args[2])
                                        if g == nil then return end
                                        for _, sp_idx in ipairs(sp_indices) do
                                            local raw_sp = sdk.to_int64(args[base + sp_idx])
                                            if raw_sp ~= nil then
                                                local sp = raw_sp & 0xFF
                                                local et = (sp << 8) | g
                                                if not VANILLA_EMTYPE_GUARD[et] then
                                                    local entry = NEW_SPECIES[et]
                                                    if entry ~= nil and sp ~= entry.src_species then
                                                        args[base + sp_idx] = sdk.to_ptr(entry.src_species)
                                                        STATE.species_bridge.mgr_arg_overrides = STATE.species_bridge.mgr_arg_overrides + 1
                                                        STATE.dirty = true
                                                    end
                                                end
                                            end
                                        end
                                    end)
                                    if not ok then record_bridge_error(err_key, err) end
                                end,
                                function(retval) return retval end
                            )
                            if ok_m then
                                hooked_count = hooked_count + 1
                                mgr_hooked_count = mgr_hooked_count + 1
                            end
                        end
                    end
                end
            end
        end
    end

    STATE.species_bridge.getter_hooked = getter_hooked
    STATE.species_bridge.mgr_methods_hooked = mgr_hooked_count
    STATE.species_bridge.hooked_methods = hooked_count
    if getter_hooked and mgr_hooked_count > 0 then
        STATE.species_bridge.scope = "get_EnemySpecies+shell_mgr"
    elseif getter_hooked then
        STATE.species_bridge.scope = "get_EnemySpecies_only"
    elseif mgr_hooked_count > 0 then
        STATE.species_bridge.scope = "shell_mgr_only"
    else
        STATE.species_bridge.scope = "none"
    end
    STATE.dirty = true
    return hooked_count > 0
end

-- ---------------------------------------------------------------------------
-- 3. Unified Combat Hook: PlayerQuestBase.checkCalcDamage_DamageSide(HitInfo)
--    Handles temporary AttackRSData overrides + full post-hook restoration for:
--      - em001_03 (769):  Dreadqueen Stage-1 tail break NoxiousPoison(9) -> Poison(8) + HighPowerFireBall floor
--      - em002_04 (1026): Dreadking Fire(1) & Rise 30/70-calibrated shell floors (<=135 total MV, <=1.08x)
--      - em037_04 (1061): Silverwind enraged 1.10x scaling (native RCOL Bleed 22)
--      - em032_04 (1056): Grimclaw enraged steam-armour damage & roar/steam pressure scaling
--      - em020_04 (1044): Rustrazor Gravios water-beam <-> Glavenus sharpen blade scaling
-- ---------------------------------------------------------------------------
-- Thread-local restore stacks (fallback tables used only if thread.get_hook_storage is unavailable).
local fallback_rs_restore_stack = {}
local fallback_dq_res_lv3_stack = {}
local function get_combat_stacks()
    local hst = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
    if hst then
        hst.dq_rs_restore_stack = hst.dq_rs_restore_stack or {}
        hst.dq_res_lv3_stack = hst.dq_res_lv3_stack or {}
        return hst.dq_rs_restore_stack, hst.dq_res_lv3_stack
    end
    return fallback_rs_restore_stack, fallback_dq_res_lv3_stack
end

local function find_attack_rsdata(hit)
    local shape = safe(function() return hit:call("get_AttackData") end)
    if not shape then return nil, nil, nil end
    local owner_type = to_num(safe(function() return shape:call("get_OwnerType") end))
    local cur = shape
    for _ = 1, 8 do
        cur = safe(function() return cur:call("get_ParentUserData") end)
        if not cur then break end
        local tn = safe(function() return cur:get_type_definition():get_full_name() end) or ""
        if tn:find("AttackRSData", 1, true) then
            local rsn = safe(function() return cur:call("get_Name") end)
            return cur, owner_type, rsn
        end
    end
    return nil, owner_type, nil
end

local function read_rs_num(rs, fields)
    for _, fname in ipairs(fields) do
        local v = to_num(safe(function() return rs:get_field(fname) end))
        if v ~= nil then return v end
    end
    return nil
end

local function write_rs_fields(rs, restores, fields, val)
    for _, fname in ipairs(fields) do
        local cur = to_num(safe(function() return rs:get_field(fname) end))
        if cur ~= nil then
            local ok = pcall(function() rs:set_field(fname, val) end)
            if ok then
                restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
            end
        end
    end
end

local function scale_rs_damage(rs, restores, mult)
    if not mult or mult <= 1.0 then return end
    for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
        local cur = to_num(safe(function() return rs:get_field(fname) end))
        if cur ~= nil and cur > 0 then
            local scaled = clamp_int(cur * mult, cur + 1, 99999)
            local ok = pcall(function() rs:set_field(fname, scaled) end)
            if ok then
                restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
            end
        end
    end
end

local function reduce_rs_damage(rs, restores, mult)
    if not mult or mult <= 0 or mult >= 1.0 then return false end
    local changed = false
    for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
        local cur = to_num(safe(function() return rs:get_field(fname) end))
        if cur ~= nil and cur > 1 then
            local scaled = clamp_int(cur * mult, 1, cur - 1)
            local ok = pcall(function() rs:set_field(fname, scaled) end)
            if ok then
                restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
                changed = true
            end
        end
    end
    return changed
end

local function boost_rs_power(rs, restores, delta)
    for _, fname in ipairs({ "<Power>k__BackingField", "_Power" }) do
        local cur = to_num(safe(function() return rs:get_field(fname) end))
        if cur ~= nil and cur > 0 then
            local nextv = clamp_int(cur + delta, 1, 255)
            if nextv ~= cur then
                local ok = pcall(function() rs:set_field(fname, nextv) end)
                if ok then
                    restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
                end
            end
        end
    end
end

local function ensure_rs_element(rs, restores, elem, min_val)
    local cur_e = read_rs_num(rs, { "<AttackElement>k__BackingField", "_BaseAttackElement" })
    if cur_e == nil or cur_e == ELEM_NONE or cur_e == elem then
        write_rs_fields(rs, restores, { "<AttackElement>k__BackingField", "_BaseAttackElement" }, elem)
        local cur_v = read_rs_num(rs, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" }) or 0
        if cur_v < min_val then
            write_rs_fields(rs, restores, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" }, clamp_int(min_val, 0, 255))
        end
    end
end

local function apply_rs_debuff(rs, restores, debuff_id, value, sec)
    local v_int = clamp_int(value, 0, 255)
    local cur1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
    if cur1 == nil or cur1 == DEBUFF_NONE or cur1 == debuff_id then
        write_rs_fields(rs, restores, { "<DebuffType>k__BackingField", "_BaseDebuffType" }, debuff_id)
        local curv = read_rs_num(rs, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }) or 0
        if curv < v_int then
            write_rs_fields(rs, restores, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }, v_int)
        end
        local curs = read_rs_num(rs, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" }) or 0
        if curs < sec then
            write_rs_fields(rs, restores, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" }, sec)
        end
        return true
    end
    local cur2 = read_rs_num(rs, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" })
    if cur2 == nil or cur2 == DEBUFF_NONE or cur2 == debuff_id then
        write_rs_fields(rs, restores, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" }, debuff_id)
        local curv2 = read_rs_num(rs, { "<DebuffValue2>k__BackingField", "_BaseDebuffValue2" }) or 0
        if curv2 < v_int then
            write_rs_fields(rs, restores, { "<DebuffValue2>k__BackingField", "_BaseDebuffValue2" }, v_int)
        end
        local curs2 = read_rs_num(rs, { "<DebuffSec2>k__BackingField", "_BaseDebuffSec2" }) or 0
        if curs2 < sec then
            write_rs_fields(rs, restores, { "<DebuffSec2>k__BackingField", "_BaseDebuffSec2" }, sec)
        end
        return true
    end
    local cur3 = read_rs_num(rs, { "<DebuffType3>k__BackingField", "_BaseDebuffType3" })
    if cur3 == nil or cur3 == DEBUFF_NONE or cur3 == debuff_id then
        write_rs_fields(rs, restores, { "<DebuffType3>k__BackingField", "_BaseDebuffType3" }, debuff_id)
        local curv3 = read_rs_num(rs, { "<DebuffValue3>k__BackingField", "_BaseDebuffValue3" }) or 0
        if curv3 < v_int then
            write_rs_fields(rs, restores, { "<DebuffValue3>k__BackingField", "_BaseDebuffValue3" }, v_int)
        end
        local curs3 = read_rs_num(rs, { "<DebuffSec3>k__BackingField", "_BaseDebuffSec3" }) or 0
        if curs3 < sec then
            write_rs_fields(rs, restores, { "<DebuffSec3>k__BackingField", "_BaseDebuffSec3" }, sec)
        end
        return true
    end
    return false
end

local function find_active_deviant_by_emtype(target_et)
    for _, st in pairs(STATE.enemies) do
        if st.emtype == target_et then return st end
    end
    return nil
end

local SHELL_SPECIES_MAP = {
    { em_prefix = "em001", deviant = EMTYPE_DREADQUEEN, vanilla = { 1, 513, 1793 }, shell_tokens = { "fireball", "highpowerfireball", "threewayfireball", "poisonthorn", "emshell035", "強化ブレス", "強化火球ブレス", "強化着弾", "燃え残り" } },
    { em_prefix = "em002", deviant = EMTYPE_DREADKING,  vanilla = { 2, 514, 1794 }, shell_tokens = { "百竜必殺技", "高出力", "回り込み放射", "チャージ噛みつき", "大技の予兆", "火球", "爆発", "バーナー", "薙ぎ払いブレス", "ファイアバーナー", "ブレス", "炎幕", "fireball" } },
    { em_prefix = "em020", deviant = EMTYPE_RUSTRAZOR,  vanilla = { 20 } },
    { em_prefix = "em032", deviant = EMTYPE_GRIMCLAW,   vanilla = { 32 } },
    { em_prefix = "em037", deviant = EMTYPE_SILVERWIND, vanilla = { 37, 549 } },
}

local function vanilla_siblings_absent(vanilla_list)
    if type(vanilla_list) == "number" then
        return not STATE.species_present[vanilla_list]
    end
    for _, vet in ipairs(vanilla_list or {}) do
        if STATE.species_present[vet] then return false end
    end
    return true
end

-- live10 BLOCKER 5 fix: Rise enemy fireballs report owner_type == 1 with TYPE_ECB == nil;
-- fall through to TYPE_ESB + name fallback whenever TYPE_ECB is nil regardless of owner_type == 1 vs 2.
local function resolve_attacker(hit, owner_type, rs_name)
    local go = safe(function() return hit:call("get_AttackObject") end)
    if go ~= nil then
        local enemy = get_component(go, TYPE_ECB)
        if enemy ~= nil then
            local et = get_emtype(enemy)
            return enemy, et, et and STATE.enemies[enemy_key(enemy)] or nil
        end
        local shell = get_component(go, TYPE_ESB)
        local owner = shell and safe(function() return shell:call("get_ParentEnemy") end)
        if owner ~= nil then
            local et = get_emtype(owner)
            if et ~= nil then
                return owner, et, STATE.enemies[enemy_key(owner)]
            end
        end
    end
    local go_name = go and safe(function() return go:call("get_Name") end) or ""
    local combined = (tostring(go_name) .. " " .. tostring(rs_name or "")):lower()
    for _, m in ipairs(SHELL_SPECIES_MAP) do
        local st = find_active_deviant_by_emtype(m.deviant)
        if st ~= nil then
            local explicit = combined:find(m.em_prefix .. "_04", 1, true) ~= nil or combined:find(m.em_prefix .. "_03", 1, true) ~= nil
            local species_match = combined:find(m.em_prefix, 1, true) ~= nil
            local tok_match = m.shell_tokens and str_has_any(combined, m.shell_tokens) or false
            if explicit or ((species_match or tok_match) and vanilla_siblings_absent(m.vanilla)) then
                return nil, m.deviant, st
            end
        end
    end
    -- Fallback when generic shell name and exactly one tracked Deviant is active
    local single_st, count = nil, 0
    for _, st in pairs(STATE.enemies) do
        if st.emtype == EMTYPE_DREADQUEEN or st.emtype == EMTYPE_DREADKING or st.emtype == EMTYPE_RUSTRAZOR
            or st.emtype == EMTYPE_GRIMCLAW or st.emtype == EMTYPE_SILVERWIND then
            single_st = st
            count = count + 1
        end
    end
    if count == 1 and single_st ~= nil then
        local no_vanilla = true
        for _, m in ipairs(SHELL_SPECIES_MAP) do
            if m.deviant == single_st.emtype and not vanilla_siblings_absent(m.vanilla) then
                no_vanilla = false
            end
        end
        if no_vanilla then return nil, single_st.emtype, single_st end
    end
    return nil, nil, nil
end

local function reset_dq_deadly_poison()
    local dp = STATE.dq_deadly_poison
    dp.armed = false
    dp.active = false
    dp.tier = 0
    dp.arm_t = 0
    dp.last_written = nil
    dp.dir = 0
    dp.interval_est = 0
    dp.pending_res_lv3_sec = nil
    dp.pending_res_lv3_t = 0
    dp.antidote_step_dur = nil
    dp.antidote_step_t = 0
end

local function install_combat_hook()
    local td = sdk.find_type_definition("snow.player.PlayerQuestBase")
    if not td then return false end
    local m = td:get_method("checkCalcDamage_DamageSide")
    if not m then return false end

    sdk.hook(m,
        function(args)
            local rs_stack, res_lv3_stack = get_combat_stacks()
            local restores = {}
            rs_stack[#rs_stack + 1] = restores
            res_lv3_stack[#res_lv3_stack + 1] = false
            if not CONFIG.enabled then return end
            if (STATE.hook_errs.combat_hook or 0) >= 5 then return end
            local ok, err = pcall(function()
                local pl_hit = sdk.to_managed_object(args[2])
                local hit = sdk.to_managed_object(args[3])
                if not hit then return end
                local rs, owner_type, rs_name = find_attack_rsdata(hit)
                if not rs or (owner_type ~= 1 and owner_type ~= 2) then return end

                local enemy, emtype, st = resolve_attacker(hit, owner_type, rs_name)
                if not emtype then return end

                local bank, mot = read_motion(enemy)

                -- 1. Dreadqueen (769):
                --    - DQ P0-1 Stage-1 Tail Break (or Stage-2 Tail Sever): dynamically downgrade ALL melee
                --      NoxiousPoison(9) -> Poison(8) across all 3 RSData debuff slots (restored post-hook)
                --      and suppress 2.5x Deadly Poison extra tick acceleration
                --    - Intact tail: Poison Res Lv3 (skill 73) downgrades Deadly Poison -> 1.0x NoxiousPoison (GU 0x2f4498);
                --      otherwise arm 2.5x Deadly Poison on master player
                --    - HighPowerFireBall damage boost (68/62/4)
                if emtype == EMTYPE_DREADQUEEN then
                    local d1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
                    local d2 = read_rs_num(rs, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" })
                    local d3 = read_rs_num(rs, { "<DebuffType3>k__BackingField", "_BaseDebuffType3" })
                    local is_poison_hit = (d1 == DEBUFF_NOXIOUS_POISON) or (d2 == DEBUFF_NOXIOUS_POISON) or (d3 == DEBUFF_NOXIOUS_POISON)
                        or str_has_any(rs_name, { "poisonthorn", "emshell035", "毒" })
                    local tail_brk = (st and (st.dq_tail_broken or st.tail_severed)) == true
                    if CONFIG.dreadqueen_tail_sever and tail_brk then
                        local downgraded = false
                        if owner_type == 1 then
                            if d1 == DEBUFF_NOXIOUS_POISON then
                                write_rs_fields(rs, restores, { "<DebuffType>k__BackingField", "_BaseDebuffType" }, DEBUFF_POISON)
                                downgraded = true
                            end
                            if d2 == DEBUFF_NOXIOUS_POISON then
                                write_rs_fields(rs, restores, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" }, DEBUFF_POISON)
                                downgraded = true
                            end
                            if d3 == DEBUFF_NOXIOUS_POISON then
                                write_rs_fields(rs, restores, { "<DebuffType3>k__BackingField", "_BaseDebuffType3" }, DEBUFF_POISON)
                                downgraded = true
                            end
                        end
                        if downgraded or is_poison_hit then
                            -- Stage-1 tail break (or Stage-2 sever): suppress 2.5x Deadly Poison acceleration
                            STATE.dq_deadly_poison.armed = false
                            STATE.dq_deadly_poison.active = false
                            st.poison_downgrades = (st.poison_downgrades or 0) + 1
                            STATE.stats.dq_poison_downgrades = STATE.stats.dq_poison_downgrades + 1
                            STATE.dirty = true
                        end
                    elseif CONFIG.dreadqueen_deadly_poison and not tail_brk then
                        local is_master = pl_hit ~= nil and safe(function() return pl_hit:call("isMasterPlayer") end) == true
                        if is_master and is_poison_hit then
                            local res_lv = get_player_poison_res_lv(pl_hit)
                            local dp = STATE.dq_deadly_poison
                            if CONFIG.dreadqueen_poison_res_lv3_downgrade and res_lv >= 3 then
                                -- GU 0x2f4498: Poison Res Lv3 downgrades Tier 3 Deadly Poison -> 1.0x Noxious Poison
                                local dsec = read_rs_num(rs, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" }) or 16.0
                                local target_sec = dq_poison_dur(math.max(10.0, dsec))
                                dp.armed = false
                                dp.active = false
                                dp.tier = 2
                                dp.last_written = nil
                                dp.dir = 0
                                dp.pending_res_lv3_sec = target_sec
                                dp.pending_res_lv3_t = os.clock()
                                res_lv3_stack[#res_lv3_stack] = { pl = pl_hit, sec = target_sec }
                                STATE.stats.dq_poison_res_lv3_downgrades = STATE.stats.dq_poison_res_lv3_downgrades + 1
                                STATE.dirty = true
                            else
                                dp.armed = true
                                dp.tier = 3
                                dp.arm_t = os.clock()
                                dp.antidote_step_dur = nil
                                STATE.stats.dq_deadly_poison_arms = STATE.stats.dq_deadly_poison_arms + 1
                                STATE.dirty = true
                            end
                        end
                    end

                    -- live10/live11 fix: HighPowerFireBall reads em001_00_shell_collider.rcol.20, so boost damage strictly for emtype == 769 (zero leak onto em001_00)
                    -- Live 173547 gu_sb_hit_probe proved the Rise RSData name is "強化火球ブレス" (not only "強化ブレス")!
                    if CONFIG.dreadqueen_highpower_fireball and type(rs_name) == "string" then
                        local target_dmg = nil
                        if rs_name:find("強化着弾", 1, true) then
                            target_dmg = 68
                        elseif rs_name:find("強化火球ブレス", 1, true) or rs_name:find("強化ブレス", 1, true) then
                            target_dmg = 62
                        elseif rs_name:find("燃え残り", 1, true) then
                            target_dmg = 4
                        end
                        if target_dmg ~= nil then
                            for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
                                local cur = to_num(safe(function() return rs:get_field(fname) end))
                                if cur ~= nil and cur > 0 and cur < target_dmg then
                                    local sok = pcall(function() rs:set_field(fname, target_dmg) end)
                                    if sok then
                                        restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
                                    end
                                end
                            end
                            STATE.stats.dq_fireball_boosts = STATE.stats.dq_fireball_boosts + 1
                            STATE.dirty = true
                        end
                    end

                -- 2. Dreadking (1026) (DK P0-6 calibrated on Rise 30/70 physical+fire split):
                --    - Retail em002_07_shell_collider.rcol.20 carries 30% physical + 70% fire element:
                --      id=2 (fire=56) -> phys floor 28 (84 MV); id=305..308 (fire=49) -> 30 (79 MV);
                --      id=311 (fire=21) -> 18 (39 MV); id=700 (fire=88) -> 45 (133 MV) + _BaseDebuffSec=20.0;
                --      id=303 (el=0/28) -> AttackElement=1 (Fire) + phys floor 26 (54 MV).
                --    - Non-stacking escalation capped at <=1.08x (wings intact 1.05x; enraged head intact heavy 1.08x;
                --      NO 1.15*1.12=1.288 stacking) and total 30/70 MV (phys+fire) strictly capped <= 135!
                --    - Tail-severed fire-tail weakening: 0.85x damage + reduced Fire element/Fireblight on 5:30010 & tail hits.
                --    All writes strictly gated to emtype == 1026 and restored in reverse order in post-hook (0 leak to 2/514/1794).
                elseif emtype == EMTYPE_DREADKING then
                    local base_dmg = read_rs_num(rs, { "<Damage>k__BackingField", "_BaseDamage" }) or 0
                    local is_fire_shell = (owner_type == 2 or owner_type == 1)
                        and (base_dmg > 0)
                        and str_has_any(rs_name, DK_SHELL_TOKENS)
                        and not str_has_any(rs_name, { "燃え残り", "【操獣" })
                    if is_fire_shell then
                        -- DK P0-6: Rise 30/70 physical+fire calibrated floors + id=700 _BaseDebuffSec=20.0 + id=303 AttackElement=1
                        if type(rs_name) == "string" then
                            local floor_dmg, floor_pwr, floor_dv, floor_dsec, fix_fire_elem = nil, nil, nil, nil, false
                            if rs_name:find("百竜必殺技火球着弾爆発", 1, true) then
                                floor_dmg, floor_dv, floor_dsec = 45, 180, 20.0
                            elseif rs_name:find("百竜必殺技火球", 1, true) then
                                floor_dmg, floor_dsec = 32, 20.0
                            elseif rs_name:find("百竜必殺技", 1, true) then
                                floor_dmg, floor_dv, floor_dsec = 45, 180, 20.0
                            elseif rs_name:find("高出力バックジャンプブレス爆発", 1, true) then
                                floor_dmg = 30
                            elseif rs_name:find("高出力バックジャンプブレス火球", 1, true) then
                                floor_dmg, fix_fire_elem = 26, true
                            elseif rs_name:find("高出力ブレス（単発・怒り時）", 1, true)
                                or rs_name:find("高出力ブレス（単発）", 1, true)
                                or rs_name:find("連続高出力ブレス", 1, true)
                                or rs_name:find("高出力", 1, true) then
                                floor_dmg = 30
                            elseif rs_name:find("回り込み放射ブレス", 1, true) then
                                floor_dmg, floor_pwr, floor_dv = 24, 45, 150
                            elseif rs_name:find("チャージ噛みつきブレス", 1, true) then
                                floor_dmg = nil -- retail 63+27=90 / 77+33=110 already calibrated
                            elseif rs_name:find("連続ファイアバーナー", 1, true) or rs_name:find("ファイアバーナー", 1, true) then
                                floor_dmg = 30 -- retail 30+70=100
                            elseif rs_name:find("火球着弾爆発", 1, true) then
                                floor_dmg = 18
                            elseif rs_name:find("薙ぎ払いブレス", 1, true) then
                                floor_dmg = 26
                            elseif rs_name:find("火球", 1, true) then
                                floor_dmg = 28
                            end
                            if fix_fire_elem then
                                ensure_rs_element(rs, restores, ELEM_FIRE, 28)
                            end
                            if floor_dmg ~= nil and base_dmg < floor_dmg then
                                for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
                                    local cur = to_num(safe(function() return rs:get_field(fname) end))
                                    if cur ~= nil and cur > 0 and cur < floor_dmg then
                                        local sok = pcall(function() rs:set_field(fname, floor_dmg) end)
                                        if sok then restores[#restores + 1] = { rs = rs, field = fname, prev = cur } end
                                    end
                                end
                            end
                            if floor_pwr ~= nil then
                                for _, fname in ipairs({ "<Power>k__BackingField", "_Power" }) do
                                    local cur = to_num(safe(function() return rs:get_field(fname) end))
                                    if cur ~= nil and cur > 0 and cur < floor_pwr then
                                        local sok = pcall(function() rs:set_field(fname, floor_pwr) end)
                                        if sok then restores[#restores + 1] = { rs = rs, field = fname, prev = cur } end
                                    end
                                end
                            end
                            if floor_dv ~= nil or floor_dsec ~= nil then
                                local cur_d1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
                                if cur_d1 == DEBUFF_FIRE then
                                    if floor_dv ~= nil then
                                        for _, fname in ipairs({ "<DebuffValue>k__BackingField", "_BaseDebuffValue" }) do
                                            local cur = to_num(safe(function() return rs:get_field(fname) end))
                                            if cur ~= nil and cur < floor_dv then
                                                local sok = pcall(function() rs:set_field(fname, floor_dv) end)
                                                if sok then restores[#restores + 1] = { rs = rs, field = fname, prev = cur } end
                                            end
                                        end
                                    end
                                    if floor_dsec ~= nil then
                                        for _, fname in ipairs({ "<DebuffSec>k__BackingField", "_BaseDebuffSec" }) do
                                            local cur = to_num(safe(function() return rs:get_field(fname) end))
                                            if cur ~= nil and cur < floor_dsec then
                                                local sok = pcall(function() rs:set_field(fname, floor_dsec) end)
                                                if sok then restores[#restores + 1] = { rs = rs, field = fname, prev = cur } end
                                            end
                                        end
                                    end
                                end
                            end
                        end

                        -- Non-stacking multiplier capped strictly <= 1.08x (wings intact 1.05x; enraged head intact heavy 1.08x)
                        local mult = 1.0
                        local wings_intact = (st == nil) or (st.wing_l == 0 and st.wing_r == 0)
                        if CONFIG.dreadking_nuke_threat and wings_intact then
                            mult = math.max(mult, 1.05)
                            if st then st.nuke_escalations = (st.nuke_escalations or 0) + 1 end
                            STATE.stats.dk_nuke_escalations = STATE.stats.dk_nuke_escalations + 1
                            STATE.dirty = true
                        end
                        local is_heavy_blackflame = str_has_any(rs_name, DK_HEAVY_BLACKFLAME_TOKENS)
                        if CONFIG.dreadking_head_blackflame and is_heavy_blackflame
                            and st ~= nil and st.enraged == true and not st.dk_head_broken then
                            mult = math.max(mult, 1.08)
                            boost_rs_power(rs, restores, 6)
                            local cur_d1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
                            if cur_d1 == DEBUFF_FIRE then
                                local cur_dv = read_rs_num(rs, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }) or 0
                                if cur_dv > 0 and cur_dv < 255 then
                                    write_rs_fields(rs, restores, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }, clamp_int(cur_dv + 20, cur_dv, 255))
                                end
                            end
                            st.dk_head_blackflame_hits = (st.dk_head_blackflame_hits or 0) + 1
                            STATE.stats.dk_head_blackflame_hits = STATE.stats.dk_head_blackflame_hits + 1
                            STATE.dirty = true
                        end
                        mult = math.min(mult, 1.08)
                        if mult > 1.0 then
                            local elem_val = read_rs_num(rs, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" }) or 0
                            for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
                                local cur = to_num(safe(function() return rs:get_field(fname) end))
                                if cur ~= nil and cur > 0 then
                                    local mv_cap_phys = (elem_val > 0) and math.max(cur, 135 - elem_val) or 135
                                    local scaled = clamp_int(cur * mult, cur, math.max(cur, mv_cap_phys))
                                    if scaled > cur then
                                        local sok = pcall(function() rs:set_field(fname, scaled) end)
                                        if sok then restores[#restores + 1] = { rs = rs, field = fname, prev = cur } end
                                    end
                                end
                            end
                        end
                    elseif CONFIG.dreadking_tail_weaken and st ~= nil and st.dk_tail_severed and base_dmg > 0 then
                        local is_tail_atk = (bank ~= nil and mot ~= nil
                            and DK_TAIL_WEAKEN_SLOTS[tostring(bank) .. ":" .. tostring(mot)] == true)
                            or str_has_any(rs_name, DK_TAIL_TOKENS)
                        if is_tail_atk then
                            reduce_rs_damage(rs, restores, 0.85)
                            local cur_elem = read_rs_num(rs, { "<AttackElement>k__BackingField", "_BaseAttackElement" })
                            if cur_elem == ELEM_FIRE then
                                local cur_ev = read_rs_num(rs, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" })
                                if cur_ev ~= nil and cur_ev > 0 then
                                    write_rs_fields(rs, restores, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" }, math.max(1, math.floor(cur_ev * 0.5)))
                                end
                            end
                            local cur_d1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
                            if cur_d1 == DEBUFF_FIRE then
                                local cur_dv = read_rs_num(rs, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" })
                                if cur_dv ~= nil and cur_dv > 0 then
                                    write_rs_fields(rs, restores, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }, math.max(1, math.floor(cur_dv * 0.5)))
                                end
                                local cur_ds = read_rs_num(rs, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" })
                                if cur_ds ~= nil and cur_ds > 0 then
                                    write_rs_fields(rs, restores, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" }, cur_ds * 0.5)
                                end
                            end
                            st.dk_tail_weaken_hits = (st.dk_tail_weaken_hits or 0) + 1
                            STATE.stats.dk_tail_weaken_hits = STATE.stats.dk_tail_weaken_hits + 1
                            STATE.dirty = true
                        end
                    end

                -- 3. Silverwind (1061): enraged 1.10x damage scaling (Bleed is native RCOL _BaseDebuffType=22 on L5-v3!)
                elseif emtype == EMTYPE_SILVERWIND and CONFIG.silverwind_enraged_scale then
                    if st and st.enraged then
                        scale_rs_damage(rs, restores, 1.10)
                        st.enraged_hits = (st.enraged_hits or 0) + 1
                        STATE.stats.sw_enraged_hits = STATE.stats.sw_enraged_hits + 1
                        STATE.dirty = true
                    end

                -- 4. Grimclaw (1056): enraged steam-armour / roar-tremor pressure scaling (capped at 1.15x / Power +5)
                elseif emtype == EMTYPE_GRIMCLAW and CONFIG.grimclaw_steam_pressure then
                    if st and st.steam_armour_active then
                        local is_steam_or_roar = (owner_type == 2)
                            or match_bank_mot(EM032_ACTIVE_SLOTS, bank, mot, 5)
                            or match_bank_mot(EM032_ROAR_SLOTS, bank, mot, 8)
                            or str_has_any(rs_name, { "steam", "roar", "crush", "slam", "grimclaw" })
                        local mult = st.damage_scale or 1.05
                        if is_steam_or_roar then
                            mult = math.min(1.15, mult + 0.03)
                            boost_rs_power(rs, restores, 5)
                            -- GU Grimclaw steam/roar attacks have no Defense Down debuff (audit #65 [C])
                        end
                        scale_rs_damage(rs, restores, mult)
                        st.steam_hits = (st.steam_hits or 0) + 1
                        STATE.stats.gc_steam_hits = STATE.stats.gc_steam_hits + 1
                        STATE.dirty = true
                    end

                -- 5. Rustrazor (1044): dual-shell controller (Gravios water-beam <-> Glavenus sharpen blade; native RCOL owns Bleed/Water!)
                elseif emtype == EMTYPE_RUSTRAZOR and CONFIG.rustrazor_dual_shell then
                    local shell_phase = (st and st.shell_phase) or "gravios"
                    local elem = read_rs_num(rs, { "<AttackElement>k__BackingField", "_BaseAttackElement" }) or 0
                    local native_debuff = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" }) or 0
                    if shell_phase == "gravios" then
                        local is_water_beam = (owner_type == 2)
                            or (elem == ELEM_WATER)
                            or match_bank_mot(RUSTRAZOR_WATER_MOTS, bank, mot, 5)
                            or str_has_any(rs_name, { "water", "beam", "hydro", "gravios", "水ブレス" })
                        if is_water_beam then
                            if elem == 0 then ensure_rs_element(rs, restores, ELEM_WATER, 28) end
                            if native_debuff == 0 then apply_rs_debuff(rs, restores, DEBUFF_WATER, 180, 15.0) end
                            scale_rs_damage(rs, restores, 1.15)
                            if st then st.water_hits = (st.water_hits or 0) + 1 end
                            STATE.stats.rr_water_hits = STATE.stats.rr_water_hits + 1
                            STATE.dirty = true
                        end
                    else
                        -- Glavenus sharpen phase: blade hits get 1.15x while native RCOL owns Bleed(22) (no blanket debuff overwrite)
                        local is_blade = (owner_type ~= 2) and (elem ~= ELEM_WATER) and (
                            match_bank_mot(RUSTRAZOR_BLADE_MOTS, bank, mot, 5)
                            or (native_debuff == DEBUFF_BLEED)
                            or str_has_any(rs_name, { "blade", "cleave", "claw", "slash", "glavenus", "rustrazor" })
                        )
                        if is_blade then
                            scale_rs_damage(rs, restores, 1.15)
                            if st then st.bleed_hits = (st.bleed_hits or 0) + 1 end
                            STATE.stats.rr_bleed_hits = STATE.stats.rr_bleed_hits + 1
                            STATE.dirty = true
                        end
                    end
                end

            end)
            if not ok then record_error("combat_hook", err) end
        end,
        function(retval)
            local rs_stack, res_lv3_stack = get_combat_stacks()
            local depth = #rs_stack
            if depth > 0 then
                local list = rs_stack[depth]
                rs_stack[depth] = nil
                for i = #list, 1, -1 do
                    local r = list[i]
                    pcall(function() r.rs:set_field(r.field, r.prev) end)
                end
            end
            local rdepth = #res_lv3_stack
            if rdepth > 0 then
                local pen = res_lv3_stack[rdepth]
                res_lv3_stack[rdepth] = nil
                if type(pen) == "table" and pen.pl ~= nil then
                    pcall(function()
                        local cur_dur = to_num(safe(function() return pen.pl:get_field("_PoisonDurationTimer") end)) or 0
                        local cur_lv = to_num(safe(function() return pen.pl:get_field("_PoisonLv") end)) or 0
                        if cur_dur <= 0 or cur_lv < 2 then
                            pen.pl:set_field("_PoisonLv", 2)
                            pen.pl:set_field("_PoisonDurationTimer", pen.sec)
                            pen.pl:set_field("_PoisonDamageTimer", dq_poison_tick_init())
                        end
                    end)
                end
            end
            return retval
        end
    )
    return true
end

-- ---------------------------------------------------------------------------
-- 4. 2 Hz Boss Poll:
--    - Dreadking (1026) Wing-Break Flash(3) Gate
--    - Silverwind (1061) Non-Fatigued Pitfall(12) Gate + Rage Sync
--    - Grimclaw (1056) Enraged Steam-Armour / Pressure Tracking
--    - Rustrazor (1044) Dual-Shell Phase Controller (Gravios <-> Glavenus)
-- ---------------------------------------------------------------------------
local function set_mot_speed(e, st, rate)
    if rate == nil or math.abs(rate - 1.0) <= 1e-4 then
        if st.applied_mot_rate ~= nil then
            safe(function() e:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
            st.applied_mot_rate = nil
            st.mot_speed_active = false
        end
        return
    end
    if st.applied_mot_rate == nil or math.abs(st.applied_mot_rate - rate) > 1e-4 then
        safe(function() e:call("setEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY, rate) end)
        st.applied_mot_rate = rate
        st.mot_speed_active = true
    end
end

local function switch_rustrazor_phase(e, st, next_phase, reason, now)
    if st.shell_phase == next_phase then return end
    st.shell_phase = next_phase
    st.phase_start_t = now
    st.phase_elapsed = 0.0
    st.phase_switches = (st.phase_switches or 0) + 1
    STATE.stats.rr_phase_switches = STATE.stats.rr_phase_switches + 1
    if next_phase == "glavenus" then
        set_mot_speed(e, st, 1.07)
        record_event("Rustrazor (1044) -> GLAVENUS sharpen phase (" .. reason .. "): blade boost active")
    else
        set_mot_speed(e, st, nil)
        record_event("Rustrazor (1044) -> GRAVIOS water-beam phase (" .. reason .. "): Hydro shell boost active")
    end
end

local function reset_quest_state(clear_meshes_only, live_keys)
    gc_restore_all_meshes(clear_meshes_only == true, live_keys)
    dq_restore_all_meshes(clear_meshes_only == true, live_keys)
    dk_restore_all_meshes(clear_meshes_only == true, live_keys)
    STATE.enemies = {}
    MEAT_LAYER_BY_ADDR = {}
    STATE.species_present = {}
    STATE.meat_layer_overrides = 0
    STATE.stats.meat_layer_overrides = 0
    STATE.dreadqueen_tail_severed_any = false
    STATE.dreadking_tail_severed_any = false
    STATE.dk_hud_notice.msg = ""
    STATE.dk_hud_notice.expires_t = 0.0
    STATE.dk_hud_notice.tag = ""
    STATE.dk_notices_sent = 0
    STATE.stats.dk_nuke_escalations = 0
    STATE.stats.dk_head_blackflame_hits = 0
    STATE.stats.dk_tail_weaken_hits = 0
    STATE.stats.dk_back_breaks = 0
    STATE.stats.dk_wing_breaks = 0
    STATE.stats.dk_head_breaks = 0
    STATE.stats.dk_tail_severs = 0
    STATE.stats.dk_rocks_spawned = 0
    STATE.stats.dk_rocks_detonated = 0
    STATE.stats.dk_rock_hits = 0
    reset_dq_deadly_poison()
    reset_dq_crystals()
    reset_dk_rocks()
    if species_et_cache_n > 0 then
        species_et_cache = {}
        species_et_cache_n = 0
    end
end

local function poll_boss_gimmicks()
    if not CONFIG.enabled then
        gc_restore_all_meshes()
        dq_restore_all_meshes()
        dk_restore_all_meshes()
        return
    end
    if (STATE.hook_errs.poll or 0) >= 5 then
        gc_restore_all_meshes()
        dq_restore_all_meshes()
        dk_restore_all_meshes()
        return
    end
    local now = os.clock()
    if STATE.last_poll ~= 0 and (now - STATE.last_poll) < CONFIG.poll_interval_sec then return end
    STATE.last_poll = now

    local ok, err = pcall(function()
        local mgr = sdk.get_managed_singleton("snow.enemy.EnemyManager")
        if not mgr then return end
        local cnt = to_num(safe(function() return mgr:call("getBossEnemyCount") end)) or 0
        if cnt <= 0 then
            -- Bosses already gone/destroyed on quest exit: clear caches without writing to native via.render.Mesh components
            reset_quest_state(true)
            return
        end

        local seen = {}
        local species_seen = {}
        local dq_severed_any = false
        local dk_severed_any = false
        for i = 0, cnt - 1 do
            local e = safe(function() return mgr:call("getBossEnemy", i) end)
            if e then
                local emtype = get_emtype(e)
                if emtype ~= nil then species_seen[emtype] = true end
                local k = enemy_key(e)
                seen[k] = true

                if emtype == EMTYPE_DREADQUEEN then
                    local st = get_or_init_entry(e, emtype)
                    if not st.tail_severed and is_parts_lost(e, EM001_TAIL_PARTS_GROUP) then
                        st.tail_severed = true
                        st.dq_tail_broken = true
                    end
                    if st.tail_severed then dq_severed_any = true end

                    -- DQ P0-1: Two-Layer Meat Softening via real getMeatAdjustValue + EnemyMeatData:getMeatValue double-hook
                    -- (em001_03_datatune.user.2: [0]=Head->slot 0 L1 21->45, [1]=Back->slot 3 L1 20->38,
                    --  [2]=WingL, [3]=WingR, [4]=Stage-1 Tail Break (or PartsLoss=6) -> slot 6 40->45 & slot 7 20->38)
                    local lvls = safe(function() return e:call("getPartsBreakLevels") end)
                    local lvls_len = get_break_levels_len(lvls)
                    local head_brk = read_break_level(lvls, EM001_HEAD_BREAK_IDX) > 0
                    local back_brk = read_break_level(lvls, EM001_BACK_BREAK_IDX) > 0
                    local tail_brk_lvl = read_break_level(lvls, EM001_TAIL_BREAK_IDX)
                    if tail_brk_lvl == 0 and lvls_len ~= nil and lvls_len > EM001_TAIL_BREAK_SPARSE_IDX then
                        tail_brk_lvl = read_break_level(lvls, EM001_TAIL_BREAK_SPARSE_IDX)
                    end
                    local tail_brk = (tail_brk_lvl > 0) or st.tail_severed
                    st.meat_layers = st.meat_layers or {}
                    if head_brk and st.meat_layers[0] ~= 1 then
                        st.meat_layers[0] = 1
                        if not st.dq_head_broken_announced then
                            st.dq_head_broken_announced = true
                            dk_broadcast_notice("dq_head_break", "【紫毒姬】头部破坏！头部肉质软化 (21->45)！")
                        end
                    end
                    if back_brk and st.meat_layers[3] ~= 1 then
                        st.meat_layers[3] = 1
                        if not st.dq_back_broken_announced then
                            st.dq_back_broken_announced = true
                            dk_broadcast_notice("dq_back_break", "【紫毒姬】背部破坏！背部肉质软化 (20->38)！")
                        end
                    end
                    if tail_brk then
                        if not st.dq_tail_broken then
                            st.dq_tail_broken = true
                            STATE.stats.dq_tail_stage1_breaks = (STATE.stats.dq_tail_stage1_breaks or 0) + 1
                        end
                        st.meat_layers[6] = 1
                        st.meat_layers[7] = 1
                        if not st.dq_tail_broken_announced then
                            st.dq_tail_broken_announced = true
                            dk_broadcast_notice("dq_tail_break", "【紫毒姬】尾部破坏！近战猛毒降级为普通毒，尾尖肉质软化 (20->38)，毒雾球缩小至2.2m！")
                        end
                    end

                    if CONFIG.dreadqueen_wing_flash then
                        local wl = read_break_level(lvls, EM001_WING_BREAK_IDX_L)
                        local wr = read_break_level(lvls, EM001_WING_BREAK_IDX_R)
                        st.wing_l, st.wing_r = wl, wr
                        local want_restrict = (wl == 0 and wr == 0)
                        if st.flash_restricted ~= want_restrict then
                            st.flash_restricted = want_restrict
                            if want_restrict then
                                safe(function() e:call("onRestrictActivateConditionDamage", COND_FLASH) end)
                                record_event("Dreadqueen (769) wings intact (L=0, R=0): Flash immunity ACTIVE")
                            else
                                safe(function() e:call("offRestrictActivateConditionDamage", COND_FLASH) end)
                                record_event(string.format("Dreadqueen (769) wing broken (L=%d, R=%d): Flash immunity LIFTED", wl, wr))
                            end
                        end
                    end

                    -- DQ P0-8: Enraged Dark-Purple/Violet-Crimson Breathing Glow (default ON, pause-safe, skips ^eye)
                    local prev_enraged = st.enraged
                    local angry = safe(function() return e:call("isAngerLead") end)
                    local bank, mot = read_motion(e)
                    local frame = read_motion_frame(e)
                    local mot_changed = (st.last_mot_bank == nil)
                        or (bank ~= st.last_mot_bank) or (mot ~= st.last_mot_id) or (frame ~= st.last_mot_frame)
                    st.last_mot_bank, st.last_mot_id, st.last_mot_frame = bank, mot, frame

                    if type(angry) == "boolean" then
                        st.enraged = angry
                        if angry and not prev_enraged then
                            dq_upgrade_crystals_on_enrage(k)
                        end
                        if CONFIG.dq_mesh_breath and CONFIG.dreadqueen_enraged_glow then
                            if angry then
                                if not st.dq_glow_active then
                                    st.dq_glow_active = true
                                    st.dq_glow_phase = 0.0
                                    dq_apply_mesh_breath(e, k, st.dq_glow_phase)
                                elseif mot_changed then
                                    st.dq_glow_phase = (st.dq_glow_phase or 0.0) + 0.9
                                    dq_apply_mesh_breath(e, k, st.dq_glow_phase)
                                end
                            else
                                if st.dq_glow_active then
                                    st.dq_glow_active = false
                                    dq_apply_mesh_breath(e, k, nil)
                                end
                            end
                        else
                            if st.dq_glow_active then
                                st.dq_glow_active = false
                                dq_apply_mesh_breath(e, k, nil)
                            end
                        end
                    end

                elseif emtype == EMTYPE_DREADKING then
                    local st = get_or_init_entry(e, emtype)
                    local angry = safe(function() return e:call("isAngerLead") end)
                    local bank, mot = read_motion(e)
                    local frame = read_motion_frame(e)
                    local mot_changed = (st.last_mot_bank == nil)
                        or (bank ~= st.last_mot_bank) or (mot ~= st.last_mot_id) or (frame ~= st.last_mot_frame)
                    st.last_mot_bank, st.last_mot_id, st.last_mot_frame = bank, mot, frame
                    if type(angry) == "boolean" then
                        st.enraged = angry
                        -- DK P2-1: Enraged Obsidian/Crimson Rim & Emissive Breathing Glow (pause-safe, skips ^eye)
                        if CONFIG.dk_mesh_breath then
                            if angry then
                                if not st.dk_glow_active then
                                    st.dk_glow_active = true
                                    st.dk_glow_phase = 0.0
                                    dk_apply_mesh_breath(e, k, st.dk_glow_phase)
                                elseif mot_changed then
                                    st.dk_glow_phase = (st.dk_glow_phase or 0.0) + 0.9
                                    dk_apply_mesh_breath(e, k, st.dk_glow_phase)
                                end
                            else
                                if st.dk_glow_active then
                                    st.dk_glow_active = false
                                    dk_apply_mesh_breath(e, k, nil)
                                end
                            end
                        elseif st.dk_glow_active then
                            st.dk_glow_active = false
                            dk_apply_mesh_breath(e, k, nil)
                        end
                    end

                    -- Verified from em002_04_datatune.user.2 [C]:
                    --   break[0]=g0 (Back -> meatSlot 2 L1 38/38/45 WEX!), break[1]=g1 (WingL), break[2]=g2 (WingR), break[3]=g6 (Head -> meatSlot 0 L1 55/50/35)
                    local lvls = safe(function() return e:call("getPartsBreakLevels") end)
                    local lvls_len = get_break_levels_len(lvls)
                    local bl = read_break_level(lvls, EM002_BACK_BREAK_IDX)
                    local wl = read_break_level(lvls, EM002_WING_BREAK_IDX_L)
                    local wr = read_break_level(lvls, EM002_WING_BREAK_IDX_R)
                    st.dk_back_break = bl
                    st.wing_l, st.wing_r = wl, wr
                    st.meat_layers = st.meat_layers or {}

                    -- DK P0-3: Back break (idx=0) -> meatSlot 2 Layer 1 (21/21/15 -> 38/38/45, unlocks ranged 45 WEX!)
                    if bl > 0 then
                        st.dk_back_broken = true
                        st.meat_layers[2] = 1
                        if not st.dk_back_broken_announced then
                            st.dk_back_broken_announced = true
                            STATE.stats.dk_back_breaks = (STATE.stats.dk_back_breaks or 0) + 1
                            dk_broadcast_notice("back_break", "【黑炎王】背部破坏！背甲软化(38/38/45)，远程弹药弱点特效已解锁！")
                        end
                    end

                    -- Wing break flash gate + instant HUD/chat notice
                    local wings_broken = (wl > 0 or wr > 0)
                    if wings_broken and not st.dk_wing_broken_announced then
                        st.dk_wing_broken_announced = true
                        STATE.stats.dk_wing_breaks = STATE.stats.dk_wing_breaks + 1
                        dk_broadcast_notice("wing_break", "【黑炎王】翼膜破损！闪光弹已生效，滞空黑炎威压减弱！")
                    end
                    if CONFIG.dreadking_wing_flash then
                        local want_restrict = not wings_broken
                        if st.flash_restricted ~= want_restrict then
                            st.flash_restricted = want_restrict
                            if want_restrict then
                                safe(function() e:call("onRestrictActivateConditionDamage", COND_FLASH) end)
                                record_event("Dreadking (1026) wings intact: Flash immunity ACTIVE")
                            else
                                safe(function() e:call("offRestrictActivateConditionDamage", COND_FLASH) end)
                                record_event(string.format("Dreadking (1026) wing broken (L=%d, R=%d): Flash immunity LIFTED", wl, wr))
                            end
                        end
                    elseif st.flash_restricted then
                        st.flash_restricted = false
                        safe(function() e:call("offRestrictActivateConditionDamage", COND_FLASH) end)
                        record_event("Dreadking (1026) wing-flash gate disabled: Flash immunity LIFTED")
                    end

                    -- DK P0-3: Head break (dense[3] / sparse _PartsGroup=6) -> meatSlot 0 Layer 1 (45/40/30 -> 55/50/35) & disables enraged boost
                    local head_idx = (lvls_len ~= nil and lvls_len > EM002_HEAD_BREAK_SPARSE_IDX)
                        and EM002_HEAD_BREAK_SPARSE_IDX or EM002_HEAD_BREAK_IDX
                    local hl = read_break_level(lvls, head_idx)
                    st.dk_head_break = hl
                    if hl > 0 then
                        st.dk_head_broken = true
                        st.meat_layers[0] = 1
                        if not st.dk_head_broken_announced then
                            st.dk_head_broken_announced = true
                            STATE.stats.dk_head_breaks = STATE.stats.dk_head_breaks + 1
                            dk_broadcast_notice("head_break", "【黑炎王】头部破坏！头部肉质软化(55/50/35)，怒气黑炎强化已永久解除！")
                        end
                    end

                    -- Tail sever (_PartsGroup=7) weakens aerial/ground fire-tail sweeps
                    if not st.dk_tail_severed and is_parts_lost(e, EM002_TAIL_PARTS_GROUP) then
                        st.dk_tail_severed = true
                        st.tail_severed = true
                        st.dk_pending_tail_notice = true
                    end
                    if st.dk_tail_severed then dk_severed_any = true end
                    if st.dk_pending_tail_notice and not st.dk_tail_severed_announced then
                        st.dk_pending_tail_notice = false
                        st.dk_tail_severed_announced = true
                        STATE.stats.dk_tail_severs = STATE.stats.dk_tail_severs + 1
                        dk_broadcast_notice("tail_sever", "【黑炎王】断尾成功！火尾横扫与焰尾威胁大幅削弱！")
                    end

                elseif emtype == EMTYPE_SILVERWIND then
                    local st = get_or_init_entry(e, emtype)
                    local angry = safe(function() return e:call("isAngerLead") end)
                    if type(angry) == "boolean" then st.enraged = angry end
                    if CONFIG.silverwind_calm_pitfall then
                        local tired = is_enemy_tired(e)
                        local want_restrict = not tired -- immune to Pitfall unless exhausted (get_StaminaParam():isEnable())
                        if st.pitfall_restricted ~= want_restrict then
                            st.pitfall_restricted = want_restrict
                            if want_restrict then
                                safe(function() e:call("onRestrictActivateConditionDamage", COND_FALL_TRAP) end)
                                record_event("Silverwind (1061) non-fatigued: Pitfall trap immunity ACTIVE")
                            else
                                safe(function() e:call("offRestrictActivateConditionDamage", COND_FALL_TRAP) end)
                                record_event("Silverwind (1061) fatigued: Pitfall trap VULNERABLE")
                            end
                        end
                    end

                elseif emtype == EMTYPE_GRIMCLAW then
                    if not CONFIG.grimclaw_steam_pressure then
                        gc_apply_mesh_preset(e, k, "calm")
                    else
                        local st = get_or_init_entry(e, emtype)
                        local lvls = safe(function() return e:call("getPartsBreakLevels") end)
                        local len = lvls and (
                            to_num(safe(function() return lvls:get_size() end))
                            or to_num(safe(function() return lvls:get_Count() end))
                            or (type(lvls) == "table" and ((lvls[0] ~= nil) and (#lvls + 1) or #lvls) or nil)
                        ) or nil
                        if lvls and not st.lvls_len_logged then
                            st.lvls_len_logged = true
                            record_event("Grimclaw (1056) getPartsBreakLevels len=" .. tostring(len))
                        end
                        local use_dense = (len ~= nil and len <= 3) or (type(lvls) == "table" and lvls[3] == nil and len == nil)
                        local idx_l = use_dense and EM032_CLAW_BREAK_DENSE_IDX_L or EM032_CLAW_BREAK_IDX_L
                        local idx_r = use_dense and EM032_CLAW_BREAK_DENSE_IDX_R or EM032_CLAW_BREAK_IDX_R
                        st.claw_l = read_break_level(lvls, idx_l)
                        st.claw_r = read_break_level(lvls, idx_r)
                        local claws_broken = (st.claw_l > 0 and st.claw_r > 0)
                        local angry = safe(function() return e:call("isAngerLead") end)
                        local bank, mot = read_motion(e)
                        local frame = read_motion_frame(e)
                        local mot_changed = (st.last_mot_bank == nil)
                            or (bank ~= st.last_mot_bank) or (mot ~= st.last_mot_id) or (frame ~= st.last_mot_frame)
                        st.last_mot_bank, st.last_mot_id, st.last_mot_frame = bank, mot, frame
                        if type(angry) == "boolean" then
                            local prev_active = st.steam_armour_active
                            st.enraged = angry
                            if angry then
                                st.steam_armour_active = true
                                local cap = claws_broken and 0.65 or 1.0
                                if mot_changed then
                                    st.steam_pressure = math.min(cap, (st.steam_pressure or 0) + 0.12)
                                else
                                    st.steam_pressure = math.min(cap, st.steam_pressure or 0)
                                end
                                st.damage_scale = 1.05 + 0.07 * st.steam_pressure
                                set_mot_speed(e, st, 1.06)
                                if CONFIG.gc_mesh_glow then
                                    local preset = (st.steam_pressure >= 0.50 and not claws_broken) and "rage_peak" or "rage_warm"
                                    gc_apply_mesh_preset(e, k, preset)
                                else
                                    gc_apply_mesh_preset(e, k, "calm")
                                end
                            else
                                st.steam_armour_active = false
                                if mot_changed then
                                    st.steam_pressure = math.max(0.0, (st.steam_pressure or 0) - 0.18)
                                end
                                st.damage_scale = 1.0
                                set_mot_speed(e, st, nil)
                                gc_apply_mesh_preset(e, k, "calm")
                            end
                            if prev_active ~= st.steam_armour_active then
                                record_event(string.format("Grimclaw (1056) steam-armour %s (pressure=%.2f, scale=%.2fx)",
                                    st.steam_armour_active and "ACTIVE (enraged)" or "COOLED (calm)",
                                    st.steam_pressure, st.damage_scale))
                            end
                        end
                    end

                elseif emtype == EMTYPE_RUSTRAZOR and CONFIG.rustrazor_dual_shell then
                    local st = get_or_init_entry(e, emtype)
                    local lvls = safe(function() return e:call("getPartsBreakLevels") end)
                    local len = lvls and (
                        to_num(safe(function() return lvls:get_size() end))
                        or to_num(safe(function() return lvls:get_Count() end))
                        or (type(lvls) == "table" and #lvls or nil)
                    ) or nil
                    if lvls and not st.lvls_len_logged then
                        st.lvls_len_logged = true
                        record_event("Rustrazor (1044) getPartsBreakLevels len=" .. tostring(len))
                    end
                    local idxs = (len ~= nil and len <= 6) and EM020_SHELL_BREAK_DENSE_IDXS or EM020_SHELL_BREAK_IDXS
                    local ssum = 0
                    for _, idx in ipairs(idxs) do
                        ssum = ssum + read_break_level(lvls, idx)
                    end
                    local shell_broke = ssum > (st.shell_break_sum or 0)
                    st.shell_break_sum = ssum

                    local bank, mot = read_motion(e)
                    local frame = read_motion_frame(e)
                    local anim_key = string.format("%s:%s:%s", tostring(bank), tostring(mot), tostring(frame))
                    local dt = math.min(1.0, math.max(0.0, now - (st.last_poll_t or now)))
                    st.last_poll_t = now
                    if st.last_anim_key ~= nil and anim_key ~= st.last_anim_key then
                        st.phase_elapsed = (st.phase_elapsed or 0.0) + dt
                    end
                    st.last_anim_key = anim_key
                    local angry = safe(function() return e:call("isAngerLead") end)
                    local elapsed = st.phase_elapsed or 0.0

                    if shell_broke then
                        local target = (st.shell_phase == "gravios") and "glavenus" or "gravios"
                        switch_rustrazor_phase(e, st, target, "shell-break", now)
                    elseif match_bank_mot(RUSTRAZOR_GLAVENUS_TRIGGER_MOTS, bank, mot, 5) and st.shell_phase ~= "glavenus" then
                        switch_rustrazor_phase(e, st, "glavenus", "blade-cleave", now)
                    elseif type(angry) == "boolean" and angry and not st.enraged and elapsed >= 15.0 then
                        local target = (st.shell_phase == "gravios") and "glavenus" or "gravios"
                        switch_rustrazor_phase(e, st, target, "enrage-swap", now)
                    elseif elapsed >= CONFIG.rustrazor_phase_sec then
                        local target = (st.shell_phase == "gravios") and "glavenus" or "gravios"
                        switch_rustrazor_phase(e, st, target, "cycle", now)
                    end
                    if type(angry) == "boolean" then st.enraged = angry end
                end
            end
        end

        for k in pairs(STATE.enemies) do
            if not seen[k] then
                -- Departed/despawned boss: drop cached native mesh references without writing to possibly destroyed components
                GC_MESH_CACHE[k] = nil
                DQ_MESH_CACHE[k] = nil
                DK_MESH_CACHE[k] = nil
                STATE.enemies[k] = nil
            end
        end
        STATE.species_present = species_seen
        STATE.dreadqueen_tail_severed_any = dq_severed_any
        STATE.dreadking_tail_severed_any = dk_severed_any
        if not species_seen[EMTYPE_DREADQUEEN] then
            reset_dq_deadly_poison()
            reset_dq_crystals()
            dq_restore_all_meshes(true)
        end
        if not species_seen[EMTYPE_DREADKING] then
            STATE.dk_hud_notice.msg = ""
            STATE.dk_hud_notice.expires_t = 0.0
            STATE.dk_hud_notice.tag = ""
            reset_dk_rocks()
            dk_restore_all_meshes(true)
        end
    end)
    if not ok then
        record_error("poll", err)
        if (STATE.hook_errs.poll or 0) >= 5 then
            gc_restore_all_meshes()
            dq_restore_all_meshes()
            dk_restore_all_meshes()
        end
    end
end

-- Unit-agnostic, pause-safe Dreadqueen Deadly Poison ("剧毒") native timer acceleration (live10 MAJOR 1 fix):
-- Accelerates PlayerQuestBase._PoisonDamageTimer by +1.5 * d_nat (total 2.5x native NoxiousPoison tick speed ~15 HP/s)
-- using Capcom's own updatePoisonDamage() -> zero direct HP writes, instant cure on Antidote/Herbal Medicine/Poison Res Lv3.
local function tick_dq_deadly_poison()
    if not CONFIG.enabled or not CONFIG.dreadqueen_deadly_poison then return end
    if (STATE.hook_errs.dq_poison or 0) >= 5 then return end
    local dp = STATE.dq_deadly_poison
    local has_pending = (dp.pending_res_lv3_sec ~= nil) or (dp.antidote_step_dur ~= nil)
    if not dp.armed and not has_pending then return end
    if not STATE.species_present[EMTYPE_DREADQUEEN] then
        reset_dq_deadly_poison()
        return
    end
    local ok, err = pcall(function()
        local pm = sdk.get_managed_singleton("snow.player.PlayerManager")
        if not pm then return end
        local pl = safe(function() return pm:call("findMasterPlayer") end)
        if not pl then return end
        local tn = safe(function() return pl:get_type_definition():get_full_name() end) or ""
        if tn == "snow.player.PlayerLobbyBase" then
            reset_dq_deadly_poison()
            return
        end
        local now = os.clock()
        local dur = to_num(safe(function() return pl:get_field("_PoisonDurationTimer") end))
        local lv = to_num(safe(function() return pl:get_field("_PoisonLv") end))
        local cur = to_num(safe(function() return pl:get_field("_PoisonDamageTimer") end))
        if dur == nil or lv == nil or cur == nil then return end

        -- Auto-calibrate poison timer units on first observed native poison tick:
        -- vanilla Rise poison duration is ~15-30s (seconds) or ~900-1800 (60fps frames).
        if not dp.unit_calibrated and dur > 120.0 then
            dp.dur_scale = 60.0
            dp.unit_calibrated = true
            record_event(string.format("Dreadqueen (769): calibrated _PoisonDurationTimer scale=60 (frame-based; observed dur=%.1f, dmg_timer=%.1f)", dur, cur))
        end

        -- Apply deferred 1.0x Noxious Poison if Rise's Poison Res Lv3 or 1st Antidote cleared it a frame late
        if dp.pending_res_lv3_sec ~= nil then
            if (now - (dp.pending_res_lv3_t or 0)) <= 0.25 then
                if dur <= 0 or lv < 2 then
                    pcall(function() pl:set_field("_PoisonLv", 2) end)
                    pcall(function() pl:set_field("_PoisonDurationTimer", dp.pending_res_lv3_sec) end)
                    pcall(function() pl:set_field("_PoisonDamageTimer", dq_poison_tick_init()) end)
                end
            end
            dp.pending_res_lv3_sec = nil
        end
        if dp.antidote_step_dur ~= nil then
            if (now - (dp.antidote_step_t or 0)) <= 0.15 then
                if dur <= 0 or lv < 2 then
                    pcall(function() pl:set_field("_PoisonLv", 2) end)
                    pcall(function() pl:set_field("_PoisonDurationTimer", dp.antidote_step_dur) end)
                    pcall(function() pl:set_field("_PoisonDamageTimer", dq_poison_tick_init()) end)
                    dp.antidote_step_dur = nil
                end
            else
                dp.antidote_step_dur = nil
            end
        end
        if not dp.armed then return end

        if dur > 0 and lv >= 2 then
            dp.active = true
            if dp.last_written == nil then
                dp.last_written = cur
                return
            end
            local d_nat = cur - dp.last_written
            local ad = math.abs(d_nat)
            if ad < 1e-6 then
                return
            end
            if dp.dir == 0 then
                if ad <= 0.5 or (cur > 1.0 and ad <= 5.0) then
                    dp.dir = (d_nat > 0) and 1 or -1
                    dp.interval_est = math.max(dp.interval_est, cur, dp.last_written)
                end
                dp.last_written = cur
                return
            end
            local same_dir = (dp.dir > 0 and d_nat > 0) or (dp.dir < 0 and d_nat < 0)
            local step_cap = math.max(0.25, 0.25 * math.max(dp.interval_est, cur, 1.0))
            if same_dir and ad < step_cap then
                local next_t = cur + 1.5 * d_nat
                if dp.dir < 0 and next_t < 0.0 then next_t = 0.0 end
                pcall(function() pl:set_field("_PoisonDamageTimer", next_t) end)
                dp.last_written = next_t
                dp.interval_est = math.max(dp.interval_est, cur, next_t)
            else
                if not same_dir then
                    STATE.stats.dq_deadly_poison_ticks = STATE.stats.dq_deadly_poison_ticks + 1
                    STATE.dirty = true
                end
                dp.interval_est = math.max(dp.interval_est, cur, dp.last_written)
                dp.last_written = cur
            end
        else
            if dp.active or (now - dp.arm_t) > 0.5 then
                reset_dq_deadly_poison()
            end
        end
    end)
    if not ok then record_error("dq_poison", err) end
end

-- DQ P0-3: MHGU-aligned Lingering Poison Smoke Clouds (cap=2 FIFO, ttl=7.5s, pulse=1.0s, r=3.25m intact / 2.20m tail-broken, visible world EFX 250-35, ZERO wind detonation)
local function tick_dq_crystals()
    if not CONFIG.enabled or not CONFIG.dreadqueen_poison_crystals then
        if #STATE.dq_crystals > 0 then reset_dq_crystals() end
        return
    end
    if (STATE.hook_errs.dq_crystals or 0) >= 5 then return end
    if not STATE.species_present[EMTYPE_DREADQUEEN] then
        if #STATE.dq_crystals > 0 then reset_dq_crystals() end
        return
    end
    local now = os.clock()
    local aura = STATE.dq_crystal_aura
    if aura.last_tick_t ~= 0 and (now - aura.last_tick_t) < 0.1 then return end
    local raw_dt = (aura.last_tick_t ~= 0) and math.min(0.5, math.max(0.0, now - aura.last_tick_t)) or 0.1
    aura.last_tick_t = now

    local ok, err = pcall(function()
        local mgr = sdk.get_managed_singleton("snow.enemy.EnemyManager")
        local advancing = false
        local saw_frame_reader = false
        local dq_by_key = {}
        local any_dq = nil
        if mgr then
            local cnt = to_num(safe(function() return mgr:call("getBossEnemyCount") end)) or 0
            for i = 0, cnt - 1 do
                local b = safe(function() return mgr:call("getBossEnemy", i) end)
                if b and get_emtype(b) == EMTYPE_DREADQUEEN then
                    local bk = enemy_key(b)
                    dq_by_key[bk] = b
                    any_dq = any_dq or b
                    local st = get_or_init_entry(b, EMTYPE_DREADQUEEN)
                    local bank, mot = read_motion(b)
                    local frame = read_motion_frame(b)
                    if frame ~= nil then
                        saw_frame_reader = true
                        if st.dq_crystal_last_frame == nil
                            or frame ~= st.dq_crystal_last_frame
                            or bank ~= st.dq_crystal_last_bank
                            or mot ~= st.dq_crystal_last_mot then
                            advancing = true
                        end
                        st.dq_crystal_last_frame = frame
                        st.dq_crystal_last_bank = bank
                        st.dq_crystal_last_mot = mot
                        -- Non-zero-frame tail-whip / somersault / tail-drag poison cloud spawn (never spawns on frame 0!)
                        if not st.tail_severed and bank ~= nil and mot ~= nil and frame > 0 then
                            local mkey = tostring(bank) .. ":" .. tostring(mot)
                            local spec = DQ_POISON_CLOUD_SLOTS[mkey]
                            if spec and frame >= spec.min_f and frame <= spec.max_f then
                                if st.dq_cloud_last_key ~= mkey and (now - (st.dq_cloud_last_spawn_t or -10.0)) >= 1.2 then
                                    st.dq_cloud_last_key = mkey
                                    st.dq_cloud_last_spawn_t = now
                                    dq_register_crystal(b, st, nil)
                                end
                            elseif not spec or frame < spec.min_f then
                                if st.dq_cloud_last_key == mkey then st.dq_cloud_last_key = nil end
                            end
                        end
                    end
                end
            end
        end

        if #STATE.dq_crystals == 0 then
            aura.in_aura = false
            aura.active_tier = 0
            aura.nearest_dist = nil
            return
        end

        local active_dt = (saw_frame_reader and not advancing) and 0.0 or raw_dt
        if active_dt <= 0.0 then return end

        local pulse_sec = CONFIG.dq_crystal_pulse_sec or 1.0
        for _, c in ipairs(STATE.dq_crystals) do
            c.ttl = (c.ttl or 0.0) - active_dt
            c.pulse_accum = (c.pulse_accum or 0.0) + active_dt
            -- Main-thread world EFX spawn / refresh
            local owner_e = dq_by_key[c.owner_key] or any_dq
            local owner_st = c.owner_key and STATE.enemies[c.owner_key] or nil
            local tail_brk = (owner_st and (owner_st.dq_tail_broken or owner_st.tail_severed)) == true
            c.radius = tail_brk and (CONFIG.dq_crystal_broken_radius or 2.20) or (CONFIG.dq_crystal_aura_radius or 3.25)
            if c.ttl > 0 and owner_e then
                local need_efx = c.efx_pending or (c.efx == nil)
                    or (safe(function() return c.efx:call("get_isFinished") end) == true)
                if need_efx then
                    c.efx_pending = false
                    local scale = tail_brk and 0.95 or 1.35
                    c.efx = spawn_world_efx(owner_e, DQ_CLOUD_EFX_CID, DQ_CLOUD_EFX_EID, c.pos, scale)
                end
            end
        end
        prune_dq_crystals()
        if #STATE.dq_crystals == 0 then
            aura.in_aura = false
            aura.active_tier = 0
            aura.nearest_dist = nil
            return
        end

        local pm = sdk.get_managed_singleton("snow.player.PlayerManager")
        local pl = pm and safe(function() return pm:call("findMasterPlayer") end) or nil
        local pl_pos = pl and read_obj_pos(pl) or nil
        if not pl_pos then return end

        local best_tier = 0
        local nearest = math.huge
        local pulse_ready = false
        for _, c in ipairs(STATE.dq_crystals) do
            local r = c.radius or (CONFIG.dq_crystal_aura_radius or 3.25)
            local d = dist3(pl_pos, c.pos)
            if d < nearest then nearest = d end
            if d <= r then
                if c.tier > best_tier then best_tier = c.tier end
                if (c.pulse_accum or 0.0) >= pulse_sec then
                    c.pulse_accum = c.pulse_accum - pulse_sec
                    pulse_ready = true
                end
            elseif (c.pulse_accum or 0.0) >= pulse_sec then
                c.pulse_accum = c.pulse_accum - pulse_sec
            end
        end
        aura.nearest_dist = (nearest < math.huge) and nearest or nil
        if best_tier > 0 then
            aura.in_aura = true
            aura.active_tier = best_tier
            local rate = (best_tier >= 3 and 100.0) or (best_tier == 2 and 70.0) or 50.0
            aura.buildup = (aura.buildup or 0.0) + rate * active_dt
            if pulse_ready or aura.buildup >= 100.0 then
                aura.buildup = 0.0
                if dq_inflict_poison_tier(pl, best_tier, "poison_cloud_pulse") then
                    STATE.stats.dq_crystal_aura_procs = STATE.stats.dq_crystal_aura_procs + 1
                    record_event(string.format("Dreadqueen (769) poison cloud pulse proc (Tier %d, dist=%.2fm)", best_tier, nearest))
                end
            end
        else
            aura.in_aura = false
            aura.active_tier = 0
            aura.buildup = math.max(0.0, (aura.buildup or 0.0) - 25.0 * active_dt)
        end
    end)
    if not ok then record_error("dq_crystals", err) end
end

-- DK P0-2: Dreadking Delayed Blackflame Lava Rock Ticker (10 Hz, pause-safe)
--   - 5:30009 (f118/f170/f232): -45 / 0 / +35 deg staggered triangle (4.8s / 3.9s / 2.9s)
--   - 5:30011 (f10) / 5:30012 (f66): single delayed rock (4.2s) with anti-spam cooldown & tired guard
local function tick_dk_rocks()
    if not CONFIG.enabled or not CONFIG.dreadking_blackflame_rocks then
        if #STATE.dk_rocks > 0 then reset_dk_rocks() end
        return
    end
    if (STATE.hook_errs.dk_rocks or 0) >= 5 then return end
    if not STATE.species_present[EMTYPE_DREADKING] then
        if #STATE.dk_rocks > 0 then reset_dk_rocks() end
        return
    end
    local now = os.clock()
    if STATE.dk_rock_last_tick_t ~= 0 and (now - STATE.dk_rock_last_tick_t) < 0.1 then return end
    local raw_dt = (STATE.dk_rock_last_tick_t ~= 0) and math.min(0.5, math.max(0.0, now - STATE.dk_rock_last_tick_t)) or 0.1
    STATE.dk_rock_last_tick_t = now

    local ok, err = pcall(function()
        local mgr = sdk.get_managed_singleton("snow.enemy.EnemyManager")
        local pm = sdk.get_managed_singleton("snow.player.PlayerManager")
        local pl = pm and safe(function() return pm:call("findMasterPlayer") end) or nil
        local pl_pos = pl and read_obj_pos(pl) or nil
        local advancing = false
        local saw_frame_reader = false
        local dk_by_key = {}
        local any_dk = nil

        if mgr then
            local cnt = to_num(safe(function() return mgr:call("getBossEnemyCount") end)) or 0
            for i = 0, cnt - 1 do
                local b = safe(function() return mgr:call("getBossEnemy", i) end)
                if b and get_emtype(b) == EMTYPE_DREADKING then
                    local bk = enemy_key(b)
                    dk_by_key[bk] = b
                    any_dk = any_dk or b
                    local st = get_or_init_entry(b, EMTYPE_DREADKING)
                    local bank, mot = read_motion(b)
                    local frame = read_motion_frame(b)
                    if frame ~= nil then
                        saw_frame_reader = true
                        if st.dk_rock_last_frame == nil
                            or frame ~= st.dk_rock_last_frame
                            or bank ~= st.dk_rock_last_bank
                            or mot ~= st.dk_rock_last_mot then
                            advancing = true
                        end
                        st.dk_rock_last_frame = frame
                        st.dk_rock_last_bank = bank
                        st.dk_rock_last_mot = mot
                    end
                    -- Spawn rocks strictly on valid non-zero breath frames & when not fatigued
                    if bank ~= nil and mot ~= nil and frame ~= nil and frame > 0 and not is_enemy_tired(b) then
                        if bank == DK_TRIPLE_ROCK_BANK and mot == DK_TRIPLE_ROCK_MOT then
                            if frame < 100 then
                                st.dk_triple_fired = nil
                            end
                            local can_start_cast = (st.dk_triple_fired ~= nil)
                                or ((now - (st.dk_triple_last_cast_t or -20.0)) >= (CONFIG.dk_rock_triple_cooldown_sec or 12.0))
                            if can_start_cast then
                                for _, stg in ipairs(DK_TRIPLE_ROCK_STAGES) do
                                    if frame >= stg.min_f and frame <= stg.max_f then
                                        st.dk_triple_fired = st.dk_triple_fired or {}
                                        if not st.dk_triple_fired[stg.idx] then
                                            st.dk_triple_fired[stg.idx] = true
                                            if stg.idx == 1 or (now - (st.dk_triple_last_cast_t or -20.0)) >= (CONFIG.dk_rock_triple_cooldown_sec or 12.0) then
                                                st.dk_triple_last_cast_t = now
                                            end
                                            dk_spawn_rock(b, st, stg.angle_deg, stg.dist, stg.fuse, stg.blast_r, false, stg.tag, pl_pos)
                                        end
                                    end
                                end
                            end
                        else
                            st.dk_triple_fired = nil
                            local mkey = tostring(bank) .. ":" .. tostring(mot)
                            local sspec = DK_SINGLE_ROCK_SLOTS[mkey]
                            if sspec and frame >= sspec.min_f and frame <= sspec.max_f then
                                if st.dk_single_last_key ~= mkey and (now - (st.dk_single_last_spawn_t or -20.0)) >= (CONFIG.dk_rock_cooldown_sec or 8.0) then
                                    st.dk_single_last_key = mkey
                                    st.dk_single_last_spawn_t = now
                                    dk_spawn_rock(b, st, sspec.angle_deg, sspec.dist, CONFIG.dk_rock_single_ttl_sec or sspec.fuse, sspec.blast_r, sspec.aerial, sspec.tag, pl_pos)
                                end
                            elseif not sspec or frame < sspec.min_f then
                                if st.dk_single_last_key == mkey then st.dk_single_last_key = nil end
                            end
                        end
                    end
                end
            end
        end

        if #STATE.dk_rocks == 0 then return end
        local active_dt = (saw_frame_reader and not advancing) and 0.0 or raw_dt
        if active_dt <= 0.0 then return end

        for _, r in ipairs(STATE.dk_rocks) do
            r.fuse = (r.fuse or 0.0) - active_dt
            r.efx_refresh_accum = (r.efx_refresh_accum or 0.0) + active_dt
            local owner_e = dk_by_key[r.owner_key] or any_dk
            if r.fuse <= 0.0 then
                r.detonated = true
                finish_world_efx(r.efx_ring)
                finish_world_efx(r.efx_core)
                r.efx_ring = nil
                r.efx_core = nil
                if owner_e then
                    spawn_world_efx(owner_e, DK_ROCK_EFX_CID, DK_ROCK_BOOM_EID, r.pos, 1.0)
                end
                STATE.stats.dk_rocks_detonated = (STATE.stats.dk_rocks_detonated or 0) + 1
                record_event(string.format("Dreadking (1026) blackflame rock #%d (%s) DETONATED (r=%.1fm)", r.id, r.tag, r.blast_r))
                if pl and pl_pos and dist_xz(pl_pos, r.pos) <= (r.blast_r or 10.0) and math.abs((pl_pos.y or 0) - (r.pos.y or 0)) <= 4.5 then
                    dk_apply_rock_detonation_hit(pl, r)
                end
                STATE.dirty = true
            elseif owner_e and r.efx_refresh_accum >= 1.1 then
                r.efx_refresh_accum = 0.0
                if r.efx_ring == nil or safe(function() return r.efx_ring:call("get_isFinished") end) == true then
                    r.efx_ring = spawn_world_efx(owner_e, DK_ROCK_EFX_CID, DK_ROCK_RING_EID, r.pos, 1.0)
                end
                if r.efx_core == nil or safe(function() return r.efx_core:call("get_isFinished") end) == true then
                    r.efx_core = spawn_world_efx(owner_e, DK_ROCK_EFX_CID, DK_ROCK_CORE_EID, r.pos, 1.15)
                end
            end
        end
        prune_dk_rocks()
    end)
    if not ok then record_error("dk_rocks", err) end
end

-- Install hooks once at script load (when SDK is available)
if sdk and type(sdk.find_type_definition) == "function" and type(sdk.hook) == "function" then
    STATE.hooks_installed.parts_loss        = install_parts_loss_hook()
    local m_adj_ok, m_val_ok                = install_meat_layer_hooks()
    STATE.hooks_installed.meat_adjust       = m_adj_ok
    STATE.hooks_installed.meat_value        = m_val_ok
    STATE.hooks_installed.dq_shell035       = install_dq_shell_hook("snow.enemy.Em001_07_CreateEmShell035Track", "dq_shell035", nil)
    STATE.hooks_installed.dq_shell000       = install_dq_shell_hook("snow.enemy.Em001_00_CreateEmShell000Track", "dq_shell000", 5)
    STATE.hooks_installed.dq_action_reroute = install_dq_action_reroute_hook()
    STATE.hooks_installed.dq_item           = install_dq_item_hook()
    STATE.hooks_installed.species_bridge    = install_newem_shell_species_bridge()
    STATE.hooks_installed.combat_hook       = install_combat_hook()
end
record_event(string.format("initialized (parts_loss=%s, meat=%s/%s, dq_shell035=%s, dq_shell000=%s, dq_reroute=%s, dq_item=%s, species_bridge=%s[%s:getter=%s,mgr=%d], combat_hook=%s)",
    tostring(STATE.hooks_installed.parts_loss),
    tostring(STATE.hooks_installed.meat_adjust),
    tostring(STATE.hooks_installed.meat_value),
    tostring(STATE.hooks_installed.dq_shell035),
    tostring(STATE.hooks_installed.dq_shell000),
    tostring(STATE.hooks_installed.dq_action_reroute),
    tostring(STATE.hooks_installed.dq_item),
    tostring(STATE.hooks_installed.species_bridge),
    tostring(STATE.species_bridge.scope),
    tostring(STATE.species_bridge.getter_hooked),
    STATE.species_bridge.mgr_methods_hooked or 0,
    tostring(STATE.hooks_installed.combat_hook)))

if re and type(re.on_frame) == "function" then
    re.on_frame(function()
        poll_boss_gimmicks()
        tick_dq_deadly_poison()
        tick_dq_crystals()
        tick_dk_rocks()
        draw_dk_hud_notice()
        draw_dk_rock_hud()
        flush_state(false)
    end)
end

if re and type(re.on_draw_ui) == "function" then
    re.on_draw_ui(function()
        if imgui.tree_node("GU Deviant Combat Gimmicks (L5.0)") then
            local c0, v0 = imgui.checkbox("Enable Deviant Gimmicks", CONFIG.enabled)
            if c0 then CONFIG.enabled = v0 end
            local c0m, v0m = imgui.checkbox("DQ/DK Part-Break Two-Layer Meat Softening (Double-Hook)", CONFIG.meat_layer_override)
            if c0m then CONFIG.meat_layer_override = v0m end
            local c0b, v0b = imgui.checkbox("Custom EmSpecies Getter Bridge (get_EnemySpecies only)", CONFIG.newem_shell_species_bridge)
            if c0b then CONFIG.newem_shell_species_bridge = v0b end
            local c1, v1 = imgui.checkbox("Dreadqueen (769): 2-Stage Tail Break Poison(8) & Sever Cloud Stop", CONFIG.dreadqueen_tail_sever)
            if c1 then CONFIG.dreadqueen_tail_sever = v1 end
            local c1b, v1b = imgui.checkbox("Dreadqueen (769): Authentic Deadly Poison (2.5x DoT)", CONFIG.dreadqueen_deadly_poison)
            if c1b then CONFIG.dreadqueen_deadly_poison = v1b end
            local c1c, v1c = imgui.checkbox("Dreadqueen (769): HighPowerFireBall Damage Boost", CONFIG.dreadqueen_highpower_fireball)
            if c1c then CONFIG.dreadqueen_highpower_fireball = v1c end
            local c1d, v1d = imgui.checkbox("Dreadqueen (769): Unbroken-Wing Flash Immunity (#6)", CONFIG.dreadqueen_wing_flash)
            if c1d then CONFIG.dreadqueen_wing_flash = v1d end
            local c1e, v1e = imgui.checkbox("Dreadqueen (769): MHGU Poison Smoke Clouds (cap=2, 7.5s, 2.2-3.25m, EFX)", CONFIG.dreadqueen_poison_crystals)
            if c1e then CONFIG.dreadqueen_poison_crystals = v1e end
            local c1f, v1f = imgui.checkbox("Dreadqueen (769): Poison Res Lv3 -> 1.0x Noxious Downgrade (#7)", CONFIG.dreadqueen_poison_res_lv3_downgrade)
            if c1f then CONFIG.dreadqueen_poison_res_lv3_downgrade = v1f end
            local c1f2, v1f2 = imgui.checkbox("Dreadqueen (769): 2-Step Antidote Hardcore Override (default OFF)", CONFIG.dreadqueen_antidote_two_step)
            if c1f2 then CONFIG.dreadqueen_antidote_two_step = v1f2 end
            local c1g, v1g = imgui.checkbox("Dreadqueen (769): Tail-Cut Action Reroute (#8, default OFF)", CONFIG.dreadqueen_action_reroute)
            if c1g then CONFIG.dreadqueen_action_reroute = v1g end
            local c1h, v1h = imgui.checkbox("Dreadqueen (769): Enraged Mesh Breath Glow (default ON)", CONFIG.dq_mesh_breath)
            if c1h then
                CONFIG.dq_mesh_breath = v1h
                CONFIG.dreadqueen_enraged_glow = v1h
                if not v1h then dq_restore_all_meshes() end
            end
            local c2, v2 = imgui.checkbox("Dreadking (1026): Wing-Break Flash Immunity Gate", CONFIG.dreadking_wing_flash)
            if c2 then CONFIG.dreadking_wing_flash = v2 end
            local c2b, v2b = imgui.checkbox("Dreadking (1026): Wing-Intact Fire Shell Boost (1.05x, cap<=135 MV)", CONFIG.dreadking_nuke_threat)
            if c2b then CONFIG.dreadking_nuke_threat = v2b end
            local c2c, v2c = imgui.checkbox("Dreadking (1026): Head-Intact Enraged Blackflame Boost (1.08x, non-stacking)", CONFIG.dreadking_head_blackflame)
            if c2c then CONFIG.dreadking_head_blackflame = v2c end
            local c2d, v2d = imgui.checkbox("Dreadking (1026): Tail-Sever Fire-Tail Weakening", CONFIG.dreadking_tail_weaken)
            if c2d then CONFIG.dreadking_tail_weaken = v2d end
            local c2r, v2r = imgui.checkbox("Dreadking (1026): Delayed Blackflame Lava Rocks & 5:30009 Triangle (cap=3)", CONFIG.dreadking_blackflame_rocks)
            if c2r then CONFIG.dreadking_blackflame_rocks = v2r end
            local c2g, v2g = imgui.checkbox("Dreadking (1026): Enraged Obsidian/Crimson Mesh Glow (default ON)", CONFIG.dk_mesh_breath)
            if c2g then
                CONFIG.dk_mesh_breath = v2g
                if not v2g then dk_restore_all_meshes() end
            end
            local c2e, v2e = imgui.checkbox("Dreadking (1026): Part-Break & Lava Rock HUD Notifications", CONFIG.dreadking_hud_notify)
            if c2e then CONFIG.dreadking_hud_notify = v2e end
            local c3, v3 = imgui.checkbox("Silverwind (1061): Non-Fatigued Pitfall Immunity (fatigued vulnerable)", CONFIG.silverwind_calm_pitfall)
            if c3 then CONFIG.silverwind_calm_pitfall = v3 end
            local c3b, v3b = imgui.checkbox("Silverwind (1061): Enraged 1.10x Scaling (Native RCOL Bleed)", CONFIG.silverwind_enraged_scale)
            if c3b then CONFIG.silverwind_enraged_scale = v3b end
            local c4, v4 = imgui.checkbox("Grimclaw (1056): Steam-Armour & Roar Pressure Scaling", CONFIG.grimclaw_steam_pressure)
            if c4 then CONFIG.grimclaw_steam_pressure = v4 end
            local c4b, v4b = imgui.checkbox("Grimclaw (1056): Enraged Mesh Glow Shader Override (default OFF)", CONFIG.gc_mesh_glow)
            if c4b then
                CONFIG.gc_mesh_glow = v4b
                if not v4b then gc_restore_all_meshes() end
            end
            local c5, v5 = imgui.checkbox("Rustrazor (1044): Dual-Shell Phase Controller", CONFIG.rustrazor_dual_shell)
            if c5 then CONFIG.rustrazor_dual_shell = v5 end
            imgui.text(string.format("Hooks: parts_loss=%s | meat=%s/%s(ov=%d) | 035=%s | 000>=5=%s | reroute=%s | item=%s | bridge=%s(getter=%s,mgr=%d) | combat=%s",
                tostring(STATE.hooks_installed.parts_loss),
                tostring(STATE.hooks_installed.meat_adjust),
                tostring(STATE.hooks_installed.meat_value),
                STATE.meat_layer_overrides or 0,
                tostring(STATE.hooks_installed.dq_shell035),
                tostring(STATE.hooks_installed.dq_shell000),
                tostring(STATE.hooks_installed.dq_action_reroute),
                tostring(STATE.hooks_installed.dq_item),
                tostring(STATE.species_bridge.scope),
                tostring(STATE.species_bridge.getter_hooked),
                STATE.species_bridge.mgr_methods_hooked or 0,
                tostring(STATE.hooks_installed.combat_hook)))
            imgui.text("MP Note: " .. tostring(STATE.dq_deadly_poison.mp_note))
            for _, st in pairs(STATE.enemies) do
                if st.emtype == EMTYPE_DREADQUEEN then
                    imgui.text(string.format("Dreadqueen (769) tail=%s | wings L=%d R=%d (Flash %s) | clouds=%d/2 (aura=%.0f%%)",
                        st.tail_severed and "SEVERED(Poison8,0cloud)" or (st.dq_tail_broken and "BROKEN(Poison8,2.2m)" or "INTACT(2.5x,3.25m)"),
                        st.wing_l or 0, st.wing_r or 0,
                        st.flash_restricted and "IMMUNE" or "VULN",
                        #STATE.dq_crystals, STATE.dq_crystal_aura.buildup or 0))
                elseif st.emtype == EMTYPE_DREADKING then
                    imgui.text(string.format("Dreadking (1026) back=%s | wings L=%d R=%d (Flash %s) | head=%s | tail=%s | rage=%s | rocks=%d/3 | esc=%d bf=%d tw=%d",
                        st.dk_back_broken and "BROKEN(45WEX)" or "INTACT",
                        st.wing_l or 0, st.wing_r or 0,
                        st.flash_restricted and "IMMUNE" or "VULNERABLE",
                        st.dk_head_broken and "BROKEN(L1)" or "INTACT",
                        st.dk_tail_severed and "CUT" or "INTACT",
                        st.enraged and "YES" or "NO",
                        #STATE.dk_rocks,
                        st.nuke_escalations or 0, st.dk_head_blackflame_hits or 0, st.dk_tail_weaken_hits or 0))
                elseif st.emtype == EMTYPE_SILVERWIND then
                    imgui.text(string.format("Silverwind (1061) Pitfall: %s | Enraged 1.10x hits=%d",
                        st.pitfall_restricted and "IMMUNE (non-fatigued)" or "VULNERABLE (fatigued)", st.enraged_hits or 0))
                elseif st.emtype == EMTYPE_GRIMCLAW then
                    imgui.text(string.format("Grimclaw (1056) Steam-Armour: %s | P=%.2f | x%.2f",
                        st.steam_armour_active and "ACTIVE" or "CALM", st.steam_pressure or 0, st.damage_scale or 1))
                elseif st.emtype == EMTYPE_RUSTRAZOR then
                    imgui.text(string.format("Rustrazor (1044) Shell: %s (switches=%d, water=%d, bleed=%d)",
                        tostring(st.shell_phase), st.phase_switches or 0, st.water_hits or 0, st.bleed_hits or 0))
                end
            end
            imgui.tree_pop()
        end
    end)
end

local function revert_live_boss_overrides()
    local live_keys = {}
    local em = sdk and sdk.get_managed_singleton and sdk.get_managed_singleton("snow.enemy.EnemyManager") or nil
    if not em then return live_keys end
    local cnt = to_num(safe(function() return em:call("getBossEnemyCount") end)) or 0
    for i = 0, cnt - 1 do
        local e = safe(function() return em:call("getBossEnemy", i) end)
        local k = e and enemy_key(e) or nil
        if k then live_keys[k] = true end
        local st = k and STATE.enemies[k] or nil
        if e and st then
            if st.applied_mot_rate ~= nil then
                set_mot_speed(e, st, nil)
            end
            if st.flash_restricted then
                st.flash_restricted = false
                safe(function() e:call("offRestrictActivateConditionDamage", COND_FLASH) end)
            end
            if st.pitfall_restricted then
                st.pitfall_restricted = false
                safe(function() e:call("offRestrictActivateConditionDamage", COND_FALL_TRAP) end)
            end
        end
    end
    return live_keys
end

if re and type(re.on_script_reset) == "function" then
    re.on_script_reset(function()
        local live_keys = safe(revert_live_boss_overrides) or {}
        safe(reset_quest_state, false, live_keys)
    end)
end
