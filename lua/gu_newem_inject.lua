--[[
gu_newem_inject.lua -- REFramework autorun script (Monster Hunter Rise : Sunbreak).

Runtime half of the independent custom-entity slot injection architecture. Registers every entity of
ENTITIES (EmTypes -> dense EnemyTypeIndex 116, 117, ...), cloning each from its src_emtype without
overwriting any vanilla monster slot. Live-verified with 769 = em001_03.

  step 1  EnemyConvertIndex Dictionary`2<EmTypes,EnemyTypeIndex>.Add(769 -> 116) (set_Item fallback),
          verify convertEnemyTypeIndex(769) == 116
  step 2  every fixed array of the edit list -> new array of length n+k (sdk.create_managed_array(
          sdk.typeof(elem), n+k):add_ref_permanent()), [0..n-1] copied, new slots = clones
  step 3  every List`1 of the edit list -> List`1<T>.Add(clone of the source row, key = 769/116)

Runtime user data: stmresident stays vanilla, the pak ships only the custom entity files.
Their three .user assets are loaded here with sdk.create_userdata(type, path) (path form: no
natives/stm/ prefix, no .2 suffix) and wired in:
  row 19  _EnemyBossInitLotData[116] = loaded EnemyBossInitSetData (instead of the source object),
          its _EnemyType (EnemyTypeIndex) set to new_index
  row 21  MeatInfo clone: enemyType = 769, meatData = loaded EnemyMeatData
  row 22  ConditionInfo clone: enemyType = 769, conditionData = loaded EnemyConditionDamageData
CONFIG.runtime_user = false restores the fallback behaviour (source objects shared). Dry run loads the
assets (needed to check their type; nothing is written) and logs every field that would be set.

API conventions (verified against REFramework managed SDK):
  sdk.create_managed_array(sdk.typeof(T), n):add_ref_permanent()
  arr[i] = obj (managed array element set)
  arr:call("Set", i, v) (System.Array element set, fallback)
  sdk.create_instance(T, true):add_ref_permanent()
  dict:set_Item(k, v) (Dictionary`2 indexer set, fallback)
  obj.field = v / get_field / set_field
  Collection types verified from RE Engine RSZ type metadata.

Holder routes (resolve_holder, logged per row as "route=..."):
  path      explicit singleton + field chain (field names from rszmhrise.json)
  component scene component of a given type (scene:findComponents), then a field on it
  walk      bounded BFS over singletons (fields of the runtime type and all parent types)
  userdata  sdk.create_userdata(type, path) of the .user asset. [I] This is a fresh instance loaded from
            the asset, not the object the game reads; growing it changes nothing in game. Dry run counts it
            as found (route logged); a live run refuses to write it unless CONFIG.allow_fallback_write.

Safety: CONFIG.enabled = false by default (script only logs "disabled"). CONFIG.dry_run = true logs
what would change and writes nothing. Live mode (enabled = true, dry_run = false) enforces hard
runtime coupling to gu_sb_index_guard.lua via _G.GU_SB_INDEX_GUARD.active == true and caps custom
entities at <= 12 (EnemyTypeIndex 116..127). Every engine call is in pcall; each step logs; each step
is idempotent (ContainsKey / new key already present -> skip). Heavy injection work is deferred from
load time (historical offline probe finding) to re.on_frame once EnemyManager exists, and can be
re-triggered from the UI button. Log: reframework/data/gu_newem_inject/log_<stamp>.json + log.info.
]]

local TAG = "[gu_newem_inject]"
local OUT = "gu_newem_inject/"

local CONFIG = {
    enabled = false,        -- master switch; false = do nothing but log
    dry_run = true,         -- true = log planned changes only
    old_len = 116,          -- vanilla EnemyTypeIndex count (EnemyIndex116 = TotalNum, HPP:140294)
    walk_budget = 6000,     -- bounded singleton walk for holders not on EnemyManager
    allow_fallback_write = false,  -- live run: also grow tables reached only via sdk.create_userdata (fresh instance [I])
    -- rows 19/21/22: load each entity's .user assets at runtime via sdk.create_userdata
    runtime_user = true,
    only_rows = nil,        -- nil = every TABLES row (live 07:32 config); bisect: a list of rows, {} = step 1 only
    eti_arrays = true,      -- step 4: grow positional EnemyTypeIndex arrays (ETI_ARRAYS; see docs/practice/17-save-guard-evidence.md)
    pouch = true,           -- step 5: grow the buddy item pouch's per-EnemyTypeIndex UInt32 counters (grow_pouch)
    -- OFF by default (2026-11-29 Guild Card OOB crash fix): growing snow.GuiEnemyDisplayList (116 -> 132)
    -- causes Guild Card pages 16-18 to index fixed-size vanilla 116-entry save/UI arrays at idx>=116,
    -- displaying garbage numbers and crashing with 0xc0000005 @ R13=116.
    grow_gui_display_lists = false,
    -- Display language override: "zhs" (default safe pin) | "auto" (GUISystem.get_MessageLanguage, 5s TTL) | "zht" | "ja" | "en"
    language = "zhs",
}

local VALID_LANGUAGES = { zhs = true, auto = true, zht = true, ja = true, en = true }

local CONFIG_FROM = "built-in defaults"
do
    local ok_cfg, cfg_ext = pcall(function() return json.load_file("gu_newem/inject_config.json") end)
    if ok_cfg and type(cfg_ext) == "table" then
        CONFIG_FROM = "data/gu_newem/inject_config.json"
        for _, k in ipairs({ "enabled", "dry_run", "runtime_user", "eti_arrays", "pouch", "allow_fallback_write", "grow_gui_display_lists" }) do
            if type(cfg_ext[k]) == "boolean" then CONFIG[k] = cfg_ext[k] end
        end
        if type(cfg_ext.walk_budget) == "number" then CONFIG.walk_budget = cfg_ext.walk_budget end
        if type(cfg_ext.only_rows) == "table" then CONFIG.only_rows = cfg_ext.only_rows end
        local cfg_lang = cfg_ext.language or cfg_ext.force_lang
        if type(cfg_lang) == "string" and VALID_LANGUAGES[cfg_lang] then CONFIG.language = cfg_lang end
    end
end

-- New entities, in EnemyTypeIndex order (index = old_len + position - 1), hard-capped at 12 custom
-- entities (indices 116..127, strictly within the 128-bit BitSetFlag ceiling). Deployed as
-- reframework/data/gu_newem/entities.json:
-- [{ "emtype": 769, "index": 116, "src": "em001_00", "dst": "em001_03" }, ...]; emtype = (variant << 8) | species,
-- absent from EmTypes; src = the vanilla slot whose rows are cloned.
-- Built-in fallback = live-verified 769 = em001_03 (kept read-only if entities.json fails validation).
local MAX_CUSTOM_ENTITIES = 12
local BUILTIN_ENTITIES = {
    { emtype = 769, index = 116, src = "em001_00", dst = "em001_03", shell_types_extra = { 2 } },
}
local ENTITIES_FROM = "built-in"
local ENTITIES_ERROR = nil

local function validate_and_enrich_entities(list, source_label)
    if type(list) ~= "table" or #list == 0 then
        return nil, source_label .. " must be a non-empty array"
    end
    if #list > MAX_CUSTOM_ENTITIES then
        return nil, string.format("%s defines %d entities, exceeding hard cap %d (EnemyTypeIndex 116..127)",
            source_label, #list, MAX_CUSTOM_ENTITIES)
    end
    local out = {}
    for i, raw_e in ipairs(list) do
        if type(raw_e) ~= "table" then
            return nil, string.format("%s[%d] is not a table", source_label, i)
        end
        if type(raw_e.emtype) ~= "number" or raw_e.emtype <= 0 or math.floor(raw_e.emtype) ~= raw_e.emtype then
            return nil, string.format("%s[%d] has invalid emtype: %s", source_label, i, tostring(raw_e.emtype))
        end
        local expected_idx = CONFIG.old_len + i - 1
        if raw_e.index ~= expected_idx then
            return nil, string.format("%s[%d] (%s) index %s != expected %d",
                source_label, i, tostring(raw_e.dst), tostring(raw_e.index), expected_idx)
        end
        if type(raw_e.src) ~= "string" or type(raw_e.dst) ~= "string" then
            return nil, string.format("%s[%d] missing string src/dst", source_label, i)
        end
        local ssp, sv = raw_e.src:match("^em(%d%d%d)_(%d%d)$")
        local sp, dv = raw_e.dst:match("^em(%d%d%d)_(%d%d)$")
        if not ssp or not sv or not sp or not dv then
            return nil, string.format("%s[%d] malformed src=%q or dst=%q (expected emNNN_NN)",
                source_label, i, tostring(raw_e.src), tostring(raw_e.dst))
        end
        local e = {}
        for k, v in pairs(raw_e) do e[k] = v end
        e.src_emtype = (tonumber(sv) << 8) | tonumber(ssp)
        e.prefab_path = string.format("enemy/em%s/%s/prefab/%s.pfb", sp, dv, e.dst)
        e.user_boss_init = string.format("enemy/em%s/%s/user_data/%s_boss_init_set_data.user", sp, dv, e.dst)
        e.user_meat = string.format("enemy/em%s/%s/user_data/%s_meat_data.user", sp, dv, e.dst)
        e.user_condition = string.format("enemy/em%s/%s/user_data/%s_condition_damage_data.user", sp, dv, e.dst)
        out[i] = e
    end
    return out, nil
end

local ENTITIES = nil
do
    local builtin_ok, builtin_err = validate_and_enrich_entities(BUILTIN_ENTITIES, "built-in")
    ENTITIES = builtin_ok or {}
    if builtin_ok == nil then
        ENTITIES_ERROR = "built-in fallback invalid: " .. tostring(builtin_err)
        CONFIG.enabled = false
    else
        local ok_ent, ext = pcall(function() return json.load_file("gu_newem/entities.json") end)
        if not ok_ent then
            ENTITIES_ERROR = "failed to load/parse gu_newem/entities.json: " .. tostring(ext)
            ENTITIES_FROM = "built-in (read-only fallback after load error)"
            CONFIG.enabled = false
        elseif ext ~= nil then
            local validated, verr = validate_and_enrich_entities(ext, "data/gu_newem/entities.json")
            if validated ~= nil then
                ENTITIES = validated
                ENTITIES_FROM = "data/gu_newem/entities.json"
            else
                ENTITIES_ERROR = verr
                ENTITIES_FROM = "built-in (read-only fallback after validation error)"
                CONFIG.enabled = false
            end
        end
    end
end
local NEW_LEN = CONFIG.old_len + #ENTITIES

local function safe(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a, nil end
    return nil, tostring(a)
end

local session = safe(function() return os.date("%Y%m%d_%H%M%S") end) or tostring(math.floor(os.clock() * 1000))
local LOG = { schema = "gu_newem_inject.log/1", session = session, rows = {} }

local function logline(msg)
    local line = TAG .. " " .. msg
    LOG.rows[#LOG.rows + 1] = line
    local ok = pcall(function() log.info(line) end)
    if not ok then pcall(function() print(line) end) end
end

local function flush_log()
    LOG.config = {
        config_from = CONFIG_FROM,
        enabled = CONFIG.enabled,
        dry_run = CONFIG.dry_run,
        runtime_user = CONFIG.runtime_user,
        eti_arrays = CONFIG.eti_arrays,
        pouch = CONFIG.pouch,
        allow_fallback_write = CONFIG.allow_fallback_write,
        grow_gui_display_lists = CONFIG.grow_gui_display_lists,
        language = CONFIG.language,
        walk_budget = CONFIG.walk_budget,
        entities_from = ENTITIES_FROM,
        entities_count = #ENTITIES,
        entities_error = ENTITIES_ERROR,
    }
    safe(function() return json.dump_file(OUT .. "log_" .. session .. ".json", LOG) end)
end

if ENTITIES_ERROR ~= nil then
    logline("FAIL-CLOSED " .. ENTITIES_ERROR .. " (CONFIG.enabled forced false; built-in entry kept read-only)")
    flush_log()
end

-- Hard save-guard coupling: live injection & live hooks refuse to run unless gu_sb_index_guard.lua
-- has published _G.GU_SB_INDEX_GUARD.active == true. Handles REFramework autorun load order by
-- waiting cleanly through a startup grace window (~180 frames) or while the guard is actively retrying.
local GUARD_GRACE_FRAMES = 180
local guard_wait_frames = 0
local guard_state = {
    status = "unchecked", -- "armed" | "waiting" | "refused" | "dry_run" | "disabled"
    reason = nil,
    refusal_logged = false,
    wait_logged = false,
}

local function is_save_guard_armed()
    local g = _G.GU_SB_INDEX_GUARD
    return type(g) == "table" and g.active == true
end

local function evaluate_save_guard(advance_frame)
    if ENTITIES_ERROR ~= nil then
        guard_state.status = "refused"
        guard_state.reason = "entities.json error: " .. tostring(ENTITIES_ERROR)
        return false, guard_state.reason
    end
    if not CONFIG.enabled then
        guard_state.status = "disabled"
        guard_state.reason = nil
        return false, "disabled"
    end
    if CONFIG.dry_run then
        guard_state.status = "dry_run"
        guard_state.reason = nil
        return true, nil
    end
    if is_save_guard_armed() then
        guard_state.status = "armed"
        guard_state.reason = nil
        guard_state.refusal_logged = false
        return true, nil
    end
    local g = _G.GU_SB_INDEX_GUARD
    if type(g) ~= "table" then
        if advance_frame then guard_wait_frames = guard_wait_frames + 1 end
        if guard_wait_frames <= GUARD_GRACE_FRAMES then
            guard_state.status = "waiting"
            guard_state.reason = string.format(
                "waiting for gu_sb_index_guard.lua to load (%d/%d frames)",
                guard_wait_frames, GUARD_GRACE_FRAMES)
            return false, guard_state.reason
        end
        guard_state.status = "refused"
        guard_state.reason = "REFUSED: _G.GU_SB_INDEX_GUARD missing after grace window (install gu_sb_index_guard.lua with dry_run=false first)"
        return false, guard_state.reason
    end
    if g.enabled ~= true then
        guard_state.status = "refused"
        guard_state.reason = "REFUSED: gu_sb_index_guard.lua has enabled ~= true"
        return false, guard_state.reason
    end
    if g.dry_run ~= false then
        guard_state.status = "refused"
        guard_state.reason = "REFUSED: gu_sb_index_guard.lua is in dry_run mode (set dry_run=false for live injection)"
        return false, guard_state.reason
    end
    if g.gave_up == true then
        guard_state.status = "refused"
        guard_state.reason = string.format(
            "REFUSED: gu_sb_index_guard.lua gave up (%s/%s hooked, missing=%s, hook_errors=%s)",
            tostring(g.installed), tostring(g.total), tostring(g.missing), tostring(g.hook_errors))
        return false, guard_state.reason
    end
    guard_state.status = "waiting"
    guard_state.reason = string.format(
        "waiting for gu_sb_index_guard.lua hooks (%s/%s hooked, missing=%s, hook_errors=%s)",
        tostring(g.installed), tostring(g.total), tostring(g.missing), tostring(g.hook_errors))
    return false, guard_state.reason
end

local function is_live_mutation_allowed()
    return ENTITIES_ERROR == nil and CONFIG.enabled == true and CONFIG.dry_run == false and is_save_guard_armed()
end

local function type_name(td)
    if td == nil then return nil end
    return safe(function() return td:get_full_name() end)
end

local function obj_type(obj)
    if obj == nil or type(obj) ~= "userdata" then return nil end
    return type_name(safe(function() return obj:get_type_definition() end))
end

local function num(v)
    if type(v) == "number" then return v end
    if type(v) == "userdata" then
        local n = safe(function() return v:get_field("value__") end)
        if type(n) == "number" then return n end
        n = safe(function() return sdk.to_int64(v) end)
        if type(n) == "number" then return n end
    end
    if v ~= nil then return tonumber(tostring(v)) end
    return nil
end

-- copy of a sol container into a Lua table (length first, capped indexing; historical offline probe finding)
local function as_list(x)
    if x == nil then return {} end
    if type(x) == "table" then return x end
    local out = {}
    local n = safe(function() return #x end)
    if type(n) ~= "number" then return out end
    if n > 50000 then n = 50000 end
    for i = 1, n do
        local v = safe(function() return x[i] end)
        if v ~= nil then out[#out + 1] = v end
    end
    return out
end

local function get_singleton(name)
    return safe(function() return sdk.get_managed_singleton(name) end)
end

local function is_array(obj)
    local tn = obj_type(obj)
    return tn ~= nil and tn:sub(-2) == "[]"
end

local function arr_size(obj)
    return num(safe(function() return obj:get_size() end))
end

local function list_count(obj)
    return num(safe(function() return obj:call("get_Count") end))
end

local function list_item(obj, i)
    return safe(function() return obj:call("get_Item", i) end)
end

-- instance field names of an object's runtime type and all parent types up to System.Object
local function instance_fields(obj)
    local out = {}
    local td = safe(function() return obj:get_type_definition() end)
    while td ~= nil do
        if type_name(td) == "System.Object" then break end
        for _, f in ipairs(as_list(safe(function() return td:get_fields() end))) do
            if not safe(function() return f:is_static() end) then
                local fname = safe(function() return f:get_name() end)
                if fname then out[#out + 1] = fname end
            end
        end
        td = safe(function() return td:get_parent_type() end)
    end
    return out
end

-- shallow clone: sdk.create_instance(T, true):add_ref_permanent() + copy of every
-- instance field up to System.Object. MemberwiseClone is not used: protected, no precedent [U].
-- Nested object fields are shared with the source row (shallow), as intended by the edit list
-- (clone rows point at em001_00's sub-objects).
local function clone_obj(src)
    if src == nil then return nil, "src nil" end
    local tn = obj_type(src)
    if tn == nil then return nil, "no type" end
    local inst, err = safe(function() return sdk.create_instance(tn, true) end)
    if inst == nil then return nil, "create_instance " .. tostring(err) end
    local pinned, perr = safe(function() return inst:add_ref_permanent() end)
    if pinned == nil then
        logline("clone_obj: add_ref_permanent failed for " .. tostring(tn) .. ": " .. tostring(perr))
        return nil, "add_ref_permanent " .. tostring(perr)
    end
    inst = pinned   -- persists beyond this frame
    local n, bad = 0, 0
    for _, fname in ipairs(instance_fields(src)) do
        local ok = pcall(function() inst:set_field(fname, src:get_field(fname)) end)
        if ok then n = n + 1 else bad = bad + 1 end
    end
    return inst, "create_instance+" .. n .. "fields" .. (bad > 0 and (" " .. bad .. " failed") or "")
end

local function try_set(obj, fields, value)
    for _, f in ipairs(fields) do
        local cur = safe(function() return obj:get_field(f) end)
        if cur ~= nil then
            local ok, err = pcall(function() obj:set_field(f, value) end)
            if ok then return f end
            logline("  set_field " .. f .. " failed: " .. tostring(err))
        end
    end
    return nil
end

local function key_of(row, fields)
    for _, f in ipairs(fields) do
        local v = num(safe(function() return row:get_field(f) end))
        if v ~= nil then return v, f end
    end
    return nil, nil
end

-- ---------------------------------------------------------------- runtime user data (rows 19/21/22)
-- sdk.create_userdata(type, path): same call and path form as the row-25 fallback, which loaded
-- otomo/otomoenemyexpuserdata.user live [C per task]. Loaded once per session, kept with add_ref_permanent.
local UD_CACHE = {}
local function load_ud(tn, path)
    local key = tn .. "|" .. path
    if UD_CACHE[key] ~= nil then return UD_CACHE[key], "cached" end
    local u, err = safe(function() return sdk.create_userdata(tn, path) end)
    if u == nil then return nil, "create_userdata nil " .. tostring(err) end
    local got = obj_type(u)
    if got ~= tn then return nil, "create_userdata type " .. tostring(got) .. " != " .. tn end
    local pinned, perr = safe(function() return u:add_ref_permanent() end)
    if pinned == nil then
        logline("load_ud: add_ref_permanent failed for " .. tostring(tn) .. " (" .. tostring(path) .. "): " .. tostring(perr))
        return nil, "add_ref_permanent " .. tostring(perr)
    end
    u = pinned
    UD_CACHE[key] = u
    return u, "loaded"
end

-- ---------------------------------------------------------------- step 1: EnemyConvertIndex
-- Exact collection type (rszmhrise.json:2238564):
local CONVERT_DICT_T = "System.Collections.Generic.Dictionary`2<snow.enemy.EnemyDef.EmTypes,snow.enemy.EnemyDef.EnemyTypeIndex>"
-- Holder resolution (historical offline probe method): statics of
-- EnemyDef/EnemyManager and instance fields of EnemyManager; the value's runtime type must equal CONVERT_DICT_T.
local function find_convert_dict(mgr)
    for _, tn in ipairs({ "snow.enemy.EnemyDef", "snow.enemy.EnemyManager" }) do
        local td = safe(function() return sdk.find_type_definition(tn) end)
        for _, f in ipairs(as_list(td and safe(function() return td:get_fields() end))) do
            local fname = safe(function() return f:get_name() end)
            local v
            if safe(function() return f:is_static() end) then
                v = safe(function() return f:get_data(nil) end)
            elseif tn == "snow.enemy.EnemyManager" and fname then
                v = safe(function() return mgr:get_field(fname) end)
            end
            if type(v) == "userdata" and obj_type(v) == CONVERT_DICT_T then
                return v, tn .. "." .. tostring(fname)
            end
        end
    end
    return nil, nil
end

local function convert(mgr, emtype)
    return num(safe(function() return mgr:call("convertEnemyTypeIndex", emtype) end))
end

local function step1_one(mgr, dict, e)
    if safe(function() return dict:call("ContainsKey", e.emtype) end) == true then
        local r = convert(mgr, e.emtype)
        logline("  skip: key " .. e.emtype .. " present, convert -> " .. tostring(r))
        return r == e.index
    end
    if CONFIG.dry_run then
        logline("  DRY would Add(" .. e.emtype .. ", " .. e.index .. ")")
        return true
    end
    -- Dictionary`2.Add(TKey, TValue); fallback indexer set_Item(TKey, TValue)
    local ok, err = pcall(function() dict:call("Add", e.emtype, e.index) end)
    local how = "Add"
    if not ok then
        logline("  Add failed: " .. tostring(err) .. "; trying set_Item")
        ok, err = pcall(function() dict:call("set_Item", e.emtype, e.index) end)
        how = "set_Item"
    end
    if not ok then logline("  FAIL " .. how .. ": " .. tostring(err)); return false end
    local r = convert(mgr, e.emtype)
    logline("  " .. how .. " ok; convertEnemyTypeIndex(" .. e.emtype .. ") = " .. tostring(r))
    return r == e.index
end

local function step1(mgr)
    logline("step1 EnemyConvertIndex")
    local dict, where = find_convert_dict(mgr)
    if dict == nil then logline("  FAIL " .. CONVERT_DICT_T .. " not found"); return false end
    logline("  dict " .. where .. " type=" .. tostring(obj_type(dict)) .. " count=" .. tostring(list_count(dict)))
    for _, e in ipairs(ENTITIES) do
        if not step1_one(mgr, dict, e) then return false end
    end
    return true
end

-- ---------------------------------------------------------------- holders
-- EnemyManager fields are [C] (rszmhrise.json:2656640-2657113, snow.enemy.EnemyManager).
-- Owners of the user-data assets of rows 25/43/46 [C] (rszmhrise.json field "original_type"):
--   snow.otomo.OtomoEnemyExpAllData            <- snow.otomo.OtomoManagerUserData._ExpParam      (json:1080105, owner :1080166)
--   snow.data.MonsterLotTableUserData (LR/MR)  <- snow.data.LotDataManager._MonsterLotTableData / _MonsterLotTableDataMR
--                                                                                               (json:1622684/1622693, owner :1622718)
--   snow.data.monsterList.MonsterListBossData  <- snow.gui.GuiMonsterList._MonsterBossData       (json:1848032, owner :1848084)
-- No rszmhrise field has type snow.otomo.OtomoManagerUserData, so who holds it at runtime is [U]
-- (searched by walk from snow.otomo.OtomoManager). snow.gui.GuiMonsterList is a GUI behaviour (hunter
-- notes); whether it exists in town before the notes are opened is [U] -> component search, then fallback.
local WALK_ROOTS = { "snow.enemy.EnemyManager", "snow.gui.GuiManager", "snow.data.DataManager",
    "snow.data.EnemyDataManager", "snow.otomo.OtomoManager", "snow.data.OtomoDataManager",
    "snow.QuestManager", "snow.progress.ProgressManager", "snow.ai.ServantManager",
    "snow.data.LotDataManager" }

-- roots: optional per-row singleton list searched first (own budget), so a large GuiManager subtree
-- cannot exhaust the budget before the likely owner is reached
local function walk_find(field, want_type, want_count, roots)
    local budget, seen, queue = CONFIG.walk_budget, {}, {}
    for _, r in ipairs(roots or WALK_ROOTS) do
        local s = get_singleton(r)
        if s then queue[#queue + 1] = { obj = s, path = r, depth = 0 } end
    end
    local qi = 1
    while qi <= #queue and budget > 0 do
        local e = queue[qi]; qi = qi + 1; budget = budget - 1
        local addr = safe(function() return e.obj:get_address() end) or tostring(e.obj)
        if not seen[addr] then
            seen[addr] = true
            local tn = obj_type(e.obj) or ""
            local v = (want_type == nil or tn == want_type) and safe(function() return e.obj:get_field(field) end) or nil
            if type(v) == "userdata" then
                local n = is_array(v) and arr_size(v) or list_count(v)
                if want_count == nil or (n and n >= want_count and n <= want_count + #ENTITIES) then
                    return e.obj, e.path .. " <" .. tn .. ">"
                end
                logline("  walk: " .. e.path .. " <" .. tn .. "> " .. field .. " count=" .. tostring(n) .. " != " .. tostring(want_count) .. ", skipped")
            end
            if e.depth < 3 then
                -- fields of the runtime type and all parents (singletons derive from SnowSingletonBehaviorRoot`1)
                for _, fname in ipairs(instance_fields(e.obj)) do
                    local c = safe(function() return e.obj:get_field(fname) end)
                    if type(c) == "userdata" and not is_array(c) then
                        queue[#queue + 1] = { obj = c, path = e.path .. "." .. fname, depth = e.depth + 1 }
                    end
                end
            end
        end
    end
    if budget <= 0 then logline("  walk: budget " .. CONFIG.walk_budget .. " exhausted (" .. #queue .. " queued)") end
    return nil, nil
end

-- follow a field chain from a root object; returns the object or nil + where it broke
local function follow(root, rootname, chain)
    local cur, where = root, rootname
    for _, f in ipairs(chain) do
        local nxt = safe(function() return cur:get_field(f) end)
        if nxt == nil then return nil, where .. "." .. f .. " nil" end
        cur, where = nxt, where .. "." .. f
    end
    return cur, where
end

-- first scene component of type tn: via.SceneManager:get_CurrentScene():findComponents(System.Type) [U: no
-- precedent in this repo; common REFramework idiom]
local function find_component(tn)
    local sm = safe(function() return sdk.get_native_singleton("via.SceneManager") end)
    local smt = safe(function() return sdk.find_type_definition("via.SceneManager") end)
    if sm == nil or smt == nil then return nil end
    local scene = safe(function() return sdk.call_native_func(sm, smt, "get_CurrentScene()") end)
    local rt = safe(function() return sdk.typeof(tn) end)
    if scene == nil or rt == nil then return nil end
    local arr = safe(function() return scene:call("findComponents(System.Type)", rt) end)
    if arr == nil then return nil end
    local n = arr_size(arr) or 0
    if n < 1 then return nil end
    return safe(function() return arr:get_element(0) end) or safe(function() return arr[0] end)
end

-- the field's collection must match the expected count (n or n+1 after injection)
local function count_ok(holder, t)
    if t.count == nil then return true end
    local v = safe(function() return holder:get_field(t.field) end)
    if v == nil then return false end
    local n = is_array(v) and arr_size(v) or list_count(v)
    return n ~= nil and n >= t.count and n <= t.count + #ENTITIES
end

-- returns holder, where, route ("mgr" | "path" | "component" | "walk" | "userdata")
local function resolve_holder(mgr, t)
    if t.on_mgr then
        local h = safe(function() return mgr:get_field(t.on_mgr) end)
        return h, "EnemyManager." .. t.on_mgr, "mgr"
    end
    if t.root == "mgr" then return mgr, "EnemyManager", "mgr" end
    for _, p in ipairs(t.paths or {}) do
        local s = get_singleton(p[1])
        if s ~= nil then
            local h, where = follow(s, p[1], p[2])
            if h ~= nil and obj_type(h) == t.type and count_ok(h, t) then return h, where, "path" end
            logline("  path miss: " .. tostring(where))
        else
            logline("  path miss: singleton " .. p[1] .. " nil")
        end
    end
    if t.component then
        local c = find_component(t.component[1])
        if c ~= nil then
            local h, where = follow(c, "component " .. t.component[1], t.component[2])
            if h ~= nil and obj_type(h) == t.type and count_ok(h, t) then return h, where, "component" end
            logline("  component miss: " .. tostring(where))
        else
            logline("  component miss: no " .. t.component[1] .. " in current scene")
        end
    end
    local h, where
    if t.roots then h, where = walk_find(t.field, t.type, t.count, t.roots) end
    if h == nil then h, where = walk_find(t.field, t.type, t.count) end
    if h ~= nil then return h, where, "walk" end
    for _, up in ipairs(t.user or {}) do
        local u, err = safe(function() return sdk.create_userdata(t.type, up) end)
        -- type match is enough here: grow_table logs the count and checks length/key itself; a count gap
        -- (e.g. 67 = base pak rows vs 78 patch rows) is logged so the loaded asset version is visible
        if u ~= nil and obj_type(u) == t.type then
            if not count_ok(u, t) then
                local v = safe(function() return u:get_field(t.field) end)
                logline("  userdata count mismatch: " .. up .. " " .. t.field .. " count=" ..
                    tostring(v and (is_array(v) and arr_size(v) or list_count(v))) .. " (want " .. tostring(t.count) .. ")")
            end
            local pinned, perr = safe(function() return u:add_ref_permanent() end)
            if pinned == nil then
                logline("  userdata add_ref_permanent failed: " .. up .. " " .. tostring(perr))
            else
                u = pinned
                logline("  route=userdata: sdk.create_userdata(" .. t.type .. ", " .. up .. ") -- fresh instance, not the game's object [I]")
                return u, "create_userdata " .. up, "userdata"
            end
        end
        local cnt = "-"
        if u ~= nil then
            local v = safe(function() return u:get_field(t.field) end)
            cnt = tostring(v and (is_array(v) and arr_size(v) or list_count(v)))
        end
        logline("  userdata miss: " .. up .. " -> " .. tostring(u and obj_type(u) or err) .. " " .. t.field .. " count=" .. cnt .. " (want " .. tostring(t.count) .. ")")
    end
    return nil, nil, nil
end

-- ---------------------------------------------------------------- tables (edit-list rows)
-- key = row key field(s); src = source key value (nil = positional slot convert(1)); new = new key.
-- elem = element type of the collection field, arr = true for T[] (step 2) / false for List`1<T> (step 3),
-- both from rszmhrise.json (line cited per row). len = expected current length for positional rows.
-- paths = { {singleton, {field chain to holder}} }, component = {component type, {field chain}},
-- user = .user asset paths for the sdk.create_userdata fallback (natives/stm/ prefix and .2 suffix
-- dropped, as resource paths are given to REFramework).
-- ud = runtime user data for the new slot/row (CONFIG.runtime_user): type = asset root type, path = CONFIG key;
--   self = true: the loaded object itself is the new element, ud.set = {field, value} pairs set on it;
--   field = name of the clone's UserData field that receives the loaded object.
-- new = "emtype" | "index": which entity value the clone's key gets (EmTypes or EnemyTypeIndex); the source row
-- is the one keyed by the entity's src_emtype (or its EnemyTypeIndex convert(src_emtype)). ud.set values given
-- as "index" are replaced by the entity's index.
local E, I = "emtype", "index"
local TABLES = {
    -- json:2656926 snow.enemy.EnemyBossInitSetData[] on EnemyManager; element fields json:142151-142222
    -- (_EnemyType = snow.enemy.EnemyDef.EnemyTypeIndex json:142211-142213)
    { row = 19, name = "_EnemyBossInitLotData", root = "mgr", field = "_EnemyBossInitLotData", positional = true, len = 116,
      arr = true, elem = "snow.enemy.EnemyBossInitSetData",
      ud = { type = "snow.enemy.EnemyBossInitSetData", path = "user_boss_init", self = true, set = { { "_EnemyType", I } } } },
    -- json:2656656 via.Prefab[] on EnemyManager
    { row = 20, name = "_enemyPrefab", root = "mgr", field = "_enemyPrefab", positional = true, len = 116,
      arr = true, elem = "via.Prefab", prefab = true },
    -- json:2520981 / 2520999 List`1 on snow.gui.MonsterListParam
    -- MeatInfo json:1145350-1145370: enemyType (EmTypes, :1145354), meatData (UserData snow.enemy.EnemyMeatData, :1145363-1145365)
    { row = 21, name = "MonsterListParam._MeatInfo", field = "_MeatInfo", type = "snow.gui.MonsterListParam", count = 79, key = { "enemyType" }, new = E,
      arr = false, elem = "snow.gui.MonsterListParam.MeatInfo",
      ud = { type = "snow.enemy.EnemyMeatData", path = "user_meat", field = "meatData" } },
    -- ConditionInfo json:1854706-1854726: enemyType (EmTypes, :1854710), conditionData (UserData
    -- snow.enemy.EnemyConditionDamageData, :1854719-1854721)
    { row = 22, name = "MonsterListParam._ConditionInfo", field = "_ConditionInfo", type = "snow.gui.MonsterListParam", count = 79, key = { "enemyType" }, new = E,
      arr = false, elem = "snow.gui.MonsterListParam.ConditionInfo",
      ud = { type = "snow.enemy.EnemyConditionDamageData", path = "user_condition", field = "conditionData" } },
    -- json:1483247 snow.otomo.OtomoExpData[] (owner json:1483254); held by OtomoManagerUserData._ExpParam (json:1080105);
    -- OtomoManagerUserData's own holder is [U] -> walk (from snow.otomo.OtomoManager), then fallback
    { row = 25, name = "OtomoEnemyExpAllData._Data", field = "_Data", type = "snow.otomo.OtomoEnemyExpAllData", count = 116, positional = true, len = 116,
      arr = true, elem = "snow.otomo.OtomoExpData",
      roots = { "snow.otomo.OtomoManager", "snow.data.OtomoDataManager" },
      user = { "otomo/otomoenemyexpuserdata.user" } },
    -- json:450793 snow.ai.ServantBossEmPartsGroupData.PartsGroupInfo[] (owner json:450800)
    { row = 26, name = "ServantBossEmPartsGroupData._PartsGroupList", field = "_PartsGroupList", type = "snow.ai.ServantBossEmPartsGroupData", count = 116, key = { "_EnemyType" }, new = E,
      arr = true, elem = "snow.ai.ServantBossEmPartsGroupData.PartsGroupInfo" },
    -- json:2656683 EnemyManager._RankData; list json:2495894
    { row = 31, name = "_RankData._RankInfoList", on_mgr = "_RankData", field = "_RankInfoList", key = { "_EmType" }, new = E,
      arr = false, elem = "snow.enemy.EnemyRankData.RankInfo" },
    -- json:2656728 EnemyManager._friendSystemUserData; list json:1710034
    { row = 32, name = "_friendSystemUserData._FriendBase", on_mgr = "_friendSystemUserData", field = "_FriendBase", key = { "_MyType" }, new = E,
      arr = false, elem = "snow.enemy.EnemyFriendData.FriendInfo" },
    -- json:2656944 EnemyManager._OtomoPositionOffsetData; list json:2793994
    { row = 33, name = "_OtomoPositionOffsetData.PositionOffsetList", on_mgr = "_OtomoPositionOffsetData", field = "PositionOffsetList", key = { "EmTypes", "_EmTypes" }, new = E,
      arr = false, elem = "snow.enemy.SystemOtomoPositionOffsetData.OtomoPositionOffsetData" },
    -- json:2656989 / 1394094
    { row = 34, name = "_WeakConditionData._WeakConditionList", on_mgr = "_WeakConditionData", field = "_WeakConditionList", key = { "_EmType" }, new = E,
      arr = false, elem = "snow.enemy.EnemyCommonWeakConditionData.WeakConditionData" },
    -- json:2656692 / 1567570
    { row = 35, name = "_DragonSpeciesData._EmSpeciesList", on_mgr = "_DragonSpeciesData", field = "_EmSpeciesList", key = { "_EmType" }, new = E,
      arr = false, elem = "snow.enemy.SystemEnemyDragonSpeciesData.EmSpeciesData" },
    -- json:2657007 / 1955379
    { row = 36, name = "_SizeListData._SizeInfoList", on_mgr = "_SizeListData", field = "_SizeInfoList", key = { "_EmType" }, new = E,
      arr = false, elem = "snow.enemy.SystemEnemySizeListData.SizeInfo" },
    -- json:2657079 / 121308
    { row = 37, name = "_UseMemoryData._MemoryUseList", on_mgr = "_UseMemoryData", field = "_MemoryUseList", key = { "_EmType" }, new = E,
      arr = false, elem = "snow.enemy.SystemEnemyMemoryUseData.EnemyMemoryUseData" },
    -- json:2516371 List`1<snow.data.monsterList.BossMonsterData> (owner json:2516376); held by
    -- snow.gui.GuiMonsterList._MonsterBossData (json:1848032; _MonsterBossData_TRIAL json:1848050 is the trial copy)
    { row = 43, name = "monsterlistbossdata_mr._DataList", field = "_DataList", type = "snow.data.monsterList.MonsterListBossData", count = 78, key = { "_EmType" }, new = E,
      arr = false, elem = "snow.data.monsterList.BossMonsterData",
      component = { "snow.gui.GuiMonsterList", { "_MonsterBossData" } },
      roots = { "snow.gui.GuiManager", "snow.data.DataManager" },
      user = { "data/define/common/hunternote/monsterlistbossdata_mr.user" } },
    -- json:78460 snow.data.MonsterLotTableUserData.Param[] (owner json:78467); LR (133) and MR (115) share the type;
    -- held by snow.data.LotDataManager._MonsterLotTableData / _MonsterLotTableDataMR (json:1622684 / 1622693)
    { row = 45, name = "monsterlottabledata._Param", field = "_Param", type = "snow.data.MonsterLotTableUserData", count = 133, key = { "_EmTypes" }, new = E, all = true, optional = true,
      arr = true, elem = "snow.data.MonsterLotTableUserData.Param",
      paths = { { "snow.data.LotDataManager", { "_MonsterLotTableData" } } },
      user = { "data/system/rewardsystem/lottable/monsterlottabledata.user" } },
    { row = 46, name = "monsterlottabledata_mr._Param", field = "_Param", type = "snow.data.MonsterLotTableUserData", count = 115, key = { "_EmTypes" }, new = E, all = true, deep = true,
      arr = true, elem = "snow.data.MonsterLotTableUserData.Param",
      paths = { { "snow.data.LotDataManager", { "_MonsterLotTableDataMR" } } },
      user = { "data/system/rewardsystem/lottable/monsterlottabledata_mr.user" } },
    -- json:2407141 snow.progress.EnemyMasterRankPointTable.EmMRPoint[] (owner json:2407148)
    { row = 48, name = "enemymasterrankpointtable.emPoints", field = "emPoints", type = "snow.progress.EnemyMasterRankPointTable", count = 72, key = { "_EnemyTypeIndex" }, new = I,
      arr = true, elem = "snow.progress.EnemyMasterRankPointTable.EmMRPoint" },
    -- json:2754569 snow.progress.EnemyHunterRankPointTable.EmHRPoint[]
    { row = 49, name = "enemyhunterrankpointtable.emHRPoints", field = "emHRPoints", type = "snow.progress.EnemyHunterRankPointTable", count = 43, key = { "_EnemyTypeIndex" }, new = I, optional = true,
      arr = true, elem = "snow.progress.EnemyHunterRankPointTable.EmHRPoint" },
}
CONFIG.include_optional = false   -- rows 45, 49 (LR/HR only); rows 38/47/52/54/55 are not implemented (optional, skipped by design)

-- read all elements of a List`1 or array as a Lua table (0-based index kept in .i)
local function elements(coll)
    local out = {}
    if is_array(coll) then
        local n = arr_size(coll) or 0
        for i = 0, n - 1 do
            local v = safe(function() return coll:get_element(i) end)   -- [C] gu_port_verify_dump.lua:372
            if v == nil then v = safe(function() return coll[i] end) end
            if v == nil then v = safe(function() return coll:call("GetValue(System.Int32)", i) end) end
            if v == nil then v = safe(function() return coll:call("Get", i) end) end
            out[#out + 1] = { i = i, v = v }
        end
    else
        local n = list_count(coll) or 0
        for i = 0, n - 1 do out[#out + 1] = { i = i, v = list_item(coll, i) } end
    end
    return out
end

-- managed array element set: arr[i] = v, fallback arr:call("Set", i, v)
local function arr_set(arr, i, v)
    local ok, err = pcall(function() arr[i] = v end)
    if ok then return true end
    local ok2, err2 = pcall(function() arr:call("Set", i, v) end)
    if ok2 then return true end
    return false, tostring(err) .. " / Set: " .. tostring(err2)
end

-- new managed array of elem type T, length n: sdk.create_managed_array(sdk.typeof(T), n):add_ref_permanent()
local function new_array(elem, n)
    local rt, e0 = safe(function() return sdk.typeof(elem) end)
    if rt == nil then return nil, "sdk.typeof(" .. elem .. ") nil " .. tostring(e0) end
    local na, e1 = safe(function() return sdk.create_managed_array(rt, n) end)
    if na == nil then return nil, "create_managed_array " .. tostring(e1) end
    local pinned, perr = safe(function() return na:add_ref_permanent() end)
    if pinned == nil then
        logline("new_array: add_ref_permanent failed for " .. tostring(elem) .. "[" .. tostring(n) .. "]: " .. tostring(perr))
        return nil, "add_ref_permanent " .. tostring(perr)
    end
    return pinned, nil
end

-- deep clone for rows whose nested fields are primitive arrays (row 46: 23 U32/S32/enum arrays; GlmRow46Crash
-- Q2 [C]). Shallow clones share those arrays with the EmType 1 row; vanilla rows each own theirs. Live
-- 2026-10-29: growing row 46 with a shallow clone crashed at +0x1AC44B9 (r15 = 0x301 = 769).
local function deep_clone_obj(src)
    if src == nil then return nil, "src nil" end
    local tn = obj_type(src)
    if tn == nil then return nil, "no type" end
    local inst, err = safe(function() return sdk.create_instance(tn, true) end)
    if inst == nil then return nil, "create_instance " .. tostring(err) end
    local pinned, perr = safe(function() return inst:add_ref_permanent() end)
    if pinned == nil then
        logline("deep_clone_obj: add_ref_permanent failed for " .. tostring(tn) .. ": " .. tostring(perr))
        return nil, "add_ref_permanent " .. tostring(perr)
    end
    inst = pinned
    local n, bad, arrays = 0, 0, 0
    for _, fname in ipairs(instance_fields(src)) do
        local v = safe(function() return src:get_field(fname) end)
        if type(v) == "userdata" and is_array(v) then
            local etn = obj_type(v)
            local elem = etn:sub(1, #etn - 2)
            local n2 = arr_size(v) or 0
            local na, e1 = new_array(elem, n2)
            local okall = na ~= nil
            for i = 0, n2 - 1 do
                if not okall then break end
                local ev = safe(function() return v:get_element(i) end)
                if ev == nil then ev = safe(function() return v[i] end) end
                local ok = pcall(function() na[i] = ev end)
                if not ok then ok = pcall(function() na:call("Set", i, ev) end) end
                okall = ok
            end
            if okall and pcall(function() inst:set_field(fname, na) end) then
                n = n + 1; arrays = arrays + 1
            else
                bad = bad + 1
                logline("  deep clone: " .. fname .. " (" .. tostring(etn) .. ") failed " .. tostring(e1))
            end
        else
            if pcall(function() inst:set_field(fname, v) end) then n = n + 1 else bad = bad + 1 end
        end
    end
    if bad > 0 then return nil, "deep clone: " .. bad .. " field(s) failed" end
    return inst, "deep create_instance+" .. n .. " (" .. arrays .. " arrays)"
end

-- source rows of one table for one entity: positional = slot convert(src_emtype); keyed = rows whose key equals
-- src_emtype (new = E) or convert(src_emtype) (new = I)
local function make_rows(mgr, t, els, ent)
    local srcs = {}
    local si = convert(mgr, ent.src_emtype)
    if t.positional then
        if si == nil then return nil, "convertEnemyTypeIndex(" .. ent.src_emtype .. ") nil" end
        local hit = false
        for _, e in ipairs(els) do if e.i == si then srcs[1] = e.v; hit = true end end
        if srcs[1] == nil then
            local nn = 0
            for _, e in ipairs(els) do if e.v == nil then nn = nn + 1 end end
            return nil, "source slot " .. tostring(si) .. (hit and " is nil" or " out of range") .. "; nil elements " .. nn .. "/" .. #els
        end
    else
        local want = (t.new == I) and si or ent.src_emtype
        for _, e in ipairs(els) do
            if e.v ~= nil and key_of(e.v, t.key) == want then
                srcs[#srcs + 1] = e.v
                if not t.all then break end
            end
        end
    end
    if #srcs == 0 then return nil, "source row not found" end
    return srcs, nil
end

local function present(t, els, ent)
    if t.positional then return #els >= ent.index + 1 end
    for _, e in ipairs(els) do
        if e.v ~= nil and key_of(e.v, t.key) == ent[t.new] then return true end
    end
    return false
end

-- runtime user data of a row (t.ud) for one entity, or nil when the row has none / CONFIG.runtime_user is off
local function row_ud(t, ent)
    if not (CONFIG.runtime_user and t.ud) then return nil, nil end
    local path = ent[t.ud.path]
    local u, how = load_ud(t.ud.type, path)
    if u == nil then return nil, "runtime user " .. path .. ": " .. tostring(how) end
    logline("  ud " .. how .. ": sdk.create_userdata(" .. t.ud.type .. ", " .. path .. ") type=" .. tostring(obj_type(u)))
    return u, nil
end

local function ud_value(v, ent) return (v == I or v == E) and ent[v] or v end

-- dry run: what the runtime user data would change (nothing is written)
local function log_ud_plan(t, src, u, ent)
    if t.ud.self then
        logline("  DRY would put loaded " .. t.ud.type .. " (not a clone of slot convert(" .. ent.src_emtype .. ") " .. tostring(obj_type(src)) .. ") into new slot")
        for _, kv in ipairs(t.ud.set or {}) do
            local cur = safe(function() return u:get_field(kv[1]) end)
            logline("  DRY would set loaded." .. kv[1] .. ": " .. tostring(cur) .. " -> " .. tostring(ud_value(kv[2], ent)))
        end
    else
        local cur = safe(function() return src:get_field(t.ud.field) end)
        logline("  DRY would set clone." .. t.ud.field .. ": src " .. tostring(obj_type(cur)) .. " -> loaded " .. tostring(obj_type(u)))
    end
end

-- via.Prefab is native (not a managed snow.* row): a fresh via.Prefab with set_Path(entity prefab_path); live
-- 2026-10-29 08:0x the 769 boss rendered em001_03.mesh from it (set_Path name from the original script).
-- u = runtime user data (row_ud): self rows return u itself (fields from ud.set applied), others set ud.field on the clone.
local function finish_clone(t, src, u, ent)
    if t.prefab then
        local c, err = safe(function() return sdk.create_instance("via.Prefab", true) end)
        if c == nil then return nil, "create_instance via.Prefab " .. tostring(err) end
        local pinned, perr = safe(function() return c:add_ref_permanent() end)
        if pinned == nil then
            logline("finish_clone: add_ref_permanent failed for via.Prefab: " .. tostring(perr))
            return nil, "add_ref_permanent via.Prefab " .. tostring(perr)
        end
        c = pinned
        local ok, e2 = pcall(function() c:call("set_Path", ent.prefab_path) end)
        if not ok then return nil, "set_Path " .. tostring(e2) end
        return c, "new via.Prefab path=" .. ent.prefab_path
    end
    if u ~= nil and t.ud.self then
        local how = "loaded " .. t.ud.type
        for _, kv in ipairs(t.ud.set or {}) do
            local val = ud_value(kv[2], ent)
            local ok, e2 = pcall(function() u:set_field(kv[1], val) end)
            if not ok then return nil, "set loaded." .. kv[1] .. ": " .. tostring(e2) end
            how = how .. " " .. kv[1] .. "=" .. tostring(num(safe(function() return u:get_field(kv[1]) end)))
        end
        return u, how
    end
    local c, how
    if t.deep then c, how = deep_clone_obj(src) else c, how = clone_obj(src) end
    if c == nil then return nil, how end
    if t.key then
        local f = try_set(c, t.key, ent[t.new])
        if f == nil then return nil, "key field not settable" end
        how = how .. " " .. f .. "=" .. ent[t.new]
    end
    -- per-entity overrides from entities.json: "overrides": { "<row number>": { "<field>": <number> } }
    -- (2026-10-29: 769 Dreadqueen _BaseSize in row 36 SizeInfo; RE20Size: Rise variant types on one mesh differ in
    -- drawn size by their _BaseSize ratio [B], GU em001_04 = 1.2426 x em001_00 [C] -> 1754.37 x 1.24263 = 2180.00)
    local ov = ent.overrides and ent.overrides[tostring(t.row)]
    if ov then
        for f, v in pairs(ov) do
            local before = safe(function() return c:get_field(f) end)
            local ok, e2 = pcall(function() c:set_field(f, v) end)
            if not ok then return nil, "override " .. f .. ": " .. tostring(e2) end
            how = how .. string.format(" %s %s->%s", f, tostring(before), tostring(safe(function() return c:get_field(f) end)))
        end
    end
    if u ~= nil then
        local ok, e2 = pcall(function() c:set_field(t.ud.field, u) end)
        if not ok then return nil, "set " .. t.ud.field .. ": " .. tostring(e2) end
        local back = safe(function() return c:get_field(t.ud.field) end)
        how = how .. " " .. t.ud.field .. "=" .. tostring(obj_type(back))
    end
    return c, how
end

-- step 2: T[] -> new T[n+k], copy, append, set_field on holder
local function grow_array(holder, t, els, clones)
    local na, err = new_array(t.elem, #els + #clones)
    if na == nil then return false, err end
    for _, e in ipairs(els) do
        local ok, e3 = arr_set(na, e.i, e.v)
        if not ok then return false, "copy [" .. e.i .. "]: " .. tostring(e3) end
    end
    for k, c in ipairs(clones) do
        local ok, e3 = arr_set(na, #els + k - 1, c)
        if not ok then return false, "set new slot: " .. tostring(e3) end
    end
    local ok, e4 = pcall(function() holder:set_field(t.field, na) end)
    if not ok then return false, "set_field: " .. tostring(e4) end
    return true, nil
end

-- step 3: List`1<T>.Add(T)
local function grow_list(coll, clones)
    for _, c in ipairs(clones) do
        local ok, e3 = pcall(function() coll:call("Add", c) end)
        if not ok then return false, "List.Add: " .. tostring(e3) end
    end
    return true, nil
end

local function grow_table(mgr, t)
    if t.optional and not CONFIG.include_optional then logline("row " .. t.row .. " " .. t.name .. ": skip optional"); return true end
    local holder, where, route = resolve_holder(mgr, t)
    if holder == nil then logline("row " .. t.row .. " " .. t.name .. ": FAIL holder not found"); return false end
    local coll = safe(function() return holder:get_field(t.field) end)
    if coll == nil then logline("row " .. t.row .. " " .. t.name .. ": FAIL field nil on " .. where); return false end
    local ctype = obj_type(coll)
    local want = t.arr and (t.elem .. "[]") or ("System.Collections.Generic.List`1<" .. t.elem .. ">")
    local els = elements(coll)
    logline(string.format("row %d %s @ %s route=%s: %s count=%d", t.row, t.name, where, tostring(route), tostring(ctype), #els))
    if ctype ~= want then logline("  FAIL collection type " .. tostring(ctype) .. " != " .. want); return false end
    -- entities not yet in this table, in index order; a positional array must already hold exactly the slots of
    -- the entities before them (old_len + present), so each new slot lands at its entity's index
    local todo = {}
    for _, ent in ipairs(ENTITIES) do
        if present(t, els, ent) then logline("  entity " .. ent.dst .. ": already injected")
        else todo[#todo + 1] = ent end
    end
    if #todo == 0 then return true end
    if t.positional and #els ~= todo[1].index then
        logline("  FAIL length " .. #els .. " != " .. todo[1].index .. " (first missing entity " .. todo[1].dst .. ")"); return false
    end
    if route == "userdata" and not CONFIG.allow_fallback_write and not CONFIG.dry_run then
        logline("  FAIL route=userdata (fresh instance, not used by the game [I]); set CONFIG.allow_fallback_write to write anyway")
        return false
    end
    local clones = {}
    for _, ent in ipairs(todo) do
        local srcs, err = make_rows(mgr, t, els, ent)
        if srcs == nil then logline("  FAIL " .. ent.dst .. ": " .. err); return false end
        -- loaded in dry run too: the asset type check is the point of the dry run (sdk.create_userdata only reads)
        local u, uerr = row_ud(t, ent)
        if uerr ~= nil then logline("  FAIL " .. ent.dst .. ": " .. uerr); return false end
        if CONFIG.dry_run then
            local s1 = srcs[1]
            local keyinfo = "-"
            if t.key then
                local kv, kf = key_of(s1, t.key)
                keyinfo = tostring(kf) .. "=" .. tostring(kv)
            end
            local et_ok = safe(function() return sdk.typeof(t.elem) end) and " typeof ok" or " typeof NIL"
            logline(string.format("  DRY %s would %s %d row(s) of src %d -> %s; src type=%s key %s; elem %s%s", ent.dst,
                t.arr and "create_managed_array+copy" or "List.Add", #srcs, ent.src_emtype,
                tostring(t.positional and ent.index or ent[t.new]), tostring(obj_type(s1)), keyinfo, t.elem, et_ok))
            if u ~= nil then log_ud_plan(t, s1, u, ent) end
        else
            for _, s in ipairs(srcs) do
                local c, how = finish_clone(t, s, u, ent)
                if c == nil then logline("  FAIL clone " .. ent.dst .. ": " .. tostring(how)); return false end
                logline("  clone " .. ent.dst .. " " .. how)
                clones[#clones + 1] = c
            end
        end
    end
    if CONFIG.dry_run then
        if route == "userdata" then logline("  NOTE route=userdata: live run would edit a fresh asset instance, not the game's [I]") end
        return true
    end
    local ok, e2
    if t.arr then ok, e2 = grow_array(holder, t, els, clones) else ok, e2 = grow_list(coll, clones) end
    if not ok then logline("  FAIL " .. tostring(e2)); return false end
    local after = safe(function() return holder:get_field(t.field) end)
    local n2 = after and (t.arr and arr_size(after) or list_count(after))
    logline("  done; re-read count = " .. tostring(n2))
    return n2 == #els + #clones
end

-- step 4: positional EnemyTypeIndex arrays that the TABLES rows do not cover. The row-46 crash read
-- LotDataManager.EnemyTargetRewardTableList[116] (disasm +0x1AC44B9), the 406->769 quest crash read another
-- per-index array [singleton+0x200][116] (+0x27270DF). Each array grows from old_len to NEW_LEN; slot ent.index
-- takes element [convertEnemyTypeIndex(ent.src_emtype)] (em001_00 = 0, live 03:44).
-- TABLES rows whose growth must wait for the LotDataManager lists (see run_all step 2)
local ETI_DEFER = { [45] = true, [46] = true }
local ETI_ARRAYS = {
    { singleton = "snow.data.LotDataManager", field = "<EnemyTargetRewardTableList>k__BackingField" },
    { singleton = "snow.data.LotDataManager", field = "<EnemyHagiRewardTableList>k__BackingField" },
    { singleton = "snow.data.LotDataManager", field = "<EnemyPartsBreakRewawrdTableList>k__BackingField" },
    { singleton = "snow.data.LotDataManager", field = "<EnemyCaptureRewardTableList>k__BackingField" },
    { singleton = "snow.data.LotDataManager", field = "<EnemyOtomoRewardTableList>k__BackingField" },
    { singleton = "snow.UserDictionaryManager", field = "_EnemyExistAllQuest" },
    { singleton = "snow.UserDictionaryManager", field = "_EnemyExistHighQuest" },
    { singleton = "snow.UserDictionaryManager", field = "_EnemyExistArenaQuest" },
    { singleton = "snow.UserDictionaryManager", field = "_EnemyExistMRQuest" },
    -- live 07:19/07:30: crash +0x27270DF in fn +0x2727040(r8 = ETI) reads [[QuestManager+0x200]+0x20+ETI*8] and then
    -- [elem+0x10]/[elem+0x14]. QuestManager (global rva 0xF6EC0F0, gu_off_probe 07:24) +0x200 = _EnemyCountData,
    -- nil in the village and rebuilt at quest start -> watched: grown again whenever its length is back to 116.
    -- Element cloned (not shared) so the new slot keeps its own counters.
    { singleton = "snow.QuestManager", field = "_EnemyCountData", watch = true, clone = true },
}

local function grow_eti_array(spec, mgr)
    local holder = get_singleton(spec.singleton)
    if holder == nil then return false, "no singleton" end
    local a = safe(function() return holder:get_field(spec.field) end)
    if a == nil then return false, "field nil" end
    local n = arr_size(a)
    if n ~= CONFIG.old_len then return n == NEW_LEN, "len " .. tostring(n) .. " (expected " .. CONFIG.old_len .. ")" end
    local etn = obj_type(a)
    local elem = etn:sub(1, #etn - 2)
    if CONFIG.dry_run then return true, "dry: would grow " .. etn .. " " .. n .. " -> " .. NEW_LEN end
    local na, err = new_array(elem, NEW_LEN)
    if na == nil then return false, "new_array " .. tostring(elem) .. ": " .. tostring(err) end
    for i = 0, n - 1 do
        local ok, e3 = arr_set(na, i, safe(function() return a:get_element(i) end))
        if not ok then return false, "copy [" .. i .. "]: " .. tostring(e3) end
    end
    for _, ent in ipairs(ENTITIES) do
        local si = convert(mgr, ent.src_emtype)
        if si == nil then return false, "convertEnemyTypeIndex(" .. ent.src_emtype .. ") nil" end
        local src = safe(function() return a:get_element(si) end)
        if spec.clone then
            local c, why = deep_clone_obj(src)
            if c == nil then return false, "clone [" .. si .. "] for " .. ent.dst .. ": " .. tostring(why) end
            src = c
        end
        local ok, e4 = arr_set(na, ent.index, src)
        if not ok then return false, "set [" .. ent.index .. "]: " .. tostring(e4) end
    end
    local ok2, e5 = pcall(function() holder:set_field(spec.field, na) end)
    if not ok2 then return false, "set_field: " .. tostring(e5) end
    local n2 = arr_size(safe(function() return holder:get_field(spec.field) end))
    return n2 == NEW_LEN, etn .. " " .. n .. " -> " .. tostring(n2)
end

-- step 5: snow.data.OtItemPouch, the buddy item pouch reached as snow.data.DataManager._OtItemPouch,
-- keeps six System.UInt32[116] per-EnemyTypeIndex counters (buddy "bundori" plunder lots [B]). They are runtime
-- fields, not part of the pouch's RSZ layout (rszmhrise.json 44318773: three u32 bundori rates + _HazaiConvertData),
-- and the game writes them without a bounds check: in the full dump of 2026-10-30 06:37 element [116] of the
-- UInt32[116] at 0x1c0565eb720 is the object header of the next array 0x1c0565eb910, which had been incremented by 1;
-- that array is the object the 06:55 save&quit crash released (RIP exe+0x418453F, rsi = 0x1c0565eb910). Each UInt32[]
-- field of the pouch still at the vanilla length is replaced by a NEW_LEN copy (old counters copied, new slots 0);
-- the check repeats every POUCH.period seconds so a rebuilt pouch is grown again. Not a save array: nothing in the
-- save changes shape.
local POUCH = { period = 2.0, last = -1000, missing_logged = false, grown = 0 }
local function grow_pouch()
    local dm = get_singleton("snow.data.DataManager")
    local pouch = dm and safe(function() return dm:get_field("_OtItemPouch") end)
    if pouch == nil then
        if dm ~= nil and not POUCH.missing_logged then POUCH.missing_logged = true; logline("pouch: DataManager._OtItemPouch nil") end
        return
    end
    local td = safe(function() return pouch:get_type_definition() end)
    for _, f in ipairs((td and safe(function() return td:get_fields() end)) or {}) do
        local fname = safe(function() return f:get_name() end)
        local static = safe(function() return f:is_static() end)
        if fname and not static and type_name(safe(function() return f:get_type() end)) == "System.UInt32[]" then
            local a = safe(function() return pouch:get_field(fname) end)
            local n = a and arr_size(a)
            if n == CONFIG.old_len then
                if CONFIG.dry_run then
                    logline(string.format("pouch DRY %s: would grow UInt32[] %d -> %d", fname, n, NEW_LEN))
                else
                    local na, err = new_array("System.UInt32", NEW_LEN)
                    if na == nil then logline("pouch " .. fname .. ": new_array " .. tostring(err)); return end
                    for i = 0, n - 1 do na:write_dword(0x20 + 4 * i, a:read_dword(0x20 + 4 * i)) end
                    for i = n, NEW_LEN - 1 do na:write_dword(0x20 + 4 * i, 0) end
                    local ok, e2 = pcall(function() pouch:set_field(fname, na) end)
                    local n2 = arr_size(safe(function() return pouch:get_field(fname) end))
                    POUCH.grown = POUCH.grown + ((ok and n2 == NEW_LEN) and 1 or 0)
                    logline(string.format("pouch %s: UInt32[] %d -> %s at %.1fs%s", fname, n, tostring(n2), os.clock(),
                        ok and "" or (" set_field " .. tostring(e2))))
                end
                flush_log()
            end
        end
    end
end

-- ---------------------------------------------------------------- driver
local runtime_reset_cbs = {}
local function register_runtime_reset(fn) runtime_reset_cbs[#runtime_reset_cbs + 1] = fn end
local function reset_runtime_caches()
    for _, fn in ipairs(runtime_reset_cbs) do pcall(fn) end
end

local hook_guards = {}
local function make_hook_guard(label, limit)
    local g = { label = label, errs = 0, limit = limit or 5, disabled = false }
    hook_guards[label] = g
    return g
end
local function guarded_call(g, fn)
    if g.disabled then return false, nil end
    local ok, res = pcall(fn)
    if not ok then
        g.errs = g.errs + 1
        logline(string.format("hook error [%s] (%d/%d): %s", g.label, g.errs, g.limit, tostring(res)))
        if g.errs >= g.limit then
            g.disabled = true
            logline(string.format("hook DISABLED [%s] after %d errors", g.label, g.errs))
        end
        flush_log()
        return false, nil
    end
    return true, res
end

local status = { done = false, step1 = nil, tables = {}, runs = 0, em_addr = nil, em_watch_last = 0 }
local prewarm_localized_name_cache
local refresh_client_lang_code
local run_name_cache_frame_tick
local request_name_cache_health_check
local mark_name_cache_dirty

local function run_all()
    if ENTITIES_ERROR ~= nil then
        logline("FAIL-CLOSED " .. ENTITIES_ERROR .. " (CONFIG.enabled forced false; nothing done)")
        CONFIG.enabled = false
        status.done = true
        flush_log()
        return true
    end
    if not CONFIG.enabled then
        status.runs = status.runs + 1
        logline("disabled (CONFIG.enabled=false); nothing done")
        status.done = true; flush_log(); return true
    end
    if not CONFIG.dry_run and not is_save_guard_armed() then
        local _, reason = evaluate_save_guard(false)
        if guard_state.status == "refused" and not guard_state.refusal_logged then
            guard_state.refusal_logged = true
            logline("FAIL-CLOSED " .. tostring(reason))
            flush_log()
        end
        return false
    end
    status.runs = status.runs + 1
    local mgr = get_singleton("snow.enemy.EnemyManager")
    if mgr == nil then return false end
    local names = {}
    for _, e in ipairs(ENTITIES) do names[#names + 1] = string.format("%s=%d@%d<-%d", e.dst, e.emtype, e.index, e.src_emtype) end
    logline(string.format("run %d dry_run=%s runtime_user=%s entities (%s) %s", status.runs, tostring(CONFIG.dry_run),
        tostring(CONFIG.runtime_user), ENTITIES_FROM, table.concat(names, " ")))
    local ok, r = pcall(step1, mgr)
    status.step1 = ok and r or ("error " .. tostring(r))
    if not ok then logline("step1 error: " .. tostring(r)) end
    -- arrays and lists only after step 1 succeeded (or in dry run), since slot 116 is meaningless without the key
    if (ok and r) or CONFIG.dry_run then
        logline("step2/3 tables")
        for _, t in ipairs(TABLES) do
            local want = CONFIG.only_rows == nil; for _, x in ipairs(CONFIG.only_rows or {}) do if x == t.row then want = true end end
            if not want then logline("row " .. t.row .. " " .. t.name .. ": skip (bisect)"); status.tables[t.row] = true; goto continue end
            -- live 07:06/07:10: LotDataManager builds its 116-slot reward lists from _MonsterLotTable*._Param AFTER
            -- this point and indexes them with each row's EnemyTypeIndex -> a 769 row (index 116) crashes the
            -- build (+0x1AC44B9 reads [[LotDataManager+0x90]+0x20+116*8]). Rows 45/46 are therefore added
            -- only after those lists exist and have been grown (eti retry below).
            if CONFIG.eti_arrays and ETI_DEFER[t.row] then
                status.deferred = status.deferred or {}
                status.deferred[#status.deferred + 1] = t
                status.tables[t.row] = true
                logline("row " .. t.row .. " " .. t.name .. ": deferred until LotDataManager lists exist")
                goto continue
            end
            local ok2, r2 = pcall(grow_table, mgr, t)
            if not ok2 then logline("row " .. t.row .. " error: " .. tostring(r2)) end
            status.tables[t.row] = ok2 and r2 or false
            ::continue::
        end
        if CONFIG.eti_arrays then
            -- live 07:06: LotDataManager's lists are still nil at this point (built later from _Param); pending
            -- specs are retried from on_frame until they exist (eti_retry below).
            logline("step4 positional EnemyTypeIndex arrays")
            status.eti_pending, status.eti_watch = {}, {}
            for k, spec in ipairs(ETI_ARRAYS) do
                if spec.watch then
                    status.eti_watch[k] = spec
                    logline(string.format("eti %d %s.%s: watched (grown when rebuilt at length %d)", k, spec.singleton, spec.field, CONFIG.old_len))
                else
                    local ok3, r3, why = pcall(grow_eti_array, spec, mgr)
                    logline(string.format("eti %d %s.%s: %s %s", k, spec.singleton, spec.field, tostring(ok3 and r3), tostring(ok3 and why or r3)))
                    if not (ok3 and r3) then status.eti_pending[k] = spec end
                end
            end
        end
    else
        logline("step2/3 skipped: step1 failed")
    end
    local bad = {}
    for _, t in ipairs(TABLES) do if status.tables[t.row] ~= true then bad[#bad + 1] = tostring(t.row) end end
    logline(string.format("SUMMARY dry_run=%s step1=%s failed_rows=[%s] -> %s", tostring(CONFIG.dry_run),
        tostring(status.step1), table.concat(bad, ","), (status.step1 == true and #bad == 0) and "GO" or "NO-GO"))
    if refresh_client_lang_code then
        pcall(refresh_client_lang_code)
    end
    if CONFIG.dry_run then
        logline("name cache prewarm: skipped (dry_run=true)")
    elseif prewarm_localized_name_cache then
        local ok_pw, complete_pw = pcall(prewarm_localized_name_cache, "run_all")
        if not ok_pw then
            logline("prewarm_localized_name_cache error: " .. tostring(complete_pw))
            if mark_name_cache_dirty then mark_name_cache_dirty() end
        elseif not complete_pw then
            if mark_name_cache_dirty then mark_name_cache_dirty() end
        end
    end
    status.em_addr = safe(function() return mgr:get_address() end)
    status.done = true
    flush_log()
    return true
end

-- earliest safe point: first frame where EnemyManager exists (its user data fields are loaded with
-- stmresident at boot [I]); must happen before any quest load.
re.on_frame(function()
    if ENTITIES_ERROR ~= nil then
        if not guard_state.refusal_logged then
            guard_state.refusal_logged = true
            logline("FAIL-CLOSED " .. ENTITIES_ERROR .. " (CONFIG.enabled forced false)")
            flush_log()
        end
        CONFIG.enabled = false
        status.done = true
        return
    end
    if status.done then
        if not CONFIG.enabled then return end
        if not CONFIG.dry_run then
            local ready, reason = evaluate_save_guard(false)
            if not ready then
                if guard_state.status == "refused" and not guard_state.refusal_logged then
                    guard_state.refusal_logged = true
                    logline("FAIL-CLOSED " .. tostring(reason))
                    flush_log()
                end
                return
            end
        end
        -- eti_retry: grow pending positional arrays as soon as the game has built them (every frame check is a
        -- cheap get_field; LotDataManager builds its reward lists after the first EnemyManager frame [I])
        if status.eti_pending and next(status.eti_pending) then
            for k, spec in pairs(status.eti_pending) do
                local holder = get_singleton(spec.singleton)
                local a = holder and safe(function() return holder:get_field(spec.field) end)
                if a ~= nil then
                    local ok3, r3, why = pcall(grow_eti_array, spec, get_singleton("snow.enemy.EnemyManager"))
                    logline(string.format("eti retry %d %s.%s at %.1fs: %s %s", k, spec.singleton, spec.field, os.clock(),
                        tostring(ok3 and r3), tostring(ok3 and why or r3)))
                    status.eti_pending[k] = nil
                    flush_log()
                end
            end
        end
        -- eti_watch: arrays the game rebuilds (QuestManager._EnemyCountData at every quest start) are grown
        -- again on the first frame they are back at the vanilla length old_len.
        for k, spec in pairs(status.eti_watch or {}) do
            local holder = get_singleton(spec.singleton)
            local a = holder and safe(function() return holder:get_field(spec.field) end)
            if a ~= nil and arr_size(a) == CONFIG.old_len then
                local ok3, r3, why = pcall(grow_eti_array, spec, get_singleton("snow.enemy.EnemyManager"))
                logline(string.format("eti watch %d %s.%s at %.1fs: %s %s", k, spec.singleton, spec.field, os.clock(),
                    tostring(ok3 and r3), tostring(ok3 and why or r3)))
                if not (ok3 and r3) then status.eti_watch[k] = nil end  -- no retry loop on a failing grow
                flush_log()
            end
        end
        if status.deferred and (status.eti_pending == nil or next(status.eti_pending) == nil) then
            local m = get_singleton("snow.enemy.EnemyManager")
            for _, t in ipairs(status.deferred) do
                local ok2, r2 = pcall(grow_table, m, t)
                logline(string.format("deferred row %d %s at %.1fs: %s", t.row, t.name, os.clock(), tostring(ok2 and r2 or r2)))
                status.tables[t.row] = ok2 and r2 or false
            end
            status.deferred = nil
            flush_log()
        end
        if CONFIG.pouch and os.clock() - POUCH.last >= POUCH.period then
            POUCH.last = os.clock()
            local okp, ep = pcall(grow_pouch)
            if not okp then logline("pouch error: " .. tostring(ep)); CONFIG.pouch = false; flush_log() end
        end
        if is_live_mutation_allowed() and run_name_cache_frame_tick then
            local ok_nc, err_nc = pcall(run_name_cache_frame_tick)
            if not ok_nc then logline("name cache frame error: " .. tostring(err_nc)); flush_log() end
        end
        -- em_watch (2026-11-27 Quest-Reset fix): detect EnemyManager singleton recreation or _enemyPrefab
        -- shrinking back to vanilla length old_len, clear stale runtime caches, and trigger idempotent re-run.
        if is_live_mutation_allowed() and os.clock() - (status.em_watch_last or 0) >= 1.0 then
            status.em_watch_last = os.clock()
            local em = get_singleton("snow.enemy.EnemyManager")
            if em ~= nil then
                local addr = safe(function() return em:get_address() end)
                local prefabs = safe(function() return em:get_field("_enemyPrefab") end)
                local plen = prefabs and arr_size(prefabs) or nil
                if (status.em_addr ~= nil and addr ~= nil and addr ~= status.em_addr)
                    or (plen ~= nil and plen == CONFIG.old_len) then
                    logline(string.format("em watch: reset detected at %.1fs (addr %s->%s prefab_len=%s) -> re-running injection",
                        os.clock(), tostring(status.em_addr), tostring(addr), tostring(plen)))
                    flush_log()
                    reset_runtime_caches()
                    status.em_addr = addr
                    status.done = false
                    return
                end
            end
        end
        return
    end
    if CONFIG.enabled and not CONFIG.dry_run then
        local ready, reason = evaluate_save_guard(true)
        if not ready then
            if guard_state.status == "waiting" then
                if not guard_state.wait_logged then
                    guard_state.wait_logged = true
                    logline("live injection waiting for save guard: " .. tostring(reason))
                    flush_log()
                end
            else
                if not guard_state.refusal_logged then
                    guard_state.refusal_logged = true
                    logline("FAIL-CLOSED " .. tostring(reason))
                    flush_log()
                end
            end
            return
        end
    end
    local ok, err = pcall(run_all)
    if not ok then logline("run error: " .. tostring(err)); status.done = true; flush_log() end
end)

-- Names, Hunter's Notes descriptions, and icons (map icon, side notice and hunter notes).
-- Hooks snow.gui.MessageManager.getEnemyNameMessage(EmTypes) and returns a
-- language-aware string based on via.Language (TDB enum:
-- Japanese=0, English=1, TransitionalChinese=12, SimplelifiedChinese=13), and hooks
-- snow.gui.SnowGuiCommonUtility.Icon.getBossEnemyIconFrame(EmTypes, Boolean) so a new EmType gets its configured
-- or source monster icon frame (EnemyIconFrameForQuestOrder enum, avoiding the EM_001 = 0 fallback).
local BUILTIN_LOCALIZED_NAMES = {
    [5]    = { zhs = "铠龙",         zht = "鎧龍",         ja = "グラビモス",           en = "Gravios" },
    [11]   = { zhs = "麒麟",         zht = "麒麟",         ja = "キリン",               en = "Kirin" },
    [43]   = { zhs = "恐暴龙",       zht = "恐暴龍",       ja = "イビルジョー",         en = "Deviljho" },
    [769]  = { zhs = "紫毒姬雌火龙", zht = "紫毒姬雌火龍", ja = "紫毒姫リオレイア",     en = "Dreadqueen Rathian" },
    [1026] = { zhs = "黑炎王雄火龙", zht = "黑炎王雄火龍", ja = "黒炎王リオレウス",     en = "Dreadking Rathalos" },
    [1031] = { zhs = "鏖魔角龙",     zht = "鏖魔角龍",     ja = "鏖魔ディアブロス",     en = "Bloodbath Diablos" },
    [1043] = { zhs = "矛碎大名盾蟹", zht = "矛碎大名盾蟹", ja = "矛砕ダイミョウザザミ", en = "Stonefist Hermitaur" },
    [1044] = { zhs = "铠裂将军镰蟹", zht = "鎧裂將軍鐮蟹", ja = "鎧裂ショウグンギザミ", en = "Rustrazor Ceanataur" },
    [1056] = { zhs = "荒钩爪轰龙",   zht = "荒鉤爪轟龍",   ja = "荒鉤爪ティガレックス", en = "Grimclaw Tigrex" },
    [1061] = { zhs = "白疾风迅龙",   zht = "白疾風迅龍",   ja = "白疾風ナルガクルガ",   en = "Silverwind Nargacuga" },
    [1081] = { zhs = "金雷公雷狼龙", zht = "金雷公雷狼龍", ja = "金雷公ジンオウガ",     en = "Thunderlord Zinogre" },
    [1084] = { zhs = "红兜青熊兽",   zht = "紅兜青熊獸",   ja = "紅兜アオアシラ",       en = "Redhelm Arzuros" },
    [1085] = { zhs = "大雪主白兔兽", zht = "大雪主白兔獸", ja = "大雪主ウルクスス",     en = "Snowbaron Lagombi" },
    [1103] = { zhs = "胧隐夜鸟",     zht = "朧隱夜鳥",     ja = "朧隠ホロロホルル",     en = "Nightcloak Malfestio" },
    [1105] = { zhs = "青电主电龙",   zht = "青電主電龍",   ja = "青電主ライゼクス",     en = "Boltreaver Astalos" },
    [1106] = { zhs = "天眼泡狐龙",   zht = "天眼泡狐龍",   ja = "天眼タマミツネ",       en = "Soulseer Mizutsune" },
}

-- Four-language Hunter's Notes ecology & strategy descriptions (paired with hn_monsterlistmsg.msg.539100710).
local BUILTIN_LOCALIZED_NOTES = {
    [769] = {
        page1 = {
            zhs = "冠有“紫毒姬”二名的雌火龙特殊个体。其羽翼与尾棘浸透剧毒，挥舞间不仅会洒下滞留地面的紫色毒雾结晶，更身怀足以令普通解毒药失效的致命剧毒。凡其掠过之地，连空气都被染成令人战栗的紫烟，因此唯有持有龙历院特殊许可的猎人方被允许前往讨伐。",
            zht = "冠有「紫毒姬」二名的雌火龍特殊個體。其羽翼與尾棘浸透劇毒，揮舞間不僅會灑下滯留地面的紫色毒霧結晶，更身懷足以令普通解毒藥失效的致命劇毒。凡其掠過之地，連空氣都被染成令人戰慄的紫煙，因此唯有持有龍歷院特殊許可的獵人方被允許前往討伐。",
            ja = "「紫毒姫」の二つ名を冠するリオレイアの特殊個体。猛毒を宿す翼と尾の棘からは、地面に滞留する紫の毒煙と、通常の解毒薬では抑えきれないほどの劇毒が放たれる。その舞い跡は死の紫煙に覆われるため、龍歴院の特殊許可を得たハンターのみが狩猟を許される。",
            en = "A Deviant Rathian bearing the title \"Dreadqueen.\" Its wings and tail spines drip with venom so potent that ordinary antidotes struggle to purge it, scattering lingering clouds of toxic crystals across the battlefield. Only hunters granted a Special Permit by the Wycademy are authorized to engage it.",
        },
        page2 = {
            zhs = "紫毒姬在甩尾空翻与后空翻时会释放滞留毒雾并施加剧毒，破坏其双翼可大幅削弱空中压制与闪光抗性；若能切断其尾棘，不仅能缩短横扫范围，更能令剧毒威胁降至常规猛毒水平。务必随身携带汉方药与解毒粉尘，并警惕毒雾滞留区与连段追击。",
            zht = "紫毒姬在甩尾空翻與後空翻時會釋放滯留毒霧並施加劇毒，破壞其雙翼可大幅削弱空中壓制與閃光抗性；若能切斷其尾棘，不僅能縮短橫掃範圍，更能令劇毒威脅降至常規猛毒水準。務必隨身攜帶漢方藥與解毒粉塵，並警惕毒霧滯留區與連段追擊。",
            ja = "サマーソルトや尾の薙ぎ払いと共に滞留する毒霧と劇毒を撒き散らす。翼を破壊すると閃光玉が有効となり、尻尾の部位破壊・切断によって劇毒の脅威と攻撃範囲を大きく抑えられる。漢方薬や解毒粉塵を携行し、毒霧の設置位置と連続攻撃に細心の注意を払いたい。",
            en = "Dreadqueen scatters lingering venom clouds and inflicts deadly poison with its somersaults and tail sweeps. Breaking its wings weakens its resistance to Flash Bombs, while breaking or severing its tail drastically curbs both its reach and lethal venom. Bring Herbal Medicine and stay clear of settled poison clouds.",
        },
    },
    [1026] = {
        page1 = {
            zhs = "冠有“黑炎王”二名的雄火龙特殊个体。通体覆有黑曜岩般坚硬的黑红甲壳，双翼炽烈如熔岩，所吐黑炎在落地后会延迟引发剧烈核爆并燃起冲天火柱与滞留火环。其震慑长空的强咆哮与龙风压令常人难以立足，唯有持有龙历院特殊许可的猎人方被允许前往讨伐。",
            zht = "冠有「黑炎王」二名的雄火龍特殊個體。通體覆有黑曜岩般堅硬的黑紅甲殼，雙翼熾烈如熔岩，所吐黑炎在落地後會延遲引發劇烈核爆並燃起沖天火柱與滯留火環。其震懾長空的強咆哮與龍風壓令常人難以立足，唯有持有龍歷院特殊許可的獵人方被允許前往討伐。",
            ja = "「黒炎王」の二つ名を冠するリオレウスの特殊個体。黒曜石のごとき強固な甲殻と灼熱の翼を備え、吐き出される黒炎は着弾後に遅れて大爆発を引き起こし、火柱や滞留する炎の環を刻む。空を制する強咆哮と龍風圧を操るため、龍歴院の特殊許可を得たハンターのみが狩猟を許される。",
            en = "A Deviant Rathalos bearing the title \"Dreadking.\" Clad in obsidian-black scales and incandescent crimson wings, it unleashes black flames that detonate after a delay into towering fire pillars and lingering rings of fire. Armed with High-Grade Roars and Dragon Wind Pressure, it may only be hunted with a Wycademy Special Permit.",
        },
        page2 = {
            zhs = "黑炎王双翼完好时在空中免疫闪光弹，且滞空黑炎攻势威压极强；优先集中攻击破坏任意一翼即可解除闪光免疫、夺回制空权。进入怒气状态后其黑炎核爆、火柱与辐射火环威力剧增，破坏头部可永久削弱怒气黑炎强化；切断尾部也能压制火尾横扫。务必提防强咆哮、龙风压与延迟大爆破。",
            zht = "黑炎王雙翼完好時在空中免疫閃光彈，且滯空黑炎攻勢威壓極強；優先集中攻擊破壞任意一翼即可解除閃光免疫、奪回制空權。進入怒氣狀態後其黑炎核爆、火柱與輻射火環威力劇增，破壞頭部可永久削弱怒氣黑炎強化；切斷尾部也能壓制火尾橫掃。務必提防強咆哮、龍風壓與延遲大爆破。",
            ja = "翼が健在な間は空中で閃光玉が効かず、滞空からの黒炎攻撃も極めて苛烈になる。まずは片翼でも破壊して閃光耐性を崩し、制空権を奪い返したい。怒り時は核爆や火柱・放射火環の威力が跳ね上がるが、頭部破壊で永続的に黒炎強化を抑えられ、尻尾切断で炎尾の薙ぎ払いも弱体化する。強咆哮・龍風圧と遅延大爆発に警戒せよ。",
            en = "While both wings remain intact, Dreadking is immune to Flash Bombs in midair and empowers its aerial black-flame barrages—break either wing first to reclaim the skies. When enraged, its delayed blasts, fire pillars, and radiation rings surge in power; breaking its head permanently suppresses this black-flame boost, and severing its tail weakens its fiery tail sweeps. Guard against High-Grade Roars, Dragon Wind Pressure, and delayed detonations.",
        },
    },
}

local VIA_LANG_TO_CODE = {
    [0] = "ja",   -- via.Language.Japanese
    [1] = "en",   -- via.Language.English
    [12] = "zht", -- via.Language.TransitionalChinese
    [13] = "zhs", -- via.Language.SimplelifiedChinese
}

-- Default Apex (Nushi) EmTypes for the 5 Deviants that have a vanilla Apex counterpart in Rise
-- (verified against TDB EmTypes & EnemyIconFrameForQuestOrder enums).
-- NOTE: When RiseQuestLoader.dll is loaded with non-empty quest_icon_mappings.json, it installs a native
-- MinHook trampoline on getBossEnemyIconFrame, preventing REFramework's Lua hook from running.
-- Without RiseQuestLoader.dll (or with empty quest_icon_mappings.json), this Lua mapping takes effect directly.
local BUILTIN_ICON_EMTYPE = {
    [769]  = 1793, -- Dreadqueen  -> EmType001_07 (Apex Rathian,  EM_001_NUSHI = 69)
    [1026] = 1794, -- Dreadking   -> EmType002_07 (Apex Rathalos, EM_002_NUSHI = 70)
    [1081] = 1849, -- Thunderlord -> EmType057_07 (Apex Zinogre,  EM_057_NUSHI = 72)
    [1084] = 1852, -- Redhelm     -> EmType060_07 (Apex Arzuros,  EM_060_NUSHI = 73)
    [1106] = 1874, -- Soulseer    -> EmType082_07 (Apex Mizutsune, EM_082_NUSHI = 74)
}

-- EmTypes passed through untouched by Lua icon hooks so external native plugins (e.g. Bloodbath 1031 -> frame 356
-- via RiseQuestLoader.dll) keep their own custom frame without Lua remapping interference.
local ICON_PASSTHROUGH_EMTYPES = {
    [1031] = true,
}

local NAME_TEXTS_BY_EMTYPE, NAME_CACHE_BY_EMTYPE, SRC_BY_EMTYPE, ICON_BY_EMTYPE = {}, {}, {}, {}
for _, e in ipairs(ENTITIES) do
    local b = BUILTIN_LOCALIZED_NAMES[e.emtype] or {}
    local tbl = {
        zhs = (type(e.name_zhs) == "string" and e.name_zhs ~= "") and e.name_zhs or b.zhs,
        zht = (type(e.name_zht) == "string" and e.name_zht ~= "") and e.name_zht or b.zht,
        ja  = (type(e.name_ja)  == "string" and e.name_ja  ~= "") and e.name_ja  or b.ja,
        en  = (type(e.name_en)  == "string" and e.name_en  ~= "") and e.name_en  or b.en,
    }
    if tbl.zhs or tbl.zht or tbl.ja or tbl.en then
        NAME_TEXTS_BY_EMTYPE[e.emtype] = tbl
        NAME_CACHE_BY_EMTYPE[e.emtype] = {}
    end
    SRC_BY_EMTYPE[e.emtype] = e.src_emtype
    if not ICON_PASSTHROUGH_EMTYPES[e.emtype] then
        ICON_BY_EMTYPE[e.emtype] = (type(e.icon_emtype) == "number") and e.icon_emtype or BUILTIN_ICON_EMTYPE[e.emtype] or e.src_emtype
    end
end

-- Resolve current game display language safely:
--   - Default CONFIG.language = "zhs" returns "zhs" directly with zero cross-boundary calls and zero risk of
--     unexpectedly flipping Chinese clients to English.
--   - CONFIG.language = "auto" queries ONLY the TDB-verified native singleton via.gui.GUISystem::get_MessageLanguage
--     (which returns via.Language: 0=Japanese, 1=English, 12=TransitionalChinese, 13=SimplelifiedChinese)
--     with 5.0s TTL caching and userdata enum unpacking.
--   - Any error or unmapped enum value ALWAYS falls back to "zhs".
local LAST_DETECTED_LANG_ID = nil
local LAST_DETECTED_LANG_CODE = "zhs"
local LAST_DETECTED_LANG_SRC = "config:zhs"
local LAST_LANG_PROBE_T = -1e9
local LANG_PROBE_TTL_SEC = 5.0
local GUI_SYS_TD = nil

-- Main-thread ONLY language refresh (never invoke GUISystem native query from worker-thread hooks).
refresh_client_lang_code = function()
    local pref = CONFIG.language
    if type(pref) == "string" and pref ~= "auto" and VALID_LANGUAGES[pref] then
        LAST_DETECTED_LANG_ID = nil
        LAST_DETECTED_LANG_SRC = "config:" .. pref
        LAST_DETECTED_LANG_CODE = pref
        return pref
    end

    local now = safe(function() return os.clock() end) or 0
    if (now - LAST_LANG_PROBE_T) < LANG_PROBE_TTL_SEC and LAST_DETECTED_LANG_SRC == "GUISystem" then
        return LAST_DETECTED_LANG_CODE
    end
    LAST_LANG_PROBE_T = now

    local lang_id = nil
    local gs = safe(function() return sdk.get_native_singleton("via.gui.GUISystem") end)
    if gs ~= nil then
        if GUI_SYS_TD == nil then
            GUI_SYS_TD = safe(function() return sdk.find_type_definition("via.gui.GUISystem") end) or false
        end
        if GUI_SYS_TD and GUI_SYS_TD ~= false then
            lang_id = num(safe(function() return sdk.call_native_func(gs, GUI_SYS_TD, "get_MessageLanguage") end))
            if lang_id == nil then
                lang_id = num(safe(function() return sdk.call_native_func(gs, GUI_SYS_TD, "get_MessageLanguage()") end))
            end
        end
    end

    if lang_id ~= nil then
        local id32 = lang_id & 0xFFFFFFFF
        LAST_DETECTED_LANG_ID = id32
        LAST_DETECTED_LANG_SRC = "GUISystem"
        LAST_DETECTED_LANG_CODE = VIA_LANG_TO_CODE[id32] or "zhs"
    else
        LAST_DETECTED_LANG_ID = nil
        LAST_DETECTED_LANG_SRC = "auto:fallback"
        LAST_DETECTED_LANG_CODE = "zhs"
    end
    return LAST_DETECTED_LANG_CODE
end

-- Thread-safe pure Lua read (O(1), zero native calls, safe in worker-thread hooks).
local function get_client_lang_code()
    local pref = CONFIG.language
    if type(pref) == "string" and pref ~= "auto" and VALID_LANGUAGES[pref] then
        return pref
    end
    return LAST_DETECTED_LANG_CODE
end

-- Main-thread ONLY liveness + ABA type + refcount check (never called in hot worker-thread hooks).
local function is_managed_string_alive(obj)
    if obj == nil then return false end
    local probes = 0
    if safe(function() return obj.read_qword ~= nil end) then
        probes = probes + 1
        local hdr = safe(function() return obj:read_qword(0) end)
        if hdr == nil or hdr == 0 then return false end
    end
    if safe(function() return obj.get_type_definition ~= nil end) then
        probes = probes + 1
        local tn = safe(function()
            local td = obj:get_type_definition()
            return td and td:get_full_name()
        end)
        if tn ~= "System.String" then return false end
    end
    if safe(function() return obj.get_reference_count ~= nil end) then
        probes = probes + 1
        local rc = safe(function() return obj:get_reference_count() end)
        if rc == nil or tonumber(rc) == nil or tonumber(rc) <= 0 then return false end
    end
    return probes > 0
end

-- Main-thread ONLY pinned managed string creation (strict add_ref_permanent; never falls back to unpinned or add_ref).
local function create_pinned_managed_string(text)
    local ms, err = safe(function() return sdk.create_managed_string(text) end)
    if ms == nil then
        logline("create_pinned_managed_string: create_managed_string failed: " .. tostring(err))
        return nil
    end
    local pinned, perr = safe(function() return ms:add_ref_permanent() end)
    if pinned == nil then
        logline("create_pinned_managed_string: add_ref_permanent failed: " .. tostring(perr))
        return nil
    end
    return pinned
end

local NAME_CACHE_DIRTY = false
local NAME_CACHE_PREWARMED = false
local NAME_CACHE_TRIES = 0
local NAME_CACHE_MAX_TRIES = 15
local NAME_CACHE_LAST_TRY = -100
local NAME_CACHE_RETRY_SEC = 1.0
local NAME_HEALTH_LAST = -100
local NAME_HEALTH_PERIOD_SEC = 5.0
local NAME_HEALTH_CHECK_REQUESTED = false
local NAME_HEALTH_REASON = nil
local LAST_QUEST_ACTIVE = nil
local LAST_QUEST_POLL_T = -100
local QUEST_POLL_PERIOD_SEC = 0.5

mark_name_cache_dirty = function()
    NAME_CACHE_DIRTY = true
end

request_name_cache_health_check = function(reason)
    NAME_HEALTH_CHECK_REQUESTED = true
    NAME_HEALTH_REASON = reason or "quest_transition"
end

register_runtime_reset(function()
    NAME_CACHE_DIRTY = true
    NAME_CACHE_PREWARMED = false
    NAME_CACHE_TRIES = 0
    NAME_CACHE_LAST_TRY = -100
    LAST_QUEST_POLL_T = -100
    NAME_HEALTH_CHECK_REQUESTED = true
    NAME_HEALTH_REASON = "runtime_reset"
end)

-- Hot-hook O(1) Lua table lookup ONLY: zero read_qword/IsBadReadPtr, zero sdk.create_managed_string, zero native calls.
-- On cache miss, raises NAME_CACHE_DIRTY for main-thread re.on_frame rebuild and returns nil (clean vanilla fallback).
local function get_localized_name_managed(emtype)
    local cache = NAME_CACHE_BY_EMTYPE[emtype]
    if cache == nil then return nil end
    local code = get_client_lang_code()
    local cached = cache[code]
    if cached ~= nil then return cached end
    local tbl = NAME_TEXTS_BY_EMTYPE[emtype]
    if tbl ~= nil then
        local text = tbl[code] or tbl.zhs or tbl.en or tbl.ja or tbl.zht
        if type(text) == "string" and text ~= "" then
            NAME_CACHE_DIRTY = true
        end
    end
    return nil
end

local PREWARM_LANG_KEYS = { "zhs", "en", "ja", "zht" }
local function check_name_cache_health()
    for _, e in ipairs(ENTITIES) do
        local tbl = NAME_TEXTS_BY_EMTYPE[e.emtype]
        local cache = NAME_CACHE_BY_EMTYPE[e.emtype]
        if tbl ~= nil and cache ~= nil then
            for _, code in ipairs(PREWARM_LANG_KEYS) do
                local text = tbl[code] or tbl.zhs or tbl.en or tbl.ja or tbl.zht
                if type(text) == "string" and text ~= "" then
                    local cached = cache[code]
                    if cached == nil or not is_managed_string_alive(cached) then
                        return false
                    end
                end
            end
        end
    end
    return true
end

prewarm_localized_name_cache = function(reason)
    local expected, created, alive, evicted = 0, 0, 0, 0
    local sample_em, sample_code, sample_rc = nil, nil, nil
    for _, e in ipairs(ENTITIES) do
        local tbl = NAME_TEXTS_BY_EMTYPE[e.emtype]
        local cache = NAME_CACHE_BY_EMTYPE[e.emtype]
        if tbl ~= nil and cache ~= nil then
            for _, code in ipairs(PREWARM_LANG_KEYS) do
                local text = tbl[code] or tbl.zhs or tbl.en or tbl.ja or tbl.zht
                if type(text) == "string" and text ~= "" then
                    expected = expected + 1
                    local cached = cache[code]
                    if cached ~= nil and is_managed_string_alive(cached) then
                        alive = alive + 1
                        if sample_rc == nil and safe(function() return cached.get_reference_count ~= nil end) then
                            sample_em = e.emtype
                            sample_code = code
                            sample_rc = safe(function() return cached:get_reference_count() end)
                        end
                    else
                        if cached ~= nil then
                            cache[code] = nil
                            evicted = evicted + 1
                        end
                        local ms = create_pinned_managed_string(text)
                        if ms ~= nil then
                            cache[code] = ms
                            created = created + 1
                            if sample_rc == nil and safe(function() return ms.get_reference_count ~= nil end) then
                                sample_em = e.emtype
                                sample_code = code
                                sample_rc = safe(function() return ms:get_reference_count() end)
                            end
                        end
                    end
                end
            end
        end
    end
    local ok_cnt = alive + created
    local complete = (expected > 0 and ok_cnt == expected)
    NAME_CACHE_PREWARMED = complete
    NAME_CACHE_DIRTY = not complete
    NAME_HEALTH_LAST = safe(function() return os.clock() end) or 0
    logline(string.format("name cache prewarm (%s): ok=%d/%d created=%d alive=%d evicted=%d sample_em=%s(%s) ref_count=%s",
        tostring(reason or "init"), ok_cnt, expected, created, alive, evicted,
        tostring(sample_em), tostring(sample_code), tostring(sample_rc)))
    return complete, ok_cnt, expected
end

run_name_cache_frame_tick = function()
    local now = safe(function() return os.clock() end) or 0
    if CONFIG.language == "auto" and (now - LAST_LANG_PROBE_T) >= LANG_PROBE_TTL_SEC then
        refresh_client_lang_code()
    end
    if (now - LAST_QUEST_POLL_T) >= QUEST_POLL_PERIOD_SEC then
        LAST_QUEST_POLL_T = now
        local qm = get_singleton("snow.QuestManager")
        if qm ~= nil then
            local active = safe(function() return qm:call("isActiveQuest") end)
            if LAST_QUEST_ACTIVE ~= nil and active ~= LAST_QUEST_ACTIVE then
                NAME_HEALTH_CHECK_REQUESTED = true
                NAME_HEALTH_REASON = "quest_active:" .. tostring(LAST_QUEST_ACTIVE) .. "->" .. tostring(active)
            end
            LAST_QUEST_ACTIVE = active
        end
    end
    if (NAME_CACHE_DIRTY or not NAME_CACHE_PREWARMED) and NAME_CACHE_TRIES < NAME_CACHE_MAX_TRIES then
        if now - NAME_CACHE_LAST_TRY >= NAME_CACHE_RETRY_SEC then
            NAME_CACHE_LAST_TRY = now
            NAME_CACHE_TRIES = NAME_CACHE_TRIES + 1
            local complete, ok_cnt, exp_cnt = prewarm_localized_name_cache("on_frame#" .. NAME_CACHE_TRIES)
            if complete then
                NAME_CACHE_TRIES = 0
                NAME_CACHE_LAST_TRY = -100
                NAME_HEALTH_CHECK_REQUESTED = false
                NAME_HEALTH_REASON = nil
                NAME_HEALTH_LAST = now
            elseif NAME_CACHE_TRIES >= NAME_CACHE_MAX_TRIES then
                logline(string.format("name cache prewarm: incomplete (%d/%d) after %d tries; pausing until reset",
                    ok_cnt, exp_cnt, NAME_CACHE_TRIES))
            end
            flush_log()
        end
    elseif NAME_CACHE_PREWARMED then
        if NAME_HEALTH_CHECK_REQUESTED then
            local reason = NAME_HEALTH_REASON or "quest_transition"
            NAME_HEALTH_CHECK_REQUESTED = false
            NAME_HEALTH_REASON = nil
            NAME_HEALTH_LAST = now
            prewarm_localized_name_cache(reason)
            flush_log()
        elseif now - NAME_HEALTH_LAST >= NAME_HEALTH_PERIOD_SEC then
            NAME_HEALTH_LAST = now
            if not check_name_cache_health() then
                prewarm_localized_name_cache("periodic_heal")
                flush_log()
            end
        end
    end
end

local function get_localized_note_text(emtype, page_key)
    local entry = BUILTIN_LOCALIZED_NOTES[emtype]
    if entry == nil then return nil end
    local pages = entry[page_key]
    if pages == nil then return nil end
    local code = get_client_lang_code()
    return pages[code] or pages.zhs or pages.en or pages.ja or pages.zht
end
-- Shell prefabs: the shell set of an EnemyTypeIndex comes from the runtime-only
-- EnemyShellManagerDictionary._ShellManagerTypeDict (Dictionary<EnemyTypeIndex, int[] of ShellManagerType>)
-- + _ShellManagerDict, built in code; index 116+ has no entry, so no shell prefab is loaded and
-- RequestShellCreate has nothing to spawn. On ShellOwnerManager.requestLoadShellPrefabs(OwnerType 2 = enemy, index),
-- add the new index with a copy of its source slot's ShellManagerType list, then addDictionary(index, list).
-- The clone keeps the source's shell tracks (Em001_00_CreateEmShell000Track._ShellID typed
-- Em001_00ShellManager.EmShell000_ID), so the source manager is right.
local shell_reg = { hooked = false, added = {}, fail = {} }
register_runtime_reset(function()
    shell_reg.added = {}
end)
do
    local st = sdk.find_type_definition("snow.shell.ShellOwnerManager")
    local rm = st and st:get_method("requestLoadShellPrefabs(snow.shell.ShellOwnerManager.OwnerType, System.Int32)")
    local NEW_BY_INDEX = {}
    for _, e in ipairs(ENTITIES) do NEW_BY_INDEX[e.index] = e end
    local function fail(msg) shell_reg.fail[#shell_reg.fail + 1] = msg; logline("shell managers: FAIL " .. msg); flush_log() end
    local function register(owner, idx)
        local e = NEW_BY_INDEX[idx]
        if e == nil or owner == nil then return end
        local dict = owner:get_field("ShellManagerDictList"):get_element(2)
        local tname = dict and dict:get_type_definition():get_full_name()
        if tname ~= "snow.shell.ShellOwnerManager.EnemyShellManagerDictionary" then
            return fail(e.dst .. ": dict type " .. tostring(tname))
        end
        local managers = dict:get_field("_ShellManagerDict")
        if managers and managers:call("ContainsKey", idx) then
            shell_reg.added[idx] = true
            return
        end
        shell_reg.added[idx] = nil
        local em = sdk.get_managed_singleton("snow.enemy.EnemyManager")
        local src_idx = em and convert(em, e.src_emtype)
        if src_idx == nil then return fail(e.dst .. ": source index nil (EnemyManager " .. tostring(em ~= nil) .. ")") end
        local types = dict:get_field("_ShellManagerTypeDict")
        if not types:call("ContainsKey", src_idx) then
            return fail(e.dst .. ": source index " .. src_idx .. " has no shell managers")
        end
        if not types:call("ContainsKey", idx) then
            local src = types:call("get_Item", src_idx)
            local n = src:get_size()
            local ids, have = {}, {}
            for k = 0, n - 1 do
                local v = src:read_dword(0x20 + 4 * k)
                ids[#ids + 1] = v
                have[v] = true
            end
            -- entities.json "shell_types_extra": manager types the custom entity's clips need beyond the source's
            -- (769: Em001_07ShellManagerType = 2, Enums_Internal.hpp:151893, for the PoisonThorn tracks of slot 9:209)
            for _, v in ipairs(e.shell_types_extra or {}) do
                if not have[v] then ids[#ids + 1] = v; have[v] = true end
            end
            local arr, aerr = safe(function() return sdk.create_managed_array("System.Int32", #ids) end)
            if arr == nil then
                return fail(e.dst .. ": create_managed_array System.Int32[" .. tostring(#ids) .. "] failed: " .. tostring(aerr))
            end
            local pinned, perr = safe(function() return arr:add_ref_permanent() end)
            if pinned == nil then
                return fail(e.dst .. ": shell array add_ref_permanent failed: " .. tostring(perr))
            end
            arr = pinned
            for k, v in ipairs(ids) do arr:write_dword(0x20 + 4 * (k - 1), v) end
            types:call("Add", idx, arr)
            e.shell_types = table.concat(ids, ",")
        end
        if not managers:call("ContainsKey", idx) then
            dict:call("addDictionary(System.Int32, System.Int32[])", idx, types:call("get_Item", idx))
        end
        local ok = managers:call("ContainsKey", idx)
        shell_reg.added[idx] = ok
        logline(string.format("shell managers: %s index %d <- source index %d types [%s] -> %s", e.dst, idx, src_idx,
            tostring(e.shell_types), ok and "registered" or "FAIL not in _ShellManagerDict"))
        flush_log()
    end
    if rm then
        local seen = {}
        local g_shell = make_hook_guard("shell.requestLoadShellPrefabs", 5)
        -- Register ShellManagerType entries on-demand inside the engine's native requestLoadShellPrefabs(2, idx)
        -- call for the custom entity actually entering this quest. Never burst-preload other custom entities
        -- (2026-11-30 fix: indiscriminate 16-monster burst leaked never-unloaded shell prefabs across quest resets).
        sdk.hook(rm, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_shell, function()
                local ot = sdk.to_int64(args[3]) & 0xFFFFFFFF
                local idx = sdk.to_int64(args[4]) & 0xFFFFFFFF
                -- one log line per distinct (owner type, index) so the call pattern is visible next to the result
                local k = ot .. ":" .. idx
                if not seen[k] then seen[k] = true; logline("shell call: requestLoadShellPrefabs owner " .. ot .. " index " .. idx); flush_log() end
                if ot ~= 2 or NEW_BY_INDEX[idx] == nil then return end
                local ok, err = pcall(register, sdk.to_managed_object(args[2]), idx)
                if not ok then fail(tostring(idx) .. ": " .. tostring(err)) end
            end)
        end, function(retval) return retval end)
        shell_reg.hooked = true
    end
    logline("shell hook: requestLoadShellPrefabs " .. (shell_reg.hooked and "hooked" or "NOT FOUND"))
end
local gui_hooks = { name = false, icon = false, icon_1arg = false, icon_state = false, note = false, name_calls = 0, icon_calls = 0, icon_1arg_calls = 0, icon_state_calls = 0, note_calls = 0 }
do
    local mt = sdk.find_type_definition("snow.gui.MessageManager")
    local m = mt and mt:get_method("getEnemyNameMessage(snow.enemy.EnemyDef.EmTypes)")
    if m then
        local g_name = make_hook_guard("gui.getEnemyNameMessage", 5)
        sdk.hook(m, function(args)
            if not is_live_mutation_allowed() then return end
            local ok, skip = guarded_call(g_name, function()
                local et = sdk.to_int64(args[3]) & 0xFFFFFFFF
                local s = get_localized_name_managed(et)
                thread.get_hook_storage().gu_name = s
                if s then return sdk.PreHookResult.SKIP_ORIGINAL end
            end)
            if ok and skip ~= nil then return skip end
        end, function(retval)
            local ok, out = guarded_call(g_name, function()
                local s = thread.get_hook_storage().gu_name
                thread.get_hook_storage().gu_name = nil
                if s then gui_hooks.name_calls = gui_hooks.name_calls + 1; return sdk.to_ptr(s) end
                return retval
            end)
            if ok and out ~= nil then return out end
            return retval
        end)
        gui_hooks.name = true
    end
    -- snow.gui.SnowGuiCommonUtility.Icon hooks (all static methods: args[1]=thread ctx, args[2]=EmTypes).
    -- Historical runtime call-trace verified three active icon entry points:
    --   1. getBossEnemyIconFrame(EmTypes, Boolean) -> Int32 (310 calls; may be trampolined by RiseQuestLoader.dll)
    --   2. getEnemyIconFrame(EmTypes) -> Int32              (310 calls; NOT trampolined by RiseQuestLoader.dll)
    --   3. getEnemyIconState(EmTypes, Boolean) -> EnemyIconState (975 calls; NOT trampolined by RiseQuestLoader.dll)
    -- Bloodbath Diablos (1031) is excluded from ICON_BY_EMTYPE via ICON_PASSTHROUGH_EMTYPES so RiseQuestLoader.dll
    -- keeps its custom frame 356 intact.
    local it = sdk.find_type_definition("snow.gui.SnowGuiCommonUtility.Icon")
    local im = it and it:get_method("getBossEnemyIconFrame(snow.enemy.EnemyDef.EmTypes, System.Boolean)")
    if im then
        local g_icon = make_hook_guard("gui.getBossEnemyIconFrame", 5)
        local ok_im = pcall(sdk.hook, im, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_icon, function()
                local et = sdk.to_int64(args[2]) & 0xFFFFFFFF
                if ICON_PASSTHROUGH_EMTYPES[et] then return end
                local icon_et = ICON_BY_EMTYPE[et]
                if icon_et then args[2] = sdk.to_ptr(icon_et); gui_hooks.icon_calls = gui_hooks.icon_calls + 1 end
            end)
        end, function(retval) return retval end)
        gui_hooks.icon = ok_im
    end
    local im1 = it and it:get_method("getEnemyIconFrame(snow.enemy.EnemyDef.EmTypes)")
    if im1 then
        local g_icon1 = make_hook_guard("gui.getEnemyIconFrame", 5)
        local ok_im1 = pcall(sdk.hook, im1, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_icon1, function()
                local et = sdk.to_int64(args[2]) & 0xFFFFFFFF
                if ICON_PASSTHROUGH_EMTYPES[et] then return end
                local icon_et = ICON_BY_EMTYPE[et]
                if icon_et then args[2] = sdk.to_ptr(icon_et); gui_hooks.icon_1arg_calls = gui_hooks.icon_1arg_calls + 1 end
            end)
        end, function(retval) return retval end)
        gui_hooks.icon_1arg = ok_im1
    end
    local ims = it and it:get_method("getEnemyIconState(snow.enemy.EnemyDef.EmTypes, System.Boolean)")
    if ims then
        local g_icons = make_hook_guard("gui.getEnemyIconState", 5)
        local ok_ims = pcall(sdk.hook, ims, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_icons, function()
                local et = sdk.to_int64(args[2]) & 0xFFFFFFFF
                if ICON_PASSTHROUGH_EMTYPES[et] then return end
                local icon_et = ICON_BY_EMTYPE[et]
                if icon_et then args[2] = sdk.to_ptr(icon_et); gui_hooks.icon_state_calls = gui_hooks.icon_state_calls + 1 end
            end)
        end, function(retval) return retval end)
        gui_hooks.icon_state = ok_ims
    end
    -- Hunter's Notes info-page hook (opt-in ONLY when CONFIG.grow_gui_display_lists is explicitly enabled):
    -- Currently row 43 (monsterlistbossdata_mr._DataList) only resolves as a fresh userdata instance and
    -- grow_gui_display_lists defaults to false, so Hunter's Notes does NOT list custom entities.
    -- Skip installing this hook by default to avoid misleading note=true logs or unused UI hook overhead.
    if CONFIG.grow_gui_display_lists then
        local ml_t = sdk.find_type_definition("snow.gui.GuiMonsterList")
        local ml_info = ml_t and ml_t:get_method("updateEmMonsterInfoPage")
        if ml_info then
            local g_note = make_hook_guard("gui.updateEmMonsterInfoPage", 5)
            sdk.hook(ml_info, function(args)
                if not is_live_mutation_allowed() then return end
                guarded_call(g_note, function()
                    thread.get_hook_storage().gu_ml_self = sdk.to_managed_object(args[2])
                end)
            end, function(retval)
                guarded_call(g_note, function()
                    local ml = thread.get_hook_storage().gu_ml_self
                    thread.get_hook_storage().gu_ml_self = nil
                    if not ml then return end
                    local cur = safe(function() return ml:call("getCurrentMonsterInfo") end)
                    local et = cur and num(safe(function() return cur:get_field("_EmType") end))
                    if not et or BUILTIN_LOCALIZED_NOTES[et] == nil then return end
                    local page1 = get_localized_note_text(et, "page1")
                    local page2 = get_localized_note_text(et, "page2")
                    if not page1 and not page2 then return end
                    local pnl = safe(function() return ml:call("get_PnlMonsterList") end)
                    if pnl then
                        for _, pair in ipairs({
                            { "txt_monster_info", page1 },
                            { "txt_monster_explain", page1 },
                            { "txt_monster_info_00", page1 },
                            { "txt_monster_info_01", page2 },
                            { "txt_monster_hint", page2 },
                        }) do
                            local ctrl = pair[2] and safe(function() return pnl:call("getObject(System.String)", pair[1]) end)
                            if ctrl then
                                local ok_set = pcall(function() ctrl:call("set_Message", pair[2]) end)
                                if ok_set then gui_hooks.note_calls = gui_hooks.note_calls + 1 end
                            end
                        end
                    end
                end)
                return retval
            end)
            gui_hooks.note = true
        end
    end
    -- Map icon / "undiscovered" label:
    -- Historical runtime call-trace showed snow.gui.GuiManager.isEnemyIconNotHide(EnemyTypeIndex 116)
    -- always returning false because HunterRecord never records idx >= 116. A custom index answers like
    -- its source slot (convertEnemyTypeIndex(src_emtype)), so the icon is visible whenever the source is.
    local gt = sdk.find_type_definition("snow.gui.GuiManager")
    local hm = gt and gt:get_method("isEnemyIconNotHide(snow.enemy.EnemyDef.EnemyTypeIndex)")
    local SRC_IDX = {}
    register_runtime_reset(function() SRC_IDX = {} end)
    local function src_index(idx)
        local v = SRC_IDX[idx]
        if v ~= nil then return v or nil end
        local em = sdk.get_managed_singleton("snow.enemy.EnemyManager")
        if em == nil then return nil end
        for _, e in ipairs(ENTITIES) do
            if e.index == idx then
                v = convert(em, e.src_emtype)
                SRC_IDX[idx] = v or false
                return v
            end
        end
        SRC_IDX[idx] = false
        return nil
    end
    if hm then
        -- instance method: args[2] = GuiManager, args[3] = EnemyTypeIndex
        local g_hide = make_hook_guard("gui.isEnemyIconNotHide", 5)
        sdk.hook(hm, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_hide, function()
                local idx = sdk.to_int64(args[3]) & 0xFFFFFFFF
                if idx >= 116 then
                    local s = src_index(idx)
                    if s then args[3] = sdk.to_ptr(s); gui_hooks.hide_calls = (gui_hooks.hide_calls or 0) + 1 end
                end
            end)
        end, function(retval) return retval end)
        gui_hooks.hide = true
    end
    -- The map label calls getEnemyNameMessage with the SOURCE EmType (historical runtime call-trace showed
    -- source EmType queried via EnemyManager.convertEnemyType(index), whose reverse table was not grown).
    -- convertEnemyType(new index) answers the entity's own EmType, the inverse of step 1.
    local et_t = sdk.find_type_definition("snow.enemy.EnemyManager")
    local cm = et_t and et_t:get_method("convertEnemyType(snow.enemy.EnemyDef.EnemyTypeIndex)")
    local ET_BY_INDEX = {}
    for _, e in ipairs(ENTITIES) do ET_BY_INDEX[e.index] = e.emtype end
    if cm then
        local g_rev = make_hook_guard("gui.convertEnemyType", 5)
        sdk.hook(cm, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_rev, function()
                thread.get_hook_storage().gu_cidx = sdk.to_int64(args[3]) & 0xFFFFFFFF
            end)
        end, function(retval)
            local ok, out = guarded_call(g_rev, function()
                local st = thread.get_hook_storage()
                local cidx = st and st.gu_cidx
                if st then st.gu_cidx = nil end
                local et = cidx and ET_BY_INDEX[cidx]
                if et then
                    local cur = sdk.to_int64(retval) & 0xFFFFFFFF
                    if cur ~= et then gui_hooks.rev_fixed = (gui_hooks.rev_fixed or 0) + 1; return sdk.to_ptr(et) end
                end
                return retval
            end)
            if ok and out ~= nil then return out end
            return retval
        end)
        gui_hooks.rev = true
    end
    refresh_client_lang_code()
    logline(string.format("gui hooks: name=%s icon=%s icon1=%s iconState=%s note=%s hide=%s rev=%s names=%d lang=%s(%s via %s)",
        tostring(gui_hooks.name), tostring(gui_hooks.icon), tostring(gui_hooks.icon_1arg), tostring(gui_hooks.icon_state),
        tostring(gui_hooks.note), tostring(gui_hooks.hide), tostring(gui_hooks.rev),
        (function() local n = 0; for _ in pairs(NAME_TEXTS_BY_EMTYPE) do n = n + 1 end; return n end)(),
        tostring(LAST_DETECTED_LANG_CODE), tostring(LAST_DETECTED_LANG_ID), tostring(LAST_DETECTED_LANG_SRC)))
    flush_log()
end

-- EnemyTypeIndex bitsets: ownership lives in gu_sb_index_guard.lua. The block that lived here
-- matched only .ctor/1 and init/1 of snow.BitSetFlag`1<EnemyTypeIndex> (no bit writer), so it now
-- only logs the method signatures it sees for diagnostics.
do
    local bt = sdk.find_type_definition("snow.BitSetFlag`1<snow.enemy.EnemyDef.EnemyTypeIndex>")
    local seen_sigs = {}
    for _, m in ipairs(bt and (safe(function() return bt:get_methods() end) or {}) or {}) do
        local ps = safe(function() return m:get_param_types() end) or {}
        local p1 = ps[1] and safe(function() return ps[1]:get_full_name() end)
        seen_sigs[#seen_sigs + 1] = (safe(function() return m:get_name() end) or "?") .. "(" .. tostring(p1) .. "/" .. #ps .. ")"
    end
    logline("bitset methods (logged only, guard lives in gu_sb_index_guard.lua): " .. (bt and table.concat(seen_sigs, ", ") or "type NOT found"))
    flush_log()
end

-- Prefab unload and hunter-notes display lists (RE Engine native behavior):
-- EnemyManager.questEnd() and unloadAllEnemyPrefab() execute a native 0..old_len-1 unload loop, so
-- custom indices >= old_len stay loaded across quests unless explicitly unloaded here;
-- snow.GuiEnemyDisplayList keeps EnemySordId (one Int32 per EnemyTypeIndex) and
-- EnemyBossDisplayList / EnemyBossIndexDisplayList (the hunter-notes order).
do
    local em_t = sdk.find_type_definition("snow.enemy.EnemyManager")
    local NEW_BY_INDEX, NEW_BY_EMTYPE = {}, {}
    for _, e in ipairs(ENTITIES) do
        NEW_BY_INDEX[e.index] = e
        NEW_BY_EMTYPE[e.emtype] = e
    end
    local loaded_new = {}
    local display_checked = false
    local display_skip_logged = false
    register_runtime_reset(function()
        display_checked = false
        display_skip_logged = false
        loaded_new = {}
    end)

    local function record_prefab_load(mgr, idx, retval, source_name)
        local standby = nil
        if mgr then
            local arr = safe(function() return mgr:get_field("_enemyPrefab") end)
            if arr and arr_size(arr) > idx then
                local p = safe(function() return arr:get_element(idx) end)
                standby = p and safe(function() return p:call("get_Standby") end)
            end
        end
        local rv = (retval ~= nil) and safe(function() return sdk.to_int64(retval) end) or nil
        local loaded_ok = (standby == true) or (rv == nil) or ((rv & 0xFF) ~= 0)
        if not loaded_ok then return end
        local first = (loaded_new[idx] ~= true)
        loaded_new[idx] = true
        if first then
            logline(string.format("%s: idx=%d standby=%s at %.1fs", source_name, idx, tostring(standby), os.clock()))
            flush_log()
        end
    end

    -- Track custom EnemyTypeIndex prefabs genuinely requested in this quest via the real native entry points
    -- (x64 disassembly verified: requestLoadEnemy(EmTypes) and requestLoadEnemyIndex(EnemyTypeIndex), replacing
    -- the uncalled loadEnemyPrefab hook). Distinct hook-storage keys prevent nested call clobbering.
    local req_em_m = em_t and (em_t:get_method("requestLoadEnemy(snow.enemy.EnemyDef.EmTypes)") or em_t:get_method("requestLoadEnemy"))
    if req_em_m then
        local g_req_em = make_hook_guard("EnemyManager.requestLoadEnemy", 5)
        sdk.hook(req_em_m, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_req_em, function()
                local et = sdk.to_int64(args[3]) & 0xFFFFFFFF
                local e = NEW_BY_EMTYPE[et]
                local st = thread.get_hook_storage()
                if e then
                    st.gu_req_em_idx = e.index
                    st.gu_req_em_mgr = sdk.to_managed_object(args[2])
                else
                    st.gu_req_em_idx = nil
                    st.gu_req_em_mgr = nil
                end
            end)
        end, function(retval)
            guarded_call(g_req_em, function()
                local st = thread.get_hook_storage()
                local idx = st.gu_req_em_idx
                local mgr = st.gu_req_em_mgr
                if idx then
                    st.gu_req_em_idx = nil
                    st.gu_req_em_mgr = nil
                    record_prefab_load(mgr, idx, retval, "requestLoadEnemy")
                end
            end)
            return retval
        end)
    end
    local req_idx_m = em_t and (em_t:get_method("requestLoadEnemyIndex(snow.enemy.EnemyDef.EnemyTypeIndex)") or em_t:get_method("requestLoadEnemyIndex"))
    if req_idx_m then
        local g_req_idx = make_hook_guard("EnemyManager.requestLoadEnemyIndex", 5)
        sdk.hook(req_idx_m, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_req_idx, function()
                local idx = sdk.to_int64(args[3]) & 0xFFFFFFFF
                local st = thread.get_hook_storage()
                if NEW_BY_INDEX[idx] then
                    st.gu_req_idx = idx
                    st.gu_req_idx_mgr = sdk.to_managed_object(args[2])
                else
                    st.gu_req_idx = nil
                    st.gu_req_idx_mgr = nil
                end
            end)
        end, function(retval)
            guarded_call(g_req_idx, function()
                local st = thread.get_hook_storage()
                local idx = st.gu_req_idx
                local mgr = st.gu_req_idx_mgr
                if idx then
                    st.gu_req_idx = nil
                    st.gu_req_idx_mgr = nil
                    record_prefab_load(mgr, idx, retval, "requestLoadEnemyIndex")
                end
            end)
            return retval
        end)
    end
    logline(string.format("prefab load hooks: requestLoadEnemy=%s requestLoadEnemyIndex=%s",
        req_em_m and "hooked" or "NOT FOUND", req_idx_m and "hooked" or "NOT FOUND"))

    -- Crash-safe 1:1 paired unload (avoids exe+0x418453F from unloading never-loaded slots and avoids
    -- double-unloading once both loaded_new[idx] and _enemyPrefab[idx].Standby are cleared):
    -- unload ONLY custom indices tracked in loaded_new OR whose _enemyPrefab[idx].Standby is true.
    local function unload_loaded_new(mgr, reason)
        if not mgr then return end
        local arr = safe(function() return mgr:get_field("_enemyPrefab") end)
        local alen = arr and arr_size(arr) or 0
        local done = {}
        for _, e in ipairs(ENTITIES) do
            local was_loaded = loaded_new[e.index] == true
            local standby = false
            if arr and alen > e.index then
                local p = safe(function() return arr:get_element(e.index) end)
                local sv = p and safe(function() return p:call("get_Standby") end)
                standby = (sv == true)
            end
            if standby then
                local oku = pcall(function() mgr:call("unloadEnemyPrefabIndex(snow.enemy.EnemyDef.EnemyTypeIndex)", e.index) end)
                loaded_new[e.index] = nil
                done[#done + 1] = string.format("%d(%sS)%s", e.index, was_loaded and "L" or "", oku and "" or "!")
            elseif was_loaded then
                loaded_new[e.index] = nil
                done[#done + 1] = string.format("%d(already-unloaded)", e.index)
            end
        end
        if #done > 0 then
            logline(string.format("unload new indices after %s at %.1fs: %s", reason, os.clock(), table.concat(done, ",")))
            flush_log()
        end
    end

    for _, spec in ipairs({
        { name = "questEnd()", key = "gu_em_quest_end" },
        { name = "unloadAllEnemyPrefab()", key = "gu_em_unload_all" },
    }) do
        local m = em_t and em_t:get_method(spec.name)
        if m then
            local g_em = make_hook_guard("EnemyManager." .. spec.name, 5)
            sdk.hook(m, function(args)
                if not is_live_mutation_allowed() then return end
                guarded_call(g_em, function()
                    thread.get_hook_storage()[spec.key] = sdk.to_managed_object(args[2])
                end)
            end, function(retval)
                guarded_call(g_em, function()
                    local st = thread.get_hook_storage()
                    local mgr = st[spec.key]
                    if mgr then
                        st[spec.key] = nil
                        unload_loaded_new(mgr, "EnemyManager." .. spec.name)
                        if request_name_cache_health_check then request_name_cache_health_check("EnemyManager." .. spec.name) end
                    end
                end)
                return retval
            end)
        end
    end

    -- Quest lifecycle hooks (x64 disassembly verified):
    --   - onQuestReturn() only sets the end flag + 12s return countdown while the boss is STILL active in scene;
    --     calling unloadEnemyPrefabIndex here destroys live via.Prefab.Standby & ShellOwnerManager handles.
    --   - notifyReset() likewise fires before the scene tears down. Both are log-only; NEVER unload here.
    --   - questCancel() unloads ONLY after confirming boss_count == 0 AND QuestManager:isActiveQuest() ~= true.
    local qm_t = sdk.find_type_definition("snow.QuestManager")
    local qm_hooked = {}
    local qc_m = qm_t and qm_t:get_method("questCancel()")
    if qc_m then
        local g_qc = make_hook_guard("QuestManager.questCancel()", 5)
        sdk.hook(qc_m, function(args)
            if not is_live_mutation_allowed() then return end
            guarded_call(g_qc, function()
                thread.get_hook_storage().gu_qm_cancel = sdk.to_managed_object(args[2])
            end)
        end, function(retval)
            if not is_live_mutation_allowed() then return retval end
            guarded_call(g_qc, function()
                local st = thread.get_hook_storage()
                local qm = st.gu_qm_cancel
                st.gu_qm_cancel = nil
                qm = qm or get_singleton("snow.QuestManager")
                local mgr = get_singleton("snow.enemy.EnemyManager")
                local boss_cnt = mgr and num(safe(function() return mgr:call("getBossEnemyCount") end)) or nil
                local active = qm and safe(function() return qm:call("isActiveQuest") end)
                logline(string.format("quest hook: QuestManager.questCancel() at %.1fs (boss_cnt=%s active=%s)",
                    os.clock(), tostring(boss_cnt), tostring(active)))
                if mgr and boss_cnt == 0 and active ~= true then
                    unload_loaded_new(mgr, "QuestManager.questCancel()")
                    if request_name_cache_health_check then request_name_cache_health_check("QuestManager.questCancel()") end
                else
                    flush_log()
                end
            end)
            return retval
        end)
        qm_hooked[#qm_hooked + 1] = "questCancel()"
    end
    for _, mname in ipairs({ "notifyReset()", "onQuestReturn()" }) do
        local m = qm_t and qm_t:get_method(mname)
        if m then
            local g_qm = make_hook_guard("QuestManager." .. mname, 5)
            sdk.hook(m, function(args) end, function(retval)
                if not is_live_mutation_allowed() then return retval end
                guarded_call(g_qm, function()
                    logline(string.format("quest hook: QuestManager.%s at %.1fs (deferred; no active-scene unload)", mname, os.clock()))
                    if request_name_cache_health_check then request_name_cache_health_check("QuestManager." .. mname) end
                    flush_log()
                end)
                return retval
            end)
            qm_hooked[#qm_hooked + 1] = mname
        end
    end
    logline("quest reset hooks: " .. (#qm_hooked > 0 and table.concat(qm_hooked, ",") or "NONE"))
    flush_log()

    local gui_t = sdk.find_type_definition("snow.GuiEnemyDisplayList")
    local function grow_dword_array(gui, field, elem, add)
        local a = gui:get_field(field)
        if a == nil then return nil end
        local n = a:get_size()
        local b, berr = safe(function() return sdk.create_managed_array(elem, n + #add) end)
        if b == nil then
            logline("grow_dword_array: create_managed_array failed for " .. tostring(field) .. ": " .. tostring(berr))
            return nil
        end
        local pinned, perr = safe(function() return b:add_ref_permanent() end)
        if pinned == nil then
            logline("grow_dword_array: add_ref_permanent failed for " .. tostring(field) .. ": " .. tostring(perr))
            return nil
        end
        b = pinned
        for i = 0, n - 1 do b:write_dword(0x20 + i * 4, a:read_dword(0x20 + i * 4)) end
        for k, v in ipairs(add) do b:write_dword(0x20 + (n + k - 1) * 4, v) end
        gui:set_field(field, b)
        return n
    end
    local function extend_display(gui)
        if not CONFIG.grow_gui_display_lists then
            if not display_skip_logged then
                display_skip_logged = true
                logline("gui display lists: skipped (grow_gui_display_lists=false; prevents Guild Card OOB @ idx>=116)")
                flush_log()
            end
            return false
        end
        local sort = gui:get_field("EnemySordId")
        if sort == nil or sort:get_size() ~= CONFIG.old_len then return false end
        local boss = gui:get_field("EnemyBossDisplayList")
        local base = boss and boss:get_size() or 0
        local sorts, ets, idx = {}, {}, {}
        for k, e in ipairs(ENTITIES) do sorts[k] = base + k - 1; ets[k] = e.emtype; idx[k] = e.index end
        grow_dword_array(gui, "EnemySordId", "System.Int32", sorts)
        grow_dword_array(gui, "EnemyBossDisplayList", "snow.enemy.EnemyDef.EmTypes", ets)
        grow_dword_array(gui, "EnemyBossIndexDisplayList", "snow.enemy.EnemyDef.EnemyTypeIndex", idx)
        logline(string.format("gui display lists grown: sort %d -> %d, boss list %d -> %d", CONFIG.old_len, NEW_LEN, base, base + #ENTITIES))
        flush_log()
        return true
    end
    local gs = gui_t and gui_t:get_method("start")
    if gs then
        sdk.hook(gs, function(args)
            if not is_live_mutation_allowed() then return end
            thread.get_hook_storage().gu_gui = sdk.to_managed_object(args[2])
        end,
            function(retval)
                local st = thread.get_hook_storage()
                local g = st and st.gu_gui
                if st then st.gu_gui = nil end
                if g and is_live_mutation_allowed() then pcall(extend_display, g) end
                return retval
            end)
    end
    -- script reload after GuiEnemyDisplayList.start already ran: extend once from on_frame
    re.on_frame(function()
        if display_checked or not is_live_mutation_allowed() then return end
        local g = sdk.get_managed_singleton("snow.GuiEnemyDisplayList")
        if g == nil then return end
        display_checked = true
        pcall(extend_display, g)
    end)
end

re.on_draw_ui(function()
    if not imgui.tree_node("GU new-em inject") then return end
    imgui.text(string.format("config=%s enabled=%s dry_run=%s runtime_user=%s runs=%d step1=%s",
        CONFIG_FROM, tostring(CONFIG.enabled), tostring(CONFIG.dry_run),
        tostring(CONFIG.runtime_user), status.runs, tostring(status.step1)))
    imgui.text(string.format("entities=%d/%d (%s) | save_guard_armed=%s",
        #ENTITIES, MAX_CUSTOM_ENTITIES, ENTITIES_FROM, tostring(is_save_guard_armed())))
    if ENTITIES_ERROR ~= nil then
        local emsg = "FAIL-CLOSED (entities.json): " .. tostring(ENTITIES_ERROR)
        if not pcall(function() imgui.text_colored(emsg, 0xFF4040FF) end) then
            imgui.text(emsg)
        end
    end
    if CONFIG.enabled and not CONFIG.dry_run then
        local ready, reason = evaluate_save_guard(false)
        if not ready then
            local gmsg = "SAVE GUARD BLOCK: " .. tostring(reason)
            if not pcall(function() imgui.text_colored(gmsg, 0xFF4040FF) end) then
                imgui.text(gmsg)
            end
        else
            imgui.text("SAVE GUARD: ARMED (_G.GU_SB_INDEX_GUARD.active == true)")
        end
    end
    local ch_en, v_en = imgui.checkbox("enabled", CONFIG.enabled)
    if ch_en then
        if ENTITIES_ERROR ~= nil then
            CONFIG.enabled = false
        else
            CONFIG.enabled = v_en
            guard_state.refusal_logged = false
            guard_state.wait_logged = false
            guard_wait_frames = 0
            if v_en then status.done = false end
        end
    end
    local ch_dr, v_dr = imgui.checkbox("dry_run", CONFIG.dry_run)
    if ch_dr then
        CONFIG.dry_run = v_dr
        guard_state.refusal_logged = false
        guard_state.wait_logged = false
        guard_wait_frames = 0
        if CONFIG.enabled and not v_dr then status.done = false end
    end
    local ch_ru, v_ru = imgui.checkbox("runtime_user", CONFIG.runtime_user)
    if ch_ru then CONFIG.runtime_user = v_ru end
    local ch_et, v_et = imgui.checkbox("eti_arrays", CONFIG.eti_arrays)
    if ch_et then CONFIG.eti_arrays = v_et end
    local ch_po, v_po = imgui.checkbox("pouch", CONFIG.pouch)
    if ch_po then CONFIG.pouch = v_po end
    local ch_gd, v_gd = imgui.checkbox("grow_gui_display_lists (UNSAFE: Guild Card OOB >=116)", CONFIG.grow_gui_display_lists)
    if ch_gd then CONFIG.grow_gui_display_lists = v_gd end
    imgui.text(string.format("language=%s (resolved=%s via %s)", tostring(CONFIG.language), tostring(LAST_DETECTED_LANG_CODE), tostring(LAST_DETECTED_LANG_SRC)))
    local LANG_ORDER = { "zhs", "auto", "zht", "ja", "en" }
    if imgui.button("Cycle Language (zhs/auto/zht/ja/en)") then
        local next_lang = "zhs"
        for idx_l, code in ipairs(LANG_ORDER) do
            if code == CONFIG.language then
                next_lang = LANG_ORDER[(idx_l % #LANG_ORDER) + 1]
                break
            end
        end
        CONFIG.language = next_lang
        LAST_LANG_PROBE_T = -1e9
        refresh_client_lang_code()
    end
    if imgui.button("Save inject_config.json") then
        local _, err = safe(function()
            return json.dump_file("gu_newem/inject_config.json", {
                enabled = CONFIG.enabled,
                dry_run = CONFIG.dry_run,
                runtime_user = CONFIG.runtime_user,
                eti_arrays = CONFIG.eti_arrays,
                pouch = CONFIG.pouch,
                grow_gui_display_lists = CONFIG.grow_gui_display_lists,
                language = CONFIG.language,
            })
        end)
        status.cfg_saved = err and ("save failed: " .. err) or "saved data/gu_newem/inject_config.json"
        if not err then CONFIG_FROM = "data/gu_newem/inject_config.json" end
        flush_log()
    end
    if status.cfg_saved then imgui.text(status.cfg_saved) end
    for _, t in ipairs(TABLES) do
        imgui.text(string.format("row %d %s: %s", t.row, t.name, tostring(status.tables[t.row])))
    end
    if imgui.button("Re-run (idempotent)") then
        if ENTITIES_ERROR == nil then
            guard_state.refusal_logged = false
            guard_state.wait_logged = false
            guard_wait_frames = 0
            status.done = false
        end
    end
    imgui.tree_pop()
end)

logline("loaded; config_from=" .. CONFIG_FROM .. " enabled=" .. tostring(CONFIG.enabled) .. " dry_run=" .. tostring(CONFIG.dry_run) .. " runtime_user=" .. tostring(CONFIG.runtime_user))
