extends Node
## Automated regression suite for 刃響 — BLADE ECHO (V2). QA lane, tests/** only.
##
## Run command (from any directory):
##   & "E:\Download\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe" --headless --fixed-fps 60 --path "E:\OpenCode\workspace\2026-12-15_blade-echo" res://tests/test_runner.tscn
##
## The suite also works without `--fixed-fps 60` (tests wait in physics frames and
## use generous frame tolerances), but `--fixed-fps 60` makes it faster.
##
## Output format:
##   PASS <name>
##   FAIL <name>: <detail>
##   ...
##   TOTAL <n>
##   PASSED <n>
##   FAILED <n>
## Exit code: 0 when FAILED == 0, otherwise 1.
##
## Save isolation: any existing user://save.json is backed up in memory, Game.save_path
## is redirected to user://tmp_test_save.json, the temp save is removed before and
## after the run, and the original save_path / save file / in-memory save are restored
## at the end (also when tests fail). Temp save files are never left behind.

const TestCase = preload("res://tests/lib/test_case.gd")

const SUITES := [
	"res://tests/suites/test_project_config.gd",
	"res://tests/suites/test_data.gd",
	"res://tests/suites/test_game_save.gd",
	"res://tests/suites/test_combat.gd",
	"res://tests/suites/test_stage_flow.gd",
	"res://tests/suites/test_ui_audio_greybox.gd",
]

const SAVE_PATH := "user://save.json"
const TMP_SAVE_PATH := "user://tmp_test_save.json"


var _had_orig_save: bool = false
var _orig_save_bytes: PackedByteArray = PackedByteArray()
var _orig_read_ok: bool = false


func _ready() -> void:
	await _run_all()


func _run_all() -> void:
	_backup_and_isolate_save()
	var t = TestCase.new(get_tree())
	t.host = self
	var t0: int = Time.get_ticks_msec()

	for path in SUITES:
		var scr = null
		if ResourceLoader.exists(path):
			scr = load(path)
		t.begin_suite(str(path).get_file().get_basename())
		if scr == null or not (scr is Script):
			t.fail("suite.%s.loaded" % str(path).get_file(), "could not load suite script: %s" % path)
			continue
		var suite = (scr as Script).new()
		await suite.run(t)

	var elapsed_ms: int = Time.get_ticks_msec() - t0

	# Safety sweep: free anything a suite forgot to free, and normalise the runtime.
	for c in get_children():
		if is_instance_valid(c):
			c.queue_free()
	for i in 4:
		await get_tree().process_frame
	t.cleanup_runtime()
	_restore_save()

	if t.failed > 0:
		print("# --- failure summary ---")
		for fl in t.failures:
			print("# FAIL %s: %s" % [str(fl["name"]), str(fl["detail"])])
	print("TOTAL %d" % t.total)
	print("PASSED %d" % t.passed)
	print("FAILED %d" % t.failed)
	print("ELAPSED_MS %d" % elapsed_ms)
	get_tree().quit(0 if t.failed == 0 else 1)


# ---------------------------------------------------------------------------
# Save isolation
# ---------------------------------------------------------------------------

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
	Engine.time_scale = 1.0
	get_tree().paused = false
	_t_release_actions()


func _restore_save() -> void:
	_t_release_actions()
	Engine.time_scale = 1.0
	get_tree().paused = false
	# Remove the temporary save files created by the tests.
	for p in [TMP_SAVE_PATH, TMP_SAVE_PATH + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	Game.save_path = SAVE_PATH
	# Original save file: restore bytes if we read them, otherwise make sure the
	# untouched original state is kept (never delete a pre-existing save).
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


func _t_release_actions() -> void:
	for a in TestCase.GAME_ACTIONS:
		Input.action_release(a)
