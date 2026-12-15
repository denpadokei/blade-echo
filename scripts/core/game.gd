extends Node
## Autoload `Game` — save data, progression, achievements and settings for 刃響 — BLADE ECHO.
## Implements docs/CONTRACT.md section 3 and docs/CONTRACT_V2.md section 7.3.

signal settings_changed
signal progress_changed

const SAVE_VERSION := 1
const MAX_SOULS := 999999999
const SOUL_HOARDER_THRESHOLD := 3000
const _RANK_VALUES := {"-": 0, "D": 2, "C": 3, "B": 4, "A": 5, "S": 6, "SS": 7, "SSS": 8}
const _VALID_CLEAR_RANKS := ["C", "B", "A", "S", "SS", "SSS"]
const _VOLUME_KEYS := ["master_volume", "music_volume", "sfx_volume"]
const _BOOL_SETTING_KEYS := ["screen_shake", "damage_numbers", "fullscreen", "reduce_motion", "particles", "vibration"]
const _INT_STAT_KEYS := ["kills", "parries", "perfect_dodges", "deaths", "stage_clears", "max_combo", "total_souls", "stages_cleared"]

var save_path := "user://save.json"
var save_data: Dictionary = {}
var selected_chapter: int = 0        # last story chapter selected (0..4)
var selected_difficulty: int = 0     # last story difficulty selected (0 normal, 1 修羅)


func _ready() -> void:
	load_game()
	apply_settings()


# ---------------------------------------------------------------------------
# Defaults
# ---------------------------------------------------------------------------
func _default_save() -> Dictionary:
	var cleared: Dictionary = {}
	for ch in 5:
		for s in 5:
			cleared["%d_%d" % [ch, s]] = {"normal": null, "shura": null}
	var shura_cleared: Dictionary = {}
	for ch in 5:
		shura_cleared[str(ch)] = false
	return {
		"version": SAVE_VERSION,
		"souls": 0,
		"upgrades": {},
		"unlocked_chapters": 1,
		"cleared": cleared,
		"selected_stance": "shippu",
		"unlocked_stances": ["shippu"],
		"endless_best_wave": 0,
		"shura_cleared": shura_cleared,
		"settings": {
			"master_volume": 0.8,
			"music_volume": 0.65,
			"sfx_volume": 0.8,
			"screen_shake": true,
			"damage_numbers": true,
			"fullscreen": false,
			"reduce_motion": false,
			"particles": true,
			"vibration": true,
		},
		"stats": {
			"kills": 0,
			"parries": 0,
			"perfect_dodges": 0,
			"deaths": 0,
			"stage_clears": 0,
			"max_combo": 0,
			"play_seconds": 0.0,
			"total_souls": 0,
			"stages_cleared": 0,
		},
		"achievements": {},
	}


# ---------------------------------------------------------------------------
# Small value helpers (JSON turns every number into a float and may hold junk)
# ---------------------------------------------------------------------------
func _is_number(v: Variant) -> bool:
	var t: int = typeof(v)
	return t == TYPE_INT or t == TYPE_FLOAT


func _num(v: Variant, default_value: float) -> float:
	if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
		var f: float = float(v)
		if is_nan(f) or is_inf(f):
			return default_value
		return f
	return default_value


func _int_of(v: Variant, default_value: int = 0) -> int:
	if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
		return default_value
	var f: float = _num(v, NAN)
	if is_nan(f):
		return default_value
	return int(clampf(f, -1e15, 1e15))


func _bool_of(v: Variant, default_value: bool = false) -> bool:
	if typeof(v) == TYPE_BOOL:
		return bool(v)
	return default_value


# ---------------------------------------------------------------------------
# Persistence
# ---------------------------------------------------------------------------
func load_game() -> void:
	save_data = _default_save()
	if not FileAccess.file_exists(save_path):
		return
	var file: FileAccess = FileAccess.open(save_path, FileAccess.READ)
	if file == null:
		return
	var text: String = file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		return
	var parsed: Variant = json.data
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	_merge_loaded(parsed)


func _merge_loaded(src: Dictionary) -> void:
	var d: Dictionary = save_data

	# version
	if _is_number(src.get("version")):
		d["version"] = SAVE_VERSION

	# souls
	if _is_number(src.get("souls")):
		d["souls"] = clampi(_int_of(src["souls"], 0), 0, MAX_SOULS)

	# upgrades
	var src_up: Variant = src.get("upgrades")
	if src_up is Dictionary:
		for id in GameData.UPGRADE_ORDER:
			if src_up.has(id) and _is_number(src_up[id]):
				var max_lv: int = _int_of(GameData.UPGRADES[id]["max_level"], 0)
				var lv: int = clampi(_int_of(src_up[id], 0), 0, max_lv)
				d["upgrades"][id] = lv

	# unlocked_chapters
	if _is_number(src.get("unlocked_chapters")):
		d["unlocked_chapters"] = clampi(_int_of(src["unlocked_chapters"], 1), 1, 5)

	# cleared records
	var src_cleared: Variant = src.get("cleared")
	if src_cleared is Dictionary:
		for ch in 5:
			for s in 5:
				var key: String = "%d_%d" % [ch, s]
				var entry: Variant = src_cleared.get(key)
				if not (entry is Dictionary):
					continue
				for diff_key in ["normal", "shura"]:
					var rec: Variant = entry.get(diff_key)
					if rec is Dictionary:
						var cleaned: Variant = _sanitize_record(rec)
						if cleaned != null:
							d["cleared"][key][diff_key] = cleaned

	# unlocked_stances (subset of STANCE_ORDER, ordered, always contains shippu)
	var stances: Array = ["shippu"]
	var src_stances: Variant = src.get("unlocked_stances")
	if src_stances is Array:
		for sid in GameData.STANCE_ORDER:
			if sid != "shippu" and sid in src_stances:
				stances.append(sid)
	d["unlocked_stances"] = stances

	# selected_stance (must be unlocked and valid)
	var src_sel: Variant = src.get("selected_stance")
	if src_sel is String and str(src_sel) in stances:
		d["selected_stance"] = str(src_sel)
	else:
		d["selected_stance"] = "shippu"

	# endless_best_wave
	if _is_number(src.get("endless_best_wave")):
		d["endless_best_wave"] = maxi(0, _int_of(src["endless_best_wave"], 0))

	# shura_cleared
	var src_shura: Variant = src.get("shura_cleared")
	if src_shura is Dictionary:
		for ch in 5:
			var k: String = str(ch)
			if src_shura.has(k) and typeof(src_shura[k]) == TYPE_BOOL:
				d["shura_cleared"][k] = bool(src_shura[k])

	# settings
	var src_settings: Variant = src.get("settings")
	if src_settings is Dictionary:
		for k in _VOLUME_KEYS:
			if src_settings.has(k) and _is_number(src_settings[k]):
				d["settings"][k] = clampf(_num(src_settings[k], 0.0), 0.0, 1.0)
		for k in _BOOL_SETTING_KEYS:
			if src_settings.has(k) and typeof(src_settings[k]) == TYPE_BOOL:
				d["settings"][k] = bool(src_settings[k])

	# stats
	var src_stats: Variant = src.get("stats")
	if src_stats is Dictionary:
		for k in _INT_STAT_KEYS:
			if src_stats.has(k) and _is_number(src_stats[k]):
				var v: int = maxi(0, _int_of(src_stats[k], 0))
				if k == "stages_cleared":
					v = clampi(v, 0, 25)
				d["stats"][k] = v
		if src_stats.has("play_seconds") and _is_number(src_stats["play_seconds"]):
			d["stats"]["play_seconds"] = maxf(0.0, _num(src_stats["play_seconds"], 0.0))

	# achievements (only unlocked ids are kept)
	var src_ach: Variant = src.get("achievements")
	if src_ach is Dictionary:
		for a in GameData.ACHIEVEMENTS:
			var aid: String = str(a["id"])
			if src_ach.has(aid) and typeof(src_ach[aid]) == TYPE_BOOL and bool(src_ach[aid]):
				d["achievements"][aid] = true


func _sanitize_record(rec: Dictionary) -> Variant:
	var rank_v: Variant = rec.get("rank")
	if not (rank_v is String):
		return null
	var rank_s: String = str(rank_v)
	if not (rank_s in _VALID_CLEAR_RANKS):
		return null
	var time_v: float = maxf(0.0, _num(rec.get("time"), 0.0))
	var clears_v: int = maxi(1, _int_of(rec.get("clears"), 1))
	return {"rank": rank_s, "time": time_v, "clears": clears_v}


func save_game() -> void:
	var text: String = JSON.stringify(save_data, "\t")
	var tmp_path: String = save_path + ".tmp"
	var base_dir: String = save_path.get_base_dir()
	if base_dir != "" and not DirAccess.dir_exists_absolute(base_dir):
		DirAccess.make_dir_recursive_absolute(base_dir)
	# Preferred: write a temp file, then rename it over the real save.
	var file: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()
		var err: int = DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp_path), ProjectSettings.globalize_path(save_path))
		if err == OK:
			return
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_path))
	# Fallback: write directly.
	var direct: FileAccess = FileAccess.open(save_path, FileAccess.WRITE)
	if direct != null:
		direct.store_string(text)
		direct.close()


func reset_save(keep_settings: bool = true) -> void:
	var prev_settings: Dictionary = {}
	if keep_settings and save_data.get("settings") is Dictionary:
		prev_settings = save_data["settings"].duplicate(true)
	save_data = _default_save()
	if keep_settings and not prev_settings.is_empty():
		save_data["settings"] = prev_settings
	selected_chapter = 0
	selected_difficulty = 0
	save_game()
	progress_changed.emit()
	if not keep_settings:
		apply_settings()


# ---------------------------------------------------------------------------
# Souls and upgrades
# ---------------------------------------------------------------------------
func add_souls(amount: int) -> void:
	var before: int = get_souls()
	var after: int = clampi(before + amount, 0, MAX_SOULS)
	save_data["souls"] = after
	if amount > 0:
		var stats: Dictionary = save_data["stats"]
		stats["total_souls"] = _int_of(stats.get("total_souls"), 0) + amount
		if after >= SOUL_HOARDER_THRESHOLD:
			unlock_achievement("soul_hoarder")
	if after != before:
		progress_changed.emit()


func get_souls() -> int:
	return _int_of(save_data.get("souls"), 0)


func upgrade_level(id: String) -> int:
	if not GameData.UPGRADES.has(id):
		return 0
	var upgrades: Variant = save_data.get("upgrades")
	if not (upgrades is Dictionary):
		return 0
	return _int_of(upgrades.get(id), 0)


func upgrade_cost(id: String) -> int:
	if not GameData.UPGRADES.has(id):
		return -1
	var info: Dictionary = GameData.UPGRADES[id]
	var lv: int = upgrade_level(id)
	if lv >= _int_of(info.get("max_level"), 0):
		return -1
	return _int_of(info.get("base_cost"), 0) + _int_of(info.get("cost_step"), 0) * lv


func buy_upgrade(id: String) -> bool:
	if not GameData.UPGRADES.has(id):
		return false
	var cost: int = upgrade_cost(id)
	if cost < 0:
		return false
	if get_souls() < cost:
		return false
	save_data["souls"] = get_souls() - cost
	if not (save_data.get("upgrades") is Dictionary):
		save_data["upgrades"] = {}
	save_data["upgrades"][id] = upgrade_level(id) + 1
	save_game()
	progress_changed.emit()
	return true


# ---------------------------------------------------------------------------
# Stances
# ---------------------------------------------------------------------------
func is_stance_unlocked(id: String) -> bool:
	var unlocked_stances: Variant = save_data.get("unlocked_stances")
	if not (unlocked_stances is Array):
		return false
	return id in unlocked_stances


func select_stance(id: String) -> bool:
	if not GameData.STANCES.has(id):
		return false
	if not is_stance_unlocked(id):
		return false
	save_data["selected_stance"] = id
	save_game()
	progress_changed.emit()
	return true


func selected_stance() -> Dictionary:
	var id: String = str(save_data.get("selected_stance", "shippu"))
	if not GameData.STANCES.has(id):
		id = "shippu"
	return GameData.STANCES[id]


# ---------------------------------------------------------------------------
# Unlock checks
# ---------------------------------------------------------------------------
func is_chapter_unlocked(chapter: int) -> bool:
	return chapter >= 0 and chapter < _int_of(save_data.get("unlocked_chapters"), 1)


func is_stage_unlocked(chapter: int, stage_idx: int) -> bool:
	if not is_chapter_unlocked(chapter):
		return false
	if stage_idx < 0 or stage_idx > 4:
		return false
	if stage_idx == 0:
		return true
	return _is_cleared_normal(chapter, stage_idx - 1)


func is_shura_unlocked(chapter: int) -> bool:
	if chapter < 0 or chapter > 4:
		return false
	return _is_cleared_normal(chapter, 4)


func _is_cleared_normal(chapter: int, stage_idx: int) -> bool:
	var cleared: Variant = save_data.get("cleared")
	if not (cleared is Dictionary):
		return false
	var entry: Variant = cleared.get("%d_%d" % [chapter, stage_idx])
	if not (entry is Dictionary):
		return false
	return entry.get("normal") != null


func best_stage_rank(chapter: int, stage_idx: int, difficulty: int = 0) -> String:
	var cleared: Variant = save_data.get("cleared")
	if not (cleared is Dictionary):
		return "-"
	var entry: Variant = cleared.get("%d_%d" % [chapter, stage_idx])
	if not (entry is Dictionary):
		return "-"
	var diff_key: String = "normal" if difficulty == 0 else "shura"
	var rec: Variant = entry.get(diff_key)
	if rec is Dictionary:
		return str(rec.get("rank", "-"))
	return "-"


# ---------------------------------------------------------------------------
# Story results
# ---------------------------------------------------------------------------
func record_stage_clear(chapter_in: int, stage_idx_in: int, difficulty_in: int, result: Dictionary) -> Dictionary:
	var chapter: int = clampi(chapter_in, 0, 4)
	var stage_idx: int = clampi(stage_idx_in, 0, 4)
	var difficulty: int = clampi(difficulty_in, 0, 1)
	var info: Dictionary = GameData.stage(chapter, stage_idx)
	var diff_key: String = "normal" if difficulty == 0 else "shura"
	var key: String = "%d_%d" % [chapter, stage_idx]

	var cleared: Dictionary = save_data["cleared"]
	if not (cleared.get(key) is Dictionary):
		cleared[key] = {"normal": null, "shura": null}
	var entry: Dictionary = cleared[key]
	if not entry.has("normal"):
		entry["normal"] = null
	if not entry.has("shura"):
		entry["shura"] = null

	# Step 1: capture the chapter's boss-clear state before mutating anything.
	var chapter_was_cleared: bool = false
	var boss_entry: Variant = cleared.get("%d_4" % chapter)
	if boss_entry is Dictionary:
		chapter_was_cleared = boss_entry.get("normal") != null

	# Normalized input fields (sensible defaults when the result is partial).
	var rank: String = "C"
	if result.get("rank") is String and str(result["rank"]) != "":
		rank = str(result["rank"])
	var time_val: float = maxf(0.0, _num(result.get("time"), 0.0))
	var no_hit: bool = _bool_of(result.get("no_hit"), false)
	var kills: int = maxi(0, _int_of(result.get("kills"), 0))
	var parries: int = maxi(0, _int_of(result.get("parries"), 0))
	var perfect_dodges: int = maxi(0, _int_of(result.get("perfect_dodges"), 0))
	var max_combo: int = maxi(0, _int_of(result.get("max_combo"), 0))
	var damage_taken: float = maxf(0.0, _num(result.get("damage_taken"), 0.0))

	# Step 2: souls earned.
	var base: int = GameData.stage_soul_base(chapter, stage_idx, str(info["kind"]))
	var rank_mult: float = 1.0
	match rank:
		"SSS":
			rank_mult = 1.60
		"SS":
			rank_mult = 1.50
		"S":
			rank_mult = 1.40
		"A":
			rank_mult = 1.25
		"B":
			rank_mult = 1.10
		_:
			rank_mult = 1.0
	var raw: float = float(base) * rank_mult + (30.0 if no_hit else 0.0)
	raw *= 1.0 + 0.10 * float(upgrade_level("soul"))
	if difficulty == 1:
		raw *= 1.6
	var souls_earned: int = roundi(raw)
	add_souls(souls_earned)

	# Step 3: clear record.
	var prev: Variant = entry[diff_key]
	var first_clear: bool = prev == null or not (prev is Dictionary)
	var prev_best: int = 0
	if prev is Dictionary:
		prev_best = rank_value(str(prev.get("rank", "-")))
	var new_best: bool = first_clear or rank_value(rank) > prev_best
	if new_best:
		var clears_count: int = 1
		if prev is Dictionary:
			clears_count = maxi(1, _int_of(prev.get("clears"), 1)) + 1
		entry[diff_key] = {"rank": rank, "time": time_val, "clears": clears_count}
	elif prev is Dictionary:
		prev["clears"] = maxi(1, _int_of(prev.get("clears"), 1)) + 1

	# Step 4: stats.
	var stats: Dictionary = save_data["stats"]
	stats["stage_clears"] = _int_of(stats.get("stage_clears"), 0) + 1
	stats["kills"] = _int_of(stats.get("kills"), 0) + kills
	stats["parries"] = _int_of(stats.get("parries"), 0) + parries
	stats["perfect_dodges"] = _int_of(stats.get("perfect_dodges"), 0) + perfect_dodges
	stats["max_combo"] = maxi(_int_of(stats.get("max_combo"), 0), max_combo)
	stats["play_seconds"] = _num(stats.get("play_seconds"), 0.0) + time_val
	var distinct_cleared: int = 0
	for ck in cleared.keys():
		var ce: Variant = cleared[ck]
		if ce is Dictionary and ce.get("normal") != null:
			distinct_cleared += 1
	stats["stages_cleared"] = distinct_cleared

	# Step 5: unlock labels.
	var unlocked: Array = []
	if stage_idx == 4:
		var unlocked_chapters: int = _int_of(save_data.get("unlocked_chapters"), 1)
		if unlocked_chapters < chapter + 2 and chapter + 1 < 5:
			save_data["unlocked_chapters"] = mini(chapter + 2, 5)
			unlocked.append(str(GameData.chapter(chapter + 1)["title"]) + " 解放")
		if difficulty == 0 and not chapter_was_cleared:
			unlocked.append("修羅の道 解放")
		var unlocked_stances: Array = save_data["unlocked_stances"]
		for sid in GameData.STANCE_ORDER:
			var stance_info: Dictionary = GameData.STANCES[sid]
			if _int_of(stance_info.get("unlock_chapter"), -1) == chapter and not (sid in unlocked_stances):
				unlocked_stances.append(sid)
				unlocked.append("型『%s』解放" % str(stance_info["name"]))

	# Step 6: shura_cleared.
	if stage_idx == 4 and difficulty == 1:
		var shura_cleared: Dictionary = save_data["shura_cleared"]
		shura_cleared[str(chapter)] = true

	# Step 7: achievements.
	var newly: Array = []
	var stance_ids: Array = save_data["unlocked_stances"]
	if unlock_achievement("first_blood"):
		newly.append("first_blood")
	if stage_idx == 4 and difficulty == 0:
		var chapter_ach: String = "chapter_%d" % (chapter + 1)
		if unlock_achievement(chapter_ach):
			newly.append(chapter_ach)
	if no_hit and unlock_achievement("untouchable"):
		newly.append("untouchable")
	if _int_of(stats.get("parries"), 0) >= 100 and unlock_achievement("parry_adept"):
		newly.append("parry_adept")
	if _int_of(stats.get("parries"), 0) >= 300 and unlock_achievement("parry_master"):
		newly.append("parry_master")
	if max_combo >= 50 and unlock_achievement("combo_50"):
		newly.append("combo_50")
	if max_combo >= 100 and unlock_achievement("combo_100"):
		newly.append("combo_100")
	if stage_idx == 4 and difficulty == 1 and unlock_achievement("shura_slayer"):
		newly.append("shura_slayer")
	var all_stances_owned: bool = true
	for sid in GameData.STANCE_ORDER:
		if not (sid in stance_ids):
			all_stances_owned = false
			break
	if all_stances_owned and unlock_achievement("all_stances"):
		newly.append("all_stances")

	# Step 8: persist and notify.
	save_game()
	progress_changed.emit()

	# Step 9: enriched result (shallow copy of result + guaranteed keys + summary fields).
	var out: Dictionary = result.duplicate()
	if not out.has("outcome"):
		out["outcome"] = "victory"
	if not out.has("mode"):
		out["mode"] = "story"
	if not out.has("chapter"):
		out["chapter"] = chapter
	if not out.has("stage_index"):
		out["stage_index"] = stage_idx
	if not out.has("difficulty"):
		out["difficulty"] = difficulty
	if not out.has("rank"):
		out["rank"] = rank
	if not out.has("time"):
		out["time"] = time_val
	if not out.has("no_hit"):
		out["no_hit"] = no_hit
	if not out.has("kills"):
		out["kills"] = kills
	if not out.has("max_combo"):
		out["max_combo"] = max_combo
	if not out.has("parries"):
		out["parries"] = parries
	if not out.has("perfect_dodges"):
		out["perfect_dodges"] = perfect_dodges
	if not out.has("damage_taken"):
		out["damage_taken"] = damage_taken
	if not out.has("wave"):
		out["wave"] = 0
	if not out.has("stance_id"):
		out["stance_id"] = str(save_data.get("selected_stance", "shippu"))
	out["souls_earned"] = souls_earned
	out["first_clear"] = first_clear
	out["new_best"] = new_best
	out["achievements"] = newly
	out["unlocked"] = unlocked
	out["ended_story"] = chapter == 4 and stage_idx == 4
	return out


# ---------------------------------------------------------------------------
# Endless, training and defeat results
# ---------------------------------------------------------------------------
func record_endless(wave: int, result: Dictionary) -> Dictionary:
	var w: int = maxi(1, wave)
	var difficulty: int = clampi(_int_of(result.get("difficulty"), 0), 0, 1)
	var shura: bool = difficulty == 1
	var kills: int = maxi(0, _int_of(result.get("kills"), 0))
	var bonus: int = mini(kills, 150)
	var raw: float = float(w * 6 + bonus) * (1.0 + 0.10 * float(upgrade_level("soul"))) * (2.0 if shura else 1.0)
	var souls_earned: int = roundi(raw)
	add_souls(souls_earned)

	var new_best: bool = w > _int_of(save_data.get("endless_best_wave"), 0)
	if new_best:
		save_data["endless_best_wave"] = w

	var stats: Dictionary = save_data["stats"]
	if result.has("time"):
		stats["play_seconds"] = _num(stats.get("play_seconds"), 0.0) + maxf(0.0, _num(result["time"], 0.0))
	if result.has("kills"):
		stats["kills"] = _int_of(stats.get("kills"), 0) + kills
	if result.has("parries"):
		stats["parries"] = _int_of(stats.get("parries"), 0) + maxi(0, _int_of(result["parries"], 0))
	if result.has("perfect_dodges"):
		stats["perfect_dodges"] = _int_of(stats.get("perfect_dodges"), 0) + maxi(0, _int_of(result["perfect_dodges"], 0))
	if result.has("max_combo"):
		stats["max_combo"] = maxi(_int_of(stats.get("max_combo"), 0), maxi(0, _int_of(result["max_combo"], 0)))

	var newly: Array = []
	if w >= 10 and unlock_achievement("endless_10"):
		newly.append("endless_10")
	if w >= 30 and unlock_achievement("endless_30"):
		newly.append("endless_30")

	save_game()
	progress_changed.emit()

	var out: Dictionary = result.duplicate()
	if not out.has("wave"):
		out["wave"] = w
	out["souls_earned"] = souls_earned
	out["new_best"] = new_best
	out["achievements"] = newly
	out["unlocked"] = []
	return out


func record_training(stats: Dictionary) -> void:
	var st: Dictionary = save_data["stats"]
	if stats.has("kills"):
		st["kills"] = _int_of(st.get("kills"), 0) + maxi(0, _int_of(stats["kills"], 0))
	if stats.has("parries"):
		st["parries"] = _int_of(st.get("parries"), 0) + maxi(0, _int_of(stats["parries"], 0))
	if stats.has("perfect_dodges"):
		st["perfect_dodges"] = _int_of(st.get("perfect_dodges"), 0) + maxi(0, _int_of(stats["perfect_dodges"], 0))
	if stats.has("max_combo"):
		st["max_combo"] = maxi(_int_of(st.get("max_combo"), 0), maxi(0, _int_of(stats["max_combo"], 0)))
	if stats.has("play_seconds"):
		st["play_seconds"] = _num(st.get("play_seconds"), 0.0) + maxf(0.0, _num(stats["play_seconds"], 0.0))


func record_defeat(result: Dictionary) -> Dictionary:
	var stats: Dictionary = save_data["stats"]
	stats["deaths"] = _int_of(stats.get("deaths"), 0) + 1
	if result.has("time"):
		stats["play_seconds"] = _num(stats.get("play_seconds"), 0.0) + maxf(0.0, _num(result["time"], 0.0))
	if result.has("kills"):
		stats["kills"] = _int_of(stats.get("kills"), 0) + maxi(0, _int_of(result["kills"], 0))
	if result.has("parries"):
		stats["parries"] = _int_of(stats.get("parries"), 0) + maxi(0, _int_of(result["parries"], 0))
	if result.has("perfect_dodges"):
		stats["perfect_dodges"] = _int_of(stats.get("perfect_dodges"), 0) + maxi(0, _int_of(result["perfect_dodges"], 0))
	if result.has("max_combo"):
		stats["max_combo"] = maxi(_int_of(stats.get("max_combo"), 0), maxi(0, _int_of(result["max_combo"], 0)))
	save_game()
	progress_changed.emit()
	var out: Dictionary = result.duplicate()
	if not out.has("achievements"):
		out["achievements"] = []
	return out


# ---------------------------------------------------------------------------
# Achievements
# ---------------------------------------------------------------------------
func _achievement_exists(id: String) -> bool:
	for a in GameData.ACHIEVEMENTS:
		if str(a["id"]) == id:
			return true
	return false


func unlock_achievement(id: String) -> bool:
	if not _achievement_exists(id):
		return false
	if not (save_data.get("achievements") is Dictionary):
		save_data["achievements"] = {}
	var achievements: Dictionary = save_data["achievements"]
	if achievements.has(id) and _bool_of(achievements[id], false):
		return false
	achievements[id] = true
	save_game()
	progress_changed.emit()
	return true


# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------
func set_setting(key: String, value: Variant) -> void:
	var settings_v: Variant = save_data.get("settings")
	if not (settings_v is Dictionary):
		return
	var settings: Dictionary = settings_v
	if not settings.has(key):
		return
	if key in _BOOL_SETTING_KEYS:
		if typeof(value) != TYPE_BOOL:
			return
		settings[key] = bool(value)
	elif key in _VOLUME_KEYS:
		if not _is_number(value):
			return
		var num: float = _num(value, NAN)
		if is_nan(num) or is_inf(num):
			return
		settings[key] = clampf(num, 0.0, 1.0)
	else:
		return
	# apply_settings() applies the fullscreen flag and emits settings_changed once.
	apply_settings()
	save_game()


func get_setting(key: String, default = null) -> Variant:
	var settings_v: Variant = save_data.get("settings")
	if not (settings_v is Dictionary):
		return default
	return settings_v.get(key, default)


func apply_settings() -> void:
	var settings_v: Variant = save_data.get("settings")
	var want_fullscreen: bool = false
	if settings_v is Dictionary:
		want_fullscreen = _bool_of(settings_v.get("fullscreen"), false)
	if DisplayServer.get_name() != "headless":
		var mode: int = DisplayServer.WINDOW_MODE_FULLSCREEN if want_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
		if DisplayServer.window_get_mode() != mode:
			DisplayServer.window_set_mode(mode)
	settings_changed.emit()


func get_audio_volume(bus_name: String) -> float:
	var settings_v: Variant = save_data.get("settings")
	if not (settings_v is Dictionary):
		return 1.0
	var settings: Dictionary = settings_v
	match bus_name:
		"master":
			return clampf(_num(settings.get("master_volume"), 0.8), 0.0, 1.0)
		"music":
			return clampf(_num(settings.get("music_volume"), 0.65), 0.0, 1.0)
		"sfx":
			return clampf(_num(settings.get("sfx_volume"), 0.8), 0.0, 1.0)
		_:
			return 1.0


# ---------------------------------------------------------------------------
# Ranking, time formatting and recommendation
# ---------------------------------------------------------------------------
func rank_value(rank: String) -> int:
	return int(_RANK_VALUES.get(rank, 0))


func next_recommended_stage() -> Array:
	var unlocked_chapters: int = clampi(_int_of(save_data.get("unlocked_chapters"), 1), 1, 5)
	for ch in unlocked_chapters:
		for s in 5:
			if is_stage_unlocked(ch, s) and not _is_cleared_normal(ch, s):
				return [ch, s, 0]
	return [unlocked_chapters - 1, 4, 0]


static func format_time(seconds: float) -> String:
	if is_nan(seconds) or is_inf(seconds) or seconds <= 0.0:
		return "0:00.0"
	# Carry-aware: round to tenths first so 59.96 -> "1:00.0" (never "0:60.0").
	var tenths: int = int(roundf(seconds * 10.0))
	var minutes: int = int(floorf(float(tenths) / 600.0))
	var rem: int = tenths - minutes * 600
	var secs: int = int(floorf(float(rem) / 10.0))
	return "%d:%02d.%d" % [minutes, secs, rem - secs * 10]
