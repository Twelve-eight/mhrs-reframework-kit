--[[
gu_em060_04_redhelm.lua -- Runtime Mechanics & Shell Species Controller for our independent custom
entity `em060_04` (Redhelm Arzuros / 红兜青熊兽, EmType 1084, entities.json index 123, host em060_00).

Scope & Guarantees:
  1. Strictly scoped to `EmType == 1084` (`em060_04` in `reframework/data/gu_newem/entities.json`).
     Explicitly rejects vanilla Arzuros (`EmType == 60`, `em060_00`) and Apex Arzuros (`EmType == 1852`,
     `em060_07`) at every entry point so host & sibling monsters remain 100% untouched.
  2. Native `Em060_00` `EmSpecies` Runtime Bridge (`gu_deviant_gimmicks.lua §2b` live-verified pattern):
     - Scans ONLY native `snow.shell.Em060_00ShellManager` (target species `0`, `sdk.to_ptr(0)`)
       across its inheritance chain for methods taking an `EmSpecies` parameter and rewrites ONLY
       `EmSpecies == 4` (`(1084 >> 8) & 0xff`), leaving `0` (vanilla) and `7` (Apex) 100% untouched
       with zero cross-species `Em060_07ShellManager` dependency or misfire risk.
     - `EnemyCharacterBase:get_EnemySpecies()` post-hook returns `sdk.to_ptr(0)` strictly for
       `EmType == 1084`.
  3. Authentic MHGU Redhelm Enrage & Foreleg-Break Calibration (`uEm060_00` `vt[79]` / `dttune` parity):
     - Polls active bosses at 4 Hz in `re.on_application_entry("UpdateBehavior")` (zero hot base-class
       update hooks), reads rage via `isAngerLead()` (fallback `isAnger()`), reads motion bank via
       `getMotionBankID_Layer(0)` / `layer:call("get_MotionBankID")`, checks ONLY the front-claw break
       index via `em:call("getPartsBreakLevels")` (dense `[0]` for 1-entry `em060_04_datatune.user.2`
       or sparse `[2]` for `_PartsGroup = 2`, zero `0..7` wildcard), and applies/resets motion speed via
       live-verified `setEnemyMotSpeed(5, 1.06)` / `resetEnemyMotSpeed(5)`.
  4. Safety: `CONFIG.enabled` early-return guard, `pcall`-wrapped hook bodies, `MAX_ERRORS = 5`
     automatic circuit breaker, zero raw `retval:` calls (`audit-lua-hooks.mjs` clean).
]]

local TAG = "[gu_em060_04_redhelm]"
local MAX_ERRORS = 5

local EMTYPE_REDHELM = 1084 -- (4 << 8) | 60, Enums_Internal.hpp:112274
local EMTYPE_ARZUROS = 60   -- em060_00 host (explicitly excluded)
local EMTYPE_APEX    = 1852 -- em060_07 Apex Arzuros (explicitly excluded)
local REDHELM_SPECIES = 4   -- (1084 >> 8) & 0xFF
local MOT_SPEED_UNIQUE_ENERGY = 5 -- snow.enemy.EnemyDef.EnemyMotSpeedType.UniqueEnergy (Enums_Internal.hpp:45769)

-- em060_04_datatune.user.2 _enemyPartsBreakDataList: single entry [0] -> _PartsGroup = 2 (Forelegs)
local FORELEG_BREAK_DENSE_IDX  = 0
local FORELEG_BREAK_SPARSE_IDX = 2

local CONFIG = {
    enabled = true,
    poll_sec = 0.25,
    enrage_claw_speed = 1.06,      -- MHGU Redhelm enraged vacuum-claw pressure when forelegs intact
    broken_claw_speed = 1.00,      -- Restores baseline tempo once armored forelegs (group 2) break
}

if not CONFIG.enabled then
    return
end

-- Bank 05 custom Redhelm vacuum-claw / multi-dab / diving slam slots
local REDHELM_CLAW_MOTS = {
    [30001] = true, -- 9:1  Boulder/Comet Scoop Throw
    [30002] = true, -- 9:2  Enraged Wide Claw Swipe
    [30003] = true, -- 9:3  Vacuum-Claw Crouch Windup
    [30004] = true, -- 9:4  Upward Vacuum-Claw Scoop Wave 1
    [30005] = true, -- 9:5  Turn-Around Heavy Overhead Slam
    [30006] = true, -- 9:6  Multi-Dab Claw Combo 1
    [30007] = true, -- 9:7  Multi-Dab Claw Combo 2
    [30008] = true, -- 9:8  Multi-Dab Claw Combo 3
    [30009] = true, -- 9:9  Advancing Claw Slash + Debris
    [30010] = true, -- 9:10 Turn-Around Scoop Windup
    [30011] = true, -- 9:11 Upward Vacuum-Claw Double Scoop Finisher
    [30014] = true, -- 9:14 Diving Butt/Claw Shockwave Slam
}

local STATE = {
    session = os.date("%Y%m%d_%H%M%S"),
    disabled = false,
    disabled_reason = nil,
    errors = 0,
    emtype = EMTYPE_REDHELM,
    emtype_source = "default-1084",
    hooks = {
        species_get = false,
        shell00_req = false,
        shell_methods_hooked = 0,
        tutorial_guard = false,
        poll_registered = false,
    },
    stats = {
        shell00_bridged = 0,
        species_getter_bridged = 0,
        tutorial_guards_triggered = 0,
        enrage_transitions = 0,
        foreleg_breaks = 0,
        apex_guarded = 0,
    },
    instances = {},
    log = {},
}

_G.GU_EM060_04_REDHELM = STATE

local ACTIVE_SHELL_SPECIES = {} -- scoped override (0 for native Em060_00ShellManager)
local REDHELM_ADDRS = {}        -- addr -> instance tracking record
local last_poll_t = -1.0

local CLOCK = { t = nil, last_raw = nil, stall = 0 }
local function now_sec()
    local raw = os.clock()
    if CLOCK.t == nil then
        CLOCK.t = raw; CLOCK.last_raw = raw; CLOCK.stall = 0
        return CLOCK.t
    end
    local dt = raw - CLOCK.last_raw
    CLOCK.last_raw = raw
    if dt >= 0.0005 then
        CLOCK.t = CLOCK.t + dt
        CLOCK.stall = 0
    else
        CLOCK.stall = CLOCK.stall + 1
        if CLOCK.stall >= 5 then
            CLOCK.t = CLOCK.t + (1.0 / 60.0)
        end
    end
    return CLOCK.t
end

local function safe(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

local function push_log(msg)
    local line = string.format("[%.2f] %s %s", now_sec(), TAG, tostring(msg))
    local logs = STATE.log
    logs[#logs + 1] = line
    if #logs > 120 then
        table.remove(logs, 1)
    end
end

local function record_error(where, err)
    STATE.errors = STATE.errors + 1
    push_log("ERROR in " .. tostring(where) .. ": " .. tostring(err))
    if STATE.errors >= MAX_ERRORS and not STATE.disabled then
        STATE.disabled = true
        STATE.disabled_reason = "circuit_breaker:" .. tostring(where)
        CONFIG.enabled = false
        push_log("CIRCUIT BREAKER TRIPPED; disabling hooks")
    end
end

local function guarded(where, fn)
    if not CONFIG.enabled or STATE.disabled then return nil end
    local ok, res = pcall(fn)
    if not ok then
        record_error(where, res)
        return nil
    end
    STATE.errors = 0
    return res
end

local function to_num(v)
    if type(v) == "number" then return v end
    if type(v) == "boolean" then return v and 1 or 0 end
    if type(v) == "userdata" and sdk and type(sdk.to_int64) == "function" then
        local iv = safe(function() return sdk.to_int64(v) end)
        if type(iv) == "number" then return iv end
    end
    if v ~= nil and type(v) ~= "string" then
        local m = safe(function() return v:get_field("m_value") end)
        if type(m) == "number" then return m end
    end
    return tonumber(tostring(v))
end

-- Resolve canonical EmType from entities.json if present (fallback 1084)
local function resolve_redhelm_emtype()
    if not json or not json.load_file then return end
    local doc = safe(function() return json.load_file("gu_newem/entities.json") end)
    local list = type(doc) == "table" and (doc.entities or doc) or nil
    if type(list) ~= "table" then return end
    for _, row in ipairs(list) do
        if type(row) == "table" and row.dst == "em060_04" and type(row.emtype) == "number" then
            if row.emtype ~= EMTYPE_ARZUROS and row.emtype ~= EMTYPE_APEX then
                EMTYPE_REDHELM = row.emtype
                REDHELM_SPECIES = (row.emtype >> 8) & 0xFF
                STATE.emtype = row.emtype
                STATE.emtype_source = "entities.json"
            end
            return
        end
    end
end

local function read_emtype(em)
    if not em then return nil end
    local v = to_num(safe(function() return em:call("get_EnemyType") end))
    if v == nil then
        v = to_num(safe(function() return em:get_field("<EnemyType>k__BackingField") end))
    end
    return v
end

local function is_redhelm(em)
    if not em then return false end
    local et = read_emtype(em)
    if et == EMTYPE_APEX then
        STATE.stats.apex_guarded = STATE.stats.apex_guarded + 1
        return false
    end
    if et == EMTYPE_ARZUROS then
        return false
    end
    return et == EMTYPE_REDHELM
end

local function get_addr(obj)
    if not obj then return nil end
    local a = safe(function() return obj:get_address() end)
    if a ~= nil then return a end
    return tostring(obj)
end

local function read_break_level(arr, idx)
    if arr == nil then return 0 end
    local v = safe(function() return arr:get_element(idx) end)
    if v == nil then
        v = safe(function() return arr:call("get_Item", idx) end)
    end
    if v == nil then
        v = safe(function() return arr[idx] end)
    end
    return to_num(v) or 0
end

local function check_foreleg_broken(em)
    -- Live-verified SDK signature: EnemyCharacterBase:getPartsBreakLevels() (gu_deviant_gimmicks.lua:1366)
    -- Strictly checks ONLY the Foreleg index: dense [0] (when len <= 1, matching em060_04_datatune.user.2
    -- 1-entry _enemyPartsBreakDataList) or sparse [2] (_PartsGroup = 2). Never scans 0..7 wildcard!
    local brk = safe(function() return em:call("getPartsBreakLevels") end)
    if not brk then return false end
    local sz = to_num(safe(function() return brk:get_size() end))
        or to_num(safe(function() return brk:call("get_Count") end))
        or to_num(safe(function() return brk:call("get_Length") end))
    if sz == nil and type(brk) == "table" then
        sz = (brk[0] ~= nil) and (#brk + 1) or #brk
    end
    if not sz or sz <= 0 then return false end
    local target_idx = (sz <= 1) and FORELEG_BREAK_DENSE_IDX or FORELEG_BREAK_SPARSE_IDX
    if target_idx >= sz then return false end
    return read_break_level(brk, target_idx) >= 1
end

local function read_bank_and_mot(em)
    -- Live-verified SDK signatures: getMotionBankID_Layer(0)/getMotionID_Layer(0), fallback via.motion.TreeLayer:get_MotionBankID()
    local bank = to_num(safe(function() return em:call("getMotionBankID_Layer", 0) end))
    local mid  = to_num(safe(function() return em:call("getMotionID_Layer", 0) end))
    if bank ~= nil and mid ~= nil then
        return bank, mid
    end
    local mot = safe(function() return em:call("get_Motion") end)
        or safe(function() return em:call("get_RefMotion") end)
    if not mot then return nil, nil end
    local layer = safe(function() return mot:call("getLayer", 0) end)
    if not layer then return nil, nil end
    bank = to_num(safe(function() return layer:call("get_MotionBankID") end))
    mid  = to_num(safe(function() return layer:call("get_MotionID") end))
    return bank, mid
end

local function apply_motion_speed(em, rec, target_spd)
    if target_spd == nil or math.abs(target_spd - 1.0) < 0.005 then
        if rec.speed_applied then
            safe(function() em:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
            rec.applied_speed = 1.0
            rec.speed_applied = false
        end
        return
    end
    if not rec.speed_applied or math.abs((rec.applied_speed or 1.0) - target_spd) >= 0.005 then
        safe(function() em:call("setEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY, target_spd) end)
        rec.applied_speed = target_spd
        rec.speed_applied = true
    end
end

local function reset_all_instances()
    for _, rec in pairs(REDHELM_ADDRS) do
        if rec.em and rec.speed_applied then
            safe(function() rec.em:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
            rec.applied_speed = 1.0
            rec.speed_applied = false
        end
    end
    REDHELM_ADDRS = {}
    STATE.instances = {}
    ACTIVE_SHELL_SPECIES.override = nil
    last_poll_t = -1.0
end

local function is_enemy_enraged(em)
    local r = safe(function() return em:call("isAngerLead") end)
    if type(r) == "boolean" then return r end
    return safe(function() return em:call("isAnger") end) == true
end

local function poll_redhelm_instance(em)
    local addr = get_addr(em)
    if not addr then return end
    local now = now_sec()
    local rec = REDHELM_ADDRS[addr]
    if not rec then
        rec = {
            addr = addr,
            em = em,
            last_seen = now,
            enraged = false,
            foreleg_broken = false,
            applied_speed = 1.0,
            speed_applied = false,
        }
        REDHELM_ADDRS[addr] = rec
        STATE.instances[tostring(addr)] = rec
        push_log("Registered Redhelm Arzuros instance addr=" .. tostring(addr))
    end
    rec.em = em
    rec.last_seen = now

    -- Ensure TutorialType stays 0 (None) on EmType == 1084 (MR/Anomaly SubType 1..4 guard)
    local tt = to_num(safe(function() return em:call("get_TutorialType") end))
    if type(tt) == "number" and tt ~= 0 then
        safe(function() em:call("set_TutorialType", 0) end)
        STATE.stats.tutorial_guards_triggered = (STATE.stats.tutorial_guards_triggered or 0) + 1
    end

    if safe(function() return em:call("isDie") end) == true
        or safe(function() return em:call("isCapture") end) == true then
        apply_motion_speed(em, rec, 1.0)
        return
    end

    local angry = is_enemy_enraged(em)
    if angry ~= rec.enraged then
        rec.enraged = angry
        if angry then
            STATE.stats.enrage_transitions = STATE.stats.enrage_transitions + 1
        end
    end

    if not rec.foreleg_broken and check_foreleg_broken(em) then
        rec.foreleg_broken = true
        STATE.stats.foreleg_breaks = STATE.stats.foreleg_breaks + 1
        push_log("Redhelm forelegs broken (group 2): vacuum-claw super-tempo relaxed to 1.00x")
    end

    local bank, mid = read_bank_and_mot(em)
    local want_spd = 1.0
    if rec.enraged and not rec.foreleg_broken and bank == 5 and mid and REDHELM_CLAW_MOTS[mid] then
        want_spd = CONFIG.enrage_claw_speed
    end
    apply_motion_speed(em, rec, want_spd)
end

local function poll_all_redhelms()
    local now = now_sec()
    if last_poll_t >= 0 and (now - last_poll_t) < CONFIG.poll_sec then
        return
    end
    last_poll_t = now

    if not sdk or type(sdk.get_managed_singleton) ~= "function" then return end
    local mgr = safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if not mgr then return end
    local cnt = to_num(safe(function() return mgr:call("getBossEnemyCount") end)) or 0

    local seen = {}
    for i = 0, cnt - 1 do
        local em = safe(function() return mgr:call("getBossEnemy", i) end)
        if em and is_redhelm(em) then
            local addr = get_addr(em)
            if addr then seen[addr] = true end
            poll_redhelm_instance(em)
        end
    end

    for addr, rec in pairs(REDHELM_ADDRS) do
        if not seen[addr] then
            if rec.em and rec.speed_applied then
                safe(function() rec.em:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
            end
            REDHELM_ADDRS[addr] = nil
            STATE.instances[tostring(addr)] = nil
        end
    end
end

-- ---------------------------------------------------------------------------
-- Native Em060_00 Shell EmSpecies Bridge (zero cross-species Em060_07 dependency)
-- ---------------------------------------------------------------------------
local function collect_methods_chain(type_name, max_depth)
    local td = safe(function() return sdk.find_type_definition(type_name) end)
    if not td then return {} end
    local out, cur, depth = {}, td, 0
    local limit = max_depth or 4
    while cur ~= nil and depth < limit do
        local owner = safe(function() return cur:get_full_name() end) or type_name
        local methods = safe(function() return cur:get_methods() end) or {}
        for _, m in ipairs(methods) do
            local mname = safe(function() return m:get_name() end) or ""
            local ps = {}
            for k, p in ipairs(safe(function() return m:get_param_types() end) or {}) do
                ps[k] = safe(function() return p:get_full_name() end) or ""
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

local function resolve_em060_shell_target(owner_name, arg_this)
    if owner_name and owner_name:find("Em060_00ShellManager", 1, true) then
        return 0, "shell00_bridged"
    end
    if arg_this then
        local obj = safe(sdk.to_managed_object, arg_this)
        local fn = obj and safe(function() return obj:get_type_definition():get_full_name() end) or ""
        if fn:find("Em060_00ShellManager", 1, true) then
            return 0, "shell00_bridged"
        end
    end
    return nil, nil
end

local function install_hooks()
    if not sdk or not sdk.find_type_definition or not sdk.hook then return end

    -- 1. Scan ONLY native Em060_00ShellManager (target=0) for EmSpecies-taking methods
    local hooked_keys = {}
    local function hook_shell_manager_species(typeName)
        local mlist = collect_methods_chain(typeName, 4)
        local hookedAny = false
        for _, x in ipairs(mlist) do
            if x.name ~= ".ctor" and x.name ~= ".cctor" and x.name ~= "Finalize" then
                local sp_indices = {}
                for k, p in ipairs(x.params) do
                    if p == "snow.enemy.EnemyDef.EmSpecies" then
                        sp_indices[#sp_indices + 1] = k
                    end
                end
                if #sp_indices > 0 then
                    local dedup_key = x.owner .. "::" .. x.name .. "(" .. table.concat(x.params, ",") .. ")"
                    if not hooked_keys[dedup_key] then
                        hooked_keys[dedup_key] = true
                        local base = x.static and 1 or 2
                        pcall(function()
                            sdk.hook(
                                x.m,
                                function(args)
                                    if not CONFIG.enabled or STATE.disabled then return end
                                    local hs = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                                    if hs then
                                        hs.rh_prev_species = ACTIVE_SHELL_SPECIES.override
                                        hs.rh_species_pushed = false
                                    end
                                    guarded(x.owner .. ":" .. x.name, function()
                                        local target_sp, stat_key = resolve_em060_shell_target(x.owner, not x.static and args[2] or nil)
                                        if target_sp == nil then return end
                                        if hs then
                                            ACTIVE_SHELL_SPECIES.override = target_sp
                                            hs.rh_species_pushed = true
                                        end
                                        for _, sp_idx in ipairs(sp_indices) do
                                            local raw_sp = args[base + sp_idx]
                                            if raw_sp ~= nil then
                                                local iv = sdk.to_int64(raw_sp)
                                                if type(iv) == "number" and iv == REDHELM_SPECIES then
                                                    args[base + sp_idx] = sdk.to_ptr(target_sp)
                                                    STATE.stats[stat_key] = (STATE.stats[stat_key] or 0) + 1
                                                end
                                            end
                                        end
                                    end)
                                end,
                                function(retval)
                                    local hs = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                                    if hs and hs.rh_species_pushed then
                                        ACTIVE_SHELL_SPECIES.override = hs.rh_prev_species
                                        hs.rh_species_pushed = false
                                    end
                                    return retval
                                end
                            )
                        end)
                        STATE.hooks.shell_methods_hooked = STATE.hooks.shell_methods_hooked + 1
                        hookedAny = true
                    end
                end
            end
        end
        return hookedAny
    end

    STATE.hooks.shell00_req = hook_shell_manager_species("snow.shell.Em060_00ShellManager")

    -- 2. Scoped get_EnemySpecies override strictly for EmType == 1084 (MUST return sdk.to_ptr!)
    local tdBase = safe(function() return sdk.find_type_definition("snow.enemy.EnemyCharacterBase") end)
    local mGetSpecies = tdBase and safe(function() return tdBase:get_method("get_EnemySpecies") end)
    if mGetSpecies then
        pcall(function()
            sdk.hook(
                mGetSpecies,
                function(args)
                    local st = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                    if st then st.rh_species_override = nil end
                    if not CONFIG.enabled or STATE.disabled then return end
                    guarded("get_EnemySpecies.pre", function()
                        local em = sdk.to_managed_object(args[2])
                        if em and is_redhelm(em) and st then
                            st.rh_species_override = ACTIVE_SHELL_SPECIES.override or 0
                        end
                    end)
                end,
                function(retval)
                    local st = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                    local ov = st and st.rh_species_override or nil
                    if st then st.rh_species_override = nil end
                    if ov == nil or not CONFIG.enabled or STATE.disabled then return retval end
                    local out = retval
                    guarded("get_EnemySpecies.post", function()
                        local raw = sdk.to_int64(retval)
                        if raw == nil or (raw & 0xFF) ~= ov then
                            out = sdk.to_ptr(ov)
                            STATE.stats.species_getter_bridged = STATE.stats.species_getter_bridged + 1
                        end
                    end)
                    return out
                end
            )
        end)
        STATE.hooks.species_get = true
    end

    -- 3. Tutorial-Arzuros SubType(1..4) Activation Guard strictly for EmType == 1084:
    -- Disassembly proof (mhrise-image.bin): Em060_00Character::ChangeSetSubType (0x256b1e0) maps
    -- SubType 1..4 to <TutorialType>k__BackingField (+0x604 = 1..4), and isActivateWaitUnique (0x27235f0)
    -- returns true forever when TutorialType in 1..4 & TutorialState <= 0, stalling activation in
    -- EnemyManager._RegisterReserveEnemyList on MR/Anomaly quests whose SubType is 1..4 (e.g. Q315675).
    -- Scoped strictly to EmType == 1084 so vanilla tutorial Arzuros (EmType == 60) stays 100% intact.
    local tdEm060 = safe(function() return sdk.find_type_definition("snow.enemy.em060.Em060_00Character") end)
    local mSubType = tdEm060 and safe(function() return tdEm060:get_method("ChangeSetSubType") end)
    if mSubType then
        pcall(function()
            sdk.hook(
                mSubType,
                function(args)
                    if not CONFIG.enabled or STATE.disabled then return end
                    guarded("ChangeSetSubType.pre", function()
                        local em = sdk.to_managed_object(args[2])
                        if em and is_redhelm(em) then
                            local stv = to_num(args[3])
                            if type(stv) == "number" and stv >= 1 and stv <= 4 then
                                args[3] = sdk.to_ptr(0)
                                STATE.stats.tutorial_guards_triggered = (STATE.stats.tutorial_guards_triggered or 0) + 1
                            end
                        end
                    end)
                end,
                function(retval) return retval end
            )
        end)
        STATE.hooks.tutorial_guard = true
    end
    local mWaitUnique = tdEm060 and safe(function() return tdEm060:get_method("isActivateWaitUnique") end)
    if mWaitUnique then
        pcall(function()
            sdk.hook(
                mWaitUnique,
                function(args)
                    local st = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                    if st then st.rh_wait_clear = false end
                    if not CONFIG.enabled or STATE.disabled then return end
                    guarded("isActivateWaitUnique.pre", function()
                        local em = sdk.to_managed_object(args[2])
                        if em and is_redhelm(em) then
                            local tt = to_num(safe(function() return em:call("get_TutorialType") end))
                            if type(tt) == "number" and tt ~= 0 then
                                safe(function() em:call("set_TutorialType", 0) end)
                                STATE.stats.tutorial_guards_triggered = (STATE.stats.tutorial_guards_triggered or 0) + 1
                            end
                            if st then st.rh_wait_clear = true end
                        end
                    end)
                end,
                function(retval)
                    local st = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                    local clr = st and st.rh_wait_clear
                    if st then st.rh_wait_clear = false end
                    if clr and CONFIG.enabled and not STATE.disabled then
                        return sdk.to_ptr(0)
                    end
                    return retval
                end
            )
        end)
        STATE.hooks.tutorial_guard = true
    end
    local mDoStart = tdEm060 and safe(function() return tdEm060:get_method("doStart") end)
    if mDoStart then
        pcall(function()
            sdk.hook(
                mDoStart,
                function(args)
                    if not CONFIG.enabled or STATE.disabled then return end
                    guarded("doStart.pre", function()
                        local em = sdk.to_managed_object(args[2])
                        if em and is_redhelm(em) then
                            local tt = to_num(safe(function() return em:call("get_TutorialType") end))
                            if type(tt) == "number" and tt ~= 0 then
                                safe(function() em:call("set_TutorialType", 0) end)
                                STATE.stats.tutorial_guards_triggered = (STATE.stats.tutorial_guards_triggered or 0) + 1
                            end
                        end
                    end)
                end,
                function(retval) return retval end
            )
        end)
    end
end

resolve_redhelm_emtype()
install_hooks()

if re and type(re.on_application_entry) == "function" then
    re.on_application_entry("UpdateBehavior", function()
        guarded("poll_all_redhelms", poll_all_redhelms)
    end)
    STATE.hooks.poll_registered = true
end

if re and re.on_script_reset then
    re.on_script_reset(function()
        pcall(reset_all_instances)
    end)
end

if re and re.on_draw_ui then
    re.on_draw_ui(function()
        if not imgui or not imgui.tree_node then return end
        if imgui.tree_node("GU Redhelm Arzuros (em060_04 / EmType " .. tostring(EMTYPE_REDHELM) .. ")") then
            local changed, new_val = imgui.checkbox("Enabled", CONFIG.enabled)
            if changed then
                CONFIG.enabled = new_val
                if not new_val then
                    pcall(reset_all_instances)
                end
            end
            imgui.text(string.format(
                "Status: %s | Errors: %d | Shell00 bridged: %d | Enrages: %d | Foreleg breaks: %d | Apex guarded: %d",
                STATE.disabled and ("DISABLED (" .. tostring(STATE.disabled_reason) .. ")") or "OK",
                STATE.errors,
                STATE.stats.shell00_bridged,
                STATE.stats.enrage_transitions,
                STATE.stats.foreleg_breaks,
                STATE.stats.apex_guarded
            ))
            imgui.tree_pop()
        end
    end)
end

-- Offline deterministic test hooks (used by Fengari Lua 5.3 VM selftest in em060-reach-gate.mjs)
_G.GU_EM060_04_REDHELM_TEST = {
    poll_all_redhelms = poll_all_redhelms,
    poll_redhelm_instance = poll_redhelm_instance,
    check_foreleg_broken = check_foreleg_broken,
    read_bank_and_mot = read_bank_and_mot,
    reset_all_instances = reset_all_instances,
    guarded = guarded,
    set_last_poll = function(t) last_poll_t = t end,
}
