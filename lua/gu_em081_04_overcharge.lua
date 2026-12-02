--[[
gu_em081_04_overcharge.lua -- L5-v3 runtime controller for our independent custom entity
`em081_04` (Boltreaver Astalos, EmType 1105, dynamic entities.json EmType lookup, src em081_00).

What it does (offline design + EGM Goldfish verified 2026-11-27, BOLTREAVER-L5V3-EGM-REVIEW.md):
  1. Gate: only instances whose `snow.enemy.EnemyCharacterBase.<EnemyType>k__BackingField` equals the
     EmType resolved from `reframework/data/gu_newem/entities.json` (entry with dst == "em081_04";
     fallback 1105). The EnemyTypeIndex (125) is NEVER hardcoded and never compared.
  2. FPS-Independent Wall-Clock State Ladder: dormant -> charging (Green) -> Cyan Overcharge
     (青电超带电) -> cooldown, using a monotonic delta-accumulator `now_sec()` (never jumps
     backwards on sub-ms ticks; steps +1/60s only after >=5 consecutive identical ticks in
     synchronous offline VM loops). Replays the 12 GU mirrored part states 33..44 as 6 pairs
     (half=0.40s, pair=0.80s), logging every transition.
  3. Native Energy Source Priority (strictly read-only toward Em081ElectricPart):
     (a) `Em081CharacterBase:call("get_ElectricPart")` (System.Array via `get_size()`/`get_element(i)`)
         reading `<Storage>` (`get_Storage() / 100.0`, binary-verified clamped [0..100] at `0x3795170`)
         and `get_IsElectrificationParts()` (`Head=1, Wing=2, Tail=4`);
     (b) `EnemyUniqueEnergyManager` discovered getter (`getValue()`/`getMaxValue()`, or `get_Energy`);
     (c) Wall-clock heuristic ramp `(now - first_t) / charge_sec (10.0s)`.
  4. Hard Wall-Clock Overcharge Timeout + Authentic MHGU Part-Flinch Cyan -> Green Downgrade:
     - Dynamic duration: Head charged (`elec_flags & 1 ~= 0`) -> 66.67s; Wing/default -> 53.33s.
     - Unconditional timeout at `span_s >= dur` even while native `elec_flags > 0` (prevents lock).
     - Part-flinch detection during overcharge (`prev_elec_flags > 0 and (prev_elec_flags & ~elec_flags) ~= 0`):
       immediately downgrades `overcharge -> charging` (Green tier, NOT dormant!) with a 10s
       grace window (`in_flinch_grace`) that holds `"charging"` even if single-part storage drops to 0.
  5. Real Runtime Cyan Visuals via `via.render.Mesh` (`<RefMesh>k__BackingField`, offset 1112):
     - Caches `(matIdx, varIdx)` + initial baked float/float4 snapshots once per instance (skipping `eye1`).
     - Modulates verified shader uniforms (`DetailEmissive_Intensity`, `TIKUDEN_flicker_intensity`,
       `TAIDEN_clow_tosaka_flicker_intensity`, `TAIDEN`, `TIKUDEN`, `A_Rim_Emissive_inetensity`,
       `TIKUDEN_flicker_color`, `A_Rim_Emissive_color`, `B_Rim_Emissive_color`) ONLY on phase or
       flicker-half transitions (zero writes on steady frames), and restores exact baked snapshots
       on dormant/cooldown/death/cleanup/disable. Falls back cleanly to `baked_mdf2_only` when
       `RefMesh` is absent.
  6. Combat Escalation (`PlayerQuestBase.checkCalcDamage_DamageSide`):
     - During Cyan Overcharge, scales damage x1.22 and ensures Thunder element + Thunderblight
       (preserving `DebuffType1 == Paralyze (7)` by writing Thunderblight into `DebuffType2`).

Safety discipline:
  - Every hook and every discovered call is wrapped in pcall; a consecutive-error counter
    (MAX_ERRORS = 5) disables the script, restores baked visuals/mot_speed, and records the reason.
  - A dead / despawning boss handle is NOT a controller error: pruned after `instance_fail_limit`
    consecutive handle failures without touching the global circuit breaker.
]]

local TAG = "[gu_em081_04_overcharge]"
local DATA_DIR = "gu_em081_04_overcharge/" -- relative to reframework/data/ (json.dump_file root)
local MAX_ERRORS = 5

-- User-facing toggleable config (runtime shader override defaults OFF to prevent over-bright stacking with MDF2 rim)
local CONFIG = {
    mesh_glow = false,
}

-- Ladder tuning (ALL durations in wall-clock seconds so 60/120/144/240 Hz behave identically)
local CFG = {
    poll_interval_sec = 0.10,    -- 10 Hz EnemyManager polling throttle (eliminates per-frame reflection spam)
    half_sec = 0.40,             -- one mirrored half (24f @ 60fps)
    pair_sec = 0.80,             -- one of the 6 pairs (48f @ 60fps)
    charge_sec = 10.0,           -- heuristic fallback charge ramp when no native source exists
    kick_sec = 0.50,             -- energy request cadence while charging (30f @ 60fps)
    overcharge_kick_sec = 1.00,  -- top-up cadence while overcharged
    overcharge_sec = 53.33,      -- w21/w27/w33: wing/default overcharge duration
    overcharge_head_sec = 66.67, -- w21/w27/w33: head/crown overcharge duration
    cooldown_sec = 15.0,         -- forced recharge gap after wall-clock overcharge timeout
    flinch_grace_sec = 10.0,     -- Cyan -> Green (charging) hold window after part-flinch discharge
    cleanup_sec = 0.50,          -- an instance unseen this long is cleaned up
    instance_fail_limit = 5,     -- consecutive dead-handle failures before that instance is pruned
    energy_low = 0.35,           -- charge threshold (charging)
    energy_high = 0.75,          -- overcharge threshold
    add_energy_chunk = 3,        -- _RequestAddUniqueEnergyValue per kick
    base_emissive = 1.0,
    boost_emissive = 1.8,
    overcharge_mot_speed = 1.08, -- EnemyMotSpeedType.UniqueEnergy (5) during overcharge
    overcharge_dmg_scale = 1.22, -- damage multiplier on hits while in Cyan Overcharge
    thunder_debuff_val = 100,    -- DebuffValue for Thunderblight (2)
    thunder_debuff_sec = 30.0,   -- DebuffSec for Thunderblight (2)
}

local DEBUFF_NONE    = 0
local DEBUFF_THUNDER = 2 -- Enums_Internal.hpp:185554
local ELEM_NONE      = 0
local ELEM_THUNDER   = 2 -- Enums_Internal.hpp:173542
local MOT_SPEED_UNIQUE_ENERGY = 5 -- EnemyMotSpeedType.UniqueEnergy (Enums_Internal.hpp:45769)

-- Verified via.render.Mesh uniform names on em081_04.mdf2.23 (skipping Mat #0 eye1).
-- Note exact Capcom spelling: `A_Rim_Emissive_inetensity` (extra 'e').
local FLOAT1_UNIFORMS = {
    "DetailEmissive_Intensity",
    "TIKUDEN_flicker_intensity",
    "TAIDEN_clow_tosaka_flicker_intensity",
    "TAIDEN",
    "TIKUDEN",
    "A_Rim_Emissive_inetensity",
}
local FLOAT4_UNIFORMS = {
    "TIKUDEN_flicker_color",
    "A_Rim_Emissive_color",
    "B_Rim_Emissive_color",
}

local MESH_PRESETS = {
    charging = {
        f1 = {
            DetailEmissive_Intensity = 2.6,
            TIKUDEN_flicker_intensity = 2.8,
            TAIDEN_clow_tosaka_flicker_intensity = 3.8,
            TAIDEN = 0.5,
            TIKUDEN = 0.6,
            A_Rim_Emissive_inetensity = 1.4,
        },
        f4 = {
            TIKUDEN_flicker_color = { 0.20, 0.88, 1.00, 1.0 },
            A_Rim_Emissive_color  = { 0.08, 0.78, 1.00, 1.0 },
            B_Rim_Emissive_color  = { 0.00, 0.40, 0.90, 1.0 },
        },
    },
    overcharge_hi = {
        f1 = {
            DetailEmissive_Intensity = 4.2,
            TIKUDEN_flicker_intensity = 4.5,
            TAIDEN_clow_tosaka_flicker_intensity = 5.5,
            TAIDEN = 1.0,
            TIKUDEN = 1.0,
            A_Rim_Emissive_inetensity = 2.4,
        },
        f4 = {
            TIKUDEN_flicker_color = { 0.35, 0.95, 1.00, 1.0 },
            A_Rim_Emissive_color  = { 0.15, 0.88, 1.00, 1.0 },
            B_Rim_Emissive_color  = { 0.05, 0.55, 1.00, 1.0 },
        },
    },
    overcharge_lo = {
        f1 = {
            DetailEmissive_Intensity = 3.2,
            TIKUDEN_flicker_intensity = 3.4,
            TAIDEN_clow_tosaka_flicker_intensity = 4.2,
            TAIDEN = 0.8,
            TIKUDEN = 0.8,
            A_Rim_Emissive_inetensity = 1.7,
        },
        f4 = {
            TIKUDEN_flicker_color = { 0.15, 0.82, 1.00, 1.0 },
            A_Rim_Emissive_color  = { 0.05, 0.72, 0.96, 1.0 },
            B_Rim_Emissive_color  = { 0.00, 0.38, 0.88, 1.0 },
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
    emtype = nil,
    emtype_source = nil,
    energy_source = nil,
    material_api = nil,
    blink_api = nil,
    combat_hook = nil,
    combat_hits_buffed = 0,
    thunderblight_applied = 0,
    flinch_downgrades = 0,
    vanilla_species_present = false,
    log = {},
    instances = {},
    transitions = 0,
}

_G.GU_EM081_04_OVERCHARGE = STATE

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

-- Monotonic delta-accumulator wall-clock (EGM BLOCKER-2 fix):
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

local function get_component(go, typeof_t)
    if not go or not typeof_t then return nil end
    return safe(function() return go:call("getComponent(System.Type)", typeof_t) end)
end

local function to_num_enum(v)
    if type(v) == "number" then return v end
    if type(v) == "boolean" then return v and 1 or 0 end
    if v ~= nil and type(v) ~= "string" then
        local m = safe(function() return v:get_field("m_value") end)
        if type(m) == "number" then return m end
    end
    return tonumber(tostring(v))
end

local push_log, snapshot, save_state, cleanup_all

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
        emtype = STATE.emtype, emtype_source = STATE.emtype_source,
        energy_source = STATE.energy_source, material_api = STATE.material_api,
        blink_api = STATE.blink_api, combat_hook = STATE.combat_hook,
        combat_hits_buffed = STATE.combat_hits_buffed,
        thunderblight_applied = STATE.thunderblight_applied,
        flinch_downgrades = STATE.flinch_downgrades,
        transitions = STATE.transitions, log = lines,
    }
    local inst = {}
    for k, v in pairs(STATE.instances) do
        inst[#inst + 1] = {
            key = k, phase = v.phase, gu_state = v.gu_state, energy = v.energy,
            add_requests = v.add_requests, sub_requests = v.sub_requests,
            blink_calls = v.blink_calls, material_calls = v.material_calls,
            combat_hits_buffed = v.combat_hits_buffed,
            flinch_downgrades = v.flinch_downgrades,
            first_frame = v.first_frame, seen_frame = v.seen_frame,
        }
    end
    table.sort(inst, function(a, b) return a.key < b.key end)
    out.instances = inst
    return out
end

save_state = function()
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
            if type(ent) == "table" and ent.dst == "em081_04" and type(ent.emtype) == "number" then
                STATE.emtype = ent.emtype
                STATE.emtype_source = "data/gu_newem/entities.json:em081_04"
                return
            end
        end
        for _, ent in ipairs(list) do
            if type(ent) == "table" and ent.src == "em081_00" and type(ent.emtype) == "number" then
                local want = parse_slot_emtype(ent.dst)
                if want ~= nil and want == ent.emtype then
                    STATE.emtype = ent.emtype
                    STATE.emtype_source = "data/gu_newem/entities.json:src=em081_00"
                    return
                end
            end
        end
    end
    STATE.emtype = 1105
    STATE.emtype_source = "fallback-1105 (entities.json entry absent)"
end

local function call_any(obj, name, ...)
    local n = select("#", ...)
    local args = { ... }
    return sdk_try("call:" .. name, function() return obj:call(name, table.unpack(args, 1, n)) end)
end

-- ---------------------------------------------------------------- runtime discovery
local DISCOVERY = {
    energy_getter = nil, energy_max_getter = nil, energy_tried = false,
    blink_tried = false,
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

local function discover_blink_setter()
    if not DISCOVERY.blink_tried then
        DISCOVERY.blink_tried = true
        STATE.blink_api = "eyelid_only_skipped"
    end
    return nil
end

local function set_blink()
    discover_blink_setter()
    return 0
end

-- ---------------------------------------------------------------- via.render.Mesh visual engine
-- Caches (matIdx, varIdx) and snapshots initial baked float/float4 values once per instance
-- (SIMPLIFICATION-1: drift-proof restore!). Skips Mat #0 (`eye1`).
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

local function snapshot_vec4(v)
    if v == nil then return nil end
    local x = to_num_enum(safe(function() return v.x end))
    local y = to_num_enum(safe(function() return v.y end))
    local z = to_num_enum(safe(function() return v.z end))
    local w = to_num_enum(safe(function() return v.w end))
    if x ~= nil and y ~= nil and z ~= nil and w ~= nil then
        return { x = x, y = y, z = z, w = w }
    end
    if type(v) == "table" and type(v[1]) == "number" then
        return { x = v[1], y = v[2] or 0.0, z = v[3] or 0.0, w = v[4] or 1.0 }
    end
    return nil
end

local function ensure_mesh_cache(ent, key)
    local c = MESH_CACHE[key]
    if c ~= nil then return c end
    local mesh = resolve_mesh(ent)
    if mesh == nil then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        return nil
    end
    local ready = safe(function() return mesh:call("get_MaterialReady") end)
    if ready == false then return nil end
    local mat_num = to_num_enum(safe(function() return mesh:call("get_MaterialNum") end))
    if not mat_num or mat_num <= 0 then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        return nil
    end
    local mats = {}
    local total_vars = 0
    for mi = 0, mat_num - 1 do
        local mname = tostring(safe(function() return mesh:call("getMaterialName", mi) end) or "")
        if mname:lower() ~= "eye1" then
            local vnum = to_num_enum(safe(function() return mesh:call("getMaterialVariableNum", mi) end)) or 0
            local f1_vars, f4_vars, baked_f1, baked_f4 = {}, {}, {}, {}
            local any_v = false
            for vi = 0, vnum - 1 do
                local vname = safe(function() return mesh:call("getMaterialVariableName", mi, vi) end)
                if type(vname) == "string" then
                    if FLOAT1_SET[vname] then
                        f1_vars[vname] = vi
                        local orig = safe(function() return mesh:call("getMaterialFloat", mi, vi) end)
                        if type(orig) == "number" then baked_f1[vname] = orig end
                        any_v = true; total_vars = total_vars + 1
                    elseif FLOAT4_SET[vname] then
                        f4_vars[vname] = vi
                        local orig4 = snapshot_vec4(safe(function() return mesh:call("getMaterialFloat4", mi, vi) end))
                        if orig4 ~= nil then baked_f4[vname] = orig4 end
                        any_v = true; total_vars = total_vars + 1
                    end
                end
            end
            if any_v then
                mats[#mats + 1] = {
                    idx = mi, name = mname,
                    f1 = f1_vars, f4 = f4_vars,
                    baked_f1 = baked_f1, baked_f4 = baked_f4,
                }
            end
        end
    end
    if total_vars == 0 then
        if STATE.material_api == nil then STATE.material_api = "baked_mdf2_only" end
        MESH_CACHE[key] = { mesh = nil, mats = {}, active_preset = nil }
        return MESH_CACHE[key]
    end
    STATE.material_api = "via.render.Mesh"
    MESH_CACHE[key] = { mesh = mesh, mats = mats, active_preset = "dormant" }
    push_log(string.format("via.render.Mesh cached key=%s mats=%d uniforms=%d", key, #mats, total_vars))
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
        return 0
    end
    local c = is_restore and MESH_CACHE[key] or ensure_mesh_cache(ent, key)
    if not c or not c.mesh or #c.mats == 0 then return 0 end
    local target_preset = is_restore and "dormant" or preset_name
    if c.active_preset == target_preset then return 0 end -- zero writes on steady frames!
    local writes = 0
    if target_preset == "dormant" then
        for _, m in ipairs(c.mats) do
            for vname, vi in pairs(m.f1) do
                local bv = m.baked_f1[vname]
                if bv ~= nil then
                    if pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, bv) end) then
                        writes = writes + 1
                    end
                end
            end
            for vname, vi in pairs(m.f4) do
                local bv4 = m.baked_f4[vname]
                if bv4 ~= nil then
                    local out4 = nil
                    if type(bv4) == "table" and type(bv4.x) == "number" then
                        out4 = make_vec4({ bv4.x, bv4.y, bv4.z, bv4.w }) or bv4
                    elseif type(bv4) == "table" and type(bv4[1]) == "number" then
                        out4 = make_vec4(bv4) or bv4
                    else
                        out4 = bv4
                    end
                    if out4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, out4) end) then
                        writes = writes + 1
                    end
                end
            end
        end
    else
        local preset = MESH_PRESETS[target_preset]
        if not preset then return 0 end
        for _, m in ipairs(c.mats) do
            for vname, vi in pairs(m.f1) do
                local val = preset.f1[vname]
                if val ~= nil then
                    if pcall(function() c.mesh:call("setMaterialFloat", m.idx, vi, val) end) then
                        writes = writes + 1
                    end
                end
            end
            if Vector4f and type(Vector4f.new) == "function" then
                for vname, vi in pairs(m.f4) do
                    local arr = preset.f4[vname]
                    if arr ~= nil then
                        local v4 = make_vec4(arr)
                        if v4 ~= nil and pcall(function() c.mesh:call("setMaterialFloat4", m.idx, vi, v4) end) then
                            writes = writes + 1
                        end
                    end
                end
            end
        end
    end
    c.active_preset = target_preset
    return writes
end

local function set_mot_speed(ent, inst, rate)
    if rate == nil or math.abs(rate - 1.0) <= 1e-4 then
        if inst.applied_mot_rate ~= nil or inst.mot_speed_active then
            probe_call(ent, "resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY)
            inst.mot_speed_active = false
            inst.applied_mot_rate = nil
        end
        return
    end
    if inst.applied_mot_rate == nil or math.abs(inst.applied_mot_rate - rate) > 1e-4 then
        probe_call(ent, "setEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY, rate)
        inst.mot_speed_active = true
        inst.applied_mot_rate = rate
    end
end

cleanup_all = function()
    for key, ent in pairs(REFS) do
        safe(function() apply_mesh_preset(ent, key, "dormant") end)
        safe(function() set_blink(ent, false) end)
        safe(function()
            local inst = STATE.instances[key]
            if inst and inst.mot_speed_active then
                ent:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY)
                inst.mot_speed_active = false
            end
        end)
        REFS[key] = nil
        MESH_CACHE[key] = nil
    end
end

-- GU mirrored states 33..44 = six left/right pairs. pair 1 -> 33/34, ... pair 6 -> 43/44.
local function gu_state_for(pair, half)
    return 33 + (pair - 1) * 2 + (half % 2)
end

-- ---------------------------------------------------------------- motion-frame pause & death/capture helpers
local function read_motion(ent)
    if not ent then return nil, nil end
    local bank = to_num_enum(safe(function() return ent:call("getMotionBankID_Layer", 0) end))
    local mot = to_num_enum(safe(function() return ent:call("getMotionID_Layer", 0) end))
    return bank, mot
end

local function read_motion_frame(ent)
    if not ent then return nil end
    local f = to_num_enum(safe(function() return ent:call("getMotionNowFrame_Layer", 0) end))
    if f ~= nil then return f end
    local mot_comp = safe(function() return ent:call("get_RefMotion") end)
    if not mot_comp then return nil end
    local layer = safe(function() return mot_comp:call("getLayer", 0) end)
    if not layer then return nil end
    return to_num_enum(safe(function() return layer:call("get_Frame") end))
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
        inst.sim_t = inst.sim_t + math.min(wall_dt, 0.5)
        return inst.sim_t, false
    end
    inst.sim_t = inst.sim_t + wall_dt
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
            phase = "dormant", gu_state = nil, energy = 0,
            add_requests = 0, sub_requests = 0, blink_calls = 0,
            material_calls = 0, combat_hits_buffed = 0, flinch_downgrades = 0,
            overcharge_start_t = nil, last_kick_t = nil,
            cooldown_until_t = nil, flinch_grace_until_t = nil,
            prev_elec_flags = 0, fail_count = 0, mot_speed_active = false,
        }
        STATE.instances[key] = inst
        push_log("enter key=" .. key)
    end
    REFS[key] = ent
    return inst
end

-- Read Em081CharacterBase.<ElectricPart>[0..2]:get_Storage() via System.Array (0-based get_size/get_element).
-- Strictly read-only (EGM MAJOR-2). Returns normalized [0..1] energy or nil if unavailable.
local function read_electric_parts_energy(ent)
    local arr = safe(function() return ent:call("get_ElectricPart") end)
    if arr == nil then
        arr = safe(function() return ent:get_field("<ElectricPart>k__BackingField") end)
    end
    if arr == nil then return nil end
    local sz = to_num_enum(safe(function() return arr:call("get_size") end))
    local get_el = nil
    if sz ~= nil and sz > 0 then
        get_el = function(i) return safe(function() return arr:call("get_element", i) end) end
    elseif type(arr) == "table" and #arr > 0 then
        sz = #arr
        get_el = function(i) return arr[i + 1] end
    else
        return nil
    end
    local best = nil
    for i = 0, sz - 1 do
        local p = get_el(i)
        if p ~= nil then
            local st = to_num_enum(safe(function() return p:call("get_Storage") end))
            if st ~= nil then
                local norm = math.max(0.0, math.min(1.0, st / 100.0))
                if best == nil or norm > best then best = norm end
            end
        end
    end
    return best
end

local function read_energy(ent, inst, now)
    -- Priority 1: Native Em081CharacterBase.<ElectricPart>[0..2]:get_Storage()
    local ep_e = read_electric_parts_energy(ent)
    if ep_e ~= nil then
        STATE.energy_source = "em081:ElectricPart.Storage"
        return ep_e, true
    end
    -- Priority 2: EnemyUniqueEnergyManager (getValue/getMaxValue or mock get_Energy)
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
                    local mv = to_num_enum(safe(function() return mgr:call(max_getter) end))
                    if mv ~= nil and mv > 0 and v > 1.0 then
                        norm = math.max(0.0, math.min(1.0, v / mv))
                    end
                end
                STATE.energy_source = "manager:" .. getter
                return norm, true
            end
        end
    end
    -- Priority 3: Pause-safe heuristic ramp (FPS-independent)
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

    -- Read native electrification flags safely; preserve prev_elec_flags on transient probe failure (EGM MAJOR-1).
    local raw_ef, ef_ok = probe_call(ent, "get_IsElectrificationParts")
    local elec_flags = inst.prev_elec_flags or 0
    if ef_ok and raw_ef ~= nil then
        local parsed = to_num_enum(raw_ef)
        if parsed ~= nil then elec_flags = parsed end
    end

    -- Detect authentic MHGU part-flinch Cyan -> Green downgrade during overcharge (EGM MAJOR-1).
    local prev_ef = inst.prev_elec_flags or 0
    local dropped_bits = prev_ef & (~elec_flags)
    if inst.phase == "overcharge" and prev_ef > 0 and dropped_bits ~= 0 then
        inst.overcharge_start_t = nil
        inst.gu_state = nil
        inst.flinch_grace_until_t = now + CFG.flinch_grace_sec
        inst.flinch_downgrades = (inst.flinch_downgrades or 0) + 1
        STATE.flinch_downgrades = STATE.flinch_downgrades + 1
        push_log(string.format("part_flinch_downgrade cyan->green dropped=0x%x key=%s", dropped_bits, key))
    end

    local cooling = inst.cooldown_until_t ~= nil and now < inst.cooldown_until_t
    local in_flinch_grace = inst.flinch_grace_until_t ~= nil and now < inst.flinch_grace_until_t
    local blocked = cooling or in_flinch_grace

    -- Dynamic MHGU overcharge duration: Head (bit 0 = 1) -> 66.67s, Wing/default -> 53.33s.
    local oc_dur = ((elec_flags & 1) ~= 0) and CFG.overcharge_head_sec or CFG.overcharge_sec

    -- Check unconditional wall-clock timeout BEFORE phase evaluation (EGM MINOR-3: zero 1-frame lag).
    if inst.phase == "overcharge" and inst.overcharge_start_t ~= nil and (now - inst.overcharge_start_t) >= oc_dur then
        inst.overcharge_start_t = nil
        inst.gu_state = nil
        inst.cooldown_until_t = now + CFG.cooldown_sec
        cooling = true
        blocked = true
        if not request_sub_energy(ent, inst, CFG.add_energy_chunk) then
            instance_failure(inst, key, "energy sub request threw")
            return
        end
        push_log(string.format("overcharge end (timeout %.2fs) key=%s", oc_dur, key))
    end

    local phase
    if cooling then
        phase = "dormant"
    elseif in_flinch_grace then
        -- Hold Green ("charging") for the grace window even if single-part flinch zeroed storage.
        phase = "charging"
    elseif elec_flags > 0 then
        phase = "overcharge"
    elseif inst.overcharge_start_t ~= nil and (now - inst.overcharge_start_t) < oc_dur then
        phase = "overcharge"
    elseif energy >= CFG.energy_high then
        phase = "overcharge"
    elseif energy >= CFG.energy_low then
        phase = "charging"
    else
        phase = "dormant"
    end

    if phase ~= inst.phase then
        push_log(string.format("phase %s -> %s key=%s energy=%.3f", inst.phase, phase, key, energy))
        if phase == "overcharge" then
            if inst.overcharge_start_t == nil then
                inst.overcharge_start_t = now
                inst.cooldown_until_t = nil
            end
            set_mot_speed(ent, inst, CFG.overcharge_mot_speed)
            inst.material_calls = inst.material_calls + apply_mesh_preset(ent, key, "overcharge_hi")
        elseif phase == "charging" then
            set_blink(ent, false)
            set_mot_speed(ent, inst, nil)
            inst.material_calls = inst.material_calls + apply_mesh_preset(ent, key, "charging")
        else
            set_blink(ent, false)
            set_mot_speed(ent, inst, nil)
            inst.material_calls = inst.material_calls + apply_mesh_preset(ent, key, "dormant")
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
    elseif phase == "overcharge" then
        if inst.overcharge_start_t == nil then inst.overcharge_start_t = now end
        local span_s = math.max(0.0, now - inst.overcharge_start_t)
        local pair = (math.floor(span_s / CFG.pair_sec) % 6) + 1
        local half = math.floor(span_s / CFG.half_sec) % 2
        local gu = gu_state_for(pair, half)
        if gu ~= inst.gu_state then
            inst.gu_state = gu
            push_log(string.format("gu_state=%d pair=%d half=%d key=%s", gu, pair, half, key))
            inst.blink_calls = inst.blink_calls + set_blink(ent, half == 0)
            local preset = (half == 0) and "overcharge_hi" or "overcharge_lo"
            inst.material_calls = inst.material_calls + apply_mesh_preset(ent, key, preset)
        end
        if inst.last_kick_t == nil or (now - inst.last_kick_t) >= CFG.overcharge_kick_sec then
            inst.last_kick_t = now
            if not request_add_energy(ent, inst, 1) then
                instance_failure(inst, key, "overcharge top-up request threw")
                return
            end
        end
    end

    inst.prev_elec_flags = elec_flags
    inst.fail_count = 0
end

-- ---------------------------------------------------------------- per-frame driver (10 Hz throttled)
local SLOT_KEY = {}
local LAST_POLL_T = nil
local LAST_SAVE_T = nil
local FRAME_POLLED = false

local function tick()
    FRAME_ERRORS = 0
    FRAME_POLLED = false
    STATE.frame = STATE.frame + 1
    local frame = STATE.frame
    local now = now_sec()
    if LAST_POLL_T ~= nil and (now - LAST_POLL_T) < (CFG.poll_interval_sec - 1e-4) then
        return
    end
    LAST_POLL_T = now
    FRAME_POLLED = true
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
    local vanilla_81_seen = false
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
                if et == 81 then vanilla_81_seen = true end
                if et == STATE.emtype then
                    local key = safe(function() return tostring(ent:get_address()) end) or ("boss-" .. tostring(i))
                    SLOT_KEY[i] = key
                    if is_enemy_dead_or_captured(ent) then
                        local inst = STATE.instances[key]
                        if inst ~= nil then
                            apply_mesh_preset(ent, key, "dormant")
                            set_blink(ent, false)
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
    STATE.vanilla_species_present = vanilla_81_seen
    for key, inst in pairs(STATE.instances) do
        if not seen[key] and (now - (inst.seen_t or now)) >= CFG.cleanup_sec then
            local ent = REFS[key]
            if ent ~= nil then
                apply_mesh_preset(ent, key, "dormant")
                set_blink(ent, false)
                if inst.mot_speed_active then
                    probe_call(ent, "resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY)
                    inst.mot_speed_active = false
                end
                REFS[key] = nil
                MESH_CACHE[key] = nil
            end
            push_log("leave key=" .. key .. " phase=" .. tostring(inst.phase))
            STATE.instances[key] = nil
        end
    end
    if LAST_SAVE_T == nil or (now - LAST_SAVE_T) >= 5.0 then
        LAST_SAVE_T = now
        save_state()
    end
end

local function guarded(label, fn)
    return function(...)
        if STATE.disabled then return end
        FRAME_ERRORS = 0
        FRAME_POLLED = false
        local ok, err = pcall(fn, ...)
        if not ok then
            record_error(label, err)
        elseif FRAME_POLLED and FRAME_ERRORS == 0 and not STATE.disabled then
            STATE.errors = 0
        end
    end
end

-- ---------------------------------------------------------------- combat gameplay effects
-- Wires Thunderblight (DebuffType = 2) + Thunder element + damage escalation during Cyan Overcharge.
-- Preserves DebuffType1 == Paralyze (7) by writing Thunderblight into DebuffType2!
local fallback_rs_restore_stack = {}
local function get_rs_restore_stack()
    local hst = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
    if hst then
        hst.em081_rs_restore_stack = hst.em081_rs_restore_stack or {}
        return hst.em081_rs_restore_stack
    end
    return fallback_rs_restore_stack
end

local function find_attack_rsdata(hit)
    local shape = safe(function() return hit:call("get_AttackData") end)
    if not shape then return nil, nil, nil end
    local owner_type = to_num_enum(safe(function() return shape:call("get_OwnerType") end))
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
        local v = to_num_enum(safe(function() return rs:get_field(fname) end))
        if v ~= nil then return v end
    end
    return nil
end

local function write_rs_fields(rs, restores, fields, val)
    for _, fname in ipairs(fields) do
        local cur = to_num_enum(safe(function() return rs:get_field(fname) end))
        if cur ~= nil then
            local ok = pcall(function() rs:set_field(fname, val) end)
            if ok then
                restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
            end
        end
    end
end

local function find_overcharged_instance(hit, owner_type, rs_name)
    local go = safe(function() return hit:call("get_AttackObject") end)
    if go ~= nil then
        local enemy = get_component(go, TYPE_ECB)
        if enemy ~= nil then
            local et = to_num_enum(safe(function() return enemy:call("get_EnemyType") end))
            if et ~= STATE.emtype then return nil end
            local key = safe(function() return tostring(enemy:get_address()) end)
            local inst = key and STATE.instances[key]
            if inst and inst.phase == "overcharge" then return inst end
            return nil
        end
        local shell = get_component(go, TYPE_ESB)
        local owner = shell and safe(function() return shell:call("get_ParentEnemy") end)
        if owner ~= nil then
            local et = to_num_enum(safe(function() return owner:call("get_EnemyType") end))
            if et == STATE.emtype then
                local key = safe(function() return tostring(owner:get_address()) end)
                local inst = key and STATE.instances[key]
                if inst and inst.phase == "overcharge" then return inst end
            end
            return nil
        end
    end
    if owner_type == 1 or owner_type == 2 then
        local go_name = go and safe(function() return go:call("get_Name") end) or ""
        local combined = (tostring(go_name) .. " " .. tostring(rs_name or "")):lower()
        local explicit = combined:find("em081_04", 1, true) ~= nil
        local species = combined:find("em081", 1, true) ~= nil or combined:find("emshell", 1, true) ~= nil
        if explicit or (not STATE.vanilla_species_present and (species or (owner_type == 2 and combined == " "))) then
            for _, inst in pairs(STATE.instances) do
                if inst.phase == "overcharge" then return inst end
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
                local inst = find_overcharged_instance(hit, owner_type, rs_name)
                if not inst then return end
                for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
                    local cur = to_num_enum(safe(function() return rs:get_field(fname) end))
                    if cur ~= nil and cur > 0 then
                        local scaled = math.min(99999, math.max(cur + 1, math.floor(cur * CFG.overcharge_dmg_scale + 0.5)))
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
            if not ok then record_error("combat_hook", err) end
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
        if imgui.tree_node("GU Boltreaver (em081_04) Overcharge") then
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
