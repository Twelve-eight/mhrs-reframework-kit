--[[
gu_em057_04_truecharge.lua -- L5-v3 runtime controller for our independent custom entity
`em057_04` (Thunderlord Zinogre, EmType 1081, entities.json index 121, src em057_00).

What it does (offline design: THUNDERLORD-L5V3-PLAN.md §2.6):
  1. Gate: only instances whose `snow.enemy.EnemyCharacterBase.<EnemyType>k__BackingField` equals the
     EmType resolved from `reframework/data/gu_newem/entities.json` (entry with dst == "em057_04";
     fallback 1081). The EnemyTypeIndex (121) is NEVER hardcoded and never compared.
  2. FPS-Independent Wall-Clock State Ladder: dormant -> charging -> True-Charge (真带电) -> cooldown,
     using a monotonic delta-accumulator `now_sec()` (never jumps backwards on sub-ms ticks; steps
     +1/60s only after >=5 consecutive identical ticks in synchronous offline VM loops).
  3. Energy Source Priority:
     (a) `snow.enemy.EnemyUniqueEnergyManager` discovered getter (`getValue()`/`getMaxValue()`
         normalized to [0..1], or legacy `get_Energy`);
     (b) Wall-clock heuristic ramp `(now - first_t) / charge_sec (10.0s)`.
     Requests are issued through the verified Int32 fields `_RequestAddUniqueEnergyValue` (offset 1504)
     and `_RequestSubUniqueEnergyValue` (offset 1508) of `snow.enemy.EnemyCharacterBase`.
  4. Hard Wall-Clock True-Charge Timeout + Stagger / Part-Break Discharge:
     - Dynamic duration: enraged (`isAngerLead()`) -> 120.0s; normal -> 60.0s.
     - Unconditional wall-clock timeout at `span_s >= tc_limit` even while native `charge_state == 2`
       and `enraged` persist (prevents infinite True-Charge lock).
     - Horn break (`EnemyPartsBreakData[0]`, lv 1 & 2) immediately drops True-Charge / charging into
       cooldown (`cooldown_sec * (horn_lvl >= 2 and 2 or 1)`), subtracts energy, and reduces
       post-break True-Charge damage/speed escalation.
     - Other part breaks or knockdown/stagger (`isDown()` rising edge) during True-Charge immediately
       discharge True-Charge, subtract energy, and restore baked visuals/mot_speed.
  5. Real Runtime Electric-Gold Visuals via `via.render.Mesh` (`<RefMesh>k__BackingField`):
     - Caches `(matIdx, varIdx)` + snapshots initial baked float/float4 values once per instance
       (skipping `eye_00` / `eye1`).
     - Modulates verified `em_057.mmtr` & `effect_shine_Alpha.mmtr` uniforms (`Emissive_Intensity`,
       `DetailEmissive_Intensity`, `redMetal_intensity`, `madara_intensity`, `madaraEMI_intensity`,
       `control_Emissive_color`, `redMetal_col_MAX`, `redMetal_col_MID`, `madara_Col`, `EmitColor`),
       keeping `effect_00` on its own high-intensity electric-gold curve so it is never dimmed.
     - Writes ONLY on phase or 0.40s pulse-half transitions (zero writes on steady frames) and
       restores exact baked snapshots on dormant/cooldown/death/cleanup/disable. Falls back cleanly
       to `baked_mdf2_only` when `RefMesh` is absent.
  6. Combat Escalation (`PlayerQuestBase.checkCalcDamage_DamageSide`):
     - During True-Charge, scales damage x1.25 (x1.10 after both horns broken) and ensures Thunder
       element + Thunderblight (DebuffType = 2), restoring all RSData fields in post-hook.
     - Strict `em057`-scoped shell ownership check (never matches foreign monsters' generic shells).

Safety discipline:
  - Every hook and every discovered call is wrapped in pcall; a consecutive-error counter
    (MAX_ERRORS = 5) disables the script, restores baked visuals/mot_speed, and records the reason.
    Any clean frame (FRAME_ERRORS == 0) resets `STATE.errors = 0`.
  - A dead / despawning boss handle is NOT a controller error: pruned after `instance_fail_limit`
    consecutive handle failures without touching the global circuit breaker.
  - Quest end (EnemyManager singleton gone) resets every tracked material & mot_speed and clears state.
]]

local TAG = "[gu_em057_04_truecharge]"
local DATA_DIR = "gu_em057_04_truecharge/" -- relative to reframework/data/ (json.dump_file root)
local MAX_ERRORS = 5

-- User-facing toggleable config (runtime shader override defaults OFF to avoid fighting native MPC curves & 0-vert mats)
local CONFIG = {
    mesh_glow = false,
}

-- Ladder tuning (ALL durations in wall-clock seconds so 60/120/144/240 Hz behave identically)
local CFG = {
    pulse_half_sec = 0.40,        -- electric-gold pulse half period (24f @ 60fps)
    charge_sec = 10.0,            -- heuristic fallback charge ramp when no energy getter exists
    kick_sec = 0.50,              -- energy request cadence while charging (30f @ 60fps)
    truecharge_kick_sec = 1.00,   -- top-up cadence while in True-Charge
    truecharge_sec = 60.0,        -- True-Charge duration before hard timeout (normal)
    truecharge_enraged_sec = 120.0, -- True-Charge duration before hard timeout (enraged)
    cooldown_sec = 15.0,          -- forced recharge gap after True-Charge end / discharge
    part_discharge_sec = 10.0,    -- recharge cooldown after non-horn part break discharge
    cleanup_sec = 0.50,           -- an instance unseen this long is cleaned up
    instance_fail_limit = 5,      -- consecutive dead-handle failures before that instance is pruned
    energy_low = 0.35,            -- charge threshold (charging)
    energy_high = 0.75,           -- True-Charge threshold
    add_energy_chunk = 3,         -- _RequestAddUniqueEnergyValue per kick
    horn_parts_group = 0,         -- em057_04_datatune.user.2 EnemyPartsBreakData[0]: Both Horns (lv 1 & 2)
    horn_break_sub_energy = 50,   -- _RequestSubUniqueEnergyValue on horn break
    part_break_sub_energy = 30,   -- _RequestSubUniqueEnergyValue on non-horn part break during True-Charge
    stagger_sub_energy = 40,      -- _RequestSubUniqueEnergyValue on knockdown/stagger during True-Charge
    truecharge_mot_speed = 0.95,  -- heavy True-Charge pacing 0.95x while horns intact
    truecharge_mot_speed_broken = 1.0, -- restored pacing after both horns broken
    truecharge_dmg_scale = 1.25,  -- damage multiplier while True-Charge & horns intact
    truecharge_dmg_scale_broken = 1.10, -- reduced multiplier after both horns broken
    thunder_debuff_val = 100,     -- DebuffValue for Thunderblight (2)
    thunder_debuff_sec = 30.0,    -- DebuffSec for Thunderblight (2)
}

local DEBUFF_NONE    = 0
local DEBUFF_THUNDER = 2 -- Enums_Internal.hpp:185554
local ELEM_NONE      = 0
local ELEM_THUNDER   = 2 -- Enums_Internal.hpp:173542
local MOT_SPEED_UNIQUE_ENERGY = 5 -- EnemyMotSpeedType.UniqueEnergy (Enums_Internal.hpp:45769)

-- Verified via.render.Mesh uniform names on em057_04.mdf2.23 (skipping eye_00).
local FLOAT1_UNIFORMS = {
    "Emissive_Intensity",
    "DetailEmissive_Intensity",
    "redMetal_intensity",
    "madara_intensity",
    "madaraEMI_intensity",
}
local FLOAT4_UNIFORMS = {
    "control_Emissive_color",
    "redMetal_col_MAX",
    "redMetal_col_MID",
    "madara_Col",
    "EmitColor",
}

local MESH_PRESETS = {
    charging = {
        f1 = {
            Emissive_Intensity = 0.45,
            DetailEmissive_Intensity = 2.4,
            redMetal_intensity = 1.15,
            madara_intensity = 1.90,
            madaraEMI_intensity = 2.2,
        },
        f4 = {
            control_Emissive_color = { 1.00, 0.88, 0.34, 0.0 },
            redMetal_col_MAX       = { 0.72, 0.56, 0.12, 1.0 },
            redMetal_col_MID       = { 1.00, 0.90, 0.38, 1.0 },
            madara_Col             = { 0.32, 0.25, 0.14, 1.0 },
        },
        effect_f1 = {
            Emissive_Intensity = 10.0,
        },
        effect_f4 = {
            EmitColor = { 1.00, 0.86, 0.22, 1.0 },
        },
    },
    truecharge_hi = {
        f1 = {
            Emissive_Intensity = 1.40,
            DetailEmissive_Intensity = 4.2,
            redMetal_intensity = 1.65,
            madara_intensity = 2.35,
            madaraEMI_intensity = 3.2,
        },
        f4 = {
            control_Emissive_color = { 1.00, 0.96, 0.52, 0.0 },
            redMetal_col_MAX       = { 0.95, 0.76, 0.18, 1.0 },
            redMetal_col_MID       = { 1.00, 0.97, 0.58, 1.0 },
            madara_Col             = { 0.62, 0.48, 0.10, 1.0 },
        },
        effect_f1 = {
            Emissive_Intensity = 13.0,
        },
        effect_f4 = {
            EmitColor = { 1.00, 0.94, 0.34, 1.0 },
        },
    },
    truecharge_lo = {
        f1 = {
            Emissive_Intensity = 0.95,
            DetailEmissive_Intensity = 3.1,
            redMetal_intensity = 1.35,
            madara_intensity = 2.05,
            madaraEMI_intensity = 2.5,
        },
        f4 = {
            control_Emissive_color = { 1.00, 0.90, 0.38, 0.0 },
            redMetal_col_MAX       = { 0.78, 0.60, 0.12, 1.0 },
            redMetal_col_MID       = { 1.00, 0.92, 0.44, 1.0 },
            madara_Col             = { 0.48, 0.36, 0.08, 1.0 },
        },
        effect_f1 = {
            Emissive_Intensity = 10.5,
        },
        effect_f4 = {
            EmitColor = { 1.00, 0.84, 0.18, 1.0 },
        },
    },
}

local STATE = {
    config = CONFIG,
    session = os.date("%Y%m%d_%H%M%S"),
    frame = 0,
    disabled = false,
    disabled_reason = nil,
    errors = 0,
    combat_errors = 0,
    emtype = nil,
    emtype_source = nil,
    energy_source = nil,
    material_api = nil,
    color_api = nil,
    combat_hook = nil,
    combat_hits_buffed = 0,
    thunderblight_applied = 0,
    horn_breaks = 0,
    part_break_discharges = 0,
    stagger_discharges = 0,
    vanilla_species_present = false,
    log = {},
    instances = {},
    transitions = 0,
}

_G.GU_EM057_04_TRUECHARGE = STATE

-- Live managed-object refs & mesh uniform caches, keyed like STATE.instances. Never dumped.
local REFS = {}
local MESH_CACHE = {}

local function safe(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

local TYPE_ECB  = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.enemy.EnemyCharacterBase") end) or nil
local TYPE_ESB  = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.shell.EnemyShellBase") end) or nil
local TYPE_MESH = sdk and sdk.typeof and safe(function() return sdk.typeof("via.render.Mesh") end) or nil

-- Monotonic delta-accumulator wall-clock (60/120/144/240 Hz invariant):
-- Never jumps backwards on sub-ms ticks; only advances +1/60s after >=5 consecutive identical ticks
-- (synchronous offline VM loops where os.clock() does not tick between calls).
local CLOCK = { t = nil, last_raw = nil, stall = 0 }
local function now_sec()
    local raw = os.clock()
    if CLOCK.t == nil then
        CLOCK.t = raw
        CLOCK.last_raw = raw
        CLOCK.stall = 0
        return CLOCK.t
    end
    local dt = raw - CLOCK.last_raw
    CLOCK.last_raw = raw
    if dt > 0.25 then
        -- Single-player pause / alt-tab freeze: do not advance combat timers
        CLOCK.stall = 0
    elseif dt >= 0.0005 then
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

local function get_component(go, typeof_t)
    if not go or not typeof_t then return nil end
    return safe(function() return go:call("getComponent(System.Type)", typeof_t) end)
end

local function to_num_any(v)
    if type(v) == "number" then return v end
    if type(v) == "boolean" then return v and 1 or 0 end
    if v ~= nil and type(v) ~= "string" then
        local m = safe(function() return v:get_field("m_value") end)
        if type(m) == "number" then return m end
    end
    return tonumber(tostring(v))
end

local push_log, snapshot, save_state, cleanup_all

-- Consecutive-error accounting. FRAME_ERRORS counts failures inside the current frame; STATE.errors
-- counts consecutive failing frames and is reset to 0 on any clean frame (FRAME_ERRORS == 0).
local FRAME_ERRORS = 0

local function disable(reason)
    if STATE.disabled then return end
    STATE.disabled = true
    STATE.disabled_reason = reason
    push_log("DISABLED after " .. tostring(MAX_ERRORS) .. " consecutive errors: " .. reason)
    if cleanup_all then safe(cleanup_all) end
    save_state()
end

local function record_error(label, err)
    STATE.errors = STATE.errors + 1
    FRAME_ERRORS = FRAME_ERRORS + 1
    push_log(string.format("error %d/%d in %s: %s", STATE.errors, MAX_ERRORS, label, tostring(err)))
    if STATE.errors >= MAX_ERRORS then disable(label .. ": " .. tostring(err)) end
end

local function record_combat_error(label, err)
    STATE.combat_errors = STATE.combat_errors + 1
    push_log(string.format("combat error %d/%d in %s: %s", STATE.combat_errors, MAX_ERRORS, label, tostring(err)))
    if STATE.combat_errors >= MAX_ERRORS then disable(label .. ": " .. tostring(err)) end
end

local function sdk_try(label, fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    record_error(label, res)
    return nil
end

local function probe_get(obj, name)
    local ok, res = pcall(function() return obj:get_field(name) end)
    if ok then return res, true end
    return nil, false
end

local function probe_set(obj, name, value)
    return pcall(function() obj:set_field(name, value) end)
end

local function probe_call(obj, name, ...)
    local n = select("#", ...)
    local args = { ... }
    local ok, res = pcall(function() return obj:call(name, table.unpack(args, 1, n)) end)
    if ok then return res, true end
    return nil, false
end

push_log = function(msg)
    STATE.log[#STATE.log + 1] = { frame = STATE.frame, msg = tostring(msg) }
    while #STATE.log > 240 do table.remove(STATE.log, 1) end
    safe(function() log.info(TAG .. " " .. tostring(msg)) end)
end

snapshot = function()
    local lines = {}
    for i = 1, #STATE.log do lines[i] = STATE.log[i] end
    local out = {
        session = STATE.session, frame = STATE.frame, disabled = STATE.disabled,
        disabled_reason = STATE.disabled_reason, errors = STATE.errors,
        combat_errors = STATE.combat_errors,
        emtype = STATE.emtype, emtype_source = STATE.emtype_source,
        energy_source = STATE.energy_source, material_api = STATE.material_api,
        color_api = STATE.color_api, combat_hook = STATE.combat_hook,
        combat_hits_buffed = STATE.combat_hits_buffed,
        thunderblight_applied = STATE.thunderblight_applied,
        horn_breaks = STATE.horn_breaks,
        part_break_discharges = STATE.part_break_discharges,
        stagger_discharges = STATE.stagger_discharges,
        transitions = STATE.transitions, log = lines,
    }
    local inst = {}
    for k, v in pairs(STATE.instances) do
        inst[#inst + 1] = {
            key = k, phase = v.phase, energy = v.energy,
            add_requests = v.add_requests, sub_requests = v.sub_requests,
            material_calls = v.material_calls, color_calls = v.color_calls,
            horn_break_level = v.horn_break_level, horn_breaks = v.horn_breaks,
            part_break_discharges = v.part_break_discharges,
            stagger_discharges = v.stagger_discharges,
            combat_hits_buffed = v.combat_hits_buffed,
            first_frame = v.first_frame, seen_frame = v.seen_frame,
        }
    end
    table.sort(inst, function(a, b) return a.key < b.key end)
    out.instances = inst
    return out
end

local LAST_SAVE_T = nil

save_state = function()
    LAST_SAVE_T = CLOCK.t
    safe(function()
        if json and type(json.dump_file) == "function" then
            json.dump_file(DATA_DIR .. "state_" .. STATE.session .. ".json", snapshot())
        end
    end)
end

-- ---------------------------------------------------------------- EmType resolution
local function parse_slot_emtype(slot)
    if type(slot) ~= "string" then return nil end
    local sp, sv = slot:match("^em(%d%d%d)_(%d%d)$")
    if not sp or not sv then return nil end
    return (tonumber(sv) << 8) | tonumber(sp)
end

local function resolve_emtype()
    local ok, list = pcall(function()
        if json and type(json.load_file) == "function" then
            return json.load_file("gu_newem/entities.json")
        end
        return nil
    end)
    if ok and type(list) == "table" then
        for _, ent in ipairs(list) do
            if type(ent) == "table" and ent.dst == "em057_04" and type(ent.emtype) == "number" then
                STATE.emtype = ent.emtype
                STATE.emtype_source = "data/gu_newem/entities.json:em057_04"
                return
            end
        end
        for _, ent in ipairs(list) do
            if type(ent) == "table" and ent.src == "em057_00" and type(ent.emtype) == "number" then
                local want = parse_slot_emtype(ent.dst)
                if want ~= nil and want == ent.emtype then
                    STATE.emtype = ent.emtype
                    STATE.emtype_source = "data/gu_newem/entities.json:src=em057_00"
                    return
                end
            end
        end
    end
    STATE.emtype = 1081
    STATE.emtype_source = "fallback-1081 (entities.json entry absent)"
end

-- ---------------------------------------------------------------- generic managed helpers
local function call_any(obj, name, ...)
    local n = select("#", ...)
    local args = { ... }
    return sdk_try("call:" .. name, function() return obj:call(name, table.unpack(args, 1, n)) end)
end

-- ---------------------------------------------------------------- runtime discovery
local DISCOVERY = {
    energy_getter = nil, energy_max_getter = nil, energy_tried = false,
}

local AS_LIST_CAP = 50000
local function as_list(x)
    if x == nil then return {} end
    if type(x) == "table" then return x end
    if type(x) ~= "userdata" then return {} end
    local out = {}
    local n = safe(function() return #x end)
    if type(n) ~= "number" then n = AS_LIST_CAP end
    if n > AS_LIST_CAP then n = AS_LIST_CAP end
    for i = 1, n do
        local v = safe(function() return x[i] end)
        if v == nil then break end
        out[#out + 1] = v
    end
    return out
end

local function method_list(type_name)
    local td = safe(function() return sdk.find_type_definition(type_name) end)
    if td == nil then return nil end
    local methods = safe(function() return td:get_methods() end)
    if methods == nil then return nil end
    return as_list(methods)
end

local function method_name(m) return safe(function() return m:get_name() end) end
local function method_params(m)
    local pts = safe(function() return m:get_param_types() end)
    if pts == nil then return nil end
    local list = as_list(pts)
    local out = {}
    for i, pt in ipairs(list) do out[i] = safe(function() return pt:get_full_name() end) or "?" end
    return out
end

local function discover_energy_getter()
    if DISCOVERY.energy_tried then return DISCOVERY.energy_getter, DISCOVERY.energy_max_getter end
    DISCOVERY.energy_tried = true
    local methods = method_list("snow.enemy.EnemyUniqueEnergyManager")
    if methods then
        local exact_val, exact_max, legacy = nil, nil, nil
        for _, m in ipairs(methods) do
            local name = method_name(m)
            local pts = method_params(m)
            if type(name) == "string" and pts ~= nil and #pts == 0 then
                if name == "getValue" then exact_val = name
                elseif name == "getMaxValue" then exact_max = name
                elseif not legacy and (name:match("^get.*[Ee]nergy") or name:match("^Get.*[Ee]nergy")) then
                    legacy = name
                end
            end
        end
        DISCOVERY.energy_getter = exact_val or legacy
        DISCOVERY.energy_max_getter = exact_max
    end
    return DISCOVERY.energy_getter, DISCOVERY.energy_max_getter
end

-- ---------------------------------------------------------------- via.render.Mesh visual engine
-- Caches (matIdx, varIdx) and snapshots initial baked float/float4 values once per instance
-- (drift-proof restore). Skips eye materials (`eye_00` / `eye1`).
local FLOAT1_SET = {}
for _, n in ipairs(FLOAT1_UNIFORMS) do FLOAT1_SET[n] = true end
local FLOAT4_SET = {}
for _, n in ipairs(FLOAT4_UNIFORMS) do FLOAT4_SET[n] = true end

local function resolve_mesh(ent)
    local mesh = safe(function() return ent:get_field("<RefMesh>k__BackingField") end)
    if mesh ~= nil then return mesh end
    if TYPE_MESH ~= nil then
        local go = safe(function() return ent:call("get_GameObject") end)
        if go ~= nil then
            mesh = get_component(go, TYPE_MESH)
            if mesh ~= nil then return mesh end
        end
    end
    return nil
end

local function is_eye_material(mname)
    local low = mname:lower()
    return low == "eye_00" or low == "eye1" or low:find("eye", 1, true) ~= nil
end

local function is_effect_material(mname)
    return mname:lower():find("effect", 1, true) ~= nil
end

local function ensure_mesh_cache(ent, key)
    local c = MESH_CACHE[key]
    if c ~= nil then return c end
    local mesh = resolve_mesh(ent)
    if mesh == nil then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        if STATE.color_api == nil then STATE.color_api = "baked_mdf2_only" end
        return nil
    end
    local ready = safe(function() return mesh:call("get_MaterialReady") end)
    if ready == false then return nil end
    local mat_num = to_num_any(safe(function() return mesh:call("get_MaterialNum") end))
    if not mat_num or mat_num <= 0 then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        if STATE.color_api == nil then STATE.color_api = "baked_mdf2_only" end
        return nil
    end
    local mats = {}
    local total_f1, total_f4 = 0, 0
    for mi = 0, mat_num - 1 do
        local mname = tostring(safe(function() return mesh:call("getMaterialName", mi) end) or "")
        if not is_eye_material(mname) then
            local vnum = to_num_any(safe(function() return mesh:call("getMaterialVariableNum", mi) end)) or 0
            local f1_vars, f4_vars, baked_f1, baked_f4 = {}, {}, {}, {}
            local any_v = false
            for vi = 0, vnum - 1 do
                local vname = safe(function() return mesh:call("getMaterialVariableName", mi, vi) end)
                if type(vname) == "string" then
                    if FLOAT1_SET[vname] then
                        f1_vars[vname] = vi
                        local orig = safe(function() return mesh:call("getMaterialFloat", mi, vi) end)
                        if type(orig) == "number" then baked_f1[vname] = orig end
                        any_v = true; total_f1 = total_f1 + 1
                    elseif FLOAT4_SET[vname] then
                        f4_vars[vname] = vi
                        local orig4 = safe(function() return mesh:call("getMaterialFloat4", mi, vi) end)
                        if orig4 ~= nil then
                            local ox = to_num_any(safe(function() return orig4.x end))
                            local oy = to_num_any(safe(function() return orig4.y end))
                            local oz = to_num_any(safe(function() return orig4.z end))
                            local ow = to_num_any(safe(function() return orig4.w end))
                            if ox ~= nil and oy ~= nil and oz ~= nil and ow ~= nil then
                                baked_f4[vname] = { ox, oy, oz, ow }
                            elseif type(orig4) == "table" and type(orig4[1]) == "number" then
                                baked_f4[vname] = { orig4[1], orig4[2] or 0.0, orig4[3] or 0.0, orig4[4] or 1.0 }
                            else
                                baked_f4[vname] = orig4
                            end
                        end
                        any_v = true; total_f4 = total_f4 + 1
                    end
                end
            end
            if any_v then
                mats[#mats + 1] = {
                    idx = mi, name = mname, is_effect = is_effect_material(mname),
                    f1 = f1_vars, f4 = f4_vars,
                    baked_f1 = baked_f1, baked_f4 = baked_f4,
                }
            end
        end
    end
    if (total_f1 + total_f4) == 0 then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        if STATE.color_api == nil then STATE.color_api = "baked_mdf2_only" end
        MESH_CACHE[key] = { mesh = nil, mats = {}, active_preset = nil }
        return MESH_CACHE[key]
    end
    STATE.material_api = "via.render.Mesh"
    if total_f4 > 0 and Vector4f and type(Vector4f.new) == "function" then
        STATE.color_api = "via.render.Mesh"
    else
        STATE.color_api = "baked_mdf2_only"
    end
    MESH_CACHE[key] = { mesh = mesh, mats = mats, active_preset = "dormant" }
    push_log(string.format("via.render.Mesh cached key=%s mats=%d f1=%d f4=%d", key, #mats, total_f1, total_f4))
    return MESH_CACHE[key]
end

local function make_vec4(arr)
    if Vector4f and type(Vector4f.new) == "function" then
        return safe(function() return Vector4f.new(arr[1], arr[2], arr[3], arr[4]) end)
    end
    return nil
end

local function apply_mesh_preset(ent, key, preset_name)
    local is_restore = (preset_name == nil or preset_name == "dormant")
    if not is_restore and not CONFIG.mesh_glow then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        if STATE.color_api == nil then STATE.color_api = "baked_mdf2_only" end
        return 0, 0
    end
    local c = is_restore and MESH_CACHE[key] or ensure_mesh_cache(ent, key)
    if not c or not c.mesh or #c.mats == 0 then return 0, 0 end
    local target_preset = is_restore and "dormant" or preset_name
    if c.active_preset == target_preset then return 0, 0 end -- zero writes on steady frames!
    local f1_writes, f4_writes = 0, 0
    if target_preset == "dormant" then
        for _, m in ipairs(c.mats) do
            for vname, vi in pairs(m.f1) do
                local bv = m.baked_f1[vname]
                if bv ~= nil then
                    if pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, bv) end) then
                        f1_writes = f1_writes + 1
                    end
                end
            end
            for vname, vi in pairs(m.f4) do
                local bv4 = m.baked_f4[vname]
                if bv4 ~= nil then
                    local out4 = (type(bv4) == "table" and type(bv4[1]) == "number") and (make_vec4(bv4) or bv4) or bv4
                    if out4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, out4) end) then
                        f4_writes = f4_writes + 1
                    end
                end
            end
        end
    else
        local preset = MESH_PRESETS[target_preset]
        if not preset then return 0, 0 end
        for _, m in ipairs(c.mats) do
            local tbl_f1 = m.is_effect and preset.effect_f1 or preset.f1
            local tbl_f4 = m.is_effect and preset.effect_f4 or preset.f4
            if tbl_f1 then
                for vname, vi in pairs(m.f1) do
                    local val = tbl_f1[vname]
                    if val ~= nil then
                        if pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, val) end) then
                            f1_writes = f1_writes + 1
                        end
                    end
                end
            end
            if tbl_f4 and Vector4f and type(Vector4f.new) == "function" then
                for vname, vi in pairs(m.f4) do
                    local arr = tbl_f4[vname]
                    if arr ~= nil then
                        local v4 = make_vec4(arr)
                        if v4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, v4) end) then
                            f4_writes = f4_writes + 1
                        end
                    end
                end
            end
        end
    end
    c.active_preset = target_preset
    return f1_writes, f4_writes
end

local function set_mot_speed(ent, inst, rate)
    if rate == nil or math.abs(rate - 1.0) <= 1e-4 then
        if inst.applied_mot_rate ~= nil or inst.mot_speed_active then
            probe_call(ent, "resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY)
            inst.mot_speed_active = false
            inst.applied_mot_rate = nil
            inst.mot_speed_rate = nil
        end
        return
    end
    if inst.applied_mot_rate == nil or math.abs(inst.applied_mot_rate - rate) > 1e-4 then
        probe_call(ent, "setEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY, rate)
        inst.mot_speed_active = true
        inst.applied_mot_rate = rate
        inst.mot_speed_rate = rate
    end
end

-- Clear the runtime effects of every tracked instance (death, quest end, self-disable)
cleanup_all = function()
    for key, ent in pairs(REFS) do
        safe(function() apply_mesh_preset(ent, key, "dormant") end)
        safe(function()
            local inst = STATE.instances[key]
            if inst and inst.mot_speed_active then
                ent:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY)
                inst.mot_speed_active = false
                inst.applied_mot_rate = nil
                inst.mot_speed_rate = nil
            end
        end)
        REFS[key] = nil
        MESH_CACHE[key] = nil
    end
end

-- ---------------------------------------------------------------- motion-frame pause & death/capture helpers
local function read_motion(ent)
    if not ent then return nil, nil end
    local bank = to_num_any(safe(function() return ent:call("getMotionBankID_Layer", 0) end))
    local mot = to_num_any(safe(function() return ent:call("getMotionID_Layer", 0) end))
    return bank, mot
end

local function read_motion_frame(ent)
    if not ent then return nil end
    local f = to_num_any(safe(function() return ent:call("getMotionNowFrame_Layer", 0) end))
    if f ~= nil then return f end
    local mot_comp = safe(function() return ent:call("get_RefMotion") end)
    if not mot_comp then return nil end
    local layer = safe(function() return mot_comp:call("getLayer", 0) end)
    if not layer then return nil end
    return to_num_any(safe(function() return layer:call("get_Frame") end))
end

local function is_enemy_dead_or_captured(ent)
    if not ent then return false end
    for _, mname in ipairs({ "isDead", "get_IsDead", "isDie", "isCapture", "get_IsCapture", "isCaptured" }) do
        local v = safe(function() return ent:call(mname) end)
        if v == true then return true end
    end
    return false
end

local function update_instance_sim_time(ent, inst, wall_now)
    local wall_dt = math.max(0.0, wall_now - (inst.last_wall_t or wall_now))
    inst.last_wall_t = wall_now
    if inst.sim_t == nil then
        inst.sim_t = wall_now
        inst.first_sim_t = wall_now
    end
    local bank, mot = read_motion(ent)
    local mframe = read_motion_frame(ent)
    if mframe ~= nil then
        local anim_key = string.format("%s:%s:%.4f", tostring(bank), tostring(mot), mframe)
        if inst.last_anim_key == nil then
            inst.last_anim_key = anim_key
            inst.same_anim_wall_s = 0.0
            return inst.sim_t, false
        end
        if anim_key == inst.last_anim_key then
            inst.same_anim_wall_s = (inst.same_anim_wall_s or 0.0) + wall_dt
            if inst.same_anim_wall_s >= 0.05 then
                -- Monster motion frame is frozen (single-player pause): 0 timer advance, 0 mesh writes.
                return inst.sim_t, true
            end
            return inst.sim_t, false
        end
        inst.last_anim_key = anim_key
        inst.same_anim_wall_s = 0.0
        inst.sim_t = inst.sim_t + math.min(wall_dt, 0.25)
        return inst.sim_t, false
    end
    -- Fallback when motion frame API is unavailable (e.g. minimal offline mocks)
    inst.sim_t = inst.sim_t + math.min(wall_dt, 0.25)
    return inst.sim_t, false
end

-- ---------------------------------------------------------------- per-instance ladder
local function ensure_instance(ent, key, frame, now)
    local inst = STATE.instances[key]
    if inst == nil then
        inst = {
            first_frame = frame, seen_frame = frame, first_t = now, seen_t = now,
            last_wall_t = now, sim_t = now, first_sim_t = now,
            last_anim_key = nil, same_anim_wall_s = 0.0,
            phase = "dormant", pulse_half = nil, energy = 0,
            add_requests = 0, sub_requests = 0,
            material_calls = 0, color_calls = 0,
            horn_break_level = 0, horn_breaks = 0,
            total_part_breaks = 0, part_break_discharges = 0,
            stagger_discharges = 0, prev_down = false,
            combat_hits_buffed = 0,
            truecharge_start_t = nil, last_kick_t = nil,
            cooldown_until_t = nil, fail_count = 0,
            mot_speed_active = false, applied_mot_rate = nil, mot_speed_rate = nil,
        }
        STATE.instances[key] = inst
        push_log("enter key=" .. key)
    end
    REFS[key] = ent
    return inst
end

local function read_energy(ent, inst, now)
    local mgr, ok = probe_get(ent, "<RefEnemyUniqueEnergyManager>k__BackingField")
    if not ok then return nil, false end
    if mgr ~= nil then
        local getter, max_getter = discover_energy_getter()
        if getter then
            local v, vok = probe_call(mgr, getter)
            if not vok then return nil, false end
            if type(v) == "number" then
                local norm = v
                if max_getter then
                    local mv = to_num_any(safe(function() return mgr:call(max_getter) end))
                    if mv ~= nil and mv > 1.0 then
                        norm = math.max(0.0, math.min(1.0, v / mv))
                    end
                end
                STATE.energy_source = "manager:" .. getter
                return norm, true
            end
        end
    end
    -- Pause-safe heuristic ramp (FPS-independent)
    STATE.energy_source = STATE.energy_source or "heuristic"
    local span_s = now - (inst.first_sim_t or inst.first_t)
    if span_s < 0 then span_s = 0 end
    return math.min(1.0, span_s / CFG.charge_sec), true
end

local function prune_instance(key, why)
    local inst = STATE.instances[key]
    push_log(string.format("prune stale key=%s phase=%s (%s)", key, tostring(inst and inst.phase), why))
    REFS[key] = nil
    MESH_CACHE[key] = nil
    STATE.instances[key] = nil
end

local function instance_failure(inst, key, why)
    inst.fail_count = (inst.fail_count or 0) + 1
    if inst.fail_count < CFG.instance_fail_limit then return false end
    prune_instance(key, string.format("%d consecutive handle failures: %s", inst.fail_count, why))
    return true
end

local function request_add_energy(ent, inst, delta)
    if probe_set(ent, "_RequestAddUniqueEnergyValue", delta) then
        inst.add_requests = inst.add_requests + 1
        return true
    end
    return false
end

local function request_sub_energy(ent, inst, delta)
    if probe_set(ent, "_RequestSubUniqueEnergyValue", delta) then
        inst.sub_requests = inst.sub_requests + 1
        return true
    end
    return false
end

-- Returns horn_level, total_break_sum, ok
local function read_parts_break_summary(ent)
    local lvls, lok = probe_call(ent, "getPartsBreakLevels")
    if not lok then return nil, nil, false end
    if lvls == nil then return 0, 0, true end
    local horn_raw = safe(function() return lvls:get_element(CFG.horn_parts_group) end)
    if horn_raw == nil then
        horn_raw = safe(function() return lvls[CFG.horn_parts_group] end)
    end
    local horn_lvl = to_num_any(horn_raw) or 0
    local total = 0
    local sz = to_num_any(safe(function() return lvls:call("get_size") end))
    if sz ~= nil and sz > 0 then
        if sz > 16 then sz = 16 end
        for i = 0, sz - 1 do
            local v = to_num_any(safe(function() return lvls:get_element(i) end))
            if v ~= nil and v > 0 then total = total + v end
        end
    elseif type(lvls) == "table" then
        for _, v in pairs(lvls) do
            local n = to_num_any(v)
            if n ~= nil and n > 0 then total = total + n end
        end
    else
        total = horn_lvl
    end
    if total < horn_lvl then total = horn_lvl end
    return horn_lvl, total, true
end

local function read_is_stagger_down(ent)
    local d = safe(function() return ent:call("isDown") end)
    if type(d) == "boolean" then return d end
    local d2 = safe(function() return ent:call("isDamageStagger") end)
    if type(d2) == "boolean" then return d2 end
    local d3 = safe(function() return ent:get_field("_IsDown") end)
    if type(d3) == "boolean" then return d3 end
    return false
end

local function tick_instance(ent, key, frame, wall_now)
    local inst = ensure_instance(ent, key, frame, wall_now)
    inst.seen_frame = frame
    inst.seen_t = wall_now
    if not CONFIG.mesh_glow and MESH_CACHE[key] and MESH_CACHE[key].active_preset ~= "dormant" then
        apply_mesh_preset(ent, key, "dormant")
    end
    local now, is_paused = update_instance_sim_time(ent, inst, wall_now)
    if is_paused then
        return
    end
    local energy, alive = read_energy(ent, inst, now)
    if not alive then
        instance_failure(inst, key, "energy probe threw")
        return
    end
    inst.energy = energy

    local horn_lvl, total_breaks, horn_ok = read_parts_break_summary(ent)
    if not horn_ok then
        instance_failure(inst, key, "parts break probe threw")
        return
    end

    -- 1. Horn break discharge (lv 1 & 2): immediately drops True-Charge / charging -> cooldown
    local discharged = false
    local horn_broke = horn_lvl > (inst.horn_break_level or 0)
    local other_part_broke = (not horn_broke) and (total_breaks > (inst.total_part_breaks or 0))
    if horn_broke then
        inst.horn_break_level = horn_lvl
        inst.total_part_breaks = math.max(inst.total_part_breaks or 0, total_breaks)
        inst.horn_breaks = (inst.horn_breaks or 0) + 1
        STATE.horn_breaks = STATE.horn_breaks + 1
        if inst.phase == "truecharge" or inst.phase == "charging" then
            discharged = true
            inst.truecharge_start_t = nil
            inst.pulse_half = nil
            inst.cooldown_until_t = now + CFG.cooldown_sec * (horn_lvl >= 2 and 2 or 1)
            if not request_sub_energy(ent, inst, CFG.horn_break_sub_energy) then
                instance_failure(inst, key, "horn break sub energy threw")
                return
            end
            set_mot_speed(ent, inst, nil)
            local f, c = apply_mesh_preset(ent, key, "dormant")
            inst.material_calls = inst.material_calls + f
            inst.color_calls = inst.color_calls + c
            push_log(string.format("horn break (lv=%d) key=%s: True-Charge dropped -> cooldown", horn_lvl, key))
        else
            push_log(string.format("horn break (lv=%d) key=%s", horn_lvl, key))
        end
    elseif other_part_broke then
        inst.total_part_breaks = total_breaks
        if inst.phase == "truecharge" then
            discharged = true
            inst.truecharge_start_t = nil
            inst.pulse_half = nil
            inst.cooldown_until_t = now + CFG.part_discharge_sec
            inst.part_break_discharges = (inst.part_break_discharges or 0) + 1
            STATE.part_break_discharges = STATE.part_break_discharges + 1
            if not request_sub_energy(ent, inst, CFG.part_break_sub_energy) then
                instance_failure(inst, key, "part break sub energy threw")
                return
            end
            set_mot_speed(ent, inst, nil)
            local f, c = apply_mesh_preset(ent, key, "dormant")
            inst.material_calls = inst.material_calls + f
            inst.color_calls = inst.color_calls + c
            push_log(string.format("part break discharge (total=%d) key=%s: True-Charge dropped -> cooldown", total_breaks, key))
        end
    end

    -- 2. Stagger / knockdown rising-edge discharge during True-Charge (skipped if already discharged this frame)
    local is_down = read_is_stagger_down(ent)
    if not discharged and is_down and not inst.prev_down and inst.phase == "truecharge" then
        inst.truecharge_start_t = nil
        inst.pulse_half = nil
        inst.cooldown_until_t = now + CFG.cooldown_sec
        inst.stagger_discharges = (inst.stagger_discharges or 0) + 1
        STATE.stagger_discharges = STATE.stagger_discharges + 1
        if not request_sub_energy(ent, inst, CFG.stagger_sub_energy) then
            instance_failure(inst, key, "stagger sub energy threw")
            return
        end
        set_mot_speed(ent, inst, nil)
        local f, c = apply_mesh_preset(ent, key, "dormant")
        inst.material_calls = inst.material_calls + f
        inst.color_calls = inst.color_calls + c
        push_log("stagger discharge key=" .. key .. ": True-Charge dropped -> cooldown")
    end
    inst.prev_down = is_down

    local charge_state = to_num_any(safe(function() return ent:call("getCurrentChargeState") end))
    local enraged = (safe(function() return ent:call("isAngerLead") end) == true)
    local tc_limit = enraged and CFG.truecharge_enraged_sec or CFG.truecharge_sec
    local cooling = inst.cooldown_until_t ~= nil and now < inst.cooldown_until_t
    local native_tc = (charge_state == 2 and enraged)

    -- 3. Unconditional hard wall-clock True-Charge timeout BEFORE phase evaluation (zero 1-frame lag,
    --    prevents infinite True-Charge lock even if native_tc persists).
    if inst.phase == "truecharge" and inst.truecharge_start_t ~= nil and (now - inst.truecharge_start_t) >= tc_limit then
        inst.truecharge_start_t = nil
        inst.pulse_half = nil
        inst.cooldown_until_t = now + CFG.cooldown_sec
        cooling = true
        if not request_sub_energy(ent, inst, CFG.add_energy_chunk) then
            instance_failure(inst, key, "energy sub request threw")
            return
        end
        push_log(string.format("truecharge end (hard timeout %.2fs) key=%s", tc_limit, key))
    end

    local phase
    if cooling then
        phase = "dormant"
    elseif native_tc then
        phase = "truecharge"
    elseif inst.truecharge_start_t ~= nil and (now - inst.truecharge_start_t) < tc_limit then
        phase = "truecharge"
    elseif energy >= CFG.energy_high then
        phase = "truecharge"
    elseif energy >= CFG.energy_low or charge_state == 1 then
        phase = "charging"
    else
        phase = "dormant"
    end

    if phase ~= inst.phase then
        push_log(string.format("phase %s -> %s key=%s energy=%.3f", inst.phase, phase, key, energy))
        if phase == "truecharge" then
            if inst.truecharge_start_t == nil then
                inst.truecharge_start_t = now
                inst.cooldown_until_t = nil
            end
            inst.pulse_half = 0
            local spd = ((inst.horn_break_level or 0) >= 2) and CFG.truecharge_mot_speed_broken or CFG.truecharge_mot_speed
            set_mot_speed(ent, inst, spd)
            local f, c = apply_mesh_preset(ent, key, "truecharge_hi")
            inst.material_calls = inst.material_calls + f
            inst.color_calls = inst.color_calls + c
        elseif phase == "charging" then
            inst.pulse_half = nil
            set_mot_speed(ent, inst, nil)
            local f, c = apply_mesh_preset(ent, key, "charging")
            inst.material_calls = inst.material_calls + f
            inst.color_calls = inst.color_calls + c
        else
            -- dormant / cooldown: restore exact baked MDF2 snapshots and reset mot speed
            inst.pulse_half = nil
            local f, c = apply_mesh_preset(ent, key, "dormant")
            inst.material_calls = inst.material_calls + f
            inst.color_calls = inst.color_calls + c
            set_mot_speed(ent, inst, nil)
        end
        inst.phase = phase
        STATE.transitions = STATE.transitions + 1
    end

    if phase == "charging" then
        if inst.last_kick_t == nil or (now - inst.last_kick_t) >= CFG.kick_sec then
            inst.last_kick_t = now
            if not request_add_energy(ent, inst, CFG.add_energy_chunk) then
                instance_failure(inst, key, "energy add request threw")
                return
            end
        end
    elseif phase == "truecharge" then
        if inst.truecharge_start_t == nil then inst.truecharge_start_t = now end
        local span_s = math.max(0.0, now - inst.truecharge_start_t)
        local half = math.floor(span_s / CFG.pulse_half_sec) % 2
        if half ~= inst.pulse_half then
            inst.pulse_half = half
            local preset = (half == 0) and "truecharge_hi" or "truecharge_lo"
            local f, c = apply_mesh_preset(ent, key, preset)
            inst.material_calls = inst.material_calls + f
            inst.color_calls = inst.color_calls + c
        end
        if inst.last_kick_t == nil or (now - inst.last_kick_t) >= CFG.truecharge_kick_sec then
            inst.last_kick_t = now
            if not request_add_energy(ent, inst, 1) then
                instance_failure(inst, key, "truecharge top-up request threw")
                return
            end
        end
    end
    inst.fail_count = 0
end

-- ---------------------------------------------------------------- per-frame driver
local SLOT_KEY = {}

local function tick()
    STATE.frame = STATE.frame + 1
    local frame = STATE.frame
    local now = now_sec()
    local mgr = sdk_try("get_managed_singleton:snow.enemy.EnemyManager", function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if mgr == nil then
        if next(STATE.instances) ~= nil then
            safe(cleanup_all)
            STATE.instances = {}
            SLOT_KEY = {}
            push_log("EnemyManager gone: instance state cleared, materials/mot_speed reset")
        end
        return
    end
    local count = call_any(mgr, "getBossEnemyCount")
    if type(count) ~= "number" then
        return
    end
    local seen = {}
    local vanilla_57_seen = false
    for i = 0, count - 1 do
        local ent, ok = probe_call(mgr, "getBossEnemy(System.Int32)", i)
        if ok and ent ~= nil then
            local et, field_ok = probe_get(ent, "<EnemyType>k__BackingField")
            if not field_ok then
                local key = SLOT_KEY[i]
                local inst = key and STATE.instances[key]
                if inst ~= nil then
                    if not instance_failure(inst, key, "EnemyType probe threw on slot " .. tostring(i)) then
                        seen[key] = true
                    end
                end
            elseif type(et) == "number" then
                if (et & 0xFF) == 57 and et ~= STATE.emtype then vanilla_57_seen = true end
                if et == STATE.emtype then
                    local key = safe(function() return tostring(ent:get_address()) end) or ("boss-" .. tostring(i))
                    SLOT_KEY[i] = key
                    if is_enemy_dead_or_captured(ent) then
                        local inst = STATE.instances[key]
                        if inst ~= nil then
                            apply_mesh_preset(ent, key, "dormant")
                            set_mot_speed(ent, inst, nil)
                            REFS[key] = nil
                            MESH_CACHE[key] = nil
                            STATE.instances[key] = nil
                            push_log("dead/captured cleanup key=" .. key .. " phase=" .. tostring(inst.phase))
                        end
                    else
                        seen[key] = true
                        tick_instance(ent, key, frame, now)
                    end
                end
            end
        end
    end
    STATE.vanilla_species_present = vanilla_57_seen
    for key, inst in pairs(STATE.instances) do
        if not seen[key] and (now - (inst.seen_t or now)) >= CFG.cleanup_sec then
            local ent = REFS[key]
            if ent ~= nil then
                apply_mesh_preset(ent, key, "dormant")
                if inst.mot_speed_active then
                    probe_call(ent, "resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY)
                    inst.mot_speed_active = false
                    inst.applied_mot_rate = nil
                    inst.mot_speed_rate = nil
                end
                REFS[key] = nil
                MESH_CACHE[key] = nil
            end
            push_log("leave key=" .. key .. " phase=" .. tostring(inst.phase))
            STATE.instances[key] = nil
        end
    end
    if LAST_SAVE_T == nil or (now - LAST_SAVE_T) >= 5.0 then save_state() end
end

local function guarded(label, fn)
    return function(...)
        if STATE.disabled then return end
        FRAME_ERRORS = 0
        local ok, err = pcall(fn, ...)
        if not ok then
            record_error(label, err)
        elseif FRAME_ERRORS == 0 and not STATE.disabled then
            STATE.errors = 0
        end
    end
end

-- ---------------------------------------------------------------- combat gameplay effects
-- Wires Thunderblight (DebuffType = 2) + Thunder element + damage escalation during True-Charge
-- (scaled down when Both Horns are broken).
local fallback_rs_restore_stack = {}
local function get_rs_restore_stack()
    local hst = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
    if hst then
        hst.em057_rs_restore_stack = hst.em057_rs_restore_stack or {}
        return hst.em057_rs_restore_stack
    end
    return fallback_rs_restore_stack
end

local function find_attack_rsdata(hit)
    local shape = safe(function() return hit:call("get_AttackData") end)
    if not shape then return nil, nil, nil end
    local owner_type = to_num_any(safe(function() return shape:call("get_OwnerType") end))
    local cur = shape
    for _ = 1, 8 do
        cur = safe(function() return cur:call("get_ParentUserData") end)
        if not cur then break end
        local tn = safe(function() return cur:get_type_definition():get_full_name() end) or ""
        if tn:find("AttackRSData", 1, true) then
            return cur, owner_type, safe(function() return cur:call("get_Name") end)
        end
    end
    return nil, owner_type, nil
end

local function read_rs_num(rs, fields)
    for _, fname in ipairs(fields) do
        local v = to_num_any(safe(function() return rs:get_field(fname) end))
        if v ~= nil then return v end
    end
    return nil
end

local function write_rs_fields(rs, restores, fields, val)
    for _, fname in ipairs(fields) do
        local cur = to_num_any(safe(function() return rs:get_field(fname) end))
        if cur ~= nil then
            local ok = pcall(function() rs:set_field(fname, val) end)
            if ok then
                restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
            end
        end
    end
end

local function find_truecharged_instance(hit, owner_type, rs_name)
    local go = safe(function() return hit:call("get_AttackObject") end)
    if go ~= nil then
        local enemy = get_component(go, TYPE_ECB)
        if enemy ~= nil then
            local et = to_num_any(safe(function() return enemy:call("get_EnemyType") end))
            if et ~= STATE.emtype then return nil end
            local key = safe(function() return tostring(enemy:get_address()) end)
            local inst = key and STATE.instances[key]
            if inst and inst.phase == "truecharge" then return inst end
            return nil
        end
        local shell = get_component(go, TYPE_ESB)
        local owner = shell and safe(function() return shell:call("get_ParentEnemy") end)
        if owner ~= nil then
            local et = to_num_any(safe(function() return owner:call("get_EnemyType") end))
            if et == STATE.emtype then
                local key = safe(function() return tostring(owner:get_address()) end)
                local inst = key and STATE.instances[key]
                if inst and inst.phase == "truecharge" then return inst end
                return nil
            else
                return nil
            end
        end
    end
    -- Narrowed fallback (only when component owner resolution was unavailable):
    -- strictly requires em057_04 / em057 / thunderlord scoping; NEVER matches generic "emshell".
    if owner_type == 1 or owner_type == 2 then
        local go_name = go and safe(function() return go:call("get_Name") end) or ""
        local combined = (tostring(go_name) .. " " .. tostring(rs_name or "")):lower()
        local explicit = combined:find("em057_04", 1, true) ~= nil
        local em057_scoped = combined:find("em057", 1, true) ~= nil
            or combined:find("thunderlord", 1, true) ~= nil
        if explicit or (not STATE.vanilla_species_present and em057_scoped) then
            for _, inst in pairs(STATE.instances) do
                if inst.phase == "truecharge" then return inst end
            end
        end
    end
    return nil
end

local function install_combat_hook()
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then
        STATE.combat_hook = "unavailable"
        return false
    end
    local td = safe(function() return sdk.find_type_definition("snow.player.PlayerQuestBase") end)
    if not td then
        STATE.combat_hook = "unavailable"
        return false
    end
    local m = safe(function() return td:get_method("checkCalcDamage_DamageSide") end)
    if not m then
        STATE.combat_hook = "unavailable"
        return false
    end

    sdk.hook(m,
        function(args)
            local rs_stack = get_rs_restore_stack()
            local restores = {}
            rs_stack[#rs_stack + 1] = restores
            if STATE.disabled then return end
            local ok, err = pcall(function()
                local hit = sdk.to_managed_object(args[3])
                if not hit then return end
                local rs, owner_type, rs_name = find_attack_rsdata(hit)
                if not rs or (owner_type ~= 1 and owner_type ~= 2) then return end
                local inst = find_truecharged_instance(hit, owner_type, rs_name)
                if not inst then return end

                local mult = ((inst.horn_break_level or 0) >= 2) and CFG.truecharge_dmg_scale_broken or CFG.truecharge_dmg_scale
                for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
                    local cur = to_num_any(safe(function() return rs:get_field(fname) end))
                    if cur ~= nil and cur > 0 then
                        local scaled = math.min(99999, math.max(cur + 1, math.floor(cur * mult + 0.5)))
                        if pcall(function() rs:set_field(fname, scaled) end) then
                            restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
                        end
                    end
                end
                local cur_e = read_rs_num(rs, { "<AttackElement>k__BackingField", "_BaseAttackElement" })
                if cur_e == nil or cur_e == ELEM_NONE or cur_e == ELEM_THUNDER then
                    write_rs_fields(rs, restores, { "<AttackElement>k__BackingField", "_BaseAttackElement" }, ELEM_THUNDER)
                    local cur_ev = read_rs_num(rs, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" }) or 0
                    if cur_ev < 25 then
                        write_rs_fields(rs, restores, { "<AttackElementValue>k__BackingField", "_BaseAttackElementValue" }, 25)
                    end
                end
                local cur_d1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
                if cur_d1 == nil or cur_d1 == DEBUFF_NONE or cur_d1 == DEBUFF_THUNDER then
                    write_rs_fields(rs, restores, { "<DebuffType>k__BackingField", "_BaseDebuffType" }, DEBUFF_THUNDER)
                    local dv = read_rs_num(rs, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }) or 0
                    if dv < CFG.thunder_debuff_val then
                        write_rs_fields(rs, restores, { "<DebuffValue>k__BackingField", "_BaseDebuffValue" }, CFG.thunder_debuff_val)
                    end
                    local ds = read_rs_num(rs, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" }) or 0
                    if ds < CFG.thunder_debuff_sec then
                        write_rs_fields(rs, restores, { "<DebuffSec>k__BackingField", "_BaseDebuffSec" }, CFG.thunder_debuff_sec)
                    end
                    STATE.thunderblight_applied = STATE.thunderblight_applied + 1
                else
                    local cur_d2 = read_rs_num(rs, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" })
                    if cur_d2 == nil or cur_d2 == DEBUFF_NONE or cur_d2 == DEBUFF_THUNDER then
                        write_rs_fields(rs, restores, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" }, DEBUFF_THUNDER)
                        write_rs_fields(rs, restores, { "<DebuffValue2>k__BackingField", "_BaseDebuffValue2" }, CFG.thunder_debuff_val)
                        write_rs_fields(rs, restores, { "<DebuffSec2>k__BackingField", "_BaseDebuffSec2" }, CFG.thunder_debuff_sec)
                        STATE.thunderblight_applied = STATE.thunderblight_applied + 1
                    end
                end
                if #restores > 0 then
                    inst.combat_hits_buffed = (inst.combat_hits_buffed or 0) + 1
                    STATE.combat_hits_buffed = STATE.combat_hits_buffed + 1
                end
            end)
            if ok then
                STATE.combat_errors = 0
            else
                record_combat_error("combat_hook", err)
            end
        end,
        function(retval)
            local rs_stack = get_rs_restore_stack()
            local depth = #rs_stack
            if depth > 0 then
                local list = rs_stack[depth]
                rs_stack[depth] = nil
                for i = #list, 1, -1 do
                    local r = list[i]
                    pcall(function() r.rs:set_field(r.field, r.prev) end)
                end
            end
            return retval
        end
    )
    STATE.combat_hook = "installed"
    return true
end

resolve_emtype()
install_combat_hook()
push_log(string.format("loaded emtype=%s source=%s combat_hook=%s", tostring(STATE.emtype), tostring(STATE.emtype_source), tostring(STATE.combat_hook)))
save_state()

if re and type(re.on_frame) == "function" then
    re.on_frame(guarded("on_frame", tick))
else
    push_log("re.on_frame unavailable; controller idle")
end

if re and type(re.on_draw_ui) == "function" and imgui then
    re.on_draw_ui(function()
        if imgui.tree_node("GU Thunderlord (em057_04) True-Charge") then
            local changed, val = imgui.checkbox("Runtime Mesh Glow Shader Override (default OFF)", CONFIG.mesh_glow)
            if changed then
                CONFIG.mesh_glow = val
                if not val then
                    for key, ent in pairs(REFS) do
                        safe(function() apply_mesh_preset(ent, key, "dormant") end)
                    end
                end
            end
            imgui.tree_pop()
        end
    end)
end
