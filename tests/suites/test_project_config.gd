extends RefCounted
## Suite 1: project.godot config, autoloads, input map, physics layers, display.
## Covers CONTRACT_V2 §3 / V1 §1.1 and V1 §8 project checks.

const EXPECTED_LAYERS := [
	"player_body", "world", "enemy_body", "enemy_hurtbox", "player_hurtbox",
	"player_attack", "enemy_attack", "enemy_projectile", "player_projectile", "hazard_zone",
]
const GAMEPLAY_ACTIONS := [
	"move_left", "move_right", "jump", "light_attack", "heavy_attack",
	"parry", "dash", "heal", "ultimate", "pause", "restart",
]
const UI_ACTIONS := ["ui_accept", "ui_cancel", "ui_left", "ui_right", "ui_up", "ui_down"]


func run(t) -> void:
	t.begin_suite("project_config")

	# --- main scene / autoloads ---
	var main_path: String = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	t.eq(main_path, "res://scenes/main.tscn", "project.main_scene_path")
	t.check(ResourceLoader.exists(main_path), "project.main_scene_exists", "missing %s" % main_path)
	t.eq(str(ProjectSettings.get_setting("application/config/name", "")), "刃響 — BLADE ECHO", "project.title")
	t.eq(str(ProjectSettings.get_setting("application/config/version", "")), "1.0.0", "project.version")

	var al_game: String = str(ProjectSettings.get_setting("autoload/Game", ""))
	var al_audio: String = str(ProjectSettings.get_setting("autoload/Audio", ""))
	t.check(al_game.contains("res://scripts/core/game.gd") and al_game.begins_with("*"), "project.autoload_Game_registered", al_game)
	t.check(al_audio.contains("res://scripts/core/audio.gd") and al_audio.begins_with("*"), "project.autoload_Audio_registered", al_audio)
	var game_node = t.tree.root.get_node_or_null("Game")
	var audio_node = t.tree.root.get_node_or_null("Audio")
	t.check(game_node != null and game_node.has_method("set_setting") and game_node.has_method("reset_save"), "project.autoload_Game_runtime", "missing /root/Game")
	t.check(audio_node != null and audio_node.has_method("play_sfx") and audio_node.has_method("play_music"), "project.autoload_Audio_runtime", "missing /root/Audio")

	# --- main scene root type/script (instantiated but not added to the tree) ---
	if ResourceLoader.exists(main_path):
		var main_res = load(main_path)
		if main_res is PackedScene:
			var mi = (main_res as PackedScene).instantiate()
			t.check(mi is Node, "project.main_scene_root_is_node", "root is %s" % str(mi))
			if mi is Node:
				var scr = (mi as Node).get_script()
				t.check(scr != null and str(scr.resource_path) == "res://scripts/game/game_root.gd", "project.main_scene_root_script", str(scr.resource_path) if scr != null else "null")
				t.eq(str((mi as Node).name), "GameRoot", "project.main_scene_root_name")
				mi.free()
		else:
			t.fail("project.main_scene_is_packed_scene", "main.tscn did not load as PackedScene")

	# --- input map ---
	var missing_actions: Array = []
	var empty_events: Array = []
	for a in GAMEPLAY_ACTIONS:
		if not InputMap.has_action(a):
			missing_actions.append(a)
		elif InputMap.action_get_events(a).is_empty():
			empty_events.append(a)
	t.check(missing_actions.is_empty(), "input.gameplay_actions_present", "missing: %s" % str(missing_actions))
	t.check(empty_events.is_empty(), "input.gameplay_actions_have_events", "no events: %s" % str(empty_events))

	var missing_ui: Array = []
	for a in UI_ACTIONS:
		if not InputMap.has_action(a) or InputMap.action_get_events(a).is_empty():
			missing_ui.append(a)
	t.check(missing_ui.is_empty(), "input.ui_actions_present", "missing: %s" % str(missing_ui))

	# restart = R key + joypad button 4 (Back)
	var has_r_key := false
	var has_joy4 := false
	var bad_event := false
	var restart_events: Array = InputMap.action_get_events("restart") if InputMap.has_action("restart") else []
	for ev in restart_events:
		if ev is InputEventKey:
			var k := ev as InputEventKey
			if k.physical_keycode == KEY_R or k.keycode == KEY_R:
				has_r_key = true
			else:
				bad_event = true
		elif ev is InputEventJoypadButton:
			var j := ev as InputEventJoypadButton
			if j.button_index == JOY_BUTTON_BACK:
				has_joy4 = true
			else:
				bad_event = true
		else:
			bad_event = true
	t.check(has_r_key, "input.restart_key_R", "no R key binding")
	t.check(has_joy4 and JOY_BUTTON_BACK == 4, "input.restart_joy_button_4", "no JOY_BUTTON_BACK (4) binding")
	t.check(not bad_event, "input.restart_only_R_and_joy4", "unexpected extra restart binding")

	# key gameplay bindings (sanity: WASD/Space/J/K/L/Shift/R/Q/Esc)
	var expect_keys := {
		"move_left": KEY_A, "move_right": KEY_D, "jump": KEY_SPACE, "light_attack": KEY_J,
		"heavy_attack": KEY_K, "parry": KEY_L, "heal": KEY_R, "ultimate": KEY_Q, "pause": KEY_ESCAPE,
	}
	var key_mismatch: Array = []
	for a in expect_keys.keys():
		var want: int = expect_keys[a]
		var found := false
		if InputMap.has_action(a):
			for ev in InputMap.action_get_events(a):
				if ev is InputEventKey:
					var k2 := ev as InputEventKey
					if k2.physical_keycode == want or k2.keycode == want:
						found = true
						break
		if not found:
			key_mismatch.append(a)
	t.check(key_mismatch.is_empty(), "input.primary_key_bindings", "missing key for: %s" % str(key_mismatch))
	var dash_found := false
	for ev in InputMap.action_get_events("dash"):
		if ev is InputEventKey:
			var k3 := ev as InputEventKey
			if k3.physical_keycode == KEY_SHIFT or k3.physical_keycode == 4194325:
				dash_found = true
	t.check(dash_found, "input.dash_shift_binding", "dash is not bound to Shift")

	# --- physics layers ---
	var layer_mismatch: Array = []
	for i in 10:
		var key := "layer_names/2d_physics/layer_%d" % (i + 1)
		var got := str(ProjectSettings.get_setting(key, ""))
		if got != EXPECTED_LAYERS[i]:
			layer_mismatch.append("L%d expected '%s' got '%s'" % [i + 1, EXPECTED_LAYERS[i], got])
	t.check(layer_mismatch.is_empty(), "physics.layer_names_1_to_10_exact", "; ".join(layer_mismatch))

	# --- physics tick rate ---
	t.eq(int(ProjectSettings.get_setting("physics/common/physics_ticks_per_second", 0)), 60, "physics.ticks_per_second_setting_60")
	t.eq(Engine.physics_ticks_per_second, 60, "physics.ticks_per_second_runtime_60")

	# --- display / viewport ---
	t.eq(int(ProjectSettings.get_setting("display/window/size/viewport_width", 0)), 640, "display.viewport_width_640")
	t.eq(int(ProjectSettings.get_setting("display/window/size/viewport_height", 0)), 360, "display.viewport_height_360")
	t.eq(int(ProjectSettings.get_setting("display/window/size/window_width_override", 0)), 1280, "display.window_width_override_1280")
	t.eq(int(ProjectSettings.get_setting("display/window/size/window_height_override", 0)), 720, "display.window_height_override_720")
	t.eq(str(ProjectSettings.get_setting("display/window/stretch/mode", "")), "canvas_items", "display.stretch_canvas_items")
	t.eq(str(ProjectSettings.get_setting("display/window/stretch/aspect", "")), "keep", "display.stretch_keep")
	t.eq(int(ProjectSettings.get_setting("rendering/textures/canvas_textures/default_texture_filter", -1)), 0, "display.nearest_texture_filter")
	var vs: Vector2 = t.tree.root.get_visible_rect().size
	t.check(vs == Vector2(640, 360), "display.root_viewport_visible_640x360", "visible rect = %s" % str(vs))
