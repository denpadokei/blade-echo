extends Node2D
## 刃響 — BLADE ECHO : greybox vertical slice (shape-only prototype).
## One 640x360 screen, one rule (read the windup -> parry / dodge / punish), one minute.
## Self-contained: builds the whole screen in code and depends on no autoloads and no
## sprite/audio assets. The only optional external file is the project's CJK font for
## HUD labels (falls back to the default font if missing).
##
## Run:  godot --path <project> res://scenes/prototype/greybox.tscn
## All tuning values live in the @export groups below and are read live every frame.

# ---- Layout (screen space, 640x360) ----------------------------------------
const SCREEN_W := 640.0
const SCREEN_H := 360.0
const GROUND_Y := 280.0
const ROOM_MIN_X := 48.0
const ROOM_MAX_X := 592.0
const PLAYER_SPAWN := Vector2(210.0, GROUND_Y)
const ENEMY_SPAWN := Vector2(440.0, GROUND_Y)
const FONT_PATH := "res://assets/fonts/DotGothic16-Regular.ttf"

# Collision bits mirror project.godot layer names (1 << (N-1)).
const BIT_PLAYER_BODY := 1
const BIT_WORLD := 2
const BIT_ENEMY_BODY := 4
const BIT_ENEMY_HURTBOX := 8
const BIT_PLAYER_HURTBOX := 16
const BIT_PLAYER_ATTACK := 32
const BIT_ENEMY_ATTACK := 64

const PLAYER_W := 24.0
const PLAYER_H := 54.0
const ENEMY_W := 34.0
const ENEMY_H := 58.0

# ---- Tuning (Inspector-editable) -------------------------------------------
@export_group("Movement")
@export var run_speed: float = 235.0
@export var jump_velocity: float = -520.0
@export var gravity: float = 1500.0
@export var max_fall_speed: float = 900.0
@export var acceleration_ground: float = 3200.0
@export var acceleration_air: float = 2200.0
@export var ground_friction: float = 2400.0
@export var jump_cut_velocity: float = -230.0
@export var coyote_time: float = 0.09
@export var buffer_time: float = 0.12

@export_group("Dash")
@export var dash_speed: float = 560.0
@export var dash_duration: float = 0.17
@export var dash_cooldown: float = 0.36
@export var iframe_time: float = 0.22

@export_group("Parry")
@export var parry_total: float = 0.34
@export var parry_window: float = 0.16
@export var parry_cooldown: float = 0.32
@export var counter_window: float = 1.4
@export var counter_buff_mult: float = 1.5
@export var perfect_dodge_buff_time: float = 1.5
@export var perfect_dodge_buff_mult: float = 1.5

@export_group("Player Hurt")
@export var player_max_hp: float = 100.0
@export var post_hit_invuln: float = 0.55
@export var hurt_time: float = 0.22
@export var hurt_knockback: Vector2 = Vector2(190.0, -170.0)

@export_group("Player Attacks")
## Light 3-hit chain (startup / active / recover from CONTRACT_V2 §4).
@export var light_swings: Array[Dictionary] = [
	{"name": "light1", "kind": "light", "startup": 0.06, "active": 0.08, "recover": 0.13, "range": 66.0, "height": 62.0, "damage": 12.0, "hitstop": 0.035, "shake": 2.2, "kb_x": 60.0, "kb_y": 0.0, "hitstun": 0.22, "lunge": 60.0},
	{"name": "light2", "kind": "light", "startup": 0.06, "active": 0.08, "recover": 0.14, "range": 70.0, "height": 62.0, "damage": 13.0, "hitstop": 0.04, "shake": 2.4, "kb_x": 75.0, "kb_y": -10.0, "hitstun": 0.24, "lunge": 70.0},
	{"name": "light3", "kind": "light", "startup": 0.09, "active": 0.10, "recover": 0.20, "range": 86.0, "height": 62.0, "damage": 20.0, "hitstop": 0.065, "shake": 4.5, "kb_x": 260.0, "kb_y": -80.0, "hitstun": 0.40, "lunge": 110.0},
]
## Heavy attack: slower startup, bigger damage / knockback.
@export var heavy_swing: Dictionary = {"name": "heavy", "kind": "heavy", "startup": 0.20, "active": 0.10, "recover": 0.22, "range": 102.0, "height": 68.0, "damage": 26.0, "hitstop": 0.07, "shake": 5.5, "kb_x": 360.0, "kb_y": -110.0, "hitstun": 0.45, "lunge": 110.0}
## How long a light/heavy press is remembered to chain the next swing.
@export var attack_buffer_time: float = 0.40

@export_group("Enemy")
@export var enemy_max_hp: float = 60.0
@export var enemy_damage: float = 14.0
@export var enemy_attack_interval: float = 1.8
@export var enemy_first_attack_delay: float = 0.9
@export var enemy_attack_range: float = 80.0
@export var enemy_approach_stop: float = 58.0
@export var enemy_walk_speed: float = 60.0
@export var enemy_windup: float = 0.45
@export var enemy_active: float = 0.10
@export var enemy_recover: float = 0.55
@export var enemy_slash_range: float = 92.0
@export var enemy_slash_height: float = 60.0
@export var enemy_knockback: Vector2 = Vector2(210.0, -150.0)
@export var enemy_stagger_time: float = 0.95
@export var enemy_stagger_damage_mult: float = 1.3
@export var enemy_knockback_friction: float = 700.0
@export var enemy_respawn_delay: float = 0.6

@export_group("Feel")
@export var hitstop_slow_scale: float = 0.05
@export var hitstop_counter_bonus: float = 0.015
@export var hitstop_player_hit: float = 0.03
@export var hitstop_parry: float = 0.09
@export var hitstop_dodge: float = 0.035
@export var parry_shake: float = 4.0
@export var player_hit_shake: float = 5.0
@export var kill_shake: float = 4.0
@export var shake_duration: float = 0.16
@export var max_shake: float = 12.0
@export var spark_life: float = 0.20
@export var ring_life: float = 0.24
@export var number_life: float = 0.6

# ---- Runtime -----------------------------------------------------------------
var font: Font = null
var world: Node2D
var backdrop: Backdrop
var fx: FxLayer
var player: GreyPlayer
var enemy: GreyEnemy
var kills: int = 0
var _hitstop_token: int = 0
var _shake_left: float = 0.0
var _shake_duration: float = 0.16
var _shake_strength: float = 0.0

var hud_layer: CanvasLayer
var hp_fill: ColorRect
var hp_label: Label
var enemy_fill: ColorRect
var enemy_label: Label
var kills_label: Label
var buff_label: Label
var state_label: Label
var death_overlay: Control
const HP_BAR_W := 160.0
const ENEMY_BAR_W := 144.0

func _ready() -> void:
	if ResourceLoader.exists(FONT_PATH):
		var f = load(FONT_PATH)
		if f is Font:
			font = f

	world = Node2D.new()
	world.name = "World"
	add_child(world)

	backdrop = Backdrop.new()
	backdrop.room_min_x = ROOM_MIN_X
	backdrop.room_max_x = ROOM_MAX_X
	backdrop.ground_y = GROUND_Y
	world.add_child(backdrop)

	# Floor StaticBody2D: top surface exactly at GROUND_Y.
	var floor_body := StaticBody2D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = BIT_WORLD
	floor_body.collision_mask = 0
	floor_body.position = Vector2(SCREEN_W * 0.5, GROUND_Y + 30.0)
	var fshape := CollisionShape2D.new()
	var frect := RectangleShape2D.new()
	frect.size = Vector2(SCREEN_W + 400.0, 60.0)
	fshape.shape = frect
	floor_body.add_child(fshape)
	world.add_child(floor_body)

	player = GreyPlayer.new()
	player.name = "Player"
	player.gb = self
	player.room_min_x = ROOM_MIN_X
	player.room_max_x = ROOM_MAX_X
	player.ground_y = GROUND_Y
	world.add_child(player)
	player.build()
	player.reset_full(PLAYER_SPAWN)
	player.hit_landed.connect(_on_player_hit_landed)
	player.hurt_taken.connect(_on_player_hurt)
	player.parried.connect(_on_player_parried)
	player.dodged.connect(_on_player_dodged)
	player.died.connect(_on_player_died)
	player.landed.connect(_on_player_landed)

	enemy = GreyEnemy.new()
	enemy.name = "Enemy"
	enemy.gb = self
	enemy.room_min_x = ROOM_MIN_X
	enemy.room_max_x = ROOM_MAX_X
	enemy.ground_y = GROUND_Y
	world.add_child(enemy)
	enemy.build()
	enemy.reset_full(ENEMY_SPAWN)
	enemy.died.connect(_on_enemy_died)

	fx = FxLayer.new()
	fx.name = "Fx"
	fx.font = font
	fx.spark_life = spark_life
	fx.ring_life = ring_life
	fx.number_life = number_life
	world.add_child(fx)

	_build_hud()
	_update_hud()

func _exit_tree() -> void:
	# Never leave the tree in slow motion.
	_hitstop_token += 1
	Engine.time_scale = 1.0

func _process(delta: float) -> void:
	# Shake decays in unscaled real time so it still animates during hitstop.
	var real_delta: float = delta / maxf(Engine.time_scale, 0.001)
	if world != null:
		if _shake_left > 0.0:
			_shake_left = maxf(0.0, _shake_left - real_delta)
			if _shake_left > 0.0 and _shake_duration > 0.0:
				var k: float = _shake_left / _shake_duration
				var amp: float = minf(_shake_strength * k, max_shake)
				world.position = Vector2(randf_range(-amp, amp), randf_range(-amp, amp)).round()
			else:
				world.position = Vector2.ZERO
		elif world.position != Vector2.ZERO:
			world.position = Vector2.ZERO
	if Input.is_action_just_pressed("restart"):
		reset_all()
	_update_hud()

# ---- Public helpers (also used by the self-check harness) ---------------------
func hitstop(seconds: float) -> void:
	if seconds <= 0.0:
		return
	_hitstop_token += 1
	var token: int = _hitstop_token
	Engine.time_scale = hitstop_slow_scale
	await get_tree().create_timer(seconds, true, false, true).timeout
	if token == _hitstop_token:
		Engine.time_scale = 1.0

func shake(strength: float, duration: float = -1.0) -> void:
	if strength <= 0.0 or max_shake <= 0.0:
		return
	var dur: float = shake_duration if duration <= 0.0 else duration
	_shake_strength = strength
	_shake_duration = maxf(dur, 0.001)
	_shake_left = _shake_duration

func reset_all() -> void:
	_hitstop_token += 1
	Engine.time_scale = 1.0
	_shake_left = 0.0
	_shake_strength = 0.0
	if world != null:
		world.position = Vector2.ZERO
	kills = 0
	if death_overlay != null:
		death_overlay.visible = false
	if fx != null:
		fx.clear_all()
	if player != null:
		player.reset_full(PLAYER_SPAWN)
	if enemy != null:
		enemy.reset_full(ENEMY_SPAWN)
	_update_hud()

# ---- Signal handlers ---------------------------------------------------------
func _on_player_hit_landed(swing: Dictionary, damage: float, contact: Vector2, was_buffed: bool) -> void:
	var kind: String = String(swing.get("kind", "light"))
	var heavy_like: bool = kind == "heavy" or float(swing.get("damage", 0.0)) >= 20.0 or was_buffed
	hitstop(float(swing.get("hitstop", 0.035)) + (hitstop_counter_bonus if was_buffed else 0.0))
	shake(float(swing.get("shake", 2.2)) * (1.15 if was_buffed else 1.0), shake_duration)
	if fx == null:
		return
	var spark_col := Color("#ffdb73") if was_buffed else Color("#fff2cc")
	fx.add_spark(contact, spark_col, 1.7 if heavy_like else 1.0)
	fx.add_ring(contact, Color(1.0, 0.88, 0.55, 0.95) if was_buffed else Color(1.0, 0.97, 0.9, 0.85), 54.0 if heavy_like else 34.0)
	var num_col := Color("#ffd76a") if was_buffed else (Color("#ffb3bd") if kind == "heavy" else Color("#ffffff"))
	fx.add_text(contact + Vector2(0.0, -22.0), str(int(round(damage))), num_col, 20 if heavy_like else 14, 0.65)

func _on_player_hurt(amount: float, contact: Vector2) -> void:
	hitstop(hitstop_player_hit)
	shake(player_hit_shake, shake_duration)
	if fx == null:
		return
	fx.add_spark(contact, Color("#ff6b7a"), 1.3)
	fx.add_text(player.global_position + Vector2(0.0, -74.0), "-%d" % int(round(amount)), Color("#ff6b7a"), 16, 0.6)

func _on_player_parried(attacker_x: float) -> void:
	hitstop(hitstop_parry)
	shake(parry_shake, shake_duration)
	if fx == null:
		return
	var p: Vector2 = player.global_position + Vector2(0.0, -34.0)
	fx.add_ring(p, Color("#9fe8ff"), 64.0)
	fx.add_spark(p + Vector2(signf(attacker_x - player.global_position.x) * 18.0, 0.0), Color("#c9f4ff"), 1.6)
	fx.add_text(player.global_position + Vector2(0.0, -80.0), "パリィ", Color("#9fe8ff"), 16, 0.7)

func _on_player_dodged() -> void:
	hitstop(hitstop_dodge)
	if fx == null:
		return
	fx.add_text(player.global_position + Vector2(0.0, -80.0), "見切り", Color("#8fe9ff"), 16, 0.7)
	fx.add_ring(player.global_position + Vector2(0.0, -30.0), Color("#8fe9ff"), 54.0, 0.26)

func _on_player_landed(pos: Vector2, impact: float) -> void:
	if impact > 260.0 and fx != null:
		fx.add_ring(pos, Color(0.85, 0.9, 1.0, 0.45), 26.0, 0.14)

func _on_player_died() -> void:
	shake(6.0, 0.22)
	hitstop(0.06)
	if death_overlay != null:
		death_overlay.visible = true

func _on_enemy_died(pos: Vector2) -> void:
	kills += 1
	shake(kill_shake, shake_duration)
	if fx == null:
		return
	fx.add_ring(pos + Vector2(0.0, -30.0), Color("#ff8a9a"), 78.0, 0.32)
	fx.add_spark(pos + Vector2(0.0, -30.0), Color("#ffd0d6"), 1.8)

# ---- HUD ---------------------------------------------------------------------
func _make_label(text: String, pos: Vector2, size_px: int, color: Color, width: float = -1.0, align: int = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var l := Label.new()
	l.text = text
	if font != null:
		l.add_theme_font_override("font", font)
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.06, 0.85))
	l.add_theme_constant_override("outline_size", 3)
	l.position = pos
	if width > 0.0:
		l.size = Vector2(width, size_px + 8.0)
	l.horizontal_alignment = align
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l

func _make_rect(pos: Vector2, size_px: Vector2, color: Color) -> ColorRect:
	var r := ColorRect.new()
	r.position = pos
	r.size = size_px
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r

func _build_hud() -> void:
	hud_layer = CanvasLayer.new()
	hud_layer.name = "HUD"
	hud_layer.layer = 10
	add_child(hud_layer)

	hud_layer.add_child(_make_label("刃響 — BLADE ECHO  [GREYBOX]", Vector2(10, 5), 13, Color("#e8ecff")))

	# Player HP
	hud_layer.add_child(_make_rect(Vector2(10, 27), Vector2(HP_BAR_W + 4.0, 14.0), Color("#0a0d18")))
	hud_layer.add_child(_make_rect(Vector2(12, 29), Vector2(HP_BAR_W, 10.0), Color("#2a3350")))
	hp_fill = _make_rect(Vector2(12, 29), Vector2(HP_BAR_W, 10.0), Color("#5fd68f"))
	hud_layer.add_child(hp_fill)
	hp_label = _make_label("HP 100 / 100", Vector2(180, 24), 12, Color("#dfe6ff"))
	hud_layer.add_child(hp_label)

	# Enemy HP
	enemy_label = _make_label("敵 HP 60 / 60", Vector2(340, 24), 12, Color("#ffd9dd"), 122.0, HORIZONTAL_ALIGNMENT_RIGHT)
	hud_layer.add_child(enemy_label)
	hud_layer.add_child(_make_rect(Vector2(466, 27), Vector2(ENEMY_BAR_W + 4.0, 14.0), Color("#0a0d18")))
	hud_layer.add_child(_make_rect(Vector2(468, 29), Vector2(ENEMY_BAR_W, 10.0), Color("#3a2130")))
	enemy_fill = _make_rect(Vector2(468, 29), Vector2(ENEMY_BAR_W, 10.0), Color("#ff5d6c"))
	hud_layer.add_child(enemy_fill)

	# Kills
	kills_label = _make_label("撃破 0", Vector2(470, 5), 13, Color("#ffd76a"), 160.0, HORIZONTAL_ALIGNMENT_RIGHT)
	hud_layer.add_child(kills_label)

	# Buff + debug state
	buff_label = _make_label("", Vector2(10, 45), 12, Color("#ffd76a"))
	hud_layer.add_child(buff_label)
	state_label = _make_label("", Vector2(10, 63), 11, Color("#7f8bb0"))
	hud_layer.add_child(state_label)

	# Controls / reset hint
	hud_layer.add_child(_make_label("A/D:移動  Space:ジャンプ  J/左クリック:弱  K/中クリック:強", Vector2(10, 330), 11, Color("#9aa6c8")))
	hud_layer.add_child(_make_label("L/右クリック:パリィ  Shift:回避  R:リセット  ※黄=敵の予兆 赤=斬撃", Vector2(10, 344), 11, Color("#9aa6c8")))

	# Defeat overlay
	death_overlay = Control.new()
	death_overlay.position = Vector2.ZERO
	death_overlay.size = Vector2(SCREEN_W, SCREEN_H)
	death_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_overlay.visible = false
	hud_layer.add_child(death_overlay)
	death_overlay.add_child(_make_rect(Vector2.ZERO, Vector2(SCREEN_W, SCREEN_H), Color(0.02, 0.02, 0.05, 0.66)))
	death_overlay.add_child(_make_label("無念", Vector2(0, 114), 48, Color("#ff6b7a"), SCREEN_W, HORIZONTAL_ALIGNMENT_CENTER))
	death_overlay.add_child(_make_label("R / リセットで再挑戦", Vector2(0, 192), 14, Color("#e8ecff"), SCREEN_W, HORIZONTAL_ALIGNMENT_CENTER))

func _update_hud() -> void:
	if player == null or enemy == null or hp_fill == null:
		return
	var frac: float = clampf(player.hp / maxf(player.max_hp, 0.001), 0.0, 1.0)
	hp_fill.size = Vector2(HP_BAR_W * frac, 10.0)
	hp_fill.color = Color("#5fd68f") if frac > 0.35 else Color("#ff6b6b")
	hp_label.text = "HP %d / %d" % [int(ceil(player.hp)), int(player.max_hp)]
	if enemy.is_targetable():
		var efrac: float = clampf(enemy.hp / maxf(enemy.max_hp, 0.001), 0.0, 1.0)
		enemy_fill.size = Vector2(ENEMY_BAR_W * efrac, 10.0)
		enemy_fill.color = Color("#b58cff") if enemy.is_staggered() else Color("#ff5d6c")
		enemy_label.text = "敵 HP %d / %d" % [int(ceil(enemy.hp)), int(enemy.max_hp)]
	else:
		enemy_fill.size = Vector2(0.0, 10.0)
		enemy_label.text = "敵 撃破"
	kills_label.text = "撃破 %d" % kills
	if player.buff_left > 0.0:
		var nm := "カウンター" if player.buff_kind == "counter" else "見切り"
		buff_label.text = "%s  %.1f×  残り %.1fs" % [nm, player.buff_mult, player.buff_left]
		buff_label.add_theme_color_override("font_color", Color("#ffd76a") if player.buff_kind == "counter" else Color("#8fe9ff"))
	else:
		buff_label.text = ""
	state_label.text = "player:%s  enemy:%s  time_scale:%.2f" % [player.state_name(), enemy.state_name(), Engine.time_scale]

# =============================================================================
# Inner classes (nodes built in code)
# =============================================================================

## Draws a list of [Rect2, Color, filled] items. Used as the visual body of
## player/enemy so squash & stretch only ever touches this child.
class RectVis extends Node2D:
	var rects: Array = []

	func set_rects(list: Array) -> void:
		rects = list
		queue_redraw()

	func _draw() -> void:
		for item in rects:
			var r: Rect2 = item[0]
			var c: Color = item[1]
			var filled: bool = item[2]
			if filled:
				draw_rect(r, c)
			else:
				draw_rect(r, c, false, 1.5)

class Backdrop extends Node2D:
	var room_min_x: float = 48.0
	var room_max_x: float = 592.0
	var ground_y: float = 280.0

	func _draw() -> void:
		draw_rect(Rect2(0, 0, 640, 360), Color("#0a0d18"))
		# faint moonlight band
		draw_rect(Rect2(0, 64, 640, 1), Color(1, 1, 1, 0.04))
		draw_rect(Rect2(0, 150, 640, 1), Color(1, 1, 1, 0.025))
		# floor
		draw_rect(Rect2(0, ground_y, 640, 360 - ground_y), Color("#141a2e"))
		for i in 5:
			var y: float = ground_y + 16.0 + i * 14.0
			draw_line(Vector2(0, y), Vector2(640, y), Color(1, 1, 1, 0.03), 1.0)
		draw_rect(Rect2(0, ground_y - 1.0, 640, 3.0), Color("#67739f"))
		# room bound posts (x in [48, 592])
		draw_rect(Rect2(room_min_x - 7.0, ground_y - 128.0, 3.0, 128.0), Color("#2c3654"))
		draw_rect(Rect2(room_max_x + 4.0, ground_y - 128.0, 3.0, 128.0), Color("#2c3654"))
		draw_rect(Rect2(room_min_x - 9.0, ground_y - 8.0, 7.0, 8.0), Color("#3c4a72"))
		draw_rect(Rect2(room_max_x + 2.0, ground_y - 8.0, 7.0, 8.0), Color("#3c4a72"))
		draw_rect(Rect2(room_min_x - 9.0, ground_y - 132.0, 7.0, 5.0), Color("#3c4a72"))
		draw_rect(Rect2(room_max_x + 2.0, ground_y - 132.0, 7.0, 5.0), Color("#3c4a72"))

class FxLayer extends Node2D:
	var sparks: Array = []
	var rings: Array = []
	var pops: Array = []
	var font: Font = null
	var spark_life: float = 0.20
	var ring_life: float = 0.24
	var number_life: float = 0.6

	func clear_all() -> void:
		for p in pops:
			var lbl: Label = p["label"]
			if is_instance_valid(lbl):
				lbl.queue_free()
		sparks.clear()
		rings.clear()
		pops.clear()
		queue_redraw()

	func add_spark(pos: Vector2, color: Color, power: float = 1.0) -> void:
		var rays: Array = []
		for i in 9:
			rays.append([randf() * TAU, randf_range(0.7, 1.25)])
		sparks.append({"pos": pos, "t": 0.0, "life": spark_life, "color": color, "power": power, "rays": rays})
		queue_redraw()

	func add_ring(pos: Vector2, color: Color, radius: float = 44.0, life: float = -1.0) -> void:
		rings.append({"pos": pos, "t": 0.0, "life": ring_life if life <= 0.0 else life, "color": color, "radius": radius})
		queue_redraw()

	func add_text(pos: Vector2, text: String, color: Color, size_px: int = 14, life: float = -1.0) -> void:
		var lbl := Label.new()
		if font != null:
			lbl.add_theme_font_override("font", font)
		lbl.add_theme_font_size_override("font_size", size_px)
		lbl.add_theme_color_override("font_color", color)
		lbl.add_theme_color_override("font_outline_color", Color(0.02, 0.03, 0.06, 0.92))
		lbl.add_theme_constant_override("outline_size", 5)
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.size = Vector2(160, 28)
		lbl.position = pos - Vector2(80, 14)
		lbl.text = text
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(lbl)
		pops.append({"label": lbl, "base": lbl.position, "t": 0.0, "life": number_life if life <= 0.0 else life})

	func _process(delta: float) -> void:
		var dirty := false
		if not sparks.is_empty():
			dirty = true
			for s in sparks:
				s["t"] += delta
			sparks = sparks.filter(func(s): return s["t"] < s["life"])
		if not rings.is_empty():
			dirty = true
			for r in rings:
				r["t"] += delta
			rings = rings.filter(func(r): return r["t"] < r["life"])
		if not pops.is_empty():
			var keep: Array = []
			for p in pops:
				p["t"] += delta
				var lbl: Label = p["label"]
				if not is_instance_valid(lbl):
					continue
				if p["t"] >= p["life"]:
					lbl.queue_free()
				else:
					var k: float = clampf(p["t"] / p["life"], 0.0, 1.0)
					lbl.position = p["base"] + Vector2(0, -26.0 * k)
					lbl.modulate.a = 1.0 - k * k
					keep.append(p)
			pops = keep
		if dirty:
			queue_redraw()

	func _draw() -> void:
		for r in rings:
			var k: float = clampf(r["t"] / r["life"], 0.0, 1.0)
			var ease_k: float = 1.0 - pow(1.0 - k, 2.0)
			var col: Color = r["color"]
			col.a *= (1.0 - k)
			draw_arc(r["pos"], r["radius"] * (0.25 + 0.75 * ease_k), 0.0, TAU, 32, col, 3.0 * (1.0 - k * 0.6), true)
		for s in sparks:
			var k: float = clampf(s["t"] / s["life"], 0.0, 1.0)
			var pos: Vector2 = s["pos"]
			var col: Color = s["color"]
			var pw: float = s["power"]
			var core := col
			core.a = 1.0 - k
			draw_circle(pos, (5.0 + 4.0 * pw) * (1.0 - k), core)
			for ray in s["rays"]:
				var dir := Vector2.from_angle(ray[0])
				var r0: float = (6.0 + 16.0 * k) * pw * ray[1]
				var r1: float = r0 + 9.0 * (1.0 - k) * pw * ray[1]
				var lc := col
				lc.a = 1.0 - k
				draw_line(pos + dir * r0, pos + dir * r1, lc, 2.0, true)

## Player: CharacterBody2D with an enum state machine, Area2D attack hitbox and
## Area2D hurtbox. Origin is at the feet (bottom of the 24x54 collision rect).
class GreyPlayer extends CharacterBody2D:
	signal hit_landed(swing: Dictionary, damage: float, contact: Vector2, was_buffed: bool)
	signal hurt_taken(amount: float, contact: Vector2)
	signal parried(attacker_x: float)
	signal dodged()
	signal died()
	signal landed(pos: Vector2, impact: float)

	enum State { IDLE, RUN, AIR, LIGHT1, LIGHT2, LIGHT3, HEAVY, DASH, PARRY, HURT, DEAD }

	var gb = null
	var room_min_x: float = 48.0
	var room_max_x: float = 592.0
	var ground_y: float = 280.0

	var state: int = State.IDLE
	var facing: int = 1
	var hp: float = 100.0
	var max_hp: float = 100.0
	var invuln_left: float = 0.0
	var dash_cd_left: float = 0.0
	var parry_cd_left: float = 0.0
	var buff_mult: float = 1.0
	var buff_left: float = 0.0
	var buff_kind: String = ""  # "counter" | "dodge" | ""
	var dash_t: float = 0.0
	var dash_dir: int = 1
	var parry_t: float = 0.0
	var hurt_t: float = 0.0
	var attack_t: float = 0.0
	var attack_swing: Dictionary = {}
	var attack_kind: String = ""
	var attack_hit_ids: Dictionary = {}
	var combo_buffer: float = 0.0
	var combo_buffer_kind: String = ""
	var coyote_left: float = 0.0
	var jump_buffer_left: float = 0.0
	var hitbox_live: bool = false
	var was_on_floor: bool = true
	var vy_before_move: float = 0.0

	# Input injection for automated checks (same path as real input).
	var _inj_just: Dictionary = {}
	var _inj_held: Dictionary = {}

	var visual: RectVis
	var shape_node: CollisionShape2D
	var hurtbox: Area2D
	var hurt_shape: CollisionShape2D
	var hitbox: Area2D
	var hitbox_shape: CollisionShape2D
	var sq_tween: Tween

	func build() -> void:
		collision_layer = 1
		collision_mask = 2
		shape_node = CollisionShape2D.new()
		var cs := RectangleShape2D.new()
		cs.size = Vector2(24.0, 54.0)
		shape_node.shape = cs
		shape_node.position = Vector2(0.0, -27.0)
		add_child(shape_node)

		visual = RectVis.new()
		visual.name = "Visual"
		add_child(visual)

		hurtbox = Area2D.new()
		hurtbox.name = "Hurtbox"
		hurtbox.collision_layer = 16
		hurtbox.collision_mask = 0
		hurtbox.monitoring = false
		hurtbox.monitorable = true
		hurtbox.set_meta("player", self)
		add_child(hurtbox)
		hurt_shape = CollisionShape2D.new()
		var hs := RectangleShape2D.new()
		hs.size = Vector2(24.0, 48.0)
		hurt_shape.shape = hs
		hurt_shape.position = Vector2(0.0, -27.0)
		hurtbox.add_child(hurt_shape)

		hitbox = Area2D.new()
		hitbox.name = "AttackHitbox"
		hitbox.collision_layer = 0
		hitbox.collision_mask = 8
		hitbox.monitoring = true
		hitbox.monitorable = false
		add_child(hitbox)
		hitbox_shape = CollisionShape2D.new()
		var asz := RectangleShape2D.new()
		asz.size = Vector2(66.0, 62.0)
		hitbox_shape.shape = asz
		hitbox_shape.position = Vector2(33.0, -34.0)
		hitbox_shape.disabled = true
		hitbox.add_child(hitbox_shape)

	# ---- test / harness hooks ------------------------------------------------
	func press(action: String) -> void:
		_inj_just[action] = true
		_inj_held[action] = maxi(_inj_held.get(action, 0), 1)

	func hold(action: String, frames: int = 1) -> void:
		_inj_held[action] = maxi(_inj_held.get(action, 0), frames)

	func _just(action: String) -> bool:
		if _inj_just.has(action):
			_inj_just.erase(action)
			return true
		return Input.is_action_just_pressed(action)

	func _held(action: String) -> bool:
		if _inj_held.get(action, 0) > 0:
			return true
		return Input.is_action_pressed(action)

	# ---- queries ---------------------------------------------------------------
	func state_name() -> String:
		match state:
			State.IDLE: return "idle"
			State.RUN: return "run"
			State.AIR: return "air"
			State.LIGHT1: return "light1"
			State.LIGHT2: return "light2"
			State.LIGHT3: return "light3"
			State.HEAVY: return "heavy"
			State.DASH: return "dash"
			State.PARRY: return "parry"
			State.HURT: return "hurt"
			State.DEAD: return "dead"
		return "?"

	func is_dead() -> bool:
		return state == State.DEAD

	func is_attack_state() -> bool:
		return state == State.LIGHT1 or state == State.LIGHT2 or state == State.LIGHT3 or state == State.HEAVY

	func get_hurt_rect() -> Rect2:
		return Rect2(global_position + Vector2(-12.0, -51.0), Vector2(24.0, 48.0))

	# ---- lifecycle ------------------------------------------------------------
	func reset_full(spawn: Vector2) -> void:
		position = spawn
		velocity = Vector2.ZERO
		state = State.IDLE
		facing = 1
		max_hp = gb.player_max_hp
		hp = max_hp
		invuln_left = 0.0
		dash_cd_left = 0.0
		parry_cd_left = 0.0
		buff_mult = 1.0
		buff_left = 0.0
		buff_kind = ""
		dash_t = 0.0
		parry_t = 0.0
		hurt_t = 0.0
		attack_t = 0.0
		attack_swing = {}
		attack_kind = ""
		attack_hit_ids.clear()
		combo_buffer = 0.0
		combo_buffer_kind = ""
		coyote_left = 0.0
		jump_buffer_left = 0.0
		hitbox_live = false
		was_on_floor = true
		vy_before_move = 0.0
		_inj_just.clear()
		_inj_held.clear()
		hitbox_shape.set_deferred("disabled", true)
		shape_node.set_deferred("disabled", false)
		hurt_shape.set_deferred("disabled", false)
		if sq_tween != null and sq_tween.is_valid():
			sq_tween.kill()
		visual.scale = Vector2.ONE
		visual.position = Vector2.ZERO
		modulate.a = 1.0
		_update_visual()

	# ---- physics ----------------------------------------------------------------
	func _physics_process(delta: float) -> void:
		invuln_left = maxf(0.0, invuln_left - delta)
		dash_cd_left = maxf(0.0, dash_cd_left - delta)
		parry_cd_left = maxf(0.0, parry_cd_left - delta)
		coyote_left = maxf(0.0, coyote_left - delta)
		jump_buffer_left = maxf(0.0, jump_buffer_left - delta)
		combo_buffer = maxf(0.0, combo_buffer - delta)
		if buff_left > 0.0:
			buff_left = maxf(0.0, buff_left - delta)
			if buff_left <= 0.0:
				buff_mult = 1.0
				buff_kind = ""

		if state == State.DEAD:
			if is_on_floor():
				velocity.x = move_toward(velocity.x, 0.0, gb.ground_friction * delta)
				velocity.y = 0.0
			else:
				velocity.y = minf(velocity.y + gb.gravity * delta, gb.max_fall_speed)
			vy_before_move = velocity.y
			move_and_slide()
			_clamp_to_room()
			_update_visual()
			_finish_frame()
			return

		if _just("jump"):
			jump_buffer_left = gb.buffer_time

		was_on_floor = is_on_floor()
		if was_on_floor:
			coyote_left = gb.coyote_time

		if state == State.IDLE or state == State.RUN or state == State.AIR:
			_neutral_input(delta)
		elif state == State.PARRY:
			parry_t += delta
			velocity.x = move_toward(velocity.x, 0.0, gb.ground_friction * delta)
			if parry_t >= gb.parry_total:
				state = State.AIR if not is_on_floor() else State.IDLE
		elif state == State.DASH:
			_process_dash(delta)
		elif state == State.HURT:
			hurt_t -= delta
			velocity.x = move_toward(velocity.x, 0.0, gb.enemy_knockback_friction * delta)
			if hurt_t <= 0.0:
				state = State.AIR if not is_on_floor() else State.IDLE
		elif is_attack_state():
			_process_attack(delta)

		if state == State.DEAD:
			# died inside an attack tick (not possible today, kept for safety)
			_finish_frame()
			return

		# gravity
		if state != State.DASH:
			if not is_on_floor():
				velocity.y = minf(velocity.y + gb.gravity * delta, gb.max_fall_speed)
			elif velocity.y > 0.0:
				velocity.y = 0.0

		# variable jump height
		if state == State.AIR and velocity.y < gb.jump_cut_velocity and not _held("jump"):
			velocity.y = gb.jump_cut_velocity

		vy_before_move = velocity.y
		move_and_slide()
		_clamp_to_room()

		if is_on_floor() and not was_on_floor:
			_on_land()

		_update_idle_or_run()
		_update_visual()
		_finish_frame()

	func _finish_frame() -> void:
		_inj_just.clear()
		if not _inj_held.is_empty():
			for k in _inj_held.keys():
				_inj_held[k] -= 1
				if _inj_held[k] <= 0:
					_inj_held.erase(k)

	func _clamp_to_room() -> void:
		if position.x < room_min_x:
			position.x = room_min_x
			if velocity.x < 0.0:
				velocity.x = 0.0
		elif position.x > room_max_x:
			position.x = room_max_x
			if velocity.x > 0.0:
				velocity.x = 0.0
		if position.y > ground_y:
			position.y = ground_y
			if velocity.y > 0.0:
				velocity.y = 0.0

	func _update_idle_or_run() -> void:
		if state == State.IDLE or state == State.RUN:
			if not is_on_floor():
				state = State.AIR
			elif absf(velocity.x) > 12.0:
				state = State.RUN
			else:
				state = State.IDLE
		elif state == State.AIR and is_on_floor():
			state = State.IDLE

	func _on_land() -> void:
		var impact: float = vy_before_move
		if impact > 200.0:
			_squash(Vector2(1.28, 0.72), 0.05, 0.14)
			landed.emit(global_position, impact)

	# ---- neutral actions --------------------------------------------------------
	func _axis() -> float:
		return (1.0 if _held("move_right") else 0.0) - (1.0 if _held("move_left") else 0.0)

	func _neutral_input(delta: float) -> void:
		var axis := _axis()

		if jump_buffer_left > 0.0 and coyote_left > 0.0:
			velocity.y = gb.jump_velocity
			jump_buffer_left = 0.0
			coyote_left = 0.0
			state = State.AIR
			_squash(Vector2(0.8, 1.25), 0.06, 0.12)

		if _just("dash") and dash_cd_left <= 0.0:
			_start_dash(axis)
			return
		if _just("parry") and parry_cd_left <= 0.0 and is_on_floor():
			_start_parry()
			return
		if _just("light_attack"):
			_start_attack("light", 0)
			return
		if _just("heavy_attack"):
			_start_attack("heavy", 0)
			return

		var target: float = axis * gb.run_speed
		if axis != 0.0:
			var accel: float = gb.acceleration_ground if is_on_floor() else gb.acceleration_air
			velocity.x = move_toward(velocity.x, target, accel * delta)
			facing = 1 if axis > 0.0 else -1
		elif is_on_floor():
			velocity.x = move_toward(velocity.x, 0.0, gb.acceleration_ground * delta)
		else:
			velocity.x = move_toward(velocity.x, 0.0, gb.acceleration_air * 0.35 * delta)

	func _start_dash(axis: float) -> void:
		dash_dir = facing
		if axis > 0.0:
			dash_dir = 1
		elif axis < 0.0:
			dash_dir = -1
		facing = dash_dir
		state = State.DASH
		dash_t = 0.0
		dash_cd_left = gb.dash_cooldown
		invuln_left = maxf(invuln_left, gb.iframe_time)
		velocity = Vector2(dash_dir * gb.dash_speed, 0.0)
		_attack_hitbox_off()
		_squash(Vector2(1.2, 0.85), 0.05, 0.12)

	func _process_dash(delta: float) -> void:
		dash_t += delta
		velocity.y = 0.0
		if dash_t >= gb.dash_duration:
			velocity.x = clampf(velocity.x, -gb.run_speed, gb.run_speed) * 0.5
			state = State.AIR if not is_on_floor() else State.IDLE
		else:
			velocity.x = dash_dir * gb.dash_speed

	func _start_parry() -> void:
		state = State.PARRY
		parry_t = 0.0
		parry_cd_left = gb.parry_cooldown
		_attack_hitbox_off()

	func _attack_hitbox_off() -> void:
		hitbox_live = false
		if hitbox_shape != null:
			hitbox_shape.set_deferred("disabled", true)

	# ---- attacks ----------------------------------------------------------------
	func _swing_for(kind: String, idx: int) -> Dictionary:
		if kind == "heavy":
			return gb.heavy_swing
		var arr: Array = gb.light_swings
		if arr.is_empty():
			return gb.heavy_swing
		return arr[clampi(idx, 0, arr.size() - 1)]

	func _start_attack(kind: String, idx: int) -> void:
		combo_buffer = 0.0
		combo_buffer_kind = ""
		var swing := _swing_for(kind, idx)
		attack_swing = swing
		attack_kind = kind
		attack_t = 0.0
		attack_hit_ids.clear()
		hitbox_live = false
		if kind == "light":
			if idx <= 0:
				state = State.LIGHT1
			elif idx == 1:
				state = State.LIGHT2
			else:
				state = State.LIGHT3
		else:
			state = State.HEAVY
		var sz := Vector2(float(swing.get("range", 66.0)), float(swing.get("height", 62.0)))
		(hitbox_shape.shape as RectangleShape2D).size = sz
		hitbox_shape.position = Vector2(facing * sz.x * 0.5, -34.0)
		hitbox_shape.set_deferred("disabled", true)
		var lunge: float = float(swing.get("lunge", 0.0))
		if lunge > 0.0:
			velocity.x = facing * lunge

	func _process_attack(delta: float) -> void:
		attack_t += delta
		var startup: float = float(attack_swing.get("startup", 0.06))
		var active: float = float(attack_swing.get("active", 0.08))
		var recover: float = float(attack_swing.get("recover", 0.13))
		var total: float = startup + active + recover

		# pre-input the next swing (buffered through active/recover)
		# light x3 is the end of the light chain, but a heavy may still follow it.
		if _just("light_attack"):
			if state != State.LIGHT3:
				combo_buffer = gb.attack_buffer_time
				combo_buffer_kind = "light"
		elif _just("heavy_attack"):
			combo_buffer = gb.attack_buffer_time
			combo_buffer_kind = "heavy"

		if attack_t >= startup and attack_t < startup + active:
			if not hitbox_live:
				hitbox_live = true
				hitbox_shape.set_deferred("disabled", false)
			_try_attack_hits()
			if state == State.DEAD or not is_attack_state():
				return
		elif attack_t >= startup + active and hitbox_live:
			hitbox_live = false
			hitbox_shape.set_deferred("disabled", true)

		if is_on_floor():
			velocity.x = move_toward(velocity.x, 0.0, 1300.0 * delta)

		if attack_t >= total:
			_attack_hitbox_off()
			if combo_buffer > 0.0:
				var k := combo_buffer_kind
				combo_buffer = 0.0
				combo_buffer_kind = ""
				if k == "light":
					var next_idx := 0
					if state == State.LIGHT1:
						next_idx = 1
					elif state == State.LIGHT2:
						next_idx = 2
					_start_attack("light", next_idx)
					return
				elif k == "heavy":
					_start_attack("heavy", 0)
					return
			state = State.AIR if not is_on_floor() else State.IDLE

	func _attack_world_rect() -> Rect2:
		var sz: Vector2 = (hitbox_shape.shape as RectangleShape2D).size
		return Rect2(hitbox_shape.global_position - sz * 0.5, sz)

	func _try_attack_hits() -> void:
		var areas := hitbox.get_overlapping_areas()
		if areas.is_empty():
			return
		for area in areas:
			if not area.has_meta("enemy"):
				continue
			var foe = area.get_meta("enemy")
			if foe == null or not is_instance_valid(foe):
				continue
			var id: int = foe.get_instance_id()
			if attack_hit_ids.has(id):
				continue
			if not foe.is_targetable():
				continue
			attack_hit_ids[id] = true
			var was_buffed: bool = buff_mult > 1.0
			var dmg_in: float = float(attack_swing.get("damage", 0.0)) * (buff_mult if was_buffed else 1.0)
			var atk := {
				"damage": dmg_in,
				"direction": float(facing),
				"knockback": Vector2(float(attack_swing.get("kb_x", 0.0)), float(attack_swing.get("kb_y", 0.0))),
				"hitstun": float(attack_swing.get("hitstun", 0.22)),
			}
			var result: Dictionary = foe.take_hit(atk)
			if String(result.get("result", "ignored")) == "ignored":
				continue
			var dealt: float = float(result.get("damage", dmg_in))
			var contact := _contact_point(foe)
			if was_buffed:
				buff_mult = 1.0
				buff_left = 0.0
				buff_kind = ""
			hit_landed.emit(attack_swing, dealt, contact, was_buffed)
			_squash(Vector2(1.12, 0.9), 0.04, 0.1)
			break

	func _contact_point(foe) -> Vector2:
		var a := _attack_world_rect()
		var b: Rect2 = foe.get_hurt_rect()
		var inter := a.intersection(b)
		if inter.size.x > 0.0 and inter.size.y > 0.0:
			return inter.get_center()
		return Vector2(foe.global_position.x - float(facing) * 17.0, foe.global_position.y - 34.0)

	# ---- incoming attacks -------------------------------------------------------
	## Returns "parried" | "dodged" | "ignored" | "hit" | "dead".
	func take_hit(atk: Dictionary) -> String:
		if state == State.DEAD:
			return "ignored"
		var src_x: float = float(atk.get("source_x", global_position.x))
		var from_sign := 1
		if src_x > global_position.x + 0.5:
			from_sign = 1
		elif src_x < global_position.x - 0.5:
			from_sign = -1

		# perfect parry: only inside the 0.16 s window of the parry stance
		if state == State.PARRY and parry_t <= gb.parry_window:
			facing = from_sign
			buff_mult = gb.counter_buff_mult
			buff_left = gb.counter_window
			buff_kind = "counter"
			invuln_left = maxf(invuln_left, 0.10)
			parried.emit(src_x)
			return "parried"

		# perfect dodge: dash i-frames
		if state == State.DASH and dash_t <= gb.iframe_time:
			buff_mult = gb.perfect_dodge_buff_mult
			buff_left = gb.perfect_dodge_buff_time
			buff_kind = "dodge"
			dodged.emit()
			return "dodged"

		if invuln_left > 0.0:
			return "ignored"

		var dmg: float = float(atk.get("damage", 0.0))
		var kb: Vector2 = atk.get("knockback", gb.enemy_knockback)
		hp = maxf(0.0, hp - dmg)
		invuln_left = gb.post_hit_invuln
		buff_mult = 1.0
		buff_left = 0.0
		buff_kind = ""
		combo_buffer = 0.0
		combo_buffer_kind = ""
		_attack_hitbox_off()
		velocity = Vector2(from_sign * kb.x, kb.y)
		if hp <= 0.0:
			state = State.DEAD
			hurt_shape.set_deferred("disabled", true)
			_squash(Vector2(1.35, 0.65), 0.05, 0.2)
			died.emit()
			return "dead"
		state = State.HURT
		hurt_t = gb.hurt_time
		_squash(Vector2(1.25, 0.78), 0.04, 0.14)
		hurt_taken.emit(dmg, Vector2(global_position.x - float(from_sign) * 12.0, global_position.y - 34.0))
		return "hit"

	# ---- visuals ------------------------------------------------------------------
	func _squash(target_scale: Vector2, t_in: float, t_out: float) -> void:
		if visual == null:
			return
		if sq_tween != null and sq_tween.is_valid():
			sq_tween.kill()
		sq_tween = create_tween()
		sq_tween.tween_property(visual, "scale", target_scale, t_in).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		sq_tween.tween_property(visual, "scale", Vector2.ONE, t_out).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	func _update_visual() -> void:
		if visual == null:
			return
		var rects: Array = []
		var dead: bool = state == State.DEAD
		var body_col := Color("#8fd8f7")
		var ink := Color("#0c1a2a")
		if dead:
			body_col = Color("#49557a")
		elif state == State.HURT:
			body_col = Color("#ffb3b3")
		elif state == State.DASH:
			body_col = Color("#e6fbff")
		elif state == State.PARRY:
			body_col = Color("#c9f6ff") if parry_t <= gb.parry_window else Color("#5d86a8")

		if invuln_left > 0.0 and state != State.DASH and not dead:
			modulate.a = 0.55 if fmod(invuln_left, 0.10) < 0.05 else 1.0
		else:
			modulate.a = 1.0

		if buff_left > 0.0 and not dead:
			var oc := Color(1.0, 0.84, 0.35, 0.95) if buff_kind == "counter" else Color(0.55, 0.92, 1.0, 0.95)
			rects.append([Rect2(-16.0, -58.0, 32.0, 62.0), oc, false])

		# body 24x54, feet at origin
		rects.append([Rect2(-12.0, -54.0, 24.0, 54.0), body_col, true])
		rects.append([Rect2(-12.0, -54.0, 24.0, 54.0), Color(0.02, 0.03, 0.07, 0.55), false])
		# headband + facing knot
		rects.append([Rect2(-12.0, -47.0, 24.0, 5.0), ink, true])
		var knot_x: float = 4.0 if facing > 0 else -8.0
		rects.append([Rect2(knot_x, -46.0, 4.0, 6.0), Color("#ffffff") if not dead else Color("#9aa6c8"), true])
		# running feet
		if state == State.RUN:
			var ph: float = fmod(absf(position.x), 24.0) / 24.0
			var lift_a: float = 3.0 if ph < 0.5 else 0.0
			rects.append([Rect2(-9.0, -lift_a, 6.0, 4.0), body_col.darkened(0.25), true])
			rects.append([Rect2(3.0, -(3.0 - lift_a), 6.0, 4.0), body_col.darkened(0.25), true])

		if is_attack_state() and not attack_swing.is_empty():
			var su: float = float(attack_swing.get("startup", 0.06))
			var ac: float = float(attack_swing.get("active", 0.08))
			var rng: float = float(attack_swing.get("range", 66.0))
			var hgt: float = float(attack_swing.get("height", 62.0))
			if attack_t >= su and attack_t < su + ac:
				var x0: float = 2.0 if facing > 0 else -2.0 - rng
				rects.append([Rect2(x0, -34.0 - hgt * 0.5, rng, hgt), Color(1.0, 1.0, 1.0, 0.40), true])
				var edge_x: float = (x0 + rng - 6.0) if facing > 0 else x0
				rects.append([Rect2(edge_x, -38.0 - hgt * 0.5, 6.0, hgt + 8.0), Color("#fff1c2"), true])
			elif attack_t < su:
				var bx: float = -6.0 if facing > 0 else -6.0 - 30.0
				rects.append([Rect2(bx, -72.0, 30.0, 4.0), Color("#fff1c2"), true])
			else:
				var rb: float = 10.0 if facing > 0 else -10.0 - 34.0
				rects.append([Rect2(rb, -36.0, 34.0, 4.0), Color("#d8d2b8"), true])
		elif state == State.PARRY:
			var gx: float = 12.0 if facing > 0 else -16.0
			var perfect: bool = parry_t <= gb.parry_window
			if perfect:
				rects.append([Rect2(gx + float(facing) * 4.0 - 4.0, -68.0, 12.0, 52.0), Color(0.6, 0.93, 1.0, 0.25), true])
			rects.append([Rect2(gx, -64.0, 4.0, 44.0), Color("#d9f7ff") if perfect else Color("#7ea5bd"), true])
		elif not dead:
			var hx: float = 8.0 if facing > 0 else -8.0 - 26.0
			rects.append([Rect2(hx, -30.0, 26.0, 3.0), Color("#c9d4ee"), true])

		visual.set_rects(rects)

## Enemy box: CharacterBody2D with telegraph -> active slash -> recover, a
## stagger state after a parry and instant respawn after death.
class GreyEnemy extends CharacterBody2D:
	signal died(pos: Vector2)
	enum State { IDLE, APPROACH, WINDUP, ACTIVE, RECOVER, HURT, STAGGER, DEAD, RESPAWN_WAIT }

	var gb = null
	var room_min_x: float = 48.0
	var room_max_x: float = 592.0
	var ground_y: float = 280.0

	var state: int = State.IDLE
	var facing: int = -1
	var hp: float = 60.0
	var max_hp: float = 60.0
	var state_t: float = 0.0
	var attack_cd_left: float = 0.0
	var hurt_left: float = 0.0
	var stagger_left: float = 0.0
	var flash_left: float = 0.0
	var hit_done: bool = false
	var spawn_x: float = 440.0

	var visual: RectVis
	var shape_node: CollisionShape2D
	var hurtbox: Area2D
	var hurt_shape: CollisionShape2D
	var hitbox: Area2D
	var hitbox_shape: CollisionShape2D
	var sq_tween: Tween
	var shake_tween: Tween

	func build() -> void:
		collision_layer = 4
		collision_mask = 2
		shape_node = CollisionShape2D.new()
		var cs := RectangleShape2D.new()
		cs.size = Vector2(34.0, 58.0)
		shape_node.shape = cs
		shape_node.position = Vector2(0.0, -29.0)
		add_child(shape_node)

		visual = RectVis.new()
		visual.name = "Visual"
		add_child(visual)

		hurtbox = Area2D.new()
		hurtbox.name = "Hurtbox"
		hurtbox.collision_layer = 8
		hurtbox.collision_mask = 0
		hurtbox.monitoring = false
		hurtbox.monitorable = true
		hurtbox.set_meta("enemy", self)
		add_child(hurtbox)
		hurt_shape = CollisionShape2D.new()
		var hs := RectangleShape2D.new()
		hs.size = Vector2(34.0, 58.0)
		hurt_shape.shape = hs
		hurt_shape.position = Vector2(0.0, -29.0)
		hurtbox.add_child(hurt_shape)

		hitbox = Area2D.new()
		hitbox.name = "AttackHitbox"
		hitbox.collision_layer = 0
		hitbox.collision_mask = 16
		hitbox.monitoring = true
		hitbox.monitorable = false
		add_child(hitbox)
		hitbox_shape = CollisionShape2D.new()
		var asz := RectangleShape2D.new()
		asz.size = Vector2(92.0, 60.0)
		hitbox_shape.shape = asz
		hitbox_shape.position = Vector2(-52.0, -34.0)
		hitbox_shape.disabled = true
		hitbox.add_child(hitbox_shape)

	# ---- queries ---------------------------------------------------------------
	func state_name() -> String:
		match state:
			State.IDLE: return "idle"
			State.APPROACH: return "approach"
			State.WINDUP: return "windup"
			State.ACTIVE: return "active"
			State.RECOVER: return "recover"
			State.HURT: return "hurt"
			State.STAGGER: return "stagger"
			State.DEAD: return "dead"
			State.RESPAWN_WAIT: return "respawn_wait"
		return "?"

	func is_targetable() -> bool:
		return state != State.DEAD and state != State.RESPAWN_WAIT

	func is_staggered() -> bool:
		return state == State.STAGGER

	func get_hurt_rect() -> Rect2:
		return Rect2(global_position + Vector2(-17.0, -58.0), Vector2(34.0, 58.0))

	# ---- lifecycle ------------------------------------------------------------
	func reset_full(spawn: Vector2) -> void:
		position = spawn
		spawn_x = spawn.x
		velocity = Vector2.ZERO
		max_hp = gb.enemy_max_hp
		hp = max_hp
		facing = -1
		state = State.IDLE
		state_t = 0.0
		hurt_left = 0.0
		stagger_left = 0.0
		flash_left = 0.0
		hit_done = false
		attack_cd_left = gb.enemy_first_attack_delay
		visible = true
		hitbox_shape.set_deferred("disabled", true)
		shape_node.set_deferred("disabled", false)
		hurt_shape.set_deferred("disabled", false)
		if sq_tween != null and sq_tween.is_valid():
			sq_tween.kill()
		if shake_tween != null and shake_tween.is_valid():
			shake_tween.kill()
		visual.scale = Vector2.ONE
		visual.position = Vector2.ZERO
		modulate.a = 1.0
		_update_visual()

	# ---- physics ----------------------------------------------------------------
	func _physics_process(delta: float) -> void:
		if flash_left > 0.0:
			flash_left = maxf(0.0, flash_left - delta)
		if state == State.DEAD:
			return
		if state == State.RESPAWN_WAIT:
			state_t -= delta
			if state_t <= 0.0:
				_respawn()
			return

		attack_cd_left = maxf(0.0, attack_cd_left - delta)
		var player = gb.player
		var player_alive: bool = player != null and not player.is_dead()
		var dx: float = 0.0
		if player != null:
			dx = player.global_position.x - global_position.x
		var dist: float = absf(dx)

		match state:
			State.IDLE, State.APPROACH:
				if dx > 6.0:
					facing = 1
				elif dx < -6.0:
					facing = -1
				if player_alive and dist > gb.enemy_approach_stop:
					if is_on_floor():
						velocity.x = move_toward(velocity.x, float(facing) * gb.enemy_walk_speed, 900.0 * delta)
					else:
						velocity.x = move_toward(velocity.x, 0.0, 200.0 * delta)
					state = State.APPROACH
				else:
					velocity.x = move_toward(velocity.x, 0.0, 1500.0 * delta)
					state = State.IDLE
				if player_alive and attack_cd_left <= 0.0 and dist <= gb.enemy_attack_range:
					_begin_windup()
			State.WINDUP:
				state_t += delta
				velocity.x = move_toward(velocity.x, 0.0, 2000.0 * delta)
				if dx > 2.0:
					facing = 1
				elif dx < -2.0:
					facing = -1
				_align_attack_hitbox()
				if state_t >= gb.enemy_windup:
					state = State.ACTIVE
					state_t = 0.0
					hit_done = false
					hitbox_shape.set_deferred("disabled", false)
			State.ACTIVE:
				state_t += delta
				velocity.x = move_toward(velocity.x, 0.0, 2000.0 * delta)
				_try_enemy_hit(player)
				if state == State.ACTIVE and state_t >= gb.enemy_active:
					state = State.RECOVER
					state_t = 0.0
					hitbox_shape.set_deferred("disabled", true)
			State.RECOVER:
				state_t += delta
				velocity.x = move_toward(velocity.x, 0.0, 1200.0 * delta)
				if state_t >= gb.enemy_recover:
					state = State.IDLE
					state_t = 0.0
			State.HURT:
				hurt_left -= delta
				velocity.x = move_toward(velocity.x, 0.0, gb.enemy_knockback_friction * delta)
				if hurt_left <= 0.0:
					state = State.IDLE
					state_t = 0.0
			State.STAGGER:
				stagger_left -= delta
				velocity.x = move_toward(velocity.x, 0.0, gb.enemy_knockback_friction * delta)
				if stagger_left <= 0.0:
					state = State.IDLE
					state_t = 0.0

		if not is_on_floor():
			velocity.y = minf(velocity.y + gb.gravity * delta, gb.max_fall_speed)
		elif velocity.y > 0.0:
			velocity.y = 0.0
		move_and_slide()
		if position.x < room_min_x:
			position.x = room_min_x
			if velocity.x < 0.0:
				velocity.x = 0.0
		elif position.x > room_max_x:
			position.x = room_max_x
			if velocity.x > 0.0:
				velocity.x = 0.0
		if position.y > ground_y:
			position.y = ground_y
			if velocity.y > 0.0:
				velocity.y = 0.0
		_update_visual()

	func _align_attack_hitbox() -> void:
		var sz := Vector2(gb.enemy_slash_range, gb.enemy_slash_height)
		(hitbox_shape.shape as RectangleShape2D).size = sz
		hitbox_shape.position = Vector2(float(facing) * (sz.x * 0.5 + 6.0), -34.0)

	func _begin_windup() -> void:
		state = State.WINDUP
		state_t = 0.0
		attack_cd_left = gb.enemy_attack_interval
		hit_done = false
		_align_attack_hitbox()
		hitbox_shape.set_deferred("disabled", true)

	func _try_enemy_hit(player) -> void:
		if hit_done or player == null:
			return
		var areas := hitbox.get_overlapping_areas()
		if areas.is_empty():
			return
		for area in areas:
			if not area.has_meta("player"):
				continue
			var p = area.get_meta("player")
			if p == null or not is_instance_valid(p):
				continue
			hit_done = true
			var res: String = p.take_hit({
				"damage": gb.enemy_damage,
				"source_x": global_position.x,
				"knockback": gb.enemy_knockback,
			})
			if res == "parried":
				_enter_stagger()
			return

	func _enter_stagger() -> void:
		state = State.STAGGER
		stagger_left = gb.enemy_stagger_time
		state_t = 0.0
		hit_done = true
		hitbox_shape.set_deferred("disabled", true)
		velocity.x = -float(facing) * 150.0
		_squash(Vector2(1.25, 0.8), 0.05, 0.18)

	# ---- taking damage ----------------------------------------------------------
	## atk: {damage, direction (player facing, -1|1), knockback: Vector2, hitstun}
	## Returns {result: "hit"|"killed"|"ignored", damage: applied damage}.
	func take_hit(atk: Dictionary) -> Dictionary:
		if state == State.DEAD or state == State.RESPAWN_WAIT:
			return {"result": "ignored", "damage": 0.0}
		var mult := 1.0
		if state == State.STAGGER:
			mult = gb.enemy_stagger_damage_mult
		var dmg: float = float(atk.get("damage", 0.0)) * mult
		hp = maxf(0.0, hp - dmg)
		flash_left = 0.09
		var dir: float = float(atk.get("direction", -1.0))
		var kb: Vector2 = atk.get("knockback", Vector2.ZERO)
		velocity.x = dir * kb.x
		if kb.y < -1.0:
			velocity.y = kb.y
		_squash(Vector2(1.22, 0.82), 0.04, 0.12)
		# target-shake: visual child only, never the body / hitbox
		if shake_tween != null and shake_tween.is_valid():
			shake_tween.kill()
		visual.position = Vector2(dir * 4.0, 0.0)
		shake_tween = create_tween()
		shake_tween.tween_property(visual, "position", Vector2.ZERO, 0.09)
		if hp <= 0.0:
			_die()
			return {"result": "killed", "damage": dmg}
		if state != State.STAGGER:
			state = State.HURT
			hurt_left = float(atk.get("hitstun", 0.22))
			state_t = 0.0
			hit_done = true
			hitbox_shape.set_deferred("disabled", true)
		return {"result": "hit", "damage": dmg}

	func _die() -> void:
		state = State.RESPAWN_WAIT
		state_t = gb.enemy_respawn_delay
		hit_done = true
		hitbox_shape.set_deferred("disabled", true)
		hurt_shape.set_deferred("disabled", true)
		shape_node.set_deferred("disabled", true)
		velocity = Vector2.ZERO
		visible = false
		died.emit(global_position)

	func _respawn() -> void:
		hp = gb.enemy_max_hp
		max_hp = gb.enemy_max_hp
		visible = true
		shape_node.set_deferred("disabled", false)
		hurt_shape.set_deferred("disabled", false)
		hitbox_shape.set_deferred("disabled", true)
		var px: float = gb.player.global_position.x
		var target_x: float = spawn_x
		if absf(px - target_x) < 110.0:
			var side: float = -1.0 if px >= 320.0 else 1.0
			target_x = clampf(px + side * 200.0, room_min_x + 24.0, room_max_x - 24.0)
		position = Vector2(target_x, ground_y)
		velocity = Vector2.ZERO
		facing = -1 if px < position.x else 1
		state = State.IDLE
		state_t = 0.0
		hurt_left = 0.0
		stagger_left = 0.0
		flash_left = 0.0
		hit_done = false
		attack_cd_left = gb.enemy_first_attack_delay
		if sq_tween != null and sq_tween.is_valid():
			sq_tween.kill()
		if shake_tween != null and shake_tween.is_valid():
			shake_tween.kill()
		visual.scale = Vector2.ONE
		visual.position = Vector2.ZERO
		modulate.a = 1.0
		_update_visual()

	# ---- visuals ------------------------------------------------------------------
	func _squash(target_scale: Vector2, t_in: float, t_out: float) -> void:
		if visual == null:
			return
		if sq_tween != null and sq_tween.is_valid():
			sq_tween.kill()
		sq_tween = create_tween()
		sq_tween.tween_property(visual, "scale", target_scale, t_in).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		sq_tween.tween_property(visual, "scale", Vector2.ONE, t_out).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)

	func _update_visual() -> void:
		if visual == null or not visible:
			return
		var body := Color("#d6506a")
		var eye := Color("#ffe9ee")
		match state:
			State.WINDUP:
				var pulse: float = 0.5 + 0.5 * sin(state_t * 42.0)
				body = Color("#f2c14e").lerp(Color("#fff2b0"), pulse * 0.6)
				eye = Color("#241a05")
				if state_t >= gb.enemy_windup - 0.10:
					body = Color("#ffe27a")
			State.ACTIVE:
				body = Color("#ff5f5f")
				eye = Color("#ffffff")
			State.STAGGER:
				var sk: float = clampf(stagger_left / maxf(gb.enemy_stagger_time, 0.001), 0.0, 1.0)
				body = Color("#8c5ad6").lerp(Color("#c9a6ff"), clampf(sk * 0.5 + 0.2 * sin(stagger_left * 30.0), 0.0, 1.0))
				eye = Color("#ffffff")
			State.HURT:
				body = Color("#ffb3c0")
				eye = Color("#2a0c12")
			State.RECOVER:
				body = Color("#b8465c")
		if flash_left > 0.0:
			body = body.lerp(Color.WHITE, 0.75)

		var rects: Array = []
		rects.append([Rect2(-17.0, -58.0, 34.0, 58.0), body, true])
		rects.append([Rect2(-17.0, -58.0, 34.0, 58.0), Color(0.02, 0.03, 0.07, 0.55), false])
		rects.append([Rect2(-10.0, -66.0, 20.0, 8.0), body.darkened(0.25), true])
		rects.append([Rect2(float(facing) * 8.0 - 3.0, -46.0, 5.0, 6.0), eye, true])

		if state == State.WINDUP:
			# "!" indicator + growing slash preview
			rects.append([Rect2(-3.0, -94.0, 6.0, 15.0), Color("#ffd84d"), true])
			rects.append([Rect2(-3.0, -75.0, 6.0, 6.0), Color("#ffd84d"), true])
			var grow: float = clampf(state_t / maxf(gb.enemy_windup, 0.001), 0.0, 1.0)
			var pw: float = gb.enemy_slash_range * (0.25 + 0.75 * grow)
			var px0: float = 6.0 if facing > 0 else -6.0 - pw
			rects.append([Rect2(px0, -34.0 - gb.enemy_slash_height * 0.5, pw, gb.enemy_slash_height), Color(1.0, 0.82, 0.3, 0.10 + 0.14 * grow), true])
		elif state == State.ACTIVE:
			var sw: float = gb.enemy_slash_range
			var sx0: float = 6.0 if facing > 0 else -6.0 - sw
			rects.append([Rect2(sx0, -34.0 - gb.enemy_slash_height * 0.5, sw, gb.enemy_slash_height), Color(1.0, 0.25, 0.25, 0.55), true])
			rects.append([Rect2(sx0, -37.0 - gb.enemy_slash_height * 0.5, sw, 5.0), Color(1.0, 0.88, 0.88, 0.95), true])
			rects.append([Rect2(sx0, -34.0 + gb.enemy_slash_height * 0.5 - 4.0, sw, 5.0), Color(1.0, 0.88, 0.88, 0.95), true])
		elif state == State.STAGGER:
			# dizzy markers orbiting the head
			var ox: float = sin(stagger_left * 16.0) * 13.0
			rects.append([Rect2(ox - 3.0, -84.0, 6.0, 6.0), Color("#ffe27a"), true])
			rects.append([Rect2(-ox - 3.0, -90.0, 6.0, 6.0), Color("#ffe27a"), true])

		# HP bar above the head
		if state != State.RESPAWN_WAIT and state != State.DEAD:
			var frac: float = clampf(hp / maxf(max_hp, 0.001), 0.0, 1.0)
			rects.append([Rect2(-20.0, -110.0, 40.0, 6.0), Color(0.05, 0.06, 0.1, 0.85), true])
			rects.append([Rect2(-19.0, -109.0, 38.0 * frac, 4.0), Color("#b58cff") if state == State.STAGGER else Color("#ff5d6c"), true])

		visual.set_rects(rects)
