extends Area2D
## Ground hazard zone (CONTRACT_V2 section 3 layer 10 "hazard_zone", V1 6.6 spawn_zone).
##
## Not a global class: instantiated from res://scenes/enemies/zone.tscn by
## Stage.spawn_zone(). Lifecycle:
##   telegraph (delay seconds, pulsing ring + growing fill on the physics circle)
##   -> detonation (burst FX, damages the player once if the hurtbox overlaps)
##   -> linger (only when opts.stay_time > 0: hazard re-hitting on a 0.5 s grid)
##   -> short fade -> stage.remove_zone(self) + queue_free().
##
## Physics: Area2D on collision_layer 0, collision_mask 16 (player_hurtbox),
## monitoring = true, monitorable = false. The CollisionShape2D is a
## CircleShape2D of `radius` centred at local (0, -20) (SHAPE_CENTER_Y) so a
## high jump clears the zone. The node itself sits on the floor at (pos.x, 0).
##
## Hit resolution uses real Area2D overlaps (get_overlapping_areas()). The
## Player owns ALL hurt feedback (flash, spark, damage number, sfx_hurt,
## hitstop, shake, haptics); a zone only reports the attack dict to
## player.take_hit(). Timers use scaled `delta`, so Engine.time_scale hitstop
## slows them naturally and the zone never skips updates for `hitstop_active`.

const HIT_COOLDOWN := 0.5
const BURST_FADE := 0.22
const LINGER_FADE := 0.25
const KNOCKBACK_X := 140.0
const KNOCKBACK_Y := -60.0
const SHAPE_CENTER_Y := -20.0
const ARC_SEGMENTS := 40

# Layer / mask bits (V2 section 3): layer 10 hazard_zone (0), mask 5 player_hurtbox (16).
const ZONE_LAYER := 0
const ZONE_MASK := 16

var stage_ref = null
var radius: float = 60.0
var delay: float = 0.6
var damage: float = 10.0
var color: Color = Color(0.886, 0.231, 0.306)
var owner_enemy: Node2D = null
var parryable: bool = false
var stay_time: float = 0.0

var _center: Vector2 = Vector2.ZERO   # world position of the zone (floor, y = 0)
var _phase: int = 0                   # 0 telegraph, 1 linger, 2 fade, 3 done
var _t: float = 0.0
var _hazard_t: float = 0.0
var _next_hit_at: float = HIT_COOLDOWN
var _fade_left: float = 0.0
var _fade_duration: float = BURST_FADE
var _done: bool = false
var _physics_ready: bool = false
var _shape_node: CollisionShape2D = null


func _ready() -> void:
	collision_layer = ZONE_LAYER
	collision_mask = ZONE_MASK
	monitoring = true
	monitorable = false
	_physics_ready = false
	_apply_shape()


func _physics_process(_delta: float) -> void:
	# Overlap lists are only valid after at least one physics frame.
	_physics_ready = true


func setup(stage, pos: Vector2, p_radius: float, p_delay: float, p_damage: float, opts: Dictionary = {}) -> void:
	stage_ref = stage
	# Ground zones live on the floor plane (y = 0) regardless of the passed y;
	# the physics circle (and telegraph) is centred at local (0, -20).
	_center = Vector2(pos.x, 0.0)
	position = _center
	radius = maxf(8.0, p_radius)
	delay = maxf(0.001, p_delay)
	damage = p_damage
	if opts != null:
		var c = opts.get("color", null)
		if c is Color:
			color = c
		var oe = opts.get("owner_enemy", null)
		if oe != null and is_instance_valid(oe) and oe is Node2D:
			owner_enemy = oe
		else:
			owner_enemy = null
		parryable = bool(opts.get("parryable", false))
		stay_time = maxf(0.0, float(opts.get("stay_time", 0.0)))
	else:
		owner_enemy = null
		parryable = false
		stay_time = 0.0
	_phase = 0
	_t = 0.0
	_hazard_t = 0.0
	_next_hit_at = HIT_COOLDOWN
	_fade_left = 0.0
	_done = false
	_apply_shape()
	queue_redraw()


func is_telegraph() -> bool:
	return _phase == 0


## Returns the physics circle centre in world coordinates.
func get_shape_center() -> Vector2:
	return _center + Vector2(0.0, SHAPE_CENTER_Y)


## Resizes the child CollisionShape2D circle to `radius`, centred at (0, -20).
## A fresh CircleShape2D is always created so scene instances never share it.
func _apply_shape() -> void:
	var cs: CollisionShape2D = _shape_node
	if cs == null or not is_instance_valid(cs):
		cs = get_node_or_null("CollisionShape2D") as CollisionShape2D
		if cs == null:
			cs = CollisionShape2D.new()
			cs.name = "CollisionShape2D"
			add_child(cs)
		_shape_node = cs
	cs.position = Vector2(0.0, SHAPE_CENTER_Y)
	var circle := CircleShape2D.new()
	circle.radius = radius
	cs.shape = circle
	cs.disabled = false


func _process(delta: float) -> void:
	if _done:
		return
	if stage_ref == null or not is_instance_valid(stage_ref):
		_finish()
		return
	if bool(stage_ref.finished):
		_finish()
		return
	# No hitstop_active skip: `delta` is already scaled by Engine.time_scale.
	_t += delta
	match _phase:
		0:
			if _t >= delay and _physics_ready:
				_trigger()
			queue_redraw()
		1:
			# Hazard clock: re-hit attempts on a fixed 0.5 s grid measured from
			# the detonation (attempts before expiry are never skipped by float
			# drift), then fade when stay_time has elapsed.
			_hazard_t += delta
			while _hazard_t >= _next_hit_at - 0.0001:
				_next_hit_at += HIT_COOLDOWN
				_try_hit()
			if _hazard_t >= stay_time - 0.0001:
				_enter_fade(LINGER_FADE)
			queue_redraw()
		2:
			_fade_left -= delta
			if _fade_left <= 0.0:
				_finish()
				return
			queue_redraw()
		_:
			_finish()


func _trigger() -> void:
	_t = 0.0
	_burst_fx()
	# First hit at the moment of the burst.
	_try_hit()
	if stay_time > 0.0:
		_phase = 1
		_hazard_t = 0.0
		_next_hit_at = HIT_COOLDOWN
	else:
		_enter_fade(BURST_FADE)


func _enter_fade(duration: float) -> void:
	_phase = 2
	_fade_duration = maxf(0.01, duration)
	_fade_left = _fade_duration


## Detonation visual burst (not hit feedback: the Player owns hit flash, spark,
## damage number and hurt sfx). One shockwave per detonation; extra sparks only
## when the `particles` setting is enabled.
func _burst_fx() -> void:
	if stage_ref == null or not is_instance_valid(stage_ref):
		return
	var fx = stage_ref.fx
	if fx == null or not is_instance_valid(fx):
		return
	var burst_pos: Vector2 = get_shape_center()
	var light: Color = color.lightened(0.25)
	if fx.has_method("shockwave"):
		fx.shockwave(burst_pos, radius, light, 0.25)
	if _particles_enabled() and fx.has_method("spark_burst"):
		fx.spark_burst(burst_pos, light, 10, 200.0)


func _particles_enabled() -> bool:
	if Game.has_method("get_setting"):
		var v = Game.call("get_setting", "particles", true)
		if typeof(v) == TYPE_BOOL:
			return bool(v)
	var sd = Game.save_data
	if sd is Dictionary:
		var st = sd.get("settings", null)
		if st is Dictionary and st.has("particles"):
			return bool(st.get("particles", true))
	return true


## Resolves the player from the hurtbox areas currently overlapping the zone.
## The player hurtbox (layer 16) carries meta "player". Returns null when no
## hurtbox overlaps (e.g. the player jumped over the zone).
func _overlapping_player() -> Node:
	if not monitoring:
		return null
	var overlaps: Array[Area2D] = get_overlapping_areas()
	if overlaps.is_empty():
		return null
	for a in overlaps:
		if a == null or not is_instance_valid(a):
			continue
		if a.has_meta("player"):
			var p = a.get_meta("player")
			if p != null and is_instance_valid(p):
				return p
	# Only the player hurtbox is on layer 16 (the zone's mask), so any overlap
	# means the player is inside; fall back to the stage's player reference.
	if stage_ref != null and is_instance_valid(stage_ref):
		var pl = stage_ref.player
		if pl != null and is_instance_valid(pl):
			return pl
	return null


func _try_hit() -> void:
	if stage_ref == null or not is_instance_valid(stage_ref):
		return
	var pl = _overlapping_player()
	if pl == null or not is_instance_valid(pl):
		return
	if bool(pl.get("is_dead")):
		return
	if not pl.has_method("take_hit"):
		return
	var dx: float = float(pl.position.x) - _center.x
	var kx: float = signf(dx)
	if kx == 0.0:
		kx = 1.0
	var attacker: Node2D = null
	if owner_enemy != null and is_instance_valid(owner_enemy):
		attacker = owner_enemy
	var attack: Dictionary = {
		"damage": damage,
		"attacker": attacker,
		"knockback": Vector2(kx * KNOCKBACK_X, KNOCKBACK_Y),
		"parryable": parryable,
		"heavy": false,
		"source": "zone",
	}
	# The Player resolves parry/dodge/i-frames and owns all feedback.
	pl.take_hit(attack)


func _finish() -> void:
	if _done:
		return
	_done = true
	_phase = 3
	set_deferred("monitoring", false)
	if stage_ref != null and is_instance_valid(stage_ref) and stage_ref.has_method("remove_zone"):
		stage_ref.remove_zone(self)
	queue_free()


func _draw() -> void:
	var r: float = radius
	var c: Vector2 = Vector2(0.0, SHAPE_CENTER_Y)
	match _phase:
		0:
			var p: float = clampf(_t / maxf(delay, 0.001), 0.0, 1.0)
			var pulse: float = 0.5 + 0.5 * sin(_t * 14.0)
			# Soft area fill + growing fill toward the detonation. The filled
			# circle matches the physics shape exactly.
			draw_circle(c, r, Color(color.r, color.g, color.b, 0.10 + 0.08 * p))
			draw_circle(c, r * p, Color(color.r, color.g, color.b, 0.26))
			# Outer pulsing ring, inner fill edge, faint warning halo.
			draw_arc(c, r, 0.0, TAU, ARC_SEGMENTS, Color(color.r, color.g, color.b, 0.88), 2.5, false)
			draw_arc(c, maxf(1.0, r * p), 0.0, TAU, ARC_SEGMENTS, Color(color.lightened(0.5), 0.95), 2.0, false)
			draw_arc(c, r * (1.0 + 0.08 * pulse), 0.0, TAU, ARC_SEGMENTS, Color(color.lightened(0.2), 0.32), 1.5, false)
		1:
			var pulse1: float = 0.5 + 0.5 * sin(_t * 12.0)
			var edge: float = clampf((stay_time - _hazard_t) / LINGER_FADE, 0.0, 1.0)
			var a: float = 0.7 + 0.3 * edge
			draw_circle(c, r, Color(color.r, color.g, color.b, (0.22 + 0.10 * pulse1) * a))
			draw_circle(c, r * (0.55 + 0.22 * pulse1), Color(color.lightened(0.25), 0.20 * a))
			draw_arc(c, r, 0.0, TAU, ARC_SEGMENTS, Color(color.lightened(0.35), 0.9 * a), 2.5, false)
			draw_arc(c, r * (0.58 + 0.24 * pulse1), 0.0, TAU, 32, Color(color.lightened(0.55), 0.5 * a), 2.0, false)
		_:
			var f: float = clampf(_fade_left / maxf(_fade_duration, 0.01), 0.0, 1.0)
			var grow: float = 1.0 + 0.25 * (1.0 - f)
			draw_circle(c, minf(r * grow, r), Color(color.lightened(0.3), 0.42 * f))
			draw_arc(c, r * grow, 0.0, TAU, ARC_SEGMENTS, Color(color.lightened(0.55), 0.9 * f), 2.5, false)
