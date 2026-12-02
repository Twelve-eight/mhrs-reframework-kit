--[[ gu_deviant_ex_arena_quests.lua - 18 GU Special Permit EX/G5/G4/X Arena Quests (all 10 Stage v3 venues m60/m62..m70; m61 vacated for Bloodbath 990609).

Every hook body is pcall-guarded with a global error budget of 5 (self-disables on 5 errors).
Never touches any quest < 300000 or any vanilla quest row.
Idempotent with gu_ingle_isle_custom_quest.lua: if 940915 is already in _QuestDataDictionary or
in the MR M6 quest list, it skips re-adding 940915.

Quests registered (pure-additive, Master Rank M★6 Hub Quest Board):
  940915  GU 40915  m60_normal (Ingle Isle v3, Map 14)         Boltreaver (1105) + Dreadking (1026) G5 wave
  940916  GU 40916  m60_normal (Ingle Isle v3, Map 14)         Dreadking (1026) EX
  941416  GU 41416  m60_normal (Ingle Isle v3, Map 14)         Rustrazor (1044) EX
  940416  GU 40416  m68_normal (Sanctuary v3, Map 14)          Dreadqueen (769) EX
  940415  GU 40415  m68_normal (Sanctuary v3, Map 14)          Dreadking (1026) + Dreadqueen (769) G5 wave
  941016  GU 41016  m68_normal (Sanctuary v3, Map 14)          Thunderlord (1081) EX
  941116  GU 41116  m68_normal (Sanctuary v3, Map 14)          Grimclaw (1056) EX
  941616  GU 41616  m68_normal (Sanctuary v3, Map 14)          Boltreaver (1105) EX
  941615  GU 41615  m68_normal (Sanctuary v3, Map 14)          Thunderlord (1081) + Boltreaver (1105) G5 wave
  940616  GU 40616  m62_normal (Sacred Pinnacle v3, Map 14)    Silverwind (1061) EX
  941115  GU 41115  m63_normal (Polar Field v3, Map 10)        Barioth (42) + Grimclaw (1056) G5 wave
  940910  GU 40910  m64_normal (Forlorn Arena (GU) v3, Map 10) Dreadqueen (769) + Dreadking (1026) X wave
  940414  GU 40414  m65_normal (Ruined Pinnacle v3, Map 14)    Gold Rathian (513) + Dreadqueen (769) G4 wave
  941114  GU 41114  m65_normal (Ruined Pinnacle v3, Map 14)    Grimclaw (1056) G4 (1 faint)
  940914  GU 40914  m66_normal (Castle Schrade v3, Map 14)     Silver Rathalos (514) + Dreadking (1026) G4 wave
  941415  GU 41415  m67_normal (Wyvern's End v3, Map 14)       Shogun Ceanataur (20) + Rustrazor (1044) G5 wave
  941015  GU 41015  m69_normal (Ancestral Steppe v3, Map 14)   Zinogre (57) + Thunderlord (1081) G5 wave
  940615  GU 40615  m70_normal (Misty Peaks v3, Map 14)        Nargacuga (37) + Silverwind (1061) G5 wave

Output: reframework/data/gu_deviant_ex_arena_quests/log_<session>.json
]]

local CONFIG = {
    enabled = true,
    use_english_text = false,
    max_errors = 5,
    retry_sec = 1.0,
    max_tries = 120,
    supply_ingle_id = 319415,
    supply_deviant_id = 319416,
    supply_fallback_id = 310003,
}

local VENUE_NAMES = {
    m60_normal = { zhs = "熔岩岛", en = "Ingle Isle" },
    m61_normal = { zhs = "禁足地", en = "Sanctuary" },
    m68_normal = { zhs = "禁足地", en = "Sanctuary" },
    m62_normal = { zhs = "灵峰", en = "Sacred Pinnacle" },
    m63_normal = { zhs = "极圈", en = "Polar Field" },
    m64_normal = { zhs = "塔之秘境（GU·古塔回廊）", en = "Forlorn Arena (GU)" },
    m65_normal = { zhs = "遗群岭·山顶", en = "Ruined Pinnacle" },
    m66_normal = { zhs = "修雷德城", en = "Castle Schrade" },
    m67_normal = { zhs = "龙之墓场", en = "Wyvern's End" },
    m69_normal = { zhs = "遗迹平原", en = "Ancestral Steppe" },
    m70_normal = { zhs = "溪流", en = "Misty Peaks" },
}

-- Compiled ground-snapped Boss(1,0) and Boss(1,1) positions per venue (verified against Stage v3 MCOL & navmesh)
-- Note on 941115 (GU 41115 Grimclaw G5): GU 41115 has 3 monsters (Elderfrost 1107 + Barioth 42 + Grimclaw 1056);
-- Elderfrost Gammoth (1107) is an unported T3 trunk species, so 941115 uses the 2 ported targets (42 + 1056).
-- Note on Sanctuary: m68_normal is the primary conflict-free Stage v3 slot (vacating m61_normal for Bloodbath 990609).
local VENUE_SPAWNS = {
    m60_normal = {
        slot0 = { x = -56.49, y = 0.673, z = -141.93, angle = 0.0 },
        slot1 = { x = -25.74, y = 0.336, z = -120.0,  angle = 149.0 },
    },
    m61_normal = {
        slot0 = { x = 0.0,   y = 0.01,  z = 4.0, angle = 180.0 },
        slot1 = { x = -14.0, y = 0.099, z = 6.0, angle = 150.0 },
    },
    m68_normal = {
        slot0 = { x = -28.0, y = -0.09,  z = -132.0, angle = 180.0 },
        slot1 = { x = -52.0, y = -0.011, z = -132.0, angle = 150.0 },
    },
    m62_normal = {
        slot0 = { x = -28.0, y = 0.03, z = -132.0, angle = 180.0 },
        slot1 = { x = -44.0, y = 0.43, z = -130.0, angle = 225.0 },
    },
    m63_normal = {
        slot0 = { x = -12.0, y = 0.1, z = 0.0,  angle = 180.0 },
        slot1 = { x = -16.0, y = 0.1, z = 18.0, angle = 225.0 },
    },
    m64_normal = {
        slot0 = { x = 0.0,   y = -0.081, z = -26.0, angle = 0.0 },
        slot1 = { x = -26.0, y = 0.148,  z = -22.0, angle = 30.0 },
    },
    m65_normal = {
        slot0 = { x = -28.0, y = 0.333, z = -134.0, angle = 180.0 },
        slot1 = { x = -42.0, y = 0.318, z = -140.0, angle = 45.0 },
    },
    m66_normal = {
        slot0 = { x = -28.0, y = 0.15, z = -136.0, angle = 180.0 },
        slot1 = { x = -16.0, y = 0.15, z = -124.0, angle = 225.0 },
    },
    m67_normal = {
        slot0 = { x = -28.0, y = -0.25, z = -136.0, angle = 180.0 },
        slot1 = { x = -52.0, y = -0.25, z = -120.0, angle = 135.0 },
    },
    m69_normal = {
        slot0 = { x = -28.0, y = 0.107, z = -136.0, angle = 180.0 },
        slot1 = { x = -42.0, y = 0.086, z = -134.0, angle = 150.0 },
    },
    m70_normal = {
        slot0 = { x = -28.0, y = 0.23, z = -136.0, angle = 180.0 },
        slot1 = { x = -42.0, y = 0.35, z = -148.0, angle = 45.0 },
    },
}

local QUESTS = {
    {
        no = 940915, host = 315645, map = 14, folder = "m60_normal", supply = 319415, dbg = "GU40915_Ingle_Isle",
        life = 3, money = 44400, village = 1500, rank = 3000,
        boss = { 1105, 1026 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 117, 122 }, atk = { 131, 133 }, parts = { 154, 154 }, other = { 137, 137 }, scale_tbl = { 40, 41 },
        zhs = {
            [0] = "【特殊许可】黑炎王狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：熔岩岛】在熔岩岛同时\r\n观测到了青电主与黑炎王的反应！那\r\n片炽热孤岛一旦跃下高崖便无法徒步\r\n折返，唯有真正的猎人才能在狂雷与\r\n狱炎的夹击中全身而退！",
            [3] = "狩猎1头青电主电龙和1头黑炎王雄火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadking G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Ingle Isle] Both a Boltreaver\r\nAstalos and a Dreadking Rathalos have\r\nbeen sighted on Ingle Isle! Once you\r\nleap from the cliff camp there is no\r\nclimbing back. Prove your mastery!",
            [3] = "Hunt a Boltreaver Astalos and a Dreadking Rathalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940916, host = 315675, map = 14, folder = "m60_normal", supply = 319415, dbg = "GU40916_Dreadking_EX",
        life = 3, money = 45900, village = 1550, rank = 3100,
        boss = { 1026 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 41 },
        zhs = {
            [0] = "【超特殊许可】黑炎王狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：熔岩岛】熔岩岛确认了\r\n极具威胁的黑炎王雄火龙反应！这头\r\n二名个体远比同类更为狂暴危险，仅\r\n限最受信任的猎人前往讨伐！",
            [3] = "狩猎1头黑炎王雄火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadking EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Ingle Isle] We have confirmed\r\nreports of a Dreadking Rathalos on\r\nIngle Isle. This deviant is far worse\r\nthan others of its kind. Steel\r\nyourself!",
            [3] = "Hunt a Dreadking Rathalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941416, host = 315675, map = 14, folder = "m60_normal", supply = 319415, dbg = "GU41416_Rustrazor_EX",
        life = 3, money = 39600, village = 1300, rank = 2560,
        boss = { 1044 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【超特殊许可】铠裂狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：熔岩岛】熔岩岛确认了\r\n极具威胁的铠裂将军镰蟹反应！这头\r\n二名个体远比同类更为凶险，仅限最\r\n受信任的猎人前往讨伐！",
            [3] = "狩猎1头铠裂将军镰蟹",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Rustrazor EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Ingle Isle] We have confirmed\r\nreports of a Rustrazor Ceanataur on\r\nIngle Isle. This deviant is far worse\r\nthan others of its kind. Steel\r\nyourself!",
            [3] = "Hunt a Rustrazor Ceanataur",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940416, host = 315675, map = 14, folder = "m68_normal", alt_folder = "m61_normal", supply = 319416, dbg = "GU40416_Dreadqueen_EX",
        life = 3, money = 38700, village = 1250, rank = 2480,
        boss = { 769 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【超特殊许可】紫毒姬狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：禁足地】禁足地确认了\r\n极具威胁的紫毒姬雌火龙反应！这头\r\n二名个体远比同类更为狂暴剧毒，仅\r\n限最受信任的猎人前往讨伐！",
            [3] = "狩猎1头紫毒姬雌火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadqueen EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sanctuary] We have confirmed\r\nreports of a Dreadqueen Rathian in the\r\nSanctuary. This deviant is far worse\r\nthan others of its kind. Steel\r\nyourself!",
            [3] = "Hunt a Dreadqueen Rathian",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941016, host = 315675, map = 14, folder = "m68_normal", alt_folder = "m61_normal", supply = 319416, dbg = "GU41016_Thunderlord_EX",
        life = 3, money = 48000, village = 1600, rank = 3260,
        boss = { 1081 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【超特殊许可】金雷公狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：禁足地】禁足地确认了\r\n极具威胁的金雷公雷狼龙反应！这头\r\n二名个体远比同类更为狂暴危险，仅\r\n限最受信任的猎人前往讨伐！",
            [3] = "狩猎1头金雷公雷狼龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Thunderlord EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sanctuary] We have confirmed\r\nreports of a Thunderlord Zinogre in\r\nthe Sanctuary. This deviant is far\r\nworse than others of its kind. Steel\r\nyourself!",
            [3] = "Hunt a Thunderlord Zinogre",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941116, host = 315675, map = 14, folder = "m68_normal", alt_folder = "m61_normal", supply = 319416, dbg = "GU41116_Grimclaw_EX",
        life = 3, money = 49800, village = 1700, rank = 3410,
        boss = { 1056 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【超特殊许可】荒钩爪狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：禁足地】禁足地确认了\r\n极具威胁的荒钩爪轰龙反应！这头二\r\n名个体远比同类更为狂暴危险，仅限\r\n最受信任的猎人前往讨伐！",
            [3] = "狩猎1头荒钩爪轰龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Grimclaw EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sanctuary] We have confirmed\r\nreports of a Grimclaw Tigrex in the\r\nSanctuary. This deviant is far worse\r\nthan others of its kind. Steel\r\nyourself!",
            [3] = "Hunt a Grimclaw Tigrex",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941616, host = 315675, map = 14, folder = "m68_normal", alt_folder = "m61_normal", supply = 319416, dbg = "GU41616_Boltreaver_EX",
        life = 3, money = 51600, village = 1800, rank = 3570,
        boss = { 1105 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【超特殊许可】青电主狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：禁足地】禁足地确认了\r\n极具威胁的青电主电龙反应！这头二\r\n名个体远比同类更为狂暴危险，仅限\r\n最受信任的猎人前往讨伐！",
            [3] = "狩猎1头青电主电龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Boltreaver EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sanctuary] We have confirmed\r\nreports of a Boltreaver Astalos in the\r\nSanctuary. This deviant is far worse\r\nthan others of its kind. Steel\r\nyourself!",
            [3] = "Hunt a Boltreaver Astalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941615, host = 315645, map = 14, folder = "m68_normal", alt_folder = "m61_normal", supply = 319416, dbg = "GU41615_Boltreaver_G5",
        life = 3, money = 49800, village = 1700, rank = 3450,
        boss = { 1081, 1105 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 122, 126 }, atk = { 131, 133 }, parts = { 154, 154 }, other = { 137, 137 }, scale_tbl = { 6, 40 },
        zhs = {
            [0] = "【特殊许可】青电主狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：禁足地】禁足地观测到\r\n了金雷公与青电主先后现身！请小心\r\n在激战中途雷霆暴君的乱入，在苍蓝\r\n与黄金的双重雷暴中夺得胜利！",
            [3] = "狩猎1头金雷公雷狼龙和1头青电主电龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Boltreaver G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sanctuary] A Thunderlord\r\nZinogre and a Boltreaver Astalos have\r\nbeen sighted in the Sanctuary! Watch\r\nout for the second storm joining the\r\nfray!",
            [3] = "Hunt a Thunderlord Zinogre and a Boltreaver Astalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940616, host = 315675, map = 14, folder = "m62_normal", supply = 319416, dbg = "GU40616_Silverwind_EX",
        life = 3, money = 40500, village = 1350, rank = 2640,
        boss = { 1061 }, cond = { 1 }, param = { 0 },
        vital = { 148 }, atk = { 140 }, parts = { 158 }, other = { 139 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【超特殊许可】白疾风狩猎委托",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：灵峰】灵峰之巅确认了\r\n极具威胁的白疾风迅龙反应！这头二\r\n名个体远比同类更为迅猛致命，仅限\r\n最受信任的猎人前往讨伐！",
            [3] = "狩猎1头白疾风迅龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Silverwind EX: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sacred Pinnacle] We have\r\nconfirmed reports of a Silverwind\r\nNargacuga at the Sacred Pinnacle. This\r\ndeviant is far worse than others of\r\nits kind. Steel yourself!",
            [3] = "Hunt a Silverwind Nargacuga",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941115, host = 315648, map = 10, folder = "m63_normal", supply = 319416, dbg = "GU41115_Grimclaw_G5",
        life = 3, money = 48000, village = 1650, rank = 3300,
        boss = { 42, 1056 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 118, 126 }, atk = { 131, 133 }, parts = { 154, 154 }, other = { 137, 137 }, scale_tbl = { 6, 20 },
        zhs = {
            [0] = "【特殊许可】荒钩爪狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：极圈】极圈深处同时观\r\n测到了冰牙龙与荒钩爪轰龙！小心冰\r\n牙龙重伤之际荒钩爪狂暴乱入，在极\r\n寒冰原迎战双重猛兽！",
            [3] = "狩猎1头冰牙龙和1头荒钩爪轰龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Grimclaw G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Polar Field] A Barioth and a\r\nGrimclaw Tigrex have been sighted in\r\nthe Polar Field! Watch out for\r\nGrimclaw Tigrex joining the fray\r\nmid-hunt!",
            [3] = "Hunt a Barioth and a Grimclaw Tigrex",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940910, host = 315645, map = 10, folder = "m64_normal", supply = 319416, dbg = "GU40910_Dreadking_X",
        life = 3, money = 32700, village = 1100, rank = 2200,
        boss = { 769, 1026 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 112, 116 }, atk = { 126, 128 }, parts = { 150, 150 }, other = { 137, 137 }, scale_tbl = { 6, 41 },
        zhs = {
            [0] = "【特殊许可】黑炎王狩猎委托X",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：塔之秘境\r\n（GU·古塔回廊）】塔之秘境\r\n（GU·古塔回廊）观测到了紫毒姬与\r\n黑炎王这对二名雌雄双龙！必须在伴\r\n侣赶来汇合之前抓紧削弱第一头目标，\r\n否则将陷入绝境！",
            [3] = "狩猎1头紫毒姬雌火龙和1头黑炎王雄火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadking X: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Forlorn Arena (GU)] Both a\r\nDreadqueen Rathian and a Dreadking\r\nRathalos have been spotted in the\r\nForlorn Arena (GU). Hope you can take\r\none out before its mate appears!",
            [3] = "Hunt a Dreadqueen Rathian and a Dreadking Rathalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940414, host = 315645, map = 14, folder = "m65_normal", supply = 319416, dbg = "GU40414_Dreadqueen_G4",
        life = 3, money = 34800, village = 1150, rank = 2240,
        boss = { 513, 769 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 116, 120 }, atk = { 128, 130 }, parts = { 152, 152 }, other = { 137, 137 }, scale_tbl = { 6, 6 },
        zhs = {
            [0] = "【特殊许可】紫毒姬狩猎委托G4",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：遗群岭·山顶】无人山\r\n岭之巅观测到了金火龙与紫毒姬雌火\r\n龙双双现身！唯有持有特殊许可的资\r\n深猎人方能登上群峰绝顶迎接这场金\r\n色与剧毒的决战！",
            [3] = "狩猎1头金火龙和1头紫毒姬雌火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadqueen G4: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Ruined Pinnacle] Sightings of\r\na Gold Rathian and a Dreadqueen\r\nRathian at the Ruined Pinnacle! Only\r\nexperienced Special Permit holders may\r\ntake on this summit duel.",
            [3] = "Hunt a Gold Rathian and a Dreadqueen Rathian",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941114, host = 315675, map = 14, folder = "m65_normal", supply = 319416, dbg = "GU41114_Grimclaw_G4",
        life = 1, money = 45000, village = 1500, rank = 3080,
        boss = { 1056 }, cond = { 1 }, param = { 0 },
        vital = { 138 }, atk = { 135 }, parts = { 154 }, other = { 137 }, scale_tbl = { 20 },
        zhs = {
            [0] = "【特殊许可】荒钩爪狩猎委托G4",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：遗群岭·山顶】无人山\r\n岭之巅出现了凶猛的荒钩爪轰龙！注\r\n意：本次任务只要力尽一次便会直接\r\n失败，请在山巅绝壁之上全神贯注迎\r\n击！",
            [3] = "狩猎1头荒钩爪轰龙",
            [4] = "力尽1次、报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Grimclaw G4: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Ruined Pinnacle] Your target\r\nis a Grimclaw Tigrex at the Ruined\r\nPinnacle. Careful, though—if you faint\r\neven once you will fail the Quest!",
            [3] = "Hunt a Grimclaw Tigrex",
            [4] = "Faint once, reward hits 0, or time expires",
        },
    },
    {
        no = 940415, host = 315645, map = 14, folder = "m68_normal", alt_folder = "m61_normal", supply = 319416, dbg = "GU40415_Dreadqueen_G5",
        life = 3, money = 43200, village = 1450, rank = 2900,
        boss = { 1026, 769 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 118, 124 }, atk = { 131, 133 }, parts = { 154, 154 }, other = { 137, 137 }, scale_tbl = { 41, 20 },
        zhs = {
            [0] = "【特殊许可】紫毒姬狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：禁足地】禁足地深处同\r\n时观测到了黑炎王与紫毒姬雌火龙的\r\n二名反应！必须在黑炎王倒下或重伤\r\n之际提防紫毒女皇携剧毒风暴压阵登\r\n场，唯有百战老猎人方能攻克！",
            [3] = "狩猎1头黑炎王雄火龙和1头紫毒姬雌火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadqueen G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Sanctuary] Both a Dreadking\r\nRathalos and a Dreadqueen Rathian have\r\nbeen sighted in the Sanctuary! Brace\r\nyourself for the toxic queen joining\r\nthe battle mid-hunt!",
            [3] = "Hunt a Dreadking Rathalos and a Dreadqueen Rathian",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940914, host = 315645, map = 14, folder = "m66_normal", supply = 319416, dbg = "GU40914_Dreadking_G4",
        life = 3, money = 42600, village = 1420, rank = 2860,
        boss = { 514, 1026 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 116, 122 }, atk = { 130, 132 }, parts = { 152, 154 }, other = { 137, 137 }, scale_tbl = { 6, 41 },
        zhs = {
            [0] = "【特殊许可】黑炎王狩猎委托G4",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：修雷德城】传说中的废\r\n墟古城修雷德城上空盘旋着银火龙与\r\n黑炎王雄火龙！在雷云压境的古城庭\r\n院中先后迎战苍银与黑炎双王，切莫\r\n大意！",
            [3] = "狩猎1头银火龙和1头黑炎王雄火龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Dreadking G4: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Castle Schrade] Both a Silver\r\nRathalos and a Dreadking Rathalos have\r\nbeen spotted circling Castle Schrade!\r\nConquer the twin kings of silver flame\r\nand dark fire in the ruined courtyard!",
            [3] = "Hunt a Silver Rathalos and a Dreadking Rathalos",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941415, host = 315645, map = 14, folder = "m67_normal", supply = 319416, dbg = "GU41415_Rustrazor_G5",
        life = 3, money = 45600, village = 1520, rank = 3040,
        boss = { 20, 1044 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 116, 126 }, atk = { 129, 133 }, parts = { 152, 154 }, other = { 137, 137 }, scale_tbl = { 6, 20 },
        zhs = {
            [0] = "【特殊许可】铠裂狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：龙之墓场】巨骨累累的\r\n龙之墓场深处出现了将军镰蟹，而背\r\n负巨兽颅壳的铠裂将军镰蟹正潜伏在\r\n骸骨深渊中伺机乱入！切记严防其斩\r\n裂水柱与双钳突袭！",
            [3] = "狩猎1头将军镰蟹和1头铠裂将军镰蟹",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Rustrazor G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Wyvern's End] A Shogun\r\nCeanataur and a Rustrazor Ceanataur\r\nhave claimed the bone-strewn abyss of\r\nWyvern's End! Stay sharp as the\r\nRustrazor enters the fray mid-hunt!",
            [3] = "Hunt a Shogun Ceanataur and a Rustrazor Ceanataur",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 941015, host = 315645, map = 14, folder = "m69_normal", supply = 319416, dbg = "GU41015_Thunderlord_G5",
        life = 3, money = 46800, village = 1560, rank = 3120,
        boss = { 57, 1081 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 118, 126 }, atk = { 130, 133 }, parts = { 154, 154 }, other = { 137, 137 }, scale_tbl = { 6, 20 },
        zhs = {
            [0] = "【特殊许可】金雷公狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：遗迹平原】遗迹平原的\r\n高地草甸上同时观测到了雷狼龙与金\r\n雷公雷狼龙的强烈雷光反应！在宽阔\r\n台地上突破黄金雷霆的双重包夹，证\r\n明你的狩猎技艺！",
            [3] = "狩猎1头雷狼龙和1头金雷公雷狼龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Thunderlord G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Ancestral Steppe] Both a\r\nZinogre and a Thunderlord Zinogre have\r\nbeen sighted on the Ancestral Steppe\r\nplateau! Weather the twin thunderbolts\r\nand claim victory!",
            [3] = "Hunt a Zinogre and a Thunderlord Zinogre",
            [4] = "Reward hits 0, or time expires",
        },
    },
    {
        no = 940615, host = 315645, map = 14, folder = "m70_normal", supply = 319416, dbg = "GU40615_Silverwind_G5",
        life = 3, money = 43800, village = 1460, rank = 2940,
        boss = { 37, 1061 }, cond = { 1, 7 }, param = { 0, 30 },
        vital = { 116, 124 }, atk = { 129, 133 }, parts = { 152, 154 }, other = { 137, 137 }, scale_tbl = { 6, 20 },
        zhs = {
            [0] = "【特殊许可】白疾风狩猎委托G5",
            [1] = "龙历院首席研究员",
            [2] = "【决战场地：溪流】薄雾缭绕的溪流\r\n谷地观测到了迅龙与白疾风迅龙先后\r\n出没！在山涧林地之间小心白疾风无\r\n声无息的真空裂刃突袭，一举狩猎双\r\n影！",
            [3] = "狩猎1头迅龙和1头白疾风迅龙",
            [4] = "报酬金额为零，或时间耗尽",
        },
        en = {
            [0] = "Silverwind G5: Hunt",
            [1] = "Chief Researcher",
            [2] = "[Venue: Misty Peaks] A Nargacuga and a\r\nSilverwind Nargacuga have been spotted\r\nprowling the Misty Peaks valley! Watch\r\nfor razor-sharp wind blades when the\r\nSilverwind joins the hunt!",
            [3] = "Hunt a Nargacuga and a Silverwind Nargacuga",
            [4] = "Reward hits 0, or time expires",
        },
    },
}

local BY_NO = {}
for _, q in ipairs(QUESTS) do
    q.venue = VENUE_NAMES[q.folder]
    BY_NO[q.no] = q
end

local OUT = "gu_deviant_ex_arena_quests/"
local SESSION = os.date("%Y%m%d_%H%M%S")
local LOG = { session = SESSION, schema = "gu_deviant_ex_arena_quests/1", events = {} }
local STATE = {
    errors = 0, disabled = false, hooks = 0, hooks_failed = {},
    dict_ready = false, dict_dirty = false, reward_ready = false, tries = 0, last_retry = -100,
    list_adds = 0, text_calls = 0, map_name_calls = 0, pos_writes = 0, managed = {},
    managed_prewarmed = false, managed_dirty = false, managed_prewarm_tries = 0,
    managed_last_health = -100, managed_health_due = false, managed_health_reason = nil,
    last_quest_active = nil,
}
local MANAGED_PREWARM_MAX_TRIES = 15
local MANAGED_HEALTH_PERIOD_SEC = 10.0

local function flush() pcall(function() json.dump_file(OUT .. "log_" .. SESSION .. ".json", LOG) end) end
local function event(msg)
    LOG.events[#LOG.events + 1] = { t = os.clock(), msg = tostring(msg) }
    if #LOG.events > 160 then table.remove(LOG.events, 1) end
    pcall(log.info, "[gu_deviant_ex_arena] " .. tostring(msg))
    flush()
end
local function safe(fn) local ok, r = pcall(fn); if ok then return r end; return nil end
local function strike(where, err)
    STATE.errors = STATE.errors + 1
    event(string.format("error %d/%d at %s: %s", STATE.errors, CONFIG.max_errors, where, tostring(err)))
    if STATE.errors >= CONFIG.max_errors and not STATE.disabled then
        STATE.disabled = true
        event("DISABLED after " .. STATE.errors .. " errors; no further engine writes")
    end
end

-- ---- managed helpers ---------------------------------------------------------------------------

local function obj_type(obj) return safe(function() return obj:get_type_definition():get_full_name() end) end
local function is_array(v) return safe(function() return v:get_type_definition():is_array() end) == true end
local function arr_size(v) return safe(function() return v:get_size() end) end
local function arr_get(v, i)
    local e = safe(function() return v:get_element(i) end)
    if e == nil then e = safe(function() return v[i] end) end
    return e
end
local function num(v)
    if type(v) == "number" then return v end
    if type(v) ~= "userdata" then return tonumber(v) end
    local n = safe(function() return sdk.to_int64(v) end)
    if n ~= nil then return tonumber(n) end
    n = safe(function() return v:get_field("value__") end) or safe(function() return v:get_field("mValue") end) or safe(function() return v:get_field("m_value") end)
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
    if tn == nil then return nil, "source array has no type" end
    local elem = tn:sub(-2) == "[]" and tn:sub(1, -3) or tn
    local rt = safe(function() return sdk.typeof(elem) end) or safe(function() return sdk.find_type_definition(elem) end)
    if rt == nil then return nil, "element type " .. elem .. " not resolvable" end
    local a = safe(function() return sdk.create_managed_array(rt, n) end)
    if a == nil then return nil, "create_managed_array " .. elem .. " x" .. n .. " failed" end
    local pinned = safe(function() return a:add_ref_permanent() end)
    if pinned == nil then
        event("new_array_like: add_ref_permanent failed for " .. elem .. " x" .. tostring(n))
        return nil, "add_ref_permanent " .. elem .. " x" .. n .. " failed"
    end
    return pinned, nil
end
local function elem_kind(array)
    local tn = obj_type(array)
    if tn == nil or tn:sub(-2) ~= "[]" then return nil end
    local elem = tn:sub(1, -3)
    local size = ({ ["System.Byte"] = 1, ["System.SByte"] = 1, ["System.UInt16"] = 2, ["System.Int16"] = 2,
        ["System.UInt32"] = 4, ["System.Int32"] = 4, ["System.Single"] = 4, ["System.Boolean"] = 1,
        ["snow.gui.SnowGuiCommonUtility.Icon.EnemyIconFrameForQuestOrder"] = 4 })[elem]
    return { elem = elem, size = size }
end
local function elem_write(a, i, v, kind)
    if kind and kind.size == 1 and pcall(function() a:write_byte(0x20 + i, v) end) then return true end
    if kind and kind.size == 2 and pcall(function() a:write_word(0x20 + 2 * i, v) end) then return true end
    if kind and kind.size == 4 and pcall(function() a:write_dword(0x20 + 4 * i, v) end) then return true end
    local m = to_managed(v)
    if pcall(function() a[i] = m end) then return true end
    return pcall(function() a:call("Set", i, m) end)
end
local function elem_read(a, i, kind)
    if kind and kind.size == 1 then
        local v = safe(function() return a:read_byte(0x20 + i) end)
        if v ~= nil then return tonumber(v) end
    elseif kind and kind.size == 2 then
        local v = safe(function() return a:read_word(0x20 + 2 * i) end)
        if v ~= nil then return tonumber(v) end
    elseif kind and kind.size == 4 then
        local v = safe(function() return a:read_dword(0x20 + 4 * i) end)
        if v ~= nil then return tonumber(v) end
    end
    return num(arr_get(a, i))
end
local function arr_set(a, i, v, kind)
    return elem_write(a, i, v, kind or elem_kind(a))
end
local function arr_values(a)
    local out = {}
    local n = arr_size(a) or 0
    for i = 0, n - 1 do out[#out + 1] = num(arr_get(a, i)) or 0 end
    return out
end
local function set_array(obj, name, values)
    local src = get(obj, name)
    if src == nil or not is_array(src) then return false, name .. " is not an array" end
    local a, why = new_array_like(src, #values)
    if a == nil then return false, why end
    local kind = elem_kind(a)
    for i = 1, #values do
        if not arr_set(a, i - 1, values[i], kind) then return false, string.format("%s[%d] write failed", name, i - 1) end
    end
    for i = 1, #values do
        local got = elem_read(a, i - 1, kind)
        if got == nil or math.abs(got - values[i]) > 0.001 then
            return false, string.format("%s[%d] reads %s, expected %s", name, i - 1, tostring(got), tostring(values[i]))
        end
    end
    local ok, err = put(obj, name, a)
    if not ok then return false, name .. " set_field: " .. tostring(err) end
    return true, nil
end

local function deep_clone(src)
    local tn = obj_type(src)
    if tn == nil then return nil, "source has no type" end
    local inst = safe(function() return sdk.create_instance(tn, true) end)
    if inst == nil then return nil, "create_instance " .. tn .. " failed" end
    local pinned = safe(function() return inst:add_ref_permanent() end)
    if pinned == nil then
        event("deep_clone: add_ref_permanent failed for " .. tn)
        return nil, "add_ref_permanent " .. tn .. " failed"
    end
    inst = pinned
    for _, fname in ipairs(fields_of(src)) do
        local v = get(src, fname)
        if v ~= nil and type(v) == "userdata" and is_array(v) then
            local sz = arr_size(v) or 0
            local a, why = new_array_like(v, sz)
            if a == nil then return nil, fname .. ": " .. tostring(why) end
            local kind = elem_kind(a)
            for i = 0, sz - 1 do
                if not arr_set(a, i, arr_get(v, i), kind) then return nil, string.format("%s[%d] copy failed", fname, i) end
            end
            local ok, err = put(inst, fname, a)
            if not ok then return nil, fname .. " set_field: " .. tostring(err) end
        elseif v ~= nil then
            local ok, err = put(inst, fname, v)
            if not ok then return nil, fname .. " set_field: " .. tostring(err) end
        end
    end
    return inst, nil
end

local function pad7(arr, fill)
    local out = {}
    for i = 1, 7 do out[i] = arr[i] ~= nil and arr[i] or (fill or 0) end
    return out
end

-- Verified snow.gui.SnowGuiCommonUtility.Icon.EnemyIconFrameForQuestOrder frames (TDB v71).
local ICON_FRAME_BY_EMTYPE = {
    [1]    = 0,  -- EM_001 (Rathian)
    [2]    = 1,  -- EM_002 (Rathalos)
    [7]    = 4,  -- EM_007 (Diablos)
    [19]   = 43, -- EM_019 (Daimyo Hermitaur)
    [20]   = 44, -- EM_020 (Shogun Ceanataur)
    [32]   = 9,  -- EM_032 (Tigrex)
    [37]   = 10, -- EM_037 (Nargacuga)
    [42]   = 11, -- EM_042 (Barioth, Q941115)
    [57]   = 15, -- EM_057 (Zinogre)
    [60]   = 17, -- EM_060 (Arzuros)
    [61]   = 18, -- EM_061 (Lagombi)
    [81]   = 50, -- EM_081 (Astalos)
    [82]   = 20, -- EM_082 (Mizutsune)
    [513]  = 41, -- EM_001_02 (Gold Rathian, Q940414)
    [514]  = 42, -- EM_002_02 (Silver Rathalos)
    [769]  = 69, -- Dreadqueen Rathian   -> EM_001_NUSHI
    [1026] = 70, -- Dreadking Rathalos   -> EM_002_NUSHI
    [1031] = 71, -- Bloodbath Diablos    -> EM_007_NUSHI (vanilla fallback)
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
    if type(q.icon) == "table" and #q.icon > 0 then
        for i = 1, 5 do out[i] = q.icon[i] ~= nil and q.icon[i] or 999 end
        return out
    end
    for _, em in ipairs(q.boss or {}) do
        if em and em > 0 then
            local frame = ICON_FRAME_BY_EMTYPE[em]
            if frame ~= nil then
                out[#out + 1] = frame
            else
                event(string.format("icon warn Q%s: unmapped EmType %s -> 999", tostring(q.no), tostring(em)))
                out[#out + 1] = 999
            end
        end
    end
    while #out < 5 do out[#out + 1] = 999 end
    while #out > 5 do out[#out] = nil end
    return out
end

local function apply_quest_fields(raw, q, supply_id)
    local dual = (#q.boss == 2)
    put(raw, "_QuestNo", q.no)
    put(raw, "_DbgName", q.dbg)
    put(raw, "_QuestType", 1)
    put(raw, "_QuestLv", 5)
    put(raw, "_EnemyLv", 3)
    put(raw, "_MapNo", q.map)
    if q.folder == "m68_normal" then
        put(raw, "_BaseTime", 11)
    end
    put(raw, "_TimeLimit", 50)
    put(raw, "_QuestLife", q.life)
    put(raw, "_RemMoney", q.money)
    put(raw, "_RemVillagePoint", q.village)
    put(raw, "_RemRankPoint", q.rank)
    put(raw, "_AutoMatchHR", 10001)
    put(raw, "_InitExtraEmNum", dual and 2 or 0)
    put(raw, "_SupplyTbl", supply_id)
    set_array(raw, "_OrderType", dual and { 22, 0 } or { 22, 0 })
    set_array(raw, "_TargetType", dual and { 2, 2 } or { 2, 0 })
    set_array(raw, "_TgtEmType", dual and { q.boss[1], q.boss[2] } or { q.boss[1], 0 })
    set_array(raw, "_TgtItemId", { 67108864, 67108864 })
    set_array(raw, "_TgtNum", dual and { 1, 1 } or { 1, 0 })
    set_array(raw, "_BossEmType", pad7(q.boss, 0))
    set_array(raw, "_SwapEmRate", { 0, 0 })
    set_array(raw, "_BossSetCondition", pad7(q.cond, 0))
    set_array(raw, "_BossSetParam", pad7(q.param, 0))
    set_array(raw, "_SwapSetCondition", { 0, 0 })
    set_array(raw, "_SwapSetParam", { 0, 0 })
    set_array(raw, "_SwapExitTime", { 0, 0 })
    local icons = build_quest_icons(q)
    local ok_icon, err_icon = set_array(raw, "_Icon", icons)
    if not ok_icon then
        -- Fallback: overwrite existing 5-element enum array in place via dword writes (4-byte S32 enum)
        local cur_icon = get(raw, "_Icon")
        if cur_icon ~= nil and is_array(cur_icon) and (arr_size(cur_icon) or 0) >= 5 then
            local wrote = true
            for i = 0, 4 do
                if not pcall(function() cur_icon:write_dword(0x20 + 4 * i, icons[i + 1]) end) then
                    wrote = false
                end
            end
            if not wrote then
                event(string.format("Q%d _Icon write failed: %s", q.no, tostring(err_icon)))
            end
        else
            event(string.format("Q%d _Icon write failed: %s", q.no, tostring(err_icon)))
        end
    end
end

local function apply_enemy_fields(enemy, q)
    put(enemy, "_QuestNo", q.no)
    put(enemy, "_EmsSetNo", 0)
    set_array(enemy, "_RouteNo", pad7({ 10, (#q.boss == 2) and 10 or 0 }, 0))
    set_array(enemy, "_SubType", pad7({}, 0))
    set_array(enemy, "_IndividualType", pad7({}, 0))
    set_array(enemy, "_VitalTbl", pad7(q.vital, 0))
    set_array(enemy, "_AttackTbl", pad7(q.atk, 0))
    set_array(enemy, "_PartsTbl", pad7(q.parts, 0))
    set_array(enemy, "_OtherTbl", pad7(q.other, 0))
    set_array(enemy, "_StaminaTbl", pad7({ 3, (#q.boss == 2) and 3 or 0 }, 0))
    set_array(enemy, "_Scale", { 100, 100, 100, 100, 100, 100, 100 })
    set_array(enemy, "_ScaleTbl", pad7(q.scale_tbl, 0))
    set_array(enemy, "_Difficulty", pad7({}, 0))
    set_array(enemy, "_BossMulti", pad7({ 16, (#q.boss == 2) and 16 or 0 }, 0))
end

local function quest_manager() return safe(function() return sdk.get_managed_singleton("snow.QuestManager") end) end
local function quest_dict(mgr) mgr = mgr or quest_manager(); return mgr and get(mgr, "_QuestDataDictionary") end
local function dict_has(dict, no) return dict ~= nil and safe(function() return dict:call("ContainsKey", no) end) == true end

-- ---- 1. dictionary + reward fabrication (only for quests absent from loose tables) --------------

local function obj_of_type(obj, type_name)
    if obj == nil or type(obj) ~= "userdata" then return nil end
    if obj_type(obj) == type_name then return obj end
    for _, fname in ipairs(fields_of(obj)) do
        local v = get(obj, fname)
        if v ~= nil and type(v) == "userdata" and obj_type(v) == type_name then return v end
    end
    return nil
end

local function reward_holder()
    for _, manager_name in ipairs({ "snow.data.SystemDataManager", "snow.data.DataManager" }) do
        local dm = safe(function() return sdk.get_managed_singleton(manager_name) end)
        if dm ~= nil then
            local sys = obj_of_type(get(dm, "_QuestRewardSystem"), "snow.data.QuestRewardSystem")
            if sys ~= nil then
                local fn = obj_of_type(get(sys, "_Function"), "snow.data.QuestRewardSystemFunction")
                if fn ~= nil then
                    for _, fname in ipairs({ "_QuestDataForRewardUserDataMR", "_QuestDataForRewardUserData" }) do
                        local ud = get(fn, fname)
                        if ud ~= nil and type(ud) == "userdata" and obj_type(ud) == "snow.data.QuestDataForRewardUserData" then
                            return ud
                        end
                    end
                end
            end
        end
    end
    return nil
end

local function ensure_reward_rows()
    if STATE.reward_ready or STATE.disabled then return true end
    local holder = reward_holder()
    if holder == nil then return false end
    local rows = get(holder, "_Param")
    if rows == nil or not is_array(rows) then return false end
    local n = arr_size(rows) or 0
    local present, by_no = {}, {}
    for i = 0, n - 1 do
        local r = arr_get(rows, i)
        local qno = num(get(r, "_QuestNumber"))
        if qno then present[qno] = true; by_no[qno] = r end
    end
    local missing = {}
    for _, q in ipairs(QUESTS) do
        if not present[q.no] then missing[#missing + 1] = q end
    end
    if #missing == 0 then
        STATE.reward_ready = true
        return true
    end
    local clones = {}
    for _, q in ipairs(missing) do
        local src = by_no[q.host] or by_no[315645] or by_no[315611]
        if src ~= nil then
            local c = deep_clone(src)
            if c ~= nil and put(c, "_QuestNumber", q.no) then
                clones[#clones + 1] = c
            end
        end
    end
    if #clones == 0 then return false end
    local grown = new_array_like(rows, n + #clones)
    if grown == nil then return false end
    for i = 0, n - 1 do
        if not arr_set(grown, i, arr_get(rows, i)) then return false end
    end
    for i = 1, #clones do
        if not arr_set(grown, n + i - 1, clones[i]) then return false end
    end
    local ok = put(holder, "_Param", grown)
    if ok then
        STATE.reward_ready = (#clones == #missing)
        event(string.format("reward: appended %d rows (%d -> %d)", #clones, n, n + #clones))
    end
    return ok
end

local function ensure_all_in_dict()
    if STATE.disabled then return end
    local mgr = quest_manager()
    local dict = quest_dict(mgr)
    if mgr == nil or dict == nil then return end
    local supply_dict = get(mgr, "_SupplyDataDictionary")
    local fabricated, all_ok = 0, true
    for _, q in ipairs(QUESTS) do
        if not dict_has(dict, q.no) then
            all_ok = false
            local host = safe(function() return mgr:call("getQuestData(System.Int32)", q.host) end)
                or safe(function() return mgr:call("getQuestData(System.Int32)", 315645) end)
                or safe(function() return mgr:call("getQuestData(System.Int32)", 315611) end)
            if host ~= nil then
                local raw = safe(function() return host:call("get_RawNormal") end)
                local enemy = safe(function() return host:call("get_RawEnemy") end)
                if raw ~= nil and enemy ~= nil then
                    local nr = deep_clone(raw)
                    local ne = deep_clone(enemy)
                    local qd = deep_clone(host)
                    if nr and ne and qd then
                        local sup = q.supply
                        if supply_dict == nil or safe(function() return supply_dict:call("ContainsKey", sup) end) ~= true then
                            sup = CONFIG.supply_fallback_id
                        end
                        apply_quest_fields(nr, q, sup)
                        apply_enemy_fields(ne, q)
                        if not put(qd, "<RawNormal>k__BackingField", nr) then put(qd, "RawNormal", nr) end
                        if not put(qd, "<RawEnemy>k__BackingField", ne) then put(qd, "RawEnemy", ne) end
                        local ok = pcall(function() dict:call("Add", q.no, qd) end)
                        if not ok then pcall(function() dict:call("set_Item", q.no, qd) end) end
                        if dict_has(dict, q.no) then fabricated = fabricated + 1 end
                    end
                end
            end
        end
    end
    if fabricated > 0 then
        event(string.format("dictionary: fabricated %d missing quest(s)", fabricated))
    end
    local ready = true
    for _, q in ipairs(QUESTS) do
        if not dict_has(dict, q.no) then ready = false; break end
    end
    if ready and not STATE.dict_ready then
        STATE.dict_ready = true
        event(string.format("dictionary: all %d GU EX/G5/G4/X arena quests present", #QUESTS))
    end
    ensure_reward_rows()
end

-- ---- 2. MR M6 Hub Quest Board injection (idempotent across all 18 quests) ----------------------

local COHORT = { 315611, 315645, 315646, 315648 }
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
    if added > 0 then event("makeQuestNoList: appended " .. added .. " quest(s) to M6 board") end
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
    st.gu_ex_is_mr_m6 = (cat == 7 and lv == 5)
end
local function add_to_data_list(retval)
    if retval == nil or STATE.disabled then return end
    local st = thread.get_hook_storage()
    local is_mr_m6 = st and st.gu_ex_is_mr_m6 == true
    if st then st.gu_ex_is_mr_m6 = nil end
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
    if added > 0 then event(string.format("makeQuestList_Normal: appended %d quest(s) (%d -> %d)", added, n, n + added)) end
end

-- ---- 3. board text -----------------------------------------------------------------------------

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
local function managed_text(scope_id, lang, kind)
    local key = tostring(scope_id) .. ":" .. lang .. ":" .. tostring(kind)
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
    local seen_folders = {}
    local seen_dbg = {}
    for _, q in ipairs(QUESTS) do
        for _, lang in ipairs({ "zhs", "en" }) do
            local tbl = q[lang]
            if type(tbl) == "table" then
                for kind = 0, 4 do
                    if type(tbl[kind]) == "string" then
                        ensure_entry(tostring(q.no) .. ":" .. lang .. ":" .. tostring(kind), tbl[kind])
                    end
                end
            end
        end
        if type(q.dbg) == "string" and not seen_dbg[q.dbg] then
            seen_dbg[q.dbg] = true
            ensure_entry("dbg:" .. q.dbg, q.dbg)
        end
        -- Deduplicate venue map-name strings by q.folder (10 unique venues instead of 18 per-quest duplicates)
        if q.folder and q.venue and not seen_folders[q.folder] then
            seen_folders[q.folder] = true
            for _, lang in ipairs({ "zhs", "en" }) do
                if type(q.venue[lang]) == "string" then
                    ensure_entry(tostring(q.folder) .. ":" .. lang .. ":venue", q.venue[lang])
                end
            end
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

local function ui_scope_bind(st, no)
    local depth = st and st.gu_ex_ui_depth or 0
    if depth <= 0 or st.gu_ex_ui_stack == nil then return end
    if no and BY_NO[no] ~= nil then
        st.gu_ex_ui_stack[depth] = no
    else
        st.gu_ex_ui_stack[depth] = false
    end
end

local function quest_text_core_pre(args)
    local st = thread.get_hook_storage()
    st.gu_ex_text = nil
    local this = safe(function() return sdk.to_managed_object(args[2]) end)
    if this == nil then return end
    local raw = safe(function() return this:call("get_RawNormal") end)
    if raw == nil then return end
    local no = num(get(raw, "_QuestNo"))
    -- Bind exact questNo (or explicit vanilla `false`) into the currently active UI pre/post scope stack.
    ui_scope_bind(st, no)
    local q = no and BY_NO[no]
    if q == nil then return end
    if not CONFIG.enabled or STATE.disabled then return end
    local kind = read_int(args, 3) or 0
    local lang = CONFIG.use_english_text and "en" or "zhs"
    local text = q[lang][kind]
    if text == nil then return end
    local s = managed_text(no, lang, kind)
    if s == nil then return end
    STATE.text_calls = STATE.text_calls + 1
    st.gu_ex_text = s
    return sdk.PreHookResult.SKIP_ORIGINAL
end

local function quest_text_core_post(retval)
    local st = thread.get_hook_storage()
    local s = st and st.gu_ex_text
    if s ~= nil then
        st.gu_ex_text = nil
        return sdk.to_ptr(s)
    end
    return retval
end

-- ---- 3b. Quest Counter / Board Map destination name override (exact scoped stack, zero cross-frame window) ----

local function extract_quest_no_from_obj(obj)
    if obj == nil then return nil end
    local no = num(safe(function() return obj:call("getQuestNo") end))
    if no ~= nil then return no end
    local raw = safe(function() return obj:call("get_RawNormal") end)
    if raw ~= nil then
        no = num(get(raw, "_QuestNo"))
        if no ~= nil then return no end
    end
    return nil
end

local function quest_ui_scope_pre(args)
    local st = thread.get_hook_storage()
    local depth = (st.gu_ex_ui_depth or 0) + 1
    st.gu_ex_ui_depth = depth
    st.gu_ex_ui_stack = st.gu_ex_ui_stack or {}
    st.gu_ex_ui_stack[depth] = nil
    if not CONFIG.enabled or STATE.disabled then return end
    -- Try args[3] / args[4] (QuestData in GuiQuestCounterOrder, QuestBoardOrder, or QuestboardList)
    local qd = args and args[3] and safe(function() return sdk.to_managed_object(args[3]) end)
    local no = extract_quest_no_from_obj(qd)
    if no == nil and args and args[4] then
        local qd4 = safe(function() return sdk.to_managed_object(args[4]) end)
        no = extract_quest_no_from_obj(qd4)
    end
    if no == nil and args and args[2] then
        local this = safe(function() return sdk.to_managed_object(args[2]) end)
        if this ~= nil then
            local cand = safe(function() return this:call("get_QuestData") end)
                or safe(function() return this:call("getSelectedQuestData") end)
                or get(this, "_QuestData")
            no = extract_quest_no_from_obj(cand)
        end
    end
    if no ~= nil then
        st.gu_ex_ui_stack[depth] = (BY_NO[no] ~= nil) and no or false
    end
end

-- Strict synchronous scope for Start Menu Quest Info (GuiSTMQuestInfo) and Lobby Quest Info Window
-- (GuiLobbyQuestInfoWindow): covers accepted/waiting state (_QuestStatus == 1 Ready) as well as in-quest (== 2 Play).
-- Defaults to explicit `false` so vanilla accepted quests NEVER leak or get rewritten.
local function active_quest_ui_scope_pre(args)
    local st = thread.get_hook_storage()
    local depth = (st.gu_ex_ui_depth or 0) + 1
    st.gu_ex_ui_depth = depth
    st.gu_ex_ui_stack = st.gu_ex_ui_stack or {}
    st.gu_ex_ui_stack[depth] = false
    if not CONFIG.enabled or STATE.disabled then return end
    local mgr = quest_manager()
    local status = mgr and num(get(mgr, "_QuestStatus"))
    if status == 1 or status == 2 then
        local ano = num(safe(function() return mgr:call("get_ActiveQuestNo") end))
            or num(safe(function() return mgr:call("getQuestNo") end))
        if ano and BY_NO[ano] ~= nil then
            st.gu_ex_ui_stack[depth] = ano
        end
    end
end

local function quest_ui_scope_post(retval)
    local st = thread.get_hook_storage()
    if st and (st.gu_ex_ui_depth or 0) > 0 then
        local depth = st.gu_ex_ui_depth
        if st.gu_ex_ui_stack then st.gu_ex_ui_stack[depth] = nil end
        st.gu_ex_ui_depth = depth - 1
    end
    return retval
end

local function get_map_name_pre(args)
    local st = thread.get_hook_storage()
    st.gu_ex_map_name = nil
    if not CONFIG.enabled or STATE.disabled then return end
    local map_no = read_int(args, 3)
    if map_no == nil then return end
    local qno = nil
    local depth = st.gu_ex_ui_depth or 0
    if depth > 0 and st.gu_ex_ui_stack then
        local scoped = st.gu_ex_ui_stack[depth]
        -- If scoped == false, this UI update is rendering a vanilla quest: NEVER fall back to active quest or overwrite!
        if scoped == false then return end
        if type(scoped) == "number" then qno = scoped end
    else
        -- Outside board/counter UI scopes, allow active in-quest HUD/menu map name lookup when in a custom quest.
        local mgr = quest_manager()
        local status = mgr and num(get(mgr, "_QuestStatus"))
        if status == 2 then
            local ano = num(safe(function() return mgr:call("get_ActiveQuestNo") end))
            if ano and BY_NO[ano] ~= nil then qno = ano end
        end
    end
    local q = qno and BY_NO[qno]
    if q == nil or map_no ~= q.map then return end
    local lang = CONFIG.use_english_text and "en" or "zhs"
    local vname = q.venue and q.venue[lang]
    if vname == nil then return end
    local s = managed_text(q.folder, lang, "venue")
    if s == nil then return end
    STATE.map_name_calls = STATE.map_name_calls + 1
    st.gu_ex_map_name = s
    return sdk.PreHookResult.SKIP_ORIGINAL
end

local function get_map_name_post(retval)
    local st = thread.get_hook_storage()
    local s = st and st.gu_ex_map_name
    if s ~= nil then
        st.gu_ex_map_name = nil
        return sdk.to_ptr(s)
    end
    return retval
end

-- ---- 4. isSingleQuest --------------------------------------------------------------------------

local function is_single_quest_pre(args)
    local st = thread.get_hook_storage()
    st.gu_ex_single = nil
    local n2 = read_int(args, 2)
    local n3 = read_int(args, 3)
    if (n2 and BY_NO[n2] ~= nil) or (n3 and BY_NO[n3] ~= nil) then
        st.gu_ex_single = true
        return sdk.PreHookResult.SKIP_ORIGINAL
    end
end

local function is_single_quest_post(retval)
    local st = thread.get_hook_storage()
    if st and st.gu_ex_single then
        st.gu_ex_single = false
        return sdk.to_ptr(0)
    end
    return retval
end

-- ---- 5. multi-venue boss spawn position wiring (setupEnemyBossInitSetPosRot) -------------------

local function struct_write(holder, field, type_name, comps, check_component, want)
    local cur = get(holder, field)
    if cur ~= nil and type(cur) == "userdata" then
        pcall(function()
            for k, v in pairs(comps) do cur:set_field(k, v) end
        end)
        put(holder, field, cur)
        local re = get(holder, field)
        local got = re and num(safe(function() return re:get_field(check_component) end))
        if got ~= nil and math.abs(got - want) < 0.01 then return true end
    end
    local td = safe(function() return sdk.find_type_definition(type_name) end)
    local vt = td and safe(function() return ValueType.new(td) end)
    if vt ~= nil then
        pcall(function()
            for k, v in pairs(comps) do vt:set_field(k, v) end
        end)
        local ok = put(holder, field, vt)
        local cur2 = get(holder, field)
        local got = cur2 and num(safe(function() return cur2:get_field(check_component) end))
        if ok and got ~= nil and math.abs(got - want) < 0.01 then return true end
    end
    return false
end

local function write_vec3_fallback(param, x, y, z)
    -- Exact TDB/disassembly layout of snow.quest.EnemySetParam (0x2b494d5 & 0x2c9e065):
    -- _SetPos at +0x20 (f32 x), +0x24 (f32 y), +0x28 (f32 z). Writing exact floats avoids ValueType copy bugs.
    local ok = pcall(function()
        param:write_float(0x20, x)
        param:write_float(0x24, y)
        param:write_float(0x28, z)
    end)
    if ok then
        local rx = safe(function() return param:read_float(0x20) end)
        local ry = safe(function() return param:read_float(0x24) end)
        local rz = safe(function() return param:read_float(0x28) end)
        if rx ~= nil and ry ~= nil and rz ~= nil
            and math.abs(rx - x) < 0.01 and math.abs(ry - y) < 0.01 and math.abs(rz - z) < 0.01 then
            return true
        end
    end
    return struct_write(param, "_SetPos", "via.vec3", { x = x, y = y, z = z }, "x", x)
end

local function write_quat_fallback(param, x, y, z, w)
    -- Exact TDB/disassembly layout of snow.quest.EnemySetParam (0x2b49506 & 0x2c9e05b):
    -- _SetRot at +0x30 (f32 x), +0x34 (f32 y), +0x38 (f32 z), +0x3c (f32 w).
    local ok = pcall(function()
        param:write_float(0x30, x)
        param:write_float(0x34, y)
        param:write_float(0x38, z)
        param:write_float(0x3c, w)
    end)
    if ok then
        local rw = safe(function() return param:read_float(0x3c) end)
        if rw ~= nil and math.abs(rw - w) < 0.01 then return true end
    end
    return struct_write(param, "_SetRot", "via.Quaternion", { x = x, y = y, z = z, w = w }, "w", w)
end

local function enemy_set_param(arg)
    if arg == nil then return nil end
    local obj = arg
    if obj_type(obj) == nil then
        obj = safe(function() return sdk.to_managed_object(arg) end)
    end
    if obj == nil then return nil end
    local tn = obj_type(obj) or ""
    if tn == "snow.quest.EnemySetParam" or tn:find("EnemySetParam", 1, true) then return obj end
    local direct = safe(function() return obj:call("get_EnemySetParam") end)
        or get(obj, "<EnemySetParam>k__BackingField")
    if direct == nil and tn == "snow.enemy.EnemySetInfo" then
        direct = safe(function()
            local ptr = obj:read_qword(0x20)
            if ptr ~= nil and ptr ~= 0 then return sdk.to_managed_object(ptr) end
            return nil
        end)
    end
    if direct ~= nil then return direct end
    for _, fname in ipairs(fields_of(obj)) do
        local v = get(obj, fname)
        if v ~= nil and type(v) == "userdata" then
            local vtn = obj_type(v) or ""
            if vtn == "snow.quest.EnemySetParam" or vtn:find("EnemySetParam", 1, true) then return v end
        end
    end
    return nil
end

local function setup_pos_pre(args)
    local st = thread.get_hook_storage()
    st.gu_ex_pos = nil
    st.gu_ex_qno = nil
    if STATE.disabled then return end
    local mgr = quest_manager()
    if mgr == nil then return end
    local no = num(safe(function() return mgr:call("getQuestNo") end))
    if no == nil or BY_NO[no] == nil then return end
    st.gu_ex_pos = args[3]
    st.gu_ex_qno = no
end

local function active_map_folder()
    local mm = safe(function() return sdk.get_managed_singleton("snow.QuestMapManager") end)
    local f = mm and safe(function() return mm:call("getCurrentMapFolder") end)
    local n = f and safe(function() return f:call("get_Name") end)
    if n == nil then return nil end
    if type(n) == "string" then return n end
    return safe(function() return n:call("ToString") end) or safe(function() return tostring(n) end)
end

local function write_param_spawn(qno, q, venue, param)
    if param == nil then return false end
    local em = num(get(param, "_TypeValue"))
        or num(safe(function() return param:call("get_EmType") end))
        or safe(function() return param:read_dword(0x40) end)
    local spec
    if q.boss[2] ~= nil and q.boss[1] == q.boss[2] and em == q.boss[1] then
        STATE.same_em_seq = STATE.same_em_seq or {}
        local n = (STATE.same_em_seq[qno] or 0) + 1
        STATE.same_em_seq[qno] = n
        spec = (n % 2 == 1) and venue.slot0 or venue.slot1
    elseif q.boss[2] ~= nil and em == q.boss[2] then
        spec = venue.slot1
    elseif em == q.boss[1] then
        spec = venue.slot0
    end
    if spec == nil then return false end
    local bx = safe(function() return param:read_float(0x20) end) or -999
    local by = safe(function() return param:read_float(0x24) end) or -999
    local bz = safe(function() return param:read_float(0x28) end) or -999
    local cur_blk = safe(function() return param:read_dword(0x48) end)
    local yaw = spec.angle * math.pi / 180.0
    local rot_ok = write_quat_fallback(param, 0, math.sin(yaw * 0.5), 0, math.cos(yaw * 0.5))
    local pos_ok = write_vec3_fallback(param, spec.x, spec.y, spec.z)
    local blk_ok = true
    if cur_blk == nil or cur_blk == 0 then
        blk_ok = pcall(function() param:write_dword(0x48, 1) end)
    end
    local ax = safe(function() return param:read_float(0x20) end) or -999
    local ay = safe(function() return param:read_float(0x24) end) or -999
    local az = safe(function() return param:read_float(0x28) end) or -999
    local ablk = safe(function() return param:read_dword(0x48) end)
    if pos_ok and rot_ok and blk_ok then
        STATE.pos_writes = STATE.pos_writes + 1
        STATE.spawn_diag_t = os.clock() + 15.0
        STATE.spawn_diag_qno = qno
        if STATE.pos_writes <= 40 then
            event(string.format("spawn Q%d (%s) EmType %d [%s]: (%.2f,%.2f,%.2f blk=%s) -> (%.3f, %.3f, %.3f blk=%s) angle %.1f",
                qno, q.folder, em, tostring(obj_type(param)), bx, by, bz, tostring(cur_blk), ax, ay, az, tostring(ablk), spec.angle))
        end
        return true
    else
        event(string.format("spawn Q%d EmType %d write failed (pos=%s rot=%s block=%s)",
            qno, tostring(em), tostring(pos_ok), tostring(rot_ok), tostring(blk_ok)))
        return false
    end
end

local function setup_pos_post(r)
    local st = thread.get_hook_storage()
    local arg = st.gu_ex_pos
    local qno = st.gu_ex_qno
    st.gu_ex_pos = nil
    st.gu_ex_qno = nil
    if arg == nil or qno == nil or not CONFIG.enabled or STATE.disabled then return r end
    local q = BY_NO[qno]
    local active_folder = active_map_folder()
    local venue = q and (
        (active_folder and (active_folder == q.folder or active_folder == q.alt_folder) and VENUE_SPAWNS[active_folder])
        or VENUE_SPAWNS[q.folder]
    )
    if venue == nil then return r end
    write_param_spawn(qno, q, venue, enemy_set_param(arg))
    return r
end

-- Real normal-quest spawn position path (disassembly 0x2b49140 snow.QuestManager.setupQuestEnemyPosition):
-- iterates _BossSetNoTbl[0..6] -> _BossSet[idx].EmSetId -> EnemyManager.getEnemySetInfo(setId) -> EnemySetParam.
local function setup_quest_em_pos_pre(args)
    local st = thread.get_hook_storage()
    st.gu_ex_qpos_no = nil
    if not CONFIG.enabled or STATE.disabled then return end
    local mgr = quest_manager()
    if mgr == nil then return end
    local no = num(safe(function() return mgr:call("getQuestNo") end))
        or num(safe(function() return mgr:call("get_ActiveQuestNo") end))
    if no == nil or BY_NO[no] == nil then return end
    st.gu_ex_qpos_no = no
end

local function setup_quest_em_pos_post(r)
    local st = thread.get_hook_storage()
    local qno = st and st.gu_ex_qpos_no
    if st then st.gu_ex_qpos_no = nil end
    if qno == nil or not CONFIG.enabled or STATE.disabled then return r end
    local q = BY_NO[qno]
    local active_folder = active_map_folder()
    local venue = q and (
        (active_folder and (active_folder == q.folder or active_folder == q.alt_folder) and VENUE_SPAWNS[active_folder])
        or VENUE_SPAWNS[q.folder]
    )
    if venue == nil then return r end
    local mgr = quest_manager()
    local emgr = safe(function() return sdk.get_managed_singleton("snow.enemy.EnemyManager") end)
    if mgr == nil or emgr == nil then return r end
    if STATE.same_em_seq then STATE.same_em_seq[qno] = nil end
    local wrote_any = false
    -- Primary path: iterate EnemyManager._EnemySetInfoList directly (exact field at +0x410,
    -- which EnemyManager.getEnemySetInfo(0x2ccd200) indexes into).
    local info_list = get(emgr, "_EnemySetInfoList")
        or safe(function() return emgr:call("getEnemySetInfoList") end)
    local list_cnt = 0
    local list_items = nil
    if info_list ~= nil then
        list_cnt = num(get(info_list, "_size"))
            or num(safe(function() return info_list:call("get_Count") end))
            or 0
        list_items = get(info_list, "_items")
    end
    for i = 0, list_cnt - 1 do
        local info = (list_items ~= nil and arr_get(list_items, i))
            or safe(function() return info_list:call("get_Item", i) end)
        local param = enemy_set_param(info)
        if param ~= nil and write_param_spawn(qno, q, venue, param) then
            wrote_any = true
        end
    end
    if not wrote_any then
        local diag = {}
        for i = 0, math.min(list_cnt - 1, 7) do
            local info = (list_items ~= nil and arr_get(list_items, i))
                or safe(function() return info_list:call("get_Item", i) end)
            local param = enemy_set_param(info)
            local em = param and num(get(param, "_TypeValue"))
            diag[#diag + 1] = string.format("[%d]=%s/%s/em=%s",
                i, tostring(obj_type(info)), tostring(obj_type(param)), tostring(em))
        end
        event(string.format("setupQuestEnemyPosition Q%d (%s): wrote 0 (info_list=%d %s)",
            qno, q.folder, list_cnt, table.concat(diag, ", ")))
    end
    return r
end

-- ---- hook installation -------------------------------------------------------------------------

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
    install("snow.gui.fsm.questcounter.GuiQuestCounterOrder", "updateQuestCounterOrderNormalQuestInfo", quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.QuestBoardOrder", "_update_normal", quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.QuestboardList", "updateItem", quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.fsm.startmenu.GuiSTMQuestInfo", "setupQuestInfo", active_quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.fsm.startmenu.GuiSTMQuestInfo", "updateQuestInfoPage", active_quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.fsm.startmenu.GuiSTMQuestInfo", "setDestinationPage", active_quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.GuiLobbyQuestInfoWindow", "updateQuestInfo", active_quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.GuiLobbyQuestInfoWindow", "updateQuestInfoWindow", active_quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.GuiLobbyQuestInfoWindow", "updateQuestInfoWindowInTrainingArea", active_quest_ui_scope_pre, quest_ui_scope_post)
    install("snow.gui.MessageManager", "getMapNameMessage", get_map_name_pre, get_map_name_post)
    install("snow.quest.QuestUtility", "isSingleQuest", is_single_quest_pre, is_single_quest_post)
    install("snow.QuestManager", "setupEnemyBossInitSetPosRot", setup_pos_pre, setup_pos_post)
    install("snow.QuestManager", "setupQuestEnemyPosition", setup_quest_em_pos_pre, setup_quest_em_pos_post)
    event(string.format("hooks installed %d, failed %d%s", STATE.hooks, #STATE.hooks_failed,
        #STATE.hooks_failed > 0 and (" (" .. table.concat(STATE.hooks_failed, "; ") .. ")") or ""))
end

-- ---- frame retry + UI --------------------------------------------------------------------------

re.on_frame(function()
    if STATE.disabled then return end
    if STATE.spawn_diag_t ~= nil and os.clock() >= STATE.spawn_diag_t then
        local qno = STATE.spawn_diag_qno
        STATE.spawn_diag_t = nil
        STATE.spawn_diag_qno = nil
        pcall(function()
            local emgr = sdk.get_managed_singleton("snow.enemy.EnemyManager")
            if emgr == nil then return end
            local bc = num(safe(function() return emgr:call("getBossEnemyCount") end)) or -1
            if bc > 0 then return end
            local info_list = get(emgr, "_EnemySetInfoList")
            local cnt = info_list and (num(get(info_list, "_size")) or 0) or 0
            local items = info_list and get(info_list, "_items")
            local parts = {}
            for i = 0, math.min(cnt - 1, 3) do
                local inf = items and arr_get(items, i)
                if inf then
                    local st_v = safe(function() return inf:read_dword(0x18) end)
                    local wt_v = safe(function() return inf:read_float(0x28) end)
                    local ds_v = safe(function() return inf:read_dword(0x2c) end)
                    local ow_v = safe(function() return inf:read_qword(0x50) end)
                    local p = enemy_set_param(inf)
                    local em_v = p and safe(function() return p:read_dword(0x40) end)
                    local idx_v = em_v and em_v > 0 and num(safe(function() return emgr:call("convertEnemyTypeIndex", em_v) end))
                    local rdy = idx_v and safe(function() return emgr:call("isLoadFinishPrefab", idx_v) end)
                    parts[#parts + 1] = string.format("[%d]em=%s idx=%s rdy=%s st=%s wt=%.1f ds=%s ow=%s",
                        i, tostring(em_v), tostring(idx_v), tostring(rdy), tostring(st_v), tonumber(wt_v) or -1, tostring(ds_v), tostring(ow_v ~= 0))
                end
            end
            event(string.format("spawn_diag Q%s bosses=%d list=%d %s", tostring(qno), bc, cnt, table.concat(parts, "; ")))
        end)
    end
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
        if STATE.dict_dirty or (not (STATE.dict_ready and STATE.reward_ready) and STATE.tries < CONFIG.max_tries) then
            STATE.dict_dirty = false
            if STATE.tries < CONFIG.max_tries then STATE.tries = STATE.tries + 1 end
            ensure_all_in_dict()
        end
    end)
    if not ok then strike("on_frame", err) end
end)

re.on_draw_ui(function()
    local ok_node, open = pcall(imgui.tree_node, string.format("GU %d Deviant EX/G5/G4/X Arena Quests (m60/m62..m70)", #QUESTS))
    if not ok_node or not open then return end
    pcall(function()
        local dict = quest_dict()
        local present = 0
        for _, q in ipairs(QUESTS) do if dict_has(dict, q.no) then present = present + 1 end end
        imgui.text(string.format("In _QuestDataDictionary: %d/%d | rewards: %s | board adds: %d | map UI: %d | spawns: %d",
            present, #QUESTS, tostring(STATE.reward_ready), STATE.list_adds, STATE.map_name_calls, STATE.pos_writes))
        imgui.text(string.format("hooks: %d | errors: %d/%d%s", STATE.hooks, STATE.errors, CONFIG.max_errors,
            STATE.disabled and " (DISABLED)" or ""))
        if STATE.hooks_failed[1] then imgui.text("hook miss: " .. table.concat(STATE.hooks_failed, "; ")) end
        local ch_en, val_en = imgui.checkbox("Enable custom quest text & destination UI", CONFIG.enabled)
        if ch_en then CONFIG.enabled = val_en; event("enabled: " .. tostring(val_en)) end
        local ch, val = imgui.checkbox("Use English quest text (default OFF = Simplified Chinese)", CONFIG.use_english_text)
        if ch then CONFIG.use_english_text = val; event("english text: " .. tostring(val)) end
        if imgui.button("Retry dictionary / reward sync now") then
            STATE.dict_ready = false
            STATE.reward_ready = false
            STATE.tries = 0
            STATE.last_retry = -100
            STATE.managed_dirty = true
            STATE.managed_prewarm_tries = 0
            event("manual retry requested")
        end
        for _, q in ipairs(QUESTS) do
            local vname = q.venue and (CONFIG.use_english_text and q.venue.en or q.venue.zhs) or q.folder
            imgui.text(string.format("  [%d] %s -> %s [%s] (Map %d, in_dict=%s)",
                q.no, q.zhs[0], q.folder, vname, q.map, tostring(dict_has(dict, q.no))))
        end
    end)
    pcall(imgui.tree_pop)
end)

if re and type(re.on_script_reset) == "function" then
    re.on_script_reset(function()
        STATE.dict_dirty = false
        STATE.managed_dirty = false
        event("script_reset")
    end)
end

event(string.format("loaded; %d GU EX/G5/G4/X quests across all 10 Stage v3 arenas (m60/m62..m70)", #QUESTS))
