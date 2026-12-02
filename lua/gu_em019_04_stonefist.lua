-- gu_em019_04_stonefist.lua
-- Runtime Shield-Wall & Sonic/Leg-Topple Gimmick Controller for Stonefist Hermitaur
-- (`em019_04`, 矛碎大名盾蟹, EmType == 1043, entities.json index 125).
-- Strictly scoped to EmType == 1043 (zero impact on vanilla Daimyo Hermitaur em019_00 / EmType == 19).
--
-- Implements authentic MHGU Stonefist Hermitaur Hints #9 & #10 using live-verified Rise SDK signatures:
--   1. Hint #9 (Ironclad Shield-Wall): While Stonefist guards with its unbroken Giant Left Claw
--      (Bank 03: 15..17, 19..21, 106..108, 135, 137 or Bank 05: 30002, 30003, 30006, 30014),
--      incoming ranged/shot hits (`EnemyDamageCalcParam.<PhysicalMeatAttr>k__BackingField == 2`
--      = `snow.enemy.EnemyDef.MeatAttr.Shell`, Enums_Internal.hpp) are deflected (`0.15x` physical
--      multiplier) via live-verified `snow.enemy.EnemyCharacterBase:afterCalcDamage_DamageSide`
--      (`gu_dmg_probe.lua:18-51`, `gu_hit_rig.lua:222-265`).
--   2. Hint #10 (Sonic Guard-Shatter & Leg-Trip Topple): Entering Sonic guard-shatter down
--      (Bank 03: 18, 22) or leg-flinch topple (Bank 03: 23) slows recovery playback (`0.78x` via
--      `setEnemyMotSpeed(5, 0.78)`) up to `4.5s`, calling `resetEnemyMotSpeed(5)` immediately when
--      leaving `TOPPLE_B03`, expiring, dying, or resetting script.
--   3. Safety discipline: `CONFIG.enabled` early return, `pcall`-wrapped callbacks,
--      `MAX_ERRORS = 5` circuit breaker, 5 Hz `EnemyManager` polling in `UpdateBehavior`,
--      `audit-lua-hooks.mjs` clean.

local CONFIG = {
    enabled = true,
    poll_interval_sec = 0.20,
    guard_shot_mult = 0.15,
    topple_slow_rate = 0.78,
    topple_window_sec = 4.5,
}

if not CONFIG.enabled then
    return
end

local EMTYPE_STONEFIST = 1043
local EMTYPE_DAIMYO    = 19
local MOT_SPEED_UNIQUE_ENERGY = 5 -- snow.enemy.EnemyDef.EnemyMotSpeedType.UniqueEnergy (Enums_Internal.hpp:45769)
local MEAT_ATTR_SHELL         = 2 -- snow.enemy.EnemyDef.MeatAttr.Shell (Enums_Internal.hpp: Slash=0, Strike=1, Shell=2)
local MAX_ERRORS = 5

local STATE = {
    errors = 0,
    tripped = false,
    hooked = false,
    next_poll_t = 0.0,
    active_count = 0,
    deflected_hits = 0,
    sonic_shatters = 0,
    leg_topples = 0,
    last_bank = -1,
    last_mot = -1,
    left_claw_broken = false,
    guard_until = {},
    topple_until = {},
    speed_applied = {},
    tracked_em = {},
    last_mot_seen = {},
}

_G.GU_EM019_04_STONEFIST = STATE

local GUARD_B03 = {
    [15] = true, [16] = true, [17] = true,
    [19] = true, [20] = true, [21] = true,
    [106] = true, [107] = true, [108] = true,
    [135] = true, [137] = true,
}

local GUARD_B05 = {
    [30002] = true, [30003] = true, [30006] = true, [30014] = true,
}

local SONIC_DOWN_B03 = {
    [18] = true, [22] = true,
}

local TOPPLE_B03 = {
    [18] = true, [22] = true, [23] = true,
}

local clock_fn = os.clock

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

local function note_error(tag, err)
    STATE.errors = STATE.errors + 1
    if log and log.warn then
        log.warn(string.format("[gu_em019_04_stonefist] %s error (%d/%d): %s", tostring(tag), STATE.errors, MAX_ERRORS, tostring(err)))
    end
    if STATE.errors >= MAX_ERRORS then
        STATE.tripped = true
        if log and log.error then
            log.error("[gu_em019_04_stonefist] circuit breaker tripped; disabling runtime callbacks.")
        end
    end
end

local function now_sec()
    local ok, t = pcall(clock_fn)
    return ok and type(t) == "number" and t or 0.0
end

local function get_enemy_type(em)
    if not em then return nil end
    local v = to_num(safe(function() return em:call("get_EnemyType") end))
    if v ~= nil then return v end
    return to_num(safe(function() return em:get_field("<EnemyType>k__BackingField") end))
end

local function is_stonefist(em)
    local et = get_enemy_type(em)
    if et == nil or et == EMTYPE_DAIMYO then return false end
    return et == EMTYPE_STONEFIST
end

local function enemy_key(em)
    if not em then return nil end
    local addr = safe(function() return em:get_address() end)
    if addr ~= nil then return tostring(addr) end
    return tostring(em)
end

local function read_motion_pair(em)
    -- Live-verified SDK signatures (types_20261124_222140.json): EnemyCharacterBase:getMotionBankID_Layer(Int32) / getMotionID_Layer(Int32)
    local bank = to_num(safe(function() return em:call("getMotionBankID_Layer", 0) end))
    local mid  = to_num(safe(function() return em:call("getMotionID_Layer", 0) end))
    if bank ~= nil and mid ~= nil then
        return bank, mid
    end
    return nil, nil
end

local function is_left_claw_broken(em)
    -- Live-verified SDK signature: EnemyCharacterBase:getPartsBreakLevels()
    -- In em019_04_datatune.user.2 EnemyPartsBreakDataList: dense [0]=Shell(g2), [1]=LeftClaw(g5), [2]=RightClaw(g6); sparse fallback [5]=LeftClaw(g5).
    local list = safe(function() return em:call("getPartsBreakLevels") end)
    if not list then return false end
    local sz = to_num(safe(function() return list:get_size() end))
        or to_num(safe(function() return list:call("get_Count") end))
        or to_num(safe(function() return list:call("get_Length") end))
    if sz == nil and type(list) == "table" then
        sz = (list[0] ~= nil) and (#list + 1) or #list
    end
    if not sz or sz <= 0 then return false end
    local checkIdx = (sz > 5) and 5 or (sz >= 2 and 1 or -1)
    if checkIdx < 0 or checkIdx >= sz then return false end
    local lv = to_num(safe(function() return list:get_element(checkIdx) end))
        or to_num(safe(function() return list:call("get_Item", checkIdx) end))
        or to_num(safe(function() return list[checkIdx] end))
    return lv ~= nil and lv >= 1
end

local function set_topple_speed(em, key, active)
    if active then
        if not STATE.speed_applied[key] then
            pcall(function() em:call("setEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY, CONFIG.topple_slow_rate) end)
            STATE.speed_applied[key] = true
        end
    else
        if STATE.speed_applied[key] then
            pcall(function() em:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
            STATE.speed_applied[key] = false
        end
    end
end

local function read_field_any(obj, f1, f2, getter)
    if not obj then return nil end
    local v = to_num(safe(function() return obj:get_field(f1) end))
    if v ~= nil then return v end
    if f2 then
        v = to_num(safe(function() return obj:get_field(f2) end))
        if v ~= nil then return v end
    end
    if getter then
        v = to_num(safe(function() return obj:call(getter) end))
        if v ~= nil then return v end
    end
    return nil
end

local function on_after_calc_damage(em, after_info)
    if not em or not after_info or not is_stonefist(em) then return false end
    local key = enemy_key(em)
    if not key then return false end
    local t = now_sec()
    if (STATE.guard_until[key] or 0) <= t then return false end
    if is_left_claw_broken(em) then return false end

    -- Verified `AfterCalcInfo_DamageSide._CalcParam` = `snow.enemy.EnemyDamageCalcParam` (`gu_dmg_probe.lua:45`, `gu_hit_rig.lua:224-227`)
    local cp = safe(function() return after_info:get_field("_CalcParam") end)
    local meat_attr = cp and read_field_any(cp, "<PhysicalMeatAttr>k__BackingField", "_PhysicalMeatAttr", "get_PhysicalMeatAttr") or nil
    if meat_attr ~= MEAT_ATTR_SHELL then
        return false
    end

    local phys = read_field_any(after_info, "<PhysicalDamage>k__BackingField", "_PhysicalDamage", "get_PhysicalDamage")
    if phys == nil or phys <= 1.0 then
        return false
    end

    local new_phys = math.max(1.0, phys * CONFIG.guard_shot_mult)
    local wrote = pcall(function() after_info:set_field("<PhysicalDamage>k__BackingField", new_phys) end)
    if not wrote then
        wrote = pcall(function() after_info:call("set_PhysicalDamage", new_phys) end)
    end
    if wrote then
        for _, pf in ipairs({ "<PhysicalPartsVitalDamage>k__BackingField", "<PhysicalPartsBreakVitalDamage>k__BackingField" }) do
            local pv = to_num(safe(function() return after_info:get_field(pf) end))
            if pv ~= nil and pv > 0.0 then
                pcall(function() after_info:set_field(pf, math.max(0.0, pv * CONFIG.guard_shot_mult)) end)
            end
        end
        STATE.deflected_hits = STATE.deflected_hits + 1
        return true
    end
    return false
end

local function install_damage_hook_once()
    if STATE.hooked or STATE.tripped then return end
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then return end
    local td = safe(function() return sdk.find_type_definition("snow.enemy.EnemyCharacterBase") end)
    local m = td and safe(function() return td:get_method("afterCalcDamage_DamageSide") end) or nil
    if not m then return end
    STATE.hooked = true
    pcall(function()
        sdk.hook(
            m,
            function(args)
                if not CONFIG.enabled or STATE.tripped then return end
                local ok, err = pcall(function()
                    local em = sdk.to_managed_object(args[2])
                    if not em or not is_stonefist(em) then return end
                    local after_info = args[3] and sdk.to_managed_object(args[3]) or nil
                    if after_info then
                        on_after_calc_damage(em, after_info)
                    end
                end)
                if not ok then
                    note_error("afterCalcDamage_DamageSide", err)
                else
                    STATE.errors = 0
                end
            end,
            function(retval)
                return retval
            end
        )
    end)
end

local function reset_all_states()
    for key, em in pairs(STATE.tracked_em) do
        if em and STATE.speed_applied[key] then
            pcall(function() em:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
        end
    end
    STATE.guard_until = {}
    STATE.topple_until = {}
    STATE.speed_applied = {}
    STATE.tracked_em = {}
    STATE.last_mot_seen = {}
    STATE.active_count = 0
    STATE.next_poll_t = 0.0
end

local function tick_stonefist()
    if not CONFIG.enabled or STATE.tripped then return end
    local t = now_sec()
    if t < STATE.next_poll_t then return end
    STATE.next_poll_t = t + CONFIG.poll_interval_sec

    install_damage_hook_once()

    if not sdk or type(sdk.get_managed_singleton) ~= "function" then return end
    local emMgr = safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if not emMgr then return end
    local count = to_num(safe(function() return emMgr:call("getBossEnemyCount") end)) or 0
    if count <= 0 then
        if STATE.active_count > 0 then reset_all_states() end
        return
    end

    local seen = {}
    local active = 0
    for i = 0, count - 1 do
        local em = safe(function() return emMgr:call("getBossEnemy", i) end)
        if em and is_stonefist(em) then
            active = active + 1
            local key = enemy_key(em)
            seen[key] = true
            STATE.tracked_em[key] = em

            if safe(function() return em:call("isDie") end) == true
                or safe(function() return em:call("isCapture") end) == true then
                STATE.guard_until[key] = 0
                STATE.topple_until[key] = 0
                set_topple_speed(em, key, false)
            else
                local bank, mid = read_motion_pair(em)
                local broken = is_left_claw_broken(em)
                STATE.last_bank = bank or -1
                STATE.last_mot = mid or -1
                STATE.left_claw_broken = broken

                local isGuard = (bank == 3 and GUARD_B03[mid]) or (bank == 5 and GUARD_B05[mid])
                if isGuard and not broken then
                    STATE.guard_until[key] = t + 0.35
                elseif broken then
                    STATE.guard_until[key] = 0
                end

                local prevKey = STATE.last_mot_seen[key]
                local curKey = tostring(bank) .. ":" .. tostring(mid)
                if curKey ~= prevKey then
                    STATE.last_mot_seen[key] = curKey
                    if bank == 3 and SONIC_DOWN_B03[mid] then
                        STATE.sonic_shatters = STATE.sonic_shatters + 1
                        STATE.topple_until[key] = t + CONFIG.topple_window_sec
                    elseif bank == 3 and mid == 23 then
                        STATE.leg_topples = STATE.leg_topples + 1
                        STATE.topple_until[key] = t + CONFIG.topple_window_sec
                    end
                end

                local in_topple = (bank == 3 and TOPPLE_B03[mid]) == true
                local topple_active = in_topple and (STATE.topple_until[key] or 0) > t
                if topple_active then
                    set_topple_speed(em, key, true)
                else
                    -- Reset immediately upon leaving TOPPLE_B03 OR window expiry (no lingering 0.78x slow!)
                    if (STATE.topple_until[key] or 0) > 0 then
                        STATE.topple_until[key] = 0
                    end
                    set_topple_speed(em, key, false)
                end
            end
        end
    end

    for key, em in pairs(STATE.tracked_em) do
        if not seen[key] then
            if em and STATE.speed_applied[key] then
                pcall(function() em:call("resetEnemyMotSpeed", MOT_SPEED_UNIQUE_ENERGY) end)
            end
            STATE.tracked_em[key] = nil
            STATE.speed_applied[key] = nil
            STATE.guard_until[key] = nil
            STATE.topple_until[key] = nil
            STATE.last_mot_seen[key] = nil
        end
    end
    STATE.active_count = active
end

install_damage_hook_once()

if re and type(re.on_application_entry) == "function" then
    re.on_application_entry("UpdateBehavior", function()
        if not CONFIG.enabled or STATE.tripped then return end
        local ok, err = pcall(tick_stonefist)
        if not ok then
            note_error("UpdateBehavior", err)
        else
            STATE.errors = 0
        end
    end)
end

if re and type(re.on_script_reset) == "function" then
    re.on_script_reset(function()
        pcall(reset_all_states)
    end)
end

if re and type(re.on_draw_ui) == "function" then
    re.on_draw_ui(function()
        if not imgui or not imgui.tree_node then return end
        if imgui.tree_node("GU Stonefist Hermitaur (em019_04 / 1043)") then
            local changed, val = imgui.checkbox("Enabled", CONFIG.enabled)
            if changed then
                CONFIG.enabled = val
                if not val then pcall(reset_all_states) end
            end
            imgui.text(string.format(
                "Active=%d | LastMot=%d:%d | LeftClawBroken=%s | Deflected=%d | SonicShatters=%d | LegTopples=%d | Errors=%d%s",
                STATE.active_count,
                STATE.last_bank,
                STATE.last_mot,
                tostring(STATE.left_claw_broken),
                STATE.deflected_hits,
                STATE.sonic_shatters,
                STATE.leg_topples,
                STATE.errors,
                STATE.tripped and " [TRIPPED]" or ""
            ))
            imgui.tree_pop()
        end
    end)
end

-- Offline deterministic test hooks (used by Fengari Lua 5.3 VM selftest in em019-reach-gate.mjs)
_G.GU_EM019_04_STONEFIST_TEST = {
    tick_stonefist = tick_stonefist,
    on_after_calc_damage = on_after_calc_damage,
    reset_all_states = reset_all_states,
    note_error = note_error,
    set_clock = function(fn) clock_fn = fn end,
}
