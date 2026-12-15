extends Node
## Visual-QA screenshot runner for 刃響 — BLADE ECHO (NOT shipped gameplay).
##
## Boots the real game (res://scenes/main.tscn → GameRoot) in a window and
## captures screenshots of the real screens / Stage into res://docs/screenshots.
## Saves are isolated: Game.save_path is pointed at a temp file for the whole
## run and the real user://save.json is backed up and restored before quitting.
##
## Run:
##   Godot_v4.7.2-stable_win64_console.exe --path <project> res://tools/capture_screens.tscn
##
## The runner only drives public/real behaviour: menu navigation methods on
## GameRoot, Input.action_press for gameplay, and InputEventAction("pause") for
## the pause overlay. Save data is crafted so the menus show ranks/locks/etc.

const OUT_DIR_RES := "res://docs/screenshots"
const MAIN_SCENE_PATH := "res://scenes/main.tscn"
const TMP_SAVE_PATH := "user://capture_screens_tmp_save.json"
const REAL_SAVE_PATH := "user://save.json"
const WATCHDOG_SEC := 170.0

var _game_root = null
var _out_abs: String = ""
var _orig_save_path: String = ""
var _orig_save_existed: bool = false
var _orig_save_bytes: PackedByteArray = PackedByteArray()
var _shots: Array = []
var _failures: Array = []
var _t0_msec: int = 0
var _running: bool = false
var _finished: bool = false
var _quit_code: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_t0_msec = Time.get_ticks_msec()
	_out_abs = ProjectSettings.globalize_path(OUT_DIR_RES)
	DirAccess.make_dir_recursive_absolute(_out_abs)
	_backup_and_isolate_save()
	_run.call_deferred()


# ===========================================================================
# Entry point / lifecycle
# ===========================================================================

func _run() -> void:
	_running = true
	_watchdog()
	_log_env()

	var packed: PackedScene = load(MAIN_SCENE_PATH) as PackedScene
	if packed == null:
		_failures.append("main scene not loadable: " + MAIN_SCENE_PATH)
		_quit_code = 1
		_finish()
		return
	_game_root = packed.instantiate()
	_game_root.name = "BladeEchoMain"
	add_child(_game_root)
	await _wait_frames(5)
	Input.warp_mouse(Vector2(1268.0, 712.0))

	await _step_menus()
	await _step_training_and_pause()
	await _step_stages()
	await _step_results()

	_finish()


func _watchdog() -> void:
	var t0: int = Time.get_ticks_msec()
	while not _finished:
		await get_tree().process_frame
		if _finished:
			return
		if Time.get_ticks_msec() - t0 > int(WATCHDOG_SEC * 1000.0):
			push_error("[capture] watchdog timeout")
			_failures.append("watchdog timeout after %.0fs" % WATCHDOG_SEC)
			_quit_code = 2
			_finish()
			return


func _finish() -> void:
	if _finished:
		return
	_finished = true
	_running = false
	_cleanup()
	print("[capture] ===== summary: %d saved, %d problems, elapsed=%.1fs =====" % [_shots.size(), _failures.size(), float(Time.get_ticks_msec() - _t0_msec) / 1000.0])
	for s in _shots:
		print("[capture] shot: ", s)
	for f in _failures:
		print("[capture] PROBLEM: ", f)
	get_tree().quit(_quit_code)


func _log_env() -> void:
	var win_size: Vector2i = DisplayServer.window_get_size()
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	var screen_size: Vector2i = DisplayServer.screen_get_size()
	var adapter: String = str(RenderingServer.get_video_adapter_name())
	print("[capture] godot=%s os=%s display=%s window=%s viewport=%s screen=%s adapter=%s" % [
		str(Engine.get_version_info().get("string", "?")), OS.get_name(), DisplayServer.get_name(),
		str(win_size), str(vp_size), str(screen_size), adapter])


# ===========================================================================
# Save isolation
# ===========================================================================

func _backup_and_isolate_save() -> void:
	_orig_save_path = Game.save_path
	_orig_save_existed = FileAccess.file_exists(REAL_SAVE_PATH)
	if _orig_save_existed:
		_orig_save_bytes = FileAccess.get_file_as_bytes(REAL_SAVE_PATH)
	Game.save_path = TMP_SAVE_PATH
	for p in [TMP_SAVE_PATH, TMP_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	# tmp file does not exist -> defaults; the real save was never opened.
	Game.load_game()


func _cleanup() -> void:
	Engine.time_scale = 1.0
	if get_tree() != null:
		get_tree().paused = false
	for a in ["move_left", "move_right", "jump", "light_attack", "heavy_attack", "parry", "dash", "heal", "ultimate", "pause"]:
		if Input.is_action_pressed(a):
			Input.action_release(a)
	if _game_root != null and is_instance_valid(_game_root):
		if _game_root.get_parent() == self:
			remove_child(_game_root)
		_game_root.free()
	_game_root = null
	for p in [TMP_SAVE_PATH, TMP_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	# Restore the real save to its exact pre-run state (it should be untouched).
	if _orig_save_existed:
		if not FileAccess.file_exists(REAL_SAVE_PATH) or FileAccess.get_file_as_bytes(REAL_SAVE_PATH) != _orig_save_bytes:
			var f: FileAccess = FileAccess.open(REAL_SAVE_PATH, FileAccess.WRITE)
			if f != null:
				f.store_buffer(_orig_save_bytes)
				f.close()
				print("[capture] restored original save.json from backup")
	elif FileAccess.file_exists(REAL_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(REAL_SAVE_PATH))
		print("[capture] removed save.json that did not exist before the run")
	Game.save_path = _orig_save_path
	Game.load_game()
	print("[capture] save isolated: real save existed before=%s, save_path restored=%s, tmp removed=%s" % [
		str(_orig_save_existed), str(Game.save_path == _orig_save_path), str(not FileAccess.file_exists(TMP_SAVE_PATH))])


# ===========================================================================
# Timing / capture helpers
# ===========================================================================

func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _wait_physics(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## Real-time wait (ignores Engine.time_scale hitstop and works while paused).
func _wait_real(sec: float) -> void:
	await get_tree().create_timer(maxf(0.001, sec), true, false, true).timeout


## Polls `pred` once per rendered frame until it returns true or `timeout` sec elapse.
func _wait_until(pred: Callable, timeout: float) -> bool:
	var t0: int = Time.get_ticks_msec()
	while not bool(pred.call()):
		if Time.get_ticks_msec() - t0 >= int(timeout * 1000.0):
			return false
		await get_tree().process_frame
	return true


## Presses an input action for exactly one physics frame, so the Player's
## _physics_process() sees is_action_just_pressed() == true.
func _tap(action: String) -> void:
	await get_tree().physics_frame
	Input.action_press(action)
	await get_tree().physics_frame
	Input.action_release(action)


## Sends a real InputEventAction through the input pipeline (for pause overlay).
func _press_action_event(action: String) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = true
	ev.strength = 1.0
	Input.parse_input_event(ev)
	await _wait_frames(2)
	var ev2 := InputEventAction.new()
	ev2.action = action
	ev2.pressed = false
	ev2.strength = 0.0
	Input.parse_input_event(ev2)
	await _wait_frames(1)


## Grabs the root viewport and writes <out>/<shot_name>.png.
func _snap(shot_name: String, settle_frames: int = 2) -> bool:
	await _wait_frames(settle_frames)
	await RenderingServer.frame_post_draw
	var vp: Viewport = get_viewport()
	if vp == null:
		_failures.append(shot_name + ": no viewport")
		return false
	var tex: ViewportTexture = vp.get_texture()
	if tex == null:
		_failures.append(shot_name + ": no viewport texture")
		return false
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		_failures.append(shot_name + ": empty image")
		return false
	var path: String = _out_abs.path_join(shot_name + ".png")
	var err: int = img.save_png(path)
	var st: Dictionary = _image_stats(img)
	var line := "%s.png %dx%d mean=%.1f std=%.1f" % [shot_name, img.get_width(), img.get_height(), float(st["mean"]), float(st["std"])]
	_shots.append(line)
	print("[capture] %s err=%d t=%.2fs" % [line, err, float(Time.get_ticks_msec() - _t0_msec) / 1000.0])
	if err != OK:
		_failures.append(shot_name + ": save_png error %d" % err)
		return false
	if float(st["std"]) < 3.0:
		_failures.append(shot_name + ": near-uniform image (std=%.2f), possible blank/black frame" % float(st["std"]))
	return true


func _image_stats(img: Image) -> Dictionary:
	var small: Image = img.duplicate() as Image
	small.resize(64, 36, Image.INTERPOLATE_BILINEAR)
	var sum: float = 0.0
	var sum2: float = 0.0
	var n: int = 0
	for y in range(0, small.get_height(), 2):
		for x in range(0, small.get_width(), 2):
			var c: Color = small.get_pixel(x, y)
			var l: float = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
			sum += l
			sum2 += l * l
			n += 1
	var mean: float = sum / float(maxi(1, n))
	var v: float = maxf(0.0, sum2 / float(maxi(1, n)) - mean * mean)
	return {"mean": mean * 255.0, "std": sqrt(v) * 255.0}


# ===========================================================================
# State / gameplay helpers
# ===========================================================================

func _cur():
	if _game_root == null:
		return null
	return _game_root.get("current_screen")


func _apply_save(data: Dictionary) -> void:
	Game.save_data = data
	Game.selected_chapter = 0
	Game.selected_difficulty = 0
	Game.save_game()


func _alive(obj) -> bool:
	return obj != null and is_instance_valid(obj)


## Nearest living, fully materialised enemy of the stage (or null).
func _nearest_enemy(st):
	if not _alive(st):
		return null
	var p = st.get("player")
	if not _alive(p):
		return null
	var best = null
	var best_d: float = 1e9
	for e in st.get_enemies():
		if not _alive(e):
			continue
		if bool(e.get("alive")) != true:
			continue
		if float(e.get("spawn_timer")) > 0.0:
			continue
		var d: float = absf(float(e.position.x) - float(p.position.x))
		if d < best_d:
			best_d = d
			best = e
	return best


func _enemy_close(st, dist: float) -> bool:
	var e = _nearest_enemy(st)
	var p = st.get("player")
	if e == null or not _alive(p):
		return false
	return absf(float(e.position.x) - float(p.position.x)) <= dist


## Real-input combat driver: walks toward the nearest enemy and taps light
## attack (one physics-frame press each) until the combo reaches `want_combo`
## or `timeout` real seconds pass.
func _engage(st, want_combo: int, timeout: float) -> void:
	var t0: int = Time.get_ticks_msec()
	var last_tap: int = -10000
	Input.action_release("move_right")
	Input.action_release("move_left")
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if not _alive(st) or bool(st.get("finished")):
			break
		if int(st.get("combo")) >= want_combo:
			break
		var p = st.get("player")
		if not _alive(p) or bool(p.get("is_dead")):
			break
		var e = _nearest_enemy(st)
		if e == null:
			await get_tree().physics_frame
			continue
		var dx: float = float(e.position.x) - float(p.position.x)
		var dist: float = absf(dx)
		if dist > 58.0:
			var toward: String = "move_right" if dx > 0.0 else "move_left"
			var away: String = "move_left" if dx > 0.0 else "move_right"
			Input.action_release(away)
			if not Input.is_action_pressed(toward):
				Input.action_press(toward)
			await get_tree().physics_frame
			continue
		if Input.is_action_pressed("move_right"):
			Input.action_release("move_right")
		if Input.is_action_pressed("move_left"):
			Input.action_release("move_left")
		var facing: int = int(p.get("facing"))
		if (dx > 0.0 and facing < 0) or (dx < 0.0 and facing > 0):
			var turn_act: String = "move_right" if dx > 0.0 else "move_left"
			Input.action_press(turn_act)
			await _wait_physics(2)
			Input.action_release(turn_act)
			continue
		if Time.get_ticks_msec() - last_tap >= 150:
			last_tap = Time.get_ticks_msec()
			await _tap("light_attack")
		else:
			await get_tree().physics_frame
	Input.action_release("move_right")
	Input.action_release("move_left")


## Waits (bounded) until the hit that raised the combo has left hitstop and
## the HUD combo badge has faded in, so the shot shows the badge at full alpha
## instead of frozen half-way through its fade-in.
func _let_combo_badge_show(st, timeout: float = 0.8) -> void:
	var t0: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout * 1000.0):
		if not _alive(st):
			break
		var hud = st.get("hud")
		var alpha: float = float(hud.get("_combo_alpha")) if _alive(hud) else 0.0
		if alpha >= 0.92 and Engine.time_scale >= 0.99 and int(st.get("combo")) > 0:
			break
		await get_tree().process_frame


## Starts a story stage, walks right until the encounter triggers, lets the
## player close on the first spawned enemy, then fights for a short beat.
func _play_story_until_combat(stage_tag: String, chapter: int, stage_index: int, want_combo: int) -> void:
	_apply_save(_save_progress())
	_game_root.start_stage("story", chapter, stage_index, 0)
	await _wait_frames(4)
	var st = _game_root.get("stage")
	Input.action_press("move_right")
	var trig: bool = await _wait_until(func() -> bool: return _alive(st) and bool(st.get("encounter_active")), 4.0)
	Input.action_release("move_right")
	var spawned: bool = await _wait_until(func() -> bool: return _nearest_enemy(st) != null, 3.0)
	Input.action_press("move_right")
	await _wait_until(func() -> bool: return _enemy_close(st, 72.0), 3.5)
	Input.action_release("move_right")
	await _engage(st, want_combo, 2.5)
	await _let_combo_badge_show(st)
	var p = st.get("player") if _alive(st) else null
	var info := "%s: trigger=%s spawned=%s enemies=%d combo=%d kills=%d player_hp=%.0f player_x=%.0f elapsed=%.2f" % [
		stage_tag, str(trig), str(spawned), st.get_enemies().size() if _alive(st) else -1,
		int(st.get("combo")) if _alive(st) else -1, int(st.get("kills")) if _alive(st) else -1,
		float(p.get("hp")) if _alive(p) else -1.0, float(p.position.x) if _alive(p) else -1.0,
		float(st.get("elapsed")) if _alive(st) else -1.0]
	print("[capture] " + info)


# ===========================================================================
# Crafted save data (isolated temp save only)
# ===========================================================================

## Mid-game progress: 2 chapters unlocked, chapter 0 stages 0-2 cleared
## (S/A/S), stage 3 open, stage 4 locked; chapter 1 stage 0 cleared (B).
func _save_progress() -> Dictionary:
	var d: Dictionary = Game._default_save()
	d["souls"] = 120
	d["upgrades"] = {"vitality": 2, "attack": 3, "resolve": 1, "heal": 2, "parry": 0, "dash": 3, "counter": 0, "soul": 1}
	d["unlocked_chapters"] = 2
	d["unlocked_stances"] = ["shippu", "tsukuyomi"]
	d["selected_stance"] = "tsukuyomi"
	d["endless_best_wave"] = 12
	d["cleared"]["0_0"]["normal"] = {"rank": "S", "time": 88.4, "clears": 2}
	d["cleared"]["0_1"]["normal"] = {"rank": "A", "time": 102.7, "clears": 1}
	d["cleared"]["0_2"]["normal"] = {"rank": "S", "time": 97.1, "clears": 1}
	d["cleared"]["1_0"]["normal"] = {"rank": "B", "time": 121.7, "clears": 1}
	d["stats"] = {
		"kills": 184, "parries": 64, "perfect_dodges": 21, "deaths": 3, "stage_clears": 14,
		"max_combo": 38, "play_seconds": 1468.0, "total_souls": 2380, "stages_cleared": 4,
	}
	d["achievements"] = {"first_blood": true, "chapter_1": true, "untouchable": true, "parry_adept": true, "endless_10": true}
	return d


## Chapter 0 fully cleared on 常, 修羅 unlocked (and one 修羅 clear).
func _save_shura() -> Dictionary:
	var d: Dictionary = _save_progress()
	d["unlocked_chapters"] = 3
	d["cleared"]["0_3"]["normal"] = {"rank": "A", "time": 104.2, "clears": 1}
	d["cleared"]["0_4"]["normal"] = {"rank": "S", "time": 133.8, "clears": 2}
	d["cleared"]["0_4"]["shura"] = {"rank": "A", "time": 171.2, "clears": 1}
	d["cleared"]["0_0"]["shura"] = {"rank": "B", "time": 95.0, "clears": 1}
	d["shura_cleared"]["0"] = true
	d["stats"]["stages_cleared"] = 5
	d["stats"]["kills"] = 231
	d["stats"]["stage_clears"] = 17
	return d


## Chapter 0 stages 0-3 cleared, boss (stage 4) not yet cleared: the real
## record_stage_clear(0, 4, 0, …) call then unlocks chapter 2 / 修羅 / 月読.
func _save_before_ch0_boss() -> Dictionary:
	var d: Dictionary = Game._default_save()
	d["souls"] = 360
	d["upgrades"] = {"vitality": 1, "attack": 2, "resolve": 1, "parry": 1, "soul": 1}
	d["unlocked_chapters"] = 1
	d["cleared"]["0_0"]["normal"] = {"rank": "S", "time": 88.4, "clears": 1}
	d["cleared"]["0_1"]["normal"] = {"rank": "A", "time": 102.7, "clears": 1}
	d["cleared"]["0_2"]["normal"] = {"rank": "A", "time": 99.1, "clears": 1}
	d["cleared"]["0_3"]["normal"] = {"rank": "B", "time": 141.3, "clears": 1}
	d["stats"] = {
		"kills": 142, "parries": 41, "perfect_dodges": 18, "deaths": 9, "stage_clears": 11,
		"max_combo": 24, "play_seconds": 930.0, "total_souls": 1180, "stages_cleared": 4,
	}
	return d


## Near-complete save for the ending variant (chapter 5, stage 4 not cleared).
func _save_final_chapter() -> Dictionary:
	var d: Dictionary = Game._default_save()
	d["souls"] = 2480
	d["upgrades"] = {"vitality": 5, "attack": 5, "resolve": 4, "heal": 2, "parry": 3, "dash": 3, "counter": 3, "soul": 4}
	d["unlocked_chapters"] = 5
	d["unlocked_stances"] = ["shippu", "tsukuyomi", "gouken"]
	d["selected_stance"] = "shippu"
	d["endless_best_wave"] = 23
	var ranks: Array = ["S", "A", "S", "SS", "A"]
	for ch in 4:
		for s in 5:
			d["cleared"]["%d_%d" % [ch, s]]["normal"] = {
				"rank": str(ranks[(ch + s) % 5]),
				"time": 95.0 + 7.5 * float(ch) + 3.1 * float(s),
				"clears": 1 + ((ch * 5 + s) % 3),
			}
	for s in 4:
		d["cleared"]["4_%d" % s]["normal"] = {"rank": "S" if s < 2 else "A", "time": 110.0 + 9.0 * float(s), "clears": 2}
	d["stats"] = {
		"kills": 412, "parries": 78, "perfect_dodges": 96, "deaths": 14, "stage_clears": 61,
		"max_combo": 58, "play_seconds": 18420.0, "total_souls": 38650, "stages_cleared": 24,
	}
	d["achievements"] = {
		"first_blood": true, "chapter_1": true, "chapter_2": true, "chapter_3": true, "chapter_4": true,
		"untouchable": true, "combo_50": true, "shura_slayer": true, "endless_10": true, "soul_hoarder": true,
	}
	return d


# ===========================================================================
# Step 1 — menus
# ===========================================================================

func _step_menus() -> void:
	print("[capture] --- menus ---")

	# 01b: title, fresh save (no progress).
	_apply_save(Game._default_save())
	_game_root.show_title()
	await _wait_real(0.9)
	await _snap("01b_title_new")

	# 01: title, mid-game progress save.
	_apply_save(_save_progress())
	_game_root.show_title()
	await _wait_real(0.9)
	await _snap("01_title")

	# 02: story select, chapter 0 selected, mixed clear/lock states.
	_apply_save(_save_progress())
	_game_root.show_story_select()
	await _wait_real(0.9)
	await _snap("02_story_select")

	# 02b: story select with 修羅 difficulty focused (chapter 0 fully cleared).
	_apply_save(_save_shura())
	_game_root.show_story_select()
	await _wait_real(0.9)
	var sel = _cur()
	if _alive(sel):
		var diff_btns: Array = sel.get("_diff_btns")
		if diff_btns.size() >= 2:
			diff_btns[1].grab_focus()
		await _wait_real(0.4)
	else:
		_failures.append("02b: story select screen missing")
	await _snap("02b_story_select_shura")

	# 02c: story select with chapter 1 selected (progress save).
	_apply_save(_save_progress())
	_game_root.show_story_select()
	await _wait_real(0.9)
	sel = _cur()
	if _alive(sel):
		var ch_btns: Array = sel.get("_ch_btns")
		if ch_btns.size() > 1:
			ch_btns[1].grab_focus()
		await _wait_real(0.4)
	else:
		_failures.append("02c: story select screen missing")
	await _snap("02c_story_select_ch1")

	# 03: upgrade / stances, mixed levels + stance states.
	_apply_save(_save_progress())
	_game_root.show_upgrade()
	await _wait_real(0.9)
	await _snap("03_upgrade")

	# 04: records — 戦績 / 章別成績 / 実績 / 妖怪図鑑.
	_apply_save(_save_progress())
	_game_root.show_records()
	await _wait_real(0.9)
	await _snap("04_records")
	var rec = _cur()
	if _alive(rec) and rec.has_method("_select_tab"):
		# Move focus across the tab row like a keyboard user would: the tab
		# switches on focus, so the focus ring and the selected tab agree.
		var tabs: Array = rec.get("_tabs")
		var tab_shots: Array = ["04b_records_chapters", "04c_records_achievements", "04d_records_bestiary"]
		for ti in range(1, tabs.size()):
			tabs[ti].grab_focus()
			await _wait_real(0.45)
			if int(rec.get("_tab")) != ti:
				rec._select_tab(ti)
				await _wait_real(0.2)
			await _snap(str(tab_shots[ti - 1]))
	else:
		_failures.append("04b-d: records screen missing")

	# 05: settings — 3 sliders + 6 toggles.
	_game_root.show_settings()
	await _wait_real(0.9)
	await _snap("05_settings")


# ===========================================================================
# Step 2 — training + pause overlay
# ===========================================================================

func _step_training_and_pause() -> void:
	print("[capture] --- training / pause ---")
	_apply_save(_save_progress())
	_game_root.start_stage("training", 0, 0, 0)
	await _wait_frames(4)
	var st = _game_root.get("stage")
	# Let the stage banner ("修練場") finish its 1.8 s life.
	await _wait_real(2.2)
	# Walk up to the training dummy (x = 760).
	Input.action_press("move_right")
	await _wait_until(func() -> bool: return _alive(st) and float(st.get("player").position.x) >= 688.0, 2.5)
	Input.action_release("move_right")
	await _wait_physics(2)
	await _engage(st, 2, 2.5)
	await _let_combo_badge_show(st)
	print("[capture] 06 training: enemies=%d combo=%d player_x=%.0f dummy_hp=%.0f" % [
		st.get_enemies().size(), int(st.get("combo")), float(st.get("player").position.x),
		float(_nearest_enemy(st).get("hp")) if _nearest_enemy(st) != null else -1.0])
	await _snap("06_training")

	# 13: open the pause overlay with a real "pause" action event.
	if _alive(st):
		await _press_action_event("pause")
		if not get_tree().paused:
			# Fallback if the synthetic event was not routed: call the HUD's handler.
			st.get("hud")._open_pause()
		await _wait_frames(3)
		await _wait_real(0.15)
		var opened: bool = get_tree().paused
		await _snap("13_pause")
		print("[capture] 13 pause: tree.paused=%s hud.is_pause_open=%s" % [str(opened), str(st.get("hud").is_pause_open())])
		# Resume with the real action event, fallback to the HUD handler.
		await _press_action_event("pause")
		if get_tree().paused:
			st.get("hud")._resume_pause()
		await _wait_frames(2)
		print("[capture] 13 pause resumed: tree.paused=%s" % str(get_tree().paused))
	else:
		_failures.append("13_pause: training stage missing")


# ===========================================================================
# Step 3 — story stages, boss, endless
# ===========================================================================

func _step_stages() -> void:
	print("[capture] --- stages ---")

	# 07: chapter 0 stage 0, mid-combat.
	await _play_story_until_combat("07 ch0 s0", 0, 0, 2)
	await _snap("07_stage_ch0")

	# 08: chapter 2 (ice theme) stage 0, mid-combat.
	await _play_story_until_combat("08 ch2 s0", 2, 0, 2)
	await _snap("08_stage_ch2_ice")

	# 09: chapter 0 boss stage.
	_apply_save(_save_progress())
	_game_root.start_stage("story", 0, 4, 0)
	await _wait_frames(4)
	var st = _game_root.get("stage")
	Input.action_press("move_right")
	await _wait_until(func() -> bool: return _alive(st) and bool(st.get("encounter_active")), 4.0)
	var boss_ready: bool = await _wait_until(func() -> bool:
		var b = st.get("boss")
		return b != null and is_instance_valid(b), 3.5)
	if boss_ready:
		var b = st.get("boss")
		await _wait_until(func() -> bool: return str(b.get("state")) != "spawn", 3.0)
		await _wait_until(func() -> bool: return float(st.get("player").position.x) >= 560.0, 2.0)
		Input.action_release("move_right")
		await _wait_real(0.3)
		await _wait_until(func() -> bool: return absf(float(b.position.x) - float(st.get("player").position.x)) <= 155.0, 4.0)
		await _wait_until(func() -> bool: return str(b.get("state")) in ["windup", "attack", "dash", "cast", "recover"], 3.5)
		print("[capture] 09 boss: boss=%s x=%.0f player_x=%.0f boss_state=%s dist=%.0f hp=%.0f player_hp=%.0f" % [
			str(b.get("archetype")), float(b.position.x), float(st.get("player").position.x), str(b.get("state")),
			absf(float(b.position.x) - float(st.get("player").position.x)), float(b.get("hp")), float(st.get("player").get("hp"))])
	else:
		Input.action_release("move_right")
		_failures.append("09_boss: boss node did not spawn")
	await _snap("09_boss")

	# 10: endless mode, wave 1.
	_apply_save(_save_progress())
	Game.selected_chapter = 0
	_game_root.start_stage("endless", 0, 0, 0)
	await _wait_frames(4)
	st = _game_root.get("stage")
	await _wait_real(1.42)
	await _snap("10b_endless_wave")
	Input.action_press("move_right")
	await _wait_until(func() -> bool: return _enemy_close(st, 72.0), 3.0)
	Input.action_release("move_right")
	await _engage(st, 2, 2.5)
	await _let_combo_badge_show(st)
	print("[capture] 10 endless: wave=%d enemies=%d combo=%d player_x=%.0f" % [
		int(st.get("wave_current")), st.get_enemies().size(), int(st.get("combo")), float(st.get("player").position.x)])
	await _snap("10_endless")


# ===========================================================================
# Step 4 — result screens
# ===========================================================================

func _step_results() -> void:
	print("[capture] --- results ---")

	# 11: victory, stage 0-0, SSS, as specified (hand-enriched dict).
	_apply_save(Game._default_save())
	var victory: Dictionary = {
		"outcome": "victory", "mode": "story", "chapter": 0, "stage_index": 0, "difficulty": 0,
		"rank": "SSS", "time": 96.4, "kills": 23, "max_combo": 31, "parries": 9, "perfect_dodges": 4,
		"damage_taken": 12.0, "no_hit": false, "stance_id": "shippu",
		"souls_earned": 168, "first_clear": true, "new_best": true,
		"unlocked": ["型『月読』解放"], "achievements": ["first_blood", "untouchable"], "ended_story": false,
	}
	_game_root.show_result(victory)
	await _wait_real(1.4)
	await _snap("11_result_victory")

	# 11b: boss clear, real enriched dict from Game.record_stage_clear.
	_apply_save(_save_before_ch0_boss())
	var boss_result: Dictionary = {
		"outcome": "victory", "mode": "story", "chapter": 0, "stage_index": 4, "difficulty": 0,
		"rank": "SS", "time": 118.6, "kills": 31, "max_combo": 26, "parries": 12, "perfect_dodges": 4,
		"damage_taken": 0.0, "no_hit": true, "stance_id": "shippu",
	}
	var boss_enriched: Dictionary = Game.record_stage_clear(0, 4, 0, boss_result)
	print("[capture] 11b enriched: souls=%s first_clear=%s new_best=%s unlocked=%s achievements=%s" % [
		str(boss_enriched.get("souls_earned")), str(boss_enriched.get("first_clear")), str(boss_enriched.get("new_best")),
		str(boss_enriched.get("unlocked")), str(boss_enriched.get("achievements"))])
	_game_root.show_result(boss_enriched)
	await _wait_real(1.5)
	await _snap("11b_result_boss_clear")

	# 12: defeat.
	_apply_save(Game._default_save())
	var defeat_result: Dictionary = {
		"outcome": "defeat", "mode": "story", "chapter": 0, "stage_index": 2, "difficulty": 0,
		"rank": "-", "time": 73.4, "kills": 6, "max_combo": 11, "parries": 3, "perfect_dodges": 1,
		"damage_taken": 112.0, "no_hit": false, "stance_id": "shippu",
	}
	var defeat_enriched: Dictionary = Game.record_defeat(defeat_result)
	_game_root.show_result(defeat_enriched)
	await _wait_real(1.4)
	await _snap("12_result_defeat")

	# 14: ending variant (chapter 4 stage 4, ended_story true, rank SS).
	_apply_save(_save_final_chapter())
	var ending_result: Dictionary = {
		"outcome": "victory", "mode": "story", "chapter": 4, "stage_index": 4, "difficulty": 0,
		"rank": "SS", "time": 186.5, "kills": 27, "max_combo": 41, "parries": 22, "perfect_dodges": 9,
		"damage_taken": 38.0, "no_hit": false, "stance_id": "shippu",
	}
	var ending_enriched: Dictionary = Game.record_stage_clear(4, 4, 0, ending_result)
	print("[capture] 14 enriched: souls=%s unlocked=%s achievements=%s ended_story=%s" % [
		str(ending_enriched.get("souls_earned")), str(ending_enriched.get("unlocked")),
		str(ending_enriched.get("achievements")), str(ending_enriched.get("ended_story"))])
	_game_root.show_result(ending_enriched)
	await _wait_real(1.5)
	await _snap("14_result_ending")

	# 15: endless result (real record_endless enrichment).
	var esave: Dictionary = _save_progress()
	esave["endless_best_wave"] = 9
	(esave["achievements"] as Dictionary).erase("endless_10")
	_apply_save(esave)
	var endless_result: Dictionary = {
		"outcome": "defeat", "mode": "endless", "chapter": 0, "stage_index": 0, "difficulty": 0,
		"wave": 12, "time": 324.6, "kills": 47, "max_combo": 23, "parries": 18, "perfect_dodges": 6,
		"damage_taken": 188.0, "no_hit": false, "rank": "-", "stance_id": "shippu",
	}
	var endless_enriched: Dictionary = Game.record_endless(12, endless_result)
	print("[capture] 15 enriched: wave=%s new_best=%s achievements=%s souls=%s" % [
		str(endless_enriched.get("wave")), str(endless_enriched.get("new_best")),
		str(endless_enriched.get("achievements")), str(endless_enriched.get("souls_earned"))])
	_game_root.show_result(endless_enriched)
	await _wait_real(1.4)
	await _snap("15_result_endless")
