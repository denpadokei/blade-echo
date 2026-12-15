class_name FXLayer
extends Node2D
## Lightweight pixel-style effects layer (CONTRACT.md §6.3, CONTRACT_V2.md §6.2 / §7.3).
## Child of Stage at world origin (0, 0). Shapes are drawn procedurally with CanvasItem
## primitives inside two child canvases:
##   - FxAdd    additive blend (slash arcs, hit sparks, rings, shockwaves, bolts, sparks)
##   - FxNormal normal blend   (dodge ghosts / dust puffs)
## Floating numbers/text are Label nodes; the screen flash is a full-viewport additive
## ColorRect on its own CanvasLayer (layer 20).
## Every effect expires and removes itself, and the active counts are capped.
## FX never plays audio (callers own SFX).

const FLASH_LAYER := 20
const LABEL_SIZE := Vector2(180.0, 28.0)
const OUTLINE_COLOR := Color(0.043, 0.055, 0.102, 1.0)
const CRIMSON := Color(0.886, 0.231, 0.306)
const GOLD := Color(1.0, 0.84, 0.45)
const IVORY := Color(0.949, 0.918, 0.843)
const CYAN := Color(0.72, 0.95, 1.0)
const SUCCESS := Color(0.498, 0.878, 0.627)
## Deterministic fan-out offsets (logical px) cycled across chained damage numbers
## so hits landed within a few frames do not stack on top of each other.
const DMG_STAGGER_OFFSETS := [
	Vector2(0.0, 0.0),
	Vector2(-13.0, 5.0),
	Vector2(12.0, 9.0),
	Vector2(-11.0, 10.0),
	Vector2(13.0, 4.0),
]
## Quiet time after which the stagger cycle starts over from the first offset.
const DMG_STAGGER_RESET := 0.75

@export_group("Screen Flash")
@export var flash_duration: float = 0.22
## Screen flash strength multiplier when Game setting reduce_motion is on.
@export_range(0.0, 1.0, 0.05) var reduce_motion_flash_mult: float = 0.35

@export_group("Budgets")
@export var max_effects: int = 110
@export var max_particles: int = 160
@export var max_labels: int = 24
@export var max_particles_per_burst: int = 48

var _effects: Array = []
var _particles: Array = []
var _labels: Array = []

var _add_draw: _FxCanvas = null
var _norm_draw: _FxCanvas = null

var _flash_layer: CanvasLayer = null
var _flash_rect: ColorRect = null
var _flash_color: Color = Color.WHITE
var _flash_alpha: float = 0.0
var _flash_t: float = 0.0
var _flash_dur: float = 0.22
var _flash_active: bool = false

var _rng := RandomNumberGenerator.new()
var _dmg_slot: int = 0
var _dmg_idle: float = 10.0


## Child canvas that forwards its _draw() to the owning FXLayer with a blend bucket.
class _FxCanvas extends Node2D:
	var fx = null
	var additive: bool = true

	func _draw() -> void:
		if fx != null:
			fx._draw_pass(self, additive)


func _init() -> void:
	_rng.randomize()
	process_mode = Node.PROCESS_MODE_PAUSABLE
	z_index = 30
	z_as_relative = false
	_flash_dur = maxf(0.02, flash_duration)
	_ensure_draw_nodes()


func _ready() -> void:
	_ensure_draw_nodes()
	_ensure_flash_layer()


func _ensure_draw_nodes() -> void:
	if _norm_draw == null or not is_instance_valid(_norm_draw):
		_norm_draw = _FxCanvas.new()
		_norm_draw.name = "FxNormal"
		_norm_draw.fx = self
		_norm_draw.additive = false
		add_child(_norm_draw)
	if _add_draw == null or not is_instance_valid(_add_draw):
		_add_draw = _FxCanvas.new()
		_add_draw.name = "FxAdd"
		_add_draw.fx = self
		_add_draw.additive = true
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		_add_draw.material = mat
		add_child(_add_draw)


# =============================================================================
# Public contract API
# =============================================================================

## Contact point helper (CONTRACT_V2.md §6.2): centre of the intersection of
## attack_rect and hurt_rect; fallback is the hurt_rect edge facing attacker_x
## at chest height (left edge when attacker_x is not given).
static func contact_point(attack_rect: Rect2, hurt_rect: Rect2, attacker_x: float = NAN) -> Vector2:
	var inter: Rect2 = attack_rect.intersection(hurt_rect)
	if inter.size.x > 0.0 and inter.size.y > 0.0:
		return inter.position + inter.size * 0.5
	var chest_y: float = hurt_rect.position.y + hurt_rect.size.y * 0.5
	var edge_x: float = hurt_rect.position.x
	if not is_nan(attacker_x):
		edge_x = hurt_rect.position.x if attacker_x <= hurt_rect.get_center().x else hurt_rect.end.x
	return Vector2(edge_x, chest_y)


## Crescent slash arc in the facing direction. kind: "light" | "heavy" | "ultimate" | "counter"
## (unknown strings fall back to a light slash). scale scales the size.
func slash(pos: Vector2, facing: int, kind: String = "light", color: Color = Color.WHITE, scale: float = 1.0) -> void:
	var f: int = 1 if facing >= 0 else -1
	var sc: float = clampf(scale, 0.2, 4.0)
	var col: Color = color if color.a > 0.0 else Color.WHITE
	var k: String = kind
	if k != "light" and k != "heavy" and k != "ultimate" and k != "counter":
		k = "light"
	var e := {
		"type": "slash", "pos": pos, "facing": f, "t": 0.0, "dur": 0.14,
		"color": col, "span": 0.95, "radius": 42.0 * sc, "width": 12.0 * sc, "double": false,
	}
	match k:
		"heavy":
			e.span = 1.25
			e.radius = 54.0 * sc
			e.width = 19.0 * sc
			e.dur = 0.22
		"ultimate":
			e.span = 1.5
			e.radius = 64.0 * sc
			e.width = 24.0 * sc
			e.dur = 0.32
			e.double = true
		"counter":
			e.span = 1.08
			e.radius = 46.0 * sc
			e.width = 15.0 * sc
			e.dur = 0.18
			e.double = true
		_:
			pass
	_add_effect(e)

	# A few flying sparks off the arc edge (particles array; skipped when particles are off).
	var base: float = 0.0 if f > 0 else PI
	var half_span: float = float(e.span) * 0.8
	var spark_count: int = 6 if k == "ultimate" else (4 if k == "heavy" else 2)
	for i in range(spark_count):
		var ang: float = base + _rng.randf_range(-half_span, half_span)
		var dir := Vector2(cos(ang), sin(ang))
		var sp: float = _rng.randf_range(140.0, 260.0) * (1.25 if k == "heavy" else 1.0)
		var padd: float = _rng.randf_range(-0.35, 0.35)
		_spawn_particle(pos + dir * float(e.radius) * 0.92, dir * sp + Vector2(-dir.y, dir.x) * sp * padd, 0.0, _rng.randf_range(0.14, 0.26), _with_alpha(col.lerp(Color.WHITE, 0.35), 0.95), _rng.randf_range(1.2, 2.0), "line", 1.5)


## Additive star / ring impact effect (core effect — always drawn, even with particles off).
## heavy: bigger star + ring. The optional 4th argument marks critical hits:
##   bool true, or a tier string ("crit" | "counter" | "heavy" | "ultimate").
func hit_spark(pos: Vector2, heavy: bool = false, color: Color = Color(1, 0.9, 0.7), crit_or_tier: Variant = null) -> void:
	var crit := false
	if crit_or_tier is bool:
		crit = bool(crit_or_tier)
	elif crit_or_tier is String:
		var tier: String = String(crit_or_tier)
		if tier == "crit" or tier == "counter" or tier == "ultimate":
			crit = true
		if tier == "heavy" or tier == "ultimate":
			heavy = true
	var col: Color = color if color.a > 0.0 else Color(1.0, 0.9, 0.7)
	var big: bool = heavy or crit
	var r0: float = 20.0 if crit else (16.0 if heavy else 11.0)
	var r1: float = 58.0 if crit else (48.0 if heavy else 28.0)
	var dur: float = 0.30 if crit else (0.26 if heavy else 0.16)
	_add_effect({
		"type": "hit_spark", "pos": pos, "t": 0.0, "dur": dur,
		"r0": r0, "r1": r1, "width": 5.5 if crit else (4.5 if heavy else 3.0),
		"core": 6.5 if crit else (5.0 if heavy else 3.5), "color": col, "crit": crit,
	})
	_spawn_particles(pos, col.lerp(Color.WHITE, 0.3), 12 if crit else (9 if heavy else 4), 300.0 if crit else (270.0 if heavy else 170.0), "line", 0.36 if big else 0.26, 320.0)
	if big:
		_add_effect({
			"type": "ring", "pos": pos, "t": 0.0, "dur": 0.24,
			"r0": 6.0, "r1": 48.0 if crit else 40.0, "width": 3.5 if crit else 3.0,
			"color": GOLD.lerp(col, 0.35) if crit else col, "fill": 0.22, "inner": false,
		})
	if crit:
		_add_effect({
			"type": "ring", "pos": pos, "t": 0.0, "dur": 0.32,
			"r0": 10.0, "r1": 66.0, "width": 2.5, "color": Color(1.0, 0.95, 0.8), "fill": 0.0, "inner": true,
		})


## White-cyan / gold perfect-guard flash: expanding rings, star and sparks.
func parry_flash(pos: Vector2) -> void:
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": 0.30,
		"r0": 6.0, "r1": 58.0, "width": 5.0, "color": CYAN, "fill": 0.35, "inner": true,
	})
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": 0.36,
		"r0": 12.0, "r1": 76.0, "width": 2.5, "color": GOLD, "fill": 0.0, "inner": false,
	})
	_add_effect({
		"type": "hit_spark", "pos": pos, "t": 0.0, "dur": 0.24,
		"r0": 22.0, "r1": 60.0, "width": 4.5, "core": 6.5, "color": Color(0.95, 0.99, 1.0), "crit": true,
	})
	_spawn_particles(pos, Color(0.85, 0.97, 1.0), 14, 300.0, "line", 0.36, 240.0)
	_spawn_particles(pos, GOLD, 6, 180.0, "square", 0.30, 200.0)


## Fading silhouette afterimage left by a dash (normal blend).
func dodge_ghost(pos: Vector2, facing: int, color: Color) -> void:
	_add_ghost(pos, facing, color, 0.24, 1.0, 0.6)


## Optional: generic afterimage with custom scale (normal blend).
func ghost_afterimage(pos: Vector2, facing: int, color: Color = Color.WHITE, scale: float = 1.0) -> void:
	_add_ghost(pos, facing, color, 0.30, clampf(scale, 0.3, 3.0), 0.5)


## Burst of small square/line sparks. Skipped entirely when Game setting particles is off.
## Semi-transparent colours (dust / smoke, alpha < 0.85) use normal blend.
func spark_burst(pos: Vector2, color: Color, count: int = 10, speed: float = 220.0) -> void:
	var col: Color = color if color.a > 0.0 else Color.WHITE
	_spawn_particles(pos, col, clampi(count, 0, max_particles_per_burst), maxf(10.0, speed), "square", 0.4, 240.0, Vector2.ZERO, 1.0, col.a >= 0.85)


## Floating rounded damage number. Skipped entirely when settings.damage_numbers is false.
func damage_number(pos: Vector2, amount: float, color: Color = Color.WHITE, crit: bool = false) -> void:
	if not _damage_numbers_enabled():
		return
	var txt: String = str(int(round(amount)))
	var col: Color = color if color.a > 0.0 else Color.WHITE
	# Cycle the fan-out slot; a pause longer than one popup lifetime resets it.
	if _dmg_idle > DMG_STAGGER_RESET:
		_dmg_slot = 0
	else:
		_dmg_slot = (_dmg_slot + 1) % DMG_STAGGER_OFFSETS.size()
	_dmg_idle = 0.0
	var off: Vector2 = DMG_STAGGER_OFFSETS[_dmg_slot]
	if crit:
		if _is_near_white(col):
			col = GOLD
		_spawn_label(pos + Vector2(0.0, -4.0) + off, txt, col.lightened(0.18), 16, 0.80, 44.0, 1.6, CRIMSON, 5)
	else:
		if _is_near_white(col):
			col = IVORY
		_spawn_label(pos + off, txt, col, 12, 0.70, 34.0, 1.35, OUTLINE_COLOR, 4)


## Generic floating text (never suppressed by damage_numbers). e.g. "BREAK", "見切り".
func text_popup(pos: Vector2, text: String, color: Color = Color.WHITE, size: int = 12) -> void:
	if text == "":
		return
	var col: Color = color if color.a > 0.0 else Color.WHITE
	var fs: int = clampi(size, 10, 20)
	var pop: float = 1.55 if fs >= 16 else 1.3
	_spawn_label(pos, text, col, fs, 0.9, 30.0, pop, OUTLINE_COLOR, 4)


## Enemy death: ring + shards + sparks. big for bosses. (Particles gated by particles setting.)
func death_burst(pos: Vector2, color: Color, big: bool = false) -> void:
	var col: Color = color if color.a > 0.0 else Color(1.0, 0.35, 0.42)
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": 0.60 if big else 0.34,
		"r0": 8.0, "r1": 150.0 if big else 64.0, "width": 7.0 if big else 4.0,
		"color": col, "fill": 0.28, "inner": true,
	})
	_add_effect({
		"type": "hit_spark", "pos": pos, "t": 0.0, "dur": 0.32,
		"r0": 18.0, "r1": 84.0 if big else 42.0, "width": 4.5, "core": 6.0,
		"color": col.lerp(Color.WHITE, 0.4), "crit": big,
	})
	_spawn_particles(pos, col, 38 if big else 16, 340.0 if big else 200.0, "square", 0.65 if big else 0.46, 280.0)
	_spawn_particles(pos, Color(1.0, 1.0, 1.0, 0.9), 12 if big else 5, 280.0 if big else 190.0, "line", 0.34, 200.0)


## Green rising ring and plus-shaped motes.
func heal_effect(pos: Vector2) -> void:
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": 0.5,
		"r0": 8.0, "r1": 42.0, "width": 3.0, "color": SUCCESS, "fill": 0.22, "inner": true,
	})
	_spawn_particles(pos + Vector2(0.0, -6.0), SUCCESS, 8, 46.0, "plus", 0.62, -55.0, Vector2(0.0, -92.0))
	_spawn_particles(pos + Vector2(0.0, -6.0), IVORY, 5, 36.0, "square", 0.55, -40.0, Vector2(0.0, -74.0))


## Expanding ground ring. duration ~0.35 s by default.
func shockwave(pos: Vector2, radius: float, color: Color, duration: float = 0.35) -> void:
	var col: Color = color if color.a > 0.0 else Color.WHITE
	var dur: float = clampf(duration, 0.05, 3.0)
	var rad: float = maxf(12.0, radius)
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": dur,
		"r0": 10.0, "r1": rad, "width": 5.0, "color": col, "fill": 0.16, "inner": true,
	})
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": dur * 1.25,
		"r0": 6.0, "r1": rad * 0.8, "width": 2.5, "color": Color(1.0, 1.0, 1.0, 0.9), "fill": 0.0, "inner": false,
	})
	_spawn_particles(pos, col, 8, 130.0, "square", 0.36, 180.0, Vector2(0.0, -40.0))


## Jagged bolt from the sky into pos, with ground flash and sparks.
func lightning_bolt(pos: Vector2, height: float = 220.0, color: Color = Color(0.8, 0.95, 1.0)) -> void:
	var col: Color = color if color.a > 0.0 else Color(0.8, 0.95, 1.0)
	var h: float = clampf(height, 30.0, 900.0)
	var segs := 7
	var top: Vector2 = pos + Vector2(_rng.randf_range(-18.0, 18.0), -h)
	var pts: Array = []
	for i in range(segs + 1):
		var f: float = float(i) / float(segs)
		var p: Vector2 = top.lerp(pos, f)
		if i > 0 and i < segs:
			p.x += _rng.randf_range(-16.0, 16.0) * (1.0 - f * 0.4)
		pts.append(p)
	var bi: int = 2 + (_rng.randi() % 2)
	var fwd: float = 1.0 if _rng.randf() < 0.5 else -1.0
	var branch: Array = [
		pts[bi],
		pts[bi] + Vector2(fwd * _rng.randf_range(14.0, 26.0), 22.0),
		pts[bi] + Vector2(fwd * _rng.randf_range(20.0, 38.0), 46.0),
	]
	_add_effect({
		"type": "bolt", "pos": pos, "points": pts, "branch": branch, "t": 0.0, "dur": 0.28,
		"width": 3.0, "color": col,
	})
	_add_effect({
		"type": "ring", "pos": pos, "t": 0.0, "dur": 0.30,
		"r0": 6.0, "r1": 36.0, "width": 3.0, "color": col, "fill": 0.3, "inner": false,
	})
	_spawn_particles(pos, col, 8, 150.0, "line", 0.30, 260.0, Vector2(0.0, -90.0))


## Full-viewport additive flash on a CanvasLayer (layer 20), fading over flash_duration.
## Strength is attenuated (x reduce_motion_flash_mult) when Game setting reduce_motion is on.
func screen_flash(color: Color = Color.WHITE, strength: float = 0.35) -> void:
	_ensure_flash_layer()
	if _flash_rect == null or not is_instance_valid(_flash_rect):
		return
	if is_inside_tree() and get_viewport() != null:
		var vs: Vector2 = get_viewport().get_visible_rect().size
		if vs.x > 0.0 and vs.y > 0.0 and _flash_rect.size != vs:
			_flash_rect.size = vs
	var s: float = clampf(strength, 0.0, 1.0)
	if _reduce_motion():
		s *= clampf(reduce_motion_flash_mult, 0.0, 1.0)
	if s <= 0.0:
		return
	_flash_color = Color(color.r, color.g, color.b)
	_flash_alpha = maxf(_flash_alpha * _flash_fade(), s)
	_flash_t = 0.0
	_flash_dur = maxf(0.02, flash_duration)
	_flash_active = true
	_apply_flash()


# =============================================================================
# Process loop
# =============================================================================

func _process(delta: float) -> void:
	var dirty := false
	_dmg_idle += delta

	# Timed drawn effects.
	if not _effects.is_empty():
		var i: int = _effects.size() - 1
		while i >= 0:
			var e = _effects[i]
			e.t = float(e.t) + delta
			if float(e.t) >= float(e.dur):
				_effects.remove_at(i)
			i -= 1
		dirty = true

	# Particles (cleared immediately when the particles setting is turned off).
	if not _particles.is_empty():
		if not _particles_enabled():
			_particles.clear()
			dirty = true
		else:
			var j: int = _particles.size() - 1
			while j >= 0:
				var pt = _particles[j]
				pt.age = float(pt.age) + delta
				if float(pt.age) >= float(pt.life):
					_particles.remove_at(j)
				else:
					pt.vel = pt.vel + Vector2(0.0, float(pt.grav) * delta)
					pt.vel = pt.vel.lerp(Vector2.ZERO, clampf(float(pt.drag) * delta, 0.0, 1.0))
					pt.pos = pt.pos + pt.vel * delta
				j -= 1
			dirty = true

	# Floating labels.
	if not _labels.is_empty():
		var k: int = _labels.size() - 1
		while k >= 0:
			var l = _labels[k]
			l.age = float(l.age) + delta
			var node = l.node
			if float(l.age) >= float(l.life) or node == null or not is_instance_valid(node):
				if node != null and is_instance_valid(node):
					node.queue_free()
				_labels.remove_at(k)
				k -= 1
				continue
			var p: float = clampf(float(l.age) / float(l.life), 0.0, 1.0)
			var rise: float = float(l.rise) * (1.0 - (1.0 - p) * (1.0 - p))
			node.position = l.base_pos + Vector2(-LABEL_SIZE.x * 0.5, -LABEL_SIZE.y * 0.5) - Vector2(0.0, rise)
			var alpha: float = 1.0 if p < 0.62 else clampf(1.0 - (p - 0.62) / 0.38, 0.0, 1.0)
			var pop_p: float = clampf(float(l.age) / 0.10, 0.0, 1.0)
			var sc: float = lerpf(float(l.pop), 1.0, pop_p)
			node.scale = Vector2(sc, sc)
			node.modulate = Color(1.0, 1.0, 1.0, alpha)
			k -= 1

	# Screen flash.
	if _flash_active:
		_flash_t += delta
		if _flash_t >= _flash_dur:
			_flash_active = false
			_flash_alpha = 0.0
		_apply_flash()

	if dirty:
		_redraw_canvases()


func _redraw_canvases() -> void:
	if _add_draw != null and is_instance_valid(_add_draw):
		_add_draw.queue_redraw()
	if _norm_draw != null and is_instance_valid(_norm_draw):
		_norm_draw.queue_redraw()


# =============================================================================
# Drawing (called from the child canvases' _draw)
# =============================================================================

## Renders the effects and particles belonging to one blend bucket.
func _draw_pass(canvas: CanvasItem, additive: bool) -> void:
	for e in _effects:
		var is_add: bool = String(e.type) != "ghost"
		if is_add != additive:
			continue
		var dur: float = maxf(0.0001, float(e.dur))
		var p: float = clampf(float(e.t) / dur, 0.0, 1.0)
		match String(e.type):
			"slash":
				_draw_slash(canvas, e, p)
			"hit_spark":
				_draw_hit_spark(canvas, e, p)
			"ring":
				_draw_ring(canvas, e, p)
			"ghost":
				_draw_ghost(canvas, e, p)
			"bolt":
				_draw_bolt(canvas, e, p)
			_:
				pass
	for pt in _particles:
		if bool(pt.get("add", true)) != additive:
			continue
		_draw_particle(canvas, pt)


func _draw_slash(canvas: CanvasItem, e: Dictionary, p: float) -> void:
	var col: Color = e.color
	var facing: int = int(e.facing)
	var base: float = 0.0 if facing >= 0 else PI
	var ease_p: float = 1.0 - (1.0 - p) * (1.0 - p)
	var grow: float = 0.84 + 0.26 * ease_p
	var alpha: float = pow(1.0 - p, 1.35)
	var span: float = float(e.span)
	var r: float = float(e.radius) * grow
	var w: float = float(e.width)
	var pos: Vector2 = e.pos
	# Soft outer glow band.
	canvas.draw_arc(pos, r, base - span, base + span, 14, _with_alpha(col, 0.32 * alpha), w * 1.7, false)
	# Main crescent.
	canvas.draw_arc(pos, r, base - span, base + span, 14, _with_alpha(col, 0.92 * alpha), w, false)
	# Bright inner core (hot edge).
	canvas.draw_arc(pos, r * 0.93, base - span * 0.72, base + span * 0.72, 12, Color(1.0, 1.0, 1.0, 0.85 * alpha), maxf(1.5, w * 0.32), false)
	if bool(e.double):
		canvas.draw_arc(pos, r * 1.22, base - span * 0.8, base + span * 0.8, 14, Color(1.0, 0.95, 0.82, 0.6 * alpha), maxf(1.5, w * 0.42), false)


func _draw_hit_spark(canvas: CanvasItem, e: Dictionary, p: float) -> void:
	var pos: Vector2 = e.pos
	var col: Color = e.color
	var a: float = 1.0 - p
	var ease_p: float = 1.0 - (1.0 - p) * (1.0 - p)
	var radius: float = lerpf(float(e.r0), float(e.r1), ease_p)
	var w: float = maxf(1.0, float(e.width) * (0.45 + 0.55 * a))
	# Four-point star: long cross + short diagonals.
	canvas.draw_line(pos + Vector2(-radius, 0.0), pos + Vector2(radius, 0.0), _with_alpha(col, 0.95 * a), w, false)
	canvas.draw_line(pos + Vector2(0.0, -radius), pos + Vector2(0.0, radius), _with_alpha(col, 0.95 * a), w, false)
	var d: float = radius * 0.58
	if bool(e.get("crit", false)):
		# Critical hits add a second rotated cross for a sharper starburst.
		var diag0 := [PI * 0.25, PI * 0.75, PI * 1.25, PI * 1.75]
		for ang in diag0:
			var d0 := Vector2(cos(float(ang)), sin(float(ang)))
			canvas.draw_line(pos + d0 * d * 0.2, pos + d0 * d * 1.35, _with_alpha(GOLD.lerp(col, 0.4), 0.9 * a), maxf(1.0, w * 0.8), false)
	var diag := [PI * 0.25, PI * 0.75, PI * 1.25, PI * 1.75]
	for ang in diag:
		var dir := Vector2(cos(float(ang)), sin(float(ang)))
		canvas.draw_line(pos + dir * d * 0.3, pos + dir * d, _with_alpha(col, 0.7 * a), maxf(1.0, w * 0.6), false)
	# Hot white core pixel.
	var cs: float = float(e.core) * (1.25 - p * 0.75)
	canvas.draw_rect(Rect2(pos.x - cs, pos.y - cs, cs * 2.0, cs * 2.0), Color(1.0, 1.0, 1.0, 0.92 * a))


func _draw_ring(canvas: CanvasItem, e: Dictionary, p: float) -> void:
	var pos: Vector2 = e.pos
	var col: Color = e.color
	var ease_p: float = 1.0 - (1.0 - p) * (1.0 - p)
	var r: float = lerpf(float(e.r0), float(e.r1), ease_p)
	var a: float = pow(1.0 - p, 1.2)
	var w: float = maxf(1.0, float(e.width) * (1.0 - p * 0.7))
	# Pixel-style ring built from straight segments rather than smooth curves.
	_poly_ring(canvas, pos, r, _with_alpha(col, 0.92 * a), w)
	var fill: float = float(e.get("fill", 0.0))
	if fill > 0.0 and p < 0.35:
		canvas.draw_circle(pos, r * 0.85, _with_alpha(col, fill * (1.0 - p / 0.35)))
	if bool(e.get("inner", false)) and p > 0.12:
		var p2: float = clampf((p - 0.12) / 0.88, 0.0, 1.0)
		var r2: float = lerpf(float(e.r0), float(e.r1), 1.0 - (1.0 - p2) * (1.0 - p2)) * 0.72
		_poly_ring(canvas, pos, r2, _with_alpha(col, 0.55 * pow(1.0 - p2, 1.3)), maxf(1.0, float(e.width) * 0.5))


func _poly_ring(canvas: CanvasItem, center: Vector2, radius: float, color: Color, width: float) -> void:
	var segs := 26
	var pts := PackedVector2Array()
	for i in range(segs + 1):
		var ang: float = TAU * float(i) / float(segs)
		pts.append(center + Vector2(cos(ang), sin(ang)) * radius)
	canvas.draw_polyline(pts, color, width, false)


func _draw_ghost(canvas: CanvasItem, e: Dictionary, p: float) -> void:
	var pos: Vector2 = e.pos
	var col: Color = e.color
	var f: float = float(e.facing) * float(e.scale)
	var sc: float = float(e.scale)
	var a: float = (1.0 - p) * float(e.alpha_mult)
	var c: Color = _with_alpha(col, a)
	var c2: Color = _with_alpha(col.lerp(Color.WHITE, 0.45), a * 0.9)
	# Speed streaks trailing behind the dash.
	var streak_shift: float = 10.0 * p
	_mrect(canvas, pos, f, sc, -30.0 - streak_shift, -36.0, -10.0 - streak_shift, -33.0, _with_alpha(col, a * 0.5))
	_mrect(canvas, pos, f, sc, -26.0 - streak_shift, -25.0, -11.0 - streak_shift, -22.0, _with_alpha(col, a * 0.42))
	_mrect(canvas, pos, f, sc, -34.0 - streak_shift, -13.0, -10.0 - streak_shift, -10.0, _with_alpha(col, a * 0.35))
	# Leaning swordsman silhouette.
	_mrect(canvas, pos, f, sc, -8.0, -17.0, -3.0, 0.0, c)
	_mrect(canvas, pos, f, sc, 2.0, -17.0, 7.0, 0.0, c)
	_mrect(canvas, pos, f, sc, -6.0, -35.0, 9.0, -16.0, c)
	_mrect(canvas, pos, f, sc, -3.0, -46.0, 8.0, -36.0, c)
	_mrect(canvas, pos, f, sc, -16.0, -35.0, -6.0, -31.0, c2)
	_mrect(canvas, pos, f, sc, 6.0, -34.0, 30.0, -30.0, c2)


func _draw_bolt(canvas: CanvasItem, e: Dictionary, p: float) -> void:
	var col: Color = e.color
	var a: float = 1.0 - p
	if p < 0.4 and int(p * 70.0) % 2 == 0:
		a *= 0.55
	var pts: Array = e.points
	var w: float = float(e.width)
	# Outer glow then bright core.
	for i in range(pts.size() - 1):
		canvas.draw_line(pts[i], pts[i + 1], _with_alpha(col, 0.32 * a), w * 2.6, false)
	for i in range(pts.size() - 1):
		canvas.draw_line(pts[i], pts[i + 1], _with_alpha(col, 0.95 * a), w, false)
	for i in range(pts.size() - 1):
		canvas.draw_line(pts[i], pts[i + 1], Color(1.0, 1.0, 1.0, 0.85 * a), maxf(1.0, w * 0.4), false)
	var branch: Array = e.branch
	for i in range(branch.size() - 1):
		canvas.draw_line(branch[i], branch[i + 1], _with_alpha(col, 0.75 * a), maxf(1.5, w * 0.6), false)
	# Ground flash where the bolt lands.
	_poly_ring(canvas, e.pos, float(e.width) * (3.0 + 9.0 * p), _with_alpha(col, 0.7 * a), maxf(1.5, 2.5 * (1.0 - p)))


func _draw_particle(canvas: CanvasItem, pt: Dictionary) -> void:
	var p: float = clampf(float(pt.age) / maxf(0.0001, float(pt.life)), 0.0, 1.0)
	var a: float = 1.0 - p * p
	var base: Color = pt.color
	var col: Color = Color(base.r, base.g, base.b, base.a * a)
	var pos: Vector2 = pt.pos
	match String(pt.shape):
		"line":
			var v: Vector2 = pt.vel * 0.05
			canvas.draw_line(pos, pos - v, col, maxf(1.0, float(pt.size)), false)
		"plus":
			var s: float = float(pt.size)
			canvas.draw_rect(Rect2(pos.x - s * 1.5, pos.y - s * 0.5, s * 3.0, s), col)
			canvas.draw_rect(Rect2(pos.x - s * 0.5, pos.y - s * 1.5, s, s * 3.0), col)
		_:
			var s2: float = float(pt.size) * (1.0 - p * 0.5)
			canvas.draw_rect(Rect2(pos.x - s2, pos.y - s2, s2 * 2.0, s2 * 2.0), col)


# =============================================================================
# Internals
# =============================================================================

func _with_alpha(c: Color, a: float) -> Color:
	return Color(c.r, c.g, c.b, clampf(c.a * a, 0.0, 1.0))


func _is_near_white(c: Color) -> bool:
	return c.r > 0.92 and c.g > 0.92 and c.b > 0.92


## Mirrored rect helper: coordinates are given in right-facing local space and
## mirrored/scaled around pos.
func _mrect(canvas: CanvasItem, pos: Vector2, f: float, sc: float, x0: float, y0: float, x1: float, y1: float, color: Color) -> void:
	var ax: float = x0 * f * sc
	var bx: float = x1 * f * sc
	var left: float = minf(ax, bx)
	var w: float = absf(bx - ax)
	var top: float = y0 * sc
	var h: float = (y1 - y0) * sc
	if w <= 0.0 or h == 0.0:
		return
	canvas.draw_rect(Rect2(pos.x + left, pos.y + top, w, h), color)


func _add_effect(e: Dictionary) -> void:
	while _effects.size() >= maxi(1, max_effects):
		_effects.pop_front()
	_effects.append(e)
	_redraw_canvases()


func _spawn_particle(pos: Vector2, vel: Vector2, grav: float, life: float, color: Color, size: float, shape: String = "square", drag: float = 2.5, additive: bool = true) -> void:
	if not _particles_enabled():
		return
	while _particles.size() >= maxi(1, max_particles):
		_particles.pop_front()
	_particles.append({
		"pos": pos, "vel": vel, "grav": grav, "age": 0.0, "life": maxf(0.02, life),
		"color": color, "size": maxf(0.5, size), "shape": shape, "drag": maxf(0.0, drag),
		"add": additive,
	})


func _spawn_particles(pos: Vector2, color: Color, count: int, speed: float, shape: String = "square", life: float = 0.4, grav: float = 240.0, bias: Vector2 = Vector2.ZERO, spread: float = 1.0, additive: bool = true) -> void:
	if not _particles_enabled():
		return
	var n: int = clampi(count, 0, maxi(0, max_particles_per_burst))
	for i in range(n):
		var ang: float = _rng.randf_range(0.0, TAU)
		var sp: float = speed * _rng.randf_range(0.3, 1.0)
		var vel: Vector2 = Vector2(cos(ang) * spread, sin(ang) * spread) * sp + bias
		var lf: float = life * _rng.randf_range(0.65, 1.15)
		var sz: float = _rng.randf_range(1.3, 2.4)
		_spawn_particle(pos, vel, grav, lf, color, sz, shape, 2.5, additive)


func _add_ghost(pos: Vector2, facing: int, color: Color, dur: float, scale: float, alpha_mult: float) -> void:
	var col: Color = color if color.a > 0.0 else Color.WHITE
	_add_effect({
		"type": "ghost", "pos": pos, "facing": 1 if facing >= 0 else -1, "t": 0.0, "dur": maxf(0.05, dur),
		"color": col, "scale": scale, "alpha_mult": alpha_mult,
	})


func _spawn_label(pos: Vector2, text: String, color: Color, font_size: int, life: float, rise: float, pop: float, outline_color: Color = OUTLINE_COLOR, outline_size: int = 4) -> void:
	if text == "":
		return
	while _labels.size() >= maxi(1, max_labels):
		var old = _labels.pop_front()
		if old.node != null and is_instance_valid(old.node):
			old.node.queue_free()
	var lbl := Label.new()
	lbl.name = "FXText"
	lbl.text = text
	lbl.add_theme_font_override("font", GameData.font())
	lbl.add_theme_font_size_override("font_size", font_size)
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_color_override("font_outline_color", outline_color)
	lbl.add_theme_constant_override("outline_size", outline_size)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.size = LABEL_SIZE
	lbl.pivot_offset = LABEL_SIZE * 0.5
	lbl.position = pos + Vector2(-LABEL_SIZE.x * 0.5, -LABEL_SIZE.y * 0.5)
	lbl.scale = Vector2(pop, pop)
	lbl.modulate = Color(1.0, 1.0, 1.0, 1.0)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(lbl)
	_labels.append({
		"node": lbl, "base_pos": pos, "age": 0.0, "life": maxf(0.1, life), "rise": rise, "pop": pop,
	})


func _setting_bool(key: String, default_value: bool) -> bool:
	if Game == null:
		return default_value
	if Game.has_method("get_setting"):
		var v = Game.get_setting(key, default_value)
		if v is bool:
			return bool(v)
		return default_value
	var sd = Game.save_data
	if sd is Dictionary:
		var st = (sd as Dictionary).get("settings", {})
		if st is Dictionary and (st as Dictionary).has(key):
			return bool((st as Dictionary)[key])
	return default_value


func _damage_numbers_enabled() -> bool:
	return _setting_bool("damage_numbers", true)


func _particles_enabled() -> bool:
	return _setting_bool("particles", true)


func _reduce_motion() -> bool:
	return _setting_bool("reduce_motion", false)


func _ensure_flash_layer() -> void:
	if _flash_layer != null and is_instance_valid(_flash_layer):
		return
	_flash_layer = CanvasLayer.new()
	_flash_layer.name = "FXScreenFlash"
	_flash_layer.layer = FLASH_LAYER
	add_child(_flash_layer)
	_flash_rect = ColorRect.new()
	_flash_rect.name = "FlashRect"
	_flash_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_flash_rect.material = mat
	_flash_rect.color = Color(1.0, 1.0, 1.0, 0.0)
	_flash_rect.position = Vector2.ZERO
	_flash_rect.size = Vector2(640.0, 360.0)
	if is_inside_tree() and get_viewport() != null:
		var vs: Vector2 = get_viewport().get_visible_rect().size
		if vs.x > 0.0 and vs.y > 0.0:
			_flash_rect.size = vs
	_flash_layer.add_child(_flash_rect)
	_flash_rect.visible = false


func _flash_fade() -> float:
	if not _flash_active or _flash_dur <= 0.0:
		return 0.0
	return clampf(1.0 - _flash_t / _flash_dur, 0.0, 1.0)


func _apply_flash() -> void:
	if _flash_rect == null or not is_instance_valid(_flash_rect):
		return
	var a: float = _flash_alpha * _flash_fade()
	if a <= 0.001:
		_flash_rect.visible = false
		return
	_flash_rect.visible = true
	_flash_rect.color = Color(_flash_color.r, _flash_color.g, _flash_color.b, a)
