extends RefCounted
## Suite 2: GameData tables, stage layout constraints, scaling helpers,
## EnemyData resources (12 .tres), shader, theme basics.
## Covers CONTRACT_V2 §2 / §9 and V1 §2.

const NORMAL_STATS := {
	"ashigaru": [48, 14, 78, 18, 18],
	"ronin": [64, 12, 96, 26, 24],
	"archer": [36, 12, 72, 24, 12],
	"shinobi": [50, 14, 142, 28, 16],
	"brute": [130, 24, 56, 58, 55],
	"sohei": [88, 10, 84, 40, 34],
	"onmyoji": [54, 16, 66, 34, 22],
}
# key: [chapter, hp, damage, speed, souls, poise]
const BOSS_STATS := {
	# Balance pass: boss base HP raised (aorashi 860, enma 1080, sekka 1170, jinrai 1320, rasetsu 1680).
	"boss_aorashi": [0, 860, 18, 105, 180, 120],
	"boss_enma": [1, 1080, 24, 78, 260, 150],
	"boss_sekka": [2, 1170, 22, 115, 340, 140],
	"boss_jinrai": [3, 1320, 26, 150, 430, 160],
	"boss_rasetsu": [4, 1680, 30, 112, 650, 200],
}
const STAGE_NAMES := [
	["竹林の入口", "篠風の小径", "月下の広場", "青竹の待ち伏せ", "竹林の主"],
	["燃ゆる城外", "炎上する橋上", "鉄扉の前庭", "鬼火の回廊", "紅蓮の鬼将"],
	["吹雪の入口", "氷結の吊り橋", "氷柱の広間", "白銀の氷原", "氷刃の舞姫"],
	["雷雲の階下", "鳴動の廊下", "避雷の大階段", "雷光の舞殿", "雷鳴の剣聖"],
	["鬼哭の大手門", "亡者の廊下", "血染めの大広間", "百鬼の天守閣", "鬼哭の魔王"],
]
const CHAPTER_TITLES := ["第一章 竹林の月", "第二章 紅蓮の城門", "第三章 氷刃の谷", "第四章 雷鳴の楼閣", "第五章 鬼哭の天守"]
const CHAPTER_BOSSES := ["boss_aorashi", "boss_enma", "boss_sekka", "boss_jinrai", "boss_rasetsu"]
const CHAPTER_THEMES := ["bamboo", "castle", "ice", "storm", "citadel"]
const POOLS := [
	["ashigaru", "archer", "ronin", "brute"],
	["ronin", "archer", "shinobi", "sohei", "brute"],
	["shinobi", "sohei", "onmyoji", "brute", "archer"],
	["ronin", "shinobi", "onmyoji", "sohei", "brute"],
	["ashigaru", "archer", "shinobi", "brute", "sohei", "onmyoji", "ronin"],
]
const ACH_IDS := [
	"first_blood", "chapter_1", "chapter_2", "chapter_3", "chapter_4", "chapter_5",
	"untouchable", "parry_adept", "parry_master", "combo_50", "combo_100",
	"shura_slayer", "endless_10", "endless_30", "all_stances", "soul_hoarder",
]
const STANCE_FIELDS := ["id", "name", "kanji", "desc", "color", "damage_mult", "speed_mult", "posture_mult", "parry_window", "counter_mult", "dash_iframe_bonus", "resolve_mult", "unlock_chapter"]
const UPGRADE_FIELDS := ["id", "name", "kanji", "desc", "max_level", "base_cost", "cost_step", "effect_per_level", "unit"]
const UPGRADE_EXPECT := {
	# id: [max_level, base_cost, cost_step]
	"vitality": [5, 70, 35], "attack": [5, 80, 45], "resolve": [4, 60, 40], "heal": [2, 110, 120],
	"parry": [3, 85, 65], "dash": [3, 70, 45], "counter": [3, 85, 65], "soul": [4, 100, 80],
}


func run(t) -> void:
	t.begin_suite("data")

	# --- constants / stances / upgrades / achievements ---
	t.eq(GameData.TITLE, "刃響 — BLADE ECHO", "data.title_const")
	t.eq(GameData.VERSION, "1.0.0", "data.version_const")
	t.eq(GameData.STANCE_ORDER, ["shippu", "tsukuyomi", "gouken"], "data.stance_order")
	t.eq(GameData.UPGRADE_ORDER, ["vitality", "attack", "resolve", "heal", "parry", "dash", "counter", "soul"], "data.upgrade_order")

	t.eq(GameData.STANCES.size(), 3, "data.stances_count_3")
	var bad_fields: Array = []
	for sid in GameData.STANCE_ORDER:
		if not GameData.STANCES.has(sid):
			bad_fields.append("missing %s" % sid)
			continue
		var st: Dictionary = GameData.STANCES[sid]
		var keys: Array = st.keys()
		keys.sort()
		var want: Array = STANCE_FIELDS.duplicate()
		want.sort()
		if keys != want:
			bad_fields.append("%s keys %s" % [sid, str(keys)])
		if st.get("id", "") != sid:
			bad_fields.append("%s id mismatch" % sid)
		if not (st.get("color") is Color):
			bad_fields.append("%s color not Color" % sid)
	t.check(bad_fields.is_empty(), "data.stance_fields_exact", "; ".join(bad_fields))

	t.check(_close(GameData.STANCES.shippu.parry_window, 0.16) and _close(GameData.STANCES.shippu.counter_mult, 1.4) and _close(GameData.STANCES.shippu.damage_mult, 1.0) and _close(GameData.STANCES.shippu.speed_mult, 1.0) and _close(GameData.STANCES.shippu.posture_mult, 1.0) and _close(GameData.STANCES.shippu.dash_iframe_bonus, 0.0) and _close(GameData.STANCES.shippu.resolve_mult, 1.0), "data.shippu_values", "shippu values differ")
	t.check(GameData.STANCES.shippu.unlock_chapter == -1 and GameData.STANCES.shippu.name == "疾風" and GameData.STANCES.shippu.kanji == "疾", "data.shippu_identity")
	t.check(GameData.STANCES.tsukuyomi.unlock_chapter == 0 and GameData.STANCES.tsukuyomi.name == "月読" and _close(GameData.STANCES.tsukuyomi.counter_mult, 2.0) and _close(GameData.STANCES.tsukuyomi.parry_window, 0.24) and _close(GameData.STANCES.tsukuyomi.dash_iframe_bonus, 0.04) and _close(GameData.STANCES.tsukuyomi.resolve_mult, 1.15), "data.tsukuyomi_values")
	t.check(GameData.STANCES.gouken.unlock_chapter == 1 and GameData.STANCES.gouken.name == "剛剣" and _close(GameData.STANCES.gouken.damage_mult, 1.35) and _close(GameData.STANCES.gouken.speed_mult, 0.82) and _close(GameData.STANCES.gouken.posture_mult, 1.35) and _close(GameData.STANCES.gouken.parry_window, 0.14) and _close(GameData.STANCES.gouken.counter_mult, 1.5), "data.gouken_values")

	t.eq(GameData.UPGRADES.size(), 8, "data.upgrades_count_8")
	var up_bad: Array = []
	for uid in GameData.UPGRADE_ORDER:
		if not GameData.UPGRADES.has(uid):
			up_bad.append("missing %s" % uid)
			continue
		var u: Dictionary = GameData.UPGRADES[uid]
		var ks: Array = u.keys()
		ks.sort()
		var want2: Array = UPGRADE_FIELDS.duplicate()
		want2.sort()
		if ks != want2:
			up_bad.append("%s keys %s" % [uid, str(ks)])
		var exp: Array = UPGRADE_EXPECT[uid]
		if int(u.max_level) != int(exp[0]) or int(u.base_cost) != int(exp[1]) or int(u.cost_step) != int(exp[2]):
			up_bad.append("%s cost table" % uid)
	t.check(up_bad.is_empty(), "data.upgrade_fields_and_costs", "; ".join(up_bad))
	var total_levels := 0
	var total_cost := 0
	for uid in GameData.UPGRADE_ORDER:
		var u2: Dictionary = GameData.UPGRADES[uid]
		for l in int(u2.max_level):
			total_levels += 1
			total_cost += int(u2.base_cost) + int(u2.cost_step) * l
	t.eq(total_levels, 29, "data.upgrade_total_levels_29")
	t.eq(total_cost, 4495, "data.upgrade_total_cost_4495")

	t.eq(GameData.ACHIEVEMENTS.size(), 16, "data.achievements_count_16")
	var ach_ids: Array = []
	var ach_bad: Array = []
	for a in GameData.ACHIEVEMENTS:
		if not (a is Dictionary):
			ach_bad.append("non-dict")
			continue
		for k in ["id", "name", "desc", "hidden"]:
			if not a.has(k):
				ach_bad.append("%s missing %s" % [str(a.get("id", "?")), k])
		ach_ids.append(str(a.get("id", "")))
	t.eq(ach_ids, ACH_IDS, "data.achievement_ids_exact_order")
	t.check(ach_bad.is_empty(), "data.achievement_fields", "; ".join(ach_bad))
	var hidden_bad: Array = []
	for a in GameData.ACHIEVEMENTS:
		var want_hidden: bool = str(a.id) in ["untouchable", "endless_30", "soul_hoarder"]
		if bool(a.hidden) != want_hidden:
			hidden_bad.append(str(a.id))
	t.check(hidden_bad.is_empty(), "data.achievement_hidden_flags", str(hidden_bad))

	# themes
	var theme_bad: Array = []
	for th in ["bamboo", "castle", "ice", "storm", "citadel"]:
		if not GameData.THEMES.has(th):
			theme_bad.append("missing " + th)
			continue
		var td: Dictionary = GameData.THEMES[th]
		for k in ["bgm", "floor_color", "accent"]:
			if not td.has(k):
				theme_bad.append("%s missing %s" % [th, k])
		if td.get("bgm", "") != "bgm_ch%d" % (["bamboo", "castle", "ice", "storm", "citadel"].find(th) + 1):
			theme_bad.append("%s bgm %s" % [th, str(td.get("bgm", ""))])
	t.check(theme_bad.is_empty(), "data.themes_5_entries", "; ".join(theme_bad))

	# --- enemies table ---
	t.eq(GameData.ENEMIES.size(), 12, "data.enemies_count_12")
	var normal_keys: Array = []
	var boss_keys: Array = []
	for k in GameData.ENEMIES.keys():
		if bool(GameData.ENEMIES[k].get("boss", false)):
			boss_keys.append(k)
		else:
			normal_keys.append(k)
	t.eq(normal_keys.size(), 7, "data.enemies_7_normal")
	t.eq(boss_keys.size(), 5, "data.enemies_5_bosses")
	var en_bad: Array = []
	for k in NORMAL_STATS.keys():
		if not GameData.ENEMIES.has(k):
			en_bad.append("missing " + k)
			continue
		var e: Dictionary = GameData.ENEMIES[k]
		var exp_s: Array = NORMAL_STATS[k]
		if int(e.get("hp", -1)) != int(exp_s[0]) or int(e.get("damage", -1)) != int(exp_s[1]) or int(e.get("speed", -1)) != int(exp_s[2]) or int(e.get("souls", -1)) != int(exp_s[3]) or int(e.get("poise", -1)) != int(exp_s[4]):
			en_bad.append("%s stats %s/%s/%s/%s/%s" % [k, str(e.get("hp")), str(e.get("damage")), str(e.get("speed")), str(e.get("souls")), str(e.get("poise"))])
		if e.get("sprite", "") != k or e.get("id", "") != k or e.get("boss", true) != false:
			en_bad.append("%s identity" % k)
		for f in ["name", "desc"]:
			if str(e.get(f, "")) == "":
				en_bad.append("%s empty %s" % [k, f])
		if GameData.is_boss_type(k):
			en_bad.append("%s is_boss_type true" % k)
	for k in BOSS_STATS.keys():
		if not GameData.ENEMIES.has(k):
			en_bad.append("missing " + k)
			continue
		var b: Dictionary = GameData.ENEMIES[k]
		var exp_b: Array = BOSS_STATS[k]
		if int(b.get("chapter", -1)) != int(exp_b[0]) or int(b.get("hp", -1)) != int(exp_b[1]) or int(b.get("damage", -1)) != int(exp_b[2]) or int(b.get("speed", -1)) != int(exp_b[3]) or int(b.get("souls", -1)) != int(exp_b[4]) or int(b.get("poise", -1)) != int(exp_b[5]):
			en_bad.append("%s stats mismatch" % k)
		if b.get("boss", false) != true or b.get("sprite", "") != k or b.get("id", "") != k or str(b.get("title", "")) == "":
			en_bad.append("%s identity" % k)
		if not GameData.is_boss_type(k):
			en_bad.append("%s is_boss_type false" % k)
	t.check(en_bad.is_empty(), "data.enemies_table_matches_contract", "; ".join(en_bad))
	t.eq(GameData.is_boss_type("nonexistent"), false, "data.is_boss_type_unknown_false")

	# --- chapters / stages structure ---
	t.eq(GameData.CHAPTERS.size(), 5, "data.chapters_count_5")
	var ch_bad: Array = []
	var total_stages := 0
	for ch in 5:
		var c: Dictionary = GameData.CHAPTERS[ch]
		for f in ["id", "numeral", "name", "title", "tagline", "desc", "theme", "boss", "boss_name", "accent", "stages"]:
			if not c.has(f):
				ch_bad.append("ch%d missing %s" % [ch, f])
		if str(c.get("id", "")) != "c%d" % ch:
			ch_bad.append("ch%d id" % ch)
		if str(c.get("title", "")) != CHAPTER_TITLES[ch]:
			ch_bad.append("ch%d title '%s'" % [ch, str(c.get("title", ""))])
		if str(c.get("boss", "")) != CHAPTER_BOSSES[ch]:
			ch_bad.append("ch%d boss" % ch)
		if str(c.get("boss_name", "")) != str(GameData.ENEMIES[CHAPTER_BOSSES[ch]].name):
			ch_bad.append("ch%d boss_name" % ch)
		if str(c.get("theme", "")) != CHAPTER_THEMES[ch] or not GameData.THEMES.has(str(c.get("theme", ""))):
			ch_bad.append("ch%d theme" % ch)
		if not (c.get("accent") is Color):
			ch_bad.append("ch%d accent not Color" % ch)
		if str(c.get("tagline", "")) == "" or str(c.get("desc", "")) == "":
			ch_bad.append("ch%d empty tagline/desc" % ch)
		var stages: Array = c.get("stages", [])
		if stages.size() != 5:
			ch_bad.append("ch%d stages size %d" % [ch, stages.size()])
		total_stages += stages.size()
		for idx in stages.size():
			var s: Dictionary = stages[idx]
			if str(s.get("id", "")) != "c%d_s%d" % [ch, idx]:
				ch_bad.append("ch%d s%d id '%s'" % [ch, idx, str(s.get("id", ""))])
			if str(s.get("name", "")) != STAGE_NAMES[ch][idx]:
				ch_bad.append("ch%d s%d name '%s'" % [ch, idx, str(s.get("name", ""))])
			var want_kind := "standard"
			if idx == 3:
				want_kind = "elite"
			elif idx == 4:
				want_kind = "boss"
			if str(s.get("kind", "")) != want_kind:
				ch_bad.append("ch%d s%d kind '%s'" % [ch, idx, str(s.get("kind", ""))])
			if int(s.get("arena_width", 0)) != 640:
				ch_bad.append("ch%d s%d arena_width" % [ch, idx])
	t.eq(total_stages, 25, "data.total_stages_25")
	t.check(ch_bad.is_empty(), "data.chapter_stage_meta_matches_contract", "; ".join(ch_bad))

	# --- stage layout constraints (all 25 stages) ---
	var lay_bad: Array = []
	for ch in 5:
		for idx in 5:
			var s2: Dictionary = GameData.stage(ch, idx)
			var sid: String = "c%d_s%d" % [ch, idx]
			var kind: String = str(s2.kind)
			var width: int = int(s2.width)
			var encs: Array = s2.get("encounters", [])
			var pool: Array = POOLS[ch]
			if kind == "boss":
				if width != 1280:
					lay_bad.append("%s boss width %d" % [sid, width])
				if encs.size() != 1:
					lay_bad.append("%s boss encounters %d" % [sid, encs.size()])
					continue
				var be: Dictionary = encs[0]
				if int(be.get("arena_x", -1)) != 640 or int(be.get("trigger_x", -1)) != 380:
					lay_bad.append("%s boss arena/trigger %s/%s" % [sid, str(be.get("arena_x")), str(be.get("trigger_x"))])
				var bw: Array = be.get("waves", [])
				if bw.size() != 1 or not (bw[0] is Array) or (bw[0] as Array).size() != 1:
					lay_bad.append("%s boss waves shape" % sid)
				else:
					var sp: Dictionary = bw[0][0]
					if str(sp.get("type", "")) != CHAPTER_BOSSES[ch] or not _close(f(sp.get("x", -999.0)), 200.0) or sp.size() != 2:
						lay_bad.append("%s boss spawn %s" % [sid, str(sp)])
				continue
			# standard / elite
			if width < 2400 or width > 3000:
				lay_bad.append("%s width %d" % [sid, width])
			if kind == "standard":
				if encs.size() < 3 or encs.size() > 4:
					lay_bad.append("%s standard encounters %d" % [sid, encs.size()])
			else:
				if encs.size() != 4:
					lay_bad.append("%s elite encounters %d" % [sid, encs.size()])
			var first_x := 99999
			var last_x := -99999
			var prev_x := -99999
			var elite_spawns := 0
			for ei in encs.size():
				var enc: Dictionary = encs[ei]
				var ax: int = int(enc.get("arena_x", 0))
				if int(enc.get("trigger_x", -1)) != ax - 260:
					lay_bad.append("%s e%d trigger_x %s != arena_x-260" % [sid, ei, str(enc.get("trigger_x"))])
				first_x = mini(first_x, ax)
				last_x = maxi(last_x, ax)
				if prev_x > 0 and (ax - prev_x < 700 or ax - prev_x > 800):
					lay_bad.append("%s e%d arena spacing %d" % [sid, ei, ax - prev_x])
				prev_x = ax
				var waves: Array = enc.get("waves", [])
				if waves.is_empty():
					lay_bad.append("%s e%d no waves" % [sid, ei])
				var is_last_elite: bool = kind == "elite" and ei == encs.size() - 1
				if kind == "standard":
					if waves.size() < 2 or waves.size() > 3:
						lay_bad.append("%s e%d waves %d" % [sid, ei, waves.size()])
				elif is_last_elite:
					if waves.size() < 3 or waves.size() > 4:
						lay_bad.append("%s e%d(last) waves %d" % [sid, ei, waves.size()])
				else:
					if waves.size() < 2 or waves.size() > 3:
						lay_bad.append("%s e%d waves %d" % [sid, ei, waves.size()])
				var max_wave: int = 5 if is_last_elite else 4
				for wi in waves.size():
					var wave = waves[wi]
					if not (wave is Array) or (wave as Array).is_empty():
						lay_bad.append("%s e%d w%d empty/non-array" % [sid, ei, wi])
						continue
					var wa: Array = wave
					if wa.size() > max_wave:
						lay_bad.append("%s e%d w%d size %d > %d" % [sid, ei, wi, wa.size(), max_wave])
					for spawn in wa:
						if not (spawn is Dictionary):
							lay_bad.append("%s e%d w%d spawn not dict" % [sid, ei, wi])
							continue
						var sd: Dictionary = spawn
						var ty: String = str(sd.get("type", ""))
						if not (ty in pool):
							lay_bad.append("%s e%d w%d type '%s' not in ch%d pool" % [sid, ei, wi, ty, ch])
						if GameData.is_boss_type(ty):
							lay_bad.append("%s e%d w%d boss type in normal spawn" % [sid, ei, wi])
						var sx: float = f(sd.get("x", 9999.0))
						if sx < -250.0 or sx > 250.0:
							lay_bad.append("%s e%d w%d x %.1f out of +-250" % [sid, ei, wi, sx])
						if bool(sd.get("elite", false)):
							elite_spawns += 1
							if not is_last_elite:
								lay_bad.append("%s e%d w%d elite outside elite last encounter" % [sid, ei, wi])
			if first_x < 500:
				lay_bad.append("%s first arena_x %d < 500" % [sid, first_x])
			if last_x > width - 360:
				lay_bad.append("%s last arena_x %d > width-360 (%d)" % [sid, last_x, width - 360])
			if kind == "elite" and elite_spawns < 2:
				lay_bad.append("%s elite spawns %d < 2" % [sid, elite_spawns])
	t.check(lay_bad.is_empty(), "data.stage_layout_constraints_all_25", "; ".join(lay_bad.slice(0, 12)))

	# onboarding c0_s0
	var c0s0: Dictionary = GameData.stage(0, 0)
	var onb_bad: Array = []
	if (c0s0.encounters as Array).size() != 3:
		onb_bad.append("encounters=%d" % (c0s0.encounters as Array).size())
	var w0: Array = c0s0.encounters[0].waves[0]
	if w0.size() != 1 or str(w0[0].get("type", "")) != "ashigaru":
		onb_bad.append("first wave is not a single ashigaru: %s" % str(w0))
	var arenas: Array = []
	for enc in c0s0.encounters:
		arenas.append(int(enc.arena_x))
	if arenas != [520, 1220, 1920]:
		onb_bad.append("arenas %s" % str(arenas))
	if int(c0s0.width) != 2400:
		onb_bad.append("width %d" % int(c0s0.width))
	t.check(onb_bad.is_empty(), "data.onboarding_c0_s0_single_ashigaru_and_3_encounters", "; ".join(onb_bad))

	# --- scaling helpers ---
	var bs: Dictionary = GameData.enemy_stats("brute", 2, 1, true)
	t.approx(float(bs.hp), 548.0, 0.0001, "data.enemy_stats_brute_c2_shura_elite_hp_548")
	t.approx(float(bs.damage), 47.0, 0.0001, "data.enemy_stats_brute_c2_shura_elite_damage_47")
	t.eq(int(bs.souls), 186, "data.enemy_stats_brute_c2_shura_elite_souls_186")
	t.approx(float(bs.speed), snappedf(56.0 * (1.0 + 0.03 * 2) * 1.06, 0.1), 0.0001, "data.enemy_stats_brute_c2_shura_elite_speed_formula")
	t.approx(float(bs.poise), float(roundi(55.0 * 1.5)), 0.0001, "data.enemy_stats_brute_c2_shura_elite_poise_formula")
	t.check(typeof(bs.hp) == TYPE_FLOAT and typeof(bs.damage) == TYPE_FLOAT and typeof(bs.speed) == TYPE_FLOAT and typeof(bs.poise) == TYPE_FLOAT and typeof(bs.souls) == TYPE_INT, "data.enemy_stats_types", "hp/damage/speed/poise must be float, souls int (got souls type %d)" % typeof(bs.souls))
	t.eq(str(bs.get("id", "")), "brute", "data.enemy_stats_id")

	# formula sweep
	var sweep_bad: Array = []
	var samples: Array = [
		["ashigaru", 0, 0, false], ["ashigaru", 0, 0, true], ["ronin", 1, 0, false], ["ronin", 1, 1, true],
		["brute", 4, 0, false], ["brute", 4, 1, false], ["sohei", 3, 1, true], ["onmyoji", 2, 0, true],
		["boss_aorashi", 0, 0, false], ["boss_aorashi", 0, 1, true], ["boss_enma", 1, 1, false],
		["boss_sekka", 2, 0, false], ["boss_jinrai", 3, 1, false], ["boss_rasetsu", 4, 0, false], ["boss_rasetsu", 4, 1, false],
	]
	for smp in samples:
		var key: String = smp[0]
		var ch: int = smp[1]
		var diff: int = smp[2]
		var elite_flag: bool = smp[3]
		var base: Dictionary = GameData.ENEMIES[key]
		var is_b: bool = bool(base.boss)
		var elite_eff: bool = elite_flag and not is_b
		var shura: bool = diff == 1
		var chm: float = float(clampi(ch, 0, 4))
		var hp_m: float = (1.0 + 0.16 * chm + 0.10 * chm * chm / 4.0) * (1.65 if shura else 1.0)
		var got: Dictionary = GameData.enemy_stats(key, ch, diff, elite_flag)
		var e_hp: float = float(roundi(float(base.hp) * hp_m * (1.8 if elite_eff else 1.0)))
		var e_dmg: float = float(roundi(float(base.damage) * (1.0 + 0.08 * chm) * (1.35 if shura else 1.0) * (1.25 if elite_eff else 1.0)))
		var e_spd: float = snappedf(float(base.speed) * (1.0 + 0.03 * chm) * (1.06 if shura else 1.0), 0.1)
		var e_poise: float = float(roundi(float(base.poise) * (1.5 if elite_eff else 1.0)))
		var e_souls: int = roundi(float(base.souls) * (1.6 if shura else 1.0) * (2.0 if elite_eff else 1.0))
		if float(got.hp) != e_hp or float(got.damage) != e_dmg or absf(float(got.speed) - e_spd) > 0.0001 or float(got.poise) != e_poise or int(got.souls) != e_souls:
			sweep_bad.append("%s c%d d%d e%s: got %s/%s/%s/%s/%s want %s/%s/%s/%s/%s" % [key, ch, diff, str(elite_flag), str(got.hp), str(got.damage), str(got.speed), str(got.poise), str(got.souls), str(e_hp), str(e_dmg), str(e_spd), str(e_poise), str(e_souls)])
	t.check(sweep_bad.is_empty(), "data.enemy_stats_formula_sweep", "; ".join(sweep_bad))
	var unk: Dictionary = GameData.enemy_stats("bogus_key", 0, 0, false)
	t.eq(str(unk.get("id", "")), "ashigaru", "data.enemy_stats_unknown_falls_back_to_ashigaru")

	# boss_hp_mult
	var bh_bad: Array = []
	var want_bh := [1.0, 1.185, 1.42, 1.705, 2.04]
	for ch in 5:
		if absf(GameData.boss_hp_mult(ch, 0) - want_bh[ch]) > 0.0001:
			bh_bad.append("ch%d %.5f" % [ch, GameData.boss_hp_mult(ch, 0)])
		if absf(GameData.boss_hp_mult(ch, 1) - want_bh[ch] * 1.65) > 0.0001:
			bh_bad.append("ch%d shura" % ch)
	t.check(bh_bad.is_empty(), "data.boss_hp_mult_values", "; ".join(bh_bad))

	# stage_soul_base
	t.eq(GameData.stage_soul_base(0, 0, "standard"), 60, "data.stage_soul_base_c0s0_60")
	t.eq(GameData.stage_soul_base(0, 3, "elite"), 185, "data.stage_soul_base_c0_elite_185")
	t.eq(GameData.stage_soul_base(0, 4, "boss"), 260, "data.stage_soul_base_c0_boss_260")
	t.eq(GameData.stage_soul_base(4, 4, "boss"), 360, "data.stage_soul_base_c4_boss_360")

	# clamps
	t.eq(str(GameData.chapter(-3).id), "c0", "data.chapter_clamps_negative")
	t.eq(str(GameData.chapter(99).id), "c4", "data.chapter_clamps_high")
	t.eq(str(GameData.stage(0, 99).id), "c0_s4", "data.stage_clamps_idx_high")
	t.eq(str(GameData.stage(-1, -1).id), "c0_s0", "data.stage_clamps_negative")

	# font
	var f1: Font = GameData.font()
	var f2: Font = GameData.font()
	t.check(f1 != null, "data.font_not_null", "GameData.font() returned null")
	t.check(f1 != null and f1 == f2, "data.font_cached_same_instance", "font() is not cached")
	t.check(f1 is FontFile and str((f1 as FontFile).resource_path) == "res://assets/fonts/DotGothic16-Regular.ttf", "data.font_is_dotgothic16", "font class/path: %s" % (str((f1 as FontFile).resource_path) if f1 is FontFile else str(f1)))

	# --- EnemyData .tres (12) ---
	var ed_missing: Array = []
	var ed_bad: Array = []
	var ed_loaded := 0
	for k in GameData.ENEMIES.keys():
		var path: String = "res://resources/enemies/%s.tres" % k
		if not ResourceLoader.exists(path):
			ed_missing.append(k)
			continue
		var res = load(path)
		if not (res is EnemyData):
			ed_bad.append("%s not EnemyData (%s)" % [k, str(res)])
			continue
		var ed: EnemyData = res as EnemyData
		ed_loaded += 1
		var src: Dictionary = GameData.ENEMIES[k]
		if ed.id != k:
			ed_bad.append("%s id '%s'" % [k, ed.id])
		if ed.display_name != str(src.name):
			ed_bad.append("%s display_name '%s' != '%s'" % [k, ed.display_name, str(src.name)])
		if ed.sprite != str(src.sprite):
			ed_bad.append("%s sprite '%s'" % [k, ed.sprite])
		if bool(ed.boss) != bool(src.boss):
			ed_bad.append("%s boss %s" % [k, str(ed.boss)])
		if absf(ed.hp - float(src.hp)) > 0.001:
			ed_bad.append("%s hp %s != %s" % [k, str(ed.hp), str(src.hp)])
		if absf(ed.damage - float(src.damage)) > 0.001:
			ed_bad.append("%s damage %s != %s" % [k, str(ed.damage), str(src.damage)])
		if absf(ed.speed - float(src.speed)) > 0.001:
			ed_bad.append("%s speed %s != %s" % [k, str(ed.speed), str(src.speed)])
		if absf(ed.poise - float(src.poise)) > 0.001:
			ed_bad.append("%s poise %s != %s" % [k, str(ed.poise), str(src.poise)])
		if int(ed.souls) != int(src.souls):
			ed_bad.append("%s souls %d != %d" % [k, ed.souls, int(src.souls)])
		if bool(src.boss):
			if int(ed.chapter) != int(src.chapter):
				ed_bad.append("%s chapter %d != %d" % [k, ed.chapter, int(src.chapter)])
			if ed.title != str(src.get("title", "")):
				ed_bad.append("%s title '%s' != '%s'" % [k, ed.title, str(src.get("title", ""))])
		if ed.description != str(src.get("desc", "")):
			ed_bad.append("%s description differs" % k)
		if ed != EnemyData.load_for(k):
			ed_bad.append("%s load_for mismatch" % k)
	t.check(ed_missing.is_empty(), "data.enemydata_tres_all_12_exist", "missing: %s" % str(ed_missing))
	t.eq(ed_loaded, 12, "data.enemydata_all_12_load_as_EnemyData")
	t.check(ed_bad.is_empty(), "data.enemydata_fields_match_GameData_ENEMIES", "; ".join(ed_bad.slice(0, 10)))
	# --- shader ---
	var sh_path := "res://resources/shaders/hit_flash.gdshader"
	t.check(ResourceLoader.exists(sh_path), "data.hit_flash_shader_exists")
	var sh_res = load(sh_path) if ResourceLoader.exists(sh_path) else null
	t.check(sh_res is Shader, "data.hit_flash_shader_loads_as_Shader", "got %s" % str(sh_res))
	if sh_res is Shader:
		t.check(str((sh_res as Shader).code).contains("flash_color"), "data.hit_flash_shader_has_flash_color_uniform")

	# --- theme resource ---
	var th_path := "res://resources/theme/blade_echo_theme.tres"
	t.check(ResourceLoader.exists(th_path), "data.theme_file_exists")
	var th_res = load(th_path) if ResourceLoader.exists(th_path) else null
	t.check(th_res is Theme, "data.theme_loads_as_Theme", "got %s" % str(th_res))
	if th_res is Theme:
		var theme_res: Theme = th_res as Theme
		t.check(theme_res.default_font != null, "data.theme_default_font_set")
		if theme_res.default_font != null:
			t.eq(theme_res.default_font.resource_path, "res://assets/fonts/DotGothic16-Regular.ttf", "data.theme_default_font_is_dotgothic16")
		var sb_missing: Array = []
		for pair in [["normal", "Button"], ["hover", "Button"], ["pressed", "Button"], ["focus", "Button"], ["normal", "CheckBox"], ["pressed", "CheckBox"], ["panel", "PanelContainer"], ["panel", "Panel"], ["slider", "HSlider"], ["grabber", "VScrollBar"], ["normal", "LineEdit"]]:
			if not theme_res.has_stylebox(pair[0], pair[1]):
				sb_missing.append("%s/%s" % [pair[1], pair[0]])
		if not theme_res.has_color("font_color", "Label"):
			sb_missing.append("Label/font_color")
		if not theme_res.has_font_size("font_size", "Label"):
			sb_missing.append("Label/font_size")
		t.check(sb_missing.is_empty(), "data.theme_has_core_styles", "missing: %s" % str(sb_missing))


func f(v) -> float:
	return float(v)


func _close(a, b) -> bool:
	return absf(float(a) - float(b)) <= 0.0001
