extends Node
## Headless playtest / balance runner for 刃響 — BLADE ECHO.
##
## Run:
##   & "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --fixed-fps 60 --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/playtest_runner.tscn
##
## Optional development filters (after `--`):
##   -- --only=S3 --profiles=expert --attempts=1 --verbose --no-write
## A filtered run does not overwrite docs/playtest_metrics.json.
##
## The bot plays the real Stage / Player / Enemy / Boss scenes through real
## Input actions only. Outcomes are recorded honestly (victory / defeat /
## timeout / wave_cap); the runner never calls take_hit or finish_stage.
##
## Save isolation: user://save.json is backed up in memory (if present);
## Game.save_path is redirected to user://tmp_playtest_save.json, reset before
## every run, and both the temp files and the original save are restored at the
## end. No real save data is modified.

const BotController = preload("res://tests/playtest/bot_controller.gd")

const SAVE_PATH := "user://save.json"
const TMP_SAVE_PATH := "user://tmp_playtest_save.json"
const METRICS_PATH := "res://docs/playtest_metrics.json"

const PROFILE_SEED_BASE := {"novice": 1000, "standard": 2000, "expert": 3000}
const SCENARIO_SEED_BASE := {"S1": 0, "S2": 100, "S3": 200, "S4": 300}

const SCENARIOS := [
	{
		"id": "S1",
		"name": "Story ch0 stage0 — 竹林の入口 (onboarding)",
		"mode": "story", "chapter": 0, "stage_index": 0, "difficulty": 0,
		"endless_start_wave": 1, "wave_cap": 0, "max_sim_seconds": 120.0,
		"runs": [["novice", 1], ["novice", 2], ["standard", 1], ["standard", 2], ["expert", 1], ["expert", 2]],
	},
	{
		"id": "S2",
		"name": "Story ch2 stage0 — 吹雪の入口 (ice theme)",
		"mode": "story", "chapter": 2, "stage_index": 0, "difficulty": 0,
		"endless_start_wave": 1, "wave_cap": 0, "max_sim_seconds": 150.0,
		"runs": [["standard", 1], ["standard", 2], ["expert", 1], ["expert", 2]],
	},
	{
		"id": "S3",
		"name": "Boss ch0 stage4 — 竹林の主・青嵐 (boss_aorashi)",
		"mode": "story", "chapter": 0, "stage_index": 4, "difficulty": 0,
		"endless_start_wave": 1, "wave_cap": 0, "max_sim_seconds": 90.0,
		"runs": [["novice", 1], ["novice", 2], ["standard", 1], ["standard", 2], ["expert", 1], ["expert", 2]],
	},
	{
		"id": "S4",
		"name": "Endless from wave 1 — up to 5 waves",
		"mode": "endless", "chapter": 0, "stage_index": 0, "difficulty": 0,
		"endless_start_wave": 1, "wave_cap": 5, "max_sim_seconds": 120.0,
		"runs": [["standard", 1], ["expert", 1]],
	},
]

var _had_orig_save: bool = false
var _orig_save_bytes: PackedByteArray = PackedByteArray()
var _orig_read_ok: bool = false
var _harness_errors: Array = []
var _runs: Array = []
var _filter_scenario: String = ""
var _filter_profiles: Array = []
var _filter_attempts: int = -1
var _verbose: bool = false
var _no_write: bool = false

# Performance.get_monitor(Performance.TIME_PROCESS) is sampled in _process so
# each value belongs to a process step (sampling it from physics_frame can read
# a stale value for several catch-up physics ticks under --fixed-fps 60).
var _proc_sampling: bool = false
var _proc_in_combat: bool = false
var _proc_ft_all: Array = []
var _proc_ft_combat: Array = []


func _ready() -> void:
	await _main()


func _process(_delta: float) -> void:
	if not _proc_sampling:
		return
	var ms: float = float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0
	_proc_ft_all.append(ms)
	if _proc_in_combat:
		_proc_ft_combat.append(ms)


func _parse_args() -> void:
	for arg in OS.get_cmdline_user_args():
		var a: String = str(arg)
		if a.begins_with("--only="):
			_filter_scenario = a.trim_prefix("--only=")
		elif a.begins_with("--profiles="):
			for p in a.trim_prefix("--profiles=").split(",", false):
				_filter_profiles.append(str(p).strip_edges())
		elif a.begins_with("--attempts="):
			_filter_attempts = int(a.trim_prefix("--attempts="))
		elif a == "--verbose":
			_verbose = true
		elif a == "--no-write":
			_no_write = true


func _is_filtered() -> bool:
	return _filter_scenario != "" or not _filter_profiles.is_empty() or _filter_attempts > 0


func _main() -> void:
	_parse_args()
	_backup_and_isolate_save()
	var t0: int = Time.get_ticks_msec()
	print("# playtest runner start | engine=%s | filtered=%s" % [str(Engine.get_version_info().get("string", "")), str(_is_filtered())])
	for sc in SCENARIOS:
		var sid: String = str(sc["id"])
		if _filter_scenario != "" and sid != _filter_scenario:
			continue
		for spec in sc["runs"]:
			var prof: String = str(spec[0])
			var attempt: int = int(spec[1])
			if not _filter_profiles.is_empty() and not (prof in _filter_profiles):
				continue
			if _filter_attempts > 0 and attempt > _filter_attempts:
				continue
			if not (prof in BotController.PROFILES):
				_harness_errors.append("unknown profile %s" % prof)
				continue
			var rec: Dictionary = await _run_one(sc, prof, attempt)
			_runs.append(rec)
			_print_run_line(rec, true)
	var total_ms: int = Time.get_ticks_msec() - t0

	# Safety cleanup and save restore.
	for c in get_children():
		if is_instance_valid(c):
			c.queue_free()
	for i in 3:
		await get_tree().process_frame
	_cleanup_runtime()
	var write_ok: bool = false
	if not _is_filtered() and not _no_write:
		write_ok = _write_metrics(total_ms)
	_restore_save()

	print("# --- summary (%d runs) ---" % _runs.size())
	_print_summary_table()
	print("RUNS %d" % _runs.size())
	print("HARNESS_ERRORS %d" % _harness_errors.size())
	for he in _harness_errors:
		print("HARNESS_ERROR %s" % str(he))
	print("METRICS_WRITTEN %s" % str(write_ok))
	print("WALL_MS %d" % total_ms)
	print("WALL_SECONDS %.2f" % (float(total_ms) / 1000.0))
	var code: int = 0 if (_harness_errors.is_empty() and not _runs.is_empty()) else 1
	get_tree().quit(code)


# ===========================================================================
# One run
# ===========================================================================

func _seed_for(prof: String, sid: String, attempt: int) -> int:
	return int(PROFILE_SEED_BASE.get(prof, 0)) + int(SCENARIO_SEED_BASE.get(sid, 0)) + attempt * 13 + 7


func _run_one(sc: Dictionary, prof: String, attempt: int) -> Dictionary:
	var sid: String = str(sc["id"])
	var seed_v: int = _seed_for(prof, sid, attempt)
	var run_errors: Array = []
	var max_sim: float = float(sc.get("max_sim_seconds", 120.0))
	var wave_cap: int = int(sc.get("wave_cap", 0))
	var mode: String = str(sc.get("mode", "story"))

	# Fresh temp save for every run (no upgrades, default settings, shippu).
	Game.save_path = TMP_SAVE_PATH
	Game.load_game()
	Game.reset_save(false)
	Engine.time_scale = 1.0
	get_tree().paused = false
	_release_actions()

	# Wait one physics frame so the Stage can be built at a clean frame boundary.
	await get_tree().physics_frame

	var st = null
	var scene_path: String = "res://scenes/stage.tscn"
	var ps = load(scene_path)
	if not (ps is PackedScene):
		_harness_errors.append("%s/%s#%d: failed to load %s" % [sid, prof, attempt, scene_path])
		return _error_record(sc, prof, attempt, seed_v, "load_error")
	st = (ps as PackedScene).instantiate()
	if st == null:
		_harness_errors.append("%s/%s#%d: Stage instantiate returned null" % [sid, prof, attempt])
		return _error_record(sc, prof, attempt, seed_v, "instantiate_error")
	st.set("root", null)
	st.set("mode", mode)
	st.set("chapter", int(sc.get("chapter", 0)))
	st.set("stage_index", int(sc.get("stage_index", 0)))
	st.set("difficulty", int(sc.get("difficulty", 0)))
	st.set("endless_start_wave", int(sc.get("endless_start_wave", 1)))

	var holder: Array = []
	st.connect("stage_finished", func(r: Dictionary) -> void:
		holder.append(r)
	)
	add_child(st)

	# Let the Stage build its physics world and settle on the floor.
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not is_instance_valid(st):
		_harness_errors.append("%s/%s#%d: Stage freed during startup" % [sid, prof, attempt])
		_cleanup_runtime()
		return _error_record(sc, prof, attempt, seed_v, "startup_freed")

	var bot = BotController.new(get_tree(), st, prof, seed_v)
	var outcome: String = ""
	var result: Dictionary = {}
	var death_snapshot: Dictionary = {}
	var frames: int = 0
	var step_combat_sum: float = 0.0
	var step_combat_max: float = 0.0
	var step_combat_n: int = 0
	var step_all_sum: float = 0.0
	var step_all_max: float = 0.0
	var step_all_n: int = 0
	var last_verbose_frame: int = -999
	var wall0: int = Time.get_ticks_msec()
	var wave_reached: int = 0
	var waves_cleared: int = 0
	_proc_sampling = true
	_proc_in_combat = false
	_proc_ft_all.clear()
	_proc_ft_combat.clear()

	while true:
		if not is_instance_valid(st):
			run_errors.append("Stage became invalid during run")
			outcome = "stage_freed"
			break
		if not holder.is_empty():
			var rv = holder[0]
			if rv is Dictionary:
				result = rv
			outcome = str(result.get("outcome", ""))
			break
		if bool(st.get("finished")):
			outcome = "finished_no_result"
			break
		# Endless cap: wave_current advances only after the previous wave is cleared.
		if mode == "endless" and wave_cap > 0 and int(st.get("wave_current")) > wave_cap:
			outcome = "wave_cap"
			break
		if float(st.get("elapsed")) >= max_sim:
			outcome = "timeout"
			break

		var p = st.get("player")
		if p != null and is_instance_valid(p) and bool(p.get("is_dead")) and death_snapshot.is_empty():
			death_snapshot = _snapshot(st, "player_dead")
		var step_t0: int = Time.get_ticks_usec()
		bot.step()
		await get_tree().physics_frame
		frames += 1
		var step_ms: float = float(Time.get_ticks_usec() - step_t0) / 1000.0
		step_all_sum += step_ms
		if step_ms > step_all_max:
			step_all_max = step_ms
		step_all_n += 1
		var in_combat: bool = bool(st.get("encounter_active")) or not (st.call("get_enemies") as Array).is_empty()
		_proc_in_combat = in_combat
		if in_combat:
			step_combat_sum += step_ms
			if step_ms > step_combat_max:
				step_combat_max = step_ms
			step_combat_n += 1

		if _verbose and frames - last_verbose_frame >= 60:
			last_verbose_frame = frames
			_verbose_line(st, bot, frames)

	_proc_sampling = false
	_proc_in_combat = false
	var wall_ms: int = Time.get_ticks_msec() - wall0
	# End snapshot / outcome data before freeing.
	if is_instance_valid(st):
		var p_end = st.get("player")
		if outcome == "wave_cap":
			wave_reached = wave_cap
			waves_cleared = wave_cap
		elif mode == "endless":
			wave_reached = int(st.get("wave_current"))
			waves_cleared = maxi(0, wave_reached - 1)
		if result.is_empty():
			result = _pseudo_result(st, outcome, wave_reached)
		if (outcome == "defeat" or outcome == "timeout") and death_snapshot.is_empty():
			death_snapshot = _snapshot(st, outcome)
		var end_snapshot: Dictionary = _snapshot(st, outcome)
		var bot_stats: Dictionary = bot.get_stats()
		var sim_seconds: float = float(result.get("time", st.get("elapsed")))
		var rank_s: String = str(result.get("rank", "-"))
		var rec: Dictionary = {
			"scenario": sid,
			"scenario_name": str(sc.get("name", "")),
			"profile": prof,
			"attempt": attempt,
			"seed": seed_v,
			"mode": mode,
			"chapter": int(sc.get("chapter", 0)),
			"stage_index": int(sc.get("stage_index", 0)),
			"difficulty": int(sc.get("difficulty", 0)),
			"endless_start_wave": int(sc.get("endless_start_wave", 1)),
			"wave_cap": wave_cap,
			"max_sim_seconds": max_sim,
			"outcome": outcome,
			"rank": rank_s,
			"sim_seconds": snappedf(sim_seconds, 0.01),
			"wall_seconds": snappedf(float(wall_ms) / 1000.0, 0.01),
			"frames": frames,
			"kills": int(result.get("kills", 0)),
			"max_combo": int(result.get("max_combo", 0)),
			"parries": int(result.get("parries", 0)),
			"perfect_dodges": int(result.get("perfect_dodges", 0)),
			"damage_taken": snappedf(float(result.get("damage_taken", 0.0)), 0.1),
			"no_hit": bool(result.get("no_hit", false)),
			"wave_reached": wave_reached,
			"waves_cleared": waves_cleared,
			"stance_id": str(result.get("stance_id", "shippu")),
			"stage_result": result,
			"death_snapshot": death_snapshot if outcome == "defeat" else {},
			"end_snapshot": end_snapshot,
			"bot_stats": bot_stats,
			"stuck_events": bot_stats.get("stuck_events", []),
			"combat_frame_time_ms": _array_stats(_proc_ft_combat if not _proc_ft_combat.is_empty() else _proc_ft_all),
			"all_frame_time_ms": _array_stats(_proc_ft_all),
			"combat_step_time_ms": {
				"max": snappedf(step_combat_max, 0.001),
				"avg": snappedf(step_combat_sum / float(maxi(1, step_combat_n)), 0.001),
				"samples": step_combat_n,
			},
			"all_step_time_ms": {
				"max": snappedf(step_all_max, 0.001),
				"avg": snappedf(step_all_sum / float(maxi(1, step_all_n)), 0.001),
				"samples": step_all_n,
			},
			"harness_errors": run_errors,
		}
		# Free and clean.
		bot.release_all_inputs()
		_release_actions()
		Engine.time_scale = 1.0
		get_tree().paused = false
		st.queue_free()
		for i in 2:
			await get_tree().process_frame
		for i in 2:
			await get_tree().physics_frame
		_cleanup_runtime()
		return rec

	# Stage became invalid before we could snapshot.
	bot.release_all_inputs()
	_cleanup_runtime()
	return _error_record(sc, prof, attempt, seed_v, outcome if outcome != "" else "invalid_stage")


func _error_record(sc: Dictionary, prof: String, attempt: int, seed_v: int, outcome: String) -> Dictionary:
	return {
		"scenario": str(sc.get("id", "")),
		"scenario_name": str(sc.get("name", "")),
		"profile": prof,
		"attempt": attempt,
		"seed": seed_v,
		"mode": str(sc.get("mode", "")),
		"chapter": int(sc.get("chapter", 0)),
		"stage_index": int(sc.get("stage_index", 0)),
		"difficulty": int(sc.get("difficulty", 0)),
		"wave_cap": int(sc.get("wave_cap", 0)),
		"max_sim_seconds": float(sc.get("max_sim_seconds", 0.0)),
		"outcome": outcome,
		"rank": "-",
		"sim_seconds": 0.0,
		"wall_seconds": 0.0,
		"frames": 0,
		"kills": 0,
		"max_combo": 0,
		"parries": 0,
		"perfect_dodges": 0,
		"damage_taken": 0.0,
		"no_hit": false,
		"wave_reached": 0,
		"waves_cleared": 0,
		"stage_result": {},
		"death_snapshot": {},
		"end_snapshot": {},
		"bot_stats": {},
		"stuck_events": [],
		"combat_frame_time_ms": {"max": 0.0, "avg": 0.0, "samples": 0},
		"all_frame_time_ms": {"max": 0.0, "avg": 0.0, "samples": 0},
		"combat_step_time_ms": {"max": 0.0, "avg": 0.0, "samples": 0},
		"all_step_time_ms": {"max": 0.0, "avg": 0.0, "samples": 0},
		"harness_errors": ["run aborted: %s" % outcome],
	}


func _array_stats(arr: Array) -> Dictionary:
	if arr.is_empty():
		return {"max": 0.0, "avg": 0.0, "samples": 0}
	var mx: float = -1.0e18
	var sum: float = 0.0
	for v in arr:
		var f: float = float(v)
		if f > mx:
			mx = f
		sum += f
	return {
		"max": snappedf(mx, 0.001),
		"avg": snappedf(sum / float(arr.size()), 0.001),
		"samples": arr.size(),
	}


func _pseudo_result(st, outcome: String, wave_reached: int) -> Dictionary:
	var p = st.get("player")
	var stance_id: String = "shippu"
	if p != null and is_instance_valid(p):
		var stc = p.get("stance")
		if stc is Dictionary:
			stance_id = str((stc as Dictionary).get("id", "shippu"))
	var wave_field: int = 0
	if str(st.get("mode")) == "endless":
		wave_field = wave_reached
	return {
		"outcome": outcome,
		"mode": str(st.get("mode")),
		"chapter": int(st.get("chapter")),
		"stage_index": int(st.get("stage_index")),
		"difficulty": int(st.get("difficulty")),
		"wave": wave_field,
		"time": float(st.get("elapsed")),
		"kills": int(st.get("kills")),
		"max_combo": int(st.get("max_combo")),
		"parries": int(st.get("parries")),
		"perfect_dodges": int(st.get("perfect_dodges")),
		"damage_taken": float(st.get("damage_taken")),
		"no_hit": float(st.get("damage_taken")) <= 0.0,
		"rank": "-",
		"stance_id": stance_id,
	}


func _snapshot(st, reason: String) -> Dictionary:
	var snap: Dictionary = {
		"reason": reason,
		"time": snappedf(float(st.get("elapsed")), 0.01),
		"wave": int(st.get("wave_current")),
		"encounter_index": int(st.get("encounter_index")),
		"encounter_active": bool(st.get("encounter_active")),
		"enemies": [],
		"projectiles": 0,
		"zones": 0,
	}
	var p = st.get("player")
	var px: float = 0.0
	if p != null and is_instance_valid(p):
		px = float(p.position.x)
		snap["player_x"] = snappedf(px, 0.1)
		snap["player_y"] = snappedf(float(p.position.y), 0.1)
		snap["player_hp"] = snappedf(float(p.get("hp")), 0.1)
		snap["player_max_hp"] = snappedf(float(p.get("max_hp")), 0.1)
		snap["player_state"] = str(p.get_state_name())
		var stc = p.get("stance")
		if stc is Dictionary:
			snap["stance_id"] = str((stc as Dictionary).get("id", "shippu"))
	var elist: Array = []
	var enemies = st.call("get_enemies")
	if enemies is Array:
		for e in enemies:
			if e == null or not is_instance_valid(e):
				continue
			var info: Dictionary = {
				"type": str(e.get("archetype")),
				"name": str(e.get("display_name")),
				"hp": snappedf(float(e.get("hp")), 0.1),
				"max_hp": snappedf(float(e.get("max_hp")), 0.1),
				"x": snappedf(float(e.position.x), 0.1),
				"state": str(e.get("state")),
				"dist": snappedf(absf(float(e.position.x) - px), 0.1),
			}
			if bool(e.get("is_boss")):
				info["phase"] = int(e.get("phase"))
				info["broken"] = bool(e.get("broken"))
				info["posture"] = snappedf(float(e.get("posture")), 0.1)
				info["max_posture"] = snappedf(float(e.get("max_posture")), 0.1)
			elist.append(info)
	snap["enemies"] = elist
	var plist = st.get("projectiles")
	if plist is Array:
		var pcnt: int = 0
		for pr in plist:
			if pr != null and is_instance_valid(pr):
				pcnt += 1
		snap["projectiles"] = pcnt
	var zlist = st.get("zones")
	if zlist is Array:
		var zcnt: int = 0
		for z in zlist:
			if z != null and is_instance_valid(z):
				zcnt += 1
		snap["zones"] = zcnt
	return snap


# ===========================================================================
# Logging
# ===========================================================================

func _print_run_line(rec: Dictionary, full: bool) -> void:
	var st: Dictionary = rec.get("bot_stats", {}) if rec.get("bot_stats", {}) is Dictionary else {}
	var stuck_n: int = 0
	var se = rec.get("stuck_events", [])
	if se is Array:
		stuck_n = (se as Array).size()
	var line: String = "RUN %s %s#%d seed=%d outcome=%s time=%.2fs kills=%d combo=%d parry=%d pdodge=%d dmg=%.1f rank=%s" % [
		str(rec.get("scenario", "")), str(rec.get("profile", "")), int(rec.get("attempt", 0)),
		int(rec.get("seed", 0)), str(rec.get("outcome", "")), float(rec.get("sim_seconds", 0.0)),
		int(rec.get("kills", 0)), int(rec.get("max_combo", 0)),
		int(rec.get("parries", 0)), int(rec.get("perfect_dodges", 0)),
		float(rec.get("damage_taken", 0.0)), str(rec.get("rank", "-")),
	]
	if str(rec.get("mode", "")) == "endless":
		line += " wave=%d cleared=%d" % [int(rec.get("wave_reached", 0)), int(rec.get("waves_cleared", 0))]
	line += " atk=%d ult=%d parry_in=%d dash_in=%d heal_in=%d stuck=%d wall=%.2fs" % [
		int(st.get("attack_inputs", 0)), int(st.get("ultimate_inputs", 0)),
		int(st.get("parry_inputs", 0)), int(st.get("dash_inputs", 0)),
		int(st.get("heal_inputs", 0)), stuck_n, float(rec.get("wall_seconds", 0.0)),
	]
	print(line)
	if full:
		var ds = rec.get("death_snapshot", {})
		if ds is Dictionary and not (ds as Dictionary).is_empty():
			var d: Dictionary = ds
			var names: Array = []
			var en = d.get("enemies", [])
			if en is Array:
				for e in en:
					if e is Dictionary:
						names.append("%s(hp=%s,x=%s,%s)" % [str(e.get("type", "")), str(e.get("hp", "")), str(e.get("x", "")), str(e.get("state", ""))])
			print("    death/timeout context: t=%.2f wave=%d enc=%d player_x=%s hp=%s/%s state=%s enemies=[%s] projectiles=%s zones=%s" % [
				float(d.get("time", 0.0)), int(d.get("wave", 0)), int(d.get("encounter_index", 0)),
				str(d.get("player_x", "")), str(d.get("player_hp", "")), str(d.get("player_max_hp", "")),
				str(d.get("player_state", "")), ", ".join(names), str(d.get("projectiles", 0)), str(d.get("zones", 0)),
			])
		if stuck_n > 0:
			print("    stuck: %s" % str(rec.get("stuck_events", [])))


func _print_summary_table() -> void:
	for rec in _runs:
		var ft: Dictionary = rec.get("combat_frame_time_ms", {}) if rec.get("combat_frame_time_ms", {}) is Dictionary else {}
		print("SUMMARY %s %-8s #%d %-8s time=%6.2f kills=%2d rank=%s parry=%2d pdodge=%2d dmg=%5.1f wave=%d ft_max=%.3fms ft_avg=%.3fms ft_n=%d" % [
			str(rec.get("scenario", "")), str(rec.get("profile", "")), int(rec.get("attempt", 0)),
			str(rec.get("outcome", "")), float(rec.get("sim_seconds", 0.0)),
			int(rec.get("kills", 0)), str(rec.get("rank", "-")),
			int(rec.get("parries", 0)), int(rec.get("perfect_dodges", 0)),
			float(rec.get("damage_taken", 0.0)), int(rec.get("wave_reached", 0)),
			float(ft.get("max", 0.0)), float(ft.get("avg", 0.0)), int(ft.get("samples", 0)),
		])


func _verbose_line(st, bot, frames: int) -> void:
	var p = st.get("player")
	if p == null or not is_instance_valid(p):
		return
	var enemies: Array = st.call("get_enemies")
	var es: Array = []
	for e in enemies:
		if e == null or not is_instance_valid(e):
			continue
		es.append("%s hp=%.0f x=%.0f st=%s ph=%s pat=%s" % [
			str(e.get("archetype")), float(e.get("hp")), float(e.position.x),
			str(e.get("state")), str(e.get("_act_phase")), str(e.get("_pat_phase")),
		])
	print("  [dbg] f=%d t=%.2f p=(%.0f,y%.0f) st=%s hp=%.0f/%.0f res=%.0f heal=%d enemies=[%s] proj=%d zone=%d inputs=%s" % [
		frames, float(st.get("elapsed")), float(p.position.x), float(p.position.y),
		str(p.get_state_name()), float(p.get("hp")), float(p.get("max_hp")),
		float(p.get("resolve")), int(p.get("heal_charges")),
		"; ".join(es), (st.get("projectiles") as Array).size() if st.get("projectiles") is Array else -1,
		(st.get("zones") as Array).size() if st.get("zones") is Array else -1,
		str(bot.get_stats().get("attack_inputs", 0)),
	])


func _write_metrics(total_ms: int) -> bool:
	var payload: Dictionary = {
		"meta": {
			"title": "BLADE ECHO — automated bot playtest metrics",
			"generated_at_utc": Time.get_datetime_string_from_system(true),
			"engine": str(Engine.get_version_info().get("string", "")),
			"runner": "res://tests/playtest_runner.tscn",
			"command": "Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60 --path <project> res://tests/playtest_runner.tscn",
			"total_runs": _runs.size(),
			"total_wall_ms": total_ms,
			"profile_definitions": BotController.PROFILES,
			"rng_seed_rule": "seed = profile_base + scenario_base + attempt*13 + 7; profile_base = novice 1000 / standard 2000 / expert 3000; scenario_base = S1 0 / S2 100 / S3 200 / S4 300",
			"scenarios": SCENARIOS,
			"limitations": "Bots are simulated profiles, not human testers. The bot reads enemy windup timers via read-only state for threat prediction (Expert behaves like frame-perfect telegraph reading). It uses real player inputs on the real Stage scene; no direct damage or finish_stage calls.",
			"frame_time_note": "combat_frame_time_ms is the raw Performance.TIME_PROCESS value sampled in _process during combat. Under --headless --fixed-fps 60 the monitor occasionally latches a ~42-47 ms value for a whole run even though wall-clock combat_step_time_ms avg is ~0.5-0.6 ms. Use combat_step_time_ms (wall-clock time per bot/physics loop) as the relative performance indicator; the raw monitor spike is not a real render load.",
		},
		"runs": _runs,
		"harness_errors": _harness_errors,
	}
	var text: String = JSON.stringify(payload, "\t")
	var f: FileAccess = FileAccess.open(METRICS_PATH, FileAccess.WRITE)
	if f == null:
		_harness_errors.append("could not write %s" % METRICS_PATH)
		print("WARN could not write %s" % METRICS_PATH)
		return false
	f.store_string(text)
	f.close()
	return true


# ===========================================================================
# Runtime / save isolation
# ===========================================================================

func _backup_and_isolate_save() -> void:
	_had_orig_save = FileAccess.file_exists(SAVE_PATH)
	if _had_orig_save:
		_orig_save_bytes = FileAccess.get_file_as_bytes(SAVE_PATH)
		_orig_read_ok = _orig_save_bytes.size() > 0
	Game.save_path = TMP_SAVE_PATH
	var gtmp: String = ProjectSettings.globalize_path(TMP_SAVE_PATH)
	if FileAccess.file_exists(TMP_SAVE_PATH):
		DirAccess.remove_absolute(gtmp)
	if FileAccess.file_exists(TMP_SAVE_PATH + ".tmp"):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_SAVE_PATH + ".tmp"))
	Game.load_game()
	Game.reset_save(false)
	_cleanup_runtime()


func _restore_save() -> void:
	_release_actions()
	Engine.time_scale = 1.0
	var tree: SceneTree = get_tree()
	if tree != null:
		tree.paused = false
	for p in [TMP_SAVE_PATH, TMP_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Game.save_path = SAVE_PATH
	if _had_orig_save and _orig_read_ok:
		var f: FileAccess = FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		if f != null:
			f.store_buffer(_orig_save_bytes)
			f.close()
	Game.load_game()
	Game.apply_settings()
	var audio = get_node_or_null("/root/Audio")
	if audio != null and audio.has_method("stop_music"):
		audio.stop_music(0.0)


func _cleanup_runtime() -> void:
	_release_actions()
	Engine.time_scale = 1.0
	var tree: SceneTree = get_tree()
	if tree != null:
		tree.paused = false
	var audio = get_node_or_null("/root/Audio")
	if audio != null and audio.has_method("stop_music"):
		audio.stop_music(0.0)


func _release_actions() -> void:
	for a in BotController.ACTIONS:
		Input.action_release(a)
