--[[
gu_sb_index_guard.lua -- REFramework autorun script, Monster Hunter Rise: Sunbreak
                         Minimal, explicit per-EnemyTypeIndex SAVE guard
                         (no save array is ever grown; per-session runtime arrays are managed separately by gu_newem_inject.lua)

WHY
  Vanilla EnemyDef.EnemyTypeIndex ends at 115 (TotalNum = 116, TDB enum definition).
  Custom entities use indices 116..127 (hard-capped at 12 entities in gu_newem_inject.lua).
  Physical save arrays have two distinct bounds:
    * snow.HunterRecordManager / HunterReocrdSaveData arrays hold 120 entries:
        TempEnemyHuntingCount        +144  System.UInt32[120]
        TempMysteryEnemyHuntingCount +152  System.UInt32[120]
        TempEnemyCaptureCount        +184  System.UInt32[120]
        TempEnemySizeMin / SizeMax   +200 / +208  System.Single[120]
      and every save BitSetFlag<EnemyTypeIndex> is 128 bits (4 x UInt32 `_Flag`, init(120)).
    * snow.gui.GuiMonsterList.EmMonsterListSaveData photo arrays hold 116 entries.
  A native store past array length is unchecked and overwrites the neighbouring heap object.
  Growing save arrays is forbidden (it alters the serialized save shape), and design_cap = 116
  matches EnemyDef.EnemyTypeIndex.TotalNum = 116 so custom entities (116..127) never pollute
  reserved HunterRecord slots 116..119 or overflow 116-entry photo arrays / 120+ / 128+ bounds.
  Per-session runtime arrays (EnemyConvertIndex, TABLES, ETI_ARRAYS, OtItemPouch) are NOT save
  arrays and are grown in memory separately by gu_newem_inject.lua.

WHAT (and what this script deliberately does NOT do)
  * TARGETS is an explicit list of exact method signatures parsed from the SDK export (name + full
    parameter list). Nothing is discovered by scanning a holder's method list, which caused an
    earlier prototype guard (every method of 12 types + constructors, ~40 hooks) to contribute
    to startup exits and hot base-class hook freezes.
  * Per call the index argument is FIRST checked fail-closed against t.design_cap (116 for all 6
    save writers, matching EnemyTypeIndex.TotalNum = 116 so custom entities 116..127 never write
    reserved slots 116..119 or overflow 116-entry photo arrays), and then against the LIVE length
    of the array(s) that method writes (when resolvable; if stores cannot resolve a live length,
    idx < 116 is permitted). On any error or unparseable index, the hook fails closed
    (SKIP_ORIGINAL when dry_run = false) and increments error_skip separately from OOB skip.
  * Out of range -> SKIP_ORIGINAL for the void writers in TARGETS (post hook not needed: the guarded
    methods return void, so nothing has to be answered). In range -> the call is passed through
    untouched.
  * Exports _G.GU_SB_INDEX_GUARD so gu_newem_inject.lua can enforce hard runtime coupling before
    enabling live entity injection.
  * CONFIG.dry_run = false by default (active F1 protection): out-of-range writes are skipped and logged.
  * Every skip is logged with method + index (`GUARD skip`) or error reason (`GUARD error-skip`); every hook body is wrapped in pcall. After CONFIG.max_errors = 5
    errors, verbose logging / live array probing is silenced while the static fail-closed design_cap check
    remains armed.
  * OtItemPouch is not touched (owned by gu_newem_inject.lua).
  * Writing a struct/object-returning method is out of scope on purpose: TARGETS holds void writers
    only, so a skipped call never has to produce a return value.

API PRECEDENTS (verified from REFramework Lua runtime conventions)
  sdk.hook(m, pre[, post]), args[1] = thread ctx, args[2] = this, args[k + 2] = param k
      (instance methods use SKIP_ORIGINAL; static methods use args[1 + k])
  sdk.to_int64(args[n]) & 0xFFFFFFFF for a value-type enum argument
  td:get_method("name(Type, Type)") exact-signature lookup
  obj:get_field(name), arr:get_size(), json.dump_file, log.info (+ print fallback)
  sdk.PreHookResult.SKIP_ORIGINAL

  OUTPUT
  reframework/data/gu_sb_index_guard/log_<session>.json  (hooks, live capacities, skips, errors)
  log.info lines (exact format strings, TAG = [gu_sb_guard]):
    installed snow.HunterRecordManager.counteEnemy(snow.enemy.EnemyDef.EnemyTypeIndex, snow.quest.EmEndType, System.Boolean, System.Boolean) arg=1 static=false
    cap snow.HunterRecordManager.counteEnemy = 120 (from self:TempEnemyHuntingCount; 6 stores: self:TempEnemyHuntingCount=120, ...)
    GUARD would skip snow.HunterRecordManager.counteEnemy idx=130 cap=120 from=self:TempEnemyHuntingCount
    GUARD skip snow.HunterRecordManager.findEnemy idx=128 cap=128 from=save:EnemyFindFlag._Flag
    GUARD pass snow.HunterRecordManager.counteEnemy idx=5 cap=120 (first in-range call)
    GUARD unknown cap snow.HunterRecordManager.counteEnemy -> call allowed (no store resolved: self:TempEnemyHuntingCount=-, ...)
    error pre snow.HunterRecordManager.counteEnemy: <message>
    disabled snow.HunterRecordManager.counteEnemy after 5 errors (hook left installed, check disabled)
]]

local TAG = "[gu_sb_guard]"
local OUT = "gu_sb_index_guard/"                  -- json.dump_file is relative to reframework/data
local INDEX_ENUM = "snow.enemy.EnemyDef.EnemyTypeIndex"
local MASK32 = 0xFFFFFFFF
local BITS_PER_WORD = 32

local CONFIG = {
    enabled = true,          -- false = install nothing (config still logged)
    dry_run = false,         -- false = actively block out-of-range save writes (F1 protection)
    save_design_cap = 120,   -- designed save array capacity (128-bit BitSet is init(120) rounded to 4 u32s)
    max_errors = 5,          -- errors of one hook before its check self-disables
    dump_secs = 5.0,         -- min seconds between json.dump_file calls
    retry_frames = 60,       -- retry a not-yet-resolved target every N frames
    max_install_attempts = 30,
    max_rows = 400,          -- skip rows kept in the json (oldest dropped)
    guard_runtime = false,   -- also guard the per-quest / per-prefab runtime arrays (see RUNTIME below)
}

-- ---------------------------------------------------------------- stores
-- A store is one serialized field of the receiver that holds an array indexed by EnemyTypeIndex.
--   from = "self" -> resolve on the hooked receiver (args[2]) or its managed singleton
--   from = "save" -> resolve on the receiver's _SaveData (HunterReocrdSaveData, +112)
--   mul  = elements per capacity unit (32 turns a bitset's UInt32[] word array into a bit count)
local function S(from, field, mul) return { from = from, path = { field }, mul = mul or 1 } end
local function S2(from, f1, f2, mul) return { from = from, path = { f1, f2 }, mul = mul or 1 } end

-- ---------------------------------------------------------------- TARGETS (save record, always on)
-- Every method below is a System.Void writer of the holder that takes the index as parameter 1
-- (SDK export, snow.HunterRecordManager). Read-only methods (isFindEnemy, isEnemyHunt*, is*Crown,
-- isCrownEnable) and updateMostHuntingEnemyTypeIndex (writes the scalar TempMostHuntMonster only) are
-- deliberately absent: they cannot corrupt an array. See docs/practice/17-save-guard-evidence.md for
-- the full classification and disassembly evidence.
local TARGETS = {
    {
        key = "counteEnemy",
        owner = "snow.HunterRecordManager",
        method = "counteEnemy(" .. INDEX_ENUM .. ", snow.quest.EmEndType, System.Boolean, System.Boolean)",
        arg = 1,
        design_cap = 116,
        -- Aligns with EnemyDef.EnemyTypeIndex.TotalNum = 116 (0..115 vanilla): although physical save arrays
        -- hold 120 entries, blocking idx >= 116 keeps custom entities (116..127) from polluting reserved slots 116..119.
        stores = {
            S("self", "TempEnemyHuntingCount"), S("self", "TempEnemyCaptureCount"),
            S("self", "TempMysteryEnemyHuntingCount"),
            S("save", "EnemyHuntingCount"), S("save", "EnemyCaptureCount"),
            S("save", "MysteryEnemyHuntingCount"),
        },
    },
    {
        key = "updateEnemySize",
        owner = "snow.HunterRecordManager",
        method = "updateEnemySize(" .. INDEX_ENUM .. ", snow.enemy.EnemyDef.EmTypes, System.Single, System.Boolean)",
        arg = 1,
        design_cap = 116,
        stores = {
            S("self", "TempEnemySizeMin"), S("self", "TempEnemySizeMax"),
            S("save", "EnemySizeMin"), S("save", "EnemySizeMax"),
        },
    },
    {
        key = "findEnemy",
        owner = "snow.HunterRecordManager",
        method = "findEnemy(" .. INDEX_ENUM .. ", System.Boolean)",
        arg = 1,
        design_cap = 116,
        -- EnemyFindFlag._Flag is 4 u32 = 128 bits (init(120)), but tightening design_cap to 116
        -- (TotalNum = 116) ensures zero save-flag writes for custom entities (116..127); minimap icon visibility
        -- for idx >= 116 is safely handled by gu_newem_inject.lua's isEnemyIconNotHide hook.
        stores = { S2("save", "EnemyFindFlag", "_Flag", BITS_PER_WORD),
                   S2("self", "TempEnemyFirstFindFlag", "_Flag", BITS_PER_WORD),
                   S2("self", "EnemyFindFlagTemp", "_Flag", BITS_PER_WORD) },
    },
    {
        key = "_subfindEnemy",
        owner = "snow.HunterRecordManager",
        method = "_subfindEnemy(" .. INDEX_ENUM .. ", System.Boolean)",
        arg = 1,
        design_cap = 116,
        -- [C] Confirmed installed in live Sunbreak TDB (re2_framework_log 2026-11-29: installed=6 pending=0).
        stores = { S2("save", "EnemyFindFlag", "_Flag", BITS_PER_WORD),
                   S2("self", "TempEnemyFirstFindFlag", "_Flag", BITS_PER_WORD),
                   S2("self", "EnemyFindFlagTemp", "_Flag", BITS_PER_WORD) },
    },
    {
        key = "deleteMonsterCustomPhoto",
        owner = "snow.gui.GuiMonsterList",
        method = "deleteMonsterCustomPhoto(System.Int32)",
        arg = 1,
        design_cap = 116,
        -- [C] SDK param name is `em_index`; RVA 0x3486660..0x34866e1 indexes three 116-entry arrays
        -- (_PhotoSwitchFlagArray / _PhotoIndexArray / _PhotoUniqueIDArray) directly by `movsxd rdx, r8d`.
        -- Vanilla 0..115 pass through untouched; >= 116 overflows (including em001_03 @ 116).
        stores = {},
    },
    {
        key = "setMonsterCustomPhotoIndex",
        owner = "snow.gui.GuiMonsterList",
        method = "setMonsterCustomPhotoIndex(System.Int32, System.Guid)",
        arg = 0, -- resolved from receiver's selected MonsterInfo._emID (+0x10), never param 1 (photo_index)
        design_cap = 116,
        -- Both GuiMonsterList.setMonsterCustomPhotoIndex & GuiManager.setMonsterCustomPhotoIndex (0x4139a0 -> 0x352b9f0)
        -- have SDK return type `System.Void` (see docs/practice/17-save-guard-evidence.md), so SKIP_ORIGINAL is ABI-safe.
        -- [C] RVA 0x352b9f0 writes the three 116-entry photo arrays at index r15 = MonsterInfo._emID (+0x10)
        -- obtained from getCurrentMonsterInfo() (0x34a0780) without bounds checking (idx >= 116 overflows).
        -- Trade-off: if getCurrentMonsterInfo() / _emID fails to read, guard fails closed for ALL monsters (incl. vanilla) -> err_skips.
        resolve_index = function(self)
            if self == nil then error("self is nil", 0) end
            local info = self:call("getCurrentMonsterInfo")
            if info == nil then error("getCurrentMonsterInfo() returned nil (no selection)", 0) end
            local em_id = info:get_field("_emID")
            if type(em_id) ~= "number" then error("MonsterInfo._emID unreadable: " .. tostring(em_id), 0) end
            return em_id
        end,
        stores = {},
    },
    -- Hunter's notes save & countEnemy bounds evidence [C]:
    --   * GuiMonsterList.setMonsterNewMark (0x809410) and setMonsterCustomPhotoShow (0x80dea0) natively
    --     enforce `cmp r8d, 74h; jge ret` (116), so no hook is needed.
    --   * HunterRecordManager.countEnemy() (RVA 0x1df7400..0x1df7a2c) loops with `ebp = 0`, halting at
    --     `0x1df799e: cmp ebp, 74h; jl 0x1df7460` (strictly 0..115), so it never accesses >= 116.
}

-- ---------------------------------------------------------------- RUNTIME (opt-in, per-quest arrays)
-- Not save data: these arrays are rebuilt per quest, but an out-of-range store corrupts the heap the
-- same way (the mechanism was proven on a 116-long array). Field names are from the SDK export; kept
-- off by default so the default guard stays save-only.
local RUNTIME = {
    {
        key = "QuestManager.updateEnemyCountData",
        owner = "snow.QuestManager",
        method = "updateEnemyCountData(" .. INDEX_ENUM .. ", snow.quest.EmEndType, System.Single, System.Boolean, System.Boolean)",
        arg = 1,
        stores = { S("self", "_EnemyCountData") },
    },
    {
        key = "EnemyManager.loadEnemyPrefab",
        owner = "snow.enemy.EnemyManager",
        method = "loadEnemyPrefab(" .. INDEX_ENUM .. ")",
        arg = 1,
        stores = { S("self", "_enemyPrefab") },
    },
}

-- ---------------------------------------------------------------- plumbing
local function safe(fn, ...)
    local ok, a = pcall(fn, ...)
    if ok then return a end
    return nil
end

local session = safe(function() return os.date("%Y%m%d_%H%M%S") end) or "unknown"
if type(session) ~= "string" then session = "unknown" end

-- The hook set: the save writers, plus the opt-in runtime writers.
-- t.label is the console identity of a target: owner + key (the full signature is in the json).
local ALL = {}
for _, t in ipairs(TARGETS) do
    t.label = t.owner .. "." .. t.key
    ALL[#ALL + 1] = t
end
if CONFIG.guard_runtime then
    for _, t in ipairs(RUNTIME) do
        t.label = t.owner .. "." .. t.key
        ALL[#ALL + 1] = t
    end
end

local ROWS = {}
local ERROR_SKIPS = {}
local ERRORS = {}
local last_dump = -1e9

local function logline(msg)
    local line = TAG .. " " .. msg
    if not pcall(function() log.info(line) end) then pcall(function() print(line) end) end
end

local function flush(force)
    local now = safe(function() return os.clock() end) or 0
    if not force and (now - last_dump) < CONFIG.dump_secs then return end
    last_dump = now
    local rows = {}
    for _, t in ipairs(ALL) do
        rows[#rows + 1] = {
            key = t.key, owner = t.owner, method = t.method, arg = t.arg,
            status = t.status, cap = t.cap, cap_from = t.cap_from,
            calls = t.calls or 0, pass = t.pass or 0, skip = t.skip or 0, error_skip = t.error_skip or 0,
            indices = t.indices or {}, errors = t.errors or 0, disabled = t.disabled or false,
        }
    end
    local doc = {
        schema = "gu_sb_index_guard.log/1", session = session, dry_run = CONFIG.dry_run,
        enabled = CONFIG.enabled, guard_runtime = CONFIG.guard_runtime,
        targets = rows, rows = ROWS, error_skips = ERROR_SKIPS, errors = ERRORS,
    }
    safe(function() return json.dump_file(OUT .. "log_" .. session .. ".json", doc) end)
end

local function note_error(t, where, err)
    t.errors = (t.errors or 0) + 1
    if #ERRORS < 64 then ERRORS[#ERRORS + 1] = { key = t.key, where = where, error = tostring(err) } end
    logline(string.format("error %s %s: %s", where, t.label or t.key, tostring(err)))
    if t.errors >= CONFIG.max_errors and not t.disabled then
        t.disabled = true
        t.status = "disabled"
        logline(string.format("disabled %s after %d errors (hook left installed, check disabled)",
            t.label or t.key, t.errors))
        flush(true)
    end
end

local function field(obj, name)
    if obj == nil then return nil end
    return safe(function() return obj:get_field(name) end)
end

local function array_len(obj, path, mul)
    local o = obj
    for i = 1, #path do
        o = field(o, path[i])
        if o == nil then return nil end
    end
    local n = safe(function() return o:get_size() end)
    if type(n) ~= "number" then return nil end
    return n * mul
end

local function singleton(name)
    return safe(function() return sdk.get_managed_singleton(name) end)
end

-- capacity(t, self): min over the stores this method writes, measured now.
-- Returns cap, source-of-the-minimum, "a=120, b=-, c=128" detail string.
local function capacity(t, self)
    local mgr = self or singleton(t.owner)
    local save = nil
    local best, best_src, parts = nil, nil, {}
    for _, s in ipairs(t.stores) do
        local holder
        if s.from == "save" then
            if save == nil then save = field(mgr, "_SaveData") or false end
            holder = (save ~= false) and save or nil
        else
            holder = mgr
        end
        local label = s.from .. ":" .. table.concat(s.path, ".")
        local n = holder and array_len(holder, s.path, s.mul) or nil
        if n ~= nil and n > 0 then
            parts[#parts + 1] = label .. "=" .. tostring(n)
            if best == nil or n < best then best, best_src = n, label end
        else
            parts[#parts + 1] = label .. "=-"
        end
    end
    if best ~= nil and CONFIG.save_design_cap and best > CONFIG.save_design_cap then
        best = CONFIG.save_design_cap
        best_src = (best_src or "?") .. "(clamped@" .. tostring(CONFIG.save_design_cap) .. ")"
    end
    return best, best_src, table.concat(parts, ", ")
end

local function record_skip(t, idx, cap, src, action)
    t.skip = (t.skip or 0) + 1
    t.indices = t.indices or {}
    t.indices[idx] = (t.indices[idx] or 0) + 1
    t.last = { idx = idx, cap = cap, from = src, action = action }
    ROWS[#ROWS + 1] = { key = t.key, idx = idx, cap = cap, from = src, action = action }
    while #ROWS > CONFIG.max_rows do table.remove(ROWS, 1) end
end

local function record_error_skip(t, reason)
    t.error_skip = (t.error_skip or 0) + 1
    ERROR_SKIPS[#ERROR_SKIPS + 1] = { key = t.key, reason = tostring(reason), action = "error-skip" }
    while #ERROR_SKIPS > CONFIG.max_rows do table.remove(ERROR_SKIPS, 1) end
end

-- ---------------------------------------------------------------- hooks
local function make_pre(t)
    return function(args)
        local skip = false
        local design_cap = t.design_cap or CONFIG.save_design_cap or 120
        local ok, err = pcall(function()
            if not CONFIG.enabled then return end
            local raw
            if t.resolve_index then
                local self_obj = safe(function() return sdk.to_managed_object(args[2]) end)
                raw = t.resolve_index(self_obj)
            else
                raw = safe(function() return sdk.to_int64(args[t.arg + (t.static and 1 or 2)]) end)
            end
            if type(raw) ~= "number" then
                error("index argument is not an integer value", 0)
            end
            local idx = raw & MASK32
            t.calls = (t.calls or 0) + 1
            -- 1. Hard fail-closed check against design_cap BEFORE live array probing (never bypasses even if degraded/unreadable)
            if idx >= design_cap then
                local action = CONFIG.dry_run and "would skip" or "skip"
                local src = "design_cap:" .. tostring(design_cap)
                if not t.disabled then
                    record_skip(t, idx, design_cap, src, action)
                    logline(string.format("GUARD %s %s idx=%d cap=%d from=%s", action, t.label, idx, design_cap, src))
                    flush(false)
                else
                    t.skip = (t.skip or 0) + 1
                end
                if not CONFIG.dry_run then skip = true end
                return
            end
            if t.disabled then return end
            -- 2. Live array capacity check (can only tighten below design_cap; never loosens above design_cap)
            if t.stores and #t.stores > 0 then
                local self = nil
                if not t.static then
                    self = safe(function() return sdk.to_managed_object(args[2]) end)
                end
                local cap, src, detail = capacity(t, self)
                if cap == nil or cap <= 0 then
                    if not t.unknown_logged then
                        t.unknown_logged = true
                        logline(string.format("GUARD unknown live cap %s (idx=%d < design_cap=%d allowed; stores: %s)",
                            t.label, idx, design_cap, detail or "?"))
                        flush(false)
                    end
                else
                    if cap > design_cap then cap = design_cap end
                    if t.cap ~= cap then
                        local move = (t.cap == nil) and "" or (tostring(t.cap) .. " -> ")
                        t.cap, t.cap_from = cap, src
                        logline(string.format("cap %s = %s%d (from %s; %d stores: %s)",
                            t.label, move, cap, tostring(src), #t.stores, detail))
                        flush(false)
                    end
                    if idx >= cap then
                        local action = CONFIG.dry_run and "would skip" or "skip"
                        record_skip(t, idx, cap, src, action)
                        logline(string.format("GUARD %s %s idx=%d cap=%d from=%s", action, t.label, idx, cap, tostring(src)))
                        if not CONFIG.dry_run then skip = true end
                        flush(false)
                        return
                    end
                end
            end
            t.pass = (t.pass or 0) + 1
            if not t.pass_logged then
                t.pass_logged = true
                logline(string.format("GUARD pass %s idx=%d cap=%d (first in-range call)", t.label, idx, t.cap or design_cap))
                flush(false)
            end
        end)
        if not ok then
            -- Fail closed on unexpected error in a save-writer guard; track separately from confirmed OOB skips
            if not CONFIG.dry_run then
                skip = true
                record_error_skip(t, err)
                logline(string.format("GUARD error-skip %s: %s", t.label or t.key, tostring(err)))
            end
            note_error(t, "pre", err)
        end
        if skip then return sdk.PreHookResult.SKIP_ORIGINAL end
    end
end

-- One hook per target, installed at most once. The install verdict is taken from the type/method
-- lookup, NEVER from sdk.hook's return value: REFramework returns nil on success, so checking the
-- return value causes false-negative "failed" logs and duplicate hook installs.
local installed, missing, hook_errors, attempts = 0, 0, 0, 0
local frame = 0
local gave_up = false

local function publish_guard_state()
    local active = (CONFIG.enabled == true
        and CONFIG.dry_run == false
        and installed == #ALL
        and #ALL > 0
        and missing == 0
        and hook_errors == 0)
    _G.GU_SB_INDEX_GUARD = {
        loaded = true,
        enabled = CONFIG.enabled,
        dry_run = CONFIG.dry_run,
        design_cap = 116,
        installed = installed,
        total = #ALL,
        missing = missing,
        hook_errors = hook_errors,
        gave_up = gave_up,
        active = active,
    }
end

local function install_pending()
    if not CONFIG.enabled then
        publish_guard_state()
        return
    end
    attempts = attempts + 1
    local still, now_installed, still_missing, still_hook_errors = 0, 0, 0, 0
    for _, t in ipairs(ALL) do
        if t.status == nil or t.status == "pending" or t.status == "type-missing"
            or t.status == "method-missing" or t.status == "hook-error" then
            local td = safe(function() return sdk.find_type_definition(t.owner) end)
            if td == nil then
                t.status = "type-missing"
                still = still + 1
                still_missing = still_missing + 1
            else
                local m = safe(function() return td:get_method(t.method) end)
                if m == nil then
                    t.status = "method-missing"
                    still = still + 1
                    still_missing = still_missing + 1
                else
                    local st = safe(function() return m:is_static() end)
                    t.static = (st == true)
                    local ok, err = pcall(sdk.hook, m, make_pre(t))
                    if ok then
                        t.status = "installed"
                        installed = installed + 1
                        now_installed = now_installed + 1
                        logline(string.format("installed %s.%s arg=%d static=%s",
                            t.owner, t.method, t.arg, tostring(t.static)))
                    else
                        t.status = "hook-error"
                        t.error = tostring(err)
                        still_hook_errors = still_hook_errors + 1
                        still = still + 1
                        logline(string.format("hook failed %s.%s: %s", t.owner, t.method, tostring(err)))
                    end
                end
            end
        end
    end
    missing = still_missing
    hook_errors = still_hook_errors
    publish_guard_state()
    if now_installed > 0 or attempts == 1 then
        logline(string.format("install attempt %d: installed=%d pending=%d attempts_left=%d dry_run=%s active=%s",
            attempts, now_installed, still, math.max(0, CONFIG.max_install_attempts - attempts),
            tostring(CONFIG.dry_run), tostring(_G.GU_SB_INDEX_GUARD and _G.GU_SB_INDEX_GUARD.active)))
    end
    flush(true)
end

publish_guard_state()
install_pending()

re.on_frame(function()
    frame = frame + 1
    if (missing > 0 or hook_errors > 0) and attempts < CONFIG.max_install_attempts
        and (frame % CONFIG.retry_frames) == 0 then
        install_pending()
    end
    if not gave_up and attempts >= CONFIG.max_install_attempts and (missing > 0 or hook_errors > 0) then
        gave_up = true
        publish_guard_state()
        logline(string.format("giving up after %d attempts: %d target(s) unresolved (the rest stays hooked)",
            attempts, missing + hook_errors))
        flush(true)
    end
    if (frame % 60) == 0 then flush(false) end
end)

logline(string.format("loaded; enabled=%s dry_run=%s active=%s targets=%d runtime=%s session=%s",
    tostring(CONFIG.enabled), tostring(CONFIG.dry_run),
    tostring(_G.GU_SB_INDEX_GUARD and _G.GU_SB_INDEX_GUARD.active),
    #ALL, tostring(CONFIG.guard_runtime), session))
flush(true)

pcall(function()
    re.on_draw_ui(function()
        if not imgui.tree_node("GU Save Index Guard (F1 Protection)") then return end
        local min_cap, max_cap = nil, nil
        local unresolved = {}
        for _, t in ipairs(ALL) do
            local c = t.design_cap or CONFIG.save_design_cap or 120
            if min_cap == nil or c < min_cap then min_cap = c end
            if max_cap == nil or c > max_cap then max_cap = c end
            if t.status ~= "installed" then
                unresolved[#unresolved + 1] = string.format("%s(%s)", t.key, tostring(t.status or "pending"))
            end
        end
        local cap_str = (min_cap == max_cap) and tostring(min_cap or CONFIG.save_design_cap) or (tostring(min_cap) .. ".." .. tostring(max_cap))
        local is_active = _G.GU_SB_INDEX_GUARD and _G.GU_SB_INDEX_GUARD.active or false
        imgui.text(string.format("enabled=%s | dry_run=%s | active=%s | effective_cap=%s (HunterRecord=116, save_design_cap=%d) | hooks=%d/%d | oob_skips=%d | err_skips=%d",
            tostring(CONFIG.enabled), tostring(CONFIG.dry_run), tostring(is_active), cap_str, CONFIG.save_design_cap,
            installed, #ALL, #ROWS, #ERROR_SKIPS))
        if gave_up or missing > 0 or hook_errors > 0 then
            local warn_msg = string.format(
                "WARNING: SAVE GUARD INCOMPLETE (%d/%d hooked, gave_up=%s) -- DO NOT SAVE ON A MAIN PROFILE! Unresolved: %s",
                installed, #ALL, tostring(gave_up), (#unresolved > 0 and table.concat(unresolved, ", ") or "none")
            )
            if not pcall(function() imgui.text_colored(warn_msg, 0xFF4040FF) end) then
                imgui.text(warn_msg)
            end
        end
        imgui.text("NOTE: HunterRecordManager & GuiMonsterList writes are blocked at idx >= 116; always play custom entities on a backed-up test save.")
        imgui.tree_pop()
    end)
end)
