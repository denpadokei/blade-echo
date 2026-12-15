class_name Stage
extends Node2D
## Stage runtime for BLADE ECHO (contract section 6.6 + CONTRACT_V2 sections 2-7).
##
## GameRoot assigns root / mode / chapter / stage_index / difficulty (and
## endless_start_wave) BEFORE add_child(). This node then builds the parallax
## background, world floor & gates (including the physics Floor StaticBody2D),
## FXLayer, Player, Camera2D, HUD, and runs the story encounter manager, the
## endless wave loop and the training room.
## It is the hub for hitstop (Engine.time_scale), camera shake, screen flash,
## combo and spawning.
##
## V2 notes:
## - Player / Enemy / Boss / Projectile / Zone / HUD are instantiated from their
##   .tscn scenes (res://scenes/...).
## - Hitstop uses Engine.time_scale; `hitstop_active` is a deprecated
##   compatibility bool that is always false. Nothing skips updates for it.
## - on_player_parry / on_player_perfect_dodge / on_player_hit are bookkeeping
##   only. The Player owns all feedback for those events.

signal stage_finished(result: Dictionary)

const BG_DIR := "res://assets/bg/"

# Scene paths (CONTRACT_V2 section 2). Loaded through _instantiate_scene() so a
# scene that is temporarily missing during development can fall back to its
# script (same final class) instead of crashing the whole Stage.
const SCENE_PLAYER := "res://scenes/player.tscn"
const SCENE_ENEMY := "res://scenes/enemies/enemy.tscn"
const SCENE_BOSS := "res://scenes/enemies/boss.tscn"
const SCENE_PROJECTILE := "res://scenes/enemies/projectile.tscn"
const SCENE_ZONE := "res://scenes/enemies/zone.tscn"
const SCENE_HUD := "res://scenes/ui/hud.tscn"
const SCRIPT_PLAYER := "res://scripts/game/player.gd"
const SCRIPT_ENEMY := "res://scripts/game/enemy.gd"
const SCRIPT_BOSS := "res://scripts/game/boss.gd"
const SCRIPT_PROJECTILE := "res://scripts/game/projectile.gd"
const SCRIPT_ZONE := "res://scripts/game/zone.gd"
const SCRIPT_HUD := "res://scripts/ui/hud.gd"

# Layout constants (internal viewport 640x360, ground top at world y = 0).
const VIEW_W := 640.0
const VIEW_H := 360.0
const ARENA_HALF := 300.0
const PLAYER_INSET := 16.0
const ENEMY_INSET := 20.0
const STORY_START_X := 110.0
const ENDLESS_START_X := 440.0
const TRAINING_START_X := 440.0
const FIXED_WORLD_WIDTH := 1280.0
const FIXED_ARENA_CENTER := 640.0
const ENDLESS_ARENA_LEFT := 340.0
const ENDLESS_ARENA_RIGHT := 940.0
const TRAINING_ARENA_LEFT := 340.0
const TRAINING_ARENA_RIGHT := 940.0
# V2 section 7.1 / 7.2: fixed-arena modes (training + endless) clamp both the
# player and enemies to this on-screen range around the fixed camera (640).
const FIXED_PLAYER_MIN_X := 356.0
const FIXED_PLAYER_MAX_X := 924.0
const FIXED_ENEMY_MIN_X := 356.0
const FIXED_ENEMY_MAX_X := 924.0
const TRAINING_DUMMY_X := 760.0
const TRAINING_RESPAWN_DELAY := 0.8
const TRAINING_HEAL_REFILL_INTERVAL := 5.0
const TRAINING_DUMMY_TYPES := ["ronin", "ashigaru", "brute", "sohei", "shinobi", "onmyoji", "archer"]

# Endless scaling (V2 section 7.2) - growth rates are exported below.
const ENDLESS_SOULS_GROWTH := 0.05

# Floor physics (V2 section 3: layer 2 "world").
const FLOOR_LAYER := 2
const FLOOR_CENTER_Y := 60.0
const FLOOR_HEIGHT := 120.0
const FLOOR_EXTRA_WIDTH := 800.0

# Pacing constants.
const WAVE_TELEGRAPH_DELAY := 0.40
const WAVE_TELEGRAPH_STAGGER := 0.12
const ENDLESS_TELEGRAPH_DELAY := 0.45
const ENCOUNTER_CLEAR_DELAY := 0.45
const ENDLESS_FIRST_WAVE_DELAY := 0.8
const ENDLESS_WAVE_GAP := 0.8
const VICTORY_DELAY := 0.9
const DEFEAT_DELAY := 0.9
const BOSS_CLEANUP_DELAY := 0.5
const COMBO_WINDOW := 2.2
# Combo timer floor kept by parry / perfect-dodge refreshes (V2 section 6.1).
const COMBO_REFRESH_FLOOR := 1.2
const GATE_SPEED := 4.5
const HITSTOP_RESTORE_SCALE := 1.0

# Palette (contract 5.4).
const COL_GOLD := Color(0.949, 0.824, 0.541)
const COL_CRIMSON := Color(0.886, 0.231, 0.306)
const COL_CYAN := Color(0.561, 0.906, 1.0)
const COL_IVORY := Color(0.949, 0.918, 0.843)
const COL_MARKER := Color(1.0, 0.42, 0.46)

# ---------------------------------------------------------------------------
# Exported tuning (CONTRACT_V2 section 4). Scene-root values are authoritative.
# ---------------------------------------------------------------------------
@export_group("Hitstop & Camera")
## Engine.time_scale applied while a hitstop is running.
@export var hitstop_slow_scale: float = 0.05
## Upper bound of accumulated camera shake trauma.
@export var max_shake: float = 12.0
## Exponential smoothing rate of the camera x follow.
@export var camera_smooth: float = 8.0
## Fixed camera y (ground top at y = 0).
@export var camera_y: float = -72.0

@export_group("Pacing")
## Delay between cleared story waves (seconds).
@export var wave_gap: float = 0.6

@export_group("Endless Scaling")
## Per-wave max HP multiplier growth (wave - 1).
@export var endless_hp_growth: float = 0.075
## Per-wave outgoing damage multiplier growth (wave - 1).
@export var endless_damage_growth: float = 0.03
## Per-wave movement speed multiplier growth (wave - 1), capped below.
@export var endless_speed_growth: float = 0.008
## Cap of the endless movement speed bonus.
@export var endless_speed_cap: float = 0.20

# ---------------------------------------------------------------------------
# Fields assigned by GameRoot BEFORE add_child() (contract 6.6).
# ---------------------------------------------------------------------------
var root: Node = null
var mode: String = "story"
var chapter: int = 0
var stage_index: int = 0
var difficulty: int = 0
var endless_start_wave: int = 1

# ---------------------------------------------------------------------------
# Public fields (read by HUD, Player, Enemy, GameRoot, tests).
# ---------------------------------------------------------------------------
var player: Player = null
var fx: FXLayer = null
var enemies: Array = []
var projectiles: Array = []
var zones: Array = []
## Deprecated compatibility flag (CONTRACT_V2 section 6.3). Always false; hitstop
## is implemented through Engine.time_scale, so entities must not skip updates.
var hitstop_active: bool = false
var arena_left: float = 0.0
var arena_right: float = 0.0
var arena_center: float = 0.0
var encounter_active: bool = false
var wave_current: int = 0
var wave_total: int = 0
var wave_label: String = ""
var combo: int = 0
var combo_timer: float = 0.0
var max_combo: int = 0
var elapsed: float = 0.0
var parries: int = 0
var perfect_dodges: int = 0
var kills: int = 0
var damage_taken: float = 0.0
var boss: Enemy = null
var finished: bool = false
var training_mode: bool = false
var camera: Camera2D = null
var hud = null

# ---------------------------------------------------------------------------
# Private runtime state.
# ---------------------------------------------------------------------------
var _width: float = 2600.0
var _start_x: float = STORY_START_X
var _theme: String = "bamboo"
var _floor_theme: String = "bamboo"
var _accent: Color = COL_CYAN
var _bgm: String = "bgm_ch1"
var _floor_color: Color = Color(0.133, 0.208, 0.173)
var _is_dojo_bg: bool = false

var _info: Dictionary = {}
var _stage_name: String = ""
var _encounters: Array = []
var _cur_encounter: Dictionary = {}
var encounter_index: int = 0
var _story_cleared_left: float = 0.0

# Wave spawning.
var _pending_spawns: Array = []
var _wave_gap_timer: float = -1.0
var _enc_clear_timer: float = -1.0
var _victory_timer: float = -1.0
var _defeat_timer: float = -1.0
var _player_dying: bool = false
var _endless_wave_started: bool = false

# Boss cleanup.
var _boss_cleanup_timer: float = -1.0
var _boss_cleanup_active: bool = false
var _boss_cleanup_elapsed: float = 0.0
var _boss_dead_ids: Dictionary = {}
var _killed_ids: Dictionary = {}

# Training.
var _training_respawn_timer: float = -1.0
var _training_heal_timer: float = 0.0
var _training_dummy_index: int = 0

# Hitstop / shake / camera.
var _hitstop_token: int = 0
var _shake: float = 0.0
var _cam_x: float = 320.0
var _cam_initialized: bool = false
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

# Visuals.
var _bg_layer: CanvasLayer = null
var _backdrop = null
var _world_view = null
var _world_dirty: bool = true
var _gate_amount: float = 0.0
var _gate_target: float = 0.0
var _gate_time: float = 0.0
var _gate_left_x: float = 0.0
var _gate_right_x: float = 0.0
var _gate_color: Color = COL_CRIMSON
var _visual_time: float = 0.0
var _retry_forwarded: bool = false


# ===========================================================================
# Lifecycle
# ===========================================================================

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	# A brand-new Stage always starts in real time.
	_restore_time_scale()
	_rng.seed = 0x5EED1234
	training_mode = mode == "training"
	if mode != "story" and mode != "endless" and mode != "training":
		mode = "story"
		training_mode = false
	if training_mode:
		difficulty = 0

	_resolve_theme()
	_setup_mode_params()

	_build_background()
	_build_world_view()
	# The physics Floor must exist before Player / enemies are added.
	_build_floor()
	_build_fx()
	_build_player()
	_build_camera()
	_build_hud()
	_start_mode_flow()


func _exit_tree() -> void:
	# Engine is a singleton: safe even though the node is already out of tree.
	_restore_time_scale()
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			tree.paused = false


# ---------------------------------------------------------------------------
# Builders
# ---------------------------------------------------------------------------

func _resolve_theme() -> void:
	if training_mode:
		_theme = "dojo"
		_floor_theme = "bamboo"
		_accent = COL_GOLD
		_bgm = "bgm_dojo"
		_is_dojo_bg = true
		var t_dojo: Dictionary = GameData.THEMES.get("bamboo", {})
		_floor_color = t_dojo.get("floor_color", Color(0.133, 0.208, 0.173))
		return
	if mode == "endless":
		var sel_ch: int = clampi(int(Game.selected_chapter), 0, 4)
		var e_ch: Dictionary = GameData.chapter(sel_ch)
		var e_theme: String = str(e_ch.get("theme", "citadel"))
		var e_themes: Dictionary = GameData.THEMES
		if not e_themes.has(e_theme):
			e_theme = "citadel"
		_theme = e_theme
		_floor_theme = e_theme
		var e_theme_info: Dictionary = e_themes.get(e_theme, {})
		_accent = e_theme_info.get("accent", e_ch.get("accent", COL_CRIMSON))
		_floor_color = e_theme_info.get("floor_color", Color(0.173, 0.086, 0.133))
		_bgm = "bgm_endless"
		return
	# Story.
	var ch_info: Dictionary = GameData.chapter(chapter)
	var s_theme: String = str(ch_info.get("theme", "bamboo"))
	var themes: Dictionary = GameData.THEMES
	if not themes.has(s_theme):
		s_theme = "bamboo"
	_theme = s_theme
	_floor_theme = s_theme
	_accent = ch_info.get("accent", COL_CYAN)
	var theme_info: Dictionary = themes.get(s_theme, {})
	_floor_color = theme_info.get("floor_color", Color(0.133, 0.208, 0.173))
	_bgm = str(theme_info.get("bgm", "bgm_ch%d" % (clampi(chapter, 0, 4) + 1)))


func _setup_mode_params() -> void:
	_story_cleared_left = 0.0
	_gate_amount = 0.0
	_gate_target = 0.0
	_gate_time = 0.0
	_gate_color = COL_CRIMSON.lerp(_accent, 0.25)
	match mode:
		"endless":
			_width = FIXED_WORLD_WIDTH
			_start_x = ENDLESS_START_X
			arena_left = ENDLESS_ARENA_LEFT
			arena_right = ENDLESS_ARENA_RIGHT
			arena_center = FIXED_ARENA_CENTER
			# V2 section 7.2: chapter = 0, difficulty = 0 for endless scaling.
			chapter = 0
			difficulty = 0
			endless_start_wave = maxi(1, endless_start_wave)
			wave_current = endless_start_wave
			wave_total = 0
			wave_label = "WAVE %d" % wave_current
			encounter_active = true
			_endless_wave_started = false
			_wave_gap_timer = ENDLESS_FIRST_WAVE_DELAY
		"training":
			_width = FIXED_WORLD_WIDTH
			_start_x = TRAINING_START_X
			arena_left = TRAINING_ARENA_LEFT
			arena_right = TRAINING_ARENA_RIGHT
			arena_center = FIXED_ARENA_CENTER
			difficulty = 0
			wave_current = 0
			wave_total = 0
			wave_label = "修練場"
			encounter_active = false
			_training_heal_timer = 0.0
			_training_respawn_timer = -1.0
		_:
			_info = GameData.stage(chapter, stage_index)
			_stage_name = str(_info.get("name", ""))
			_encounters = _info.get("encounters", [])
			_width = float(_info.get("width", 2600))
			_start_x = STORY_START_X
			encounter_index = 0
			encounter_active = false
			arena_left = 0.0
			arena_right = _width
			arena_center = _width * 0.5
			wave_current = 0
			wave_total = 0
			wave_label = ""


func _build_background() -> void:
	_bg_layer = CanvasLayer.new()
	_bg_layer.name = "BackgroundLayer"
	_bg_layer.layer = -10
	var bd = Backdrop.new()
	bd.name = "Backdrop"
	bd.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	bd.accent = _accent
	bd.fallback_top = _floor_color.darkened(0.72).lerp(Color(0.03, 0.04, 0.08), 0.5)
	bd.fallback_mid = _floor_color.darkened(0.4)
	bd.fallback_bottom = _floor_color.lightened(0.05).lerp(_accent, 0.12)
	# V2 section 7.3: particles == false skips ambient particles; reduce_motion
	# also stops the non-essential animated ambient movement.
	var ambient_enabled: bool = _setting_bool("particles", true) and not _setting_bool("reduce_motion", false)
	if training_mode:
		bd.static_tex = _load_tex_first([BG_DIR + "dojo_bg.png", BG_DIR + "title_bg.png"])
		bd.particle_kind = 5
		bd.particle_count = 14 if ambient_enabled else 0
	else:
		bd.sky_tex = _load_tex(BG_DIR + _theme + "_sky.png")
		bd.far_tex = _load_tex(BG_DIR + _theme + "_far.png")
		bd.mid_tex = _load_tex(BG_DIR + _theme + "_mid.png")
		bd.near_tex = _load_tex(BG_DIR + _theme + "_near.png")
		bd.far_factor = 0.25
		bd.mid_factor = 0.5
		bd.near_factor = 0.8
		bd.particle_kind = _particle_kind_for_theme(_theme)
		bd.particle_count = 26 if ambient_enabled else 0
	_bg_layer.add_child(bd)
	add_child(_bg_layer)
	_backdrop = bd


func _build_world_view() -> void:
	var wv = WorldView.new()
	wv.name = "WorldView"
	wv.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	wv.z_index = -20
	wv.world_left = 0.0
	wv.world_right = _width
	wv.floor_color = _floor_color
	wv.accent = _accent
	if _is_dojo_bg:
		# Training has no dedicated floor asset in the contract: allow the theme
		# floor or the bamboo tile as a fallback before the procedural floor.
		wv.floor_tex = _load_tex_first([
			BG_DIR + "dojo_floor.png",
			BG_DIR + "bamboo_floor.png",
		])
	else:
		# Story / endless: use the theme's own tile; when it is missing the
		# procedural floor below is drawn in the theme's floor_color instead of
		# borrowing another theme's art.
		wv.floor_tex = _load_tex(BG_DIR + _floor_theme + "_floor.png")
	wv.gate_left_x = _gate_left_x
	wv.gate_right_x = _gate_right_x
	wv.gate_color = _gate_color
	wv.gate_amount = 0.0
	wv.show_gates = mode != "training"
	add_child(wv)
	_world_view = wv
	_world_dirty = true


## Physics floor (CONTRACT_V2 section 3): StaticBody2D on layer 2 "world" with a
## rectangle centred (stage_width / 2, 60), size (stage_width + 800, 120), so the
## top surface sits at y = 0. Added before Player / enemies.
func _build_floor() -> void:
	var floor_body := StaticBody2D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = FLOOR_LAYER
	floor_body.collision_mask = 0
	var shape_node := CollisionShape2D.new()
	shape_node.name = "FloorShape"
	var rect := RectangleShape2D.new()
	rect.size = Vector2(_width + FLOOR_EXTRA_WIDTH, FLOOR_HEIGHT)
	shape_node.shape = rect
	shape_node.position = Vector2(_width * 0.5, FLOOR_CENTER_Y)
	floor_body.add_child(shape_node)
	add_child(floor_body)


func _build_fx() -> void:
	fx = FXLayer.new()
	fx.name = "FX"
	add_child(fx)
	fx.z_index = 8


func _build_player() -> void:
	var p: Node = _instantiate_scene(SCENE_PLAYER, SCRIPT_PLAYER)
	if p == null:
		return
	player = p as Player
	if player == null:
		return
	player.name = "Player"
	player.stage = self
	player.position = Vector2(_start_x, 0.0)
	player.z_index = 0
	add_child(player)
	player.setup(self)
	player.position = Vector2(_start_x, 0.0)
	player.reset_for_stage()
	player.position = Vector2(_start_x, 0.0)


func _build_camera() -> void:
	# Resolve the starting camera x from the real player position (the Player
	# must already exist, otherwise story stages would start at arena_center).
	_cam_x = _camera_target_x()
	_cam_initialized = true
	camera = Camera2D.new()
	camera.name = "Camera"
	camera.position = Vector2(roundf(_cam_x), camera_y)
	camera.offset = Vector2.ZERO
	camera.enabled = true
	add_child(camera)
	camera.make_current()


func _build_hud() -> void:
	# HUD is a CanvasLayer scene (res://scenes/ui/hud.tscn). Its fields must be
	# assigned BEFORE add_child (CONTRACT_V2 section 2 / V1 6.6).
	var h: Node = _instantiate_scene(SCENE_HUD, SCRIPT_HUD)
	if h == null:
		return
	hud = h
	hud.stage = self
	hud.player = player
	hud.root = root
	if hud.has_signal("retry_requested"):
		hud.connect("retry_requested", Callable(self, "_on_hud_retry"))
	if hud.has_signal("abandon_requested"):
		hud.connect("abandon_requested", Callable(self, "_on_hud_abandon"))
	add_child(hud)


## Instantiates a gameplay/HUD node from its .tscn scene (CONTRACT_V2 section 2).
## Falls back to the class script if the scene asset is not available yet.
func _instantiate_scene(scene_path: String, fallback_script: String = "") -> Node:
	if scene_path != "" and ResourceLoader.exists(scene_path):
		var res = load(scene_path)
		if res is PackedScene:
			var inst = res.instantiate()
			if inst is Node:
				return inst
		elif res is Script:
			var made = res.new()
			if made is Node:
				return made
	if fallback_script != "" and ResourceLoader.exists(fallback_script):
		var scr = load(fallback_script)
		if scr is Script:
			var made2 = scr.new()
			if made2 is Node:
				return made2
	return null


func _start_mode_flow() -> void:
	match mode:
		"endless":
			Audio.play_music(_bgm)
			_gate_left_x = arena_left
			_gate_right_x = arena_right
			_gate_amount = 1.0
			_gate_target = 1.0
			_apply_gate_visuals()
			_hud_banner("百鬼夜行", "果てなき百鬼の夜", _accent, 2.0)
		"training":
			Audio.play_music(_bgm)
			_hud_banner("修練場", "心ゆくまで刃を研げ", _accent, 1.8)
			_spawn_training_dummy()
		_:
			Audio.play_music(_bgm)
			var ch_title: String = str(GameData.chapter(chapter).get("title", ""))
			_hud_banner(_stage_name, ch_title, _accent, 1.8)


# ===========================================================================
# Public API (contract 6.6)
# ===========================================================================

func get_player() -> Player:
	return player


func get_enemies() -> Array:
	var out: Array = []
	for e in enemies:
		if e == null or not is_instance_valid(e):
			continue
		if not (e is Node):
			continue
		if not e.is_inside_tree() or e.is_queued_for_deletion():
			continue
		if bool(e.alive):
			out.append(e)
	return out


func get_player_bounds() -> Vector2:
	# V2 section 7.1 / 7.2: training and endless share the fixed on-screen
	# bounds around the fixed camera x = 640 (world width 1280).
	if training_mode or mode == "endless":
		return Vector2(FIXED_PLAYER_MIN_X, FIXED_PLAYER_MAX_X)
	# Story.
	var explore_left: float = 40.0
	var explore_right: float = _width - 40.0
	if encounter_active:
		return Vector2(
			maxf(explore_left, arena_left + PLAYER_INSET),
			minf(explore_right, arena_right - PLAYER_INSET)
		)
	return Vector2(maxf(explore_left, _story_cleared_left), explore_right)


func get_enemy_bounds() -> Vector2:
	if training_mode or mode == "endless":
		return Vector2(FIXED_ENEMY_MIN_X, FIXED_ENEMY_MAX_X)
	return Vector2(
		maxf(ENEMY_INSET, arena_left + ENEMY_INSET),
		minf(_width - ENEMY_INSET, arena_right - ENEMY_INSET)
	)


## Endless scaling opts for a given wave number (V2 section 7.2). Exposed so
## tests and the boss-summon path can reuse the exact formula.
func endless_scaling_opts(wave: int) -> Dictionary:
	var w: float = float(maxi(1, wave) - 1)
	return {
		"hp_mult": 1.0 + endless_hp_growth * w,
		"damage_mult": 1.0 + endless_damage_growth * w,
		"speed_mult": 1.0 + minf(endless_speed_cap, endless_speed_growth * w),
		"souls_mult": 1.0 + ENDLESS_SOULS_GROWTH * w,
	}


func spawn_enemy(type_key: String, x: float, opts: Dictionary = {}) -> Enemy:
	var is_boss: bool = GameData.is_boss_type(type_key)
	var merged: Dictionary = {}
	if opts != null:
		merged = opts.duplicate()
	# V2 section 7.2: every endless spawn (normal / elite / boss / adds / direct)
	# receives the endless scaling opts. Keys already provided by the caller
	# (e.g. a boss forwarding its own opts to a summon) are not applied twice.
	if mode == "endless":
		var scaling: Dictionary = endless_scaling_opts(wave_current)
		for k in scaling.keys():
			if not merged.has(k):
				merged[k] = scaling[k]
	var e: Enemy = null
	if is_boss:
		e = _instantiate_scene(SCENE_BOSS, SCRIPT_BOSS) as Enemy
		if e == null:
			e = _instantiate_scene(SCENE_ENEMY, SCRIPT_ENEMY) as Enemy
	else:
		e = _instantiate_scene(SCENE_ENEMY, SCRIPT_ENEMY) as Enemy
	if e == null:
		return null
	e.name = type_key if type_key != "" else "enemy"
	e.stage = self
	add_child(e)
	e.setup(self, type_key, x, merged)
	e.z_index = -2
	if not enemies.has(e):
		enemies.append(e)
	if is_boss:
		boss = e
		Audio.play_music("bgm_boss")
		var en_info: Dictionary = GameData.ENEMIES.get(type_key, {})
		_hud_banner(str(en_info.get("name", "")), str(en_info.get("title", "")), _accent, 2.0)
	return e


func spawn_projectile(pos: Vector2, velocity: Vector2, damage: float, opts: Dictionary = {}) -> Projectile:
	var p: Projectile = _instantiate_scene(SCENE_PROJECTILE, SCRIPT_PROJECTILE) as Projectile
	if p == null:
		return null
	p.name = "Projectile"
	projectiles.append(p)
	add_child(p)
	p.z_index = 3
	p.setup(self, pos, velocity, damage, opts if opts != null else {})
	return p


func spawn_zone(pos: Vector2, radius: float, delay: float, damage: float, opts: Dictionary = {}) -> Node:
	var z: Node = _instantiate_scene(SCENE_ZONE, SCRIPT_ZONE)
	if z == null:
		return null
	z.name = "Zone"
	zones.append(z)
	add_child(z)
	z.z_index = -12
	z.setup(self, pos, radius, delay, damage, opts if opts != null else {})
	return z


## Helper used by Projectile / Zone / tests to drop entries from the live lists
## (Stage also prunes invalid entries every frame).
func remove_projectile(projectile) -> void:
	projectiles.erase(projectile)


func remove_zone(zone) -> void:
	zones.erase(zone)


## Hitstop via Engine.time_scale (CONTRACT_V2 section 6.3).
## The timer runs on real time with process_always so it still restores when
## the game is paused (pause menu) during a hitstop. Only the newest hitstop
## token is allowed to restore the time scale.
func hitstop(seconds: float) -> void:
	if seconds <= 0.0 or finished or not is_inside_tree():
		return
	_hitstop_token += 1
	var token: int = _hitstop_token
	Engine.time_scale = maxf(hitstop_slow_scale, 0.001)
	await get_tree().create_timer(seconds, true, false, true).timeout
	if token == _hitstop_token:
		Engine.time_scale = HITSTOP_RESTORE_SCALE


## Forces real-time gameplay back on and invalidates any pending hitstop timer.
func _restore_time_scale() -> void:
	_hitstop_token += 1
	Engine.time_scale = HITSTOP_RESTORE_SCALE


func shake(amount: float) -> void:
	if amount <= 0.0:
		return
	# V2 section 6.3 / 7.3: no-op when screen shake is off or reduce motion is on.
	if not _setting_bool("screen_shake", true):
		return
	if _setting_bool("reduce_motion", false):
		return
	_shake = clampf(_shake + amount, 0.0, max_shake)


func screen_flash(color: Color, strength: float = 0.35) -> void:
	if fx != null and is_instance_valid(fx):
		fx.screen_flash(color, strength)


func add_combo(hits: int = 1) -> void:
	if hits <= 0:
		return
	combo += hits
	max_combo = maxi(max_combo, combo)
	combo_timer = COMBO_WINDOW


func reset_combo() -> void:
	combo = 0
	combo_timer = 0.0


## Bookkeeping only (CONTRACT_V2 section 6.1). The Player owns parry feedback
## (FX, hitstop, shake, SFX, resolve gain, combo via add_combo).
func on_player_parry() -> void:
	if finished:
		return
	parries += 1
	if combo > 0:
		combo_timer = maxf(combo_timer, COMBO_REFRESH_FLOOR)


## Bookkeeping only (CONTRACT_V2 section 6.1). The Player owns dodge feedback.
func on_player_perfect_dodge() -> void:
	if finished:
		return
	perfect_dodges += 1
	if combo > 0:
		combo_timer = maxf(combo_timer, COMBO_REFRESH_FLOOR)


## Bookkeeping only (CONTRACT_V2 section 6.1). The Player owns hurt feedback.
func on_player_hit(damage: float) -> void:
	if training_mode:
		return
	damage_taken += maxf(0.0, damage)
	reset_combo()


func on_player_died() -> void:
	if finished or training_mode or _player_dying:
		return
	reset_combo()
	_player_dying = true
	_defeat_timer = DEFEAT_DELAY


## Enemy death (CONTRACT_V2 section 6.2 single-owner table): Stage emits the
## death burst (big for boss/elite) and the death SFX, counts the kill and
## advances the wave/encounter flow. The Enemy itself never emits FX/SFX.
## The Boss wave music is restored by _on_boss_cleanup_done() once its adds are
## swept (see on_boss_died()).
func on_enemy_died(enemy: Enemy) -> void:
	if enemy == null or not is_instance_valid(enemy):
		return
	var id: int = enemy.get_instance_id()
	if _killed_ids.has(id):
		return
	_killed_ids[id] = true
	kills += 1
	var center: Vector2 = Vector2(enemy.position.x, enemy.position.y - 30.0)
	if enemy.has_method("get_center"):
		center = enemy.get_center()
	var is_b: bool = bool(enemy.is_boss)
	var is_elite: bool = bool(enemy.elite)
	var col: Color = COL_GOLD if is_b else COL_IVORY.lerp(COL_GOLD, 0.45)
	if fx != null and is_instance_valid(fx) and fx.has_method("death_burst"):
		fx.death_burst(center, col, is_b or is_elite)
	if is_b:
		Audio.play_sfx("sfx_boss_die")
	else:
		Audio.play_sfx("sfx_enemy_die", 0.92 if is_elite else 1.0)
	if training_mode:
		if _training_respawn_timer < 0.0:
			_training_respawn_timer = TRAINING_RESPAWN_DELAY
		return
	_prune_list(enemies)


## Boss death extras (CONTRACT_V2 section 6.2): exactly one shockwave, screen
## flash, shake and hitstop per boss; cancels pending adds and schedules the
## summon sweep after ~0.5 s. The death burst / sfx_boss_die / kills++ come from
## on_enemy_died() which the Boss calls first.
func on_boss_died(b: Enemy) -> void:
	if b == null or not is_instance_valid(b):
		return
	var id: int = b.get_instance_id()
	if _boss_dead_ids.has(id):
		return
	_boss_dead_ids[id] = true
	if finished:
		return
	var center: Vector2 = Vector2(b.position.x, b.position.y - 50.0)
	if b.has_method("get_center"):
		center = b.get_center()
	if fx != null and is_instance_valid(fx):
		if fx.has_method("shockwave"):
			fx.shockwave(center, 170.0, COL_GOLD, 0.5)
		if fx.has_method("screen_flash"):
			fx.screen_flash(Color(1.0, 0.93, 0.78), 0.35)
	hitstop(0.14)
	shake(9.0)
	# Cancel any remaining drop-in spawns of this boss wave (adds do not arrive
	# after their master has fallen) and sweep the living adds shortly after.
	_pending_spawns.clear()
	_boss_cleanup_timer = BOSS_CLEANUP_DELAY
	_boss_cleanup_active = false
	_boss_cleanup_elapsed = 0.0


func finish_stage(outcome: String) -> void:
	if finished:
		return
	finished = true
	# Restore real time first (CONTRACT_V2 section 6.3) and leave the tree unpaused.
	_restore_time_scale()
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			tree.paused = false
	_pending_spawns.clear()
	_wave_gap_timer = -1.0
	_enc_clear_timer = -1.0
	_victory_timer = -1.0
	_defeat_timer = -1.0
	_boss_cleanup_timer = -1.0
	_boss_cleanup_active = false
	# Freeze entity gameplay; FX / HUD keep animating for the transition.
	if player != null and is_instance_valid(player):
		player.set_physics_process(false)
	for e in enemies:
		if e != null and is_instance_valid(e):
			e.set_physics_process(false)
	# Clear ground zones.
	for z in zones:
		if z != null and is_instance_valid(z):
			z.queue_free()
	zones.clear()

	var no_hit: bool = damage_taken <= 0.0
	var rank: String = "-"
	if mode == "story" and outcome == "victory":
		var score: float = 1000.0 \
			- maxf(0.0, elapsed - 90.0) * 2.0 \
			- damage_taken * 3.0 \
			+ minf(float(parries) * 8.0, 120.0) \
			+ minf(float(max_combo) * 2.0, 160.0) \
			+ (120.0 if no_hit else 0.0)
		if score >= 1050.0:
			rank = "SSS"
		elif score >= 920.0:
			rank = "SS"
		elif score >= 800.0:
			rank = "S"
		elif score >= 660.0:
			rank = "A"
		elif score >= 500.0:
			rank = "B"
		else:
			rank = "C"

	var stance_id: String = "shippu"
	var got_stance: bool = false
	if player != null and is_instance_valid(player):
		var st = player.stance
		if st is Dictionary and st.has("id"):
			stance_id = str(st.get("id", "shippu"))
			got_stance = true
	if not got_stance:
		var gs = Game.selected_stance()
		if gs is Dictionary:
			stance_id = str(gs.get("id", "shippu"))

	var wave_reached: int = wave_current if mode == "endless" else 0
	var result: Dictionary = {
		"outcome": outcome,
		"mode": mode,
		"chapter": chapter,
		"stage_index": stage_index,
		"difficulty": difficulty,
		"wave": wave_reached,
		"time": elapsed,
		"kills": kills,
		"max_combo": max_combo,
		"parries": parries,
		"perfect_dodges": perfect_dodges,
		"damage_taken": damage_taken,
		"no_hit": no_hit,
		"rank": rank,
		"stance_id": stance_id,
	}
	Audio.stop_music(0.4)
	stage_finished.emit(result)


# ===========================================================================
# Per-frame update
# ===========================================================================

func _process(delta: float) -> void:
	# Hitstop is handled by Engine.time_scale: `delta` already slows down during
	# a hitstop, and the Stage never skips its update loops for it.
	_prune_list(enemies)
	_prune_list(projectiles)
	_prune_list(zones)

	if not finished:
		elapsed += delta
		if combo > 0:
			combo_timer -= delta
			if combo_timer <= 0.0:
				combo = 0
				combo_timer = 0.0
		_update_gate(delta)
		match mode:
			"training":
				_update_training(delta)
			"endless":
				_update_endless(delta)
			_:
				_update_story(delta)

	_update_camera(delta)
	_update_visuals(delta)


func _update_story(delta: float) -> void:
	if _player_dying:
		_defeat_timer -= delta
		if _defeat_timer <= 0.0:
			_defeat_timer = -1.0
			finish_stage("defeat")
		return
	if _victory_timer >= 0.0:
		_victory_timer -= delta
		if _victory_timer <= 0.0:
			_victory_timer = -1.0
			finish_stage("victory")
		return
	if encounter_active:
		_update_encounter(delta)
		return
	# Exploration: trigger the next encounter when the player reaches trigger_x.
	if encounter_index < _encounters.size():
		var enc = _encounters[encounter_index]
		if enc is Dictionary and player != null and is_instance_valid(player):
			if player.position.x >= float(enc.get("trigger_x", 0.0)):
				_start_encounter(enc)


func _update_endless(delta: float) -> void:
	if _player_dying:
		_defeat_timer -= delta
		if _defeat_timer <= 0.0:
			_defeat_timer = -1.0
			finish_stage("defeat")
		return
	if encounter_active:
		_update_encounter(delta)


func _update_training(delta: float) -> void:
	# Dummy respawn.
	if _training_respawn_timer >= 0.0:
		_training_respawn_timer -= delta
		if _training_respawn_timer <= 0.0:
			_training_respawn_timer = -1.0
			_spawn_training_dummy()
	elif get_enemies().is_empty():
		_training_respawn_timer = TRAINING_RESPAWN_DELAY
	# Heal charges refill to max every 5 seconds.
	_training_heal_timer += delta
	if _training_heal_timer >= TRAINING_HEAL_REFILL_INTERVAL:
		_training_heal_timer = 0.0
		if player != null and is_instance_valid(player):
			if int(player.heal_charges) < int(player.max_heal_charges):
				player.heal_charges = int(player.max_heal_charges)
				_emit_heal_changed()
	# Invincible player: HP always at max, revive if something killed it anyway.
	_enforce_training_invincibility()


## Shared wave loop for story encounters and endless (contract story/endless flow).
func _update_encounter(delta: float) -> void:
	_update_pending_spawns(delta)

	# Boss death sweep: 0.5 s after the boss falls, kill every leftover add.
	if _boss_cleanup_timer >= 0.0:
		_boss_cleanup_timer -= delta
		if _boss_cleanup_timer <= 0.0:
			_boss_cleanup_timer = -1.0
			_boss_cleanup_active = true
	if _boss_cleanup_active:
		_boss_cleanup_elapsed += delta
		_kill_leftover_adds()
		if not get_enemies().is_empty():
			return
		_boss_cleanup_active = false
		_on_boss_cleanup_done()

	# Gap before the next wave (story between waves; endless before its first wave).
	if _wave_gap_timer >= 0.0:
		_wave_gap_timer -= delta
		if _wave_gap_timer <= 0.0:
			_wave_gap_timer = -1.0
			if mode == "endless":
				if _endless_wave_started:
					wave_current += 1
				_begin_endless_wave(wave_current)
			else:
				_begin_story_wave(wave_current + 1)
		return

	# Delay before the encounter completes (story) / before the next endless wave.
	if _enc_clear_timer >= 0.0:
		_enc_clear_timer -= delta
		if _enc_clear_timer <= 0.0:
			_enc_clear_timer = -1.0
			if mode == "endless":
				_advance_endless_wave()
			else:
				_complete_story_encounter()
		return

	# Wave clear: every spawn of this wave has entered the world and none is alive.
	if _pending_spawns.is_empty() and _boss_cleanup_timer < 0.0 and not _boss_cleanup_active:
		if get_enemies().is_empty():
			_on_wave_cleared()


func _on_wave_cleared() -> void:
	if mode == "endless":
		_enc_clear_timer = ENDLESS_WAVE_GAP
		return
	if wave_current < wave_total:
		_wave_gap_timer = maxf(0.0, wave_gap)
	else:
		_enc_clear_timer = ENCOUNTER_CLEAR_DELAY


func _update_pending_spawns(delta: float) -> void:
	if _pending_spawns.is_empty():
		return
	for s in _pending_spawns:
		if s is Dictionary:
			s["delay"] = float(s.get("delay", 0.0)) - delta
	while not _pending_spawns.is_empty():
		var first = _pending_spawns[0]
		if not (first is Dictionary):
			_pending_spawns.pop_front()
			continue
		if float(first.get("delay", 0.0)) > 0.0:
			break
		var s: Dictionary = _pending_spawns.pop_front()
		_do_pending_spawn(s)


func _do_pending_spawn(s: Dictionary) -> void:
	var type_key: String = str(s.get("type", "ashigaru"))
	var sx: float = float(s.get("x", arena_center))
	var opts: Dictionary = {}
	var elite: bool = bool(s.get("elite", false))
	if elite:
		opts["elite"] = true
	if bool(s.get("is_summon", false)):
		opts["is_summon"] = true
	if bool(s.get("passive", false)):
		opts["passive"] = true
	var e: Enemy = spawn_enemy(type_key, sx, opts)
	if elite and e != null and fx != null and is_instance_valid(fx):
		fx.text_popup(Vector2(sx, -52.0), "精鋭", COL_GOLD, 11)


func _kill_leftover_adds() -> void:
	var living: Array = get_enemies()
	if living.is_empty():
		return
	var attacker: Node2D = player if (player != null and is_instance_valid(player)) else null
	# Adds spawned just before the boss died may still be materialising
	# (take_hit refuses hits while spawn_timer > 0), so lethal hits are retried
	# every frame. If an add still refuses damage after a generous grace period
	# it is removed directly so a boss wave can never softlock.
	var hard_clear: bool = _boss_cleanup_elapsed > 1.5
	for e in living:
		if e == null or not is_instance_valid(e):
			continue
		if not bool(e.alive):
			continue
		if not hard_clear:
			var hit: Dictionary = {
				"damage": 1000000000.0,
				"posture_damage": 1000000000.0,
				"knockback": Vector2.ZERO,
				"hitstun": 0.05,
				"kind": "ultimate",
				"heavy": true,
			}
			e.take_hit(attacker, hit)
		else:
			e.hp = 0.0
			e.alive = false
			e.set("state", "death")
			e.queue_free()
			on_enemy_died(e)


func _on_boss_cleanup_done() -> void:
	# Switch away from bgm_boss once the boss encounter's adds are gone.
	if mode == "endless":
		Audio.play_music("bgm_endless")
	elif mode == "story":
		if encounter_index + 1 >= _encounters.size():
			Audio.stop_music(0.4)
		else:
			Audio.play_music(_bgm)


# ---------------------------------------------------------------------------
# Story encounters
# ---------------------------------------------------------------------------

func _start_encounter(enc: Dictionary) -> void:
	_cur_encounter = enc
	encounter_active = true
	arena_center = float(enc.get("arena_x", player.position.x if player != null and is_instance_valid(player) else 640.0))
	arena_left = arena_center - ARENA_HALF
	arena_right = arena_center + ARENA_HALF
	_gate_left_x = arena_left
	_gate_right_x = arena_right
	_gate_target = 1.0
	_gate_time = 0.0
	_boss_cleanup_timer = -1.0
	_boss_cleanup_active = false
	_wave_gap_timer = -1.0
	_enc_clear_timer = -1.0
	_begin_story_wave(1)


func _begin_story_wave(n: int) -> void:
	wave_current = n
	var waves: Array = _cur_encounter.get("waves", [])
	wave_total = waves.size()
	var spawns: Array = []
	if n >= 1 and n <= waves.size():
		var w = waves[n - 1]
		if w is Array:
			spawns = w
	var has_boss: bool = false
	for s in spawns:
		if s is Dictionary and GameData.is_boss_type(str(s.get("type", ""))):
			has_boss = true
	wave_label = "BOSS" if has_boss else "WAVE %d/%d" % [n, wave_total]
	_wave_gap_timer = -1.0
	_pending_spawns.clear()
	var idx: int = 0
	for s in spawns:
		if not (s is Dictionary):
			continue
		var off: float = float(s.get("x", 0.0))
		var sx: float = clampf(arena_center + off, arena_left + 40.0, arena_right - 40.0)
		var delay: float = WAVE_TELEGRAPH_DELAY + WAVE_TELEGRAPH_STAGGER * float(idx)
		_pending_spawns.append({
			"type": str(s.get("type", "ashigaru")),
			"x": sx,
			"elite": bool(s.get("elite", false)),
			"is_summon": false,
			"passive": false,
			"delay": delay,
		})
		_add_spawn_marker(Vector2(sx, 0.0), delay)
		idx += 1
	if has_boss:
		# Boss music starts as the boss wave begins ("about to spawn").
		Audio.play_music("bgm_boss")
	_hud_wave(wave_label)
	Audio.play_sfx("sfx_wave")


func _complete_story_encounter() -> void:
	encounter_active = false
	_gate_target = 0.0
	reset_combo()
	_pending_spawns.clear()
	_boss_cleanup_timer = -1.0
	_boss_cleanup_active = false
	boss = null
	_story_cleared_left = maxf(_story_cleared_left, arena_left)
	arena_right = _width
	arena_center = (arena_left + arena_right) * 0.5
	encounter_index += 1
	_cur_encounter = {}
	wave_current = 0
	wave_total = 0
	wave_label = ""
	if encounter_index >= _encounters.size():
		_victory_timer = VICTORY_DELAY


# ---------------------------------------------------------------------------
# Endless
# ---------------------------------------------------------------------------

func _begin_endless_wave(n: int) -> void:
	_endless_wave_started = true
	wave_current = n
	wave_label = "WAVE %d" % n
	wave_total = 0
	encounter_active = true
	_pending_spawns.clear()
	var spawns: Array = _endless_wave_spawns(n)
	var idx: int = 0
	for s in spawns:
		var sx: float = clampf(arena_center + float(s.get("off", 0.0)), arena_left + 40.0, arena_right - 40.0)
		var delay: float = ENDLESS_TELEGRAPH_DELAY + WAVE_TELEGRAPH_STAGGER * float(idx)
		_pending_spawns.append({
			"type": str(s.get("type", "ashigaru")),
			"x": sx,
			"elite": bool(s.get("elite", false)),
			"is_summon": bool(s.get("is_summon", false)),
			"passive": false,
			"delay": delay,
		})
		_add_spawn_marker(Vector2(sx, 0.0), delay)
		idx += 1
	if n % 10 == 0:
		Audio.play_music("bgm_boss")
	_hud_wave(wave_label)
	Audio.play_sfx("sfx_wave")


## Deterministic endless wave composition (contract 6.6 "Endless flow").
## Each entry: {type, off (offset from arena center), elite, is_summon}.
func _endless_wave_spawns(n: int) -> Array:
	var pool: Array = []
	if n <= 3:
		pool = ["ashigaru", "ashigaru", "ronin"]
	elif n <= 7:
		pool = ["ashigaru", "ronin", "archer", "shinobi"]
	elif n <= 12:
		pool = ["ronin", "shinobi", "sohei", "archer", "brute"]
	elif n <= 18:
		pool = ["shinobi", "sohei", "onmyoji", "brute", "ronin"]
	else:
		pool = ["ashigaru", "ronin", "archer", "shinobi", "brute", "sohei", "onmyoji"]
	var out: Array = []
	if n % 10 == 0:
		var cycle: int = int(n / 10.0)
		var ch_idx: int = ((cycle - 1) % 5 + 5) % 5
		var ch_info: Dictionary = GameData.CHAPTERS[ch_idx]
		var boss_key: String = str(ch_info.get("boss", "boss_aorashi"))
		out.append({"type": boss_key, "off": 170.0, "elite": false, "is_summon": false})
		var adds: int = mini(1 + int((n - 10) / 10.0), 2)
		for k in range(adds):
			out.append({
				"type": pool[(n + k * 2) % pool.size()],
				"off": -190.0 + 70.0 * float(k),
				"elite": false,
				"is_summon": true,
			})
		return out
	var count: int = mini(2 + int(n / 2.0), 5)
	for i in range(count):
		out.append({
			"type": pool[(i * 2 + n) % pool.size()],
			"off": -200.0 + 400.0 * float(i + 1) / float(count + 1),
			"elite": (n % 5 == 0 and i == 0),
			"is_summon": false,
		})
	return out


func _advance_endless_wave() -> void:
	# Every 5th cleared wave grants +1 heal charge (boss waves included).
	if wave_current % 5 == 0:
		_grant_heal_charge(1)
	boss = null
	wave_current += 1
	_begin_endless_wave(wave_current)


func _grant_heal_charge(amount: int) -> void:
	if player == null or not is_instance_valid(player):
		return
	var before: int = int(player.heal_charges)
	var cap: int = int(player.max_heal_charges)
	player.heal_charges = mini(before + amount, cap)
	if int(player.heal_charges) != before:
		_emit_heal_changed()


# ---------------------------------------------------------------------------
# Training
# ---------------------------------------------------------------------------

func _spawn_training_dummy() -> void:
	var t: String = str(TRAINING_DUMMY_TYPES[_training_dummy_index % TRAINING_DUMMY_TYPES.size()])
	_training_dummy_index += 1
	spawn_enemy(t, TRAINING_DUMMY_X, {"passive": true})


## Training safety net. The Player itself makes training hits return "ignored"
## (CONTRACT_V2 section 7.1); this only keeps HP topped up and revives if the
## player somehow died anyway. State is read via get_state_name() because the
## Player state is an enum in V2 (never compare `state` to a String directly).
func _enforce_training_invincibility() -> void:
	if player == null or not is_instance_valid(player):
		return
	if bool(player.is_dead):
		player.is_dead = false
		player.hp = float(player.max_hp)
		if player.has_method("get_state_name") and str(player.get_state_name()) == "dead":
			# Player.State.IDLE is the first enum value (0).
			player.set("state", 0)
		player.velocity = Vector2.ZERO
		player.position = Vector2(_start_x, 0.0)
		_emit_hp_changed()
	elif float(player.hp) < float(player.max_hp):
		player.hp = float(player.max_hp)
		_emit_hp_changed()


func _emit_hp_changed() -> void:
	if player != null and is_instance_valid(player) and player.has_signal("hp_changed"):
		player.emit_signal("hp_changed", player.hp, player.max_hp)


func _emit_heal_changed() -> void:
	if player != null and is_instance_valid(player) and player.has_signal("heal_changed"):
		player.emit_signal("heal_changed", int(player.heal_charges), int(player.max_heal_charges))


# ---------------------------------------------------------------------------
# Camera / visuals / gates
# ---------------------------------------------------------------------------

func _camera_target_x() -> float:
	if training_mode or mode == "endless":
		return FIXED_ARENA_CENTER
	var tx: float = arena_center
	if not encounter_active and player != null and is_instance_valid(player):
		tx = player.position.x
	return _clamp_camera_x(tx)


func _clamp_camera_x(x: float) -> float:
	var half: float = VIEW_W * 0.5
	if _width <= VIEW_W:
		return _width * 0.5
	return clampf(x, half, _width - half)


func _update_camera(delta: float) -> void:
	if camera == null or not is_instance_valid(camera):
		return
	var target_x: float = _camera_target_x()
	if not _cam_initialized:
		_cam_x = target_x
		_cam_initialized = true
	else:
		var k: float = 1.0 - exp(-camera_smooth * delta)
		_cam_x = lerpf(_cam_x, target_x, k)
		if absf(_cam_x - target_x) < 0.05:
			_cam_x = target_x
	# V2 section 6.3: shake decays in unscaled real time so it still animates
	# during a hitstop (Engine.time_scale < 1).
	var real_delta: float = delta / maxf(Engine.time_scale, 0.001)
	if _shake > 0.0:
		_shake = maxf(0.0, _shake - (18.0 + _shake * 5.0) * real_delta)
	var off: Vector2 = Vector2.ZERO
	if _shake > 0.05:
		off = Vector2(
			roundf(_rng.randf_range(-1.0, 1.0) * _shake),
			roundf(_rng.randf_range(-1.0, 1.0) * _shake)
		)
	else:
		_shake = 0.0
	camera.position = Vector2(roundf(_cam_x), camera_y)
	camera.offset = off


func _update_gate(delta: float) -> void:
	if not is_equal_approx(_gate_amount, _gate_target):
		_gate_amount = move_toward(_gate_amount, _gate_target, delta * GATE_SPEED)


func _apply_gate_visuals() -> void:
	if _world_view == null:
		return
	_world_view.gate_left_x = _gate_left_x
	_world_view.gate_right_x = _gate_right_x
	_world_view.gate_color = _gate_color
	_world_view.gate_amount = _gate_amount
	_world_view.gate_time = _gate_time
	_world_dirty = true


func _update_visuals(delta: float) -> void:
	_gate_time += delta
	if _backdrop != null:
		_backdrop.cam_x = _cam_x
		_backdrop.time = _visual_time
		_backdrop.queue_redraw()
	if _world_view != null:
		_world_view.gate_amount = _gate_amount
		_world_view.gate_time = _gate_time
		if _world_dirty or _gate_amount > 0.001 or _gate_target > 0.001:
			_world_dirty = false
			_world_view.queue_redraw()
	_visual_time += delta


func _add_spawn_marker(pos: Vector2, delay: float) -> void:
	var m = SpawnMarker.new()
	m.name = "SpawnMarker"
	m.stage_ref = self
	m.duration = maxf(0.05, delay)
	m.color = COL_MARKER.lerp(_accent, 0.2)
	m.position = pos
	m.scale = Vector2(1.0, 0.42)
	m.z_index = -8
	add_child(m)


# ---------------------------------------------------------------------------
# HUD / pause callbacks
# ---------------------------------------------------------------------------

func _on_hud_retry() -> void:
	if _retry_forwarded:
		return
	_retry_forwarded = true
	# Do NOT emit stage_finished on retry; the root builds a brand-new Stage.
	finished = true
	_restore_time_scale()
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			tree.paused = false
	if player != null and is_instance_valid(player):
		player.set_physics_process(false)
	if root != null and is_instance_valid(root) and root.has_method("retry_stage"):
		root.retry_stage()


func _on_hud_abandon() -> void:
	if is_inside_tree():
		var tree: SceneTree = get_tree()
		if tree != null:
			tree.paused = false
	finish_stage("abandon")


func _hud_banner(title: String, subtitle: String = "", color: Color = Color.WHITE, duration: float = 2.2) -> void:
	if hud != null and is_instance_valid(hud) and hud.has_method("show_banner"):
		hud.show_banner(title, subtitle, color, duration)


func _hud_wave(text: String) -> void:
	if hud != null and is_instance_valid(hud) and hud.has_method("show_wave"):
		hud.show_wave(text)


# ---------------------------------------------------------------------------
# Misc helpers
# ---------------------------------------------------------------------------

func _prune_list(list: Array) -> void:
	for i in range(list.size() - 1, -1, -1):
		var o = list[i]
		if o == null or not is_instance_valid(o) or not (o is Node):
			list.remove_at(i)
			continue
		if not o.is_inside_tree() or o.is_queued_for_deletion():
			list.remove_at(i)


## Reads a boolean accessibility/gameplay setting. Prefers Game.get_setting()
## (CONTRACT_V2 section 7.3) and falls back to save_data.settings so the Stage
## still works if the core autoload has not been updated yet.
func _setting_bool(key: String, default_value: bool) -> bool:
	if Game.has_method("get_setting"):
		var v = Game.call("get_setting", key, default_value)
		if typeof(v) == TYPE_BOOL:
			return bool(v)
		if typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT:
			return float(v) != 0.0
		return default_value
	var sd = Game.save_data
	if sd is Dictionary:
		var st = sd.get("settings", null)
		if st is Dictionary and st.has(key):
			var sv = st.get(key)
			if typeof(sv) == TYPE_BOOL:
				return bool(sv)
	return default_value


func _load_tex(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	var res = load(path)
	if res is Texture2D:
		return res
	return null


func _load_tex_first(paths: Array) -> Texture2D:
	for p in paths:
		var t: Texture2D = _load_tex(str(p))
		if t != null:
			return t
	return null


func _particle_kind_for_theme(theme_name: String) -> int:
	match theme_name:
		"bamboo":
			return 0
		"castle":
			return 1
		"ice":
			return 2
		"storm":
			return 3
		"citadel":
			return 4
		_:
			return 5


# ===========================================================================
# Inner visual helpers (screen-space backdrop, world floor/gates, markers)
# ===========================================================================

## Screen-space parallax backdrop drawn inside a CanvasLayer at layer -10.
class Backdrop extends Node2D:
	const SKY_BANDS := 12
	const VIGNETTE_STEPS := 6
	const VIGNETTE_BAND := 5.0

	var sky_tex: Texture2D = null
	var far_tex: Texture2D = null
	var mid_tex: Texture2D = null
	var near_tex: Texture2D = null
	var static_tex: Texture2D = null
	var far_factor: float = 0.25
	var mid_factor: float = 0.5
	var near_factor: float = 0.8
	var cam_x: float = 0.0
	var time: float = 0.0
	var fallback_top: Color = Color(0.04, 0.05, 0.1)
	var fallback_mid: Color = Color(0.09, 0.12, 0.2)
	var fallback_bottom: Color = Color(0.16, 0.2, 0.3)
	var accent: Color = Color(1, 1, 1)
	var particle_kind: int = 0
	var particle_count: int = 26

	func _draw() -> void:
		if static_tex != null:
			draw_texture_rect(static_tex, Rect2(0.0, 0.0, 640.0, 360.0), false)
		elif sky_tex != null:
			draw_texture(sky_tex, Vector2.ZERO)
		else:
			_draw_fallback_sky()
		_draw_layer(far_tex, far_factor)
		_draw_layer(mid_tex, mid_factor)
		_draw_layer(near_tex, near_factor)
		_draw_vignette()
		if particle_count > 0:
			_draw_particles()

	func _draw_fallback_sky() -> void:
		var band_h: float = 360.0 / float(SKY_BANDS)
		for i in range(SKY_BANDS):
			var t: float = (float(i) + 0.5) / float(SKY_BANDS)
			var c: Color
			if t < 0.55:
				c = fallback_top.lerp(fallback_mid, t / 0.55)
			else:
				c = fallback_mid.lerp(fallback_bottom, (t - 0.55) / 0.45)
			draw_rect(Rect2(0.0, float(i) * band_h, 640.0, band_h + 1.0), c)
		# Pale moon / sun disc.
		draw_circle(Vector2(486.0, 78.0), 34.0, Color(accent.r, accent.g, accent.b, 0.16))
		draw_circle(Vector2(486.0, 78.0), 22.0, Color(accent.lightened(0.55), 0.42))
		# Far ridge silhouettes (slow parallax).
		var shift: float = -floorf(fposmod(cam_x * 0.12, 640.0))
		var hill_a: Color = fallback_top.lerp(fallback_bottom, 0.42)
		var hill_b: Color = fallback_top.lerp(fallback_bottom, 0.3)
		for rep in range(2):
			var ox: float = shift + float(rep) * 640.0
			draw_colored_polygon(PackedVector2Array([
				Vector2(ox + 0.0, 300.0), Vector2(ox + 140.0, 190.0), Vector2(ox + 300.0, 300.0)
			]), hill_b)
			draw_colored_polygon(PackedVector2Array([
				Vector2(ox + 220.0, 300.0), Vector2(ox + 420.0, 172.0), Vector2(ox + 640.0, 300.0)
			]), hill_a)
			draw_colored_polygon(PackedVector2Array([
				Vector2(ox + 520.0, 300.0), Vector2(ox + 610.0, 226.0), Vector2(ox + 700.0, 300.0)
			]), hill_b)

	func _draw_layer(tex: Texture2D, factor: float) -> void:
		if tex == null:
			return
		var w: float = float(tex.get_width())
		if w <= 0.5:
			return
		var off: float = -floorf(fposmod(cam_x * factor, w))
		var x: float = off
		var guard: int = 0
		while x < 640.0 and guard < 8:
			draw_texture(tex, Vector2(x, 0.0))
			x += w
			guard += 1

	func _draw_vignette() -> void:
		for i in range(VIGNETTE_STEPS):
			var a: float = (1.0 - float(i) / float(VIGNETTE_STEPS)) * 0.26
			draw_rect(Rect2(0.0, float(i) * VIGNETTE_BAND, 640.0, VIGNETTE_BAND), Color(0.02, 0.02, 0.05, a))
			draw_rect(Rect2(0.0, 360.0 - float(i + 1) * VIGNETTE_BAND, 640.0, VIGNETTE_BAND), Color(0.02, 0.02, 0.05, a))

	func _draw_particles() -> void:
		var base_col: Color = Color(1, 1, 1, 0.7)
		var w_px: float = 2.0
		var h_px: float = 2.0
		var fall_dir: float = 1.0
		var drift: float = 1.0
		match particle_kind:
			0:  # bamboo leaves
				base_col = Color(0.62, 0.9, 0.7, 0.7)
				w_px = 3.0
				h_px = 2.0
				fall_dir = 0.8
				drift = 1.4
			1:  # castle embers (rise)
				base_col = Color(1.0, 0.62, 0.3, 0.75)
				fall_dir = -1.0
				drift = 0.5
			2:  # snow
				base_col = Color(0.9, 0.96, 1.0, 0.8)
				fall_dir = 1.3
				drift = 0.7
			3:  # storm sparks
				base_col = Color(1.0, 0.92, 0.5, 0.7)
				h_px = 3.0
				fall_dir = 1.8
				drift = 1.6
			4:  # crimson wisps (rise)
				base_col = Color(1.0, 0.42, 0.5, 0.6)
				w_px = 3.0
				fall_dir = -0.55
				drift = 0.9
			_:  # dojo dust motes
				base_col = Color(0.95, 0.86, 0.62, 0.5)
				fall_dir = 0.25
				drift = 0.3
		for i in range(particle_count):
			var fi: float = float(i)
			var sp_x: float = (8.0 + fmod(fi * 13.0, 19.0)) * drift
			var sp_y: float = 12.0 + fmod(fi * 7.0, 17.0)
			var px: float = fposmod(fi * 97.0 + time * sp_x + sin(time * 0.8 + fi * 1.7) * 10.0, 680.0) - 20.0
			var py: float = fposmod(fi * 53.0 + time * sp_y * fall_dir, 400.0) - 20.0
			var flick: float = 0.65 + 0.35 * sin(time * 2.3 + fi * 2.1)
			draw_rect(Rect2(roundf(px), roundf(py), w_px, h_px), Color(base_col.r, base_col.g, base_col.b, base_col.a * flick))


## World-space floor tiles and arena spirit gates, drawn below every entity.
class WorldView extends Node2D:
	const TILE := 64.0
	const FLOOR_DEPTH := 64.0
	const BODY_DEPTH := 140.0
	const GATE_HEIGHT := 150.0

	var floor_tex: Texture2D = null
	var world_left: float = 0.0
	var world_right: float = 2600.0
	var floor_color: Color = Color(0.133, 0.208, 0.173)
	var accent: Color = Color(1, 1, 1)
	var gate_left_x: float = 0.0
	var gate_right_x: float = 0.0
	var gate_amount: float = 0.0
	var gate_time: float = 0.0
	var gate_color: Color = Color(0.886, 0.231, 0.306)
	var show_gates: bool = true

	func _draw() -> void:
		_draw_floor()
		if show_gates and gate_amount > 0.01:
			_draw_gate(gate_left_x)
			_draw_gate(gate_right_x)

	func _draw_floor() -> void:
		var span: float = world_right - world_left
		if span <= 0.0:
			return
		var x0: float = floorf(world_left / TILE) * TILE
		var x1: float = ceilf(world_right / TILE) * TILE
		if floor_tex != null:
			var tw: float = float(floor_tex.get_width())
			var th: float = float(floor_tex.get_height())
			if tw < 1.0:
				tw = TILE
			if th < 1.0:
				th = TILE
			var y: float = 0.0
			var rows: int = 0
			while y < FLOOR_DEPTH and rows < 8:
				var x: float = x0
				var cols: int = 0
				while x < x1 and cols < 256:
					draw_texture(floor_tex, Vector2(x, y))
					x += tw
					cols += 1
				y += th
				rows += 1
			draw_rect(Rect2(world_left, FLOOR_DEPTH - 1.0, span, 1.0), floor_color.darkened(0.45))
		else:
			draw_rect(Rect2(world_left, 0.0, span, FLOOR_DEPTH), floor_color)
			var tx: float = x0
			var tc: int = 0
			while tx < x1 and tc < 256:
				draw_rect(Rect2(tx, 0.0, 1.0, FLOOR_DEPTH), floor_color.lightened(0.07))
				draw_rect(Rect2(tx + 8.0, 22.0, 6.0, 2.0), floor_color.lightened(0.05))
				draw_rect(Rect2(tx + 30.0, 42.0, 10.0, 2.0), floor_color.darkened(0.12))
				draw_rect(Rect2(tx + 44.0, 12.0, 4.0, 2.0), floor_color.darkened(0.1))
				tx += TILE
				tc += 1
		# Ground body below the tile strip (banded darkening).
		draw_rect(Rect2(world_left, FLOOR_DEPTH, span, BODY_DEPTH), floor_color.darkened(0.62))
		draw_rect(Rect2(world_left, FLOOR_DEPTH + 22.0, span, BODY_DEPTH), floor_color.darkened(0.72))
		draw_rect(Rect2(world_left, FLOOR_DEPTH + 46.0, span, BODY_DEPTH), floor_color.darkened(0.84))
		# Crisp top surface edge + faint spirit path line just above the floor.
		draw_rect(Rect2(world_left, 0.0, span, 1.0), Color(0.0, 0.0, 0.0, 0.30))
		draw_rect(Rect2(world_left, -2.0, span, 1.0), Color(accent.r, accent.g, accent.b, 0.16))

	func _draw_gate(gx: float) -> void:
		var amt: float = clampf(gate_amount, 0.0, 1.0)
		var h: float = GATE_HEIGHT * amt
		if h < 2.0:
			return
		var gc: Color = gate_color
		# Emitter base on the floor.
		draw_rect(Rect2(gx - 7.0, -7.0, 14.0, 7.0), Color(0.05, 0.05, 0.09, 0.92))
		draw_rect(Rect2(gx - 8.0, -8.0, 16.0, 2.0), Color(gc.lightened(0.35), 0.9 * amt))
		# Translucent curtain + bright core.
		draw_rect(Rect2(gx - 12.0, -h, 24.0, h), Color(gc.r, gc.g, gc.b, 0.10 * amt))
		draw_rect(Rect2(gx - 4.0, -h, 8.0, h), Color(gc.r, gc.g, gc.b, 0.24 * amt))
		draw_rect(Rect2(gx - 1.5, -h, 3.0, h), Color(gc.lightened(0.45), 0.72 * amt))
		# Rising pixel bars with a travelling break pattern.
		var seg_h: float = 11.0
		var seg_gap: float = 4.0
		for k in range(-2, 3):
			if k == 0:
				continue
			var kk: float = float(k)
			var bx: float = gx + kk * 6.0 - 1.0
			var reach: float = 1.0 - 0.16 * absf(kk)
			var top_lim: float = h * reach
			var seg_count: int = int(top_lim / (seg_h + seg_gap))
			for s in range(seg_count):
				var ph: float = fposmod(gate_time * (1.3 + 0.22 * absf(kk)) + float(s) * 0.27 + kk * 0.19, 1.0)
				if ph < 0.32:
					continue
				var seg_bottom: float = -float(s) * (seg_h + seg_gap)
				var alpha: float = (0.26 + 0.34 * ph) * amt
				draw_rect(Rect2(bx, seg_bottom - seg_h, 2.0, seg_h), Color(gc.lightened(0.18), alpha))
		# Top cap.
		draw_rect(Rect2(gx - 14.0, -h, 28.0, 2.0), Color(gc.lightened(0.55), 0.85 * amt))
		draw_rect(Rect2(gx - 7.0, -h - 3.0, 14.0, 3.0), Color(gc.lightened(0.75), 0.9 * amt))


## Drop-in telegraph marker shown ~0.4 s before an enemy materialises.
class SpawnMarker extends Node2D:
	var stage_ref = null
	var duration: float = 0.4
	var elapsed: float = 0.0
	var color: Color = Color(1.0, 0.42, 0.46)
	var _done: bool = false

	func _process(delta: float) -> void:
		if _done:
			return
		# `delta` already slows down under Engine.time_scale hitstop.
		elapsed += delta
		if elapsed >= duration + 0.03:
			_done = true
			queue_free()
			return
		queue_redraw()

	func _draw() -> void:
		var p: float = clampf(elapsed / maxf(duration, 0.05), 0.0, 1.0)
		var fade: float = 1.0
		if elapsed > duration:
			fade = clampf(1.0 - (elapsed - duration) / 0.03, 0.0, 1.0)
		# Outer ring breathing + inner ring closing onto the drop point.
		draw_arc(Vector2.ZERO, 26.0, 0.0, TAU, 24, Color(color.r, color.g, color.b, (0.30 + 0.35 * p) * fade), 2.0)
		draw_arc(Vector2.ZERO, 26.0 * (1.0 - 0.82 * p), 0.0, TAU, 20, Color(color.lightened(0.3), 0.9 * fade), 2.0)
		draw_circle(Vector2.ZERO, 4.0 + 2.0 * sin(elapsed * 34.0), Color(color.lightened(0.2), 0.7 * fade))
		# Ground cross ticks.
		var tick: float = 30.0
		draw_rect(Rect2(-tick, -1.0, 6.0, 2.0), Color(color.r, color.g, color.b, 0.55 * fade))
		draw_rect(Rect2(tick - 6.0, -1.0, 6.0, 2.0), Color(color.r, color.g, color.b, 0.55 * fade))
		draw_rect(Rect2(-1.0, -tick, 2.0, 6.0), Color(color.r, color.g, color.b, 0.55 * fade))
		draw_rect(Rect2(-1.0, tick - 6.0, 2.0, 6.0), Color(color.r, color.g, color.b, 0.55 * fade))
