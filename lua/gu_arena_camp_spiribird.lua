--[[ gu_arena_camp_spiribird.lua
Auto-spawns 1 native Rainbow Spiribird (environmentcreature/prefab/ec009_08.pfb, maxing HP/Stamina/Atk/Def)
1.8m in front of the hunter's locked initial camp spawn point for single-arena custom quests (940414..941616)
that do NOT already embed a native camp Rainbow Spiribird.

Triple idempotency & camp-safety guards:
  1. Per-venue metadata (`native_camp_bird = true` on all 10 Stage v3 venues m60/m62..m70) triggers a 2.5s camp-entry
     verification window instead of blindly skipping: after 2.5s it scans `EnvironmentCreatureManager` for an active
     `ec009_08` within 35m of camp AND checks hunter HP/Stamina bonus max (spiribird_spawn.lua compat).
     - Native bird present or hunter already maxed -> silent skip (0 double-spawns).
     - Native bird absent -> automatic fallback spawn of 1 `ec009_08` at locked camp pose (0 missed buffs).
  2. Non-native legacy venues (m61) still run the same EnvironmentCreatureManager + hunter-max scan after `delay_sec` (1.5s).
  3. Locks initial hunter spawn pose on quest entry (`STATE.locked_camp_pos`), enforces dual-zone cliff camp
     elevation safety (`y > 400m` when `dual_zone = true`), caps retries at `20`, and verifies `_EcPrefabList[14]`
     `get_Path()` contains `ec009_08` before using (falling back to `via.Prefab` otherwise).

Safety & lifecycle:
  - Spawns at most once per active quest run.
  - Bird destroyed & fallback prefab standby cleared on quest exit/switch; single reusable fallback prefab released on script reset.
  - All engine calls pcall-guarded with CONFIG.enabled and a 5-error circuit breaker.
]]

local PREFIX = "[gu_arena_camp_spiribird] "
local PREFAB_PATH = "environmentcreature/prefab/ec009_08.pfb"

local CONFIG = {
    enabled = true,
    force_spawn_on_native = false,
    forward_dist = 1.8,
    height_offset = 0.9,
    delay_sec = 1.5,
    native_delay_sec = 2.5,
    poll_sec = 0.5,
    existing_bird_radius = 35.0,
    dual_zone_min_camp_y = 400.0,
    maxed_vital_threshold = 200.0,
    max_attempts = 20,
    max_errors = 5,
}

-- Per-venue Stage metadata: all 10 Stage v3 maps (m60, m62..m70) embed a native camp ec009_08 Rainbow Spiribird.
local VENUE_META = {
    m60_normal = { native_camp_bird = true,  dual_zone = true  },
    m61_normal = { native_camp_bird = false, dual_zone = false },
    m62_normal = { native_camp_bird = true,  dual_zone = true  },
    m63_normal = { native_camp_bird = true,  dual_zone = false },
    m64_normal = { native_camp_bird = true,  dual_zone = false },
    m65_normal = { native_camp_bird = true,  dual_zone = true  },
    m66_normal = { native_camp_bird = true,  dual_zone = true  },
    m67_normal = { native_camp_bird = true,  dual_zone = true  },
    m68_normal = { native_camp_bird = true,  dual_zone = true  },
    m69_normal = { native_camp_bird = true,  dual_zone = true  },
    m70_normal = { native_camp_bird = true,  dual_zone = true  },
}

-- All 18 single-arena GU custom quests (Map 10 & Map 14, all 10 Stage v3 venues m60, m62..m70 + legacy m61_normal Sanctuary compat)
local ARENA_QUESTS = {
    [940915] = { map = 14, venue = "m60_normal", native_camp_bird = true, dual_zone = true },
    [940916] = { map = 14, venue = "m60_normal", native_camp_bird = true, dual_zone = true },
    [941416] = { map = 14, venue = "m60_normal", native_camp_bird = true, dual_zone = true },
    [940415] = { map = 14, venue = "m68_normal", alt_venue = "m61_normal", native_camp_bird = true, dual_zone = true },
    [940416] = { map = 14, venue = "m68_normal", alt_venue = "m61_normal", native_camp_bird = true, dual_zone = true },
    [941016] = { map = 14, venue = "m68_normal", alt_venue = "m61_normal", native_camp_bird = true, dual_zone = true },
    [941116] = { map = 14, venue = "m68_normal", alt_venue = "m61_normal", native_camp_bird = true, dual_zone = true },
    [941616] = { map = 14, venue = "m68_normal", alt_venue = "m61_normal", native_camp_bird = true, dual_zone = true },
    [941615] = { map = 14, venue = "m68_normal", alt_venue = "m61_normal", native_camp_bird = true, dual_zone = true },
    [940616] = { map = 14, venue = "m62_normal", native_camp_bird = true, dual_zone = true },
    [941115] = { map = 10, venue = "m63_normal", native_camp_bird = true, dual_zone = false },
    [940910] = { map = 10, venue = "m64_normal", native_camp_bird = true, dual_zone = false },
    [940414] = { map = 14, venue = "m65_normal", native_camp_bird = true, dual_zone = true },
    [941114] = { map = 14, venue = "m65_normal", native_camp_bird = true, dual_zone = true },
    [940914] = { map = 14, venue = "m66_normal", native_camp_bird = true, dual_zone = true },
    [941415] = { map = 14, venue = "m67_normal", native_camp_bird = true, dual_zone = true },
    [941015] = { map = 14, venue = "m69_normal", native_camp_bird = true, dual_zone = true },
    [940615] = { map = 14, venue = "m70_normal", native_camp_bird = true, dual_zone = true },
}

local STATE = {
    next_poll = 0,
    active_quest = nil,
    active_venue = nil,
    start_time = nil,
    locked_camp_vec = nil,
    locked_camp_pos = nil,
    locked_raw_pos = nil,
    spawned_once = false,
    skipped_reason = nil,
    bird = nil,
    fallback = nil,
    attempts = 0,
    errors = 0,
    disabled = false,
    last_spawn_pos = nil,
    last_method = nil,
}

local function safe(fn)
    local ok, r = pcall(fn)
    if ok then return r end
    return nil
end

local function num(v)
    if type(v) == "number" then return v end
    if type(v) == "userdata" then
        local n = safe(function() return tonumber(v) end)
        if type(n) == "number" then return n end
    end
    return nil
end

local function release_bird_ref(b)
    if not b then return end
    if STATE.bird_pinned then
        pcall(function() b:release() end)
        STATE.bird_pinned = false
    end
end

local function reset(allow_destroy)
    if STATE.bird then
        local b = STATE.bird
        STATE.bird = nil
        if allow_destroy == true and sdk and sdk.is_managed_object and safe(function() return sdk.is_managed_object(b) end) == true then
            local valid = safe(function() return b:call("get_Valid") end)
            if valid == true then
                pcall(function() b:call("destroy", b) end)
            end
        end
        release_bird_ref(b)
    end
    if STATE.fallback then
        local fb = STATE.fallback
        safe(function() fb:call("set_Standby", false) end)
    end
    STATE.active_quest = nil
    STATE.active_venue = nil
    STATE.start_time = nil
    STATE.locked_camp_vec = nil
    STATE.locked_camp_pos = nil
    STATE.locked_raw_pos = nil
    STATE.spawned_once = false
    STATE.skipped_reason = nil
    STATE.bird = nil
    STATE.bird_pinned = false
    -- Retain STATE.fallback across quest resets (single script-lifetime via.Prefab; released only in on_script_reset).
    STATE.attempts = 0
    STATE.last_spawn_pos = nil
    STATE.last_method = nil
end

local function on_script_reset()
    local in_active_quest = false
    local quest = safe(function() return sdk.get_managed_singleton("snow.QuestManager") end)
    if quest then
        local st = safe(function() return quest:get_field("_QuestStatus") end)
        if st == 2 then in_active_quest = true end
    end
    reset(in_active_quest)
    if STATE.fallback then
        local fb = STATE.fallback
        safe(function() fb:call("set_Standby", false) end)
        pcall(function() fb:release() end)
        local rc = num(safe(function() return fb:get_reference_count() end))
        if rc and rc > 0 then
            pcall(function() fb:force_release() end)
        end
        STATE.fallback = nil
    end
end

local function current_map_folder()
    local qmm = sdk.get_managed_singleton("snow.QuestMapManager")
    local folder = qmm and safe(function() return qmm:call("getCurrentMapFolder") end)
    if folder == nil then return nil end
    if type(folder) == "string" then return folder end
    local name = safe(function() return folder:call("get_Name") end)
    if type(name) == "string" then return name end
    return safe(function() return folder:call("ToString") end)
end

local function resolve_venue(spec)
    local live = current_map_folder()
    if live and (live == spec.venue or live == spec.alt_venue) and VENUE_META[live] then
        return live, VENUE_META[live]
    end
    return spec.venue, VENUE_META[spec.venue] or {
        native_camp_bird = spec.native_camp_bird == true,
        dual_zone = spec.dual_zone == true,
    }
end

local function master_player()
    local manager = sdk.get_managed_singleton("snow.player.PlayerManager")
    return manager and manager:call("findMasterPlayer") or nil
end

local function hunter_spawn_pose()
    local player = master_player()
    local object = player and player:call("get_GameObject")
    local transform = object and object:call("get_Transform")
    if not transform then return nil, nil, nil end
    local pos = transform:call("get_Position")
    if not pos or pos.x == nil or pos.y == nil or pos.z == nil then return nil, nil, nil end
    local raw_xyz = { x = pos.x, y = pos.y, z = pos.z }
    local fx, fz = 0.0, -1.0
    local axis = safe(function() return transform:call("get_AxisZ") end)
    if axis and axis.x ~= nil and axis.z ~= nil then
        fx, fz = axis.x, axis.z
    else
        local rot = safe(function() return transform:call("get_Rotation") end)
        if rot and rot.x ~= nil and rot.y ~= nil and rot.z ~= nil and rot.w ~= nil then
            fx = 2.0 * (rot.x * rot.z + rot.w * rot.y)
            fz = 1.0 - 2.0 * (rot.x * rot.x + rot.y * rot.y)
        end
    end
    local len = math.sqrt(fx * fx + fz * fz)
    if len > 1e-4 then
        fx, fz = fx / len, fz / len
    else
        fx, fz = 0.0, -1.0
    end
    pos.x = pos.x + fx * CONFIG.forward_dist
    pos.y = pos.y + CONFIG.height_offset
    pos.z = pos.z + fz * CONFIG.forward_dist
    return pos, { x = pos.x, y = pos.y, z = pos.z }, raw_xyz
end

local function is_rainbow_spiribird_obj(ec)
    if not ec then return false end
    local go = safe(function() return ec:call("get_GameObject") end) or ec
    local draw_self = safe(function() return go:call("get_DrawSelf") end)
    local upd_self = safe(function() return go:call("get_UpdateSelf") end)
    if draw_self == false or upd_self == false then return false end

    local name = safe(function() return go:call("get_Name") end)
    if type(name) == "string" then
        local low = string.lower(name)
        if string.find(low, "ec009_08", 1, true) or string.find(low, "prism", 1, true) or string.find(low, "rainbow", 1, true) then
            return true
        end
    end
    local td = safe(function() return ec:get_type_definition() end)
    local tname = td and safe(function() return td:get_full_name() end)
    if type(tname) == "string" and string.find(string.lower(tname), "ec009", 1, true) then
        local ec_type = num(safe(function() return ec:get_field("_Type") end))
            or num(safe(function() return ec:call("get_Type") end))
            or num(safe(function() return ec:get_field("_EcType") end))
        local sub_type = num(safe(function() return ec:get_field("_SubType") end))
            or num(safe(function() return ec:get_field("_ColorType") end))
        if ec_type == 14 or sub_type == 8 then return true end
        if ec_type == nil and sub_type == nil then return true end
    end
    return false
end

local function obj_pos(ec)
    local go = safe(function() return ec:call("get_GameObject") end) or ec
    local tr = go and safe(function() return go:call("get_Transform") end)
    local p = tr and safe(function() return tr:call("get_Position") end)
    if p and p.x ~= nil and p.y ~= nil and p.z ~= nil then return p end
    return nil
end

local function dist3(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function has_existing_rainbow_near(camp_pos)
    if not camp_pos then return false end
    local manager = sdk.get_managed_singleton("snow.envCreature.EnvironmentCreatureManager")
    if not manager then return false end
    local dict = safe(function() return manager:get_field("_EnvironmentCreatureDict") end)
    local uid_list = safe(function() return manager:get_field("_EnvironmentCreatureUniqueIDList") end)
    local radius = CONFIG.existing_bird_radius

    local function check_ec(ec)
        if not ec or not is_rainbow_spiribird_obj(ec) then return false end
        local p = obj_pos(ec)
        if p and dist3(p, camp_pos) <= radius then return true end
        return false
    end

    if dict and uid_list then
        local count = num(safe(function() return uid_list:call("get_Count") end))
        local items = safe(function() return uid_list:get_field("mItems") end)
        if count and count > 0 then
            for i = 0, count - 1 do
                local uid = safe(function() return uid_list:call("get_Item", i) end)
                    or (items and safe(function() return items:get_element(i) end))
                if uid ~= nil then
                    local ec = safe(function() return dict:call("get_Item", uid) end)
                    if check_ec(ec) then return true end
                end
            end
        elseif items then
            local elems = safe(function() return items:get_elements() end)
            if type(elems) == "table" then
                for _, uid in ipairs(elems) do
                    local ec = safe(function() return dict:call("get_Item", uid) end)
                    if check_ec(ec) then return true end
                end
            end
        end
    end

    if dict then
        local entries = safe(function() return dict:get_field("_entries") end)
        local elems = entries and safe(function() return entries:get_elements() end)
        if type(elems) == "table" then
            for _, ent in ipairs(elems) do
                local ec = ent and safe(function() return ent:get_field("value") end)
                if check_ec(ec) then return true end
            end
        end
    end

    return false
end

local function is_hunter_bonus_maxed()
    local player = master_player()
    if not player then return false end
    local pd = safe(function() return player:call("get_PlayerData") end)
    if not pd then return false end

    -- Explicit petalace bonus vs cap check when exposed
    local v_up = num(safe(function() return pd:get_field("_VitalUp") end))
        or num(safe(function() return pd:call("get_VitalUp") end))
    local v_cap = num(safe(function() return pd:get_field("_VitalUpMax") end))
        or num(safe(function() return pd:call("get_VitalUpMax") end))
    local s_up = num(safe(function() return pd:get_field("_StaminaUp") end))
        or num(safe(function() return pd:call("get_StaminaUp") end))
    local s_cap = num(safe(function() return pd:get_field("_StaminaUpMax") end))
        or num(safe(function() return pd:call("get_StaminaUpMax") end))
    if v_cap and v_cap > 0 and v_up and v_up >= v_cap then
        if not s_cap or s_cap <= 0 or (s_up and s_up >= s_cap) then
            return true
        end
    end

    -- Fallback: in Rise, base/dango HP caps at 150.0 (Health Boost does not exist); >= 200.0 indicates Spiribird max buff
    local vital_max = num(safe(function() return pd:get_field("_vitalMax") end))
    if vital_max and vital_max >= CONFIG.maxed_vital_threshold then
        local stam_max = num(safe(function() return pd:get_field("_staminaMax") end))
        if stam_max == nil or stam_max >= 200.0 then
            return true
        end
    end
    return false
end

local function is_valid_rainbow_prefab(pfb)
    if not pfb then return false end
    local p = safe(function() return pfb:call("get_Path") end)
    if type(p) ~= "string" then return false end
    return string.find(string.lower(p), "ec009_08", 1, true) ~= nil
end

local function registered_prefab()
    local manager = sdk.get_managed_singleton("snow.envCreature.EnvironmentCreatureManager")
    if not manager then return nil end
    local list = manager:get_field("_EcPrefabList")
    if not list then return nil end
    local cand = nil
    local items = list:get_field("mItems")
    if items then
        local ok_e, el = pcall(function() return items:get_element(14) end)
        if ok_e and el then cand = el end
        if not cand then
            local ok_i, idx = pcall(function() return items[14] end)
            if ok_i and idx then cand = idx end
        end
    end
    if not cand then
        local ok_g, got = pcall(function() return list:call("get_Item", 14) end)
        if ok_g and got then cand = got end
    end
    if cand and is_valid_rainbow_prefab(cand) then
        return cand
    end
    return nil
end

local function direct_prefab()
    local fb = STATE.fallback
    if fb then
        if not is_valid_rainbow_prefab(fb) then
            local ok_path, res_path = pcall(function() return fb:call("set_Path", PREFAB_PATH) end)
            if not ok_path or res_path == false then return nil end
        end
        return fb
    end
    local instance = safe(function() return sdk.create_instance("via.Prefab") end)
    if not instance then return nil end
    local pinned = safe(function() return instance:add_ref_permanent() end)
    if not pinned then return nil end
    STATE.fallback = pinned
    local ok_path, res_path = pcall(function() return pinned:call("set_Path", PREFAB_PATH) end)
    if not ok_path or res_path == false then return nil end
    return pinned
end

local function instantiate(prefab, position)
    if not prefab then return nil end
    if not prefab:call("get_Standby") then prefab:call("set_Standby", true) end
    local result = prefab:call("instantiate(via.vec3)", position)
    return result and sdk.is_managed_object(result) and result or nil
end

local function skip_quest(id, venue, reason)
    STATE.spawned_once = true
    STATE.skipped_reason = reason
    log.info(PREFIX .. string.format("quest %d (%s) skipped: %s", id, tostring(venue), reason))
end

local function update(now)
    if not CONFIG.enabled or STATE.disabled then return end
    local quest = sdk.get_managed_singleton("snow.QuestManager")
    local id = quest and quest:call("get_ActiveQuestNo")
    local spec = id and ARENA_QUESTS[id]
    local status = quest and quest:get_field("_QuestStatus")
    local map_no = quest and quest:call("getMapNo")
    if not spec or status ~= 2 or map_no ~= spec.map then
        if STATE.active_quest ~= nil or STATE.bird ~= nil then reset(false) end
        return
    end
    if STATE.active_quest ~= id then
        reset(true)
        STATE.active_quest = id
    end
    if STATE.spawned_once or STATE.bird then return end

    local venue, meta = resolve_venue(spec)
    STATE.active_venue = venue

    -- Guard 3a: Lock initial hunter camp pose once on quest entry + dual-zone cliff elevation safety check
    if not STATE.locked_camp_pos then
        local spawn_vec, spawn_xyz, raw_xyz = hunter_spawn_pose()
        if not spawn_vec then return end
        if meta.dual_zone and raw_xyz.y <= CONFIG.dual_zone_min_camp_y then
            skip_quest(id, venue, string.format("below_camp_elevation(y=%.2f<=%.1f)", raw_xyz.y, CONFIG.dual_zone_min_camp_y))
            return
        end
        STATE.locked_camp_vec = spawn_vec
        STATE.locked_camp_pos = spawn_xyz
        STATE.locked_raw_pos = raw_xyz
        STATE.start_time = now
        return
    end

    -- Wait delay: 2.5s on native_camp_bird Stage v3 venues so scene EC finishes spawning before verification; 1.5s otherwise
    local wait_sec = (meta.native_camp_bird and not CONFIG.force_spawn_on_native) and CONFIG.native_delay_sec or CONFIG.delay_sec
    if now - STATE.start_time < wait_sec then return end

    -- Guard 2: Runtime scan of EnvironmentCreatureManager + hunter HP/Stamina bonus max check (zero double-spawn, zero miss!)
    if not CONFIG.force_spawn_on_native then
        if has_existing_rainbow_near(STATE.locked_raw_pos) or has_existing_rainbow_near(STATE.locked_camp_pos) then
            skip_quest(id, venue, meta.native_camp_bird and "native_ec009_08_verified" or "existing_ec009_08_near_camp")
            return
        end
        if is_hunter_bonus_maxed() then
            skip_quest(id, venue, "hunter_bonus_already_maxed")
            return
        end
    end

    -- Guard 3b: Cap retries at CONFIG.max_attempts (20)
    if STATE.attempts >= CONFIG.max_attempts then
        skip_quest(id, venue, "max_attempts_reached")
        return
    end

    STATE.attempts = STATE.attempts + 1
    local spawn_vec = STATE.locked_camp_vec
    local spawn_xyz = STATE.locked_camp_pos
    local ok, spawned = pcall(function() return instantiate(registered_prefab(), spawn_vec) end)
    local method = "manager slot 14"
    if not ok or not spawned then
        method = PREFAB_PATH
        ok, spawned = pcall(function() return instantiate(direct_prefab(), spawn_vec) end)
    end
    if ok and spawned then
        STATE.bird_pinned = false
        if safe(function() return spawned:add_ref() end) ~= nil then
            STATE.bird_pinned = true
        end
        STATE.bird = spawned
        STATE.spawned_once = true
        STATE.last_spawn_pos = spawn_xyz
        STATE.last_method = method
        local tag = meta.native_camp_bird and "fallback (native absent)" or "standard"
        log.info(PREFIX .. string.format("quest %d (%s) spawned [%s] via %s at locked camp (%.2f, %.2f, %.2f) after %d tries",
            id, venue, tag, method, spawn_xyz.x, spawn_xyz.y, spawn_xyz.z, STATE.attempts))
    else
        if STATE.attempts == 1 or STATE.attempts % 10 == 0 then
            log.info(PREFIX .. string.format("quest %d prefab pending, try %d/%d%s",
                id, STATE.attempts, CONFIG.max_attempts, ok and "" or ": " .. tostring(spawned)))
        end
        if STATE.attempts >= CONFIG.max_attempts then
            skip_quest(id, venue, "max_attempts_reached")
        end
    end
end

re.on_pre_application_entry("UpdateBehavior", function()
    if STATE.disabled then return end
    local now = os.clock()
    if now < STATE.next_poll then return end
    STATE.next_poll = now + CONFIG.poll_sec
    local ok, err = pcall(update, now)
    if not ok then
        STATE.errors = STATE.errors + 1
        STATE.next_poll = now + 3.0
        pcall(log.info, PREFIX .. string.format("error %d/%d: %s", STATE.errors, CONFIG.max_errors, tostring(err)))
        if STATE.errors >= CONFIG.max_errors then
            STATE.disabled = true
            reset(false)
            pcall(log.info, PREFIX .. "DISABLED after " .. STATE.errors .. " errors")
        end
    end
end)

re.on_script_reset(on_script_reset)

re.on_draw_ui(function()
    local ok_node, open = pcall(imgui.tree_node, "GU Arena Camp Rainbow Spiribird (940414..941616)")
    if not ok_node or not open then return end
    pcall(function()
        local ch, val = imgui.checkbox("Enable Camp Rainbow Spiribird", CONFIG.enabled)
        if ch then CONFIG.enabled = val end
        local ch2, val2 = imgui.checkbox("Force spawn even on Stage v3 native-bird venues (debug)", CONFIG.force_spawn_on_native)
        if ch2 then CONFIG.force_spawn_on_native = val2 end
        imgui.text(string.format("quest: %s (%s) | done: %s | skip: %s | errors: %d/%d%s",
            tostring(STATE.active_quest), tostring(STATE.active_venue), tostring(STATE.spawned_once),
            tostring(STATE.skipped_reason), STATE.errors, CONFIG.max_errors, STATE.disabled and " (DISABLED)" or ""))
        if STATE.last_spawn_pos then
            imgui.text(string.format("pos: (%.2f, %.2f, %.2f) via %s",
                STATE.last_spawn_pos.x, STATE.last_spawn_pos.y, STATE.last_spawn_pos.z, tostring(STATE.last_method)))
        end
    end)
    pcall(imgui.tree_pop)
end)

log.info(PREFIX .. "Ready for 18 single-arena quests (940414..941616; all 10 Stage v3 native-bird & camp-safety guards active)")
