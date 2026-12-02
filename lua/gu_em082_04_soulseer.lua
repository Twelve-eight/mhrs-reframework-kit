-- gu_em082_04_soulseer.lua
-- Soulseer Mizutsune (天眼泡狐龙, em082_04, EmType = 1106, index = 126) — Bubble-Sense Blue-Eye Foxfire Controller
-- Independent single-player custom content mod runtime script:
--   1. Bubble-Sense Awakening (GU 0x1039074 parity): detects Soulseer rage via verified Rise SDK
--      `isAngerLead()` (fallback `isAnger()`) OR bubble-afflicting hits (`BubbleS=11`, `BubbleRedS=12`,
--      `BubbleL=14`, Enums_Internal.hpp:185563-185566) via `snow.player.PlayerQuestBase:checkCalcDamage_DamageSide`
--      `AttackRSData` inspection to ignite Soulseer's glowing cyan-azure right eye & dorsal aura (65s cap).
--   2. Material Uniform Driver: updates `<RefMesh>k__BackingField` `eye_00` / `body_00`
--      shader uniforms ONLY on phase/pulse transitions, restoring cached baked MDF2 snapshots
--      cleanly on calm, death (`isDie()`), cleanup, and `re.on_script_reset`.
--   3. Awakened Combat Escalation: applies `1.08x` motion speed (`setEnemyMotSpeed(5, 1.08)` /
--      `resetEnemyMotSpeed(5)`) while awakened and `1.18x` damage multiplier in
--      `snow.player.PlayerQuestBase:checkCalcDamage_DamageSide` pre-hook with exact post-hook restoration
--      (`gu_deviant_gimmicks.lua:870-960` live-verified pattern).
--   4. Variant Shell Bridge: remaps `EmSpecies` `4 -> 0` via `sdk.to_ptr(0)` for `Em082_00ShellManager`
--      and `get_EnemySpecies()` strictly for `EmType == 1106` (zero impact on vanilla `82`/`594`/`1874`).
--   5. Zero hot base-class per-frame hooks: 4 Hz `EnemyManager` polling in `UpdateBehavior`,
--      `pcall`-wrapped with `MAX_CONSECUTIVE_ERRORS = 5` circuit breaker.

local CONFIG = {
    enabled = true,
    awaken_cap_sec = 65.0,
    awaken_mot_speed = 1.08,
    awaken_dmg_mult = 1.18,
    poll_interval_sec = 0.25,
    pulse_interval_sec = 0.25,
    eye_mat_name = "eye_00",
    body_mat_names = { body_00 = true },
    eye_awaken_color = { 0.12, 0.82, 1.00, 1.0 },
    eye_awaken_intensity = 11.5,
    body_awaken_rim = { 0.24, 0.72, 1.00, 1.0 },
    body_awaken_emi = { 0.92, 0.28, 0.56, 0.0 },
}

if not CONFIG.enabled then
    return {
        CONFIG = CONFIG,
        EMTYPE_SOULSEER = 1106,
    }
end

local MAX_CONSECUTIVE_ERRORS = 5
local consecutive_errors = 0
local circuit_tripped = false

-- Verified Rise enums (Enums_Internal.hpp:185563-185566, 45769)
local DEBUFF_BUBBLE_S     = 11
local DEBUFF_BUBBLE_RED_S = 12
local DEBUFF_BUBBLE_L     = 14
local UNIQUE_ENERGY_SPEED_TYPE = 5

local VANILLA_MIZU_EMTYPES = {
    [82]   = true, -- em082_00 Mizutsune
    [594]  = true, -- em082_02 Violet Mizutsune
    [1874] = true, -- em082_07 Apex Mizutsune
}

local function safe(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then return res end
    return nil
end

local function to_num(v)
    if type(v) == "number" then return v end
    if type(v) == "boolean" then return v and 1 or 0 end
    if type(v) == "userdata" and sdk and type(sdk.to_int64) == "function" then
        local iv = safe(function() return sdk.to_int64(v) end)
        if type(iv) == "number" then return iv end
    end
    if v ~= nil and type(v) ~= "string" then
        local mv = safe(function() return v:get_field("m_value") end)
        if type(mv) == "number" then return mv end
    end
    return tonumber(tostring(v))
end

local function clamp_int(v, lo, hi)
    local n = math.floor((tonumber(v) or 0) + 0.5)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function resolve_soulseer_emtype()
    local fallback = 1106
    local ok, raw = pcall(function()
        if json and json.load_file then
            return json.load_file("gu_newem/entities.json")
        end
        return nil
    end)
    if ok and type(raw) == "table" then
        local list = raw.entities or raw
        if type(list) == "table" then
            for _, ent in pairs(list) do
                if type(ent) == "table" and ent.dst == "em082_04" and type(ent.emtype) == "number" then
                    if not VANILLA_MIZU_EMTYPES[ent.emtype] then
                        return ent.emtype
                    end
                end
            end
        end
    end
    return fallback
end

local EMTYPE_SOULSEER = resolve_soulseer_emtype()

local TYPE_ECB = sdk and sdk.typeof and safe(sdk.typeof, "snow.enemy.EnemyCharacterBase") or nil
local TYPE_ESB = sdk and sdk.typeof and safe(sdk.typeof, "snow.shell.EnemyShellBase") or nil

local state_by_enemy = {}
local species_present = {}
local pending_rs_restore_stack = {}
local last_poll_t = -1.0
local now_sec_fn = os.clock

local function safe_guard(tag, fn)
    if circuit_tripped or not CONFIG.enabled then
        return nil
    end
    local ok, res = pcall(fn)
    if not ok then
        consecutive_errors = consecutive_errors + 1
        if log and log.warn then
            log.warn(string.format("[gu_em082_04_soulseer] %s error (%d/%d): %s",
                tostring(tag), consecutive_errors, MAX_CONSECUTIVE_ERRORS, tostring(res)))
        end
        if consecutive_errors >= MAX_CONSECUTIVE_ERRORS then
            circuit_tripped = true
            if log and log.error then
                log.error("[gu_em082_04_soulseer] circuit breaker tripped after 5 consecutive errors; disabling hooks.")
            end
        end
        return nil
    end
    consecutive_errors = 0
    return res
end

local function make_vec4(x, y, z, w)
    if ValueType and ValueType.new and sdk and sdk.find_type_definition then
        local td = sdk.find_type_definition("via.vec4")
        if td then
            local v = ValueType.new(td)
            if v then
                v.x = x
                v.y = y
                v.z = z
                v.w = w
                return v
            end
        end
    end
    return { x = x, y = y, z = z, w = w }
end

local function read_vec4_snapshot(v)
    if type(v) == "table" or type(v) == "userdata" then
        local ok, r = pcall(function()
            return { v.x or v[1] or 0.0, v.y or v[2] or 0.0, v.z or v[3] or 0.0, v.w or v[4] or 1.0 }
        end)
        if ok and r then return r end
    end
    return nil
end

local function get_enemy_emtype(em)
    if not em then return nil end
    local et = to_num(safe(function() return em:call("get_EnemyType") end))
    if et ~= nil then return et end
    et = to_num(safe(function() return em:get_field("<EnemyType>k__BackingField") end))
    if et ~= nil then return et end
    return to_num(safe(function() return em:get_field("_EnemyType") end))
end

local function is_soulseer(em)
    local et = get_enemy_emtype(em)
    if et == nil or VANILLA_MIZU_EMTYPES[et] then return false end
    return et == EMTYPE_SOULSEER
end

local function enemy_key(em)
    if not em then return nil end
    local addr = safe(function() return em:get_address() end)
    if addr ~= nil then return tostring(addr) end
    return tostring(em)
end

local function get_ref_mesh(em)
    if not em then return nil end
    local mesh = safe(function() return em:get_field("<RefMesh>k__BackingField") end)
    if mesh then return mesh end
    return safe(function() return em:call("get_RefMesh") end)
end

local function cache_and_apply_visuals(st, em, awakened, pulse_boost)
    local mesh = get_ref_mesh(em)
    if not mesh then return false end
    local mat_count = to_num(safe(function() return mesh:call("get_MaterialNum") end))
    if not mat_count or mat_count <= 0 then
        return false
    end

    st.mesh_ref = mesh
    st.snapshots = st.snapshots or {}

    for idx = 0, mat_count - 1 do
        local mat_name = safe(function() return mesh:call("getMaterialName", idx) end)
        if type(mat_name) == "string" then
            local var_cnt = to_num(safe(function() return mesh:call("getMaterialVariableNum", idx) end))
            if var_cnt and var_cnt > 0 then
                for v_idx = 0, var_cnt - 1 do
                    local var_name = safe(function() return mesh:call("getMaterialVariableName", idx, v_idx) end)
                    if type(var_name) == "string" then
                        local key = string.format("%d:%d:%s:%s", idx, v_idx, mat_name, var_name)
                        if mat_name == CONFIG.eye_mat_name then
                            if var_name == "Emissive_Color" then
                                if not st.snapshots[key] then
                                    local cur = safe(function() return mesh:call("getMaterialFloat4", idx, v_idx) end)
                                    st.snapshots[key] = { kind = "f4", idx = idx, v_idx = v_idx, val = read_vec4_snapshot(cur) or { 0.20, 0.68, 1.00, 1.0 } }
                                end
                                if awakened then
                                    local c = CONFIG.eye_awaken_color
                                    mesh:call("setMaterialFloat4", idx, v_idx, make_vec4(c[1], c[2], c[3], c[4]))
                                else
                                    local snap = st.snapshots[key].val
                                    mesh:call("setMaterialFloat4", idx, v_idx, make_vec4(snap[1], snap[2], snap[3], snap[4]))
                                end
                            elseif var_name == "Emissive_Intensity" then
                                if not st.snapshots[key] then
                                    local cur = safe(function() return mesh:call("getMaterialFloat", idx, v_idx) end)
                                    st.snapshots[key] = { kind = "f1", idx = idx, v_idx = v_idx, val = (type(cur) == "number" and cur) or 2.4 }
                                end
                                if awakened then
                                    mesh:call("setMaterialFloat", idx, v_idx, CONFIG.eye_awaken_intensity * (pulse_boost or 1.0))
                                else
                                    mesh:call("setMaterialFloat", idx, v_idx, st.snapshots[key].val)
                                end
                            end
                        elseif CONFIG.body_mat_names[mat_name] then
                            if var_name == "rimColor" then
                                if not st.snapshots[key] then
                                    local cur = safe(function() return mesh:call("getMaterialFloat4", idx, v_idx) end)
                                    st.snapshots[key] = { kind = "f4", idx = idx, v_idx = v_idx, val = read_vec4_snapshot(cur) or { 0.22, 0.58, 0.96, 1.0 } }
                                end
                                if awakened then
                                    local c = CONFIG.body_awaken_rim
                                    mesh:call("setMaterialFloat4", idx, v_idx, make_vec4(c[1], c[2], c[3], c[4]))
                                else
                                    local snap = st.snapshots[key].val
                                    mesh:call("setMaterialFloat4", idx, v_idx, make_vec4(snap[1], snap[2], snap[3], snap[4]))
                                end
                            elseif var_name == "control_Emissive_color" then
                                if not st.snapshots[key] then
                                    local cur = safe(function() return mesh:call("getMaterialFloat4", idx, v_idx) end)
                                    st.snapshots[key] = { kind = "f4", idx = idx, v_idx = v_idx, val = read_vec4_snapshot(cur) or { 0.16, 0.52, 0.95, 0.0 } }
                                end
                                if awakened then
                                    local c = CONFIG.body_awaken_emi
                                    mesh:call("setMaterialFloat4", idx, v_idx, make_vec4(c[1], c[2], c[3], c[4]))
                                else
                                    local snap = st.snapshots[key].val
                                    mesh:call("setMaterialFloat4", idx, v_idx, make_vec4(snap[1], snap[2], snap[3], snap[4]))
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return true
end

local function apply_mot_speed(em, st, awakened)
    if awakened then
        if not st.speed_applied then
            pcall(function() em:call("setEnemyMotSpeed", UNIQUE_ENERGY_SPEED_TYPE, CONFIG.awaken_mot_speed) end)
            st.speed_applied = true
        end
    else
        if st.speed_applied then
            pcall(function() em:call("resetEnemyMotSpeed", UNIQUE_ENERGY_SPEED_TYPE) end)
            st.speed_applied = false
        end
    end
end

local function restore_enemy_state(key, st)
    if not st then return end
    if st.mesh_ref and st.snapshots then
        pcall(function()
            for _, snap in pairs(st.snapshots) do
                if snap.kind == "f4" then
                    local v = snap.val
                    st.mesh_ref:call("setMaterialFloat4", snap.idx, snap.v_idx, make_vec4(v[1], v[2], v[3], v[4]))
                elseif snap.kind == "f1" then
                    st.mesh_ref:call("setMaterialFloat", snap.idx, snap.v_idx, snap.val)
                end
            end
        end)
    end
    if st.em_ref and st.speed_applied then
        pcall(function() st.em_ref:call("resetEnemyMotSpeed", UNIQUE_ENERGY_SPEED_TYPE) end)
    end
    st.awakened = false
    st.speed_applied = false
    if key ~= nil then
        state_by_enemy[key] = nil
    end
end

local function set_awakened(em, st, target_awakened, reason)
    local now = now_sec_fn()
    if target_awakened then
        st.awaken_until = now + CONFIG.awaken_cap_sec
        st.last_reason = reason or st.last_reason or "rage_or_bubble"
    end
    if st.awakened == target_awakened then
        return
    end
    st.awakened = target_awakened
    st.last_pulse_bucket = -1
    if em then
        cache_and_apply_visuals(st, em, target_awakened, 1.0)
        apply_mot_speed(em, st, target_awakened)
    end
end

local function get_or_create_state(em)
    local key = enemy_key(em)
    if not key then return nil, nil end
    local st = state_by_enemy[key]
    if not st then
        st = {
            em_ref = em,
            awakened = false,
            awaken_until = 0.0,
            last_poll = -1.0,
            last_pulse_bucket = -1,
            speed_applied = false,
            snapshots = {},
            last_reason = nil,
            enraged = false,
        }
        state_by_enemy[key] = st
    else
        st.em_ref = em
    end
    return key, st
end

local function is_enemy_enraged(em)
    local r = safe(function() return em:call("isAngerLead") end)
    if type(r) == "boolean" then return r end
    local r2 = safe(function() return em:call("isAnger") end)
    if type(r2) == "boolean" then return r2 end
    return false
end

local function is_enemy_dead(em)
    if safe(function() return em:call("isDie") end) == true then return true end
    if safe(function() return em:call("isCapture") end) == true then return true end
    return false
end

local function on_enemy_update(em)
    if not em or not is_soulseer(em) then return end
    local key, st = get_or_create_state(em)
    if not key or not st then return end
    local now = now_sec_fn()

    if is_enemy_dead(em) then
        restore_enemy_state(key, st)
        return
    end

    if st.last_poll < 0 or (now - st.last_poll) >= CONFIG.pulse_interval_sec then
        st.last_poll = now
        local angry = is_enemy_enraged(em)
        st.enraged = angry

        if angry then
            set_awakened(em, st, true, "angry")
        elseif st.awakened and now >= st.awaken_until then
            set_awakened(em, st, false, "expired")
        elseif st.awakened and not angry and st.last_reason == "angry" then
            set_awakened(em, st, false, "calm")
        end

        if st.awakened then
            local bucket = math.floor(now * 2.0) % 2
            if bucket ~= st.last_pulse_bucket then
                st.last_pulse_bucket = bucket
                local boost = (bucket == 0) and 1.00 or 1.12
                cache_and_apply_visuals(st, em, true, boost)
            end
        end
    end
end

local function poll_soulseer_bosses()
    local now = now_sec_fn()
    if last_poll_t >= 0 and (now - last_poll_t) < CONFIG.poll_interval_sec then
        return
    end
    last_poll_t = now

    if not sdk or type(sdk.get_managed_singleton) ~= "function" then return end
    local mgr = safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if not mgr then return end
    local cnt = to_num(safe(function() return mgr:call("getBossEnemyCount") end)) or 0

    local seen = {}
    local sp_seen = {}
    for i = 0, cnt - 1 do
        local em = safe(function() return mgr:call("getBossEnemy", i) end)
        if em then
            local et = get_enemy_emtype(em)
            if et ~= nil then sp_seen[et] = true end
            if is_soulseer(em) then
                local k = enemy_key(em)
                if k then seen[k] = true end
                on_enemy_update(em)
            end
        end
    end
    species_present = sp_seen

    local stale = {}
    for k in pairs(state_by_enemy) do
        if not seen[k] then stale[#stale + 1] = k end
    end
    for _, k in ipairs(stale) do
        restore_enemy_state(k, state_by_enemy[k])
    end
end

-- ---------------------------------------------------------------------------
-- PlayerQuestBase:checkCalcDamage_DamageSide (live-verified AttackRSData path)
-- ---------------------------------------------------------------------------
local function get_component(go, type_obj)
    if not go or not type_obj then return nil end
    local comp = safe(function() return go:call("getComponent(System.Type)", type_obj) end)
    if comp then return comp end
    return safe(function() return go:call("getComponent", type_obj) end)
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

local function scale_rs_damage(rs, restores, mult)
    if not mult or mult <= 1.0 then return false end
    local scaled_any = false
    for _, fname in ipairs({ "<Damage>k__BackingField", "_BaseDamage" }) do
        local cur = to_num(safe(function() return rs:get_field(fname) end))
        if cur ~= nil and cur > 0 then
            local scaled = clamp_int(cur * mult, cur + 1, 99999)
            local ok = pcall(function() rs:set_field(fname, scaled) end)
            if ok then
                restores[#restores + 1] = { rs = rs, field = fname, prev = cur }
                scaled_any = true
            end
        end
    end
    return scaled_any
end

local function is_bubble_debuff(d)
    return d == DEBUFF_BUBBLE_S or d == DEBUFF_BUBBLE_RED_S or d == DEBUFF_BUBBLE_L
end

local function vanilla_mizu_absent()
    return not species_present[82] and not species_present[594] and not species_present[1874]
end

local function resolve_soulseer_attacker(hit, rs_name)
    local go = safe(function() return hit:call("get_AttackObject") end)
    if go ~= nil then
        local enemy = get_component(go, TYPE_ECB)
        if enemy ~= nil then
            if is_soulseer(enemy) then
                local _, st = get_or_create_state(enemy)
                return enemy, st
            end
            return nil, nil
        end
        local shell = get_component(go, TYPE_ESB)
        local owner = shell and safe(function() return shell:call("get_ParentEnemy") end) or nil
        if owner ~= nil then
            if is_soulseer(owner) then
                local _, st = get_or_create_state(owner)
                return owner, st
            end
            return nil, nil
        end
    end
    if not vanilla_mizu_absent() then
        return nil, nil
    end
    local go_name = go and safe(function() return go:call("get_Name") end) or ""
    local combined = (tostring(go_name) .. " " .. tostring(rs_name or "")):lower()
    local single_st, count = nil, 0
    for _, st in pairs(state_by_enemy) do
        single_st = st
        count = count + 1
    end
    if count == 1 and single_st ~= nil then
        if combined:find("em082", 1, true) or combined:find("bubble", 1, true)
            or combined:find("foxfire", 1, true) or combined:find("泡", 1, true)
            or combined:find("emshell", 1, true) then
            return single_st.em_ref, single_st
        end
    end
    return nil, nil
end

local function on_player_damage_pre(hit, restores)
    if not hit then return false end
    local rs, owner_type, rs_name = find_attack_rsdata(hit)
    if not rs or (owner_type ~= nil and owner_type ~= 1 and owner_type ~= 2) then
        return false
    end

    local em, st = resolve_soulseer_attacker(hit, rs_name)
    if not st then return false end

    -- 1. Bubble-Sense Awakening trigger from real AttackRSData DebuffType (BubbleS=11 / BubbleRedS=12 / BubbleL=14)
    local d1 = read_rs_num(rs, { "<DebuffType>k__BackingField", "_BaseDebuffType" })
    local d2 = read_rs_num(rs, { "<DebuffType2>k__BackingField", "_BaseDebuffType2" })
    local d3 = read_rs_num(rs, { "<DebuffType3>k__BackingField", "_BaseDebuffType3" })
    if is_bubble_debuff(d1) or is_bubble_debuff(d2) or is_bubble_debuff(d3) then
        set_awakened(em or st.em_ref, st, true, "bubble_hit")
    end

    -- 2. Awakened 1.18x attack damage scaling on hunter-receiving side (restored in post-hook!)
    if st.awakened then
        return scale_rs_damage(rs, restores, CONFIG.awaken_dmg_mult)
    end
    return false
end

local function restore_rs_fields(list)
    if not list then return end
    for i = #list, 1, -1 do
        local r = list[i]
        pcall(function() r.rs:set_field(r.field, r.prev) end)
    end
end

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

local function reset_all_states()
    local keys = {}
    for k in pairs(state_by_enemy) do
        keys[#keys + 1] = k
    end
    for _, k in ipairs(keys) do
        restore_enemy_state(k, state_by_enemy[k])
    end
    species_present = {}
    last_poll_t = -1.0
end

local function install_hooks()
    if not sdk or not sdk.find_type_definition or not sdk.hook then
        return
    end

    -- 1. Live-verified hunter-receiving damage hook: PlayerQuestBase:checkCalcDamage_DamageSide(HitInfo)
    local td_pqb = safe(function() return sdk.find_type_definition("snow.player.PlayerQuestBase") end)
    if td_pqb then
        local m_calc = safe(function() return td_pqb:get_method("checkCalcDamage_DamageSide") end)
        if m_calc then
            pcall(function()
                sdk.hook(m_calc,
                    function(args)
                        local restores = {}
                        pending_rs_restore_stack[#pending_rs_restore_stack + 1] = restores
                        safe_guard("player_calc_dmg_pre", function()
                            local hit = args[3] and sdk.to_managed_object(args[3]) or nil
                            if hit then
                                on_player_damage_pre(hit, restores)
                            end
                        end)
                    end,
                    function(retval)
                        local depth = #pending_rs_restore_stack
                        if depth > 0 then
                            local list = pending_rs_restore_stack[depth]
                            pending_rs_restore_stack[depth] = nil
                            restore_rs_fields(list)
                        end
                        return retval
                    end
                )
            end)
        end
    end

    -- 2. Scoped EmSpecies (4 -> 0) bridge for Soulseer get_EnemySpecies() (strictly EmType == 1106)
    local td_base = safe(function() return sdk.find_type_definition("snow.enemy.EnemyCharacterBase") end)
    if td_base then
        local m_sp = safe(function() return td_base:get_method("get_EnemySpecies") end)
        if m_sp then
            pcall(function()
                sdk.hook(m_sp,
                    function(args)
                        local hs = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                        if hs then hs.ss_remap_species = false end
                        safe_guard("species_pre", function()
                            local em = sdk.to_managed_object(args[2])
                            if em and is_soulseer(em) and hs then
                                hs.ss_remap_species = true
                            end
                        end)
                    end,
                    function(retval)
                        local out = retval
                        safe_guard("species_post", function()
                            local hs = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                            if hs and hs.ss_remap_species then
                                hs.ss_remap_species = false
                                local raw = sdk.to_int64(retval)
                                if raw == nil or (raw & 0xFF) ~= 0 then
                                    out = sdk.to_ptr(0)
                                end
                            end
                        end)
                        return out
                    end
                )
            end)
        end
    end

    -- 3. Idempotent EmSpecies (4 -> 0) bridge on Em082_00ShellManager methods taking EmSpecies
    local hooked_keys = {}
    for _, x in ipairs(collect_methods_chain("snow.shell.Em082_00ShellManager", 4)) do
        if x.name ~= ".ctor" and x.name ~= ".cctor" and x.name ~= "Finalize" then
            local sp_indices = {}
            for p_i, pt_name in ipairs(x.params) do
                if pt_name == "snow.enemy.EnemyDef.EmSpecies" then
                    sp_indices[#sp_indices + 1] = p_i
                end
            end
            if #sp_indices > 0 then
                local dedup = x.owner .. "::" .. x.name .. "(" .. table.concat(x.params, ",") .. ")"
                if not hooked_keys[dedup] then
                    hooked_keys[dedup] = true
                    local base = x.static and 1 or 2
                    pcall(function()
                        sdk.hook(x.m,
                            function(args)
                                safe_guard("shell_species", function()
                                    if not x.owner:find("Em082_00ShellManager", 1, true) then
                                        local obj = not x.static and args[2] and safe(sdk.to_managed_object, args[2]) or nil
                                        local fn = obj and safe(function() return obj:get_type_definition():get_full_name() end) or ""
                                        if not fn:find("Em082_00ShellManager", 1, true) then return end
                                    end
                                    for _, sp_i in ipairs(sp_indices) do
                                        local raw = args[base + sp_i]
                                        if raw ~= nil then
                                            local v = sdk.to_int64(raw)
                                            if type(v) == "number" and v == 4 then
                                                args[base + sp_i] = sdk.to_ptr(0)
                                            end
                                        end
                                    end
                                end)
                            end,
                            function(retval) return retval end
                        )
                    end)
                end
            end
        end
    end
end

install_hooks()

if re and type(re.on_application_entry) == "function" then
    re.on_application_entry("UpdateBehavior", function()
        safe_guard("poll_bosses", poll_soulseer_bosses)
    end)
end

if re and re.on_script_reset then
    re.on_script_reset(function()
        pcall(reset_all_states)
    end)
end

return {
    CONFIG = CONFIG,
    EMTYPE_SOULSEER = EMTYPE_SOULSEER,
    state_by_enemy = state_by_enemy,
    set_clock = function(fn) now_sec_fn = fn end,
    get_circuit_tripped = function() return circuit_tripped end,
    reset_circuit = function() consecutive_errors = 0; circuit_tripped = false end,
    on_enemy_update = on_enemy_update,
    poll_soulseer_bosses = poll_soulseer_bosses,
    on_player_damage_pre = on_player_damage_pre,
    restore_rs_fields = restore_rs_fields,
    reset_all_states = reset_all_states,
    safe_guard = safe_guard,
}
