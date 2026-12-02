--[[ gu_deviant_quests.lua - Standalone Master Rank M★6 Hub Quests (941001..941007, 940411..940413, 940911..940913, + V5 941009..941012) for GU Deviants.

Every hook body is pcall-guarded with a global error budget of 5 (self-disables on 5 errors).
Never touches any Village quest (< 300000) or any vanilla quest row. Zero automated input / zero warp.

Quests added to the Master Rank M★6 Hub Quest Board (pure-additive):
  941001  【特殊许可】紫毒姬狩猎委托  (Dreadqueen Rathian, em001_03, EmType 769,  Jungle / Map 12)
  941002  【特殊许可】黑炎王狩猎委托  (Dreadking Rathalos, em002_04, EmType 1026, Citadel / Map 13)
  941003  【特殊许可】铠裂狩猎委托    (Rustrazor Ceanataur, em020_04, EmType 1044, Flooded Forest / Map 3)
  941004  【特殊许可】荒钩爪狩猎委托  (Grimclaw Tigrex, em032_04, EmType 1056, Citadel / Map 13)
  941005  【特殊许可】白疾风狩猎委托  (Silverwind Nargacuga, em037_04, EmType 1061, Jungle / Map 12)
  941006  【特殊许可】金雷公狩猎委托  (Thunderlord Zinogre, em057_04, EmType 1081, Shrine Ruins / Map 1)
  941007  【特殊许可】青电主电龙委托  (Boltreaver Astalos, em081_04, EmType 1105, Jungle / Map 12)
  941009  【特殊许可】天眼狩猎委托    (Soulseer Mizutsune, em082_04, EmType 1106, Jungle / Map 12)
  941010  【特殊许可】红兜狩猎委托    (Redhelm Arzuros, em060_04, EmType 1084, Shrine Ruins / Map 1)
  941011  【特殊许可】大雪主狩猎委托  (Snowbaron Lagombi, em061_04, EmType 1085, Frost Islands / Map 4)
  941012  【特殊许可】矛碎狩猎委托    (Stonefist Hermitaur, em019_04, EmType 1043, Infernal Springs / Map 10)
  940411..940413  紫毒姬特色任务 (Dual / Capture / G3 1-Cart)
  940911..940913  黑炎王特色任务 (Dual / Capture / G3 1-Cart)

Output: reframework/data/gu_deviant_quests/log_<session>.json
]]

local QUESTS = {
    {
        no = 941001, host = 315201, emtype = 769,  map = 12, supply = 310001, dbg = "GU_Deviant_01_Dreadqueen",
        zhs = {
            [0] = "【特殊许可】紫毒姬狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "密林深处观测到了身披暗紫甲壳的异\r\n常雌火龙！其剧毒连常规解毒手段都\r\n难以压制，请持有特殊许可的猎人火\r\n速前往讨伐！",
            [3] = "狩猎1头紫毒姬雌火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Dreadqueen Hunt",
            [1] = "Chief Researcher",
            [2] = "A Dreadqueen Rathian bearing noxious\r\nvenom has been sighted in the Jungle.\r\nOnly hunters with a Special Permit may\r\ntake on this standalone hunt!",
            [3] = "Hunt a Dreadqueen Rathian",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941002, host = 315403, emtype = 1026, map = 13, supply = 310001, dbg = "GU_Deviant_02_Dreadking",
        zhs = {
            [0] = "【特殊许可】黑炎王狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "城塞高地出现了浑身缠绕黑炎的雄火\r\n龙二名个体！寻常闪光对其无效，唯\r\n有击破双翼才能夺回制空权！",
            [3] = "狩猎1头黑炎王雄火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Dreadking Hunt",
            [1] = "Chief Researcher",
            [2] = "A Dreadking Rathalos wreathed in black\r\nflames dominates the Citadel skies.\r\nBreak its wings and bring down the\r\nking of fire!",
            [3] = "Hunt a Dreadking Rathalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941003, host = 315302, emtype = 1044, map = 3,  supply = 310021, dbg = "GU_Deviant_03_Rustrazor",
        zhs = {
            [0] = "【特殊许可】铠裂狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "水没林中出现了背负巨兽头骨的异常\r\n将军镰蟹！其双钳锋利无比且能随壳\r\n切换攻势，请万分小心应对！",
            [3] = "狩猎1头铠裂将军镰蟹",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Rustrazor Hunt",
            [1] = "Chief Researcher",
            [2] = "A Rustrazor Ceanataur wielding\r\nrazor-sharp pincers has appeared in\r\nthe Flooded Forest. Stay alert against\r\nits sweeping slashes and pressurized\r\nwater beams!",
            [3] = "Hunt a Rustrazor Ceanataur",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941004, host = 315419, emtype = 1056, map = 13, supply = 310001, dbg = "GU_Deviant_04_Grimclaw",
        zhs = {
            [0] = "【特殊许可】荒钩爪狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "城塞高地观测到了双臂充血膨胀的二\r\n名轰龙！它挥出的每一记重击都会掀\r\n起裂地冲击波，请全力迎击！",
            [3] = "狩猎1头荒钩爪轰龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Grimclaw Hunt",
            [1] = "Chief Researcher",
            [2] = "A Grimclaw Tigrex whose forelegs\r\nshatter the earth has claimed the\r\nCitadel. Watch for its delayed tremors\r\nand brutal slam combos!",
            [3] = "Hunt a Grimclaw Tigrex",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941005, host = 315306, emtype = 1061, map = 12, supply = 310001, dbg = "GU_Deviant_05_Silverwind",
        zhs = {
            [0] = "【特殊许可】白疾风狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "密林中潜伏着甩尾即可斩出真空烈风\r\n的二名迅龙！面对它神出鬼没的二连\r\n斩波，一刻都不可松懈！",
            [3] = "狩猎1头白疾风迅龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Silverwind Hunt",
            [1] = "Chief Researcher",
            [2] = "A Silverwind Nargacuga slicing the\r\nJungle air with vacuum wind blades has\r\nbeen reported. Dodge its relentless\r\nshockwaves and strike back!",
            [3] = "Hunt a Silverwind Nargacuga",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941006, host = 315406, emtype = 1081, map = 1,  supply = 310001, dbg = "GU_Deviant_06_Thunderlord",
        zhs = {
            [0] = "【特殊许可】金雷公狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "废神社被耀眼金色雷光笼罩——二名\r\n雷狼龙降临！一旦进入真带电状态，\r\n其雷霆攻势将毁天灭地！",
            [3] = "狩猎1头金雷公雷狼龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Thunderlord Hunt",
            [1] = "Chief Researcher",
            [2] = "Blinding golden lightning engulfs the\r\nShrine Ruins as a Thunderlord Zinogre\r\nenters True Charge. Suppress its storm\r\nbefore it overwhelms you!",
            [3] = "Hunt a Thunderlord Zinogre",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941007, host = 315490, emtype = 1105, map = 12, supply = 310011, dbg = "GU_Deviant_07_Boltreaver",
        zhs = {
            [0] = "【特殊许可】青电主狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "密林上空聚集着苍蓝色磁电风暴，二\r\n名电龙现身！当它展开青电光剑与磁\r\n力球之时，切勿贪刀！",
            [3] = "狩猎1头青电主电龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Boltreaver Hunt",
            [1] = "Chief Researcher",
            [2] = "An azure electromagnetic storm gathers\r\nover the Jungle—a Boltreaver Astalos\r\nhas arrived. Beware its plasma blade\r\nand magnetic spheres!",
            [3] = "Hunt a Boltreaver Astalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940411, host = 315112, emtype = 769, map = 12, supply = 319413, dbg = "GU40411_Dual_Dreadqueen",
        quest_type = 1, life = 3, target_type = { 2, 0 }, tgt_num = { 2, 0 }, boss = { 769, 769, 0, 0, 0, 0, 0 },
        zhs = {
            [0] = "【特殊许可】双紫毒姬狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "密林同时观测到了两头紫毒姬雌火龙！\r\n双重猛毒棘晶与连环甩尾将封锁整个\r\n区域，唯有身经百战的猎人方能应对！",
            [3] = "狩猎2头紫毒姬雌火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadqueen Special: Twin Queens",
            [1] = "Chief Researcher",
            [2] = "Two Dreadqueen Rathians have appeared\r\ntogether in the Jungle! Twin fields of\r\nvenomous crystals await—bring plenty\r\nof Herbal Medicine!",
            [3] = "Hunt 2 Dreadqueen Rathians",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940412, host = 315201, emtype = 769, map = 12, supply = 319412, dbg = "GU40412_Dreadqueen_Capture",
        quest_type = 4, life = 3, target_type = { 4, 0 }, tgt_num = { 1, 0 }, boss = { 769, 0, 0, 0, 0, 0, 0 },
        zhs = {
            [0] = "【特殊许可】紫毒姬捕获委托",
            [1] = "龙历院首席研究员",
            [2] = "为解析紫毒姬猛毒腺体与双层硬甲结\r\n构，研究院紧急委派活捉任务！支给\r\n箱已备好麻痹陷阱、落穴与捕获用麻\r\n醉玉，严禁讨伐！",
            [3] = "捕获1头紫毒姬雌火龙",
            [4] = "报酬金额为零、时间耗尽，或误讨伐目标",
        },
        en = {
            [0] = "Dreadqueen Special: Capture",
            [1] = "Chief Researcher",
            [2] = "The Academy needs a live Dreadqueen\r\nRathian for venom research! EZ Traps\r\nand Tranq Bombs are stocked in the\r\nsupply box—do not slay the target!",
            [3] = "Capture a Dreadqueen Rathian",
            [4] = "Reward hits 0, time expires, or target slain",
        },
    },
    {
        no = 940413, host = 315201, emtype = 769, map = 12, supply = 319413, dbg = "GU40413_Dreadqueen_G3_1Cart",
        quest_type = 1, life = 1, target_type = { 2, 0 }, tgt_num = { 1, 0 }, boss = { 769, 0, 0, 0, 0, 0, 0 },
        zhs = {
            [0] = "【特殊许可】紫毒姬G3极限委托",
            [1] = "龙历院首席研究员",
            [2] = "仅限一次力尽机会的高危特别许可！\r\n密林中的紫毒姬正处于高度狂暴状态，\r\n稍有失误便会功亏一篑！",
            [3] = "狩猎1头紫毒姬雌火龙（1猫即败）",
            [4] = "1次力尽，或时间耗尽",
        },
        en = {
            [0] = "Dreadqueen G3: One-Cart Hunt",
            [1] = "Chief Researcher",
            [2] = "An extreme Special Permit allowing\r\nzero margin for error! One faint ends\r\nthe hunt—watch for lethal venom\r\ncrystals and sweeping tail slams!",
            [3] = "Hunt a Dreadqueen Rathian (1 Faint)",
            [4] = "Faint once, or time expires",
        },
    },
    {
        no = 940911, host = 315400, emtype = 1026, map = 13, supply = 319413, dbg = "GU40911_Dual_Dreadking",
        quest_type = 1, life = 3, target_type = { 2, 0 }, tgt_num = { 2, 0 }, boss = { 1026, 1026, 0, 0, 0, 0, 0 },
        zhs = {
            [0] = "【特殊许可】双黑炎王狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "城塞高地同时观测到了两头二名黑炎\r\n王雄火龙！双王盘踞天际之时，延迟\r\n黑炎核爆与龙风压将封锁整片战场，\r\n请持有特殊许可的猎人优先破翼逐一\r\n讨伐！",
            [3] = "狩猎2头黑炎王雄火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadking Special: Twin Kings",
            [1] = "Chief Researcher",
            [2] = "Two Dreadking Rathalos have claimed\r\nthe Citadel skies at once! Break their\r\nwings to contest the air and beware\r\ntwin barrages of delayed black-flame\r\nblasts!",
            [3] = "Hunt 2 Dreadking Rathalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940912, host = 315403, emtype = 1026, map = 13, supply = 319412, dbg = "GU40912_Dreadking_Capture",
        quest_type = 4, life = 3, target_type = { 4, 0 }, tgt_num = { 1, 0 }, boss = { 1026, 0, 0, 0, 0, 0, 0 },
        zhs = {
            [0] = "【特殊许可】黑炎王捕获委托",
            [1] = "龙历院首席研究员",
            [2] = "为解析二名黑炎王体内高热黑炎袋与\r\n翼膜结构，研究院紧急委派活捉任务！\r\n支给箱已备好麻痹陷阱、落穴与捕获\r\n用麻醉玉，严禁讨伐！",
            [3] = "捕获1头黑炎王雄火龙",
            [4] = "报酬金额为零、时间耗尽，或误讨伐目标",
        },
        en = {
            [0] = "Dreadking Special: Capture",
            [1] = "Chief Researcher",
            [2] = "The Wycademy needs a live Dreadking\r\nRathalos to study its volatile\r\nblack-flame sac! EZ Traps and Tranq\r\nBombs are stocked in the supply box—do\r\nnot slay the target!",
            [3] = "Capture a Dreadking Rathalos",
            [4] = "Reward hits 0, time expires, or target slain",
        },
    },
    {
        no = 940913, host = 315403, emtype = 1026, map = 13, supply = 319413, dbg = "GU40913_Dreadking_G3_1Cart",
        quest_type = 1, life = 1, target_type = { 2, 0 }, tgt_num = { 1, 0 }, boss = { 1026, 0, 0, 0, 0, 0, 0 },
        zhs = {
            [0] = "【特殊许可】黑炎王G3极限委托",
            [1] = "龙历院首席研究员",
            [2] = "仅限一次力尽机会的高危二名特别许\r\n可！城塞高地的黑炎王正处于高度狂\r\n暴状态，稍有失误便会葬身黑炎核爆\r\n之中！",
            [3] = "狩猎1头黑炎王雄火龙（1猫即败）",
            [4] = "1次力尽，或时间耗尽",
        },
        en = {
            [0] = "Dreadking G3: One-Cart Hunt",
            [1] = "Chief Researcher",
            [2] = "An extreme Special Permit with zero\r\nmargin for error! One faint ends the\r\nhunt—break its wings and head to\r\nsurvive its enraged black-flame\r\nblasts!",
            [3] = "Hunt a Dreadking Rathalos (1 Faint)",
            [4] = "Faint once, or time expires",
        },
    },
    {
        no = 941009, host = 315401, emtype = 1106, map = 12, supply = 310001, dbg = "GU_Deviant_09_Soulseer",
        zhs = {
            [0] = "【特殊许可】天眼狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "密林深处目击到了双目紧闭却能凭泡\r\n影感知猎物的天眼泡狐龙！切勿轻视\r\n其缠绕青炎的爆发攻势！",
            [3] = "狩猎1头天眼泡狐龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Soulseer Hunt",
            [1] = "Chief Researcher",
            [2] = "A blind Soulseer Mizutsune that senses\r\nprey through bubbles has been sighted\r\nin the Jungle. Beware its azure\r\nFoxfire!",
            [3] = "Hunt a Soulseer Mizutsune",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941010, host = 315104, emtype = 1084, map = 1, supply = 310001, dbg = "GU_Deviant_10_Redhelm",
        zhs = {
            [0] = "【特殊许可】红兜狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "废神社深处目击到了头顶赤红怒发、\r\n体型远超常理的二名青熊兽“红兜”！\r\n其挥臂掀起的真空裂风足以撕裂大地，\r\n请持有特殊许可的猎人务必小心迎击！",
            [3] = "狩猎1头红兜青熊兽",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Redhelm Hunt",
            [1] = "Chief Researcher",
            [2] = "A towering Redhelm Arzuros with\r\ncrimson locks has been sighted in the\r\nShrine Ruins. Beware its vacuum-claw\r\nshockwaves and crushing diving slams!",
            [3] = "Hunt a Redhelm Arzuros",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941011, host = 315122, emtype = 1085, map = 4, supply = 310001, dbg = "GU_Deviant_11_Snowbaron",
        zhs = {
            [0] = "【特殊许可】大雪主狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "在冰封群岛目击到了冠有【大雪主】\r\n之名的白兔兽个体。其掀起的暴风雪\r\n滑行与巨大雪球极具威胁，但在举起\r\n大雪球时似乎对高频音爆十分敏感。",
            [3] = "狩猎1头大雪主白兔兽",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Snowbaron Hunt",
            [1] = "Chief Researcher",
            [2] = "A Snowbaron Lagombi has been sighted\r\nin the Frost Islands. Watch out for\r\nits tornado slides and giant\r\nsnowballs—high-frequency Sonic Bombs\r\ncan topple it while it holds a giant\r\nsnowball aloft!",
            [3] = "Hunt a Snowbaron Lagombi",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941012, host = 315310, emtype = 1043, map = 10, supply = 310001, dbg = "GU_Deviant_12_Stonefist",
        zhs = {
            [0] = "【特殊许可】矛碎狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "狱泉乡现身了左螯巨大如盾与断头台\r\n的二名大名盾蟹！寻常利刃连紫斩都\r\n会被其巨螯弹开，唯有看准音爆破防\r\n或集中攻击步足与背负的一角龙颅壳\r\n方能寻得胜机！",
            [3] = "狩猎1头矛碎大名盾蟹",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "[Deviant] Stonefist Hunt",
            [1] = "Chief Researcher",
            [2] = "A Stonefist Hermitaur wielding an\r\nimpenetrable shield-like left claw has\r\nbeen sighted in the Infernal Springs.\r\nEven purple sharpness bounces off its\r\nleft claw—aim for its legs, skull\r\nshell, or Sonic Bomb openings!",
            [3] = "Hunt a Stonefist Hermitaur",
            [4] = "Reward hits 0, or time expires",
        },
    },
}

local BY_NO = {}
for _, q in ipairs(QUESTS) do BY_NO[q.no] = q end

local CONFIG = {
    enabled = true,
    use_english_text = false,
    max_errors = 5,
    retry_sec = 1.0,
    max_tries = 60,
}

local OUT = "gu_deviant_quests/"
local SESSION = os.date("%Y%m%d_%H%M%S")
local LOG = { session = SESSION, schema = "gu_deviant_quests/1", events = {} }
local STATE = {
    errors = 0, disabled = false, hooks = 0, hooks_failed = {},
    dict_ready = false, dict_dirty = false, reward_ready = false, tries = 0, last_retry = -100,
    list_adds = 0, text_calls = 0, managed = {},
    managed_prewarmed = false, managed_dirty = false, managed_prewarm_tries = 0,
    managed_last_health = -100, managed_health_due = false, managed_health_reason = nil,
    last_quest_active = nil,
}
local MANAGED_PREWARM_MAX_TRIES = 15
local MANAGED_HEALTH_PERIOD_SEC = 10.0

local function flush() pcall(function() json.dump_file(OUT .. "log_" .. SESSION .. ".json", LOG) end) end
local function event(msg)
    LOG.events[#LOG.events + 1] = { t = os.clock(), msg = tostring(msg) }
    if #LOG.events > 120 then table.remove(LOG.events, 1) end
    pcall(log.info, "[gu_deviant_quests] " .. tostring(msg))
    flush()
end
local function safe(fn) local ok, r = pcall(fn); if ok then return r end; return nil end
local function strike(where, err)
    STATE.errors = STATE.errors + 1
    event(string.format("error %d/%d at %s: %s", STATE.errors, CONFIG.max_errors, where, tostring(err)))
    if STATE.errors >= CONFIG.max_errors and not STATE.disabled then
        STATE.disabled = true
        event("DISABLED after " .. STATE.errors .. " errors")
    end
end

local function obj_type(obj) return safe(function() return obj:get_type_definition():get_full_name() end) end
local function is_array(v) return safe(function() return v:get_type_definition():is_array() end) == true end
local function arr_size(v) return safe(function() return v:get_size() end) end
local function arr_get(v, i)
    local e = safe(function() return v:get_element(i) end)
    if e == nil then e = safe(function() return v[i] end) end
    return e
end
local function arr_set(v, i, val)
    if pcall(function() v:set_element(i, val) end) then return true end
    if pcall(function() v[i] = val end) then return true end
    if type(val) == "number" and pcall(function() v:write_dword(0x20 + 4 * i, val) end) then return true end
    return false
end
local function num(v)
    if type(v) == "number" then return v end
    if type(v) ~= "userdata" then return tonumber(v) end
    local n = safe(function() return sdk.to_int64(v) end)
    if n ~= nil then return tonumber(n) end
    n = safe(function() return v:get_field("value__") end) or safe(function() return v:get_field("mValue") end)
    if n ~= nil then return tonumber(n) end
    return tonumber(tostring(v))
end
local function read_int(args, idx)
    local a = args[idx]
    if a == nil then return nil end
    local n = safe(function() return sdk.to_int64(a) end)
    if n ~= nil then return tonumber(n) end
    return num(a)
end
local function fields_of(obj)
    local out, seen = {}, {}
    local td = safe(function() return obj:get_type_definition() end)
    local guard = 0
    while td and guard < 8 do
        guard = guard + 1
        for _, f in ipairs(safe(function() return td:get_fields() end) or {}) do
            local name = safe(function() return f:get_name() end)
            if name and not seen[name] and not safe(function() return f:is_static() end) then
                seen[name] = true
                out[#out + 1] = name
            end
        end
        td = safe(function() return td:get_parent_type() end)
        if td and safe(function() return td:get_full_name() end) == "System.Object" then break end
    end
    return out
end
local function get(obj, name) return safe(function() return obj:get_field(name) end) end
-- Main-thread ONLY liveness + ABA type + refcount verification (never call in hot worker hooks).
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
-- Zero-allocation lookup into main-thread prewarmed STATE.managed (never creates managed strings in hooks).
local function to_managed(v)
    if type(v) ~= "string" then return v end
    local cached = STATE.managed["dbg:" .. v]
    if cached ~= nil then return cached end
    STATE.managed_dirty = true
    return v
end
local function put(obj, name, value) return pcall(function() obj:set_field(name, to_managed(value)) end) end

local function new_array_like(src, n)
    local tn = obj_type(src)
    if tn == nil then return nil end
    local elem = tn:sub(-2) == "[]" and tn:sub(1, -3) or tn
    local rt = safe(function() return sdk.typeof(elem) end) or safe(function() return sdk.find_type_definition(elem) end)
    if rt == nil then return nil end
    local arr = safe(function() return sdk.create_managed_array(rt, n) end)
    if arr == nil then return nil end
    local pinned = safe(function() return arr:add_ref_permanent() end)
    if pinned == nil then
        event("new_array_like: add_ref_permanent failed for " .. elem .. " x" .. tostring(n))
        return nil
    end
    return pinned
end

local function deep_clone(src)
    local tn = obj_type(src)
    if tn == nil then return nil end
    local inst = safe(function() return sdk.create_instance(tn, true) end)
    if inst == nil then return nil end
    local pinned = safe(function() return inst:add_ref_permanent() end)
    if pinned == nil then
        event("deep_clone: add_ref_permanent failed for " .. tn)
        return nil
    end
    inst = pinned
    for _, fname in ipairs(fields_of(src)) do
        local v = get(src, fname)
        if v ~= nil and type(v) == "userdata" and is_array(v) then
            local sz = arr_size(v) or 0
            local a = new_array_like(v, sz)
            if a == nil then return nil end
            for i = 0, sz - 1 do arr_set(a, i, arr_get(v, i)) end
            put(inst, fname, a)
        elseif v ~= nil then
            put(inst, fname, v)
        end
    end
    return inst
end

-- Verified snow.gui.SnowGuiCommonUtility.Icon.EnemyIconFrameForQuestOrder frames (TDB v71).
local ICON_FRAME_BY_EMTYPE = {
    [769]  = 69, -- Dreadqueen Rathian   -> EM_001_NUSHI
    [1026] = 70, -- Dreadking Rathalos   -> EM_002_NUSHI
    [1043] = 43, -- Stonefist Hermitaur  -> EM_019
    [1044] = 44, -- Rustrazor Ceanataur  -> EM_020
    [1056] = 9,  -- Grimclaw Tigrex      -> EM_032
    [1061] = 10, -- Silverwind Nargacuga -> EM_037
    [1081] = 72, -- Thunderlord Zinogre  -> EM_057_NUSHI
    [1084] = 73, -- Redhelm Arzuros      -> EM_060_NUSHI
    [1085] = 18, -- Snowbaron Lagombi    -> EM_061
    [1105] = 50, -- Boltreaver Astalos   -> EM_081
    [1106] = 74, -- Soulseer Mizutsune   -> EM_082_NUSHI
}

local function build_quest_icons(q)
    local out = {}
    local bosses = q.boss or { q.emtype }
    for _, em in ipairs(bosses) do
        if em and em > 0 then
            out[#out + 1] = ICON_FRAME_BY_EMTYPE[em] or 999
        end
    end
    while #out < 5 do out[#out + 1] = 999 end
    while #out > 5 do out[#out] = nil end
    return out
end

local function set_array(obj, fname, vals)
    local a = get(obj, fname)
    if a == nil or not is_array(a) then return end
    local sz = arr_size(a) or 0
    for i = 0, math.min(sz, #vals) - 1 do arr_set(a, i, vals[i + 1]) end
end

local function quest_manager() return safe(function() return sdk.get_managed_singleton("snow.QuestManager") end) end
local function quest_dict(mgr) mgr = mgr or quest_manager(); return mgr and get(mgr, "_QuestDataDictionary") end
local function dict_has(dict, no) return dict ~= nil and safe(function() return dict:call("ContainsKey", no) end) == true end

-- Fallback dictionary & reward fabrication (only runs for quests absent from loose .user.2)
local function ensure_all_in_dict()
    if STATE.disabled then return end
    local mgr = quest_manager()
    local dict = quest_dict(mgr)
    if mgr == nil or dict == nil then return end
    local all_ok = true
    for _, q in ipairs(QUESTS) do
        if not dict_has(dict, q.no) then
            all_ok = false
            local host = safe(function() return mgr:call("getQuestData(System.Int32)", q.host) end)
            if host ~= nil then
                local raw = safe(function() return host:call("get_RawNormal") end)
                local enemy = safe(function() return host:call("get_RawEnemy") end)
                if raw ~= nil and enemy ~= nil then
                    local nr = deep_clone(raw)
                    local ne = deep_clone(enemy)
                    local qd = deep_clone(host)
                    if nr and ne and qd then
                        put(nr, "_QuestNo", q.no)
                        put(nr, "_DbgName", q.dbg)
                        put(nr, "_QuestType", q.quest_type or 1)
                        put(nr, "_QuestLv", 5)
                        put(nr, "_EnemyLv", 3)
                        put(nr, "_MapNo", q.map)
                        put(nr, "_TimeLimit", 50)
                        put(nr, "_QuestLife", q.life or 3)
                        put(nr, "_RemMoney", 36000)
                        put(nr, "_RemVillagePoint", 1200)
                        put(nr, "_RemRankPoint", 2400)
                        put(nr, "_SupplyTbl", q.supply)
                        local dual = (q.boss and q.boss[2] and q.boss[2] > 0) == true
                        set_array(nr, "_TargetType", q.target_type or { 2, 0 })
                        set_array(nr, "_TgtEmType", { q.emtype, 0 })
                        set_array(nr, "_TgtNum", q.tgt_num or { 1, 0 })
                        set_array(nr, "_BossEmType", q.boss or { q.emtype, 0, 0, 0, 0, 0, 0 })
                        set_array(nr, "_BossSetCondition", dual and { 1, 1, 0, 0, 0, 0, 0 } or { 1, 0, 0, 0, 0, 0, 0 })
                        set_array(nr, "_BossSetParam", { 0, 0, 0, 0, 0, 0, 0 })
                        set_array(nr, "_Icon", build_quest_icons(q))
                        put(ne, "_QuestNo", q.no)
                        set_array(ne, "_VitalTbl",   dual and { 134, 134, 0, 0, 0, 0, 0 } or { 134, 0, 0, 0, 0, 0, 0 })
                        set_array(ne, "_AttackTbl",  dual and { 123, 123, 0, 0, 0, 0, 0 } or { 123, 0, 0, 0, 0, 0, 0 })
                        set_array(ne, "_PartsTbl",   dual and { 149, 149, 0, 0, 0, 0, 0 } or { 149, 0, 0, 0, 0, 0, 0 })
                        set_array(ne, "_OtherTbl",   dual and { 137, 137, 0, 0, 0, 0, 0 } or { 137, 0, 0, 0, 0, 0, 0 })
                        set_array(ne, "_StaminaTbl", dual and { 3,   3,   0, 0, 0, 0, 0 } or { 3,   0, 0, 0, 0, 0, 0 })
                        set_array(ne, "_Scale",      { 100, 100, 100, 100, 100, 100, 100 })
                        set_array(ne, "_ScaleTbl",   dual and { 6,   6,   0, 0, 0, 0, 0 } or { 6,   0, 0, 0, 0, 0, 0 })
                        set_array(ne, "_BossMulti",  dual and { 16,  16,  0, 0, 0, 0, 0 } or { 16,  0, 0, 0, 0, 0, 0 })
                        if not put(qd, "<RawNormal>k__BackingField", nr) then put(qd, "RawNormal", nr) end
                        if not put(qd, "<RawEnemy>k__BackingField", ne) then put(qd, "RawEnemy", ne) end
                        local ok = pcall(function() dict:call("Add", q.no, qd) end)
                        if not ok then pcall(function() dict:call("set_Item", q.no, qd) end) end
                        if dict_has(dict, q.no) then
                            event("fallback fabricated quest " .. q.no .. " from host " .. q.host)
                        end
                    end
                end
            end
        end
    end
    if all_ok and not STATE.dict_ready then
        STATE.dict_ready = true
        event(string.format("all %d deviant standalone quests present in _QuestDataDictionary", #QUESTS))
    end
end

-- Board injection into Master Rank M★6 Hub Quest Board (matches any M★6 normal MR list: 315600..315699)
local function is_m6_hub_no(no)
    return type(no) == "number" and no >= 315600 and no <= 315699
end

local function list_contains_int(list, value)
    if list == nil then return false end
    if safe(function() return list:call("Contains", value) end) == true then return true end
    local n = safe(function() return list:call("get_Count") end) or 0
    for i = 0, n - 1 do
        if num(safe(function() return list:call("get_Item", i) end)) == value then return true end
    end
    return false
end

local function no_list_is_m6(list)
    local n = safe(function() return list:call("get_Count") end) or 0
    for i = 0, n - 1 do
        local no = num(safe(function() return list:call("get_Item", i) end))
        if is_m6_hub_no(no) then return true end
    end
    return false
end

local function add_to_no_list(retval)
    if retval == nil or STATE.disabled then return end
    local list = safe(function() return sdk.to_managed_object(retval) end)
    if list == nil or not no_list_is_m6(list) then return end
    if not STATE.dict_ready then STATE.dict_dirty = true end
    local added = 0
    for _, q in ipairs(QUESTS) do
        if not list_contains_int(list, q.no) then
            local ok = pcall(function() list:call("Add", q.no) end)
            if ok then added = added + 1; STATE.list_adds = STATE.list_adds + 1 end
        end
    end
    if added > 0 then event("makeQuestNoList: appended " .. added .. " deviant quests to M6 board") end
end

local function data_list_is_m6(list)
    local n = safe(function() return list:call("get_Count") end) or 0
    for i = 0, n - 1 do
        local cur = safe(function() return list:call("get_Item", i) end)
        local no = cur and num(safe(function() return cur:call("getQuestNo") end))
        if is_m6_hub_no(no) then return true end
    end
    return false
end

local function make_normal_pre(args)
    local st = thread.get_hook_storage()
    local cat = read_int(args, 3)
    local lv = read_int(args, 4)
    -- Enums_Internal.hpp: QuestCategory.MR = 7 (:1182), QuestLevel.QL6 = 5 (:29421)
    st.gu_dev_is_mr_m6 = (cat == 7 and lv == 5)
    st.gu_dev_cat = cat
    st.gu_dev_lv = lv
end

local function add_to_data_list(retval)
    if retval == nil or STATE.disabled then return end
    local st = thread.get_hook_storage()
    local is_mr_m6 = st and st.gu_dev_is_mr_m6 == true
    local cat = st and st.gu_dev_cat
    local lv = st and st.gu_dev_lv
    if st then st.gu_dev_is_mr_m6 = nil; st.gu_dev_cat = nil; st.gu_dev_lv = nil end
    local list = safe(function() return sdk.to_managed_object(retval) end)
    if list == nil then return end
    if not is_mr_m6 and not data_list_is_m6(list) then return end
    if not STATE.dict_ready then STATE.dict_dirty = true end
    local dict = quest_dict()
    local mgr = quest_manager()
    if dict == nil or mgr == nil then return end
    local present = {}
    local n = safe(function() return list:call("get_Count") end) or 0
    for i = 0, n - 1 do
        local cur = safe(function() return list:call("get_Item", i) end)
        local no = cur and num(safe(function() return cur:call("getQuestNo") end))
        if no then present[no] = true end
    end
    local added = 0
    for _, q in ipairs(QUESTS) do
        if not present[q.no] then
            local qd = safe(function() return dict:call("get_Item", q.no) end)
                or safe(function() return mgr:call("getQuestData(System.Int32)", q.no) end)
            if qd ~= nil then
                local ok = pcall(function() list:call("Add", qd) end)
                if ok then added = added + 1; STATE.list_adds = STATE.list_adds + 1 end
            else
                STATE.dict_dirty = true
                STATE.dict_ready = false
                STATE.last_retry = -100
            end
        end
    end
    if added > 0 then
        event(string.format("makeQuestList_Normal(cat=%s,lv=%s): appended %d deviant quests (%d -> %d)",
            tostring(cat), tostring(lv), added, n, n + added))
    end
end

-- Main-thread ONLY pinned managed string allocation (strict add_ref_permanent; never caches unpinned).
local function create_pinned_managed_string(text)
    local s = safe(function() return sdk.create_managed_string(text) end)
    if s == nil then return nil end
    local pinned = safe(function() return s:add_ref_permanent() end)
    if pinned == nil then
        event("create_pinned_managed_string: add_ref_permanent failed")
        return nil
    end
    return pinned
end

-- Hot-hook O(1) Lua table lookup ONLY: zero read_qword/IsBadReadPtr, zero sdk.create_managed_string in hooks.
local function managed_text(no, lang, kind)
    local key = tostring(no) .. ":" .. lang .. ":" .. tostring(kind)
    local s = STATE.managed[key]
    if s ~= nil then return s end
    STATE.managed_dirty = true
    return nil
end

local function prewarm_managed_texts(reason)
    local expected, ok_count, created, alive, evicted = 0, 0, 0, 0, 0
    local sample_key, sample_rc = nil, nil
    local function ensure_entry(key, text)
        expected = expected + 1
        local cur = STATE.managed[key]
        if cur ~= nil and is_managed_string_alive(cur) then
            alive = alive + 1
            ok_count = ok_count + 1
            if sample_rc == nil and safe(function() return cur.get_reference_count ~= nil end) then
                sample_key = key
                sample_rc = safe(function() return cur:get_reference_count() end)
            end
            return
        end
        if cur ~= nil then
            STATE.managed[key] = nil
            evicted = evicted + 1
        end
        local ms = create_pinned_managed_string(text)
        if ms ~= nil then
            STATE.managed[key] = ms
            created = created + 1
            ok_count = ok_count + 1
            if sample_rc == nil and safe(function() return ms.get_reference_count ~= nil end) then
                sample_key = key
                sample_rc = safe(function() return ms:get_reference_count() end)
            end
        end
    end
    local seen_dbg = {}
    for _, q in ipairs(QUESTS) do
        for _, lang in ipairs({ "zhs", "en" }) do
            local tbl = q[lang]
            if type(tbl) == "table" then
                for kind = 0, 4 do
                    local text = tbl[kind]
                    if type(text) == "string" then
                        ensure_entry(tostring(q.no) .. ":" .. lang .. ":" .. tostring(kind), text)
                    end
                end
            end
        end
        if type(q.dbg) == "string" and not seen_dbg[q.dbg] then
            seen_dbg[q.dbg] = true
            ensure_entry("dbg:" .. q.dbg, q.dbg)
        end
    end
    local complete = (expected > 0 and ok_count == expected)
    event(string.format("managed_texts (%s): ok=%d/%d created=%d alive=%d evicted=%d sample=%s ref_count=%s",
        tostring(reason or "prewarm"), ok_count, expected, created, alive, evicted, tostring(sample_key), tostring(sample_rc)))
    return complete, ok_count, expected
end

local function check_managed_texts_health()
    for _, obj in pairs(STATE.managed) do
        if not is_managed_string_alive(obj) then
            return false
        end
    end
    return true
end

local function quest_text_core_pre(args)
    local st = thread.get_hook_storage()
    st.gu_dev_text = nil
    local this = safe(function() return sdk.to_managed_object(args[2]) end)
    if this == nil then return end
    local raw = safe(function() return this:call("get_RawNormal") end)
    if raw == nil then return end
    local no = num(get(raw, "_QuestNo"))
    local q = no and BY_NO[no]
    if q == nil then return end
    local kind = read_int(args, 3) or 0
    local lang = CONFIG.use_english_text and "en" or "zhs"
    local text = q[lang][kind]
    if text == nil then return end
    local s = managed_text(no, lang, kind)
    if s == nil then return end
    STATE.text_calls = STATE.text_calls + 1
    st.gu_dev_text = s
    return sdk.PreHookResult.SKIP_ORIGINAL
end

local function quest_text_core_post(retval)
    local st = thread.get_hook_storage()
    local s = st and st.gu_dev_text
    if s ~= nil then
        st.gu_dev_text = nil
        return sdk.to_ptr(s)
    end
    return retval
end

local function is_single_quest_pre(args)
    local st = thread.get_hook_storage()
    st.gu_dev_single = nil
    local n2 = read_int(args, 2)
    local n3 = read_int(args, 3)
    if (n2 and BY_NO[n2] ~= nil) or (n3 and BY_NO[n3] ~= nil) then
        st.gu_dev_single = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end

local function is_single_quest_post(retval)
    local st = thread.get_hook_storage()
    if st and st.gu_dev_single then
        st.gu_dev_single = false
        return sdk.to_ptr(0)
    end
    return retval
end

local function find_methods(td, name)
    local out = {}
    for _, m in ipairs(safe(function() return td:get_methods() end) or {}) do
        if safe(function() return m:get_name() end) == name then out[#out + 1] = m end
    end
    return out
end

local function install(type_name, method_name, pre, post)
    if STATE.disabled then return end
    local td = safe(function() return sdk.find_type_definition(type_name) end)
    if td == nil then STATE.hooks_failed[#STATE.hooks_failed + 1] = type_name .. " not found"; return end
    local methods = find_methods(td, method_name)
    if #methods == 0 then STATE.hooks_failed[#STATE.hooks_failed + 1] = type_name .. "::" .. method_name .. " not found"; return end
    for idx, m in ipairs(methods) do
        local label = #methods > 1 and (method_name .. "#" .. idx) or method_name
        local ok, err = pcall(sdk.hook, m,
            function(args)
                if STATE.disabled then return end
                local ok2, e2 = pcall(pre, args)
                if not ok2 then strike(label .. " pre", e2); return end
                if e2 ~= nil then return e2 end
            end,
            function(retval)
                if STATE.disabled or post == nil then return retval end
                local ok2, e2 = pcall(post, retval)
                if not ok2 then strike(label .. " post", e2); return retval end
                return e2
            end)
        if ok then
            STATE.hooks = STATE.hooks + 1
        else
            STATE.hooks_failed[#STATE.hooks_failed + 1] = label .. ": " .. tostring(err)
        end
    end
end

local function noop_pre() end

do
    install("snow.QuestManager", "initQuestDataDictionary", noop_pre, function(r)
        STATE.dict_dirty = true
        STATE.dict_ready = false
        STATE.last_retry = -100
        return r
    end)
    install("snow.QuestManager", "makeQuestNoList", noop_pre, function(list)
        local ok, e = pcall(add_to_no_list, list)
        if not ok then strike("add_to_no_list", e) end
        return list
    end)
    install("snow.QuestManager", "makeQuestNoList_IgnoreUrgent", noop_pre, function(list)
        local ok, e = pcall(add_to_no_list, list)
        if not ok then strike("add_to_no_list_ignore_urgent", e) end
        return list
    end)
    install("snow.QuestManager", "makeQuestList_Normal", make_normal_pre, function(list)
        local ok, e = pcall(add_to_data_list, list)
        if not ok then strike("add_to_data_list", e) end
        return list
    end)
    install("snow.quest.QuestData", "getQuestTextCore", quest_text_core_pre, quest_text_core_post)
    install("snow.quest.QuestUtility", "isSingleQuest", is_single_quest_pre, is_single_quest_post)
    event(string.format("hooks installed %d, failed %d%s", STATE.hooks, #STATE.hooks_failed,
        #STATE.hooks_failed > 0 and (" (" .. table.concat(STATE.hooks_failed, "; ") .. ")") or ""))
end

re.on_frame(function()
    if STATE.disabled then return end
    local ok, err = pcall(function()
        local now = os.clock()
        if not STATE.dict_dirty and (now - STATE.last_retry < CONFIG.retry_sec) then return end
        STATE.last_retry = now
        local mgr = quest_manager()
        if mgr ~= nil then
            local q_active = safe(function() return mgr:call("isActiveQuest") end)
            if STATE.last_quest_active ~= nil and q_active ~= STATE.last_quest_active then
                STATE.managed_health_due = true
                STATE.managed_health_reason = "quest_transition:" .. tostring(STATE.last_quest_active) .. "->" .. tostring(q_active)
            end
            STATE.last_quest_active = q_active
            if (not STATE.managed_prewarmed or STATE.managed_dirty) and STATE.managed_prewarm_tries < MANAGED_PREWARM_MAX_TRIES then
                STATE.managed_prewarm_tries = STATE.managed_prewarm_tries + 1
                local tag = STATE.managed_dirty and ("dirty#" .. STATE.managed_prewarm_tries) or ("prewarm#" .. STATE.managed_prewarm_tries)
                local done_pw, ok_cnt, exp_cnt = prewarm_managed_texts(tag)
                if done_pw then
                    STATE.managed_prewarmed = true
                    STATE.managed_dirty = false
                    STATE.managed_prewarm_tries = 0
                    STATE.managed_health_due = false
                    STATE.managed_last_health = now
                elseif STATE.managed_prewarm_tries >= MANAGED_PREWARM_MAX_TRIES then
                    event(string.format("managed_texts: incomplete (%s/%s) after %d tries; pausing",
                        tostring(ok_cnt), tostring(exp_cnt), STATE.managed_prewarm_tries))
                end
            elseif STATE.managed_prewarmed then
                if STATE.managed_health_due then
                    local reason = STATE.managed_health_reason or "quest_transition"
                    STATE.managed_health_due = false
                    STATE.managed_health_reason = nil
                    STATE.managed_last_health = now
                    local done_h = prewarm_managed_texts(reason)
                    if not done_h then STATE.managed_dirty = true end
                elseif now - STATE.managed_last_health >= MANAGED_HEALTH_PERIOD_SEC then
                    STATE.managed_last_health = now
                    if not check_managed_texts_health() then
                        local done_h = prewarm_managed_texts("periodic_heal")
                        if not done_h then STATE.managed_dirty = true end
                    end
                end
            end
        end
        if STATE.dict_dirty or (not STATE.dict_ready and STATE.tries < CONFIG.max_tries) then
            STATE.dict_dirty = false
            if STATE.tries < CONFIG.max_tries then STATE.tries = STATE.tries + 1 end
            ensure_all_in_dict()
        end
    end)
    if not ok then strike("on_frame", err) end
end)

re.on_draw_ui(function()
    if not imgui.tree_node(string.format("GU %d Deviant Standalone Quests (M★6 Hub)", #QUESTS)) then return end
    local dict = quest_dict()
    local present = 0
    for _, q in ipairs(QUESTS) do if dict_has(dict, q.no) then present = present + 1 end end
    imgui.text(string.format("In _QuestDataDictionary: %d/%d | board adds: %d | text calls: %d", present, #QUESTS, STATE.list_adds, STATE.text_calls))
    imgui.text(string.format("hooks: %d | errors: %d/%d%s", STATE.hooks, STATE.errors, CONFIG.max_errors, STATE.disabled and " (DISABLED)" or ""))
    if STATE.hooks_failed[1] then imgui.text("hook miss: " .. table.concat(STATE.hooks_failed, "; ")) end
    local ch, val = imgui.checkbox("Use English quest text (default OFF = Simplified Chinese)", CONFIG.use_english_text)
    if ch then CONFIG.use_english_text = val end
    for _, q in ipairs(QUESTS) do
        imgui.text(string.format("  [%d] %s (EmType %d, Map %d) in_dict=%s", q.no, q.zhs[0], q.emtype, q.map, tostring(dict_has(dict, q.no))))
    end
    imgui.tree_pop()
end)

event(string.format("loaded; %d standalone M6 Deviant quests", #QUESTS))
