extends Node
## GameRoot — screen router / flow controller of BLADE ECHO (contract 7.2, V2 §2).
## Attached to the root node of res://scenes/main.tscn. Owns exactly one
## current screen (menu Control, Stage, or ResultScreen) and routes between
## them, always leaving the scene tree unpaused and Engine.time_scale = 1.0.
##
## V2: every screen and the Stage are instantiated from their `.tscn` files
## (res://scenes/ui/*.tscn, res://scenes/stage.tscn). If a scene file is
## missing, the V1 script path is used as a fallback so isolated tests and
## partial checkouts keep working.

const _DEFAULT_SCENES := {
	"title": "res://scenes/ui/title_screen.tscn",
	"story_select": "res://scenes/ui/story_select_screen.tscn",
	"upgrade": "res://scenes/ui/upgrade_screen.tscn",
	"records": "res://scenes/ui/records_screen.tscn",
	"settings": "res://scenes/ui/settings_screen.tscn",
	"result": "res://scenes/ui/result_screen.tscn",
	"stage": "res://scenes/stage.tscn",
}
const _DEFAULT_SCRIPTS := {
	"title": "res://scripts/ui/title_screen.gd",
	"story_select": "res://scripts/ui/story_select_screen.gd",
	"upgrade": "res://scripts/ui/upgrade_screen.gd",
	"records": "res://scripts/ui/records_screen.gd",
	"settings": "res://scripts/ui/settings_screen.gd",
	"result": "res://scripts/ui/result_screen.gd",
	"stage": "res://scripts/game/stage.gd",
}
## Private: overridable scene/script locations (defaults are the contract paths).
## A test may point `_paths["title"]` at a `.tscn` or a `.gd` file.
var _paths: Dictionary = _DEFAULT_SCENES.duplicate()
var _scripts: Dictionary = _DEFAULT_SCRIPTS.duplicate()

# Public state (contract 7.2).
var current_screen: Node = null
var stage: Node = null
var last_stage_config: Dictionary = {"mode": "story", "chapter": 0, "stage_index": 0, "difficulty": 0}
var result_context: Dictionary = {}
var last_endless_start_wave: int = 1

var _last_result: Dictionary = {}

# Convenience aliases (read-only).
var _current: Node:
	get:
		return current_screen

var _last_stage_config: Dictionary:
	get:
		return last_stage_config


func _ready() -> void:
	_reset_runtime_state()
	show_title()


## Leaves the tree running at normal speed (hitstop can never leak across screens).
func _reset_runtime_state() -> void:
	Engine.time_scale = 1.0
	if get_tree() != null:
		get_tree().paused = false


# ---------------------------------------------------------------------------
# Menu screens
# ---------------------------------------------------------------------------

func show_title() -> void:
	_open_screen("title", "bgm_title")


func show_story_select() -> void:
	_open_screen("story_select", "bgm_dojo")


func show_upgrade() -> void:
	_open_screen("upgrade", "bgm_dojo")


func show_records() -> void:
	_open_screen("records", "bgm_dojo")


func show_settings() -> void:
	_open_screen("settings", "bgm_dojo")


# ---------------------------------------------------------------------------
# Stage lifecycle
# ---------------------------------------------------------------------------

func start_stage(mode: String = "story", chapter: int = 0, stage_index: int = 0, difficulty: int = 0) -> void:
	_clear_current()
	last_stage_config = {"mode": mode, "chapter": chapter, "stage_index": stage_index, "difficulty": difficulty}
	var g = _game()
	if mode == "story" and g != null:
		g.set("selected_chapter", clampi(chapter, 0, 4))
		g.set("selected_difficulty", clampi(difficulty, 0, 1))
	var st := _instantiate_key("stage")
	if st == null:
		push_error("GameRoot: could not create Stage (%s)" % str(_paths.get("stage", "")))
		return
	# Stage fields must be assigned BEFORE add_child() (contract 6.6 / V2 §2).
	st.set("root", self)
	st.set("mode", mode)
	st.set("chapter", chapter)
	st.set("stage_index", stage_index)
	st.set("difficulty", difficulty)
	if mode == "endless":
		st.set("endless_start_wave", maxi(1, last_endless_start_wave))
	if st.has_signal("stage_finished"):
		st.connect("stage_finished", Callable(self, "_on_stage_finished"))
	add_child(st)
	stage = st
	current_screen = st


func retry_stage() -> void:
	var cfg: Dictionary = last_stage_config
	start_stage(
		str(cfg.get("mode", "story")),
		int(cfg.get("chapter", 0)),
		int(cfg.get("stage_index", 0)),
		int(cfg.get("difficulty", 0))
	)


func next_stage() -> void:
	var ctx: Dictionary = result_context
	if ctx.is_empty():
		show_story_select()
		return
	var mode := str(ctx.get("mode", "story"))
	if mode == "endless":
		retry_stage()
		return
	if mode == "training":
		show_title()
		return
	if mode != "story":
		show_story_select()
		return
	# next_stage only advances after a story victory.
	if ctx.has("outcome") and str(ctx.get("outcome", "")) != "victory":
		show_story_select()
		return
	var chapter := int(ctx.get("chapter", 0))
	var stage_index := int(ctx.get("stage_index", 0))
	var difficulty := int(ctx.get("difficulty", 0))
	var g = _game()
	if g == null:
		show_story_select()
		return
	if stage_index < 4:
		var next_idx := stage_index + 1
		var unlocked: bool = bool(g.call("is_stage_unlocked", chapter, next_idx))
		if unlocked and (difficulty == 0 or bool(g.call("is_shura_unlocked", chapter))):
			start_stage("story", chapter, next_idx, difficulty)
		else:
			show_story_select()
		return
	if chapter < 4:
		var next_ch := chapter + 1
		if bool(g.call("is_chapter_unlocked", next_ch)) and (difficulty == 0 or bool(g.call("is_shura_unlocked", next_ch))):
			start_stage("story", next_ch, 0, difficulty)
		else:
			show_story_select()
		return
	# Chapter 4, stage 4 finished: the story has ended.
	show_story_select()


func _on_stage_finished(result: Dictionary) -> void:
	_reset_runtime_state()
	if result == null:
		show_title()
		return
	var mode := str(result.get("mode", "story"))
	var outcome := str(result.get("outcome", "defeat"))
	result_context = {
		"mode": mode,
		"chapter": int(result.get("chapter", last_stage_config.get("chapter", 0))),
		"stage_index": int(result.get("stage_index", last_stage_config.get("stage_index", 0))),
		"difficulty": int(result.get("difficulty", last_stage_config.get("difficulty", 0))),
		"outcome": outcome,
	}
	var g = _game()
	# Training results are never recorded, and abandon returns straight to title.
	if outcome == "abandon" or mode == "training":
		if g != null:
			g.call("save_game")
		show_title()
		return
	if mode == "endless":
		if g == null:
			show_result(result)
			return
		var enriched_endless: Dictionary = g.call("record_endless", int(result.get("wave", 1)), result)
		show_result(enriched_endless)
		return
	if mode == "story":
		if g == null:
			show_result(result)
			return
		var enriched_story: Dictionary
		if outcome == "victory":
			enriched_story = g.call(
				"record_stage_clear",
				int(result.get("chapter", 0)),
				int(result.get("stage_index", 0)),
				int(result.get("difficulty", 0)),
				result
			)
		else:
			enriched_story = g.call("record_defeat", result)
		show_result(enriched_story)
		return
	show_title()


# ---------------------------------------------------------------------------
# Result screen
# ---------------------------------------------------------------------------

func show_result(result: Dictionary) -> void:
	_clear_current()
	_last_result = result.duplicate(true) if result != null else {}
	# Keep result_context usable for next_stage() even if show_result() is invoked directly.
	if _last_result.has("mode") or _last_result.has("chapter") or _last_result.has("stage_index"):
		result_context["mode"] = str(_last_result.get("mode", result_context.get("mode", "story")))
		result_context["chapter"] = int(_last_result.get("chapter", result_context.get("chapter", 0)))
		result_context["stage_index"] = int(_last_result.get("stage_index", result_context.get("stage_index", 0)))
		result_context["difficulty"] = int(_last_result.get("difficulty", result_context.get("difficulty", 0)))
		if _last_result.has("outcome"):
			result_context["outcome"] = str(_last_result.get("outcome", "victory"))
	var screen := _instantiate_key("result")
	if screen != null:
		screen.set("root", self)
		screen.set("result", _last_result)
		add_child(screen)
		current_screen = screen
	_play_music("bgm_result")


func get_last_result() -> Dictionary:
	return _last_result.duplicate(true)


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

func _open_screen(key: String, music: String) -> void:
	_clear_current()
	var screen := _instantiate_key(key)
	if screen != null:
		screen.set("root", self)
		add_child(screen)
		current_screen = screen
	if music != "":
		_play_music(music)


## Plays a music track through the Audio autoload (looked up by node path so
## the router stays usable in isolated tests where the autoload is absent).
func _play_music(track: String) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio != null and audio.has_method("play_music"):
		audio.play_music(track)


## Returns the Game autoload node (or null when unavailable, e.g. isolated tests).
func _game() -> Node:
	return get_node_or_null("/root/Game")


## Detach + queue_free the current screen/stage and leave the tree unpaused at
## normal time scale (hitstop can never leak across a transition; V2 §8).
func _clear_current() -> void:
	_reset_runtime_state()
	if current_screen != null and is_instance_valid(current_screen):
		if current_screen.get_parent() == self:
			remove_child(current_screen)
		current_screen.queue_free()
	current_screen = null
	stage = null
	# Sweep any stray children so two screens never coexist after a transition.
	for child in get_children():
		if not child.is_queued_for_deletion():
			remove_child(child)
			child.queue_free()


## Instantiates the screen/stage registered under `key`.
## Order: `_paths[key]` (scene or script override) -> contract scene -> script
## fallback (`_scripts[key]`, or the V1 script for the same key).
func _instantiate_key(key: String) -> Node:
	var primary := str(_paths.get(key, ""))
	var inst := _instantiate(primary)
	if inst != null:
		return inst
	var script_fallback := str(_scripts.get(key, _DEFAULT_SCRIPTS.get(key, "")))
	if script_fallback != "" and script_fallback != primary:
		inst = _instantiate(script_fallback)
		if inst != null:
			return inst
	return null


## Loads a `.tscn` (PackedScene.instantiate) or a legacy `.gd` script (Script.new).
func _instantiate(path: String) -> Node:
	if path == "":
		return null
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = load(path)
	if res == null:
		push_error("GameRoot: failed to load: %s" % path)
		return null
	var inst = null
	if res is PackedScene:
		inst = (res as PackedScene).instantiate()
	elif res is Script:
		inst = (res as Script).new()
	else:
		push_error("GameRoot: resource is neither a scene nor a script: %s" % path)
		return null
	if inst == null or not (inst is Node):
		push_error("GameRoot: resource did not create a Node: %s" % path)
		return null
	return inst as Node
