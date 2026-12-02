--[[
gu_newem_seq_filter.lua -- Universal entities.json-driven EnemySequenceController filter bridge.

Monster Hunter Rise: Sunbreak (REFramework autorun).
Own code; 100% Glavenus-compatible and multi-entity safe (never hardcodes EnemyTypeIndex 116).

Purpose:
  snow.enemy.EnemySequenceController::setupFilterBit_Game switches on snow.enemy.EnemyDef.EmTypes
  to activate species/variant attack & sequence filter bits. Custom EmTypes (e.g. 1031 em007_04
  cloned from 1799 em007_07, 769 em001_03 cloned from 1 em001_00, 1026 em002_04 cloned from 2
  em002_00) are absent from vanilla switch tables and would receive empty filter bits.
  This bridge remaps ONLY EmTypes declared in reframework/data/gu_newem/entities.json to their
  filter_emtype (or src_emtype) for the duration of setupFilterBit_Game, leaving all vanilla
  monsters and unrelated third-party mods untouched.

Safety discipline:
  - Runtime method/parameter discovery before hooking (no blind assumptions if signature differs).
  - Every hook body wrapped in pcall with consecutive-error counter; auto-disables at >= 5 errors.
]]

local TAG = "[gu_newem_seq_filter]"
local OUT_DIR = "gu_newem_seq_filter/"
local MAX_ERRORS = 5

-- REFramework's sdk containers (`method:get_param_types()`, `get_methods()`, ...) are sol containers, i.e.
-- LIGHT USERDATA, not Lua tables. The repository already measured this on the overcharge controller and on
-- gu_newem_probe.lua:81-105: a bare `type(x) == "table"` guard silently discards every element, so
-- `setupFilterBit_Game` looked like it had no EmTypes parameter and the bridge logged "hook skipped".
-- Read the length first, then index 1..n with a cap: a userdata whose __index answers every key never ends
-- an ipairs loop. Both the plain-table and the userdata branches return a real Lua table.
local AS_LIST_CAP = 50000
local function as_list(x)
    if x == nil then return {} end
    if type(x) == "table" then return x end
    if type(x) ~= "userdata" then return {} end
    local out = {}
    local ok, n = pcall(function() return #x end)
    if not ok or type(n) ~= "number" then n = AS_LIST_CAP end
    if n > AS_LIST_CAP then n = AS_LIST_CAP end
    for i = 1, n do
        local okv, v = pcall(function() return x[i] end)
        if not okv or v == nil then break end
        out[#out + 1] = v
    end
    return out
end

local STATE = {
    session = os.date("%Y%m%d_%H%M%S"),
    hooked = false,
    disabled = false,
    errors = 0,
    signature = nil,
    emtype_arg_index = nil,
    remaps = {},
    log = {},
}

local function logline(msg)
    STATE.log[#STATE.log + 1] = { t = os.clock(), msg = msg }
    log.info(TAG .. " " .. msg)
    pcall(function()
        if json and type(json.dump_file) == "function" then
            json.dump_file(OUT_DIR .. "log_" .. STATE.session .. ".json", STATE)
        end
    end)
end

local function parse_slot_emtype(slot)
    if type(slot) ~= "string" then return nil end
    local sp, sv = slot:match("^em(%d%d%d)_(%d%d)$")
    if not sp or not sv then return nil end
    return (tonumber(sv) << 8) | tonumber(sp)
end

-- Load dynamic mapping from reframework/data/gu_newem/entities.json (never hardcode index 116).
local FILTER_MAP = {}
local MAP_SOURCE = "built-in"
do
    local ok, ext = pcall(function()
        if json and type(json.load_file) == "function" then
            return json.load_file("gu_newem/entities.json")
        end
        return nil
    end)
    if ok and type(ext) == "table" and #ext > 0 then
        MAP_SOURCE = "data/gu_newem/entities.json"
        for _, ent in ipairs(ext) do
            if type(ent) == "table" and type(ent.emtype) == "number" then
                local dst_et = ent.emtype
                local target_et = nil
                if type(ent.filter_emtype) == "number" then
                    target_et = ent.filter_emtype
                elseif type(ent.src_emtype) == "number" then
                    target_et = ent.src_emtype
                elseif type(ent.src) == "string" then
                    target_et = parse_slot_emtype(ent.src)
                end
                if target_et ~= nil and target_et ~= dst_et then
                    FILTER_MAP[dst_et] = target_et
                end
            end
        end
    else
        -- Safe fallback table matching our known custom entities (em001_03, em002_04, em007_04).
        FILTER_MAP[769] = 1      -- em001_03 -> em001_00
        FILTER_MAP[1026] = 2     -- em002_04 -> em002_00
        FILTER_MAP[1031] = 1799  -- em007_04 -> em007_07
    end
end

-- Locate setupFilterBit_Game and determine exact EmTypes argument slot dynamically.
-- REFramework hook args: args[1] = thread context, args[2] = `this` (instance) or arg0 (static).
local function resolve_target_method()
    local td = sdk.find_type_definition("snow.enemy.EnemySequenceController")
    if td == nil then
        return nil, nil, "type snow.enemy.EnemySequenceController not found"
    end
    local candidates = {
        "setupFilterBit_Game(snow.enemy.EnemyDef.EmTypes)",
        "setupFilterBit_Game",
    }
    local method = nil
    for _, name in ipairs(candidates) do
        local ok, m = pcall(function() return td:get_method(name) end)
        if ok and m ~= nil then
            method = m
            break
        end
    end
    if method == nil then
        return nil, nil, "method setupFilterBit_Game not found on snow.enemy.EnemySequenceController"
    end

    local is_static = false
    pcall(function() is_static = method:is_static() == true end)
    local ptypes = nil
    pcall(function() ptypes = method:get_param_types() end)

    local base_idx = is_static and 2 or 3
    local arg_idx = nil
    local param_names = {}
    -- `ptypes` is a sol container (userdata) on the live engine and a plain table only in mocks/fixtures;
    -- as_list covers both and never trusts `ipairs` on a userdata.
    for i, pt in ipairs(as_list(ptypes)) do
        local pname = "?"
        pcall(function() pname = pt:get_full_name() end)
        param_names[#param_names + 1] = pname
        if arg_idx == nil and (pname == "snow.enemy.EnemyDef.EmTypes" or pname == "System.Int32" or pname == "System.UInt32") then
            arg_idx = base_idx + (i - 1)
        end
    end
    if arg_idx == nil then
        return nil, nil, string.format("setupFilterBit_Game has no EmTypes/Int32 parameter (params=[%s])", table.concat(param_names, ", "))
    end
    local sig = string.format("snow.enemy.EnemySequenceController::%s(%s) [static=%s arg=%d]",
        tostring(method:get_name()), table.concat(param_names, ", "), tostring(is_static), arg_idx)
    return method, arg_idx, sig
end

local function install_hook()
    local method, arg_idx, info = resolve_target_method()
    if method == nil then
        logline("hook skipped: " .. tostring(info))
        return
    end
    STATE.signature = info
    STATE.emtype_arg_index = arg_idx

    local ok_hook, hook_err = pcall(function()
        sdk.hook(method, function(args)
            if STATE.disabled then return end
            local ok, err = pcall(function()
                local raw = args[arg_idx]
                if raw == nil then return end
                local et = sdk.to_int64(raw) & 0xFFFFFFFF
                local mapped = FILTER_MAP[et]
                if mapped ~= nil then
                    args[arg_idx] = sdk.to_ptr(mapped)
                    local key = tostring(et) .. "->" .. tostring(mapped)
                    local prev = STATE.remaps[key] or 0
                    STATE.remaps[key] = prev + 1
                    if prev == 0 then
                        logline("remapped EmTypes " .. key .. " on " .. tostring(STATE.signature))
                    end
                end
                STATE.errors = 0
            end)
            if not ok then
                STATE.errors = STATE.errors + 1
                logline(string.format("hook error #%d: %s", STATE.errors, tostring(err)))
                if STATE.errors >= MAX_ERRORS then
                    STATE.disabled = true
                    logline("auto-disabled after " .. MAX_ERRORS .. " consecutive errors")
                end
            end
        end, function(retval)
            return retval
        end)
    end)

    if ok_hook then
        STATE.hooked = true
        local entries = {}
        for k, v in pairs(FILTER_MAP) do entries[#entries + 1] = string.format("%d->%d", k, v) end
        table.sort(entries)
        logline(string.format("hooked %s | map (%s): [%s]", info, MAP_SOURCE, table.concat(entries, ", ")))
    else
        logline("sdk.hook failed: " .. tostring(hook_err))
    end
end

install_hook()

-- Offline selftest / live-probe handle. Plain Lua values only (no userdata, no sdk handles).
_G.GU_NEWEM_SEQ_FILTER = STATE

re.on_draw_ui(function()
    if not imgui.tree_node("GU NewEm Sequence Filter Bridge") then return end
    imgui.text(string.format("hooked=%s disabled=%s errors=%d source=%s",
        tostring(STATE.hooked), tostring(STATE.disabled), STATE.errors, MAP_SOURCE))
    if STATE.signature then imgui.text("sig: " .. STATE.signature) end
    for k, v in pairs(STATE.remaps) do
        imgui.text(string.format("  remap %s : %d call(s)", k, v))
    end
    imgui.tree_pop()
end)
