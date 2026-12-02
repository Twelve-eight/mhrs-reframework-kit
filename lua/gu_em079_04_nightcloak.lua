--[[
gu_em079_04_nightcloak.lua -- Series-Unique Mechanics Runtime Controller for our independent custom
entity `em079_04` (Nightcloak Malfestio / 胧隐夜鸟, EmType 1103, entities.json index 131, host em091_00).

Incorporates 100% of independent Elephant-Goldfish review fixes (NIGHTCLOAK-EGM-REVIEW.md B4/M4/M5/M6/SIMP-1..4):

1. Series-Unique Confusion (`混乱`) — 180-degree Hunter Movement Input Reversal:
   - Triggered ONLY for the master player (`pl:call("isMasterPlayer") == true`) inside `afterCalcDamage_DamageSide`
     (post-guard/evade resolution; B4) when hit by Nightcloak (`EmType == 1103`) Confusion melee HitIDs
     (`{59, 64, 76, 99, 100}`), Confusion scale cloud shell (`_RSID=5` / `backkicksand`), or Confusion
     Bank-02 motions (`{30004, 30005, 30008, 30009, 30012}`).
   - Heavy-hit cure (B4): ANY enemy hit dealing `>= 15` damage once `confused_age >= 0.6s` immediately
     snaps the hunter out of Confusion (prevents multi-hit wing+cloud self-cure race AND cures on any follow-up hit!).
   - Input inversion (M4): PRE-hooks `snow.player.PlayerInput.updateCmd` (RVA `0x120f220`, runs right after
     `PlPad.updatePad` fills `mNow`) with a per-frame double-invert guard; reads `al = pad:call("get_mAl")`
     (which already aliases `_mAlKey` when `_mAl == (0,0)`), writes `pad:call("set_mAl", Vector2f.new(-al.x, -al.y))`
     plus best-effort `pad:set_field("_mAlKey", ...)`, AND swaps BOTH `LU<->LD`/`LL<->LR` and `ELU<->ELD`/`ELL<->ELR`
     bits across `mPadOn`, `mPadTrg`, and `PadRel` (resolved dynamically from `snow.Pad.Button` static fields).
     Right-stick camera (`_mAr`, `_mArKey`) and all attack/guard/item buttons stay 100% untouched!
   - Item cures (M5): hooks `snow.data.DataShortcut.consumeItemFromPouch` / `consumeItem` (checks static
     `args[2]` with `args[3]` fallback) AND `snow.player.PlayerQuestBase.useItem` for exact `[C]` Rise ItemIds:
     Bitterbug (`68158139`), Herbal Medicine (`68157915`), Herbal Powder (`68157916`), Nulberry (`68157569`),
     Deodorant (`68157455`).
   - Clear non-blocking ImGui status banner while Confused showing remaining timer and cure items.

2. Authentic MHGU 3-State Optical Stealth Cloak (`光学迷彩`, `uEm079_00` ARM32 FSM parity):
   - States: `1 = Visible`, `2 = Partial Shimmer` (permanent cap once Part 0 Head/Crest breaks:
     `getPartsBreakLevels()[0] >= 1`), `3 = Full Invisibility`.
   - Fade sequencing (M6): Entering state 3 calls `fadeoutDissolve(0.5)` first and delays `setActivateDraw(false)`
     until the 0.5s fade finishes; exiting/telegraphing calls `setActivateDraw(true)` BEFORE `fadeinDissolve(0.5)`
     or `setMaterialDissolve(0.42)`.
   - 0.5s Ambush Telegraph Shimmer (`0xff2db0` parity): during `2:30001` frames `[69..99]` and `2:30011` frames `[30..57]`
     briefly shimmers (`setActivateDraw(true)` + `setMaterialDissolve(0.42)`) so hunters can counter the dive.
   - Target Camera lock-on suppression (`0xbd674` parity, M6): PRE+POST hook on
     `EnemyCharacterBase.isDispIconTargetCamera(Boolean)` using `thread.get_hook_storage()` returns `false` while
     stealthed, and `TargetCameraManager:call("UnlockTargetEnemy")` is called ONLY when `GetTargetEnemy() == enemy`.
   - Instant reveal (`vt[78]` parity, M6): Flash/Sonic/Condition (`isFlashAfter()` / `isNowAnyConditionDamage()` /
     Bank 3 stagger) OR burst damage `stealth_hp_start - cur_hp >= 120` via `get_PhysicalParam():getVital(0,0):get_Current()`.
   - Guaranteed cleanup on monster death, quest end, `MAX_ERRORS = 5` circuit breaker, and `re.on_script_reset`!

Safety discipline:
  - Every hook body is pcall-wrapped with automatic self-disable after MAX_ERRORS = 5 consecutive errors.
  - Strictly read-only toward non-1103 monsters (`em091_00` negative control guaranteed untouched).
]]

local TAG = "[gu_em079_04_nightcloak]"
local DATA_DIR = "gu_em079_04_nightcloak/"
local MAX_ERRORS = 5

local EMTYPE_NIGHTCLOAK = 1103 -- (4 << 8) | 79, gu-port-roster.tsv:82

local CFG = {
    confusion_sec = 18.0,        -- MHGU Confusion duration
    confusion_min_age_sec = 0.6, -- EGM B4: prevents multi-hit wing+cloud instant self-cure
    confusion_cure_grace_sec = 1.5,
    confusion_heavy_dmg = 15,    -- any enemy hit >= 15 dmg snaps hunter out of Confusion
    stealth_fade_sec = 0.50,     -- MHGU 30.0f fadeout/fadein
    stealth_max_sec = 10.0,      -- max continuous cloak duration before auto-reveal
    stealth_reveal_cd_sec = 12.0,-- cooldown after forced reveal (flash/stagger/burst dmg)
    stealth_anger_cd_sec = 22.0, -- periodic stealth cooldown while enraged
    stealth_burst_hp = 120,      -- burst HP loss while cloaked triggers forced reveal
    dissolve_visible = 1.0,
    dissolve_partial = 0.25,     -- State 2 Partial Shimmer (Part 0 Head/Crest broken)
    dissolve_telegraph = 0.42,   -- 0.5s ambush telegraph shimmer
    dissolve_hidden = 0.02,      -- State 3 target dissolve before setActivateDraw(false)
    poll_sec = 0.25,             -- 4 Hz stealth state poll (outside fade/telegraph)
    cleanup_sec = 1.0,
    instance_fail_limit = 5,
}

-- Exact [C] Rise ItemIds verified from itemname.msg.539100710 + ItemId.txt
local CURE_ITEM_IDS = {
    [68158139] = "Bitterbug",       -- I_Normal_0699 (MHGU canonical Confusion cure)
    [68157915] = "Herbal Medicine", -- I_Normal_0475
    [68157916] = "Herbal Powder",   -- I_Normal_0476
    [68157569] = "Nulberry",        -- I_Normal_0129
    [68157455] = "Deodorant",       -- I_Normal_0015
}

-- Bank 02 custom Nightcloak motion IDs (NIGHTCLOAK-PLAN.md §2.2)
local CONFUSION_MOTS = {
    [30004] = true, -- Confusion Scale Wing Sweep L
    [30005] = true, -- Confusion Scale Wing Sweep R
    [30008] = true, -- Wing Tornado Spin Slam
    [30009] = true, -- Tail/Foot Scale Smash
    [30012] = true, -- Aerial Confusion Wing Sweep
}
local CONFUSION_ATK_IDS = {
    [59] = true, [64] = true, [76] = true, [99] = true, [100] = true,
}
local STEALTH_ENTRY_MOTS = {
    [30001] = { mode = "ambush", cloak_end = 68, tele_start = 69, tele_end = 99, uncloak_at = 100 },
    [30003] = { mode = "flank",  cloak_end = 90, tele_start = 91, tele_end = 110, uncloak_at = 111 },
    [30011] = { mode = "aerial", cloak_end = 29, tele_start = 30, tele_end = 57, uncloak_at = 58 },
}

local STATE = {
    session = os.date("%Y%m%d_%H%M%S"),
    frame = 0,
    disabled = false,
    disabled_reason = nil,
    errors = 0,
    emtype = EMTYPE_NIGHTCLOAK,
    emtype_source = "default-1103",
    hooks = {
        input_cmd = false,
        damage_after = false,
        item_cure = false,
        target_cam_icon = false,
    },
    confusion = {
        active = false,
        start_t = 0,
        until_t = 0,
        grace_until_t = 0,
        inflicted_count = 0,
        cured_count = 0,
        last_cure_reason = nil,
        inversions_applied = 0,
        first_telemetry_logged = false,
    },
    stealth = {
        enters = 0,
        telegraphs = 0,
        reveals = 0,
        part0_downgrades = 0,
        cam_unlocks = 0,
        icon_suppressions = 0,
        first_telemetry_logged = false,
    },
    instances = {},
    log = {},
}

_G.GU_EM079_04_NIGHTCLOAK = STATE

local REFS = {}
local STEALTH_BY_ADDR = {} -- int64 addr -> stealth_state (1/2/3) for zero-alloc hook lookup

-- Monotonic delta-accumulator clock (identical proven pattern to Boltreaver l5-v3)
local CLOCK = { t = nil, last_raw = nil, stall = 0 }
local function now_sec()
    local raw = os.clock()
    if CLOCK.t == nil then
        CLOCK.t = raw; CLOCK.last_raw = raw; CLOCK.stall = 0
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
    if ok then return res end
    return nil
end

local function to_num(v)
    if type(v) == "number" then return v end
    if type(v) == "boolean" then return v and 1 or 0 end
    if v ~= nil and type(v) ~= "string" then
        local m = safe(function() return v:get_field("m_value") end)
        if type(m) == "number" then return m end
    end
    return tonumber(tostring(v))
end

local TYPE_ECB = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.enemy.EnemyCharacterBase") end) or nil
local TYPE_ESB = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.shell.EnemyShellBase") end) or nil
local TYPE_PI  = sdk and sdk.typeof and safe(function() return sdk.typeof("snow.player.PlayerInput") end) or nil

local function get_component(go, typeof_t)
    if not go or not typeof_t then return nil end
    return safe(function() return go:call("getComponent(System.Type)", typeof_t) end)
end

local push_log, save_state, cleanup_all

push_log = function(msg)
    STATE.log[#STATE.log + 1] = { frame = STATE.frame, msg = tostring(msg) }
    while #STATE.log > 200 do table.remove(STATE.log, 1) end
    safe(function() log.info(TAG .. " " .. tostring(msg)) end)
end

save_state = function()
    safe(function()
        if json and type(json.dump_file) == "function" then
            json.dump_file(DATA_DIR .. "state_" .. STATE.session .. ".json", {
                session = STATE.session, frame = STATE.frame, disabled = STATE.disabled,
                disabled_reason = STATE.disabled_reason, errors = STATE.errors,
                emtype = STATE.emtype, emtype_source = STATE.emtype_source,
                hooks = STATE.hooks, confusion = STATE.confusion, stealth = STATE.stealth,
                instances = STATE.instances, log = STATE.log,
            })
        end
    end)
end

local function disable(reason)
    if STATE.disabled then return end
    STATE.disabled = true
    STATE.disabled_reason = tostring(reason)
    push_log("DISABLED after " .. tostring(MAX_ERRORS) .. " consecutive errors: " .. tostring(reason))
    if cleanup_all then safe(cleanup_all) end
    save_state()
end

local function record_error(label, err)
    STATE.errors = STATE.errors + 1
    push_log(string.format("error %d/%d in %s: %s", STATE.errors, MAX_ERRORS, label, tostring(err)))
    if STATE.errors >= MAX_ERRORS then disable(label .. ": " .. tostring(err)) end
end

local function reset_error_streak()
    STATE.errors = 0
end

local function resolve_emtype()
    local ok, list = pcall(function()
        if json and type(json.load_file) == "function" then
            return json.load_file("gu_newem/entities.json")
        end
        return nil
    end)
    if ok and type(list) == "table" then
        for _, ent in ipairs(list) do
            if type(ent) == "table" and ent.dst == "em079_04" and type(ent.emtype) == "number" then
                STATE.emtype = ent.emtype
                STATE.emtype_source = "data/gu_newem/entities.json:em079_04"
                return
            end
        end
    end
    STATE.emtype = EMTYPE_NIGHTCLOAK
    STATE.emtype_source = "fallback-1103"
end

-- ---------------------------------------------------------------- Pad bitmasks (resolved dynamically from TDB)
local PAD_BITS = { resolved = false, LU = nil, LD = nil, LL = nil, LR = nil, ELU = nil, ELD = nil, ELL = nil, ELR = nil }
local function resolve_pad_bits()
    if PAD_BITS.resolved then return end
    PAD_BITS.resolved = true
    if not sdk or type(sdk.find_type_definition) ~= "function" then return end
    local td = safe(function() return sdk.find_type_definition("snow.Pad.Button") end)
    if not td then return end
    for _, name in ipairs({ "LU", "LD", "LL", "LR", "ELU", "ELD", "ELL", "ELR" }) do
        local f = safe(function() return td:get_field(name) end)
        if f then
            local v = to_num(safe(function() return f:get_data(nil) end))
            if v ~= nil and v > 0 and (v & (v - 1)) == 0 then
                PAD_BITS[name] = v
            end
        end
    end
end

local function swap_pair(mask, a, b)
    if not a or not b then return mask end
    local has_a = (mask & a) ~= 0
    local has_b = (mask & b) ~= 0
    if has_a == has_b then return mask end
    return mask ~ (a | b)
end

local function invert_pad_mask(mask)
    if type(mask) ~= "number" then return mask end
    local out = swap_pair(mask, PAD_BITS.LU, PAD_BITS.LD)
    out = swap_pair(out, PAD_BITS.LL, PAD_BITS.LR)
    out = swap_pair(out, PAD_BITS.ELU, PAD_BITS.ELD)
    out = swap_pair(out, PAD_BITS.ELL, PAD_BITS.ELR)
    return out
end

-- ---------------------------------------------------------------- Confusion state helpers
local MASTER_CACHE = { pl = nil, input_ptr = nil, last_resolve_t = -10 }

local function resolve_master_player(now)
    if MASTER_CACHE.input_ptr ~= nil and (now - MASTER_CACHE.last_resolve_t) < 2.0 then
        return MASTER_CACHE.pl, MASTER_CACHE.input_ptr
    end
    MASTER_CACHE.last_resolve_t = now
    local pm = safe(function() return sdk.get_managed_singleton("snow.player.PlayerManager") end)
    if not pm then MASTER_CACHE.pl = nil; MASTER_CACHE.input_ptr = nil; return nil, nil end
    local pl = safe(function() return pm:call("findMasterPlayer") end)
    if not pl then MASTER_CACHE.pl = nil; MASTER_CACHE.input_ptr = nil; return nil, nil end
    MASTER_CACHE.pl = pl
    local go = safe(function() return pl:call("get_GameObject") end)
    local inp = go and get_component(go, TYPE_PI) or nil
    if inp then
        MASTER_CACHE.input_ptr = safe(function() return sdk.to_int64(inp) end) or safe(function() return inp:get_address() end)
    end
    return MASTER_CACHE.pl, MASTER_CACHE.input_ptr
end

local function is_in_active_quest()
    local qm = safe(function() return sdk.get_managed_singleton("snow.QuestManager") end)
    if not qm then return true end -- allow mock harnesses without QuestManager
    local st = to_num(safe(function() return qm:call("get_Status") end))
    if st == nil then return true end
    return st == 2
end

local function clear_confusion(reason, now)
    if not STATE.confusion.active then return false end
    STATE.confusion.active = false
    STATE.confusion.until_t = 0
    STATE.confusion.grace_until_t = (now or now_sec()) + CFG.confusion_cure_grace_sec
    STATE.confusion.cured_count = STATE.confusion.cured_count + 1
    STATE.confusion.last_cure_reason = tostring(reason)
    push_log("Confusion CURED (" .. tostring(reason) .. ")")
    return true
end

local function inflict_confusion(source_tag, now)
    now = now or now_sec()
    if now < (STATE.confusion.grace_until_t or 0) then return false end
    if STATE.confusion.active then
        -- Refresh duration without resetting start_t (so heavy-hit cure stays armed!)
        STATE.confusion.until_t = now + CFG.confusion_sec
        return true
    end
    STATE.confusion.active = true
    STATE.confusion.start_t = now
    STATE.confusion.until_t = now + CFG.confusion_sec
    STATE.confusion.inflicted_count = STATE.confusion.inflicted_count + 1
    push_log(string.format("Confusion INFLICTED by %s (%.1fs)", tostring(source_tag), CFG.confusion_sec))
    return true
end

-- ---------------------------------------------------------------- Stealth visual & camera helpers
local function read_enemy_hp(ent)
    local pp = safe(function() return ent:call("get_PhysicalParam") end)
    if not pp then return nil end
    local v = safe(function() return pp:call("getVital", 0, 0) end)
    if not v then return nil end
    return to_num(safe(function() return v:call("get_Current") end))
end

local function read_part0_broken(ent)
    local arr = safe(function() return ent:call("getPartsBreakLevels") end)
    if arr == nil then return false end
    local v = safe(function() return arr:call("get_element", 0) end)
    if v == nil then v = safe(function() return arr:get_element(0) end) end
    if v == nil then v = safe(function() return arr[0] end) end
    if v == nil and type(arr) == "table" then v = arr[1] end
    return (to_num(v) or 0) >= 1
end

local function unlock_target_cam_if_locked(ent)
    local tcm = safe(function() return sdk.get_managed_singleton("snow.camera.TargetCameraManager") end)
    if not tcm then return false end
    local cur = safe(function() return tcm:call("GetTargetEnemy") end)
    if cur == nil then return false end
    local cur_addr = safe(function() return cur:get_address() end) or cur
    local ent_addr = safe(function() return ent:get_address() end) or ent
    if cur_addr == ent_addr then
        local ok = pcall(function() tcm:call("UnlockTargetEnemy") end)
        if ok then
            STATE.stealth.cam_unlocks = STATE.stealth.cam_unlocks + 1
            return true
        end
    end
    return false
end

local function apply_stealth_visual(ent, inst, mode, now)
    -- mode: "visible" (1), "partial" (2), "fade_out" (3 fading), "hidden" (3 invisible), "telegraph" (shimmer)
    if inst.visual_mode == mode then return end
    if mode == "visible" then
        safe(function() ent:call("setActivateDraw", true) end)
        if inst.visual_mode == "hidden" or inst.visual_mode == "fade_out" or inst.visual_mode == "partial" then
            local ok = pcall(function() ent:call("fadeinDissolve", CFG.stealth_fade_sec) end)
            if not ok then safe(function() ent:call("setMaterialDissolve", CFG.dissolve_visible) end) end
        else
            safe(function() ent:call("setMaterialDissolve", CFG.dissolve_visible) end)
        end
    elseif mode == "partial" then
        safe(function() ent:call("setActivateDraw", true) end)
        safe(function() ent:call("setMaterialDissolve", CFG.dissolve_partial) end)
    elseif mode == "fade_out" then
        safe(function() ent:call("setActivateDraw", true) end)
        local ok = pcall(function() ent:call("fadeoutDissolve", CFG.stealth_fade_sec) end)
        if not ok then safe(function() ent:call("setMaterialDissolve", CFG.dissolve_hidden) end) end
        inst.fade_done_t = now + CFG.stealth_fade_sec
    elseif mode == "hidden" then
        safe(function() ent:call("setMaterialDissolve", CFG.dissolve_hidden) end)
        safe(function() ent:call("setActivateDraw", false) end)
    elseif mode == "telegraph" then
        safe(function() ent:call("setActivateDraw", true) end)
        safe(function() ent:call("setMaterialDissolve", CFG.dissolve_telegraph) end)
    end
    inst.visual_mode = mode
end

local function enter_stealth(ent, inst, key, reason, now)
    local p0 = read_part0_broken(ent)
    if p0 and not inst.part0_broken then
        inst.part0_broken = true
        STATE.stealth.part0_downgrades = STATE.stealth.part0_downgrades + 1
        push_log("Part 0 Head/Crest broken -> Stealth permanently capped at State 2 (Partial Shimmer)")
    end
    local target_state = p0 and 2 or 3
    if inst.stealth_state == target_state then return end
    inst.stealth_state = target_state
    inst.stealth_start_t = now
    inst.stealth_hp_start = read_enemy_hp(ent)
    if inst.addr then STEALTH_BY_ADDR[inst.addr] = target_state end
    STATE.stealth.enters = STATE.stealth.enters + 1
    if target_state == 3 then
        apply_stealth_visual(ent, inst, "fade_out", now)
    else
        apply_stealth_visual(ent, inst, "partial", now)
    end
    local unlocked = unlock_target_cam_if_locked(ent)
    if not STATE.stealth.first_telemetry_logged then
        STATE.stealth.first_telemetry_logged = true
        local dv = safe(function() return ent:call("get_DissolveValue") end)
        push_log(string.format("first_stealth_telemetry state=%d reason=%s dissolve=%s cam_unlocked=%s",
            target_state, tostring(reason), tostring(dv), tostring(unlocked)))
    else
        push_log(string.format("stealth enter state=%d reason=%s key=%s", target_state, tostring(reason), key))
    end
end

local function reveal_stealth(ent, inst, key, reason, now, apply_cd)
    if inst.stealth_state == 1 and inst.visual_mode == "visible" then return end
    inst.stealth_state = 1
    inst.stealth_start_t = nil
    inst.fade_done_t = nil
    inst.stealth_hp_start = nil
    if apply_cd then
        inst.reveal_cd_until_t = now + CFG.stealth_reveal_cd_sec
    end
    if inst.addr then STEALTH_BY_ADDR[inst.addr] = 1 end
    apply_stealth_visual(ent, inst, "visible", now)
    STATE.stealth.reveals = STATE.stealth.reveals + 1
    push_log(string.format("stealth reveal (%s) key=%s", tostring(reason), key))
end

cleanup_all = function()
    clear_confusion("cleanup", now_sec())
    for key, ent in pairs(REFS) do
        safe(function() ent:call("setActivateDraw", true) end)
        safe(function() ent:call("setMaterialDissolve", CFG.dissolve_visible) end)
        REFS[key] = nil
    end
    for k in pairs(STEALTH_BY_ADDR) do STEALTH_BY_ADDR[k] = nil end
    STATE.instances = {}
end

-- ---------------------------------------------------------------- Per-instance Stealth FSM tick
local function ensure_instance(ent, key, now)
    local inst = STATE.instances[key]
    if inst == nil then
        local addr = safe(function() return sdk.to_int64(ent) end) or safe(function() return ent:get_address() end)
        inst = {
            key = key, addr = addr, seen_t = now, last_poll_t = -10,
            stealth_state = 1, visual_mode = "visible", part0_broken = false,
            stealth_start_t = nil, fade_done_t = nil, stealth_hp_start = nil,
            reveal_cd_until_t = 0, anger_cd_until_t = 0, fail_count = 0,
        }
        STATE.instances[key] = inst
        if addr then STEALTH_BY_ADDR[addr] = 1 end
        -- P0-1/P0-2 fix (2026-11-27 replay 20.50 forensics): disable verbatim Aknosom via.motion.Chain
        -- physics (Combwing_vib_add / L/R_Wing_15 / Tail_03) on Nightcloak so ear tufts and wing primaries never whip.
        local chain_disabled = false
        local chain_t = safe(function() return sdk.typeof("via.motion.Chain") end)
        local go = safe(function() return ent:call("get_GameObject") end)
        if go and chain_t then
            local ch = get_component(go, chain_t)
            if ch then
                local ok_dis = pcall(function() ch:call("set_Enabled", false) end)
                chain_disabled = ok_dis
            end
        end
        inst.chain_disabled = chain_disabled
        push_log("enter Nightcloak key=" .. key .. " chain_disabled=" .. tostring(chain_disabled))
    end
    REFS[key] = ent
    return inst
end

local function tick_nightcloak(ent, key, now)
    local inst = ensure_instance(ent, key, now)
    inst.seen_t = now

    local bank = to_num(safe(function() return ent:call("getMotionBankID_Layer", 0) end))
    local mot  = to_num(safe(function() return ent:call("getMotionID_Layer", 0) end))
    local mfrm = to_num(safe(function() return ent:call("getMotionNowFrame_Layer", 0) end)) or 0

    -- 1. Check forced reveal triggers immediately (Flash / Sonic / Condition / Bank 3 stagger / Burst HP >= 120)
    if inst.stealth_state >= 2 then
        local cond = (safe(function() return ent:call("isFlashAfter") end) == true)
            or (safe(function() return ent:call("isNowAnyConditionDamage") end) == true)
            or (bank == 3)
        if cond then
            reveal_stealth(ent, inst, key, "flash_or_stagger", now, true)
            return
        end
        if inst.stealth_hp_start ~= nil then
            local cur_hp = read_enemy_hp(ent)
            if cur_hp ~= nil and (inst.stealth_hp_start - cur_hp) >= CFG.stealth_burst_hp then
                reveal_stealth(ent, inst, key, "burst_damage_120", now, true)
                return
            end
        end
        if inst.stealth_start_t ~= nil and (now - inst.stealth_start_t) >= CFG.stealth_max_sec then
            reveal_stealth(ent, inst, key, "max_duration_10s", now, true)
            return
        end
        -- Downgrade live if Part 0 breaks while cloaked!
        if inst.stealth_state == 3 and read_part0_broken(ent) then
            inst.part0_broken = true
            inst.stealth_state = 2
            inst.fade_done_t = nil
            if inst.addr then STEALTH_BY_ADDR[inst.addr] = 2 end
            STATE.stealth.part0_downgrades = STATE.stealth.part0_downgrades + 1
            apply_stealth_visual(ent, inst, "partial", now)
            push_log("Part 0 broken mid-stealth -> downgraded 3 -> 2 (Partial Shimmer)")
        end
    end

    -- 2. Stealth attack choreography (Ambush Dive 30001, Flank 30003, Aerial Swoop 30011)
    local rule = (bank == 2 and mot) and STEALTH_ENTRY_MOTS[mot] or nil
    if rule then
        if mfrm <= rule.cloak_end then
            if now >= (inst.reveal_cd_until_t or 0) then
                enter_stealth(ent, inst, key, "mot_" .. tostring(mot), now)
            end
        elseif mfrm >= rule.tele_start and mfrm <= rule.tele_end then
            if inst.stealth_state >= 2 and inst.visual_mode ~= "telegraph" then
                STATE.stealth.telegraphs = STATE.stealth.telegraphs + 1
                apply_stealth_visual(ent, inst, "telegraph", now)
            end
        elseif mfrm >= rule.uncloak_at then
            if inst.stealth_state >= 2 then
                reveal_stealth(ent, inst, key, "ambush_strike_complete", now, false)
            end
        end
    end

    -- 3. Complete 0.5s fadeout -> setActivateDraw(false) transition cleanly (EGM M6!)
    if inst.stealth_state == 3 and inst.visual_mode == "fade_out" and inst.fade_done_t ~= nil and now >= inst.fade_done_t then
        apply_stealth_visual(ent, inst, "hidden", now)
    end

    -- 4. Periodic 4Hz poll: enraged stealth entry & target-cam check (EGM SIMP-4)
    if (now - inst.last_poll_t) >= CFG.poll_sec then
        inst.last_poll_t = now
        if inst.stealth_state == 1 and not rule and now >= (inst.reveal_cd_until_t or 0) and now >= (inst.anger_cd_until_t or 0) then
            if safe(function() return ent:call("isAngerLead") end) == true then
                inst.anger_cd_until_t = now + CFG.stealth_anger_cd_sec
                enter_stealth(ent, inst, key, "enraged_cloak", now)
            end
        elseif inst.stealth_state >= 2 then
            unlock_target_cam_if_locked(ent)
        end
    end
end

-- ---------------------------------------------------------------- Hook 1: PlayerInput.updateCmd (PRE) — Confusion 180-deg Inversion
local last_inverted_frame = -1

local function install_input_hook()
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then return false end
    local td = safe(function() return sdk.find_type_definition("snow.player.PlayerInput") end)
    if not td then return false end
    local m = safe(function() return td:get_method("updateCmd") end)
    if not m then return false end
    local ok = pcall(sdk.hook, m,
        function(args)
            if STATE.disabled or not STATE.confusion.active then return end
            if STATE.frame == last_inverted_frame then return end -- EGM M4: double-invert guard
            local ok_b, err = pcall(function()
                if not is_in_active_quest() then return end
                local now = now_sec()
                local pl, master_ptr = resolve_master_player(now)
                if not master_ptr then return end
                local this_ptr = safe(function() return sdk.to_int64(args[2]) end)
                if this_ptr ~= master_ptr then return end
                if pl and safe(function() return pl:call("isDie") end) == true then
                    clear_confusion("player_died", now)
                    return
                end
                local inp = sdk.to_managed_object(args[2])
                if not inp then return end
                local pad = safe(function() return inp:call("get_mNow") end)
                if not pad then return end

                resolve_pad_bits()
                local orig_al = safe(function() return pad:call("get_mAl") end)
                local inv_al_ok = false
                if orig_al ~= nil and type(orig_al.x) == "number" and type(orig_al.y) == "number" then
                    if orig_al.x ~= 0 or orig_al.y ~= 0 then
                        local v2 = (Vector2f and type(Vector2f.new) == "function")
                            and safe(function() return Vector2f.new(-orig_al.x, -orig_al.y) end)
                            or { x = -orig_al.x, y = -orig_al.y }
                        inv_al_ok = pcall(function() pad:call("set_mAl", v2) end)
                    end
                end
                local orig_alk = safe(function() return pad:get_field("_mAlKey") end)
                if orig_alk ~= nil and type(orig_alk.x) == "number" and type(orig_alk.y) == "number" then
                    if orig_alk.x ~= 0 or orig_alk.y ~= 0 then
                        local v2k = (Vector2f and type(Vector2f.new) == "function")
                            and safe(function() return Vector2f.new(-orig_alk.x, -orig_alk.y) end)
                            or { x = -orig_alk.x, y = -orig_alk.y }
                        pcall(function() pad:set_field("_mAlKey", v2k) end)
                    end
                end

                local on_v  = to_num(safe(function() return pad:call("get_mPadOn") end))
                local trg_v = to_num(safe(function() return pad:call("get_mPadTrg") end))
                local rel_v = to_num(safe(function() return pad:call("get_PadRel") end))
                if on_v ~= nil then
                    local inv_on = invert_pad_mask(on_v)
                    if inv_on ~= on_v then pcall(function() pad:call("set_mPadOn", inv_on) end) end
                end
                if trg_v ~= nil then
                    local inv_trg = invert_pad_mask(trg_v)
                    if inv_trg ~= trg_v then pcall(function() pad:call("set_mPadTrg", inv_trg) end) end
                end
                if rel_v ~= nil then
                    local inv_rel = invert_pad_mask(rel_v)
                    if inv_rel ~= rel_v then pcall(function() pad:call("set_PadRel", inv_rel) end) end
                end

                last_inverted_frame = STATE.frame
                STATE.confusion.inversions_applied = STATE.confusion.inversions_applied + 1
                if not STATE.confusion.first_telemetry_logged then
                    STATE.confusion.first_telemetry_logged = true
                    push_log(string.format("first_confusion_telemetry set_mAl=%s on=0x%x pad_bits=%s",
                        tostring(inv_al_ok), on_v or 0, tostring(PAD_BITS.LU ~= nil)))
                end
            end)
            if not ok_b then record_error("input_cmd", err) end
        end,
        function(retval) return retval end
    )
    STATE.hooks.input_cmd = ok
    return ok
end

-- ---------------------------------------------------------------- Hook 2: PlayerQuestBase.afterCalcDamage_DamageSide — Confusion Inflict & Heavy-Hit Cure
local function resolve_attack_info(hit)
    local shape = safe(function() return hit:call("get_AttackData") end)
    local owner_type = shape and to_num(safe(function() return shape:call("get_OwnerType") end)) or nil
    local rs, rs_name, rs_id = nil, nil, nil
    local cur = shape
    for _ = 1, 8 do
        if not cur then break end
        cur = safe(function() return cur:call("get_ParentUserData") end)
        if not cur then break end
        local tn = safe(function() return cur:get_type_definition():get_full_name() end) or ""
        if tn:find("AttackRSData", 1, true) then
            rs = cur
            rs_name = safe(function() return cur:call("get_Name") end)
            rs_id = to_num(safe(function() return cur:get_field("_RSID") end))
                or to_num(safe(function() return cur:get_field("_ID") end))
            break
        end
    end
    local dmg = 0
    if rs then
        dmg = to_num(safe(function() return rs:get_field("<Damage>k__BackingField") end))
            or to_num(safe(function() return rs:get_field("_BaseDamage") end)) or 0
    end
    local go = safe(function() return hit:call("get_AttackObject") end)
    local enemy = nil
    local is_shell = false
    if go then
        enemy = get_component(go, TYPE_ECB)
        if not enemy then
            local sh = get_component(go, TYPE_ESB)
            if sh then
                is_shell = true
                enemy = safe(function() return sh:call("get_ParentEnemy") end)
            end
        end
    end
    local emtype = enemy and to_num(safe(function() return enemy:call("get_EnemyType") end)) or nil
    return enemy, emtype, is_shell, owner_type, rs_id, tostring(rs_name or ""), dmg
end

local function install_damage_hook()
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then return false end
    local td = safe(function() return sdk.find_type_definition("snow.player.PlayerQuestBase") end)
    if not td then return false end
    local m = safe(function() return td:get_method("afterCalcDamage_DamageSide") end)
        or safe(function() return td:get_method("checkCalcDamage_DamageSide") end)
    if not m then return false end
    local ok = pcall(sdk.hook, m,
        function(args)
            if STATE.disabled then return end
            local ok_b, err = pcall(function()
                local pl = sdk.to_managed_object(args[2])
                if not pl then return end
                -- EGM B4: strictly gate on master player!
                if safe(function() return pl:call("isMasterPlayer") end) ~= true then return end
                -- Locate HitInfo in args[3] or args[4] (afterCalcDamage_DamageSide passes AfterCalcInfo in args[3], HitInfo in args[4])
                local hit = sdk.to_managed_object(args[4])
                local calc_info = sdk.to_managed_object(args[3])
                if not hit or not safe(function() return hit:call("get_AttackData") end) then
                    hit = calc_info
                    calc_info = nil
                end
                if not hit then return end

                local enemy, emtype, is_shell, owner_type, rs_id, rs_name, base_dmg = resolve_attack_info(hit)
                if owner_type ~= 1 and owner_type ~= 2 then return end
                -- Guard/evade check via AfterCalcInfo if present
                if calc_info then
                    local guarded = safe(function() return calc_info:call("get_IsGuard") end) == true
                    if guarded then return end
                end
                local actual_dmg = base_dmg
                if calc_info then
                    local fd = to_num(safe(function() return calc_info:call("get_FinalDamage") end))
                    if fd ~= nil and fd > 0 then actual_dmg = fd end
                end

                local now = now_sec()
                -- EGM B4: Check heavy-hit cure FIRST on ANY enemy hit >= 15 dmg once confused_age >= 0.6s!
                if STATE.confusion.active and actual_dmg >= CFG.confusion_heavy_dmg
                   and (now - (STATE.confusion.start_t or 0)) >= CFG.confusion_min_age_sec then
                    clear_confusion("heavy_hit_dmg_" .. tostring(actual_dmg), now)
                    return
                end

                -- Only Nightcloak (EmType == 1103) can inflict Confusion!
                if emtype ~= STATE.emtype then return end
                local is_confusion = false
                if is_shell then
                    local lname = rs_name:lower()
                    if rs_id == 5 or lname:find("backkicksand", 1, true) or lname:find("confusion", 1, true) or lname:find("土砂", 1, true) then
                        is_confusion = true
                    end
                else
                    if rs_id ~= nil and CONFUSION_ATK_IDS[rs_id] then
                        is_confusion = true
                    elseif enemy then
                        local bank = to_num(safe(function() return enemy:call("getMotionBankID_Layer", 0) end))
                        local mot  = to_num(safe(function() return enemy:call("getMotionID_Layer", 0) end))
                        if bank == 2 and mot and CONFUSION_MOTS[mot] then
                            is_confusion = true
                        end
                    end
                end
                if is_confusion then
                    inflict_confusion(is_shell and ("shell_" .. tostring(rs_id)) or ("melee_" .. tostring(rs_id)), now)
                end
            end)
            if not ok_b then record_error("damage_after", err) end
        end,
        function(retval) return retval end
    )
    STATE.hooks.damage_after = ok
    return ok
end

-- ---------------------------------------------------------------- Hook 3: Item Cure (DataShortcut + PlayerQuestBase.useItem)
local function check_item_id_cure(args, source_label)
    if STATE.disabled or not STATE.confusion.active then return end
    local ok_b, err = pcall(function()
        -- Static DataShortcut: args[2] = ItemId (0x0410xxxx), instance useItem: args[3] = ItemId
        for _, idx in ipairs({ 2, 3, 4 }) do
            local raw = args[idx]
            if raw ~= nil then
                local iv = safe(function() return sdk.to_int64(raw) end)
                if type(iv) == "number" then
                    local id = iv & 0xFFFFFFFF
                    local name = CURE_ITEM_IDS[id]
                    if name then
                        clear_confusion(source_label .. ":" .. name, now_sec())
                        return
                    end
                end
            end
        end
    end)
    if not ok_b then record_error("item_cure", err) end
end

local function install_item_cure_hooks()
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then return false end
    local any_ok = false
    -- Prefer PlayerQuestBase.useItem (fires only when actually drinking/eating, not crafting — EGM M5!)
    local pq = safe(function() return sdk.find_type_definition("snow.player.PlayerQuestBase") end)
    if pq then
        local mu = safe(function() return pq:get_method("useItem(snow.data.ContentsIdSystem.ItemId)") end)
            or safe(function() return pq:get_method("useItem") end)
        if mu then
            local ok = pcall(sdk.hook, mu,
                function(args)
                    local pl = sdk.to_managed_object(args[2])
                    if pl and safe(function() return pl:call("isMasterPlayer") end) == false then return end
                    check_item_id_cure(args, "useItem")
                end,
                function(retval) return retval end
            )
            if ok then any_ok = true end
        end
    end
    local ds = safe(function() return sdk.find_type_definition("snow.data.DataShortcut") end)
    if ds then
        for _, mname in ipairs({ "consumeItemFromPouch", "consumeItem" }) do
            local mc = safe(function() return ds:get_method(mname) end)
            if mc then
                local ok = pcall(sdk.hook, mc,
                    function(args) check_item_id_cure(args, mname) end,
                    function(retval) return retval end
                )
                if ok then any_ok = true end
            end
        end
    end
    STATE.hooks.item_cure = any_ok
    return any_ok
end

-- ---------------------------------------------------------------- Hook 4: Target Camera Icon Suppression (PRE+POST w/ hook storage, EGM M6)
local function install_target_cam_icon_hook()
    if not sdk or type(sdk.find_type_definition) ~= "function" or type(sdk.hook) ~= "function" then return false end
    local td = safe(function() return sdk.find_type_definition("snow.enemy.EnemyCharacterBase") end)
    if not td then return false end
    local m = safe(function() return td:get_method("isDispIconTargetCamera") end)
    if not m then return false end
    local ok = pcall(sdk.hook, m,
        function(args)
            local hs = thread and thread.get_hook_storage and thread.get_hook_storage()
            if hs then hs.nc_hide = false end
            if STATE.disabled then return end
            local addr = safe(function() return sdk.to_int64(args[2]) end)
            if addr ~= nil and (STEALTH_BY_ADDR[addr] or 1) >= 2 then
                if hs then hs.nc_hide = true end
            end
        end,
        function(retval)
            local hs = thread and thread.get_hook_storage and thread.get_hook_storage()
            local hide = hs and hs.nc_hide or false
            if hs then hs.nc_hide = false end
            if hide and not STATE.disabled then
                STATE.stealth.icon_suppressions = STATE.stealth.icon_suppressions + 1
                return sdk.to_ptr(0)
            end
            return retval
        end
    )
    STATE.hooks.target_cam_icon = ok
    return ok
end

-- ---------------------------------------------------------------- Per-frame driver + ImGui Confusion banner
local function tick()
    STATE.frame = STATE.frame + 1
    local now = now_sec()

    -- Expire Confusion cleanly on timer or quest exit
    if STATE.confusion.active then
        if now >= (STATE.confusion.until_t or 0) then
            clear_confusion("expired", now)
        elseif not is_in_active_quest() then
            clear_confusion("left_quest", now)
        end
    end

    local mgr = safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if mgr == nil then
        if next(STATE.instances) ~= nil then
            cleanup_all()
            push_log("EnemyManager gone: stealth & confusion cleared")
        end
        reset_error_streak()
        return
    end
    local ok_cnt, count = pcall(function() return mgr:call("getBossEnemyCount") end)
    if not ok_cnt then
        record_error("getBossEnemyCount", count)
        return
    end
    if type(count) ~= "number" then
        reset_error_streak()
        return
    end

    local seen = {}
    for i = 0, count - 1 do
        local ok_e, ent = pcall(function() return mgr:call("getBossEnemy(System.Int32)", i) end)
        if ok_e and ent ~= nil then
            local et = to_num(safe(function() return ent:get_field("<EnemyType>k__BackingField") end))
                or to_num(safe(function() return ent:call("get_EnemyType") end))
            if et == STATE.emtype then
                local key = safe(function() return tostring(ent:get_address()) end) or ("boss-" .. tostring(i))
                seen[key] = true
                tick_nightcloak(ent, key, now)
            end
        end
    end

    for key, inst in pairs(STATE.instances) do
        if not seen[key] and (now - (inst.seen_t or now)) >= CFG.cleanup_sec then
            local ent = REFS[key]
            if ent ~= nil then
                safe(function() ent:call("setActivateDraw", true) end)
                safe(function() ent:call("setMaterialDissolve", CFG.dissolve_visible) end)
                REFS[key] = nil
            end
            if inst.addr then STEALTH_BY_ADDR[inst.addr] = nil end
            STATE.instances[key] = nil
            push_log("leave Nightcloak key=" .. key)
        end
    end

    reset_error_streak()
    if STATE.frame % 180 == 0 then save_state() end

    -- Render visible non-blocking Confusion status HUD banner when Confused
    if STATE.confusion.active and imgui and type(imgui.begin_window) == "function" then
        safe(function()
            local rem = math.max(0.0, (STATE.confusion.until_t or 0) - now)
            imgui.set_next_window_pos({ 480, 60 }, 4)
            imgui.begin_window("##gu_nightcloak_confusion", true, 1 + 2 + 4 + 32 + 64)
            imgui.text_colored(string.format("[混乱 CONFUSED] 方向键反转! 剩余 %.1fs — 苦虫/汉方药/打消果实解除", rem), 0xFFFF77EE)
            imgui.end_window()
        end)
    end
end

local function guarded(label, fn)
    return function(...)
        if STATE.disabled then return end
        local ok, err = pcall(fn, ...)
        if not ok then record_error(label, err) end
    end
end

resolve_emtype()
install_input_hook()
install_damage_hook()
install_item_cure_hooks()
install_target_cam_icon_hook()
push_log(string.format("loaded emtype=%d hooks=(input=%s,dmg=%s,item=%s,cam=%s)",
    STATE.emtype, tostring(STATE.hooks.input_cmd), tostring(STATE.hooks.damage_after),
    tostring(STATE.hooks.item_cure), tostring(STATE.hooks.target_cam_icon)))
save_state()

if re and type(re.on_frame) == "function" then
    re.on_frame(guarded("on_frame", tick))
end
if re and type(re.on_script_reset) == "function" then
    re.on_script_reset(function() safe(cleanup_all) end)
end
