class_name Player
extends CharacterBody2D
## Side-scrolling sword-action player (CONTRACT.md §6.2, CONTRACT_V2.md §3–§6).
## Owns HP, resolve, heal charges, buffs and the full combat state machine.
## Physics body: layer 1 (player_body) / mask 2 (world); feet at the node origin.
## Stage owns spawning, bookkeeping and stage flow. The Player owns all of its own
## feedback (hit sparks, damage numbers, hitstop/shake requests, SFX, haptics,
## target flash/shake) and resolves melee hits through its AttackArea (Area2D).

signal hp_changed(hp: float, max_hp: float)
signal resolve_changed(resolve: float)
signal heal_changed(charges: int, max_charges: int)

enum State { IDLE, RUN, AIR, LIGHT1, LIGHT2, LIGHT3, HEAVY, DASH, PARRY, HURT, HEAL, ULTIMATE, DEAD }

# =============================================================================
# Exported tuning (CONTRACT_V2.md §4) — scene-root values are the source of truth.
# =============================================================================

@export_group("Movement")
@export var run_speed: float = 235.0
@export var jump_velocity: float = -520.0
@export var gravity: float = 1500.0
@export var acceleration_ground: float = 3200.0
@export var acceleration_air: float = 2200.0
@export var jump_cut_velocity: float = -230.0
@export var coyote_time: float = 0.09
@export var buffer_time: float = 0.13

@export_group("Dash")
@export var dash_speed: float = 560.0
@export var dash_duration: float = 0.17
@export var dash_cooldown: float = 0.36
@export var base_iframes: float = 0.22
@export var iframe_per_level: float = 0.02
@export var dash_ghost_interval: float = 0.045

@export_group("Parry")
@export_range(0.05, 0.6, 0.01) var parry_total: float = 0.34
@export_range(0.0, 1.0, 0.01) var parry_cooldown: float = 0.32
@export_range(0.2, 3.0, 0.05) var counter_window: float = 1.4
@export var parry_resolve: float = 12.0
@export var parry_hitstop: float = 0.09
@export var parry_shake: float = 4.0

@export_group("Heal")
@export_range(0.1, 2.0, 0.01) var heal_time: float = 0.6
@export_range(0.05, 1.9, 0.01) var heal_commit_time: float = 0.30
@export var heal_amount: float = 45.0

@export_group("Hurt")
@export var post_hit_invuln: float = 0.55
@export var hurt_time: float = 0.22
@export var hurt_hitstop: float = 0.03
@export var hurt_shake: float = 5.0

@export_group("Ultimate")
@export var ultimate_cost: float = 100.0
@export var ultimate_duration: float = 0.7
@export var ultimate_radius: float = 190.0
@export var ultimate_damage: float = 70.0
@export var ultimate_posture: float = 50.0
@export var ultimate_tick_times: Array[float] = [0.10, 0.24, 0.38, 0.54]

@export_group("Attacks")
## Light combo table. startup / active / recover are scaled by 1.0 / stance.speed_mult.
## knockback.x is "forward" (multiplied by facing at hit time).
@export var light_swings: Array[Dictionary] = [
	{
		"state": "light1", "kind": "light", "startup": 0.06, "active": 0.08, "recover": 0.13,
		"range": 66.0, "height": 62.0, "damage": 12.0, "posture": 10.0, "resolve": 3.5,
		"hitstop": 0.035, "shake": 2.2, "knockback": Vector2(60.0, 0.0), "hitstun": 0.22, "fx_scale": 0.95,
	},
	{
		"state": "light2", "kind": "light", "startup": 0.06, "active": 0.08, "recover": 0.14,
		"range": 70.0, "height": 62.0, "damage": 13.0, "posture": 10.0, "resolve": 3.5,
		"hitstop": 0.04, "shake": 2.4, "knockback": Vector2(75.0, -10.0), "hitstun": 0.24, "fx_scale": 1.02,
	},
	{
		"state": "light3", "kind": "light", "startup": 0.09, "active": 0.10, "recover": 0.20,
		"range": 86.0, "height": 62.0, "damage": 20.0, "posture": 22.0, "resolve": 3.5,
		"hitstop": 0.065, "shake": 4.5, "knockback": Vector2(260.0, -80.0), "hitstun": 0.40, "fx_scale": 1.28,
	},
]
@export var heavy_swing: Dictionary = {
	"state": "heavy", "kind": "heavy", "startup": 0.20, "active": 0.10, "recover": 0.22,
	"range": 102.0, "height": 68.0, "damage": 26.0, "posture": 30.0, "resolve": 6.0,
	"hitstop": 0.07, "shake": 5.5, "knockback": Vector2(360.0, -110.0), "hitstun": 0.45, "fx_scale": 1.45,
}

@export_group("Perfect Dodge")
@export var perfect_dodge_resolve: float = 8.0
@export var perfect_dodge_hitstop: float = 0.035
@export var perfect_dodge_buff_time: float = 1.5
@export var perfect_dodge_buff_mult: float = 1.5

@export_group("Animation")
## Idle metadata is 6 frames @ 7 fps (~0.86 s); the override slows the loop to ~1.6 s.
@export var idle_fps_override: float = 3.75

# =============================================================================
# Constants (not exported tuning)
# =============================================================================

const FLOOR_Y := 0.0
const MAX_RESOLVE := 100.0
const TIME_EPS := 0.0001
const ULTIMATE_CANCEL_INVULN := 0.06

const PARRY_WINDOW_PER_LEVEL := 0.015
const PARRY_SUCCESS_RECOVERY := 0.07
const PARRY_COUNTER_PER_LEVEL := 0.15
const RESOLVE_GAIN_PER_LEVEL := 0.12
const DAMAGE_PER_ATTACK_LEVEL := 0.08

# Physics layers (CONTRACT_V2.md §3): bit N = 1 << (N - 1).
const LAYER_PLAYER_BODY := 1
const MASK_WORLD := 2
const LAYER_PLAYER_HURTBOX := 16
const MASK_ENEMY_HURTBOX := 8

# Collision shapes (local to the feet origin).
const BODY_SIZE := Vector2(24.0, 54.0)
const BODY_CENTER := Vector2(0.0, -27.0)
const HURT_SIZE := Vector2(24.0, 48.0)
const HURT_CENTER := Vector2(0.0, -27.0)
const HURT_DASH_SIZE := Vector2(14.0, 34.0)
const HURT_DASH_CENTER := Vector2(0.0, -20.0)
const ATTACK_DEFAULT_SIZE := Vector2(66.0, 62.0)
const ATTACK_DEFAULT_CENTER := Vector2(0.0, -27.0)

# Visual constants.
const SPRITE_JSON_PATH := "res://assets/sprites/sprites.json"
const HIT_FLASH_SHADER_PATH := "res://resources/shaders/hit_flash.gdshader"
const HIT_FLASH_COLOR := Color(1.0, 0.94, 0.92)
const DEFAULT_STANCE_COLOR := Color(0.498, 0.906, 1.0)
const GOLD := Color(1.0, 0.82, 0.45)
const HEAVY_COLOR := Color(1.0, 0.72, 0.42)
const CYAN := Color(0.72, 0.95, 1.0)
const CRIMSON := Color(0.886, 0.231, 0.306)
const HEAL_COLOR := Color(0.498, 0.878, 0.627)
const DUST_COLOR := Color(0.82, 0.84, 0.9, 0.8)
const HURT_SPARK_COLOR := Color(0.95, 0.42, 0.46)
const HURT_NUMBER_COLOR := Color(0.95, 0.38, 0.44)

# =============================================================================
# Public contract properties
# =============================================================================

var stage = null
var facing: int = 1
var hp: float = 100.0
var max_hp: float = 100.0
var resolve: float = 0.0
var heal_charges: int = 2
var max_heal_charges: int = 2
var stance: Dictionary = {}
var is_dead: bool = false
var state: State = State.IDLE
var invuln_left: float = 0.0

# Extra public state (read by tests / other systems).
var parry_window_left: float = 0.0
var parry_timer: float = 0.0
var dash_iframes_left: float = 0.0
var counter_buff: float = 0.0
var perfect_dodge_buff: float = 0.0
var on_ground: bool = true
var dash_cooldown_left: float = 0.0
var parry_cooldown_left: float = 0.0
var coyote_left: float = 0.0

# =============================================================================
# Internal state
# =============================================================================

var _initialized: bool = false
var _state_time: float = 0.0
var _dash_timer: float = 0.0
var _dash_dir: int = 1
var _ghost_timer: float = 0.0
var _air_dash_used: bool = false
var _perfect_dodge_done: bool = false
var _ult_ticks_done: int = 0
var _heal_committed: bool = false

var _buf_jump: float = 0.0
var _buf_light: float = 0.0
var _buf_heavy: float = 0.0
var _buf_dash: float = 0.0
var _buf_parry: float = 0.0
var _buf_heal: float = 0.0
var _buf_ult: float = 0.0
var _queued_light: bool = false
var _queued_heavy: bool = false
var _queued_jump: bool = false
var _ult_armed: bool = false
var _heal_armed: bool = false

var _swing: Dictionary = {}
var _swing_index: int = 0
var _swing_kind: String = "light"
var _swing_elapsed: float = 0.0
var _swing_fired: bool = false
var _recovery_started: bool = false
var _swing_buff_resolved: bool = false
var _swing_buff_mult: float = 1.0
var _swing_buff_kind: String = ""
var _hit_ids: Dictionary = {}

var _rng := RandomNumberGenerator.new()

# Collision nodes (found in scenes/player.tscn or created for Player.new()).
var _body_shape: CollisionShape2D = null
var _hurtbox: Area2D = null
var _hurt_shape_node: CollisionShape2D = null
var _hurt_rect_shape: RectangleShape2D = null
var _attack_area: Area2D = null
var _attack_shape_node: CollisionShape2D = null
var _attack_rect_shape: RectangleShape2D = null

# Visual nodes (built in code; sprite sheet when available, placeholder otherwise).
var _visual: Node2D = null
var _sprite: Sprite2D = null
var _placeholder: _PlayerPlaceholder = null
var _sprite_ready: bool = false
var _sprite_anims: Dictionary = {}
var _anim_name: String = ""
var _anim_time: float = 0.0

# Visual feedback.
var _squash_x: float = 1.0
var _squash_y: float = 1.0
var _squash_tween: Tween = null
var _shake_left: float = 0.0
var _shake_dur: float = 0.08
var _shake_amp: float = 3.0
var _flash_tween: Tween = null
var _hit_flash_mat: ShaderMaterial = null
var _flash_mat_checked: bool = false

static var _meta_cache: Dictionary = {}
static var _meta_loaded: bool = false


class _PlayerPlaceholder extends Node2D:
	## Minimal procedural swordsman, drawn facing right; feet at local (0, 0).
	var player = null

	func _draw() -> void:
		if player == null:
			return
		var col: Color = player._stance_color()
		var ink := Color(0.078, 0.106, 0.188)
		var robe := Color(0.169, 0.208, 0.337)
		var skin := Color(0.957, 0.851, 0.722)
		var steel := Color(0.878, 0.925, 0.972)
		var st: String = String(player.get_state_name())
		if st == "air":
			st = "jump" if float(player.velocity.y) < 0.0 else "fall"
		var t: float = float(player._state_time)
		var cyc: float = float(player._anim_time)
		# Ground shadow.
		draw_rect(Rect2(-12.0, -2.0, 24.0, 3.0), Color(0.0, 0.0, 0.0, 0.35))
		var bob := 0.0
		var crouch := 0.0
		var lean := 0.0
		var leg := 0.0
		var sword := -0.6
		match st:
			"run":
				leg = sin(cyc * 18.0) * 5.0
				bob = -absf(sin(cyc * 18.0)) * 2.0
				lean = 2.0
				sword = -0.35
			"jump":
				crouch = 2.0
				sword = -1.0
				leg = -3.0
			"fall":
				sword = -0.2
				leg = 3.0
			"dash":
				lean = 6.0
				crouch = 5.0
				sword = -0.1
				leg = -4.0
			"light1":
				sword = lerpf(-2.2, 0.3, clampf(t / 0.14, 0.0, 1.0))
			"light2":
				sword = lerpf(1.1, -0.45, clampf(t / 0.14, 0.0, 1.0))
				lean = 2.0
			"light3":
				sword = lerpf(-2.5, 0.65, clampf(t / 0.20, 0.0, 1.0))
				lean = 4.0
			"heavy":
				if t < 0.20:
					sword = lerpf(-0.4, -2.6, clampf(t / 0.20, 0.0, 1.0))
					crouch = 2.0
				else:
					sword = lerpf(-2.6, 0.7, clampf((t - 0.20) / 0.22, 0.0, 1.0))
					lean = 5.0
					crouch = 3.0
			"parry":
				sword = -1.95
				crouch = 1.0
			"hurt":
				lean = -4.0
				sword = -0.05
				crouch = 1.0
			"heal":
				sword = -1.4
				crouch = 2.0
			"ultimate":
				sword = -1.57 + sin(cyc * 36.0) * 0.55
				bob = -2.0 + sin(cyc * 20.0) * 1.0
			"dead":
				draw_set_transform(Vector2(10.0, -7.0), -PI * 0.5, Vector2.ONE)
			_:
				sword = -0.6 + sin(cyc * 3.0) * 0.05
				bob = sin(cyc * 3.0) * 0.6
		var ox := lean
		var oy := bob + crouch
		# Scarf trailing behind.
		draw_rect(Rect2(-12.0 - lean * 1.4, -33.0 + oy, 8.0, 4.0), col.darkened(0.15))
		# Legs.
		draw_rect(Rect2(-5.0 + leg * 0.6 + ox, -17.0 + oy, 4.0, maxf(2.0, 17.0 - oy - leg * 0.15)), ink)
		draw_rect(Rect2(1.0 - leg * 0.6 + ox, -17.0 + oy, 4.0, maxf(2.0, 17.0 - oy + leg * 0.15)), ink)
		# Torso, sash, shoulders.
		draw_rect(Rect2(-7.0 + ox, -34.0 + oy, 14.0, 18.0), robe)
		draw_rect(Rect2(-7.0 + ox, -22.0 + oy, 14.0, 3.0), col)
		draw_rect(Rect2(-8.0 + ox, -36.0 + oy, 16.0, 4.0), ink)
		# Head, hair, headband, eye.
		draw_rect(Rect2(-5.0 + ox, -46.0 + oy, 10.0, 10.0), skin)
		draw_rect(Rect2(-6.0 + ox, -48.0 + oy, 12.0, 4.0), ink)
		draw_rect(Rect2(-6.0 + ox, -43.0 + oy, 12.0, 2.0), col)
		draw_rect(Rect2(1.0 + ox, -41.0 + oy, 2.0, 2.0), ink)
		# Sword arm.
		var shoulder := Vector2(2.0 + ox, -29.0 + oy)
		var dir := Vector2(cos(sword), sin(sword))
		var hand := shoulder + dir * 9.0
		var tip := shoulder + dir * 32.0
		draw_line(shoulder, hand, robe.lightened(0.2), 4.0, false)
		draw_line(hand - dir * 4.0, hand + dir * 3.0, Color(0.95, 0.82, 0.51), 3.0, false)
		draw_line(hand, tip, steel, 3.0, false)
		draw_line(hand + dir * 2.0, tip, Color(1.0, 1.0, 1.0), 1.0, false)
		if st.begins_with("light") or st == "heavy":
			draw_arc(shoulder, 30.0, sword - 0.85, sword + 0.15, 8, Color(col.r, col.g, col.b, 0.5), 3.0, false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _init() -> void:
	collision_layer = LAYER_PLAYER_BODY
	collision_mask = MASK_WORLD
	_rng.randomize()
	_ensure_visuals()


func _ready() -> void:
	_ensure_collision_nodes()
	_ensure_visuals()
	_ensure_stance()
	_apply_visual_scale()
	_sync_hurt_shape()
	_sync_attack_area()
	_anim_name = _anim_name_for_state(state)
	_refresh_anim_frame()


func _exit_tree() -> void:
	# Never leave a pad rumbling after the player leaves the tree.
	if _vibration_enabled() and not Input.get_connected_joypads().is_empty():
		Input.start_joy_vibration(0, 0.0, 0.0, 0.0)


func _process(delta: float) -> void:
	# Target shake uses unscaled real time so it still animates during hitstop.
	if _shake_left <= 0.0:
		return
	var dt: float = delta / maxf(Engine.time_scale, 0.001)
	_shake_left = maxf(0.0, _shake_left - dt)
	if _visual == null or not is_instance_valid(_visual):
		return
	if _shake_left <= 0.0 or _reduce_motion():
		_visual.position = Vector2.ZERO
		return
	var k: float = clampf(_shake_left / maxf(_shake_dur, 0.001), 0.0, 1.0)
	_visual.position = Vector2(_rng.randf_range(-_shake_amp, _shake_amp), _rng.randf_range(-_shake_amp, _shake_amp)) * k


# =============================================================================
# Contract API
# =============================================================================

## Called by Stage before or right after add_child; safe in both cases and repeatable.
func setup(p_stage) -> void:
	stage = p_stage
	_ensure_collision_nodes()
	_ensure_visuals()
	stance = _read_stance()
	_refresh_derived()
	if not _initialized:
		_initialized = true
		hp = max_hp
		resolve = 0.0
		heal_charges = max_heal_charges
	_anim_name = _anim_name_for_state(state)
	_refresh_anim_frame()


## World-space hurtbox (24x48 centred at y-27; 14x34 while dashing).
func get_hurt_rect() -> Rect2:
	var size: Vector2 = HURT_SIZE
	var center: Vector2 = HURT_CENTER
	if state == State.DASH:
		size = HURT_DASH_SIZE
		center = HURT_DASH_CENTER
	return Rect2(global_position + center - size * 0.5, size)


## Returns "ignored" | "dodged" | "parried" | "hit" | "dead".
## Order: dead / training -> parry window -> dash i-frames -> other invulnerability -> damage.
func take_hit(attack: Dictionary) -> String:
	if is_dead or state == State.DEAD:
		return "ignored"
	if _is_training():
		return "ignored"
	if not (attack is Dictionary):
		attack = {}
	var dmg: float = maxf(0.0, float(attack.get("damage", 0.0)))
	var parryable: bool = bool(attack.get("parryable", true))
	var source: String = String(attack.get("source", "melee"))
	var attacker = attack.get("attacker", null)
	var kb_raw = attack.get("knockback", Vector2.ZERO)
	var kb_vec: Vector2 = kb_raw if kb_raw is Vector2 else Vector2.ZERO

	# 1. Parry (checked before i-frames so a parry always counts as a parry).
	if state == State.PARRY and parry_window_left > 0.0 and parryable and source != "zone":
		_resolve_parry(attacker)
		return "parried"

	# 2. Dash i-frames -> perfect dodge (once per dash).
	if state != State.ULTIMATE and dash_iframes_left > 0.0:
		if not _perfect_dodge_done:
			_perfect_dodge_done = true
			_resolve_perfect_dodge()
		return "dodged"

	# 3. Any other invulnerability.
	if invuln_left > 0.0 or state == State.ULTIMATE:
		return "ignored"

	# 4. Apply the hit.
	return _apply_damage(dmg, kb_vec, source, attacker)


func is_invulnerable() -> bool:
	return is_dead or invuln_left > 0.0 or dash_iframes_left > 0.0 or state == State.ULTIMATE


## True while the parry state is inside its active (perfect) window.
func is_parrying() -> bool:
	return state == State.PARRY and parry_window_left > 0.0


## Adds resolve scaled by upgrades and stance; clamped to 0..100.
func add_resolve(amount: float) -> void:
	if is_dead or amount == 0.0:
		return
	_ensure_stance()
	var gain: float = amount * _resolve_gain_mult()
	var before: float = resolve
	resolve = clampf(resolve + gain, 0.0, MAX_RESOLVE)
	if not is_equal_approx(resolve, before):
		resolve_changed.emit(resolve)


## Full HP, 0 resolve, full heal charges, cleared buffs / state / timers.
func reset_for_stage() -> void:
	_ensure_collision_nodes()
	stance = _read_stance()
	_refresh_derived()
	hp = max_hp
	resolve = 0.0
	heal_charges = max_heal_charges
	is_dead = false
	invuln_left = 0.0
	dash_iframes_left = 0.0
	parry_cooldown_left = 0.0
	dash_cooldown_left = 0.0
	parry_window_left = 0.0
	parry_timer = 0.0
	counter_buff = 0.0
	perfect_dodge_buff = 0.0
	velocity = Vector2.ZERO
	_dash_timer = 0.0
	_air_dash_used = false
	_perfect_dodge_done = false
	_ult_ticks_done = 0
	_clear_buffers()
	_clear_combat_state()
	_reset_visual_feedback()
	on_ground = is_on_floor() or position.y >= FLOOR_Y - 0.01
	coyote_left = coyote_time if on_ground else 0.0
	_initialized = true
	_enter_state(State.IDLE)
	_sync_hurt_shape()
	_sync_attack_area()
	hp_changed.emit(hp, max_hp)
	resolve_changed.emit(resolve)
	heal_changed.emit(heal_charges, max_heal_charges)


## Damage multiplier for the next hit from the counter / perfect-dodge buff (1.0 when none).
func get_buff_mult() -> float:
	_ensure_stance()
	var m := 1.0
	if counter_buff > 0.0:
		m = maxf(m, _counter_multiplier())
	if perfect_dodge_buff > 0.0:
		m = maxf(m, perfect_dodge_buff_mult)
	return m


## Lower-case state key, e.g. "idle", "light1", "air", "dead".
func get_state_name() -> String:
	return _state_key(int(state))


static func _state_key(s: int) -> String:
	var keys: Array = State.keys()
	if s >= 0 and s < keys.size():
		return String(keys[s]).to_lower()
	return "idle"


# =============================================================================
# Derived stats
# =============================================================================

func _ensure_stance() -> void:
	if stance.is_empty():
		stance = _read_stance()


func _read_stance() -> Dictionary:
	if Game != null and Game.has_method("selected_stance"):
		var s = Game.selected_stance()
		if s is Dictionary and not (s as Dictionary).is_empty():
			return s
	var table = GameData.STANCES
	if table is Dictionary and (table as Dictionary).has("shippu"):
		return table["shippu"]
	return {
		"id": "shippu", "color": DEFAULT_STANCE_COLOR, "damage_mult": 1.0, "speed_mult": 1.0,
		"posture_mult": 1.0, "parry_window": 0.16, "counter_mult": 1.4,
		"dash_iframe_bonus": 0.0, "resolve_mult": 1.0,
	}


func _refresh_derived() -> void:
	max_hp = 100.0 + 15.0 * float(Game.upgrade_level("vitality"))
	max_heal_charges = 2 + int(Game.upgrade_level("heal"))
	if hp <= 0.0 or hp > max_hp:
		hp = max_hp
	resolve = clampf(resolve, 0.0, MAX_RESOLVE)
	heal_charges = clampi(heal_charges, 0, max_heal_charges)


func _stance_color() -> Color:
	_ensure_stance()
	var c = stance.get("color", DEFAULT_STANCE_COLOR)
	return c if c is Color else DEFAULT_STANCE_COLOR


func _damage_mult() -> float:
	_ensure_stance()
	return (1.0 + DAMAGE_PER_ATTACK_LEVEL * float(Game.upgrade_level("attack"))) * float(stance.get("damage_mult", 1.0))


func _speed_mult() -> float:
	_ensure_stance()
	return maxf(0.25, float(stance.get("speed_mult", 1.0)))


func _posture_mult() -> float:
	_ensure_stance()
	return float(stance.get("posture_mult", 1.0))


func _resolve_gain_mult() -> float:
	_ensure_stance()
	return (1.0 + RESOLVE_GAIN_PER_LEVEL * float(Game.upgrade_level("resolve"))) * float(stance.get("resolve_mult", 1.0))


func _parry_window_duration() -> float:
	_ensure_stance()
	return float(stance.get("parry_window", 0.16)) + PARRY_WINDOW_PER_LEVEL * float(Game.upgrade_level("parry"))


func _dash_iframe_duration() -> float:
	_ensure_stance()
	return base_iframes + float(stance.get("dash_iframe_bonus", 0.0)) + iframe_per_level * float(Game.upgrade_level("dash"))


func _counter_multiplier() -> float:
	_ensure_stance()
	return float(stance.get("counter_mult", 1.4)) + PARRY_COUNTER_PER_LEVEL * float(Game.upgrade_level("counter"))


func _run_speed() -> float:
	return run_speed * _speed_mult()


func _is_training() -> bool:
	if stage == null:
		return false
	var m = stage.get("mode")
	if m is String and String(m) == "training":
		return true
	var tm = stage.get("training_mode")
	return tm is bool and bool(tm)


func _fx() -> FXLayer:
	if stage == null:
		return null
	var f = stage.get("fx")
	if f != null and is_instance_valid(f) and f is FXLayer:
		return f as FXLayer
	return null


# =============================================================================
# Settings / audio / haptics helpers
# =============================================================================

func _setting(key: String, default_value: Variant) -> Variant:
	if Game == null:
		return default_value
	if Game.has_method("get_setting"):
		var v = Game.get_setting(key, default_value)
		return default_value if v == null else v
	var sd = Game.save_data
	if sd is Dictionary:
		var st = (sd as Dictionary).get("settings", {})
		if st is Dictionary and (st as Dictionary).has(key):
			return (st as Dictionary)[key]
	return default_value


func _reduce_motion() -> bool:
	var v = _setting("reduce_motion", false)
	return v is bool and bool(v)


func _vibration_enabled() -> bool:
	var v = _setting("vibration", true)
	return (v is bool and bool(v)) or not (v is bool)


## Local haptics helper (CONTRACT_V2.md §6.5). No-op without a pad or with vibration off.
func _rumble(weak: float, strong: float, duration: float) -> void:
	if not _vibration_enabled():
		return
	if Input.get_connected_joypads().is_empty():
		return
	Input.start_joy_vibration(0, clampf(weak, 0.0, 1.0), clampf(strong, 0.0, 1.0), maxf(0.0, duration))


func _duck_music() -> void:
	if Audio != null and Audio.has_method("duck_music"):
		Audio.duck_music()


# =============================================================================
# Collision nodes (Hurtbox Area2D + AttackArea Area2D + body shape)
# =============================================================================

func _find_child_shape(parent: Node) -> CollisionShape2D:
	if parent == null:
		return null
	for c in parent.get_children():
		if c is CollisionShape2D:
			return c as CollisionShape2D
	return null


func _ensure_rect_shape(shape_node: CollisionShape2D, default_size: Vector2) -> RectangleShape2D:
	var sh = shape_node.shape
	if sh is RectangleShape2D:
		return sh as RectangleShape2D
	var rs := RectangleShape2D.new()
	rs.size = default_size
	shape_node.shape = rs
	return rs


## Uses the nodes from scenes/player.tscn when present, and builds identical ones
## for Player.new() (tests, scratch harnesses).
func _ensure_collision_nodes() -> void:
	collision_layer = LAYER_PLAYER_BODY
	collision_mask = MASK_WORLD

	# --- Body: player_body (layer 1), collides with world (mask 2). 24x54, centre y=-27.
	if _body_shape == null or not is_instance_valid(_body_shape):
		var bn: Node = get_node_or_null("CollisionShape2D")
		if bn is CollisionShape2D:
			_body_shape = bn as CollisionShape2D
		else:
			for c in get_children():
				if c is CollisionShape2D:
					_body_shape = c as CollisionShape2D
					break
		if _body_shape == null:
			_body_shape = CollisionShape2D.new()
			_body_shape.name = "CollisionShape2D"
			add_child(_body_shape)
	_body_shape.position = BODY_CENTER
	if _body_shape.shape == null:
		var brs := RectangleShape2D.new()
		brs.size = BODY_SIZE
		_body_shape.shape = brs
	elif _body_shape.shape is RectangleShape2D:
		(_body_shape.shape as RectangleShape2D).size = BODY_SIZE

	# --- Hurtbox: player_hurtbox (layer 5 = 16), monitorable only, meta "player".
	if _hurtbox == null or not is_instance_valid(_hurtbox):
		var hn: Node = get_node_or_null("Hurtbox")
		if hn is Area2D:
			_hurtbox = hn as Area2D
		if _hurtbox == null:
			_hurtbox = Area2D.new()
			_hurtbox.name = "Hurtbox"
			add_child(_hurtbox)
	_hurtbox.collision_layer = LAYER_PLAYER_HURTBOX
	_hurtbox.collision_mask = 0
	_hurtbox.monitoring = false
	_hurtbox.monitorable = true
	_hurtbox.set_meta("player", self)
	_hurt_shape_node = _find_child_shape(_hurtbox)
	if _hurt_shape_node == null:
		_hurt_shape_node = CollisionShape2D.new()
		_hurt_shape_node.name = "CollisionShape2D"
		_hurtbox.add_child(_hurt_shape_node)
	_hurt_shape_node.position = HURT_CENTER
	_hurt_shape_node.disabled = false
	_hurt_rect_shape = _ensure_rect_shape(_hurt_shape_node, HURT_SIZE)
	if _hurt_rect_shape.size != HURT_SIZE:
		_hurt_rect_shape.size = HURT_SIZE

	# --- AttackArea: player_attack (layer 0, mask enemy_hurtbox = 8), monitoring only.
	if _attack_area == null or not is_instance_valid(_attack_area):
		var an: Node = get_node_or_null("AttackArea")
		if an is Area2D:
			_attack_area = an as Area2D
		if _attack_area == null:
			_attack_area = Area2D.new()
			_attack_area.name = "AttackArea"
			add_child(_attack_area)
	_attack_area.collision_layer = 0
	_attack_area.collision_mask = MASK_ENEMY_HURTBOX
	_attack_area.monitoring = true
	_attack_area.monitorable = false
	_attack_area.position = Vector2.ZERO
	_attack_shape_node = _find_child_shape(_attack_area)
	if _attack_shape_node == null:
		_attack_shape_node = CollisionShape2D.new()
		_attack_shape_node.name = "CollisionShape2D"
		_attack_area.add_child(_attack_shape_node)
	_attack_shape_node.position = ATTACK_DEFAULT_CENTER
	_attack_shape_node.disabled = true
	_attack_rect_shape = _ensure_rect_shape(_attack_shape_node, ATTACK_DEFAULT_SIZE)
	if _attack_rect_shape.size != ATTACK_DEFAULT_SIZE:
		_attack_rect_shape.size = ATTACK_DEFAULT_SIZE


func _sync_hurt_shape() -> void:
	if _hurt_shape_node == null or not is_instance_valid(_hurt_shape_node) or _hurt_rect_shape == null:
		return
	var is_dash: bool = state == State.DASH
	var size: Vector2 = HURT_DASH_SIZE if is_dash else HURT_SIZE
	var center: Vector2 = HURT_DASH_CENTER if is_dash else HURT_CENTER
	if _hurt_rect_shape.size != size:
		_hurt_rect_shape.size = size
	if _hurt_shape_node.position != center:
		_hurt_shape_node.position = center


func _disable_attack_area() -> void:
	if _attack_shape_node != null and is_instance_valid(_attack_shape_node):
		if not _attack_shape_node.disabled:
			_attack_shape_node.disabled = true


## Keeps the AttackArea aligned with the active swing rect (or the ultimate field).
## Enabled from swing start (startup) through the active window; disabled otherwise.
func _sync_attack_area() -> void:
	if _attack_shape_node == null or not is_instance_valid(_attack_shape_node) or _attack_rect_shape == null:
		return
	var rect := Rect2()
	var active := false
	if _is_attack_state(state) and not _swing.is_empty() and not _recovery_started:
		rect = _get_attack_rect(float(_swing.get("range", 66.0)), float(_swing.get("height", 62.0)))
		active = true
	elif state == State.ULTIMATE:
		rect = _ultimate_rect()
		active = true
	if not active:
		_disable_attack_area()
		return
	var local_pos: Vector2 = rect.position - global_position
	var center: Vector2 = local_pos + rect.size * 0.5
	if _attack_shape_node.position != center:
		_attack_shape_node.position = center
	if _attack_rect_shape.size != rect.size:
		_attack_rect_shape.size = rect.size
	if _attack_shape_node.disabled:
		_attack_shape_node.disabled = false


# =============================================================================
# Main loop
# =============================================================================

func _physics_process(delta: float) -> void:
	_tick_timers(delta)
	_sample_input(delta)
	_apply_visual_scale()

	# Dead: no input, no state machine; the body still slides / falls to the floor.
	if is_dead or state == State.DEAD:
		_state_dead(delta)
		_physics_move(delta)
		_advance_anim(delta)
		return

	_handle_actions()
	match state:
		State.IDLE, State.RUN, State.AIR:
			_state_neutral(delta)
		State.LIGHT1, State.LIGHT2, State.LIGHT3, State.HEAVY:
			_state_attack(delta)
		State.DASH:
			_state_dash(delta)
		State.PARRY:
			_state_parry(delta)
		State.HURT:
			_state_hurt(delta)
		State.HEAL:
			_state_heal(delta)
		State.ULTIMATE:
			_state_ultimate(delta)
		_:
			# Unknown state: never get stuck.
			_to_neutral()
	_sync_attack_area()
	_sync_hurt_shape()
	_physics_move(delta)
	_advance_anim(delta)


func _tick_timers(delta: float) -> void:
	invuln_left = maxf(0.0, invuln_left - delta)
	dash_iframes_left = maxf(0.0, dash_iframes_left - delta)
	dash_cooldown_left = maxf(0.0, dash_cooldown_left - delta)
	parry_cooldown_left = maxf(0.0, parry_cooldown_left - delta)
	counter_buff = maxf(0.0, counter_buff - delta)
	perfect_dodge_buff = maxf(0.0, perfect_dodge_buff - delta)
	if on_ground:
		coyote_left = coyote_time
	else:
		coyote_left = maxf(0.0, coyote_left - delta)


func _move_x() -> float:
	return Input.get_axis("move_left", "move_right")


func _is_attack_state(s: State) -> bool:
	return s == State.LIGHT1 or s == State.LIGHT2 or s == State.LIGHT3 or s == State.HEAVY


func _clear_buffers() -> void:
	_buf_jump = 0.0
	_buf_light = 0.0
	_buf_heavy = 0.0
	_buf_dash = 0.0
	_buf_parry = 0.0
	_buf_heal = 0.0
	_buf_ult = 0.0
	_queued_light = false
	_queued_heavy = false
	_queued_jump = false
	_ult_armed = false
	_heal_armed = false


func _clear_queues_only() -> void:
	_queued_light = false
	_queued_heavy = false
	_queued_jump = false


func _clear_combat_state() -> void:
	_swing = {}
	_swing_index = 0
	_swing_kind = "light"
	_swing_elapsed = 0.0
	_swing_fired = false
	_recovery_started = false
	_swing_buff_resolved = false
	_swing_buff_mult = 1.0
	_swing_buff_kind = ""
	_hit_ids.clear()
	parry_window_left = 0.0
	parry_timer = 0.0
	counter_buff = 0.0
	perfect_dodge_buff = 0.0
	_dash_timer = 0.0
	_ult_ticks_done = 0
	_heal_committed = false
	_disable_attack_area()


func _sample_input(delta: float) -> void:
	# Decay existing buffers first so a press this frame gets the full window.
	_buf_jump = maxf(0.0, _buf_jump - delta)
	_buf_light = maxf(0.0, _buf_light - delta)
	_buf_heavy = maxf(0.0, _buf_heavy - delta)
	_buf_dash = maxf(0.0, _buf_dash - delta)
	_buf_parry = maxf(0.0, _buf_parry - delta)
	_buf_heal = maxf(0.0, _buf_heal - delta)
	_buf_ult = maxf(0.0, _buf_ult - delta)
	_capture_presses()


## Latches fresh button presses into the input buffers.
## HEAL is an uncancelable commitment, so nothing is buffered while healing.
func _capture_presses() -> void:
	if state == State.HEAL or is_dead:
		return
	if Input.is_action_just_pressed("jump"):
		_buf_jump = buffer_time
		if _is_attack_state(state):
			_queued_jump = true
	if Input.is_action_just_pressed("light_attack"):
		_buf_light = buffer_time
		if _is_attack_state(state):
			_queued_light = true
	if Input.is_action_just_pressed("heavy_attack"):
		_buf_heavy = buffer_time
		if _is_attack_state(state):
			_queued_heavy = true
	if Input.is_action_just_pressed("dash"):
		_buf_dash = buffer_time
	if Input.is_action_just_pressed("parry"):
		_buf_parry = buffer_time
	if Input.is_action_just_pressed("heal"):
		_buf_heal = buffer_time
		_heal_armed = true
	if Input.is_action_just_pressed("ultimate"):
		_buf_ult = buffer_time
		_ult_armed = true


func _handle_actions() -> void:
	# HEAL cannot be canceled by jump / dash / parry / attack / ultimate:
	# buffered inputs are dropped, not executed mid-heal.
	if state == State.HEAL:
		_clear_buffers()
		return

	# Ultimate: highest priority, usable from any state except hurt / dead / ultimate.
	if _buf_ult > 0.0:
		if resolve >= ultimate_cost and state != State.ULTIMATE and state != State.HURT:
			_ult_armed = false
			_start_ultimate()
			return
		elif _ult_armed:
			_buf_ult = 0.0
			_ult_armed = false
			if state != State.ULTIMATE:
				Audio.play_sfx("sfx_error", 1.25, -10.0)

	# Dash: cancels attack startup / recovery, parry, neutral (never hurt / dead / ultimate / heal).
	if _buf_dash > 0.0 and _can_dash():
		_start_dash()
		return

	# Parry: cancels attack startup / recovery, neutral (not during its cooldown / heal).
	if _buf_parry > 0.0 and _can_parry():
		_start_parry()
		return

	# Heal: only from grounded neutral states.
	if _buf_heal > 0.0 and _can_heal():
		_buf_heal = 0.0
		if heal_charges > 0 and hp < max_hp - 0.001:
			_heal_armed = false
			_start_heal()
			return
		elif _heal_armed:
			_heal_armed = false
			Audio.play_sfx("sfx_error", 1.3, -10.0)


func _can_dash() -> bool:
	if state == State.HURT or state == State.DEAD or state == State.ULTIMATE or state == State.DASH or state == State.HEAL:
		return false
	if dash_cooldown_left > 0.0:
		return false
	if not on_ground and _air_dash_used:
		return false
	return true


func _can_parry() -> bool:
	if state == State.HURT or state == State.DEAD or state == State.ULTIMATE or state == State.DASH or state == State.PARRY or state == State.HEAL:
		return false
	if parry_cooldown_left > 0.0:
		return false
	return true


func _can_heal() -> bool:
	if not on_ground:
		return false
	return state == State.IDLE or state == State.RUN


# =============================================================================
# Neutral / movement states
# =============================================================================

func _state_neutral(delta: float) -> void:
	_state_time += delta

	# Variable jump height: releasing jump early cuts the rise.
	if not on_ground and velocity.y < jump_cut_velocity and not Input.is_action_pressed("jump"):
		velocity.y = jump_cut_velocity

	# Jump (buffered + coyote time).
	if _buf_jump > 0.0 and (on_ground or coyote_left > 0.0):
		_do_jump()

	# Attacks from neutral (ground or air).
	if _buf_heavy > 0.0:
		_start_attack(3)
		return
	if _buf_light > 0.0:
		_start_attack(0)
		return

	var mx: float = _move_x()
	if absf(mx) > 0.2:
		facing = 1 if mx > 0.0 else -1
	var target: float = mx * _run_speed()
	var accel: float = acceleration_ground if on_ground else acceleration_air
	velocity.x = move_toward(velocity.x, target, accel * delta)

	if on_ground:
		_change_state(State.RUN if absf(mx) > 0.2 else State.IDLE)
	else:
		_change_state(State.AIR)


func _do_jump() -> void:
	velocity.y = jump_velocity
	on_ground = false
	coyote_left = 0.0
	_buf_jump = 0.0
	_queued_jump = false
	_queued_light = false
	_queued_heavy = false
	_swing = {}
	_enter_state(State.AIR)
	_squash(0.86, 1.16, 0.16)


## Gravity + move_and_slide() + bounds clamp + ground refresh. Runs every physics frame.
func _physics_move(delta: float) -> void:
	if state == State.DASH and not is_dead:
		# Horizontal burst: no gravity; press gently into the floor when grounded so
		# is_on_floor() stays true, otherwise hold altitude.
		if on_ground:
			velocity.y = maxf(velocity.y, 20.0)
		else:
			velocity.y = 0.0
	else:
		velocity.y += gravity * delta
	var was_ground: bool = on_ground
	move_and_slide()
	_clamp_to_bounds()
	_refresh_ground_flags(was_ground)


func _clamp_to_bounds() -> void:
	if stage != null:
		var bounds: Vector2 = stage.get_player_bounds()
		if bounds.x < bounds.y:
			if position.x < bounds.x:
				position.x = bounds.x
				velocity.x = 0.0
			elif position.x > bounds.y:
				position.x = bounds.y
				velocity.x = 0.0
	if position.y > FLOOR_Y:
		position.y = FLOOR_Y
		if velocity.y > 0.0:
			velocity.y = 0.0


func _refresh_ground_flags(was_ground: bool) -> void:
	var grounded: bool = is_on_floor() or position.y >= FLOOR_Y - 0.01
	on_ground = grounded
	if grounded:
		_air_dash_used = false
		if not was_ground and not is_dead and state == State.AIR:
			_squash(1.18, 0.84, 0.12)


# =============================================================================
# Attacks (light combo 1-2-3, heavy) — resolved through AttackArea (Area2D)
# =============================================================================

func _swing_param(index: int) -> Dictionary:
	if index >= 3 or light_swings.is_empty():
		return heavy_swing
	return light_swings[clampi(index, 0, light_swings.size() - 1)]


func _attack_state_for_index(index: int) -> State:
	match index:
		1:
			return State.LIGHT2
		2:
			return State.LIGHT3
		3:
			return State.HEAVY
		_:
			return State.LIGHT1


func _swing_total_time(sw: Dictionary) -> float:
	if sw.is_empty():
		return 0.0
	return (float(sw.get("startup", 0.0)) + float(sw.get("active", 0.0)) + float(sw.get("recover", 0.0))) / _speed_mult()


func _start_attack(index: int) -> void:
	var sw: Dictionary = _swing_param(index)
	var mx: float = _move_x()
	if absf(mx) > 0.2:
		facing = 1 if mx > 0.0 else -1
	_swing = sw
	_swing_index = index
	_swing_kind = String(sw.get("kind", "heavy" if index >= 3 else "light"))
	_swing_elapsed = 0.0
	_swing_fired = false
	_recovery_started = false
	_swing_buff_resolved = false
	_swing_buff_mult = 1.0
	_swing_buff_kind = ""
	_hit_ids = {}
	_buf_light = 0.0
	_buf_heavy = 0.0
	_queued_light = false
	_queued_heavy = false
	_queued_jump = false
	_enter_state(_attack_state_for_index(index))
	# CONTRACT_V2.md §6.4: the sprite-sheet arcs are the primary light/heavy slash
	# visual; FXLayer.slash is NOT called for swings. AttackArea is enabled later
	# this physics frame by _sync_attack_area() (startup gives >= 3 physics frames
	# for the overlap lists to refresh before the active window opens).
	if _swing_kind == "heavy":
		Audio.play_sfx("sfx_slash_heavy", _rng.randf_range(0.96, 1.04))
	else:
		Audio.play_sfx("sfx_slash", _rng.randf_range(0.95, 1.10))


func _slash_color(kind: String) -> Color:
	var c: Color = _stance_color()
	if kind == "heavy":
		return HEAVY_COLOR
	if kind == "counter":
		return Color(1.0, 0.9, 0.62)
	if kind == "ultimate":
		return c.lerp(Color.WHITE, 0.45)
	return c.lerp(Color.WHITE, 0.25)


func _hit_color(heavy: bool, counter: bool) -> Color:
	if counter:
		return GOLD
	if heavy:
		return HEAVY_COLOR.lerp(Color.WHITE, 0.2)
	return _stance_color().lerp(Color.WHITE, 0.35)


## World-space attack rectangle for a swing (also used to place the AttackArea).
func _get_attack_rect(range_px: float, height: float) -> Rect2:
	var back := 8.0
	var origin: Vector2 = global_position
	var top: float = origin.y - height
	var bottom: float = origin.y
	if not on_ground and origin.y < FLOOR_Y:
		# Air attacks reach down to the floor so they can hit grounded enemies from any jump height.
		bottom = FLOOR_Y + 4.0
	var h: float = maxf(1.0, bottom - top)
	if facing >= 0:
		return Rect2(origin.x - back, top, range_px + back, h)
	return Rect2(origin.x - range_px, top, range_px + back, h)


## World-space square covering the ultimate radius (aligned to the AttackArea).
func _ultimate_rect() -> Rect2:
	var r: float = maxf(1.0, ultimate_radius)
	var origin: Vector2 = global_position
	return Rect2(origin.x - r, origin.y + HURT_CENTER.y - r, r * 2.0, r * 2.0)


## Contact point (CONTRACT_V2.md §6.2): centre of the intersection of the attack
## overlap region and the target hurt rect; fallback is the target hurt rect edge
## facing the attacker at chest height.
func _contact_point(attack_rect: Rect2, hurt_rect: Rect2) -> Vector2:
	return FXLayer.contact_point(attack_rect, hurt_rect, global_position.x)


func _state_attack(delta: float) -> void:
	var sw: Dictionary = _swing
	if sw.is_empty():
		_to_neutral()
		return
	_state_time += delta
	_swing_elapsed += delta

	var sp: float = 1.0 / _speed_mult()
	var t_start: float = float(sw.get("startup", 0.06)) * sp
	var t_active: float = float(sw.get("active", 0.08)) * sp
	var t_recover: float = float(sw.get("recover", 0.13)) * sp
	var t_recovery_start: float = t_start + t_active
	var t_total: float = t_recovery_start + t_recover

	# Movement during a swing: stop on the ground (heavy lunges slightly), keep air momentum.
	if on_ground:
		velocity.x = move_toward(velocity.x, 0.0, 2600.0 * delta)
		if _swing_kind == "heavy" and _swing_elapsed >= t_start and _swing_elapsed < t_recovery_start:
			velocity.x = float(facing) * 70.0 * _speed_mult()

	# Active start (at/after startup).
	if not _swing_fired and _swing_elapsed >= t_start - TIME_EPS:
		_swing_fired = true

	# Active frames: hit unresolved enemies overlapping the AttackArea.
	if _swing_fired and _swing_elapsed < t_recovery_start - TIME_EPS:
		_resolve_swing_hits(sw)

	# Recovery start.
	if not _recovery_started and _swing_elapsed >= t_recovery_start - TIME_EPS:
		_recovery_started = true

	if _recovery_started:
		# Light 1 / Light 2 recovery can be canceled into the next light or a heavy at any time.
		if state == State.LIGHT1 or state == State.LIGHT2:
			if _queued_heavy:
				_start_attack(3)
				return
			if _queued_light:
				_start_attack(_swing_index + 1)
				return
		# Jump can cancel any attack recovery (ground only; there is no double jump).
		if _queued_jump and on_ground:
			_do_jump()
			return

	# End of the swing.
	if _swing_elapsed >= t_total - TIME_EPS:
		_on_attack_end()


func _enemy_from_area(area: Area2D):
	if area == null or not is_instance_valid(area):
		return null
	var e = area.get_meta("enemy", null)
	if e == null or not is_instance_valid(e):
		return null
	if not (e is Node) or not (e as Node).is_inside_tree():
		return null
	if not e.has_method("take_hit"):
		return null
	var alive_prop = e.get("alive")
	if alive_prop is bool and not bool(alive_prop):
		return null
	return e


func _resolve_swing_hits(sw: Dictionary) -> void:
	if stage == null or _attack_area == null or not is_instance_valid(_attack_area):
		return
	var rect: Rect2 = _get_attack_rect(float(sw.get("range", 66.0)), float(sw.get("height", 62.0)))
	var fx: FXLayer = _fx()
	for area in _attack_area.get_overlapping_areas():
		var e = _enemy_from_area(area)
		if e == null:
			continue
		var id: int = e.get_instance_id()
		if _hit_ids.has(id):
			continue

		# Counter / perfect-dodge buff applies to the first landed hit of the swing
		# and is consumed only when that hit actually lands.
		var mult := 1.0
		var kind := ""
		if not _swing_buff_resolved:
			if counter_buff > 0.0:
				mult = maxf(mult, _counter_multiplier())
				kind = "counter"
			if perfect_dodge_buff > 0.0 and perfect_dodge_buff_mult > mult:
				mult = perfect_dodge_buff_mult
				kind = "counter"
		else:
			mult = _swing_buff_mult
			kind = _swing_buff_kind

		var is_counter: bool = kind == "counter"
		var is_heavy: bool = _swing_kind == "heavy"
		var dmg: float = float(sw.get("damage", 0.0)) * _damage_mult() * mult
		var posture: float = float(sw.get("posture", 0.0)) * _posture_mult()
		var kb_src = sw.get("knockback", Vector2.ZERO)
		var kb: Vector2 = kb_src if kb_src is Vector2 else Vector2.ZERO
		var hit := {
			"damage": dmg,
			"posture_damage": posture,
			"knockback": Vector2(float(facing) * kb.x, kb.y),
			"hitstun": float(sw.get("hitstun", 0.25)),
			"kind": "counter" if is_counter else _swing_kind,
			"heavy": is_heavy,
		}
		var ok = e.take_hit(self, hit)
		if ok != true:
			continue
		_hit_ids[id] = true
		if not _swing_buff_resolved:
			_swing_buff_resolved = true
			_swing_buff_mult = mult
			_swing_buff_kind = kind
			counter_buff = 0.0
			perfect_dodge_buff = 0.0

		# Contact point: intersection centre of attack rect and hurt rect.
		var hurt_rect: Rect2 = rect
		if e.has_method("get_hurt_rect"):
			var hr = e.get_hurt_rect()
			if hr is Rect2:
				hurt_rect = hr
		var c: Vector2 = _contact_point(rect, hurt_rect)
		var killed := false
		var alive_after = e.get("alive")
		if alive_after is bool:
			killed = not bool(alive_after)

		stage.add_combo(1)
		add_resolve(float(sw.get("resolve", 3.5)))
		stage.hitstop(float(sw.get("hitstop", 0.035)) + (0.03 if killed else 0.0))
		stage.shake(float(sw.get("shake", 2.2)) + (1.5 if killed else 0.0))
		var col: Color = _hit_color(is_heavy, is_counter)
		if fx != null:
			fx.hit_spark(c, is_heavy or is_counter, col, is_counter)
			fx.damage_number(c + Vector2(0.0, -22.0), dmg, col, is_counter)
		if is_heavy or is_counter:
			Audio.play_sfx("sfx_hit_heavy", _rng.randf_range(0.94, 1.06))
			_duck_music()
			_rumble(0.25, 0.5, 0.08)
		else:
			Audio.play_sfx("sfx_hit", _rng.randf_range(0.92, 1.08))


func _on_attack_end() -> void:
	if is_dead or not _is_attack_state(state):
		_to_neutral()
		return
	if _queued_heavy or _buf_heavy > 0.0:
		_start_attack(3)
	elif _queued_light or _buf_light > 0.0:
		_start_attack(0)
	else:
		_to_neutral()


# =============================================================================
# Dash / dodge
# =============================================================================

func _start_dash() -> void:
	_interrupt_parry()
	var mx: float = _move_x()
	if absf(mx) > 0.2:
		_dash_dir = 1 if mx > 0.0 else -1
	else:
		_dash_dir = facing
	facing = _dash_dir

	_swing = {}
	_swing_fired = false
	_recovery_started = false
	_clear_queues_only()
	_buf_dash = 0.0
	_dash_timer = dash_duration
	dash_iframes_left = _dash_iframe_duration()
	dash_cooldown_left = dash_cooldown
	_perfect_dodge_done = false
	if not on_ground:
		_air_dash_used = true
	_ghost_timer = 0.0
	velocity = Vector2(float(_dash_dir) * dash_speed, 0.0)
	_enter_state(State.DASH)
	_sync_hurt_shape()
	Audio.play_sfx("sfx_dodge", _rng.randf_range(0.96, 1.06))
	var fx: FXLayer = _fx()
	if fx != null:
		fx.dodge_ghost(global_position, _dash_dir, _stance_color())
		if on_ground:
			fx.spark_burst(global_position + Vector2(float(-_dash_dir) * 8.0, -4.0), DUST_COLOR, 6, 110.0)


func _state_dash(delta: float) -> void:
	_state_time += delta
	velocity = Vector2(float(_dash_dir) * dash_speed, 0.0)
	_dash_timer -= delta
	_ghost_timer -= delta
	if _ghost_timer <= 0.0:
		_ghost_timer = maxf(0.005, dash_ghost_interval)
		var fx: FXLayer = _fx()
		if fx != null:
			fx.dodge_ghost(global_position, _dash_dir, _stance_color())
	if _dash_timer <= 0.0:
		_dash_timer = 0.0
		# Carry a little momentum out of the dash.
		velocity.x = float(_dash_dir) * _run_speed() * 0.5
		_to_neutral()


# =============================================================================
# Parry
# =============================================================================

func _start_parry() -> void:
	var mx: float = _move_x()
	if absf(mx) > 0.2:
		facing = 1 if mx > 0.0 else -1
	_swing = {}
	_swing_fired = false
	_recovery_started = false
	_clear_queues_only()
	_buf_parry = 0.0
	parry_window_left = _parry_window_duration()
	parry_timer = parry_total
	_enter_state(State.PARRY)


func _interrupt_parry() -> void:
	if state == State.PARRY:
		parry_cooldown_left = maxf(parry_cooldown_left, parry_cooldown)
	parry_window_left = 0.0
	parry_timer = 0.0


func _end_parry() -> void:
	parry_window_left = 0.0
	parry_timer = 0.0
	parry_cooldown_left = parry_cooldown
	_to_neutral()


func _state_parry(delta: float) -> void:
	_state_time += delta
	parry_timer -= delta
	parry_window_left = maxf(0.0, parry_window_left - delta)
	velocity.x = move_toward(velocity.x, 0.0, 3200.0 * delta)
	if parry_timer <= 0.0:
		_end_parry()


## Player owns every piece of parry feedback (CONTRACT_V2.md §6.1):
## face attacker, attacker.on_parried(self), counter buff, resolve + combo,
## stage.on_player_parry() bookkeeping, parry_flash, hitstop/shake, SFX, duck, haptics.
func _resolve_parry(attacker) -> void:
	if attacker != null and is_instance_valid(attacker) and attacker is Node2D:
		var ax: float = (attacker as Node2D).global_position.x
		if ax > global_position.x + 1.0:
			facing = 1
		elif ax < global_position.x - 1.0:
			facing = -1
		_apply_visual_scale()
	if attacker != null and is_instance_valid(attacker):
		if attacker is Node and (attacker as Node).is_inside_tree() and attacker.has_method("on_parried"):
			attacker.on_parried(self)

	counter_buff = counter_window
	parry_window_left = 0.0
	# Short recovery after a successful parry so the counterattack comes out fast.
	parry_timer = minf(parry_timer, PARRY_SUCCESS_RECOVERY)
	if parry_timer <= 0.0:
		parry_timer = PARRY_SUCCESS_RECOVERY

	add_resolve(parry_resolve)
	var contact: Vector2 = global_position + Vector2(float(facing) * 12.0, -30.0)
	if stage != null:
		stage.add_combo(1)
		stage.on_player_parry()
		stage.hitstop(parry_hitstop)
		stage.shake(parry_shake)
	var fx: FXLayer = _fx()
	if fx != null:
		fx.parry_flash(contact)
	Audio.play_sfx("sfx_parry", _rng.randf_range(0.97, 1.04))
	_duck_music()
	_rumble(0.35, 0.75, 0.12)


## Perfect dodge ("見切り") — once per dash while dash i-frames are active.
func _resolve_perfect_dodge() -> void:
	perfect_dodge_buff = perfect_dodge_buff_time
	add_resolve(perfect_dodge_resolve)
	var col: Color = _stance_color()
	var center: Vector2 = global_position + Vector2(0.0, -30.0)
	if stage != null:
		stage.add_combo(1)
		stage.on_player_perfect_dodge()
		stage.hitstop(perfect_dodge_hitstop)
	var fx: FXLayer = _fx()
	if fx != null:
		fx.text_popup(center + Vector2(0.0, -52.0), "見切り", CYAN, 13)
		fx.dodge_ghost(global_position, facing, col)
	Audio.play_sfx("sfx_dodge", _rng.randf_range(1.18, 1.28))


# =============================================================================
# Hurt / death
# =============================================================================

## Hurtbox edge on the side facing the attacker at chest height.
## Without an attacker node the hit is assumed to come from the front (facing side).
func _hurt_contact_point(attacker) -> Vector2:
	var rect: Rect2 = get_hurt_rect()
	var chest_y: float = rect.position.y + rect.size.y * 0.5
	var side: float = float(facing)
	if attacker != null and is_instance_valid(attacker) and attacker is Node2D:
		var dx: float = global_position.x - (attacker as Node2D).global_position.x
		if absf(dx) > 0.5:
			side = signf(dx)
	return Vector2(global_position.x + side * rect.size.x * 0.5, chest_y)


func _apply_damage(dmg: float, kb_vec: Vector2, _source: String, attacker = null) -> String:
	_interrupt_parry()
	hp = maxf(0.0, hp - dmg)
	invuln_left = post_hit_invuln
	dash_iframes_left = 0.0
	_clear_buffers()
	_clear_combat_state()
	_perfect_dodge_done = false
	velocity += kb_vec

	# Player owns all "hit received" feedback (CONTRACT_V2.md §6.1 / §6.2).
	var contact: Vector2 = _hurt_contact_point(attacker)
	var center: Vector2 = global_position + Vector2(0.0, -30.0)
	if stage != null:
		stage.on_player_hit(dmg)
		stage.hitstop(hurt_hitstop)
		stage.shake(hurt_shake)
	var fx: FXLayer = _fx()
	if fx != null:
		fx.hit_spark(contact, dmg >= 18.0, HURT_SPARK_COLOR)
		fx.spark_burst(contact, CRIMSON, 8, 200.0)
		fx.damage_number(contact + Vector2(0.0, -16.0), dmg, HURT_NUMBER_COLOR, false)
	Audio.play_sfx("sfx_hurt", _rng.randf_range(0.94, 1.06))
	_rumble(0.3, 0.6, 0.15)
	_flash_hit()
	_target_shake(3.0, 0.08)
	_squash(1.2, 0.82, 0.12)

	if hp <= 0.0:
		hp = 0.0
		is_dead = true
		_enter_state(State.DEAD)
		_swing = {}
		velocity.x = kb_vec.x * 0.8
		hp_changed.emit(hp, max_hp)
		if stage != null:
			if fx != null:
				fx.death_burst(center, CRIMSON, false)
			stage.screen_flash(CRIMSON, 0.22)
			stage.on_player_died()
		return "dead"

	_enter_state(State.HURT)
	hp_changed.emit(hp, max_hp)
	return "hit"


func _state_hurt(delta: float) -> void:
	_state_time += delta
	velocity.x = move_toward(velocity.x, 0.0, 1400.0 * delta)
	if _state_time >= hurt_time - TIME_EPS:
		_to_neutral()


func _state_dead(delta: float) -> void:
	_state_time += delta
	velocity.x = move_toward(velocity.x, 0.0, 900.0 * delta)


# =============================================================================
# Heal (CONTRACT_V2.md §5.1): charge on press, HP at heal_commit_time, uncancelable.
# =============================================================================

func _start_heal() -> void:
	_clear_buffers()
	heal_charges = maxi(0, heal_charges - 1)
	heal_changed.emit(heal_charges, max_heal_charges)
	_heal_committed = false
	velocity.x = 0.0
	_enter_state(State.HEAL)


func _state_heal(delta: float) -> void:
	_state_time += delta
	# Horizontal velocity is zero for the whole commitment; gravity still applies.
	velocity.x = 0.0
	if not _heal_committed and _state_time >= heal_commit_time - TIME_EPS:
		_heal_committed = true
		_commit_heal()
	if _state_time >= heal_time - TIME_EPS:
		_to_neutral()


func _commit_heal() -> void:
	var before: float = hp
	hp = minf(max_hp, hp + heal_amount)
	var healed: float = hp - before
	Audio.play_sfx("sfx_heal", _rng.randf_range(0.97, 1.04))
	var fx: FXLayer = _fx()
	if fx != null:
		fx.heal_effect(global_position + Vector2(0.0, -20.0))
		fx.text_popup(global_position + Vector2(0.0, -56.0), "+%d" % int(round(healed)), HEAL_COLOR, 13)
	hp_changed.emit(hp, max_hp)


# =============================================================================
# Ultimate
# =============================================================================

func _start_ultimate() -> void:
	_interrupt_parry()
	resolve = 0.0
	resolve_changed.emit(resolve)
	_buf_ult = 0.0
	_swing = {}
	_swing_fired = false
	_recovery_started = false
	_clear_queues_only()
	_clear_buffers()
	_ult_ticks_done = 0
	_hit_ids.clear()
	invuln_left = maxf(invuln_left, ultimate_duration + ULTIMATE_CANCEL_INVULN)
	velocity.x = 0.0
	_enter_state(State.ULTIMATE)

	var col: Color = _stance_color()
	Audio.play_sfx("sfx_ultimate", _rng.randf_range(0.97, 1.03))
	if stage != null:
		stage.screen_flash(col.lerp(Color.WHITE, 0.35), 0.35)
		stage.shake(6.0)
		stage.hitstop(0.05)
	var fx: FXLayer = _fx()
	if fx != null:
		fx.shockwave(global_position + Vector2(0.0, -22.0), ultimate_radius, col, 0.5)
		fx.slash(global_position + Vector2(float(facing) * 14.0, -34.0), facing, "ultimate", _slash_color("ultimate"), 1.7)


func _state_ultimate(delta: float) -> void:
	_state_time += delta
	velocity.x = move_toward(velocity.x, 0.0, 3000.0 * delta)
	while _ult_ticks_done < ultimate_tick_times.size() and _state_time >= float(ultimate_tick_times[_ult_ticks_done]) - TIME_EPS:
		_ult_ticks_done += 1
		_do_ultimate_tick(_ult_ticks_done)
	if _state_time >= ultimate_duration - TIME_EPS:
		_ult_ticks_done = ultimate_tick_times.size()
		_to_neutral()


func _do_ultimate_tick(tick: int) -> void:
	var tick_count: int = maxi(1, ultimate_tick_times.size())
	var is_final: bool = tick >= tick_count
	var col: Color = _stance_color()
	var fx: FXLayer = _fx()
	var fx_pos: Vector2 = global_position + Vector2(0.0, -32.0)
	if stage != null:
		# Alternate slash direction every tick for a whirling 360-degree flurry.
		var fx_dir: int = facing if tick % 2 == 0 else -facing
		if fx != null:
			fx.slash(fx_pos + Vector2(float(fx_dir) * 14.0, 0.0), fx_dir, "ultimate", _slash_color("ultimate"), 1.45 + 0.14 * float(tick))
			fx.shockwave(global_position + Vector2(0.0, -22.0), ultimate_radius * (0.72 + 0.09 * float(tick)), col, 0.28)
		stage.shake(9.0 if is_final else 3.0)
		if is_final:
			stage.hitstop(0.10)
			stage.screen_flash(col.lerp(Color.WHITE, 0.5), 0.3)
			if fx != null:
				fx.spark_burst(fx_pos, col.lerp(Color.WHITE, 0.5), 18, 320.0)
		else:
			stage.hitstop(0.03)
	if stage == null or _attack_area == null or not is_instance_valid(_attack_area):
		return

	var dmg: float = (ultimate_damage / float(tick_count)) * _damage_mult()
	var posture: float = (ultimate_posture / float(tick_count)) * _posture_mult()
	var player_center: Vector2 = global_position + Vector2(0.0, -28.0)
	var atk_rect: Rect2 = _ultimate_rect()
	var landed := 0
	# Each tick can hit every enemy in range once.
	_hit_ids.clear()
	for area in _attack_area.get_overlapping_areas():
		var e = _enemy_from_area(area)
		if e == null:
			continue
		var id: int = e.get_instance_id()
		if _hit_ids.has(id):
			continue
		var epos: Vector2 = Vector2.ZERO
		if e is Node2D:
			epos = (e as Node2D).global_position
		var ec: Vector2 = epos + Vector2(0.0, -30.0)
		if e.has_method("get_center"):
			var gc = e.get_center()
			if gc is Vector2:
				ec = gc
		# Keep the V1 radial reach (AttackArea square is a superset of the circle).
		var in_range: bool = (not (e is Node2D)) or epos.distance_to(global_position) <= ultimate_radius or ec.distance_to(player_center) <= ultimate_radius
		if not in_range:
			continue
		var dirx: float = signf(epos.x - global_position.x) if e is Node2D else float(facing)
		if is_zero_approx(dirx):
			dirx = float(facing)
		var hit := {
			"damage": dmg,
			"posture_damage": posture,
			"knockback": Vector2(dirx * (260.0 if is_final else 150.0), -230.0 if is_final else -170.0),
			"hitstun": 0.4,
			"kind": "ultimate",
			"heavy": true,
		}
		var ok = e.take_hit(self, hit)
		if ok != true:
			continue
		_hit_ids[id] = true
		landed += 1
		# Ultimate never grants resolve for its own hits; combo still counts.
		stage.add_combo(1)
		var c: Vector2 = ec
		if e.has_method("get_hurt_rect"):
			var hr = e.get_hurt_rect()
			if hr is Rect2:
				c = _contact_point(atk_rect, hr)
		var hcol: Color = GOLD if is_final else col.lerp(Color.WHITE, 0.45)
		if fx != null:
			fx.hit_spark(c, true, hcol, is_final)
			fx.damage_number(c + Vector2(0.0, -22.0), dmg, hcol, is_final)
			fx.spark_burst(c, col.lerp(Color.WHITE, 0.4), 8, 240.0)
	if landed > 0:
		var pitch: float = _rng.randf_range(0.9, 1.0) + 0.03 * float(tick)
		Audio.play_sfx("sfx_hit_heavy" if (is_final or landed >= 2) else "sfx_hit", pitch)
		_duck_music()
		_rumble(0.4, 0.9, 0.25)


# =============================================================================
# State helpers
# =============================================================================

## Forced state entry: resets the state timeline and restarts the animation.
func _enter_state(s: State) -> void:
	_state_time = 0.0
	state = s
	_anim_name = _anim_name_for_state(s)
	_anim_time = 0.0
	_apply_visual_scale()
	_refresh_anim_frame()


## Soft state change (neutral locomotion): only restarts when the state differs.
func _change_state(s: State) -> void:
	if state != s:
		_enter_state(s)


func _to_neutral() -> void:
	_swing = {}
	_swing_fired = false
	_recovery_started = false
	_queued_jump = false
	_queued_light = false
	_queued_heavy = false
	if not on_ground:
		_change_state(State.AIR)
	elif absf(_move_x()) > 0.2:
		_change_state(State.RUN)
	else:
		_change_state(State.IDLE)


# =============================================================================
# Visuals: sprite / placeholder, facing, squash & stretch, target shake, hit flash
# =============================================================================

func _ensure_visuals() -> void:
	if _visual != null and is_instance_valid(_visual):
		return
	z_index = 5
	_visual = Node2D.new()
	_visual.name = "Visual"
	add_child(_visual)
	_apply_visual_scale()

	_placeholder = _PlayerPlaceholder.new()
	_placeholder.name = "Placeholder"
	_placeholder.player = self
	_visual.add_child(_placeholder)
	_placeholder.visible = false

	_sprite = Sprite2D.new()
	_sprite.name = "Sprite"
	_sprite.centered = false
	_sprite.visible = false
	_visual.add_child(_sprite)
	_setup_sprite()


func _apply_visual_scale() -> void:
	if _visual != null and is_instance_valid(_visual):
		_visual.scale = Vector2(float(facing) * _squash_x, _squash_y)


func _set_squash(v: Vector2) -> void:
	_squash_x = v.x
	_squash_y = v.y
	_apply_visual_scale()


## Squash & stretch on the visual child only (never the node or the hitbox).
## Disabled when the reduce_motion setting is on.
func _squash(sx: float, sy: float, duration: float = 0.12) -> void:
	if _reduce_motion() or not is_inside_tree():
		return
	if _squash_tween != null and _squash_tween.is_valid():
		_squash_tween.kill()
	var from_v := Vector2(sx, sy)
	_set_squash(from_v)
	_squash_tween = create_tween()
	_squash_tween.tween_method(_set_squash, from_v, Vector2.ONE, maxf(0.02, duration)).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


## Target shake: random offset of the visual child only, decaying over ~0.08 s.
func _target_shake(amp: float = 3.0, duration: float = 0.08) -> void:
	if _reduce_motion():
		return
	_shake_amp = amp
	_shake_dur = maxf(0.01, duration)
	_shake_left = _shake_dur
	if _visual != null and is_instance_valid(_visual):
		_visual.position = Vector2(_rng.randf_range(-amp, amp), _rng.randf_range(-amp, amp))


func _reset_visual_feedback() -> void:
	if _squash_tween != null and _squash_tween.is_valid():
		_squash_tween.kill()
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	_shake_left = 0.0
	_squash_x = 1.0
	_squash_y = 1.0
	if _visual != null and is_instance_valid(_visual):
		_visual.position = Vector2.ZERO
		_visual.modulate = Color.WHITE
	if _hit_flash_mat != null:
		_hit_flash_mat.set_shader_parameter("flash", 0.0)
	_apply_visual_scale()


func _ensure_flash_material() -> void:
	if _hit_flash_mat != null:
		return
	if not ResourceLoader.exists(HIT_FLASH_SHADER_PATH):
		return
	var sh = load(HIT_FLASH_SHADER_PATH)
	if not (sh is Shader):
		return
	_hit_flash_mat = ShaderMaterial.new()
	_hit_flash_mat.shader = sh as Shader
	_hit_flash_mat.set_shader_parameter("flash", 0.0)
	if _sprite != null and is_instance_valid(_sprite):
		_sprite.material = _hit_flash_mat
	if _placeholder != null and is_instance_valid(_placeholder):
		_placeholder.material = _hit_flash_mat


func _set_flash_param(v: float) -> void:
	if _hit_flash_mat != null:
		_hit_flash_mat.set_shader_parameter("flash", clampf(v, 0.0, 1.0))


## Hurt flash: hit_flash.gdshader when present (flash 0 -> 1 -> 0 over ~0.08 s),
## otherwise a brief modulate tint fallback.
func _flash_hit() -> void:
	if not is_inside_tree():
		return
	_ensure_flash_material()
	if _flash_tween != null and _flash_tween.is_valid():
		_flash_tween.kill()
	if _hit_flash_mat != null:
		_hit_flash_mat.set_shader_parameter("flash_color", HIT_FLASH_COLOR)
		_hit_flash_mat.set_shader_parameter("flash", 0.0)
		_flash_tween = create_tween()
		_flash_tween.tween_method(_set_flash_param, 0.0, 1.0, 0.035)
		_flash_tween.tween_method(_set_flash_param, 1.0, 0.0, 0.045)
		return
	if _visual == null or not is_instance_valid(_visual):
		return
	_visual.modulate = Color(1.0, 0.5, 0.5, 1.0)
	_flash_tween = create_tween()
	_flash_tween.tween_property(_visual, "modulate", Color.WHITE, 0.10)


func _load_player_meta() -> Dictionary:
	if _meta_loaded:
		return _meta_cache
	if not FileAccess.file_exists(SPRITE_JSON_PATH):
		return {}
	var f := FileAccess.open(SPRITE_JSON_PATH, FileAccess.READ)
	if f == null:
		return {}
	var txt: String = f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(txt)
	if parsed is Dictionary and (parsed as Dictionary).has("player") and parsed["player"] is Dictionary:
		_meta_cache = parsed["player"]
		_meta_loaded = true
	return _meta_cache


func _setup_sprite() -> void:
	_sprite_ready = false
	_sprite_anims = {}
	var meta: Dictionary = _load_player_meta()
	if meta.is_empty():
		_use_placeholder()
		return
	var anims = meta.get("animations", {})
	if not (anims is Dictionary) or (anims as Dictionary).is_empty():
		_use_placeholder()
		return
	var frame_w: float = float(meta.get("frame_w", 96.0))
	var frame_h: float = float(meta.get("frame_h", 96.0))
	if frame_w <= 0.0 or frame_h <= 0.0:
		_use_placeholder()
		return
	var ox := 0.5
	var oy := 0.92
	var origin = meta.get("origin", [0.5, 0.92])
	if origin is Array and (origin as Array).size() >= 2:
		ox = float(origin[0])
		oy = float(origin[1])
	var tex_path: String = String(meta.get("file", "res://assets/sprites/player.png"))
	if tex_path == "":
		tex_path = "res://assets/sprites/player.png"
	if not ResourceLoader.exists(tex_path):
		_use_placeholder()
		return
	var tex = load(tex_path)
	if not (tex is Texture2D):
		_use_placeholder()
		return
	var texture: Texture2D = tex
	_sprite.texture = texture
	_sprite.hframes = maxi(1, int(round(float(texture.get_width()) / frame_w)))
	_sprite.vframes = maxi(1, int(round(float(texture.get_height()) / frame_h)))
	_sprite.centered = false
	# With centered=false the frame's top-left lands on offset, so the frame's
	# origin pixel (origin.x*frame_w, origin.y*frame_h) sits on the node origin (feet).
	_sprite.offset = Vector2(-ox * frame_w, -oy * frame_h)
	_sprite_anims = anims
	_sprite_ready = true
	_sprite.visible = true
	if _placeholder != null:
		_placeholder.visible = false


func _use_placeholder() -> void:
	_sprite_ready = false
	if _sprite != null:
		_sprite.visible = false
	if _placeholder != null:
		_placeholder.visible = true
		_placeholder.queue_redraw()


func _anim_name_for_state(s: State) -> String:
	match s:
		State.DEAD:
			return "death"
		State.AIR:
			return "jump" if velocity.y < 0.0 else "fall"
	return _state_key(int(s))


func _get_anim_def(anim_name: String) -> Dictionary:
	if _sprite_anims.is_empty():
		return {}
	if _sprite_anims.has(anim_name):
		var d = _sprite_anims[anim_name]
		if d is Dictionary:
			return d
	if _sprite_anims.has("idle"):
		var d2 = _sprite_anims["idle"]
		if d2 is Dictionary:
			return d2
	for k in _sprite_anims.keys():
		var d3 = _sprite_anims[k]
		if d3 is Dictionary:
			return d3
	return {}


func _refresh_anim_frame() -> void:
	if _sprite_ready and _sprite != null:
		_apply_anim_frame()


## Normalized progress (0..1) across the full state timeline for state-driven animations.
func _state_progress() -> float:
	match state:
		State.LIGHT1, State.LIGHT2, State.LIGHT3, State.HEAVY:
			var total: float = _swing_total_time(_swing)
			if total <= 0.0:
				return 1.0
			return clampf(_swing_elapsed / total, 0.0, 1.0)
		State.DASH:
			return clampf(_state_time / maxf(dash_duration, 0.001), 0.0, 1.0)
		State.PARRY:
			return clampf(_state_time / maxf(parry_total, 0.001), 0.0, 1.0)
		State.HURT:
			return clampf(_state_time / maxf(hurt_time, 0.001), 0.0, 1.0)
		State.HEAL:
			return clampf(_state_time / maxf(heal_time, 0.001), 0.0, 1.0)
		State.ULTIMATE:
			return clampf(_state_time / maxf(ultimate_duration, 0.001), 0.0, 1.0)
		State.DEAD:
			return 1.0
	return 0.0


## Attack / dash / parry / hurt / heal / ultimate / death animations map the state
## timeline onto frames (non-loop, hold last frame). Idle / run / jump / fall use fps.
func _anim_uses_progress(anim_name: String, loop: bool) -> bool:
	if loop:
		return false
	if anim_name == "jump" or anim_name == "fall":
		return false
	return true


func _apply_anim_frame() -> void:
	if not _sprite_ready or _sprite == null:
		return
	var anim: Dictionary = _get_anim_def(_anim_name)
	if anim.is_empty():
		return
	var frames: int = maxi(1, int(anim.get("frames", 1)))
	var loop: bool = bool(anim.get("loop", false))
	var row: int = int(anim.get("row", 0))
	var idx: int = 0
	if _anim_uses_progress(_anim_name, loop):
		var prog: float = _state_progress()
		idx = clampi(int(floor(prog * float(frames))), 0, frames - 1)
	else:
		var fps: float = maxf(1.0, float(anim.get("fps", 10.0)))
		if _anim_name == "idle" and idle_fps_override > 0.0:
			fps = idle_fps_override
		idx = int(_anim_time * fps)
		if loop:
			idx = idx % frames
		else:
			idx = mini(idx, frames - 1)
	var col: int = clampi(idx, 0, maxi(0, _sprite.hframes - 1))
	row = clampi(row, 0, maxi(0, _sprite.vframes - 1))
	_sprite.frame_coords = Vector2i(col, row)


func _advance_anim(delta: float) -> void:
	# AIR picks jump/fall from vertical velocity; also resyncs if state was
	# assigned externally (e.g. Stage's training safety net).
	var want: String = _anim_name_for_state(state)
	if _anim_name != want:
		_anim_name = want
		_anim_time = 0.0
	_anim_time += delta
	if _sprite_ready and _sprite != null:
		_apply_anim_frame()
	if _placeholder != null and _placeholder.visible:
		_placeholder.queue_redraw()
