--[[ gu_stage_patch.lua - runtime redirect of a map number to another stage Folder. One layer, config driven.
-- Config reframework/data/gu_stage_patch/config.json (absent file or enabled=false: the script does nothing):
--   { "enabled": true,
--     "map_list":     { "10": "m60_normal" },  -- _mapList[10] = the Folder named m60_normal (index = MapNoType value 0..16)
--     "names":        { "10": "m60_normal" },  -- optional: also _MapNames[10] = "m60_normal" (cosmetic, jump does not read it)
--     "jump_remap":   { "10": 8 },             -- optional: rewrite the argument of QuestMapManager.jump for every quest
--     "quest_map":    { "10417": 8 },          -- optional: same, but only for the quest with that number (QuestManager.getQuestNo)
--     "quest_minimap":{ "940416": { "map": 14, "code": "68", "wide": 135.0, "height": 199.0, "scale": 210.0 } } } -- optional: per-quest minimap swap & auto-restore
-- Why (probe 20:36, [C]): QuestMapManager._mapList holds ONE via.Folder per MapNoType value (17 entries; names equal the static
-- String[] _MapNames: m01,m01,m02,..,m42,m42) and jump(n) activates _mapList[n] (cur/next map numbers, activateState 1->2->3->5,
-- getCurrentMapFolder = m02_normal after jump(2)). The list is built at startup, so changing _MapNames later does nothing:
-- redirecting a number means set_Item on the list. The new Folder must exist as a sibling of the 14 stock folders, i.e. be a
-- Folder of natives/stm/newscene/questmap/questmap.scn (loose override; see companion questmap-add.mjs).
-- Behaviour: logs before/after to reframework/data/gu_stage_patch/log_<session>.json; re-asserts every second until the first
-- jump (only when jump_remap is configured; otherwise it keeps re-checking, harmless). Everything is pcall'd; 5 errors disable
-- the patch. Never edits quest data.
--]]
local SESSION = os.date("%Y%m%d_%H%M%S")
local OUT = "gu_stage_patch/log_" .. SESSION .. ".json"
local function safe(f, ...)
    local ok, v = pcall(f, ...)
    if ok then return v end
    return nil, v
end
local CFG, cfg_err = safe(json.load_file, "gu_stage_patch/config.json")
local LOG = { session = SESSION, config = CFG, rows = {} }
local last_dump, dirty = 0, false

local function logline(msg)
    LOG.rows[#LOG.rows + 1] = { t = os.clock(), wall = os.date("%H:%M:%S"), msg = msg }
    dirty = true
    log.info("[gu_stage_patch] " .. msg)
end
local function flush(force)
    if not dirty then return end
    if not force and os.clock() - last_dump < 2.0 then return end
    last_dump = os.clock(); dirty = false
    pcall(json.dump_file, OUT, LOG)
end
if cfg_err then logline("config load error: " .. tostring(cfg_err)) end

if type(CFG) ~= "table" or CFG.enabled ~= true then
    logline("no config or enabled ~= true: inactive")
    flush(true)
    -- If config.json exists with enabled=false, expose a lightweight re-enable UI without registering any game hooks
    if type(CFG) == "table" and re and re.on_draw_ui and imgui then
        local ui_errs = 0
        re.on_draw_ui(function()
            if ui_errs >= 5 then return end
            local ok_node, open = pcall(imgui.tree_node, "GU Map Mod: Stage Router (inactive)")
            if ok_node and open then
                local ok_body, err_body = pcall(function()
                    local ch, nv = imgui.checkbox("Enable GU Stage Router (Reset Scripts to activate)", CFG.enabled == true)
                    if ch then
                        CFG.enabled = nv
                        pcall(json.dump_file, "gu_stage_patch/config.json", CFG)
                        logline("UI updated config enabled=" .. tostring(nv) .. " (reset scripts to apply)")
                        flush(true)
                    end
                    imgui.text("Currently inactive. Check box above and click REFramework -> ScriptRunner -> Reset Scripts.")
                end)
                pcall(imgui.tree_pop)
                if not ok_body then ui_errs = ui_errs + 1; logline("UI error " .. ui_errs .. ": " .. tostring(err_body)) end
            elseif not ok_node then
                ui_errs = ui_errs + 1
                logline("UI tree error " .. ui_errs .. ": " .. tostring(open))
            end
        end)
    end
    return
end

-- Runtime toggle flag (always starts true when config.json has enabled=true; UI can toggle live)
local RUNTIME_ACTIVE = true
local function count_quest_folder_slots()
    if type(CFG.quest_folder) ~= "table" then return 0, {} end
    local slots, n = {}, 0
    for _, v in pairs(CFG.quest_folder) do
        local fname = type(v) == "table" and v.folder or v
        if type(fname) == "string" then
            if not slots[fname] then slots[fname] = 0 end
            slots[fname] = slots[fname] + 1
            n = n + 1
        end
    end
    return n, slots
end
local QF_COUNT, QF_SLOTS = count_quest_folder_slots()
local IS_MULTISLOT = (QF_COUNT > 2) or (type(CFG.quest_folder_maps) == "table")
local UI_MODE = IS_MULTISLOT and 4
    or ((type(CFG.quest_folder) == "table" and next(CFG.quest_folder) ~= nil) and 1
    or ((type(CFG.quest_map) == "table" and next(CFG.quest_map) ~= nil) and 3 or 2))
local ORIG_FOLDER_NAMES = {} -- map index -> vanilla folder name string (resolved fresh per QuestMapManager)
local LAST_MGR = nil
local LAST_JUMP_INFO = "none"
local LAST_MINIMAP_INFO = "inactive"
local MINIMAP_ROUTE_COUNT = 0
if type(CFG.quest_minimap) == "table" then
    for _, v in pairs(CFG.quest_minimap) do
        if type(v) == "table" and v.code ~= nil then
            MINIMAP_ROUTE_COUNT = MINIMAP_ROUTE_COUNT + 1
        end
    end
    if MINIMAP_ROUTE_COUNT > 0 then
        LAST_MINIMAP_INFO = string.format("armed (%d quest route(s), idle)", MINIMAP_ROUTE_COUNT)
    end
end
local ENEMY_NAV_ENABLED = (CFG.enemy_nav_enabled ~= false)
local ENEMY_NAV_FOLDER_COUNT = 0
local LAST_ENEMY_NAV_INFO = "inactive"
if type(CFG.folder_enemy_nav) == "table" then
    for _, v in pairs(CFG.folder_enemy_nav) do
        if type(v) == "table" and type(v.blockCenter) == "table" then
            ENEMY_NAV_FOLDER_COUNT = ENEMY_NAV_FOLDER_COUNT + 1
        end
    end
    if ENEMY_NAV_FOLDER_COUNT > 0 then
        LAST_ENEMY_NAV_INFO = string.format("armed (%d arena(s), %s)", ENEMY_NAV_FOLDER_COUNT, ENEMY_NAV_ENABLED and "idle" or "disabled")
    end
end

local function map_allowed_for_quest_folder(a)
    local req_map = tonumber(CFG.quest_folder_only_map)
    if req_map ~= nil then return req_map == a end
    if type(CFG.quest_folder_maps) == "table" then
        if CFG.quest_folder_maps[tostring(a)] == true or CFG.quest_folder_maps[a] == true then return true end
        for _, v in ipairs(CFG.quest_folder_maps) do
            if tonumber(v) == a then return true end
        end
        return false
    end
    return true
end

local function mstr(v)
    if v == nil then return nil end
    if type(v) == "string" then return v end
    local s = safe(function() return v:call("ToString") end)
    if type(s) == "string" then return s end
    return safe(function() return tostring(v) end)
end

local function map_names_array()
    local td = safe(function() return sdk.find_type_definition("snow.QuestMapManager") end)
    local fld = td and safe(function() return td:get_field("_MapNames") end)
    return fld and safe(function() return fld:get_data(nil) end)
end

local function read_names(arr)
    local out = {}
    local n = safe(function() return arr:get_size() end) or 0
    for i = 0, n - 1 do out[#out + 1] = mstr(safe(function() return arr:get_element(i) end)) or "?" end
    return out
end

local held = {}  -- keep the Lua wrappers of the strings we created alive
local function patch_names(arr)
    local changed = 0
    for k, v in pairs(CFG.names or {}) do
        local idx = tonumber(k)
        if idx and idx >= 0 and idx <= 16 and type(v) == "string" then
            local cur = mstr(safe(function() return arr:get_element(idx) end))
            if cur ~= v then
                local s = safe(function() return sdk.create_managed_string(v) end)
                if s == nil then
                    logline("create_managed_string failed for " .. v)
                else
                    local pinned, perr = safe(function() return s:add_ref_permanent() end)
                    if pinned == nil then
                        logline("add_ref_permanent failed for " .. v .. ": " .. tostring(perr))
                    else
                        s = pinned
                        held[#held + 1] = s
                        local ok, e = pcall(function() arr[idx] = s end)
                        local after = mstr(safe(function() return arr:get_element(idx) end))
                        if after ~= v then
                            local ok2, e2 = pcall(function() arr:call("SetValue", s, idx) end)
                            after = mstr(safe(function() return arr:get_element(idx) end))
                            logline(string.format("[%d] arr[idx]= %s %s ; SetValue %s %s -> now %s", idx, tostring(ok), tostring(e), tostring(ok2), tostring(e2), tostring(after)))
                        else
                            logline(string.format("[%d] %s -> %s", idx, tostring(cur), tostring(after)))
                        end
                        if after == v then changed = changed + 1 end
                    end
                end
            end
        end
    end
    return changed
end

-- QuestMapManager._mapList is built once (one via.Folder per MapNoType value, probe 20:36: 17 entries, index = map number) and
-- jump(n) activates _mapList[n]; so redirecting a map number means replacing that list element by another Folder object.
-- The Folders of questmap.scn are siblings: walk get_Next from list entry 0.
local function sibling_folders(m)
    local lst = safe(function() return m:get_field("_mapList") end)
    if lst == nil then return nil, nil, "no _mapList" end
    local n = safe(function() return lst:call("get_Count") end) or 0
    if (tonumber(n) or 0) < 1 then return nil, nil, "_mapList empty" end
    local f = safe(function() return lst:call("get_Item", 0) end)
    local found = {}
    for _ = 1, 64 do
        if f == nil then break end
        found[#found + 1] = { name = mstr(safe(function() return f:call("get_Name") end)) or "?", obj = f }
        f = safe(function() return f:call("get_Next") end)
    end
    return lst, found, nil
end

local function resolve_folder(m, found, name)
    local target
    local qf = safe(function() return m:get_field("_QuestMapFolder") end)
    if qf ~= nil then target = safe(function() return qf:call("find", name) end) end
    if target ~= nil and mstr(safe(function() return target:call("get_Name") end)) ~= name then target = nil end
    if target == nil then
        for _, e in ipairs(found) do if e.name == name then target = e.obj; break end end
    end
    return target
end

local list_done = {}
local function patch_list(m)
    local changed = 0
    local lst, found, why = sibling_folders(m)
    if lst == nil then return 0, why end
    for k, name in pairs(CFG.map_list or {}) do
        local idx = tonumber(k)
        if idx and idx >= 0 and idx <= 16 and type(name) == "string" then
            if ORIG_FOLDER_NAMES[idx] == nil then
                local init_f = safe(function() return lst:call("get_Item", idx) end)
                local init_n = init_f and mstr(safe(function() return init_f:call("get_Name") end))
                if type(init_n) == "string" and init_n ~= "" and init_n ~= "?" then
                    ORIG_FOLDER_NAMES[idx] = init_n
                end
            end
            local cur = mstr(safe(function() return lst:call("get_Item", idx):call("get_Name") end))
            if cur ~= name then
                local target = resolve_folder(m, found, name)
                if target == nil then
                    local names = {}
                    for _, e in ipairs(found) do names[#names + 1] = e.name end
                    if not list_done["missing" .. name] then
                        list_done["missing" .. name] = true
                        logline("folder " .. name .. " not among the siblings: " .. table.concat(names, ","))
                    end
                else
                    local ok, e = pcall(function() lst:call("set_Item", idx, target) end)
                    local after = mstr(safe(function() return lst:call("get_Item", idx):call("get_Name") end))
                    logline(string.format("_mapList[%d] %s -> %s (set_Item %s %s)", idx, tostring(cur), tostring(after), tostring(ok), tostring(e)))
                    if after == name then changed = changed + 1 end
                end
            end
        end
    end
    return changed
end

local seen_jump, done_first, patch_errs = false, false, 0
local last_assert, last_names_assert = 0, 0
re.on_frame(function()
    if not RUNTIME_ACTIVE or patch_errs >= 5 then return end
    local ok, err = pcall(function()
        local t = os.clock()
        if type(CFG.names) == "table" then
            local arr = map_names_array()
            if arr ~= nil then
                if not done_first then
                    done_first = true
                    LOG.before = read_names(arr)
                    logline("before: " .. table.concat(LOG.before, ","))
                    local n = patch_names(arr)
                    LOG.after = read_names(arr)
                    logline(string.format("patched %d _MapNames entr(ies); after: %s", n, table.concat(LOG.after, ",")))
                elseif not seen_jump and t - last_names_assert >= 2.0 then
                    last_names_assert = t
                    local cur = read_names(arr)
                    for k, v in pairs(CFG.names) do
                        local idx = tonumber(k)
                        if idx and cur[idx + 1] ~= v then
                            logline(string.format("_MapNames[%d] was reset to %s: re-patching", idx, tostring(cur[idx + 1])))
                            patch_names(arr)
                            break
                        end
                    end
                end
            end
        end
        if type(CFG.map_list) == "table" and not seen_jump and t - last_assert >= 1.0 then
            last_assert = t
            local m = safe(function() return sdk.get_managed_singleton("snow.QuestMapManager") end)
            if m ~= nil then
                local n, why = patch_list(m)
                if why and not list_done[why] then list_done[why] = true; logline("map_list: " .. why) end
            end
        end
        flush(false)
    end)
    if not ok then
        patch_errs = patch_errs + 1
        logline("frame error " .. patch_errs .. ": " .. tostring(err))
        if patch_errs >= 5 then logline("patch disabled after 5 errors"); flush(true) end
    end
end)

-- The QuestMapManager is created per quest (probe 20:36: absent in the village, first frame == the frame of jump(n)), so the
-- patch has to happen INSIDE the jump pre-hook, on `this` (args[2]), before the original activates _mapList[n].
if type(CFG.map_list) == "table" or type(CFG.jump_remap) == "table" or type(CFG.quest_map) == "table" or type(CFG.quest_folder) == "table" then
    local td = safe(function() return sdk.find_type_definition("snow.QuestMapManager") end)
    local m = td and safe(function() return td:get_method("jump") end)
    if m == nil then
        logline("jump method not found: hook inactive (frame fallback only)")
    else
        local errs = 0
        local ok, e = pcall(sdk.hook, m, function(args)
            if not RUNTIME_ACTIVE then return end
            seen_jump = true
            if errs >= 5 then return end
            local ok2, e2 = pcall(function()
                local a = sdk.to_int64(args[3]) & 0xFFFFFFFF
                if a >= 0x80000000 then a = a - 0x100000000 end
                local to = type(CFG.jump_remap) == "table" and tonumber(CFG.jump_remap[tostring(a)]) or nil
                -- quest_map / quest_folder: query active questNo once
                local qno
                if type(CFG.quest_map) == "table" or type(CFG.quest_folder) == "table" then
                    local qmgr = safe(function() return sdk.get_managed_singleton("snow.QuestManager") end)
                    qno = qmgr and (safe(function() return qmgr:call("getQuestNo") end) or safe(function() return qmgr:call("get_ActiveQuestNo") end))
                end
                if type(CFG.quest_map) == "table" and qno ~= nil then
                    local qto = tonumber(CFG.quest_map[tostring(qno)])
                    if qto then to = qto end
                end
                logline(string.format("jump(%d) questNo=%s%s", a, tostring(qno), to and (" -> " .. to) or ""))
                local mgr = sdk.to_managed_object(args[2])
                if type(CFG.map_list) == "table" then
                    if mgr ~= nil then
                        local n, why = patch_list(mgr)
                        logline("jump pre-hook: patch_list changed " .. tostring(n) .. (why and (" (" .. why .. ")") or ""))
                    else
                        logline("jump pre-hook: this is not a managed object")
                    end
                end
                if type(CFG.quest_folder) == "table" and mgr ~= nil and a >= 0 and a <= 16 then
                    local lst, found, why = sibling_folders(mgr)
                    if lst ~= nil then
                        if LAST_MGR ~= mgr then
                            LAST_MGR = mgr
                        end
                        if ORIG_FOLDER_NAMES[a] == nil then
                            local init_f = safe(function() return lst:call("get_Item", a) end)
                            local init_n = init_f and mstr(safe(function() return init_f:call("get_Name") end))
                            if type(init_n) == "string" and init_n ~= "" and init_n ~= "?" then
                                ORIG_FOLDER_NAMES[a] = init_n
                            end
                        end
                        local raw_wanted = qno ~= nil and CFG.quest_folder[tostring(qno)] or nil
                        local wanted = type(raw_wanted) == "table" and raw_wanted.folder or raw_wanted
                        local wanted_map = type(raw_wanted) == "table" and tonumber(raw_wanted.map) or nil
                        if not map_allowed_for_quest_folder(a) then wanted = nil end
                        if wanted_map ~= nil and wanted_map ~= a then wanted = nil end
                        if type(wanted) == "string" then
                            local target = resolve_folder(mgr, found, wanted)
                            if target ~= nil then
                                local cur = mstr(safe(function() return lst:call("get_Item", a):call("get_Name") end))
                                pcall(function() lst:call("set_Item", a, target) end)
                                local after = mstr(safe(function() return lst:call("get_Item", a):call("get_Name") end))
                                LAST_JUMP_INFO = string.format("Q%s map[%d]: %s -> %s", tostring(qno), a, tostring(cur), tostring(after))
                                logline(string.format("quest_folder[%s]: _mapList[%d] %s -> %s", tostring(qno), a, tostring(cur), tostring(after)))
                            else
                                LAST_JUMP_INFO = string.format("Q%s map[%d]: MISSING %s", tostring(qno), a, wanted)
                                logline("quest_folder: target not found: " .. wanted)
                            end
                        elseif ORIG_FOLDER_NAMES[a] ~= nil and (type(CFG.map_list) ~= "table" or CFG.map_list[tostring(a)] == nil) then
                            local orig_name = ORIG_FOLDER_NAMES[a]
                            local cur = mstr(safe(function() return lst:call("get_Item", a):call("get_Name") end))
                            if cur ~= orig_name then
                                local orig_target = resolve_folder(mgr, found, orig_name)
                                if orig_target ~= nil then
                                    pcall(function() lst:call("set_Item", a, orig_target) end)
                                    LAST_JUMP_INFO = string.format("Q%s map[%d]: restored %s", tostring(qno), a, tostring(orig_name))
                                    logline(string.format("quest_folder restore: _mapList[%d] %s -> %s", a, tostring(cur), tostring(orig_name)))
                                else
                                    LAST_JUMP_INFO = string.format("Q%s map[%d]: keep %s (orig %s not found)", tostring(qno), a, tostring(cur), tostring(orig_name))
                                end
                            else
                                LAST_JUMP_INFO = string.format("Q%s map[%d]: vanilla %s", tostring(qno), a, tostring(orig_name))
                            end
                        end
                    elseif why then
                        logline("quest_folder sibling_folders: " .. why)
                    end
                end
                if to then args[3] = sdk.to_ptr(to) end
            end)
            if not ok2 then errs = errs + 1; logline("jump hook error: " .. tostring(e2)) end
        end, function(retval) return retval end)
        logline("jump hook " .. tostring(ok) .. " " .. tostring(e))
    end
end

-- Per-quest minimap runtime swap on snow.gui.QuestUIManager (zero static MapNo / questui.scn.20 modification).
-- Verified against questui.scn.20 & TDB [C]:
--   entryQuestMapUIPrefabList                  -> "gui/01_Common/prefab/prefab_Map/hud_mapwindow_<CC>.pfb"
--   entryQuestDetailMapUIPrefabList            -> "gui/01_Common/prefab/prefab_MapDetail/hud_mapdetailwindow_<CC>.pfb"
--   entryQuestDetailMapUIForStartMenuPrefabList-> "gui/01_Common/prefab/prefab_MapStartMenu/hud_mapforStartMenu_<CC>.pfb"
--   entryQuestMapScaleDefineDataList[mapNo]    -> GuiMapScaleDefineData { MapWideMinPos, MapHeightMinPos, MapScale, isMapFloor, MaskSetList[49].isMaskOn }
-- setLoadQuestMapUIPrefab(args[2]=this, args[3]=mapNo) reads the 3 lists and sets Standby=true;
-- removeQuestMapUI unloads the prefabs at [loadMapType], so restoring vanilla in removeQuestMapUI post-hook
local function is_valid_obj(o)
    if o == nil then return false end
    if type(sdk.is_managed_object) == "function" then
        local ok_m = safe(function() return sdk.is_managed_object(o) end)
        return ok_m == true
    end
    return true
end

local function get_active_quest_no()
    local qmgr = safe(function() return sdk.get_managed_singleton("snow.QuestManager") end)
    if not is_valid_obj(qmgr) then return nil end
    return safe(function() return qmgr:call("getQuestNo") end)
        or safe(function() return qmgr:call("get_ActiveQuestNo") end)
end

-- unloads custom prefabs cleanly and leaves vanilla maps 100% untouched.
local restore_all_minimaps = function() end
local release_minimap_caches = function() end
if type(CFG.quest_minimap) == "table" and MINIMAP_ROUTE_COUNT > 0 then
    local MINIMAP_LIST_FIELDS = {
        { key = "map",       field = "entryQuestMapUIPrefabList",                   prefix = "gui/01_Common/prefab/prefab_Map/hud_mapwindow_" },
        { key = "detail",    field = "entryQuestDetailMapUIPrefabList",             prefix = "gui/01_Common/prefab/prefab_MapDetail/hud_mapdetailwindow_" },
        { key = "startmenu", field = "entryQuestDetailMapUIForStartMenuPrefabList", prefix = "gui/01_Common/prefab/prefab_MapStartMenu/hud_mapforStartMenu_" },
    }
    local MINIMAP_PREFAB_CACHE = {} -- code2 -> { map = pinned_pfb, detail = pinned_pfb, startmenu = pinned_pfb }
    local MINIMAP_CUSTOM_PATHS = {} -- path string -> true (guards vanilla snapshot against capturing custom prefabs)
    local MINIMAP_ORIG = {}         -- mapNo -> { mgr, prefabs = { map, detail, startmenu }, scale = { obj, wide, height, scale, is_floor, masks, mask_count } }
    local MINIMAP_ACTIVE = {}       -- mapNo -> { qno, code, mgr }
    local minimap_errs = 0

    local function norm_minimap_code(raw)
        if type(raw) == "number" then
            local n = math.floor(raw)
            if n >= 0 and n <= 99 then return string.format("%02d", n) end
            return nil
        end
        if type(raw) == "string" then
            local digits = raw:match("^%s*(%d+)%s*$")
            if not digits then return nil end
            if #digits == 3 and digits:sub(1, 1) == "0" then return digits:sub(2, 3) end
            if #digits == 2 then return digits end
            if #digits == 1 then return "0" .. digits end
        end
        return nil
    end

    local function get_list_entry(qm, field_name, idx)
        local lst = safe(function() return qm:get_field(field_name) end)
        if not is_valid_obj(lst) then return nil, nil end
        local cnt = tonumber(safe(function() return lst:call("get_Count") end)) or 0
        if idx < 0 or idx >= cnt then return lst, nil end
        local item = safe(function() return lst:call("get_Item", idx) end)
        return lst, item
    end

    local function create_pinned_prefab(pfb_path)
        local inst = safe(function() return sdk.create_instance("via.Prefab", true) end)
        if not is_valid_obj(inst) then return nil, "create_instance via.Prefab failed" end
        local pinned, perr = safe(function() return inst:add_ref_permanent() end)
        if not is_valid_obj(pinned) then
            return nil, "add_ref_permanent failed: " .. tostring(perr)
        end
        local ok_p, err_p = pcall(function() pinned:call("set_Path", pfb_path) end)
        if not ok_p then return nil, "set_Path failed: " .. tostring(err_p) end
        local got_p = mstr(safe(function() return pinned:call("get_Path") end))
        if got_p ~= pfb_path then
            return nil, string.format("get_Path mismatch (%s ~= %s)", tostring(got_p), pfb_path)
        end
        MINIMAP_CUSTOM_PATHS[pfb_path] = true
        return pinned, nil
    end

    local function get_or_create_prefab_set(code2)
        local cached = MINIMAP_PREFAB_CACHE[code2]
        if type(cached) == "table" then
            local all_ok = true
            for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
                local want_path = spec.prefix .. code2 .. ".pfb"
                local p = cached[spec.key]
                if not is_valid_obj(p) or mstr(safe(function() return p:call("get_Path") end)) ~= want_path then
                    all_ok = false
                    break
                end
            end
            if all_ok then return cached, nil end
        end
        local created = {}
        for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
            local want_path = spec.prefix .. code2 .. ".pfb"
            local p, err = create_pinned_prefab(want_path)
            if p == nil then return nil, spec.key .. ": " .. tostring(err) end
            created[spec.key] = p
        end
        MINIMAP_PREFAB_CACHE[code2] = created
        return created, nil
    end

    local function snapshot_minimap_slot(qm, mapNo)
        local prev = MINIMAP_ORIG[mapNo]
        if prev ~= nil and prev.mgr == qm then
            return prev, nil
        end
        local prefabs = {}
        for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
            local _, item = get_list_entry(qm, spec.field, mapNo)
            if not is_valid_obj(item) then
                return nil, "missing vanilla prefab in " .. spec.field .. "[" .. tostring(mapNo) .. "]"
            end
            local cur_path = mstr(safe(function() return item:call("get_Path") end)) or ""
            if MINIMAP_CUSTOM_PATHS[cur_path] then
                if prev ~= nil then return prev, nil end
                return nil, "slot already holds custom prefab (" .. cur_path .. ") with no vanilla snapshot"
            end
            -- Pin vanilla via.Prefab once per slot so replacing List[mapNo] cannot drop its native refcount to 0
            local kept_orig = safe(function() return item:add_ref_permanent() end)
            prefabs[spec.key] = is_valid_obj(kept_orig) and kept_orig or item
        end
        local _, sd = get_list_entry(qm, "entryQuestMapScaleDefineDataList", mapNo)
        if not is_valid_obj(sd) then
            return nil, "missing vanilla GuiMapScaleDefineData[" .. tostring(mapNo) .. "]"
        end
        local wide = tonumber(safe(function() return sd:get_field("MapWideMinPos") end))
        local height = tonumber(safe(function() return sd:get_field("MapHeightMinPos") end))
        local scale = tonumber(safe(function() return sd:get_field("MapScale") end))
        local is_floor = safe(function() return sd:get_field("isMapFloor") end)
        if wide == nil or height == nil or scale == nil then
            return nil, "unreadable GuiMapScaleDefineData scalar fields"
        end
        local masks = {}
        local mask_count = 0
        local ml = safe(function() return sd:get_field("MaskSetList") end)
        if is_valid_obj(ml) then
            mask_count = tonumber(safe(function() return ml:get_size() end)) or 0
            for i = 0, mask_count - 1 do
                local el = safe(function() return ml:get_element(i) end)
                if is_valid_obj(el) then
                    masks[i] = safe(function() return el:get_field("isMaskOn") end) == true
                end
            end
        end
        local snap = {
            mgr = qm,
            prefabs = prefabs,
            scale = {
                obj = sd,
                wide = wide,
                height = height,
                scale = scale,
                is_floor = is_floor == true,
                masks = masks,
                mask_count = mask_count,
            },
        }
        MINIMAP_ORIG[mapNo] = snap
        logline(string.format(
            "minimap snapshot map[%d]: wide=%.2f height=%.2f scale=%.2f masks=%d path0=%s",
            mapNo, wide, height, scale, mask_count,
            tostring(mstr(safe(function() return prefabs.map:call("get_Path") end)))
        ))
        return snap, nil
    end

    local function restore_minimap_slot(qm, mapNo, reason)
        local active = MINIMAP_ACTIVE[mapNo]
        if active == nil then return false end
        local snap = MINIMAP_ORIG[mapNo]
        local target_qm = is_valid_obj(qm) and qm or (snap and snap.mgr) or active.mgr
        if not is_valid_obj(target_qm) or snap == nil then
            MINIMAP_ACTIVE[mapNo] = nil
            return false
        end
        local restored_pfbs = 0
        for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
            local orig_pfb = snap.prefabs[spec.key]
            local lst = safe(function() return target_qm:get_field(spec.field) end)
            if is_valid_obj(lst) and is_valid_obj(orig_pfb) then
                local cnt = tonumber(safe(function() return lst:call("get_Count") end)) or 0
                if mapNo >= 0 and mapNo < cnt then
                    local ok_s = pcall(function() lst:call("set_Item", mapNo, orig_pfb) end)
                    if ok_s then restored_pfbs = restored_pfbs + 1 end
                end
            end
        end
        local _, sd = get_list_entry(target_qm, "entryQuestMapScaleDefineDataList", mapNo)
        if not is_valid_obj(sd) then sd = snap.scale.obj end
        if is_valid_obj(sd) then
            pcall(function() sd:set_field("MapWideMinPos", snap.scale.wide) end)
            pcall(function() sd:set_field("MapHeightMinPos", snap.scale.height) end)
            pcall(function() sd:set_field("MapScale", snap.scale.scale) end)
            pcall(function() sd:set_field("isMapFloor", snap.scale.is_floor) end)
            local ml = safe(function() return sd:get_field("MaskSetList") end)
            if is_valid_obj(ml) then
                local cnt = tonumber(safe(function() return ml:get_size() end)) or 0
                local lim = math.min(cnt, snap.scale.mask_count)
                for i = 0, lim - 1 do
                    if snap.scale.masks[i] ~= nil then
                        local el = safe(function() return ml:get_element(i) end)
                        if is_valid_obj(el) then
                            pcall(function() el:set_field("isMaskOn", snap.scale.masks[i]) end)
                        end
                    end
                end
            end
        end
        if reason ~= "removeQuestMapUI" and active.code ~= nil then
            local cset = MINIMAP_PREFAB_CACHE[active.code]
            if type(cset) == "table" then
                for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
                    local cp = cset[spec.key]
                    if is_valid_obj(cp) then
                        pcall(function() cp:call("set_Standby", false) end)
                    end
                end
            end
        end
        MINIMAP_ACTIVE[mapNo] = nil
        LAST_MINIMAP_INFO = string.format("map[%d] restored vanilla (%s)", mapNo, tostring(reason))
        logline(string.format(
            "minimap restore map[%d] (%s): pfbs=%d/3 wide=%.2f height=%.2f scale=%.2f",
            mapNo, tostring(reason), restored_pfbs, snap.scale.wide, snap.scale.height, snap.scale.scale
        ))
        return true
    end

    restore_all_minimaps = function(reason)
        local qm = safe(function() return sdk.get_managed_singleton("snow.gui.QuestUIManager") end)
        local keys = {}
        for mapNo in pairs(MINIMAP_ACTIVE) do keys[#keys + 1] = mapNo end
        for _, mapNo in ipairs(keys) do
            restore_minimap_slot(qm, mapNo, reason or "reset")
        end
    end

    release_minimap_caches = function()
        -- Release script-owned custom via.Prefab instances created by create_pinned_prefab (safe after restore_all_minimaps)
        for code2, cset in pairs(MINIMAP_PREFAB_CACHE) do
            if type(cset) == "table" then
                for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
                    local cp = cset[spec.key]
                    if is_valid_obj(cp) then
                        pcall(function() cp:call("set_Standby", false) end)
                        pcall(function() cp:release() end)
                        local rc = tonumber(safe(function() return cp:get_reference_count() end))
                        if rc and rc > 0 then
                            pcall(function() cp:force_release() end)
                        end
                    end
                end
            end
            MINIMAP_PREFAB_CACHE[code2] = nil
        end
        -- Release our extra ref on vanilla QuestUIManager prefabs (never force_release vanilla-owned objects)
        for mapNo, snap in pairs(MINIMAP_ORIG) do
            if type(snap) == "table" and type(snap.prefabs) == "table" then
                for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
                    local vp = snap.prefabs[spec.key]
                    if is_valid_obj(vp) then
                        pcall(function() vp:release() end)
                    end
                end
            end
            MINIMAP_ORIG[mapNo] = nil
        end
    end

    local ui_td = safe(function() return sdk.find_type_definition("snow.gui.QuestUIManager") end)
    local m_load = ui_td and safe(function() return ui_td:get_method("setLoadQuestMapUIPrefab") end)
    local m_remove = ui_td and safe(function() return ui_td:get_method("removeQuestMapUI") end)

    if m_load == nil then
        logline("minimap: QuestUIManager.setLoadQuestMapUIPrefab not found; hook inactive")
    else
        local ok_l, err_l = pcall(sdk.hook, m_load, function(args)
            if minimap_errs >= 5 then return end
            local ok2, e2 = pcall(function()
                local qm = sdk.to_managed_object(args[2])
                if not is_valid_obj(qm) then return end
                local mapNo = sdk.to_int64(args[3]) & 0xFFFFFFFF
                if mapNo >= 0x80000000 then mapNo = mapNo - 0x100000000 end
                if mapNo < 0 or mapNo > 16 then return end

                local qno = get_active_quest_no()
                local entry = (RUNTIME_ACTIVE and qno ~= nil) and CFG.quest_minimap[tostring(qno)] or nil
                local want_map = type(entry) == "table" and entry.map ~= nil and tonumber(entry.map) or nil
                local code2 = type(entry) == "table" and norm_minimap_code(entry.code) or nil
                local matched = (type(entry) == "table") and (code2 ~= nil) and (want_map == nil or want_map == mapNo)

                if not matched then
                    if MINIMAP_ACTIVE[mapNo] ~= nil then
                        restore_minimap_slot(qm, mapNo, "vanilla Q" .. tostring(qno))
                    else
                        LAST_MINIMAP_INFO = string.format("Q%s map[%d]: vanilla", tostring(qno), mapNo)
                    end
                    return
                end

                local snap, snap_err = snapshot_minimap_slot(qm, mapNo)
                if snap == nil then
                    logline(string.format("minimap Q%s map[%d] snapshot failed: %s", tostring(qno), mapNo, tostring(snap_err)))
                    return
                end

                local pset, perr = get_or_create_prefab_set(code2)
                if pset == nil then
                    logline(string.format("minimap Q%s map[%d] prefab %s failed: %s", tostring(qno), mapNo, code2, tostring(perr)))
                    return
                end

                local applied = 0
                for _, spec in ipairs(MINIMAP_LIST_FIELDS) do
                    local lst = safe(function() return qm:get_field(spec.field) end)
                    if is_valid_obj(lst) then
                        local cnt = tonumber(safe(function() return lst:call("get_Count") end)) or 0
                        if mapNo >= 0 and mapNo < cnt then
                            local ok_s = pcall(function() lst:call("set_Item", mapNo, pset[spec.key]) end)
                            if ok_s then applied = applied + 1 end
                        end
                    end
                end
                if applied ~= 3 then
                    MINIMAP_ACTIVE[mapNo] = { qno = qno, code = code2, mgr = qm }
                    restore_minimap_slot(qm, mapNo, "partial-set rollback")
                    logline(string.format("minimap Q%s map[%d] rollback: only %d/3 prefab lists updated", tostring(qno), mapNo, applied))
                    return
                end

                local _, sd = get_list_entry(qm, "entryQuestMapScaleDefineDataList", mapNo)
                if is_valid_obj(sd) then
                    local nw = tonumber(entry.wide)
                    local nh = tonumber(entry.height)
                    local ns = tonumber(entry.scale)
                    if nw ~= nil then pcall(function() sd:set_field("MapWideMinPos", nw) end) end
                    if nh ~= nil then pcall(function() sd:set_field("MapHeightMinPos", nh) end) end
                    if ns ~= nil then pcall(function() sd:set_field("MapScale", ns) end) end
                    pcall(function() sd:set_field("isMapFloor", entry.is_floor == true) end)
                    local ml = safe(function() return sd:get_field("MaskSetList") end)
                    if is_valid_obj(ml) then
                        local cnt = tonumber(safe(function() return ml:get_size() end)) or 0
                        for i = 0, cnt - 1 do
                            local el = safe(function() return ml:get_element(i) end)
                            if is_valid_obj(el) then
                                pcall(function() el:set_field("isMaskOn", false) end)
                            end
                        end
                    end
                end

                MINIMAP_ACTIVE[mapNo] = { qno = qno, code = code2, mgr = qm }
                LAST_MINIMAP_INFO = string.format(
                    "Q%s map[%d] -> 0%s (w=%.1f h=%.1f s=%.1f)",
                    tostring(qno), mapNo, code2,
                    tonumber(entry.wide) or snap.scale.wide,
                    tonumber(entry.height) or snap.scale.height,
                    tonumber(entry.scale) or snap.scale.scale
                )
                logline("minimap applied: " .. LAST_MINIMAP_INFO)
            end)
            if not ok2 then
                minimap_errs = minimap_errs + 1
                logline("minimap load hook error " .. minimap_errs .. ": " .. tostring(e2))
                if minimap_errs >= 5 then
                    logline("minimap hooks disabled after 5 errors")
                    restore_all_minimaps("error-breaker")
                    flush(true)
                end
            end
        end, function(retval) return retval end)
        logline("minimap setLoadQuestMapUIPrefab hook " .. tostring(ok_l) .. " " .. tostring(err_l))
    end

    if m_remove == nil then
        logline("minimap: QuestUIManager.removeQuestMapUI not found; post-restore fallback only")
    else
        local remove_qm_stack = {}
        local ok_r, err_r = pcall(sdk.hook, m_remove, function(args)
            if minimap_errs >= 5 then return end
            local rec = { qm = nil }
            pcall(function()
                rec.qm = sdk.to_managed_object(args[2])
            end)
            remove_qm_stack[#remove_qm_stack + 1] = rec
        end, function(retval)
            if minimap_errs >= 5 then return retval end
            local ok2, e2 = pcall(function()
                local rec = remove_qm_stack[#remove_qm_stack]
                if #remove_qm_stack > 0 then remove_qm_stack[#remove_qm_stack] = nil end
                local qm = rec and rec.qm or nil
                if not is_valid_obj(qm) then
                    qm = safe(function() return sdk.get_managed_singleton("snow.gui.QuestUIManager") end)
                end
                local keys = {}
                for mapNo in pairs(MINIMAP_ACTIVE) do keys[#keys + 1] = mapNo end
                for _, mapNo in ipairs(keys) do
                    restore_minimap_slot(qm, mapNo, "removeQuestMapUI")
                end
            end)
            if not ok2 then
                minimap_errs = minimap_errs + 1
                logline("minimap remove hook error " .. minimap_errs .. ": " .. tostring(e2))
            end
            return retval
        end)
        logline("minimap removeQuestMapUI hook " .. tostring(ok_r) .. " " .. tostring(err_r))
    end
end

-- Track-B monster map-navigation alignment (EnemyManagerMapUserData: blockCenter / inside_move / gateway / block_move).
-- Snapshots vanilla coordinates in instantiateMapUserData Post-Hook and restores them in unloadAllMapUserData Pre-Hook
-- (and before any non-matching/vanilla quest), keeping retail m10/m41 maps 100% untouched and crash-safe.
local restore_enemy_nav = function(_) end
if type(CFG.folder_enemy_nav) == "table" and ENEMY_NAV_FOLDER_COUNT > 0 then
    local ENEMY_NAV_ACTIVE = nil
    local enemy_nav_errs = 0

    local function write_pos_vec3(item, nx, ny, nz)
        local cur = safe(function() return item:get_field("_Pos") end)
        if cur == nil then return nil end
        local ox = tonumber(safe(function() return cur.x end))
        local oy = tonumber(safe(function() return cur.y end))
        local oz = tonumber(safe(function() return cur.z end))
        if ox == nil or oy == nil or oz == nil then return nil end
        local ok_w = pcall(function()
            cur.x = nx
            cur.y = ny
            cur.z = nz
            item:set_field("_Pos", cur)
        end)
        if not ok_w and Vector3f and type(Vector3f.new) == "function" then
            ok_w = pcall(function()
                item:set_field("_Pos", Vector3f.new(nx, ny, nz))
            end)
        end
        if not ok_w then return nil end
        return { item = item, ox = ox, oy = oy, oz = oz }
    end

    restore_enemy_nav = function(reason)
        local active = ENEMY_NAV_ACTIVE
        if active == nil then return false end
        ENEMY_NAV_ACTIVE = nil
        -- Guard against abnormal exit where unloadAllMapUserData was skipped: fail-closed unless live EnemyManager holds the same component
        local comp_live = (reason == "unloadAllMapUserData")
        if not comp_live and is_valid_obj(active.em) then
            local cur_comp = safe(function() return active.em:get_field("_mapUserDataComponent") end)
            if is_valid_obj(cur_comp) and cur_comp == active.comp then
                comp_live = true
            end
        end
        local restored = 0
        if comp_live then
            for i = #active.snaps, 1, -1 do
                local s = active.snaps[i]
                if is_valid_obj(s.item) then
                    local ok_p = write_pos_vec3(s.item, s.ox, s.oy, s.oz)
                    if ok_p ~= nil then restored = restored + 1 end
                    if s.orad ~= nil then
                        pcall(function() s.item:set_field("_Radius", s.orad) end)
                    end
                end
            end
        end
        LAST_ENEMY_NAV_INFO = string.format("map[%d] restored vanilla (%s, %d pts%s)", active.mapNo, tostring(reason), restored, comp_live and "" or ", stale-comp skipped")
        logline(string.format(
            "enemy_nav restore map[%d] (%s): restored=%d/%d (%s, live=%s)",
            active.mapNo, tostring(reason), restored, #active.snaps, tostring(active.folder), tostring(comp_live)
        ))
        return true
    end

    local function resolve_quest_enemy_nav(qno, mapNo)
        if qno == nil or type(CFG.quest_folder) ~= "table" then return nil, nil end
        local qv = CFG.quest_folder[tostring(qno)] or CFG.quest_folder[qno]
        local folder = type(qv) == "table" and qv.folder or qv
        if type(folder) ~= "string" then return nil, nil end
        local nav = CFG.folder_enemy_nav[folder]
        if type(nav) ~= "table" or type(nav.blockCenter) ~= "table" then return nil, nil end
        if nav.map ~= nil and tonumber(nav.map) ~= mapNo then return nil, nil end
        return folder, nav
    end

    local function iter_pos_list(comp, data_field, fn)
        local data = safe(function() return comp:get_field(data_field) end)
        if not is_valid_obj(data) then return 0 end
        local lst = safe(function() return data:get_field("_PosInfoList") end)
        if not is_valid_obj(lst) then return 0 end
        local cnt = tonumber(safe(function() return lst:call("get_Count") end)) or 0
        local touched = 0
        for i = 0, cnt - 1 do
            local item = safe(function() return lst:call("get_Item", i) end)
            if is_valid_obj(item) then
                if fn(item, i) then touched = touched + 1 end
            end
        end
        return touched
    end

    local function apply_enemy_nav(em, mapNo)
        if ENEMY_NAV_ACTIVE ~= nil then
            restore_enemy_nav("re-enter")
        end
        if not (RUNTIME_ACTIVE and ENEMY_NAV_ENABLED) then
            LAST_ENEMY_NAV_INFO = "disabled"
            return
        end
        local qno = get_active_quest_no()
        local folder, nav = resolve_quest_enemy_nav(qno, mapNo)
        if nav == nil then
            LAST_ENEMY_NAV_INFO = string.format("Q%s map[%d]: vanilla", tostring(qno), mapNo)
            return
        end
        local comp = safe(function() return em:get_field("_mapUserDataComponent") end)
        if not is_valid_obj(comp) then
            logline(string.format("enemy_nav Q%s map[%d] (%s): _mapUserDataComponent unavailable", tostring(qno), mapNo, folder))
            return
        end

        local bc = nav.blockCenter
        local im = type(nav.insideMove) == "table" and nav.insideMove or {}
        local gw = type(nav.gateway) == "table" and nav.gateway or nil
        local oc = type(nav.origCenter) == "table" and nav.origCenter or bc
        local dx = (tonumber(bc.x) or 0) - (tonumber(oc.x) or 0)
        local dz = (tonumber(bc.z) or 0) - (tonumber(oc.z) or 0)
        local oc_y = tonumber(oc.y) or (tonumber(bc.y) or 0)
        local snaps = {}

        local n_bc = iter_pos_list(comp, "_NaviViaPointData", function(item)
            local blk = tonumber(safe(function() return item:get_field("_BlockNo") end))
            if blk ~= 1 then return false end
            local ptype = tonumber(safe(function() return item:get_field("_PosType") end))
            if ptype ~= nil and ptype ~= 1 then return false end
            local s = write_pos_vec3(item, bc.x, bc.y, bc.z)
            if s == nil then return false end
            local orad = tonumber(safe(function() return item:get_field("_Radius") end))
            if orad ~= nil and tonumber(bc.r) ~= nil and orad > tonumber(bc.r) then
                s.orad = orad
                pcall(function() item:set_field("_Radius", tonumber(bc.r)) end)
            end
            snaps[#snaps + 1] = s
            return true
        end)

        local im_idx = 0
        local n_im = iter_pos_list(comp, "_InsideMoveData", function(item)
            if #im == 0 then return false end
            local blk = tonumber(safe(function() return item:get_field("_BlockNo") end))
            if blk ~= 1 then return false end
            local pt = im[(im_idx % #im) + 1]
            im_idx = im_idx + 1
            local s = write_pos_vec3(item, pt.x, pt.y, pt.z)
            if s == nil then return false end
            snaps[#snaps + 1] = s
            return true
        end)

        local n_gw = iter_pos_list(comp, "_GatewayData", function(item)
            if gw == nil then return false end
            local blk = tonumber(safe(function() return item:get_field("_BlockNo") end))
            if blk ~= 1 then return false end
            local sub = safe(function() return item:get_field("_SubZoneFlag") end)
            if sub == true then return false end
            local s = write_pos_vec3(item, gw.x, gw.y, gw.z)
            if s == nil then return false end
            snaps[#snaps + 1] = s
            return true
        end)

        local n_bm = iter_pos_list(comp, "_BlockMovePosData", function(item)
            local blk = tonumber(safe(function() return item:get_field("_BlockNo") end))
            local cur = safe(function() return item:get_field("_Pos") end)
            local cy = cur and tonumber(safe(function() return cur.y end)) or nil
            local cx = cur and tonumber(safe(function() return cur.x end)) or nil
            local cz = cur and tonumber(safe(function() return cur.z end)) or nil
            if cx == nil or cy == nil or cz == nil then return false end
            if blk == 1 and cy < oc_y + 5.0 then
                local s = write_pos_vec3(item, bc.x, bc.y, bc.z)
                if s == nil then return false end
                snaps[#snaps + 1] = s
                return true
            elseif blk == 100 then
                local s = write_pos_vec3(item, cx + dx, cy, cz + dz)
                if s == nil then return false end
                snaps[#snaps + 1] = s
                return true
            end
            return false
        end)

        if #snaps > 0 then
            ENEMY_NAV_ACTIVE = { qno = qno, mapNo = mapNo, folder = folder, em = em, comp = comp, snaps = snaps }
            LAST_ENEMY_NAV_INFO = string.format(
                "Q%s %s map[%d] (bc=%d im=%d gw=%d bm=%d)",
                tostring(qno), folder, mapNo, n_bc, n_im, n_gw, n_bm
            )
            logline("enemy_nav applied: " .. LAST_ENEMY_NAV_INFO)
        else
            LAST_ENEMY_NAV_INFO = string.format("Q%s %s map[%d]: 0 pts matched", tostring(qno), folder, mapNo)
            logline("enemy_nav no-op: " .. LAST_ENEMY_NAV_INFO)
        end
    end

    local em_td = safe(function() return sdk.find_type_definition("snow.enemy.EnemyManager") end)
    local m_inst = em_td and safe(function() return em_td:get_method("instantiateMapUserData") end)
    local m_unload = em_td and safe(function() return em_td:get_method("unloadAllMapUserData") end)

    if m_inst == nil then
        logline("enemy_nav: EnemyManager.instantiateMapUserData not found; hook inactive")
    else
        local inst_stack = {}
        local ok_i, err_i = pcall(sdk.hook, m_inst, function(args)
            if enemy_nav_errs >= 5 then return end
            local rec = { em = nil, mapNo = nil }
            pcall(function()
                rec.em = sdk.to_managed_object(args[2])
                local m = sdk.to_int64(args[3]) & 0xFFFFFFFF
                if m >= 0x80000000 then m = m - 0x100000000 end
                rec.mapNo = m
            end)
            inst_stack[#inst_stack + 1] = rec
        end, function(retval)
            if enemy_nav_errs >= 5 then return retval end
            local ok2, e2 = pcall(function()
                local top = inst_stack[#inst_stack]
                if #inst_stack > 0 then inst_stack[#inst_stack] = nil end
                local em = top and top.em or nil
                local mapNo = top and top.mapNo or nil
                if is_valid_obj(em) and type(mapNo) == "number" and mapNo >= 0 and mapNo <= 16 then
                    apply_enemy_nav(em, mapNo)
                end
            end)
            if not ok2 then
                enemy_nav_errs = enemy_nav_errs + 1
                logline("enemy_nav instantiate hook error " .. enemy_nav_errs .. ": " .. tostring(e2))
                if enemy_nav_errs >= 5 then
                    logline("enemy_nav hooks disabled after 5 errors")
                    restore_enemy_nav("error-breaker")
                    flush(true)
                end
            end
            return retval
        end)
        logline("enemy_nav instantiateMapUserData hook " .. tostring(ok_i) .. " " .. tostring(err_i))
    end

    if m_unload == nil then
        logline("enemy_nav: EnemyManager.unloadAllMapUserData not found; restore on re-enter/reset only")
    else
        local ok_u, err_u = pcall(sdk.hook, m_unload, function(_)
            if enemy_nav_errs >= 5 then return end
            local ok2, e2 = pcall(function()
                restore_enemy_nav("unloadAllMapUserData")
            end)
            if not ok2 then
                enemy_nav_errs = enemy_nav_errs + 1
                logline("enemy_nav unload hook error " .. enemy_nav_errs .. ": " .. tostring(e2))
            end
        end, function(retval) return retval end)
        logline("enemy_nav unloadAllMapUserData hook " .. tostring(ok_u) .. " " .. tostring(err_u))
    end
end

-- Optional REFramework UI panel for manual play (no-op in headless runs; never breaks config.json automation)
if re and re.on_draw_ui and imgui then
    local ui_errs = 0
    local UI_TITLE = IS_MULTISLOT and "GU Map Mod: Coexist Arenas v3 (m60/m62..m70)" or "GU Map Mod: Ingle Isle (m60)"
    local COEXIST_QUEST_FOLDER = {
        ["940915"] = "m60_normal", ["940916"] = "m60_normal", ["941416"] = "m60_normal",
        ["940416"] = "m68_normal", ["940415"] = "m68_normal", ["941016"] = "m68_normal",
        ["941116"] = "m68_normal", ["941616"] = "m68_normal", ["941615"] = "m68_normal",
        ["940616"] = "m62_normal",
        ["941115"] = "m63_normal",
        ["940910"] = "m64_normal",
        ["940414"] = "m65_normal", ["941114"] = "m65_normal",
        ["940914"] = "m66_normal",
        ["941415"] = "m67_normal",
        ["941015"] = "m69_normal",
        ["940615"] = "m70_normal",
    }
    re.on_draw_ui(function()
        if ui_errs >= 5 then return end
        local ok_node, open = pcall(imgui.tree_node, UI_TITLE)
        if ok_node and open then
            local ok_body, err_body = pcall(function()
                local ch, nv = imgui.checkbox("Enable Stage Folder Router", RUNTIME_ACTIVE)
                if ch then
                    RUNTIME_ACTIVE = nv
                    CFG.enabled = nv
                    pcall(json.dump_file, "gu_stage_patch/config.json", CFG)
                    logline("UI toggled enabled=" .. tostring(nv))
                end
                if not IS_MULTISLOT and MINIMAP_ROUTE_COUNT == 0 then
                    local ch2, mode = imgui.combo("Redirect Scope", UI_MODE, {
                        "Custom Quest 940915 (+315611 Fallback) Only (Map 14 -> m60_normal)",
                        "All Arena Quests (Map 10 -> m60_normal)",
                        "Quest 10417 Only (Map 8 -> m60_normal)",
                        "All 10 Deviant Arenas Coexist (m60/m62..m70 via quest_folder)",
                    })
                    if ch2 then
                        UI_MODE = mode
                        CFG.jump_remap = nil
                        if mode == 1 then
                            CFG.map_list = nil
                            CFG.quest_map = nil
                            CFG.quest_folder = { ["940915"] = "m60_normal", ["315611"] = "m60_normal" }
                            CFG.quest_folder_only_map = 14
                            CFG.quest_folder_maps = nil
                        elseif mode == 2 then
                            CFG.map_list = { ["10"] = "m60_normal" }
                            CFG.quest_map = nil
                            CFG.quest_folder = nil
                            CFG.quest_folder_only_map = nil
                            CFG.quest_folder_maps = nil
                        elseif mode == 3 then
                            CFG.map_list = { ["8"] = "m60_normal" }
                            CFG.quest_map = { ["10417"] = 8 }
                            CFG.quest_folder = nil
                            CFG.quest_folder_only_map = nil
                            CFG.quest_folder_maps = nil
                        else
                            CFG.map_list = nil
                            CFG.quest_map = nil
                            CFG.quest_folder = COEXIST_QUEST_FOLDER
                            CFG.quest_folder_only_map = nil
                            CFG.quest_folder_maps = { ["10"] = true, ["14"] = true }
                        end
                        QF_COUNT, QF_SLOTS = count_quest_folder_slots()
                        IS_MULTISLOT = (QF_COUNT > 2) or (type(CFG.quest_folder_maps) == "table")
                        pcall(json.dump_file, "gu_stage_patch/config.json", CFG)
                        logline("UI switched mode=" .. tostring(mode))
                    end
                else
                    imgui.text("Scope: Managed by gu_stage_patch/config.json (auto-routed per quest)")
                end
                imgui.text("Last jump: " .. tostring(LAST_JUMP_INFO))
                if MINIMAP_ROUTE_COUNT > 0 then
                    imgui.text("Minimap route: " .. tostring(LAST_MINIMAP_INFO))
                end
                if ENEMY_NAV_FOLDER_COUNT > 0 then
                    local ch_nav, nv_nav = imgui.checkbox("Enable Custom Arena Monster Nav Alignment", ENEMY_NAV_ENABLED)
                    if ch_nav then
                        ENEMY_NAV_ENABLED = nv_nav
                        CFG.enemy_nav_enabled = nv_nav
                        if not nv_nav then pcall(restore_enemy_nav, "ui-toggle-off") end
                        pcall(json.dump_file, "gu_stage_patch/config.json", CFG)
                        logline("UI toggled enemy_nav_enabled=" .. tostring(nv_nav))
                    end
                    imgui.text("Enemy nav route: " .. tostring(LAST_ENEMY_NAV_INFO))
                end
                if QF_COUNT > 0 then
                    local slot_names = {}
                    for sname, cnt in pairs(QF_SLOTS) do
                        slot_names[#slot_names + 1] = string.format("%s(%d)", sname, cnt)
                    end
                    table.sort(slot_names)
                    imgui.text(string.format("Active quest_folder routes: %d quests -> %s", QF_COUNT, table.concat(slot_names, ", ")))
                end
                imgui.text("Vanilla Map 10/14 quests auto-restore ORIG_FOLDER_NAMES; vanilla maps stay untouched.")
            end)
            pcall(imgui.tree_pop)
            if not ok_body then
                ui_errs = ui_errs + 1
                logline("UI error " .. ui_errs .. ": " .. tostring(err_body))
                if ui_errs >= 5 then logline("UI disabled after 5 errors"); flush(true) end
            end
        elseif not ok_node then
            ui_errs = ui_errs + 1
            logline("UI tree error " .. ui_errs .. ": " .. tostring(open))
        end
    end)
end

re.on_script_reset(function()
    pcall(restore_all_minimaps, "script_reset")
    pcall(release_minimap_caches)
    pcall(restore_enemy_nav, "script_reset")
    flush(true)
end)
logline("loaded; active")
