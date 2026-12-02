--[[
gu_em061_04_snowbaron.lua -- Independent Custom Entity Runtime Mechanics for Snowbaron Lagombi
(`em061_04`, 大雪主白兔兽, EmType 1085, entities.json index 124, host em061_00).

Implements Snowbaron's signature Hunter's Notes mechanic:
  - Sonic Bomb / High-Frequency Sound Interruption during Giant Snowball Lift & Hold:
    When Snowbaron (`EmType == 1085` strictly; base `em061_00` `EmType == 61` is NEVER affected)
    is lifting or holding a giant snowball overhead in Bank 05 custom motions:
      * `5:30005` (Giant Snowball Scoop, frames 55..138)
      * `5:30006` (Giant Snowball Hold, frames 0..56)
      * `5:30008` (Mega Overhead Snowball Lift & Carry, frames 70..430)
      * `5:30009` (Mega Overhead Snowball Aim, frames 0..52)
    1) `EnemyCharacterBase:isEnableSoundDamageBase` returns `true` (`sdk.to_ptr(1)`) even while
       enraged, overriding normal rage sonic immunity during the snowball-hold window.
    2) Detonating a Sonic Bomb (`ItemId 68157607` / EZ Sonic Bomb `68157956`) within
       `CONFIG.sonic_range_m` (`28.0m`) or triggering native sound damage queues a knockdown
       (`SetupActionBaseData`: `_Category = 9` Damage, `_ActionNo = 5` `Damage/DownL`) executed
       safely on the main thread in `re.on_application_entry("UpdateBehavior")`.

Safety & Hygiene:
  - Top-level `CONFIG.enabled` early return.
  - Every hook and callback is `pcall`-wrapped with an automatic circuit breaker (`MAX_ERRORS = 5`).
  - Zero `sdk.hook` return-value checks, zero raw `retval` method calls (`audit-lua-hooks.mjs` clean).
]]

local CONFIG = {
    enabled = true,
    sonic_range_m = 28.0,
    cooldown_sec = 8.0,
    poll_sec = 0.25,
    quest_poll_sec = 0.5,
}

if not CONFIG.enabled then
    return
end

local TAG = "[gu_em061_04_snowbaron]"
local MAX_ERRORS = 5
local EMTYPE_SNOWBARON_DEFAULT = 1085 -- (4 << 8) | 61, Enums_Internal.hpp:112276

-- Verified Rise ItemIds (Enums_Internal.hpp:166523: I_Normal_0000 = 68157440; +167 = Sonic Bomb, +516 = EZ Sonic Bomb)
local SONIC_BOMB_ITEM_IDS = {
    [68157607] = "Sonic Bomb",
    [68157956] = "EZ Sonic Bomb",
}

-- Bank 05 custom snowball lift/hold motion windows where Snowbaron is vulnerable to Sonic Bombs
local SNOWBALL_HOLD_WINDOWS = {
    [30005] = { min_f = 55.0, max_f = 138.5, label = "GiantSnowballScoop" },
    [30006] = { min_f = 0.0,  max_f = 56.5,  label = "GiantSnowballHold" },
    [30008] = { min_f = 70.0, max_f = 430.5, label = "MegaSnowballLiftCarry" },
    [30009] = { min_f = 0.0,  max_f = 52.5,  label = "MegaSnowballAim" },
}

local DAMAGE_CATEGORY = 9 -- ActCategorySwitchState: Damage = 9
local DOWN_ACTION_NO  = 5 -- Damage/ActNoSwitchState: Damage/DownL = 5

local STATE = {
    enabled = CONFIG.enabled,
    disabled = false,
    disabled_reason = nil,
    errors = 0,
    frame = 0,
    emtype = EMTYPE_SNOWBARON_DEFAULT,
    emtype_source = "default-1085",
    sound_overrides = 0,
    sonic_triggers = 0,
    knockdowns = 0,
    skipped_non_target = 0,
    skipped_outside_window = 0,
    skipped_cooldown = 0,
    active_Snowbaron_count = 0,
    last_quest_poll_t = -100,
    last_quest_active = nil,
    last_quest_no = nil,
    cooldown_by_addr = {},
    pending_by_addr = {},
    tracked_by_addr = {},
    log = {},
}

_G.GU_EM061_04_SNOWBARON = STATE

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

local function safe(fn, ...)
    local ok, res = pcall(fn, ...)
    if ok then
        return res
    end
    return nil
end

local function push_log(msg)
    STATE.log[#STATE.log + 1] = { frame = STATE.frame, msg = tostring(msg) }
    while #STATE.log > 120 do
        table.remove(STATE.log, 1)
    end
    safe(function()
        if log and log.info then
            log.info(TAG .. " " .. tostring(msg))
        end
    end)
end

local function guarded(where, fn)
    if STATE.disabled then
        return nil
    end
    local ok, res = pcall(fn)
    if ok then
        STATE.errors = 0
        return res
    end
    STATE.errors = STATE.errors + 1
    push_log("ERR(" .. tostring(STATE.errors) .. "/" .. tostring(MAX_ERRORS) .. ") in " .. tostring(where) .. ": " .. tostring(res))
    if STATE.errors >= MAX_ERRORS then
        STATE.disabled = true
        STATE.disabled_reason = tostring(where) .. ": " .. tostring(res)
        STATE.pending_by_addr = {}
        push_log("CIRCUIT BREAKER TRIPPED -- disabling gu_em061_04_snowbaron.lua")
    end
    return nil
end

local function to_num(v)
    if type(v) == "number" then
        return v
    end
    if type(v) == "boolean" then
        return v and 1 or 0
    end
    if type(v) == "userdata" then
        if sdk and type(sdk.to_int64) == "function" then
            local iv = safe(function() return sdk.to_int64(v) end)
            if type(iv) == "number" then
                return iv
            end
        end
    end
    if v ~= nil and type(v) ~= "string" then
        local mv = safe(function() return v:get_field("m_value") end)
        if type(mv) == "number" then
            return mv
        end
        if sdk and type(sdk.to_int64) == "function" then
            local iv = safe(function() return sdk.to_int64(v) end)
            if type(iv) == "number" then
                return iv
            end
        end
    end
    return tonumber(tostring(v))
end

local function to_item_id(v)
    local n = to_num(v)
    if type(n) == "number" then
        return n & 0xFFFFFFFF
    end
    return nil
end

local function resolve_emtype_from_entities()
    if not json or type(json.load_file) ~= "function" then
        return
    end
    local doc = safe(function() return json.load_file("gu_newem/entities.json") end)
    local list = type(doc) == "table" and (doc.entities or doc) or nil
    if type(list) ~= "table" then
        return
    end
    for _, ent in ipairs(list) do
        if type(ent) == "table" and ent.dst == "em061_04" and type(ent.emtype) == "number" then
            STATE.emtype = ent.emtype
            STATE.emtype_source = "entities.json"
            return
        end
    end
end

local function get_enemy_addr(ecb)
    if not ecb then
        return nil
    end
    local addr = safe(function() return ecb:get_address() end)
    if addr ~= nil then
        return tostring(addr)
    end
    return tostring(ecb)
end

local function get_enemy_emtype(ecb)
    if not ecb then
        return nil
    end
    local et = to_num(safe(function() return ecb:get_field("<EnemyType>k__BackingField") end))
    if et == nil then
        et = to_num(safe(function() return ecb:call("get_EnemyType") end))
    end
    return et
end

local function is_enemy_dead_or_captured(ecb)
    local dead = safe(function() return ecb:call("isDie") end)
    if dead == true then
        return true
    end
    local cap = safe(function() return ecb:call("isCapture") end)
    if cap == true then
        return true
    end
    return false
end

local function read_motion_state(ecb)
    local mot = safe(function() return ecb:call("get_Motion") end)
    if not mot then
        mot = safe(function() return ecb:get_field("_Motion") end)
    end
    if not mot then
        return nil, nil, nil
    end
    local layer = safe(function() return mot:call("getLayer", 0) end)
    if not layer then
        return nil, nil, nil
    end
    local bank = to_num(safe(function() return layer:call("get_MotionBankID") end))
    local motion_id = to_num(safe(function() return layer:call("get_MotionID") end))
    local frame = to_num(safe(function() return layer:call("get_Frame") end))
    return bank, motion_id, frame
end

local function is_in_snowball_hold_window(ecb)
    local et = get_enemy_emtype(ecb)
    if et ~= STATE.emtype then
        STATE.skipped_non_target = STATE.skipped_non_target + 1
        return false, nil
    end
    if is_enemy_dead_or_captured(ecb) then
        return false, nil
    end
    local bank, motion_id, frame = read_motion_state(ecb)
    if bank ~= 5 or motion_id == nil or frame == nil then
        STATE.skipped_outside_window = STATE.skipped_outside_window + 1
        return false, nil
    end
    local win = SNOWBALL_HOLD_WINDOWS[motion_id]
    if not win or frame < win.min_f or frame > win.max_f then
        STATE.skipped_outside_window = STATE.skipped_outside_window + 1
        return false, nil
    end
    return true, win
end

local function get_pos(obj)
    if not obj then
        return nil
    end
    local pos = safe(function() return obj:call("get_Pos") end)
    if pos and type(pos.x) == "number" then
        return pos
    end
    local go = safe(function() return obj:call("get_GameObject") end)
    local tr = go and safe(function() return go:call("get_Transform") end) or nil
    pos = tr and safe(function() return tr:call("get_Position") end) or nil
    if pos and type(pos.x) == "number" then
        return pos
    end
    return nil
end

local function dist_sq(a, b)
    if not a or not b then
        return nil
    end
    local dx = (a.x or 0) - (b.x or 0)
    local dy = (a.y or 0) - (b.y or 0)
    local dz = (a.z or 0) - (b.z or 0)
    return dx * dx + dy * dy + dz * dz
end

local function queue_snowball_knockdown(ecb, reason, win)
    local addr = get_enemy_addr(ecb)
    if not addr then
        return false
    end
    local t = now_sec()
    local cd_until = STATE.cooldown_by_addr[addr] or 0
    if t < cd_until then
        STATE.skipped_cooldown = STATE.skipped_cooldown + 1
        return false
    end
    STATE.cooldown_by_addr[addr] = t + CONFIG.cooldown_sec
    STATE.sonic_triggers = STATE.sonic_triggers + 1
    STATE.pending_by_addr[addr] = {
        ecb = ecb,
        reason = tostring(reason or "sonic"),
        label = win and win.label or "SnowballHold",
    }
    return true
end

local function clear_quest_tracking()
    if next(STATE.tracked_by_addr) ~= nil then
        STATE.tracked_by_addr = {}
    end
    if next(STATE.pending_by_addr) ~= nil then
        STATE.pending_by_addr = {}
    end
    if next(STATE.cooldown_by_addr) ~= nil then
        STATE.cooldown_by_addr = {}
    end
    STATE.active_Snowbaron_count = 0
end

local function poll_quest_lifecycle(force)
    local t = now_sec()
    if not force and (t - STATE.last_quest_poll_t) < CONFIG.quest_poll_sec then
        return
    end
    STATE.last_quest_poll_t = t

    if not sdk or type(sdk.get_managed_singleton) ~= "function" then
        return
    end

    local qm = safe(function() return sdk.get_managed_singleton("snow.QuestManager") end)
    if qm ~= nil then
        local active = safe(function() return qm:call("isActiveQuest") end)
        local qno = to_num(safe(function() return qm:call("get_ActiveQuestNo") end))
        if active == false then
            clear_quest_tracking()
            STATE.last_quest_active = false
            STATE.last_quest_no = qno
            return
        end
        if (STATE.last_quest_active ~= nil and active ~= nil and active ~= STATE.last_quest_active)
            or (STATE.last_quest_no ~= nil and qno ~= nil and qno ~= STATE.last_quest_no) then
            clear_quest_tracking()
        end
        if active ~= nil then
            STATE.last_quest_active = active
        end
        if qno ~= nil then
            STATE.last_quest_no = qno
        end
    end

    local em_mgr = safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if em_mgr == nil then
        clear_quest_tracking()
        return
    end

    local count = to_num(safe(function() return em_mgr:call("getBossEnemyCount") end)) or 0
    if count <= 0 then
        clear_quest_tracking()
        return
    end

    local seen = {}
    local active_cnt = 0
    for i = 0, count - 1 do
        local ecb = safe(function() return em_mgr:call("getBossEnemy", i) end)
        if ecb and get_enemy_emtype(ecb) == STATE.emtype and not is_enemy_dead_or_captured(ecb) then
            local addr = get_enemy_addr(ecb)
            if addr then
                seen[addr] = true
                STATE.tracked_by_addr[addr] = ecb
            end
            active_cnt = active_cnt + 1
        end
    end
    for addr, _ in pairs(STATE.tracked_by_addr) do
        if not seen[addr] then
            STATE.tracked_by_addr[addr] = nil
            STATE.pending_by_addr[addr] = nil
            STATE.cooldown_by_addr[addr] = nil
        end
    end
    STATE.active_Snowbaron_count = active_cnt
end

local function collect_snowbaron_enemies()
    local out = {}
    local em_mgr = sdk and sdk.get_managed_singleton and safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end) or nil
    if em_mgr ~= nil then
        local seen = {}
        local count = to_num(safe(function() return em_mgr:call("getBossEnemyCount") end)) or 0
        for i = 0, count - 1 do
            local ecb = safe(function() return em_mgr:call("getBossEnemy", i) end)
            if ecb and get_enemy_emtype(ecb) == STATE.emtype and not is_enemy_dead_or_captured(ecb) then
                out[#out + 1] = ecb
                local addr = get_enemy_addr(ecb)
                if addr then
                    seen[addr] = true
                    STATE.tracked_by_addr[addr] = ecb
                end
            end
        end
        for addr, _ in pairs(STATE.tracked_by_addr) do
            if not seen[addr] then
                STATE.tracked_by_addr[addr] = nil
                STATE.pending_by_addr[addr] = nil
                STATE.cooldown_by_addr[addr] = nil
            end
        end
    elseif em_mgr == nil then
        for addr, ecb in pairs(STATE.tracked_by_addr) do
            if ecb and get_enemy_emtype(ecb) == STATE.emtype and not is_enemy_dead_or_captured(ecb) then
                out[#out + 1] = ecb
            else
                STATE.tracked_by_addr[addr] = nil
                STATE.pending_by_addr[addr] = nil
                STATE.cooldown_by_addr[addr] = nil
            end
        end
    end
    STATE.active_Snowbaron_count = #out
    return out
end

local function get_master_player_pos()
    local pl_mgr = sdk and sdk.get_managed_singleton and safe(function() return sdk.get_managed_singleton("snow.player.PlayerManager") end) or nil
    if not pl_mgr then
        return nil
    end
    local pl = safe(function() return pl_mgr:call("findMasterPlayer") end)
    return get_pos(pl)
end

local function on_sonic_bomb_item(item_id, player_obj)
    local id_num = to_item_id(item_id)
    local item_name = id_num and SONIC_BOMB_ITEM_IDS[id_num] or nil
    if not item_name then
        return false
    end
    local ppos = get_pos(player_obj) or get_master_player_pos()
    local max_d2 = CONFIG.sonic_range_m * CONFIG.sonic_range_m
    local enemies = collect_snowbaron_enemies()
    local hit_any = false
    for _, ecb in ipairs(enemies) do
        local ok_win, win = is_in_snowball_hold_window(ecb)
        if ok_win then
            local epos = get_pos(ecb)
            local d2 = dist_sq(ppos, epos)
            if d2 == nil or d2 <= max_d2 then
                if queue_snowball_knockdown(ecb, item_name, win) then
                    hit_any = true
                end
            end
        end
    end
    return hit_any
end

local SETUP_ACTION_DATA = nil

local function dispatch_knockdown(ecb)
    local act_ctrl = safe(function() return ecb:call("get_ActionController") end)
    local setup = SETUP_ACTION_DATA
    if setup == nil and sdk and type(sdk.create_instance) == "function" then
        local raw = safe(function()
            return sdk.create_instance("snow.enemy.SetupActionBaseData", true)
        end)
        if raw ~= nil then
            local pinned = safe(function() return raw:add_ref_permanent() end)
            if pinned == nil then
                return false
            end
            SETUP_ACTION_DATA = pinned
            setup = pinned
        end
    end
    if setup then
        safe(function() setup:set_field("_Category", DAMAGE_CATEGORY) end)
        safe(function() setup:set_field("_ActionNo", DOWN_ACTION_NO) end)
        local ok_req = safe(function()
            ecb:call("requestActionSet(snow.enemy.SetupActionBaseData)", setup)
            return true
        end)
        if not ok_req then
            ok_req = safe(function()
                ecb:call("requestActionSet", setup)
                return true
            end)
        end
        if ok_req then
            return true
        end
    end
    if act_ctrl then
        local ok_ctrl = safe(function()
            act_ctrl:call("requestAction", DAMAGE_CATEGORY, DOWN_ACTION_NO)
            return true
        end)
        if ok_ctrl then
            return true
        end
    end
    return false
end

local function flush_pending_knockdowns()
    for addr, req in pairs(STATE.pending_by_addr) do
        STATE.pending_by_addr[addr] = nil
        local ecb = req.ecb
        if ecb and get_enemy_emtype(ecb) == STATE.emtype and not is_enemy_dead_or_captured(ecb) then
            if dispatch_knockdown(ecb) then
                STATE.knockdowns = STATE.knockdowns + 1
                push_log("Sonic Bomb interrupted " .. tostring(req.label) .. " via " .. tostring(req.reason) .. " -> Damage/DownL")
            end
        end
    end
end

local function install_hooks()
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then
        return
    end

    -- 1. EnemyCharacterBase:isEnableSoundDamageBase -- allow Sonic Bomb stun during snowball hold even in rage
    local td_ecb = sdk.find_type_definition("snow.enemy.EnemyCharacterBase")
    if td_ecb then
        local m_sound = td_ecb:get_method("isEnableSoundDamageBase")
        if m_sound then
            safe(function()
                sdk.hook(
                    m_sound,
                    function(args)
                        guarded("isEnableSoundDamageBase.pre", function()
                            local ecb = sdk.to_managed_object(args[2])
                            if not ecb then
                                return
                            end
                            local et = get_enemy_emtype(ecb)
                            if et == STATE.emtype then
                                local addr = get_enemy_addr(ecb)
                                if addr then
                                    if is_enemy_dead_or_captured(ecb) then
                                        STATE.tracked_by_addr[addr] = nil
                                        STATE.pending_by_addr[addr] = nil
                                        STATE.cooldown_by_addr[addr] = nil
                                    else
                                        STATE.tracked_by_addr[addr] = ecb
                                    end
                                end
                            end
                            local ok_win, win = is_in_snowball_hold_window(ecb)
                            if ok_win then
                                local st = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                                if st then
                                    st.force_sound = true
                                end
                                queue_snowball_knockdown(ecb, "SoundWave", win)
                            end
                        end)
                    end,
                    function(retval)
                        local override = guarded("isEnableSoundDamageBase.post", function()
                            local st = thread and thread.get_hook_storage and thread.get_hook_storage() or nil
                            if st and st.force_sound then
                                st.force_sound = false
                                STATE.sound_overrides = STATE.sound_overrides + 1
                                return sdk.to_ptr(1)
                            end
                            return nil
                        end)
                        if override ~= nil then
                            return override
                        end
                        return retval
                    end
                )
            end)
        end
    end

    -- 2. PlayerQuestBase:useItem -- catch hunter throwing a Sonic Bomb near Snowbaron
    local td_pqb = sdk.find_type_definition("snow.player.PlayerQuestBase")
    if td_pqb then
        for _, m in ipairs(td_pqb:get_methods() or {}) do
            if m:get_name() == "useItem" then
                safe(function()
                    sdk.hook(
                        m,
                        function(args)
                            guarded("PlayerQuestBase.useItem", function()
                                local pl = sdk.to_managed_object(args[2])
                                if pl and safe(function() return pl:call("isMasterPlayer") end) == false then
                                    return
                                end
                                on_sonic_bomb_item(args[3], pl)
                            end)
                        end,
                        function(retval)
                            return retval
                        end
                    )
                end)
            end
        end
    end

    -- 3. DataShortcut:consumeItemFromPouch -- backup Sonic Bomb consumption hook
    local td_ds = sdk.find_type_definition("snow.data.DataShortcut")
    if td_ds then
        for _, m in ipairs(td_ds:get_methods() or {}) do
            if m:get_name() == "consumeItemFromPouch" then
                safe(function()
                    sdk.hook(
                        m,
                        function(args)
                            guarded("DataShortcut.consumeItemFromPouch", function()
                                local id2 = to_item_id(args[2])
                                if id2 and SONIC_BOMB_ITEM_IDS[id2] then
                                    on_sonic_bomb_item(id2, nil)
                                else
                                    on_sonic_bomb_item(args[3], nil)
                                end
                            end)
                        end,
                        function(retval)
                            return retval
                        end
                    )
                end)
            end
        end
    end
end

guarded("init", function()
    resolve_emtype_from_entities()
    install_hooks()
end)

if re and type(re.on_application_entry) == "function" then
    re.on_application_entry("UpdateBehavior", function()
        guarded("UpdateBehavior", function()
            STATE.frame = STATE.frame + 1
            poll_quest_lifecycle(false)
            flush_pending_knockdowns()
        end)
    end)
end

if re and type(re.on_frame) == "function" then
    re.on_frame(function()
        guarded("on_frame", function()
            poll_quest_lifecycle(false)
        end)
    end)
end

if re and type(re.on_script_reset) == "function" then
    re.on_script_reset(function()
        clear_quest_tracking()
        STATE.last_quest_active = nil
        STATE.last_quest_no = nil
        STATE.last_quest_poll_t = -100
        if SETUP_ACTION_DATA ~= nil then
            local d = SETUP_ACTION_DATA
            pcall(function() d:release() end)
            local rc = to_num(safe(function() return d:get_reference_count() end))
            if rc and rc > 0 then
                pcall(function() d:force_release() end)
            end
            SETUP_ACTION_DATA = nil
        end
    end)
end

-- Offline deterministic test harness hook (used by Fengari Lua 5.3 VM selftest in em061-reach-gate.mjs)
_G.GU_EM061_04_SNOWBARON_TEST = {
    to_num = to_num,
    to_item_id = to_item_id,
    is_in_snowball_hold_window = is_in_snowball_hold_window,
    on_sonic_bomb_item = on_sonic_bomb_item,
    flush_pending_knockdowns = flush_pending_knockdowns,
    poll_quest_lifecycle = poll_quest_lifecycle,
    clear_quest_tracking = clear_quest_tracking,
    guarded = guarded,
}
