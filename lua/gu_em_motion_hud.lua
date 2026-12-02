--[[ gu_em_motion_hud.lua - on-screen + logged motion of every boss monster, with exact GU vs Rise SOURCE.
v1 (2026-10-29): one line per boss (index, EmType, layer-0 bank / motion / frame / end frame) + change log.
v2 (2026-10-29): polls only during an active quest, at most every 0.2 s.
v3 (2026-10-30): labels each motion from reframework/data/gu_em_motion_hud/labels.json.
v4 (2026-11-24): supports all 7 GU Deviants (schema gu_motion_labels/2), displays monster name + GU/Rise state name
  + live per-boss GU vs Rise move counters, and logs full summary counts per session. Read-only.
v5 (2026-11-29): always-on motion HUD (defaults to enabled = true, log_enabled = true per user preference)
  with one-click REFramework UI checkboxes to toggle HUD drawing or JSON logging on demand.
  Colours:
    GU-new    = cyan  (0xFF00FFFF) -- newly added GU motion slot (e.g. 30000+ or custom bank)
    GU-shared = green (0xFF00FF00) -- Rise slot whose animation was replaced by GU motion
    Rise      = white (0xFFFFFFFF) -- untouched vanilla Rise animation
    no labels = gray  (0xFFAAAAAA) -- entity not in labels.json
]]
local OUT = "gu_em_motion_hud/"
local session = os.date("%Y%m%d_%H%M%S")
local CONFIG = {
    enabled = true,      -- Always-on motion HUD (user preference; toggleable in REFramework UI)
    log_enabled = true,  -- Session motion transition JSON logger
}
local LOG = { schema = "gu_em_motion_hud/5", session = session, changes = {}, summary = {} }
local last, stats, dirty, last_flush, last_poll = {}, {}, false, 0, -1

_G.GU_EM_MOTION_HUD = { config = CONFIG, log = LOG }

local function safe(f) local ok, r = pcall(f); if ok then return r end return nil end
local function num(v)
    if type(v) == "number" then return v end
    if type(v) == "userdata" then return safe(function() return v:get_field("value__") end) or safe(function() return sdk.to_int64(v) end) end
    return tonumber(v)
end

local LABELS = safe(function() return json.load_file(OUT .. "labels.json") end)
local entities = (type(LABELS) == "table" and type(LABELS.entities) == "table") and LABELS.entities or {}
LOG.labels_loaded = next(entities) ~= nil
LOG.labels_built = type(LABELS) == "table" and LABELS.built or nil

local function lookup_entity(et)
    local e = entities[tostring(et)]
    if e == nil and type(et) == "number" then
        e = entities[string.format("%d", math.floor(et + 0.5))]
    end
    return e
end

local function source_of(et, bank, mot)
    local e = lookup_entity(et)
    if e == nil then return "no labels", "unlabeled", 0xFFAAAAAA, "", "" end
    local key = string.format("%d:%d", math.floor(bank + 0.5), math.floor(mot + 0.5))
    local ename = e.name or tostring(et)
    local s = e.slots and e.slots[key]
    if s == nil then
        local rstate = (type(e.riseStates) == "table" and e.riseStates[key]) or ""
        return "Rise", "rise", 0xFFFFFFFF, rstate, ename
    end
    local state = (type(s.states) == "table" and s.states[1]) or s.role or ""
    if s.src == "GU-new" then
        local tag = "GU-new" .. (s.gu and (" " .. s.gu) or "")
        return tag, "gu_new", 0xFF00FFFF, state, ename
    end
    local tag = "GU-shared" .. (s.gu and (" " .. s.gu) or "")
    return tag, "gu_shared", 0xFF00FF00, state, ename
end

local lines = {}
re.on_frame(function()
    if not CONFIG.enabled and not CONFIG.log_enabled then
        if #lines > 0 then lines = {} end
        return
    end
    local now0 = os.clock()
    if now0 - last_poll < 0.2 then return end
    last_poll = now0
    local q = sdk.get_managed_singleton("snow.QuestManager")
    if not (q and safe(function() return q:call("isActiveQuest") end) == true) then
        lines = {}
        last = {}
        stats = {}
        return
    end
    lines = {}
    local m = sdk.get_managed_singleton("snow.enemy.EnemyManager")
    if m == nil then return end
    local n = num(safe(function() return m:call("getBossEnemyCount") end)) or 0
    for i = 0, n - 1 do
        local e = safe(function() return m:call("getBossEnemy", i) end)
        if e then
            local et = num(safe(function() return e:call("get_EnemyType") end)) or -1
            local bank = num(safe(function() return e:call("getMotionBankID_Layer", 0) end)) or -1
            local mot = num(safe(function() return e:call("getMotionID_Layer", 0) end)) or -1
            local f = num(safe(function() return e:call("getMotionNowFrame_Layer", 0) end)) or -1
            local ef = num(safe(function() return e:call("getMotionEndFrame_Layer", 0) end)) or -1
            local src, kind, col, state, ename = source_of(et, bank, mot)

            local st = stats[i]
            if st == nil or st.emtype ~= et then
                st = { emtype = et, name = ename, gu_new = 0, gu_shared = 0, rise = 0, unlabeled = 0 }
                stats[i] = st
            end

            local key = bank .. ":" .. mot
            if last[i] ~= key then
                last[i] = key
                st[kind] = (st[kind] or 0) + 1
                if CONFIG.log_enabled then
                    LOG.changes[#LOG.changes + 1] = {
                        t = os.date("%H:%M:%S"),
                        clock = os.clock(),
                        boss = i,
                        emtype = et,
                        bank = bank,
                        motion = mot,
                        end_frame = ef,
                        src = src,
                        kind = kind,
                        state = state,
                    }
                    LOG.summary[tostring(et)] = {
                        name = st.name,
                        gu_new = st.gu_new,
                        gu_shared = st.gu_shared,
                        rise = st.rise,
                        unlabeled = st.unlabeled,
                    }
                    dirty = true
                end
            end

            if CONFIG.enabled then
                local gu_tot = (st.gu_new or 0) + (st.gu_shared or 0)
                local label_who = (ename ~= "" and string.format("%s(%d)", ename, et)) or string.format("ET %d", et)
                local state_part = (state ~= "" and ("  " .. state)) or ""
                lines[#lines + 1] = {
                    text = string.format(
                        "boss %d  %s  %d:%d  %.0f/%.0f  [%s]%s  (GU:%d Rise:%d)",
                        i, label_who, bank, mot, f, ef, src, state_part, gu_tot, st.rise or 0
                    ),
                    color = col,
                }
            end
        end
    end
    local now = os.clock()
    if CONFIG.log_enabled and dirty and now - last_flush > 1.0 then
        last_flush = now
        dirty = false
        pcall(function() json.dump_file(OUT .. "log_" .. session .. ".json", LOG) end)
    end
end)

if draw and draw.text then
    re.on_frame(function()
        if not CONFIG.enabled then return end
        for k, s in ipairs(lines) do
            pcall(draw.text, s.text, 420, 120 + 22 * (k - 1), s.color)
        end
    end)
end

if re and type(re.on_draw_ui) == "function" then
    re.on_draw_ui(function()
        if imgui and imgui.tree_node and imgui.tree_node("GU Motion Debug HUD (Dev)") then
            local c1, v1 = imgui.checkbox("Show Motion Debug HUD Overlay", CONFIG.enabled)
            if c1 then
                CONFIG.enabled = v1
                if not v1 then lines = {} end
            end
            local c2, v2 = imgui.checkbox("Log Motion Transitions to JSON", CONFIG.log_enabled)
            if c2 then CONFIG.log_enabled = v2 end
            imgui.tree_pop()
        end
    end)
end
