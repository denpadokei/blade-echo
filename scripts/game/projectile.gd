class_name Projectile
extends Area2D
## Self-updating projectile for BLADE ECHO (V2 contract §3, §6.5).
## Enemy-owned (layer 128 / mask 16) projectiles hit the player hurtbox and can be
## reflected by a parry. Reflected (player-owned) projectiles switch to layer 256 /
## mask 8 and damage the nearest enemy hurtbox. Single-owner FX (V2 §6.2):
## hitting the player emits no FX/SFX here (Player owns it); a reflected hit emits
## the attacker-side spark / damage number / hitstop / shake / sfx once, then frees.

const SPRITE_KINDS := ["orb", "arrow", "shard", "talisman", "crescent", "ghost"]
const BOUNDS_MARGIN := 160.0
const GROUND_FREE_Y := 60.0
const SKY_FREE_Y := -1200.0

const LAYER_ENEMY_PROJECTILE := 128
const MASK_PLAYER_HURTBOX := 16
const LAYER_PLAYER_PROJECTILE := 256
const MASK_ENEMY_HURTBOX := 8
const REFLECT_GRACE := 0.04
const REFLECT_HITSTOP := 0.05
const REFLECT_SHAKE := 3.0

var stage = null
var damage: float = 10.0
var velocity: Vector2 = Vector2.ZERO
var from_player: bool = false
var owner_enemy: Node2D = null
var color: Color = Color(1.0, 0.8, 0.5)
var radius: float = 8.0
var gravity_accel: float = 0.0  # opts key "gravity" (Area2D already defines `gravity`)
var homing: float = 0.0
var lifetime: float = 4.0
var parryable: bool = true
var sprite_kind: String = "orb"
var initial_speed: float = 100.0
var age: float = 0.0
var dead: bool = false

var _trail: Array = []
var _reflect_grace: float = 0.0
var _reflect_frame: int = -1
var _shape_node: CollisionShape2D = null
var _setup_done: bool = false


# =====================================================================
# Scene nodes (found in projectile.tscn, created when missing)
# =====================================================================

func _ensure_nodes() -> void:
	_shape_node = get_node_or_null("CollisionShape") as CollisionShape2D
	if _shape_node == null:
		_shape_node = get_node_or_null("CollisionShape2D") as CollisionShape2D
	if _shape_node == null:
		_shape_node = CollisionShape2D.new()
		_shape_node.name = "CollisionShape"
		add_child(_shape_node)
	if _shape_node.shape == null or not (_shape_node.shape is CircleShape2D):
		_shape_node.shape = CircleShape2D.new()
	monitorable = true


func _sync_shape() -> void:
	_ensure_nodes()
	var c := _shape_node.shape as CircleShape2D
	if c == null:
		c = CircleShape2D.new()
		_shape_node.shape = c
	c.radius = maxf(1.0, radius)


func _ready() -> void:
	_ensure_nodes()


# =====================================================================
# Contract API
# =====================================================================

func setup(p_stage, pos: Vector2, p_velocity: Vector2, p_damage: float, opts: Dictionary = {}) -> void:
	_ensure_nodes()
	stage = p_stage
	position = pos
	velocity = p_velocity
	damage = p_damage
	owner_enemy = null
	var oe = opts.get("owner_enemy", null)
	if oe is Node2D:
		owner_enemy = oe
	var c = opts.get("color", null)
	if c is Color:
		color = c
	radius = maxf(1.0, float(opts.get("radius", 8.0)))
	gravity_accel = float(opts.get("gravity", 0.0))
	homing = float(opts.get("homing", 0.0))
	lifetime = float(opts.get("lifetime", 4.0))
	parryable = bool(opts.get("parryable", true))
	from_player = bool(opts.get("from_player", false))
	var sk := String(opts.get("sprite", "orb"))
	if not (sk in SPRITE_KINDS):
		sk = "orb"
	sprite_kind = sk
	initial_speed = maxf(velocity.length(), 1.0)
	age = 0.0
	dead = false
	_reflect_grace = 0.0
	_reflect_frame = -1
	_trail.clear()
	_apply_ownership_layers(false)
	_sync_shape()
	_setup_done = true
	if not bool(opts.get("silent", false)):
		_sfx("sfx_projectile", _spawn_pitch(), -3.0)
	queue_redraw()


func get_rect() -> Rect2:
	return Rect2(position.x - radius, position.y - radius, radius * 2.0, radius * 2.0)


func on_parried(_by: Node2D = null) -> void:
	# Harmless hook: reflection is driven by the player's "parried" return value.
	pass


# =====================================================================
# Update
# =====================================================================

func _physics_process(delta: float) -> void:
	if dead or not _setup_done:
		return
	if stage == null or not is_instance_valid(stage):
		return
	# V2 §6.3: never skip physics on stage.hitstop_active (Engine.time_scale owns hitstop).
	age += delta
	lifetime -= delta
	if lifetime <= 0.0:
		_remove_self()
		return
	if _reflect_grace > 0.0:
		_reflect_grace = maxf(0.0, _reflect_grace - delta)
	if homing > 0.0:
		var target = _homing_target()
		if target != null:
			_steer_toward(_entity_center(target), homing, delta)
	if gravity_accel != 0.0:
		velocity.y += gravity_accel * delta
	var prev := position
	position += velocity * delta
	_trail.append(prev)
	while _trail.size() > 7:
		_trail.pop_front()
	if position.y > GROUND_FREE_Y or position.y < SKY_FREE_Y:
		_remove_self()
		return
	var b := _x_bounds()
	if position.x < b.x - BOUNDS_MARGIN or position.x > b.y + BOUNDS_MARGIN:
		_remove_self()
		return
	if from_player:
		if _enemy_checks_allowed():
			_check_enemies()
	else:
		_check_player()
	if not dead:
		queue_redraw()


func _enemy_checks_allowed() -> bool:
	if _reflect_grace > 0.0:
		return false
	if _reflect_frame >= 0 and Engine.get_physics_frames() <= _reflect_frame:
		return false
	return true


func _apply_ownership_layers(deferred: bool) -> void:
	var layer := LAYER_PLAYER_PROJECTILE if from_player else LAYER_ENEMY_PROJECTILE
	var mask := MASK_ENEMY_HURTBOX if from_player else MASK_PLAYER_HURTBOX
	if deferred and is_inside_tree():
		set_deferred("collision_layer", layer)
		set_deferred("collision_mask", mask)
	else:
		collision_layer = layer
		collision_mask = mask
	monitoring = true
	monitorable = true


func _steer_toward(target: Vector2, rate: float, delta: float) -> void:
	var spd := maxf(velocity.length(), 1.0)
	var dir := velocity.normalized()
	if dir == Vector2.ZERO:
		dir = Vector2.RIGHT
	var to := target - position
	if to.length() < 4.0:
		return
	var diff := wrapf(to.angle() - dir.angle(), -PI, PI)
	var max_turn := rate * delta
	var ang := dir.angle() + clampf(diff, -max_turn, max_turn)
	velocity = Vector2.from_angle(ang) * spd


func _check_player() -> void:
	var p = _player()
	if p == null:
		return
	var is_dead = p.get("is_dead")
	if is_dead != null and bool(is_dead):
		return
	var target = _overlapping_player()
	if target == null:
		if not _player_has_hurtbox(p):
			# Analytic fallback only when the player exposes no hurtbox Area2D.
			if get_rect().intersects(p.get_hurt_rect()):
				target = p
		else:
			return
	if target == null:
		return
	var kdir := 1.0 if velocity.x >= 0.0 else -1.0
	var attacker: Node2D = owner_enemy if (owner_enemy != null and is_instance_valid(owner_enemy)) else null
	var attack := {
		"damage": damage,
		"attacker": attacker,
		"knockback": Vector2(kdir * 180.0, -40.0),
		"parryable": parryable,
		"heavy": false,
		"source": "projectile",
	}
	var res: String = target.take_hit(attack)
	match res:
		"parried":
			if parryable:
				_reflect(target)
			else:
				_remove_self()
		"hit", "dead":
			# Player owns all hit feedback; the projectile just frees itself.
			_remove_self()
		_:
			pass


func _overlapping_player():
	if not monitoring:
		return null
	for a in get_overlapping_areas():
		if a == null or not is_instance_valid(a):
			continue
		if a.has_meta("player"):
			var t = a.get_meta("player")
			if t != null and is_instance_valid(t) and t.has_method("take_hit"):
				return t
			return _player()
	return null


func _player_has_hurtbox(p) -> bool:
	if p == null or not is_instance_valid(p):
		return false
	for c in p.get_children():
		if c is Area2D and c.has_meta("player"):
			return true
		if c.get_child_count() > 0 and _player_has_hurtbox(c):
			return true
	return false


func _reflect(_by) -> void:
	from_player = true
	owner_enemy = null
	homing = 0.0
	gravity_accel = 0.0
	var target = _nearest_enemy()
	var dir := Vector2.ZERO
	if target != null:
		dir = _entity_center(target) - position
	if dir.length() < 0.01:
		dir = -velocity
	if dir.length() < 0.01:
		dir = Vector2(1.0, 0.0)
	dir = dir.normalized()
	var spd := maxf(velocity.length(), initial_speed) * 1.6
	velocity = dir * spd
	initial_speed = spd
	damage = maxf(damage * 1.8, 30.0)
	lifetime = 3.0
	age = 0.0
	radius = maxf(radius, 8.0)
	_sync_shape()
	# jump ahead so the reflected shot leaves the parry point immediately
	position += dir * 48.0
	_trail.clear()
	# V2 §3: deferred switch to layer 256 / mask 8, then wait >= 1 physics frame.
	_apply_ownership_layers(true)
	_reflect_grace = REFLECT_GRACE
	_reflect_frame = Engine.get_physics_frames()
	# V2 §6.2: Player owns parry_flash; the projectile emits no parry FX on reflect.


func _check_enemies() -> void:
	if stage == null or not stage.has_method("get_enemies"):
		return
	var player_node = _player()
	if not monitoring:
		return
	for a in get_overlapping_areas():
		if a == null or not is_instance_valid(a):
			continue
		if not a.has_meta("enemy"):
			continue
		var e = a.get_meta("enemy")
		if e == null or not is_instance_valid(e):
			continue
		if not e.has_method("take_hit"):
			continue
		var alive_flag = e.get("alive")
		if alive_flag != null and not bool(alive_flag):
			continue
		var hit := {
			"damage": damage,
			"posture_damage": damage * 0.6,
			"knockback": Vector2((1.0 if velocity.x >= 0.0 else -1.0) * 140.0, -50.0),
			"hitstun": 0.25,
			"kind": "counter",
			"heavy": false,
		}
		var applied: bool = e.take_hit(player_node, hit)
		if applied:
			_on_reflected_hit()
			return
	# Analytic fallback only when no enemy hurtbox Area2D exists anywhere (legacy/test setups).
	if _any_enemy_has_hurtbox():
		return
	var arr = stage.get_enemies()
	if not (arr is Array):
		return
	var rect := get_rect()
	for e in arr:
		if e == null or not is_instance_valid(e):
			continue
		if not e.has_method("take_hit") or not e.has_method("get_hurt_rect"):
			continue
		var alive_flag2 = e.get("alive")
		if alive_flag2 != null and not bool(alive_flag2):
			continue
		if not rect.intersects(e.get_hurt_rect()):
			continue
		var hit2 := {
			"damage": damage,
			"posture_damage": damage * 0.6,
			"knockback": Vector2((1.0 if velocity.x >= 0.0 else -1.0) * 140.0, -50.0),
			"hitstun": 0.25,
			"kind": "counter",
			"heavy": false,
		}
		if e.take_hit(player_node, hit2):
			_on_reflected_hit()
			return


## Attacker-side feedback for a reflected projectile hit (V2 §6.2, owned by Projectile).
func _on_reflected_hit() -> void:
	var pos := position
	if stage != null:
		if stage.has_method("add_combo"):
			stage.add_combo(1)
		# V2 §6.2: reflected-projectile hits are attacker-side hits; grant the
		# same light-hit resolve as a melee hit (guard legacy test stages).
		var pl = _player()
		if pl != null and pl.has_method("add_resolve"):
			pl.add_resolve(3.5)
		if _has_fx():
			if stage.fx.has_method("hit_spark"):
				stage.fx.hit_spark(pos, false, Color(1.0, 0.86, 0.66))
			if stage.fx.has_method("damage_number"):
				stage.fx.damage_number(pos + Vector2(0.0, -14.0), damage, Color(1.0, 0.92, 0.72), false)
		if stage.has_method("hitstop"):
			stage.hitstop(REFLECT_HITSTOP)
		if stage.has_method("shake"):
			stage.shake(REFLECT_SHAKE)
	_sfx("sfx_hit", 1.1, -6.0)
	_duck_music()
	_counter_rumble()
	_remove_self()


## Counter-hit haptic (V2 §6.5), same gate style as Player: joypad connected
## and the `vibration` setting enabled.
func _counter_rumble() -> void:
	if not _vibration_enabled():
		return
	if Input.get_connected_joypads().is_empty():
		return
	Input.start_joy_vibration(0, 0.25, 0.5, 0.08)


func _vibration_enabled() -> bool:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var game := (loop as SceneTree).root.get_node_or_null("Game")
		if game != null:
			var v = null
			if game.has_method("get_setting"):
				v = game.call("get_setting", "vibration", true)
			else:
				var sd = game.get("save_data")
				if sd is Dictionary:
					var st = sd.get("settings", {})
					if st is Dictionary:
						v = st.get("vibration", true)
			return (v is bool and bool(v)) or not (v is bool)
	return true


func _any_enemy_has_hurtbox() -> bool:
	if stage == null or not stage.has_method("get_enemies"):
		return false
	var arr = stage.get_enemies()
	if not (arr is Array):
		return false
	for e in arr:
		if e == null or not is_instance_valid(e):
			continue
		if e is Area2D and e.has_meta("enemy"):
			return true
		for c in e.get_children():
			if c is Area2D and c.has_meta("enemy"):
				return true
	return false


# =====================================================================
# Helpers
# =====================================================================

func _spawn_pitch() -> float:
	match sprite_kind:
		"arrow":
			return 1.12
		"crescent":
			return 0.85
		"shard":
			return 1.22
		"orb":
			return 0.92
		"talisman":
			return 1.0
		"ghost":
			return 0.8
		_:
			return 1.0


func _player():
	if stage == null:
		return null
	var p = stage.player
	if p == null or not is_instance_valid(p):
		return null
	return p


func _entity_center(e) -> Vector2:
	if e.has_method("get_center"):
		return e.get_center()
	return e.position + Vector2(0.0, -24.0)


func _homing_target():
	if from_player:
		return _nearest_enemy()
	var p = _player()
	if p == null:
		return null
	var d = p.get("is_dead")
	if d != null and bool(d):
		return null
	return p


func _nearest_enemy():
	if stage == null or not stage.has_method("get_enemies"):
		return null
	var arr = stage.get_enemies()
	if not (arr is Array):
		return null
	var best = null
	var best_d := INF
	var best_alt = null
	var best_alt_d := INF
	for e in arr:
		if e == null or not is_instance_valid(e):
			continue
		if not e.has_method("get_hurt_rect"):
			continue
		var alive_flag = e.get("alive")
		if alive_flag != null and not bool(alive_flag):
			continue
		var d: float = position.distance_squared_to(_entity_center(e))
		var st = e.get("spawn_timer")
		var spawning: bool = st != null and float(st) > 0.0
		if spawning:
			if d < best_alt_d:
				best_alt_d = d
				best_alt = e
		else:
			if d < best_d:
				best_d = d
				best = e
	if best != null:
		return best
	return best_alt


func _x_bounds() -> Vector2:
	if stage != null and stage.has_method("get_enemy_bounds"):
		var b = stage.get_enemy_bounds()
		if b is Vector2 and (b as Vector2).y >= (b as Vector2).x:
			return b
	return Vector2(-1000000.0, 1000000.0)


func _remove_self() -> void:
	if dead:
		return
	dead = true
	if stage != null and is_instance_valid(stage) and stage.has_method("remove_projectile"):
		stage.remove_projectile(self)
	queue_free()


func _has_fx() -> bool:
	return stage != null and stage.get("fx") != null and is_instance_valid(stage.fx)


func _root_node(name: String):
	if not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(name)


func _sfx(sfx_name: String, pitch: float = 1.0, volume_db: float = 0.0) -> void:
	var audio = _root_node("Audio")
	if audio != null and audio.has_method("play_sfx"):
		audio.play_sfx(sfx_name, pitch, volume_db)


func _duck_music(amount_db: float = -3.0, hold: float = 0.10, release: float = 0.25) -> void:
	var audio = _root_node("Audio")
	if audio != null and audio.has_method("duck_music"):
		audio.duck_music(amount_db, hold, release)


# =====================================================================
# Procedural visuals
# =====================================================================

func _draw() -> void:
	var r := radius
	var col := color
	var fade := 1.0
	if lifetime < 0.35:
		fade = clampf(lifetime / 0.35, 0.0, 1.0)
	var main := Color(col.r, col.g, col.b, fade)
	var light := Color(minf(col.r + 0.38, 1.0), minf(col.g + 0.38, 1.0), minf(col.b + 0.38, 1.0), fade)
	# trail
	var n := _trail.size()
	for i in range(n):
		var tp: Vector2 = _trail[i] - position
		var k := float(i + 1) / float(n + 1)
		var tc := Color(col.r, col.g, col.b, 0.20 * k * fade)
		if from_player:
			tc = Color(0.6, 0.95, 1.0, 0.30 * k * fade)
		draw_circle(tp, r * (0.3 + 0.5 * k), tc)
	var ang := velocity.angle() if velocity.length_squared() > 0.01 else 0.0
	var dir := Vector2.from_angle(ang)
	var perp := Vector2(-dir.y, dir.x)
	match sprite_kind:
		"arrow":
			draw_line(-dir * r * 2.6, dir * r * 1.6, main, 2.0)
			draw_colored_polygon(PackedVector2Array([dir * r * 2.0, dir * r * 0.9 + perp * r * 0.6, dir * r * 0.9 - perp * r * 0.6]), light)
			draw_line(-dir * r * 2.4, -dir * r * 1.7 + perp * r * 0.55, light, 1.5)
			draw_line(-dir * r * 2.4, -dir * r * 1.7 - perp * r * 0.55, light, 1.5)
		"shard":
			var pts := PackedVector2Array([dir * r * 2.0, perp * r * 0.68, -dir * r * 2.0, -perp * r * 0.68])
			draw_colored_polygon(pts, main)
			var inner := PackedVector2Array([dir * r * 1.3, perp * r * 0.3, -dir * r * 1.2, -perp * r * 0.3])
			draw_colored_polygon(inner, light)
			draw_circle(Vector2.ZERO, r * 0.3, Color(1.0, 1.0, 1.0, 0.8 * fade))
		"talisman":
			var paper := Color(lerpf(col.r, 0.95, 0.45), lerpf(col.g, 0.92, 0.45), lerpf(col.b, 0.85, 0.45), fade)
			var rot := sin(age * 9.0) * 0.45
			draw_set_transform(Vector2.ZERO, rot, Vector2.ONE)
			draw_rect(Rect2(-r * 0.75, -r * 1.2, r * 1.5, r * 2.4), paper)
			draw_rect(Rect2(-r * 0.75, -r * 1.2, r * 1.5, r * 2.4), main, false, 1.5)
			draw_rect(Rect2(-r * 0.28, -r * 0.45, r * 0.56, r * 0.9), Color(0.85, 0.22, 0.3, fade))
			draw_line(Vector2(0.0, -r * 1.0), Vector2(0.0, r * 1.0), Color(0.3, 0.1, 0.15, 0.6 * fade), 1.0)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"crescent":
			draw_set_transform(Vector2.ZERO, ang, Vector2.ONE)
			draw_arc(Vector2(-r * 0.15, 0.0), r * 1.3, -1.15, 1.15, 10, main, maxf(2.0, r * 0.55))
			draw_arc(Vector2(-r * 0.02, 0.0), r * 1.15, -0.95, 0.95, 8, light, maxf(1.5, r * 0.22))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"ghost":
			draw_circle(Vector2.ZERO, r * 1.75, Color(col.r, col.g, col.b, 0.18 * fade))
			draw_line(Vector2.ZERO, -dir * r * 2.2, Color(col.r, col.g, col.b, 0.4 * fade), maxf(2.0, r * 0.8))
			draw_circle(Vector2.ZERO, r * 0.95, main)
			draw_circle(-dir * r * 2.0, r * 0.5, Color(col.r, col.g, col.b, 0.45 * fade))
			draw_rect(Rect2(-r * 0.45, -r * 0.3, 2.0, 3.0), Color(0.08, 0.06, 0.14, fade))
			draw_rect(Rect2(r * 0.2, -r * 0.3, 2.0, 3.0), Color(0.08, 0.06, 0.14, fade))
		_:  # orb (and unknown fallback)
			draw_circle(Vector2.ZERO, r * 1.8, Color(col.r, col.g, col.b, 0.18 * fade))
			draw_circle(Vector2.ZERO, r, main)
			draw_circle(Vector2.ZERO, r * 0.5, Color(0.08, 0.06, 0.12, fade))
			draw_rect(Rect2(-r * 0.62, -r * 0.62, 2.0, 2.0), light)
	# reflected indicator ring
	if from_player:
		draw_arc(Vector2.ZERO, r * 1.75, 0.0, TAU, 16, Color(0.6, 0.95, 1.0, 0.75 * fade), 1.5)
