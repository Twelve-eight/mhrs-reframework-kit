--[[ gu_manual_deviant_menu.lua - Mode A Master Rank Hub/Anomaly Deviant Quest Mapper + Selector.

Safe manual play helper (manual play only, zero automation):
  - Zero automated input, zero AutoQuest UI triggers, zero auto-warp, zero force_action.
  - NEVER touches Village quests (questNo < 300000 is strictly ignored).
  - Registers a single pcall-guarded pre-hook on snow.QuestManager.questActivate(snow.LobbyManager.QuestIdentifier).
  - DEFAULT BEHAVIOR (auto_mr = false, auto_anom = false — opt-in only, #2 player-UX cleanup):
      Vanilla Hub / Anomaly / Village quests are completely untouched unless the player explicitly
      enables Auto-Map or selects a manual override in REFramework UI (standalone Deviant quests
      remain available directly at the Quest Counter via gu_deviant_quests.lua).
  - Manual override (optional, Hub/MR quests >= 300000 only) remains available in REFramework UI.
]]

local TAG = "[gu_manual_deviant_menu]"
local CFG_PATH = "gu_manual_deviant/choice.json"
local LOG_PATH = "gu_manual_deviant/log.json"
local QM_TYPE = "snow.QuestManager"
local IDENT_TYPE = "snow.LobbyManager.QuestIdentifier"

local DEVIANTS = {
    { emtype = 769,  code = "em001_03", name = "紫毒姬雌火龙 (Dreadqueen, em001_03)",   mr = 315201, mr_title = "M★1 《女王陛下伫立的庭园》(密林)",     anom = 385303, anom_title = "A★3 《怪异调查：雌火龙》(密林)" },
    { emtype = 1044, code = "em020_04", name = "铠裂将军镰蟹 (Rustrazor, em020_04)",    mr = 315302, mr_title = "M★2 《绝音利镰》(水没林)",             anom = 385308, anom_title = "A★3 《怪异调查：将军镰蟹》(水没林)" },
    { emtype = 1061, code = "em037_04", name = "白疾风迅龙 (Silverwind, em037_04)",     mr = 315306, mr_title = "M★2 《藏身密林的暗杀者》(密林)",       anom = 385406, anom_title = "A★4 《怪异调查：迅龙》(密林)" },
    { emtype = 1026, code = "em002_04", name = "黑炎王雄火龙 (Dreadking, em002_04)",    mr = 315403, mr_title = "M★3 《沉睡于古城的王者》(城塞高地)",   anom = 385504, anom_title = "A★5 《怪异调查：火龙》(熔岩洞)" },
    { emtype = 1056, code = "em032_04", name = "荒钩爪轰龙 (Grimclaw, em032_04)",       mr = 315419, mr_title = "M★3 《绝对强者》(城塞高地)",           anom = 385509, anom_title = "A★5 《怪异调查：轰龙》(沙原)" },
    { emtype = 1081, code = "em057_04", name = "金雷公雷狼龙 (Thunderlord, em057_04)",  mr = 315406, mr_title = "M★3 《无神神社的雷狼龙》(废神社)",     anom = 385506, anom_title = "A★5 《怪异调查：雷狼龙》(密林)" },
    { emtype = 1105, code = "em081_04", name = "青电主电龙 (Boltreaver, em081_04)",     mr = 315490, mr_title = "M★3 《寻找医术高超的游方医》(密林)",   anom = 385505, anom_title = "A★5 《怪异调查：电龙》(水没林)" },
    { emtype = 1084, code = "em060_04", name = "红兜青熊兽 (Redhelm, em060_04)",        mr = 315104, mr_title = "M★1 《青熊兽MR任务》(废神社)",         anom = 385100, anom_title = "A★1 《怪异调查：青熊兽》(城塞高地)" },
    { emtype = 1085, code = "em061_04", name = "大雪主白兔兽 (Snowbaron, em061_04)",    mr = 315122, mr_title = "M★1 《白兔兽MR任务》(冰封群岛)",       anom = 385106, anom_title = "A★1 《怪异调查：白兔兽》(冰封群岛)" },
    { emtype = 1043, code = "em019_04", name = "矛碎大名盾蟹 (Stonefist, em019_04)",    mr = 315100, mr_title = "M★1 《破壳的大名盾蟹》(废神社)",       anom = 385204, anom_title = "A★2 《怪异调查：大名盾蟹》(密林)" },
    { emtype = 1106, code = "em082_04", name = "天眼泡狐龙 (Soulseer, em082_04)",       mr = 315401, mr_title = "M★3 《泡狐龙MR任务》(密林)",           anom = 385502, anom_title = "A★5 《怪异调查：泡狐龙》(废神社)" },
    { emtype = 1103, code = "em079_04", name = "胧隐夜鸟 (Nightcloak, em079_04)",       mr = 315200, mr_title = "M★1 《贪吃天狗的小骚动》(密林)",       anom = 385202, anom_title = "A★2 《怪异调查：河童蛙》(废神社)" },
}

local MR_MAP = {}
local ANOM_MAP = {}
for _, d in ipairs(DEVIANTS) do
    MR_MAP[d.mr] = d
    ANOM_MAP[d.anom] = d
end

local STATE = {
    auto_mr = false,      -- Opt-in OFF by default (#2): never silently hijack vanilla MR Rathian / Hub quests
    auto_anom = false,    -- Opt-in OFF by default (#2): never silently hijack vanilla Anomaly quests
    manual_emtype = 0,    -- Optional manual override (still restricted to Hub MR quests >= 300000)
    label = string.format("Auto MR+Anomaly %d-Quest Map", #DEVIANTS),
    last_msg = "ready (opt-in OFF by default; vanilla MR/Anomaly/Village quests untouched)",
    log = {},
}

_G.GU_MANUAL_DEVIANT_MENU = STATE

local function safe(fn, ...)
    local ok, r = pcall(fn, ...)
    if ok then return r end
    return nil, r
end

local function logline(msg)
    STATE.last_msg = msg
    STATE.log[#STATE.log + 1] = { t = os.clock(), msg = msg }
    if #STATE.log > 80 then table.remove(STATE.log, 1) end
    pcall(log.info, TAG .. " " .. msg)
    pcall(json.dump_file, LOG_PATH, {
        auto_mr = STATE.auto_mr,
        auto_anom = STATE.auto_anom,
        manual_emtype = STATE.manual_emtype,
        label = STATE.label,
        rows = STATE.log,
    })
end

do
    local saved = safe(json.load_file, CFG_PATH)
    if type(saved) == "table" then
        if type(saved.auto_mr) == "boolean" then STATE.auto_mr = saved.auto_mr end
        if type(saved.auto_anom) == "boolean" then STATE.auto_anom = saved.auto_anom end
        if type(saved.manual_emtype) == "number" then STATE.manual_emtype = saved.manual_emtype end
    end
end

local function save_choice()
    pcall(json.dump_file, CFG_PATH, {
        auto_mr = STATE.auto_mr,
        auto_anom = STATE.auto_anom,
        manual_emtype = STATE.manual_emtype,
    })
end

local function read_quest_no(ident, qd)
    local n = ident and safe(function() return ident:get_field("_QuestNo") end)
    if type(n) == "number" and n > 0 then return n end
    n = qd and safe(function() return qd:get_field("_QuestNo") end)
    if type(n) == "number" and n > 0 then return n end
    return nil
end

local function fields_of(obj)
    local out = {}
    local td = obj and safe(function() return obj:get_type_definition() end)
    while td do
        for _, f in ipairs(safe(function() return td:get_fields() end) or {}) do
            if not safe(function() return f:is_static() end) then
                out[#out + 1] = { name = f:get_name(), type = safe(function() return f:get_type():get_full_name() end) }
            end
        end
        td = safe(function() return td:get_parent_type() end)
        if td and td:get_full_name() == "System.Object" then break end
    end
    return out
end

local function find_boss_array(obj, depth)
    for _, f in ipairs(fields_of(obj)) do
        local v = safe(function() return obj:get_field(f.name) end)
        if f.name == "_BossEmType" then return obj, v end
        if depth > 0 and type(v) == "userdata" and f.type and f.type:find("Quest") and not f.type:find("%[%]") then
            local h, a = find_boss_array(v, depth - 1)
            if h then return h, a end
        end
    end
    return nil, nil
end

local function resolve_target(qno)
    -- Strict rule: NEVER touch Village quests (< 300000) or unknown quest numbers
    if type(qno) ~= "number" or qno < 300000 then
        return 0, "skipped (non-MR / Village quest " .. tostring(qno) .. ")"
    end
    if STATE.manual_emtype > 0 then
        for _, d in ipairs(DEVIANTS) do
            if d.emtype == STATE.manual_emtype then
                return d.emtype, "manual -> " .. d.name
            end
        end
    end
    if STATE.auto_mr and MR_MAP[qno] then
        local d = MR_MAP[qno]
        return d.emtype, "auto MR " .. d.mr_title .. " -> " .. d.name
    end
    if STATE.auto_anom and ANOM_MAP[qno] then
        local d = ANOM_MAP[qno]
        return d.emtype, "auto Anomaly " .. d.anom_title .. " -> " .. d.name
    end
    return 0, "vanilla MR quest " .. tostring(qno)
end

local ORIG_QUEST = {}

local function read_arr0(arr)
    if type(arr) ~= "userdata" then return nil end
    local ok, v = pcall(function() return arr:get_element(0) end)
    if ok and type(v) == "number" then return v end
    ok, v = pcall(function() return arr[0] end)
    if ok and type(v) == "number" then return v end
    return nil
end

local function write_arr0(arr, val)
    if type(arr) ~= "userdata" or type(val) ~= "number" then return false, "nil" end
    local ok1, e1 = pcall(function() arr[0] = val end)
    if not ok1 then
        ok1, e1 = pcall(function() arr:call("SetValue(System.Object, System.Int32)", sdk.create_uint32(val), 0) end)
    end
    return ok1, e1
end

local function override_slot0(qno, qd, emtype)
    if qd == nil or emtype <= 0 then return false, "inactive or nil qd" end
    local h, raw = find_boss_array(qd, 2)
    if h == nil or type(raw) ~= "userdata" then return false, "no _BossEmType holder" end
    local tgt = safe(function() return h:get_field("_TgtEmType") end)
    if qno and ORIG_QUEST[qno] == nil then
        ORIG_QUEST[qno] = {
            qd = qd,
            holder = h,
            boss0 = read_arr0(raw),
            tgt0 = read_arr0(tgt),
        }
    end
    local ok1, e1 = write_arr0(raw, emtype)
    if tgt ~= nil then
        write_arr0(tgt, emtype)
    end
    return ok1, ok1 and ("slot0 -> " .. tostring(emtype)) or tostring(e1)
end

local function restore_slot0(qno)
    local orig = qno and ORIG_QUEST[qno]
    if not orig or not orig.holder then return false end
    local raw = safe(function() return orig.holder:get_field("_BossEmType") end)
    local tgt = safe(function() return orig.holder:get_field("_TgtEmType") end)
    local ok1 = false
    if orig.boss0 ~= nil then ok1 = write_arr0(raw, orig.boss0) end
    if orig.tgt0 ~= nil then write_arr0(tgt, orig.tgt0) end
    ORIG_QUEST[qno] = nil
    return ok1
end

local function restore_all_quests()
    local count = 0
    local keys = {}
    for k in pairs(ORIG_QUEST) do keys[#keys + 1] = k end
    for _, qno in ipairs(keys) do
        if restore_slot0(qno) then count = count + 1 end
    end
    return count
end

do
    local td = safe(function() return sdk.find_type_definition(QM_TYPE) end)
    local m = td and safe(function() return td:get_method("questActivate(" .. IDENT_TYPE .. ")") end)
    if m == nil then
        logline("questActivate hook: NOT FOUND")
    else
        local hook_state = { disabled = false, errs = 0 }
        local ok, err = pcall(sdk.hook, m, function(args)
            if hook_state.disabled then return end
            local ok2, e2 = pcall(function()
                local mgr = sdk.get_managed_singleton(QM_TYPE)
                local ident = safe(function() return sdk.to_valuetype(args[3], IDENT_TYPE) end)
                    or safe(function() return sdk.to_managed_object(args[3]) end)
                local qd = ident and mgr and safe(function() return mgr:call("getQuestData(" .. IDENT_TYPE .. ")", ident) end) or nil
                local qno = read_quest_no(ident, qd)
                if (qno == nil or qno <= 0) and mgr then
                    qno = safe(function() return mgr:call("get_ActiveQuestNo") end)
                        or safe(function() return mgr:call("getQuestNo") end)
                    if type(qno) == "number" and qno > 0 and qd == nil then
                        qd = safe(function() return mgr:call("getQuestData(System.Int32)", qno) end)
                    end
                end
                local emtype, why = resolve_target(qno)
                if emtype <= 0 then
                    if qno and ORIG_QUEST[qno] ~= nil then
                        local restored = restore_slot0(qno)
                        logline("questActivate q=" .. tostring(qno) .. ": restored original quest=" .. tostring(restored))
                    else
                        logline("questActivate q=" .. tostring(qno) .. ": " .. why)
                    end
                    return
                end
                local applied, msg = override_slot0(qno, qd, emtype)
                logline("questActivate q=" .. tostring(qno) .. " (" .. why .. "): " .. tostring(applied) .. " " .. tostring(msg))
            end)
            if not ok2 then
                hook_state.errs = hook_state.errs + 1
                logline("hook error #" .. hook_state.errs .. ": " .. tostring(e2))
                if hook_state.errs >= 5 then
                    hook_state.disabled = true
                    logline("hook self-disabled after 5 errors")
                end
            end
        end, function(retval) return retval end)
        logline("questActivate hook: " .. (ok and "ARMED" or ("FAIL " .. tostring(err))))
    end

    local m_end = td and safe(function() return td:get_method("onQuestEnd()") end)
        or (td and safe(function() return td:get_method("onQuestEnd") end))
    if m_end == nil then
        logline("onQuestEnd hook: NOT FOUND")
    else
        local end_state = { disabled = false, errs = 0 }
        local ok_e, err_e = pcall(sdk.hook, m_end, function(args)
            if end_state.disabled then return end
            local ok2, e2 = pcall(function()
                local n = restore_all_quests()
                if n > 0 then
                    logline("onQuestEnd: auto-restored " .. tostring(n) .. " modified quest(s)")
                end
            end)
            if not ok2 then
                end_state.errs = end_state.errs + 1
                logline("onQuestEnd hook error #" .. end_state.errs .. ": " .. tostring(e2))
                if end_state.errs >= 5 then
                    end_state.disabled = true
                    logline("onQuestEnd hook self-disabled after 5 errors")
                end
            end
        end, function(retval) return retval end)
        logline("onQuestEnd hook: " .. (ok_e and "ARMED" or ("FAIL " .. tostring(err_e))))
    end
end

re.on_draw_ui(function()
    if not imgui.tree_node(string.format("GU All-%d Deviant Master Rank Quest Map (Mode A)", #DEVIANTS)) then return end
    imgui.text("Standard: NEVER modifies Village quests. Only MR Hub / Anomaly quests.")
    imgui.text("Save Safety: ensure gu_sb_index_guard.lua (dry_run=false) is active; use backup saves for custom entities (index >= 116).")
    imgui.text("Last: " .. tostring(STATE.last_msg))
    local c1, v1 = imgui.checkbox(string.format("Auto-Map %d MR Normal Hub Quests (M★1~M★3, opt-in)", #DEVIANTS), STATE.auto_mr)
    if c1 then STATE.auto_mr = v1; save_choice(); logline("auto_mr=" .. tostring(v1)) end
    local c2, v2 = imgui.checkbox(string.format("Auto-Map %d MR Anomaly Quests (A★1~A★5, opt-in)", #DEVIANTS), STATE.auto_anom)
    if c2 then STATE.auto_anom = v2; save_choice(); logline("auto_anom=" .. tostring(v2)) end
    if imgui.button("Restore All Modified Quests Now") then
        local n = restore_all_quests()
        logline("manual restore_all_quests -> " .. tostring(n) .. " restored")
    end
    imgui.separator()
    imgui.text(string.format("%d Mapped Master Rank Quests (hunt sequentially at Hub counter):", #DEVIANTS))
    for _, d in ipairs(DEVIANTS) do
        imgui.text("  " .. d.mr_title .. "  |  " .. d.anom_title .. "  =>  " .. d.name)
    end
    imgui.separator()
    imgui.text("Optional manual override (MR Hub quests >= 300000 only):")
    if imgui.button("Clear Manual Override (Use Auto-Map)") then
        STATE.manual_emtype = 0
        save_choice()
        logline("manual override cleared")
    end
    for _, d in ipairs(DEVIANTS) do
        if imgui.button("Force MR -> " .. d.name) then
            STATE.manual_emtype = d.emtype
            save_choice()
            logline("manual override -> " .. d.name)
        end
    end
    imgui.tree_pop()
end)
