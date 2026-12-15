class_name Enemy
extends CharacterBody2D
## Normal enemy implementation for BLADE ECHO (V2 contract §3, §6.4).
## Body: CharacterBody2D on layer enemy_body (4) / mask world (2).
## Child Hurtbox (Area2D, layer 8, meta "enemy") mirrors get_hurt_rect().
## Child AttackArea (Area2D, layer 0, mask 16) is aligned during windup + active
## and queried for the player hurtbox on active frames.
## Boss (scripts/game/boss.gd) extends this class and overrides lifecycle hooks.

# --- contract fields ---
var stage = null
var archetype: String = "ashigaru"
var display_name: String = ""
var hp: float = 1.0
var max_hp: float = 1.0
var posture: float = 0.0
var max_posture: float = 20.0
var poise: float = 10.0
var phase: int = 1
var is_boss: bool = false
var alive: bool = true
var elite: bool = false
var facing: int = -1
var state: String = "spawn"
var spawn_timer: float = 0.0
var death_timer: float = 0.0
var is_summon: bool = false

# --- V2 @export tuning (contract §4) ---
@export_group("Enemy V2 Tuning")
@export var spawn_duration: float = 0.35
@export var death_duration: float = 0.6
@export var death_fade_start: float = 0.12
@export var gravity: float = 1500.0
@export var walk_speed_mult: float = 1.0
@export var attack_cooldown_mult: float = 1.0
@export var hitstun_mult: float = 1.0
@export var knockback_resist: float = 1.0
@export var hit_flash_duration: float = 0.09
@export var target_shake_duration: float = 0.09
@export var target_shake_pixels: float = 3.0
@export var tuning: Dictionary = {
	"elite_cooldown_mult": 0.85,
	"posture_max_mult": 1.25,
	"parry_posture_frac": 0.28,
	"parry_stagger": 0.95,
	"parry_posture_full_dur": 1.5,
	"posture_break_stagger": 1.25,
	"hurt_stun_default": 0.25,
	"kb_min_decay": 900.0,
	"separation_dist": 26.0,
	"screen_flash_reduce_mult": 0.35,
}

# --- extra state ---
var passive: bool = false
var stat_damage: float = 10.0
var move_speed: float = 80.0
var souls: int = 0

# --- V2 endless scaling opts (contract §7.2) ---
var hp_mult: float = 1.0
var damage_mult: float = 1.0
var speed_mult: float = 1.0
var souls_mult: float = 1.0

# --- V2 data / scene nodes ---
var _data: EnemyData = null
var body_shape: CollisionShape2D = null
var hurtbox: Area2D = null
var hurt_shape: CollisionShape2D = null
var attack_area: Area2D = null
var _attack_shape: CollisionShape2D = null
var _atk_on: bool = false
var _atk_applied: bool = false
var _atk_rect: Rect2 = Rect2()
var _setup_done: bool = false

const KNOWN_KINDS := ["ashigaru", "ronin", "archer", "shinobi", "brute", "sohei", "onmyoji"]
## Light-hit super armor while an enemy is mid-attack: suppresses hitstun/attack
## cancellation only, not damage, posture, flash, shake or knockback.
## ashigaru stays interruptible for onboarding; brute keeps its own smash/belly rule.
const LIGHT_ARMOR_ARCHETYPES := ["ronin", "archer", "shinobi", "sohei", "onmyoji"]
const LIGHT_ARMOR_STATES := ["windup", "attack", "cast", "dash"]
const GOLD := Color(0.949, 0.824, 0.541)
const GLINT_RED := Color(1.0, 0.35, 0.3)
const LAYER_ENEMY_BODY := 4
const LAYER_WORLD := 2
const LAYER_ENEMY_HURTBOX := 8
const LAYER_PLAYER_HURTBOX := 16
const STYLE := {
	"ashigaru": {"w": 18.0, "h": 44.0, "color": Color(0.55, 0.66, 0.78), "weapon": 30.0},
	"ronin": {"w": 19.0, "h": 46.0, "color": Color(0.74, 0.34, 0.3), "weapon": 28.0},
	"archer": {"w": 16.0, "h": 42.0, "color": Color(0.5, 0.64, 0.4), "weapon": 22.0},
	"shinobi": {"w": 16.0, "h": 42.0, "color": Color(0.34, 0.42, 0.62), "weapon": 26.0},
	"brute": {"w": 30.0, "h": 62.0, "color": Color(0.8, 0.56, 0.32), "weapon": 34.0},
	"sohei": {"w": 19.0, "h": 48.0, "color": Color(0.88, 0.58, 0.3), "weapon": 44.0},
	"onmyoji": {"w": 16.0, "h": 44.0, "color": Color(0.7, 0.56, 0.9), "weapon": 16.0},
}

# --- sprite metadata / shader cache (shared by all enemies / bosses) ---
static var _sheet_meta: Dictionary = {}
static var _sheet_meta_loaded: bool = false
static var _shader_res: Shader = null
static var _shader_checked: bool = false
static var _data_cache: Dictionary = {}

# --- visual state ---
var _has_sprite: bool = false
var sprite: Sprite2D = null
var _shader_mat: ShaderMaterial = null
var _anim_meta: Dictionary = {}
var _anim: String = ""
var _anim_row: int = 0
var _anim_frames: int = 1
var _anim_fps: float = 8.0
var _anim_loop: bool = true
var _anim_t: float = 0.0
var _anim_frame: int = 0
var _frame_w: int = 96
var _frame_h: int = 96
var _sheet_cols: int = 8
var _visual_y: float = 0.0
var _shake_off: Vector2 = Vector2.ZERO
var _shake_t: float = 0.0
var _shake_amp: float = 0.0
var _flash: float = 0.0
var _fx_rng: RandomNumberGenerator = RandomNumberGenerator.new()

# --- runtime state ---
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _time: float = 0.0
var _state_t: float = 0.0
var _state_dur: float = 0.0
var _spawn_dur: float = 0.35
var _kb: Vector2 = Vector2.ZERO
var _move_vx: float = 0.0
var _last_delta: float = 0.016
var _flash_t: float = 0.0
var _glint_t: float = 0.0
var _ai_cd: float = 0.0
var _talisman_cd: float = 0.0
var _close_timer: float = 0.0
var _retreat_t: float = 0.0
var _cornered: bool = false
var _last_attack: String = ""
var _death_notified: bool = false
var _free_requested: bool = false

# --- action engine ---
var _act_id: String = ""
var _act_phase: String = ""      # "windup" | "active" | "recover"
var _act_t: float = 0.0
var _act: Dictionary = {}
var _hit_done: bool = false
var _cast_fired: int = 0
var _act_start_x: float = 0.0


# =====================================================================
# EnemyData loading (V2)
# =====================================================================

static func load_enemy_data(key: String) -> EnemyData:
	if key == "":
		return null
	if _data_cache.has(key):
		var cached = _data_cache[key]
		if cached is EnemyData:
			return cached as EnemyData
		return null
	var res: EnemyData = EnemyData.load_for(key)
	_data_cache[key] = res
	return res


# =====================================================================
# Scene nodes (found in enemy.tscn / boss.tscn, created when missing)
# =====================================================================

func _ensure_nodes() -> void:
	collision_layer = LAYER_ENEMY_BODY
	collision_mask = LAYER_WORLD
	motion_mode = CharacterBody2D.MOTION_MODE_GROUNDED
	up_direction = Vector2.UP
	# Body shape.
	body_shape = get_node_or_null("CollisionShape") as CollisionShape2D
	if body_shape == null:
		body_shape = get_node_or_null("CollisionShape2D") as CollisionShape2D
	if body_shape == null:
		body_shape = CollisionShape2D.new()
		body_shape.name = "CollisionShape"
		add_child(body_shape)
	if body_shape.shape == null or not (body_shape.shape is RectangleShape2D):
		body_shape.shape = RectangleShape2D.new()
	# Hurtbox (contract layer enemy_hurtbox = 8, meta "enemy").
	hurtbox = get_node_or_null("Hurtbox") as Area2D
	if hurtbox == null:
		hurtbox = Area2D.new()
		hurtbox.name = "Hurtbox"
		add_child(hurtbox)
	hurtbox.collision_layer = LAYER_ENEMY_HURTBOX
	hurtbox.collision_mask = 0
	hurtbox.monitoring = false
	hurtbox.monitorable = true
	hurtbox.set_meta("enemy", self)
	hurt_shape = hurtbox.get_node_or_null("HurtboxShape") as CollisionShape2D
	if hurt_shape == null:
		hurt_shape = hurtbox.get_node_or_null("CollisionShape") as CollisionShape2D
	if hurt_shape == null:
		hurt_shape = CollisionShape2D.new()
		hurt_shape.name = "HurtboxShape"
		hurtbox.add_child(hurt_shape)
	if hurt_shape.shape == null or not (hurt_shape.shape is RectangleShape2D):
		hurt_shape.shape = RectangleShape2D.new()
	# AttackArea (contract layer 0 / mask enemy_attack target = 16).
	attack_area = get_node_or_null("AttackArea") as Area2D
	if attack_area == null:
		attack_area = Area2D.new()
		attack_area.name = "AttackArea"
		add_child(attack_area)
	attack_area.collision_layer = 0
	attack_area.collision_mask = LAYER_PLAYER_HURTBOX
	attack_area.monitoring = true
	attack_area.monitorable = false
	_attack_shape = attack_area.get_node_or_null("AttackShape") as CollisionShape2D
	if _attack_shape == null:
		_attack_shape = attack_area.get_node_or_null("CollisionShape") as CollisionShape2D
	if _attack_shape == null:
		_attack_shape = CollisionShape2D.new()
		_attack_shape.name = "AttackShape"
		attack_area.add_child(_attack_shape)
	if _attack_shape.shape == null or not (_attack_shape.shape is RectangleShape2D):
		_attack_shape.shape = RectangleShape2D.new()


func _configure_shapes() -> void:
	_ensure_nodes()
	var w := _body_width()
	var h := _body_height()
	# Fresh shape resources per instance (never share mutable sizes across enemies).
	var bs := RectangleShape2D.new()
	bs.size = Vector2(w, h)
	body_shape.shape = bs
	body_shape.position = Vector2(0.0, -h * 0.5)
	var hs := RectangleShape2D.new()
	hs.size = Vector2(w, h)
	hurt_shape.shape = hs
	hurt_shape.position = Vector2(0.0, -h * 0.5)
	hurtbox.position = Vector2.ZERO
	var ats := RectangleShape2D.new()
	ats.size = Vector2(16.0, 16.0)
	_attack_shape.shape = ats
	_attack_shape.position = Vector2.ZERO
	_attack_shape.disabled = true
	attack_area.position = Vector2(0.0, -9999.0)
	_atk_on = false
	_atk_applied = false


# =====================================================================
# Setup
# =====================================================================

func setup(p_stage, type_key: String, x: float, opts: Dictionary = {}) -> void:
	_ensure_nodes()
	stage = p_stage
	var key := type_key
	if not GameData.ENEMIES.has(key):
		key = "ashigaru"
	archetype = key
	_data = load_enemy_data(key)
	var en_dict: Dictionary = GameData.ENEMIES.get(key, {})
	elite = bool(opts.get("elite", false)) and not bool(en_dict.get("boss", false))
	is_summon = bool(opts.get("is_summon", false))
	passive = bool(opts.get("passive", false))
	is_boss = false
	phase = 1
	# V2 endless scaling opts (contract §7.2).
	hp_mult = maxf(0.01, float(opts.get("hp_mult", 1.0)))
	damage_mult = maxf(0.0, float(opts.get("damage_mult", 1.0)))
	speed_mult = maxf(0.0, float(opts.get("speed_mult", 1.0)))
	souls_mult = maxf(0.0, float(opts.get("souls_mult", 1.0)))
	var ch := _stage_i("chapter", 0)
	var diff := _stage_i("difficulty", 0)
	var st: Dictionary = GameData.enemy_stats(key, ch, diff, elite)
	max_hp = maxf(1.0, float(st.get("hp", 40.0)) * hp_mult)
	hp = max_hp
	stat_damage = float(st.get("damage", 10.0))
	move_speed = float(st.get("speed", 80.0)) * speed_mult * maxf(0.0, walk_speed_mult)
	poise = float(st.get("poise", 10.0))
	souls = int(roundf(float(int(st.get("souls", 0))) * souls_mult))
	# EnemyData.base_params is live tuning (falls back to the export/tuning default).
	var posture_mult: float = _tune("posture_max_mult", 1.25)
	if _data != null:
		var bp_max = _data.base_params.get("max_posture_mult", null)
		if bp_max is float or bp_max is int:
			posture_mult = float(bp_max)
	max_posture = float(maxi(8, roundi(poise * posture_mult)))
	posture = 0.0
	var sheet_key := key
	if _data != null:
		if _data.display_name != "":
			display_name = _data.display_name
		else:
			display_name = String(en_dict.get("name", st.get("name", key)))
		if _data.sprite != "":
			sheet_key = _data.sprite
	else:
		display_name = String(en_dict.get("name", st.get("name", key)))
		sheet_key = String(en_dict.get("sprite", key))
	alive = true
	velocity = Vector2.ZERO
	_kb = Vector2.ZERO
	_move_vx = 0.0
	_last_delta = 0.016
	death_timer = 0.0
	state = "spawn"
	_spawn_dur = maxf(0.0, _spawn_duration())
	spawn_timer = _spawn_dur
	_time = 0.0
	_state_t = 0.0
	_state_dur = 0.0
	_talisman_cd = 0.0
	_close_timer = 0.0
	_retreat_t = 0.0
	_cornered = false
	_last_attack = ""
	_flash_t = 0.0
	_glint_t = 0.0
	_flash = 0.0
	_shake_t = 0.0
	_shake_off = Vector2.ZERO
	_visual_y = 0.0
	_hit_done = false
	_act_start_x = 0.0
	_cast_fired = 0
	_cancel_action()
	_death_notified = false
	_free_requested = false
	_rng.seed = (hash(key) + int(roundf(x)) * 7919 + ch * 131 + diff * 17) & 0x7fffffff
	if _rng.seed == 0:
		_rng.seed = 12345
	_fx_rng.seed = (hash(key) * 31 + int(roundf(x)) * 131 + 7) & 0x7fffffff
	if _fx_rng.seed == 0:
		_fx_rng.seed = 4242
	_ai_cd = _cd(_rng.randf_range(0.35, 0.75))
	var b := _bounds()
	var px := x
	if b.y >= b.x:
		px = clampf(x, b.x, b.y)
	var py := 0.0
	if bool(opts.get("drop_in", false)):
		py = -10.0
	position = Vector2(px, py)
	var f := -1
	if opts.has("facing"):
		f = 1 if int(opts["facing"]) >= 0 else -1
	else:
		var p = _player()
		if p != null:
			f = 1 if p.position.x >= px else -1
	facing = f
	_configure_shapes()
	_build_sprite(sheet_key)
	_apply_facing()
	_anim = ""
	_play("idle")
	_apply_modulate()
	queue_redraw()
	_setup_done = true


func _ready() -> void:
	_ensure_nodes()


func _build_sprite(sheet_key: String) -> void:
	_has_sprite = false
	if sprite != null and is_instance_valid(sprite):
		sprite.queue_free()
	sprite = null
	_shader_mat = null
	_anim_meta = {}
	if not _sheet_meta_loaded:
		_load_sheet_meta()
	if not _sheet_meta.has(sheet_key):
		return
	var m: Dictionary = _sheet_meta[sheet_key]
	var path := String(m.get("file", "res://assets/sprites/%s.png" % sheet_key))
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	var alt_path := "res://assets/sprites/%s.png" % sheet_key
	if tex == null and ResourceLoader.exists(alt_path):
		tex = load(alt_path) as Texture2D
	if tex == null:
		return
	var meta_anims = m.get("animations", {})
	if typeof(meta_anims) != TYPE_DICTIONARY or not meta_anims.has("idle"):
		return
	_frame_w = maxi(8, int(m.get("frame_w", 96)))
	_frame_h = maxi(8, int(m.get("frame_h", 96)))
	_anim_meta = meta_anims
	var ox := 0.5
	var oy := 0.92
	var origin = m.get("origin", null)
	if typeof(origin) == TYPE_ARRAY and origin.size() >= 2:
		ox = float(origin[0])
		oy = float(origin[1])
	_sheet_cols = maxi(1, int(tex.get_width() / _frame_w))
	sprite = Sprite2D.new()
	sprite.texture = tex
	sprite.centered = false
	sprite.region_enabled = true
	sprite.region_rect = Rect2(0.0, 0.0, float(_frame_w), float(_frame_h))
	sprite.offset = Vector2(-ox * float(_frame_w), -oy * float(_frame_h))
	sprite.position = Vector2.ZERO
	var sh := _get_hit_flash_shader()
	if sh != null:
		_shader_mat = ShaderMaterial.new()
		_shader_mat.shader = sh
		_shader_mat.set_shader_parameter("flash", 0.0)
		_shader_mat.set_shader_parameter("flash_color", Color(1.0, 0.95, 0.9, 1.0))
		sprite.material = _shader_mat
	add_child(sprite)
	_apply_visual_offset()
	_has_sprite = true
	_anim = ""
	_anim_row = 0
	_anim_frames = 1
	_anim_fps = 8.0
	_anim_loop = true
	_anim_t = 0.0
	_anim_frame = 0


static func _get_hit_flash_shader() -> Shader:
	if _shader_checked:
		return _shader_res
	_shader_checked = true
	var path := "res://resources/shaders/hit_flash.gdshader"
	if ResourceLoader.exists(path):
		_shader_res = load(path) as Shader
	return _shader_res


static func _load_sheet_meta() -> void:
	_sheet_meta_loaded = true
	_sheet_meta = {}
	var path := "res://assets/sprites/sprites.json"
	if not FileAccess.file_exists(path):
		return
	var txt := FileAccess.get_file_as_string(path)
	if txt.is_empty():
		return
	var parsed = JSON.parse_string(txt)
	if typeof(parsed) == TYPE_DICTIONARY:
		_sheet_meta = parsed


# =====================================================================
# Animation / visuals
# =====================================================================

func _apply_facing() -> void:
	if sprite != null:
		sprite.scale = Vector2(float(facing), 1.0)


func _play(anim: String) -> void:
	if anim == _anim:
		return
	_anim = anim
	if not _has_sprite or sprite == null:
		return
	var a = _anim_meta.get(anim, null)
	if a == null:
		a = _anim_meta.get("idle", null)
	if a == null:
		return
	_anim_row = int(a.get("row", 0))
	_anim_frames = maxi(1, int(a.get("frames", 1)))
	_anim_fps = maxf(1.0, float(a.get("fps", 8)))
	_anim_loop = bool(a.get("loop", anim == "idle" or anim == "walk"))
	_anim_t = 0.0
	_anim_frame = 0
	_apply_frame()


func _update_anim(delta: float) -> void:
	if not _has_sprite:
		return
	_anim_t += delta
	var f := 0
	if _anim_frames > 1:
		f = int(_anim_t * _anim_fps)
		if _anim_loop:
			f = f % _anim_frames
		else:
			f = mini(f, _anim_frames - 1)
	if f != _anim_frame:
		_anim_frame = f
		_apply_frame()


func _apply_frame() -> void:
	if sprite == null:
		return
	var col := mini(_anim_frame, _sheet_cols - 1)
	sprite.region_rect = Rect2(float(col * _frame_w), float(_anim_row * _frame_h), float(_frame_w), float(_frame_h))


func _update_flash(delta: float) -> void:
	if _flash_t > 0.0:
		_flash_t = maxf(0.0, _flash_t - delta)
	if _glint_t > 0.0:
		_glint_t = maxf(0.0, _glint_t - delta)
	if _shake_t > 0.0:
		_shake_t = maxf(0.0, _shake_t - delta)
		if _reduce_motion():
			_shake_off = Vector2.ZERO
		else:
			var k := clampf(_shake_t / maxf(target_shake_duration, 0.001), 0.0, 1.0)
			var amp := _shake_amp * k
			_shake_off = Vector2(_fx_rng.randf_range(-amp, amp), _fx_rng.randf_range(-amp * 0.6, amp * 0.6))
	else:
		_shake_off = Vector2.ZERO
	_apply_visual_offset()


func _apply_visual_offset() -> void:
	if sprite != null:
		sprite.position = Vector2(_shake_off.x, _visual_y + _shake_off.y)


func _update_sprite_y() -> void:
	_apply_visual_offset()


func _hide_sprite_y() -> void:
	_visual_y = 0.0
	_apply_visual_offset()


func _start_target_shake(px: float) -> void:
	if _reduce_motion():
		_shake_t = 0.0
		_shake_amp = 0.0
		_shake_off = Vector2.ZERO
		_apply_visual_offset()
		return
	_shake_amp = maxf(0.0, px)
	_shake_t = maxf(0.01, target_shake_duration)


func _base_tint() -> Color:
	if elite:
		return Color(1.08, 1.0, 0.86)
	return Color.WHITE


func _apply_modulate() -> void:
	if not alive:
		return
	var tint := _base_tint()
	var alpha := 1.0
	if state == "spawn":
		var k := 1.0 - clampf(spawn_timer / maxf(_spawn_dur, 0.001), 0.0, 1.0)
		alpha = clampf(0.22 + 0.78 * k, 0.0, 1.0)
	modulate = Color(tint.r, tint.g, tint.b, alpha)
	var f := 0.0
	if _flash_t > 0.0:
		f = clampf(_flash_t / maxf(hit_flash_duration, 0.001), 0.0, 1.0)
	elif _glint_t > 0.0:
		f = 0.45 * clampf(_glint_t / 0.12, 0.0, 1.0)
	_flash = f
	if sprite != null:
		if _shader_mat != null:
			_shader_mat.set_shader_parameter("flash", f)
			sprite.self_modulate = Color.WHITE
		else:
			sprite.self_modulate = Color(1.0 + 1.6 * f, 1.0 + 0.9 * f, 1.0 + 0.8 * f)


func _spawn_color() -> Color:
	var st: Dictionary = _placeholder_style()
	var c: Color = st.get("color", Color(0.8, 0.8, 0.9))
	return c.lightened(0.25)


func _glint_color() -> Color:
	return GLINT_RED


func _placeholder_style() -> Dictionary:
	if STYLE.has(archetype):
		return STYLE[archetype]
	return STYLE["ashigaru"]


func _body_width() -> float:
	if _data != null:
		var v = _data.base_params.get("body_w", null)
		if v != null:
			return float(v)
	return 34.0 if archetype == "brute" else 24.0


func _body_height() -> float:
	if _data != null:
		var v = _data.base_params.get("body_h", null)
		if v != null:
			return float(v)
	return 64.0 if archetype == "brute" else 50.0


func _center_y() -> float:
	return -_body_height() * 0.5


func _shadow_radius() -> float:
	return maxf(14.0, _body_width() * 0.78)


func _draw() -> void:
	var t := _time
	# ground shadow
	var sr := _shadow_radius()
	draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.34))
	draw_circle(Vector2.ZERO, sr, Color(0.0, 0.0, 0.0, 0.38))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# spawn telegraph marker
	if state == "spawn" and spawn_timer > 0.0 and alive:
		var k := 1.0 - clampf(spawn_timer / maxf(_spawn_dur, 0.001), 0.0, 1.0)
		var col := _spawn_color()
		var mc := Color(col.r, col.g, col.b, 0.55 + 0.35 * sin(t * 24.0))
		draw_arc(Vector2.ZERO, sr * (1.9 - 0.9 * k), 0.0, TAU, 24, mc, 2.0)
		draw_arc(Vector2.ZERO, sr * 0.7, 0.0, TAU, 16, Color(col.r, col.g, col.b, 0.5), 1.0)
		var hy := -_body_height() - 12.0
		draw_line(Vector2(0, hy), Vector2(0, hy + 22.0), Color(col.r, col.g, col.b, 0.85), 2.0)
		draw_line(Vector2(-10, hy + 10.0), Vector2(10, hy + 10.0), Color(col.r, col.g, col.b, 0.85), 2.0)
	# elite aura
	if elite and alive:
		var pulse := 0.5 + 0.5 * sin(t * 6.0)
		var aura := Color(1.0, 0.82, 0.35, 0.30 + 0.25 * pulse)
		draw_arc(Vector2(0.0, -_body_height() * 0.5), _body_height() * 0.64, 0.0, TAU, 28, aura, 2.0)
		var dy := -_body_height() - 12.0 - 3.0 * pulse
		draw_colored_polygon(PackedVector2Array([Vector2(0, dy - 5), Vector2(4, dy), Vector2(0, dy + 5), Vector2(-4, dy)]), Color(1.0, 0.85, 0.4, 0.9))
	# boss phase transition aura
	if state == "phase" and alive:
		var gc := _glint_color()
		var bh := _body_height()
		var rr := bh * (0.7 + 0.15 * sin(t * 10.0))
		draw_arc(Vector2(0.0, -bh * 0.5), rr, t * 2.0, t * 2.0 + 2.4, 20, Color(gc.r, gc.g, gc.b, 0.8), 3.0)
		draw_arc(Vector2(0.0, -bh * 0.5), rr, t * 2.0 + PI, t * 2.0 + PI + 2.4, 20, Color(1.0, 1.0, 1.0, 0.6), 2.0)
	# placeholder body when the sprite sheet is unavailable
	if not _has_sprite and alive:
		_draw_placeholder()
	# windup telegraph ring
	var wp := _windup_progress()
	if wp >= 0.0 and alive:
		var c2 := _glint_color()
		c2.a = 0.8
		var o := Vector2(float(facing) * 18.0, _center_y() - 8.0)
		var r := lerpf(26.0, 6.0, clampf(wp, 0.0, 1.0))
		draw_arc(o, r, 0.0, TAU, 16, c2, 2.0)
		draw_line(o + Vector2(-r - 4.0, 0.0), o + Vector2(-r - 1.0, 0.0), c2, 2.0)
		draw_line(o + Vector2(r + 1.0, 0.0), o + Vector2(r + 4.0, 0.0), c2, 2.0)
	# windup / posture glint flash (drawn, not an FXLayer hit spark)
	if _glint_t > 0.0 and alive:
		var a2 := clampf(_glint_t / 0.12, 0.0, 1.0)
		var o2 := Vector2(float(facing) * 20.0, _center_y() - 6.0)
		var gc2 := Color(1.0, 0.95, 0.85, a2)
		draw_arc(o2, 9.0 + 4.0 * (1.0 - a2), 0.0, TAU, 14, Color(gc2.r, gc2.g, gc2.b, a2 * 0.8), 1.5)
		draw_line(o2 + Vector2(-8, 0), o2 + Vector2(8, 0), gc2, 2.0)
		draw_line(o2 + Vector2(0, -8), o2 + Vector2(0, 8), gc2, 2.0)
		draw_circle(o2, 2.5, gc2)


func _draw_placeholder() -> void:
	var st := _placeholder_style()
	var w := float(st.get("w", 18.0))
	var h := float(st.get("h", 44.0))
	var fl := clampf(_flash, 0.0, 1.0)
	var c: Color = st.get("color", Color(0.6, 0.6, 0.7))
	c = c.lerp(Color.WHITE, fl * 0.85)
	var wp := float(st.get("weapon", 24.0))
	var dark := Color(c.r * 0.55, c.g * 0.55, c.b * 0.55).lerp(Color.WHITE, fl * 0.85)
	draw_set_transform(_shake_off, 0.0, Vector2.ONE)
	draw_rect(Rect2(-w * 0.5, -h * 0.78, w, h * 0.78), c)
	draw_rect(Rect2(-w * 0.5, -h * 0.22, w, h * 0.22), dark)
	var hr := w * 0.36
	var head_c := Color(minf(c.r * 1.15, 1.0), minf(c.g * 1.15, 1.0), minf(c.b * 1.15, 1.0)).lerp(Color.WHITE, fl)
	draw_rect(Rect2(-hr, -h * 0.78 - hr * 1.6, hr * 2.0, hr * 1.6), head_c)
	var ex := float(facing) * hr * 0.45
	var eye_col := Color(1.0, 0.95, 0.8) if state != "stagger" else Color(1.0, 0.8, 0.3)
	draw_rect(Rect2(ex - 1.5, -h * 0.78 - hr * 1.1, 3.0, 3.0), eye_col)
	var wx := float(facing) * (w * 0.5)
	var wy := -h * 0.55
	draw_line(Vector2(wx, wy), Vector2(wx + float(facing) * wp, wy - h * 0.18), Color(0.85, 0.85, 0.9).lerp(Color.WHITE, fl), 2.0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _windup_progress() -> float:
	if _act_id != "" and _act_phase == "windup":
		return clampf(_act_t / maxf(float(_act.get("windup", 0.4)), 0.01), 0.0, 1.0)
	return -1.0


# =====================================================================
# AttackArea helpers (V2 §3)
# =====================================================================

func _set_attack_rect(rect: Rect2) -> void:
	_atk_on = true
	_atk_rect = rect
	if attack_area == null or _attack_shape == null:
		return
	var sh := _attack_shape.shape as RectangleShape2D
	if sh != null:
		var sz := Vector2(maxf(rect.size.x, 1.0), maxf(rect.size.y, 1.0))
		if sh.size != sz:
			sh.size = sz
	_attack_shape.position = Vector2.ZERO
	attack_area.position = rect.get_center() - position
	if _atk_applied != _atk_on:
		_atk_applied = _atk_on
		_attack_shape.set_deferred("disabled", false)


func _clear_attack_rect() -> void:
	_atk_on = false
	if attack_area != null:
		attack_area.position = Vector2(0.0, -9999.0)
	if _attack_shape != null and _atk_applied != _atk_on:
		_atk_applied = _atk_on
		_attack_shape.set_deferred("disabled", true)


## Returns the player hurtbox owner overlapping the active AttackArea, or null.
## Analytic rect fallback is used only when the player exposes no hurtbox Area2D.
func _query_player_hit(rect: Rect2):
	var p = _player()
	if p == null or not _player_alive():
		return null
	if attack_area != null and _atk_on:
		for a in attack_area.get_overlapping_areas():
			if a == null or not is_instance_valid(a):
				continue
			if a.has_meta("player"):
				var t = a.get_meta("player")
				if t != null and is_instance_valid(t) and t.has_method("take_hit"):
					return t
				return p
	if not _player_has_hurtbox(p):
		if p.has_method("get_hurt_rect") and p.get_hurt_rect().intersects(rect):
			return p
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


# =====================================================================
# Contract API
# =====================================================================

func get_hurt_rect() -> Rect2:
	var w := _body_width()
	var h := _body_height()
	return Rect2(position.x - w * 0.5, position.y - h, w, h)


func get_center() -> Vector2:
	return Vector2(position.x, position.y + _center_y())


func take_hit(attacker: Node2D, hit: Dictionary) -> bool:
	if not alive or state == "death":
		return false
	if spawn_timer > 0.0:
		return false
	if _invulnerable():
		return false
	var dmg := float(hit.get("damage", 0.0))
	var kind := String(hit.get("kind", "light"))
	var kind_heavy := kind in ["heavy", "ultimate", "counter"] or bool(hit.get("heavy", false))
	var applied := dmg * _damage_multiplier()
	hp -= applied
	# Own feedback only (V2 §6.2): hit-flash + target-shake visual offset.
	_flash_t = maxf(hit_flash_duration, 0.02)
	_glint_t = 0.0
	_start_target_shake(target_shake_pixels * (1.65 if kind_heavy else 1.0))
	var pdmg := float(hit.get("posture_damage", 0.0)) * _posture_gain_mult()
	if pdmg > 0.0 and _can_gain_posture():
		posture += pdmg
	var kb_raw = hit.get("knockback", null)
	if kb_raw is Vector2 and not _blocks_knockback(kind_heavy) and not passive:
		var kbf := _knockback_factor()
		if kbf > 0.0:
			_kb += Vector2((kb_raw as Vector2).x * kbf, 0.0)
	# death takes priority over stagger
	if hp <= 0.0:
		_die()
		return true
	# posture full -> stagger / break
	if pdmg > 0.0 and _can_gain_posture() and posture >= max_posture:
		_on_posture_full()
		_post_damage()
		return true
	# interruption rules
	if _should_interrupt(kind_heavy):
		var stun := float(hit.get("hitstun", _tune("hurt_stun_default", 0.25))) * _hitstun_factor()
		if stun > 0.02:
			_enter_hurt(stun)
	_post_damage()
	return true


func on_parried(by: Node2D = null) -> void:
	if not alive or spawn_timer > 0.0 or state == "death":
		return
	if _invulnerable():
		return
	if by != null and is_instance_valid(by):
		var dx: float = by.position.x - position.x
		if absf(dx) > 0.5:
			_set_facing(1 if dx > 0.0 else -1)
	elif _player() != null:
		_face_target()
	_cancel_action()
	_clear_attack_rect()
	_glint_t = 0.0
	var dur := _tune("parry_stagger", 0.95)
	if not passive:
		posture += max_posture * _tune("parry_posture_frac", 0.28)
	if posture >= max_posture:
		posture = 0.0
		dur = _tune("parry_posture_full_dur", 1.5)
		_popup(get_center() + Vector2(0.0, -34.0), "崩し", GOLD, 12)
		_sfx("sfx_break", 1.0, -2.0)
	# Posture glint ring is drawn by _draw (not an FXLayer hit spark).
	if not passive:
		_kb = Vector2(-float(facing) * 150.0, 0.0)
	_enter_stagger(dur)


# =====================================================================
# Hook points (overridden by Boss)
# =====================================================================

func _invulnerable() -> bool:
	return false


func _damage_multiplier() -> float:
	return 1.0


func _posture_gain_mult() -> float:
	return 1.0


func _can_gain_posture() -> bool:
	return alive and state != "phase"


func _knockback_factor() -> float:
	if passive:
		return 0.0
	return clampf(1.0 - poise / 160.0, 0.2, 1.0) * clampf(knockback_resist, 0.0, 1.0)


func _hitstun_factor() -> float:
	return clampf(1.0 - poise / 240.0, 0.35, 1.0) * maxf(0.0, hitstun_mult)


func _has_super_armor(kind_heavy: bool) -> bool:
	if kind_heavy:
		return false
	if archetype == "brute" and _act_id in ["smash", "belly"] and _act_phase in ["windup", "active"]:
		return true
	if _act_id != "" and state in LIGHT_ARMOR_STATES and LIGHT_ARMOR_ARCHETYPES.has(archetype):
		return true
	return false


## Knockback suppression is separate from light-hit super armor: brute keeps its
## legacy no-knockback rule, while general attack armor still takes knockback.
func _blocks_knockback(kind_heavy: bool) -> bool:
	if kind_heavy:
		return false
	if archetype == "brute" and _act_id in ["smash", "belly"] and _act_phase in ["windup", "active"]:
		return true
	return false


func _should_interrupt(kind_heavy: bool) -> bool:
	if passive:
		return true
	if _has_super_armor(kind_heavy):
		return false
	match state:
		"windup", "attack", "cast", "dash", "idle", "walk":
			return true
		_:
			return false


func _on_posture_full() -> void:
	posture = 0.0
	_enter_stagger(_tune("posture_break_stagger", 1.25))
	_popup(get_center() + Vector2(0.0, -34.0), "崩し", GOLD, 12)
	_sfx("sfx_break", 1.0, -2.0)
	_glint_t = 0.12
	_start_target_shake(target_shake_pixels)


func _post_damage() -> void:
	pass


func _spawn_duration() -> float:
	return maxf(0.0, spawn_duration)


func _death_duration() -> float:
	return maxf(0.1, death_duration)


func _death_fade_start() -> float:
	return clampf(death_fade_start, 0.0, _death_duration())


# =====================================================================
# Lifecycle / physics
# =====================================================================

func _physics_process(delta: float) -> void:
	if not _setup_done:
		return
	_last_delta = delta
	_time += delta
	if not alive:
		_tick_death(delta)
		_apply_physics(delta)
		queue_redraw()
		return
	if spawn_timer > 0.0 or state == "spawn":
		_tick_spawn(delta)
		_update_anim(delta)
		_update_flash(delta)
		_apply_physics(delta)
		_apply_modulate()
		queue_redraw()
		return
	_update_flash(delta)
	_update_anim(delta)
	_move_vx = 0.0
	_tick_body(delta)
	_apply_physics(delta)
	_apply_modulate()
	queue_redraw()


func _apply_physics(delta: float) -> void:
	velocity.x = _move_vx + _kb.x
	if _kb.length_squared() > 1.0:
		_kb = _kb.move_toward(Vector2.ZERO, maxf(_tune("kb_min_decay", 900.0), absf(_kb.x) * 6.0) * delta)
	else:
		_kb = Vector2.ZERO
	if not is_on_floor():
		velocity.y += gravity * delta
	else:
		velocity.y = 0.0
	move_and_slide()
	_clamp_to_bounds()
	if is_on_floor() and absf(position.y) <= 2.0:
		position.y = 0.0


func _tick_spawn(delta: float) -> void:
	spawn_timer -= delta
	if spawn_timer <= 0.0:
		spawn_timer = 0.0
		_on_spawn_complete()


func _on_spawn_complete() -> void:
	state = "idle"
	_play("idle")
	_ai_cd = _cd(_rng.randf_range(0.35, 0.75))
	_fx_spark(get_center(), _spawn_color(), 8, 110.0)


func _tick_body(delta: float) -> void:
	_state_t += delta
	if _ai_cd > 0.0:
		_ai_cd -= delta
	if _talisman_cd > 0.0:
		_talisman_cd -= delta
	match state:
		"hurt":
			if _state_t >= _state_dur:
				_enter_idle()
			return
		"stagger":
			if _state_t >= _state_dur:
				_enter_idle()
			return
	if passive or not _can_act():
		if _act_id != "":
			_cancel_action()
		_set_idle_visual()
		return
	if _act_id != "":
		_tick_action(delta)
		return
	_ai_tick(delta)


func _tick_death(delta: float) -> void:
	death_timer += delta
	_update_anim(delta)
	var dur := _death_duration()
	var fade_start := _death_fade_start()
	var alpha := 1.0
	if death_timer > fade_start:
		alpha = clampf(1.0 - (death_timer - fade_start) / maxf(dur - fade_start, 0.01), 0.0, 1.0)
	var tint := _base_tint()
	modulate = Color(tint.r, tint.g, tint.b, alpha)
	if death_timer >= dur and not _free_requested:
		_free_requested = true
		queue_free()


func _die() -> void:
	if not alive:
		return
	hp = 0.0
	alive = false
	state = "death"
	death_timer = 0.0
	_cancel_action()
	_clear_attack_rect()
	_kb = Vector2.ZERO
	_move_vx = 0.0
	velocity.x = 0.0
	posture = 0.0
	_glint_t = 0.0
	_play("death")
	# Death burst / SFX are owned by Stage.on_enemy_died (V2 §6.2).
	if not _death_notified:
		_death_notified = true
		if stage != null and stage.has_method("on_enemy_died"):
			stage.on_enemy_died(self)


func _enter_idle() -> void:
	state = "idle"
	_state_t = 0.0
	_play("idle")


func _enter_hurt(stun: float) -> void:
	if stun <= 0.0 or not alive:
		return
	_cancel_action()
	state = "hurt"
	_state_t = 0.0
	_state_dur = stun
	_play("hurt")


func _enter_stagger(dur: float) -> void:
	_cancel_action()
	state = "stagger"
	_state_t = 0.0
	_state_dur = dur
	_glint_t = 0.0
	_play("stagger")


func _set_idle_visual() -> void:
	if state != "idle":
		state = "idle"
		_play("idle")


func _set_walk_visual() -> void:
	if state != "walk":
		state = "walk"
		_play("walk")


# =====================================================================
# Action engine (normal enemy attacks)
# =====================================================================

func _attack_def(id: String) -> Dictionary:
	var base := {
		"windup": 0.4, "active": 0.1, "recover": 0.5, "reach": 64.0, "top": -56.0, "bottom": 6.0, "back": 10.0,
		"kb": 180.0, "dmg_mult": 1.0, "heavy": false, "parryable": true, "cast": false, "glint_big": false,
		"active_state": "attack", "active_anim": "attack", "dash": 0.0, "hit_w": 18.0,
		"cooldown_min": 0.8, "cooldown_max": 1.3, "next": "", "shots": 1, "interval": 0.12, "charge_sfx": false,
	}
	match id:
		"thrust":
			base.merge({"windup": 0.45, "active": 0.10, "recover": 0.55, "reach": 68.0, "kb": 160.0, "cooldown_min": 0.8, "cooldown_max": 1.3}, true)
		"poke1":
			base.merge({"windup": 0.40, "active": 0.08, "recover": 0.26, "reach": 66.0, "kb": 120.0, "dmg_mult": 0.9, "next": "poke2"}, true)
		"poke2":
			base.merge({"windup": 0.26, "active": 0.08, "recover": 0.55, "reach": 68.0, "kb": 170.0, "cooldown_min": 0.9, "cooldown_max": 1.3}, true)
		"slash":
			base.merge({"windup": 0.34, "active": 0.09, "recover": 0.38, "reach": 62.0, "kb": 190.0, "cooldown_min": 0.55, "cooldown_max": 0.9}, true)
		"lunge":
			base.merge({"windup": 0.45, "active": 0.12, "recover": 0.55, "reach": 16.0, "dash": 120.0, "kb": 240.0, "dmg_mult": 1.15, "top": -58.0, "cooldown_min": 0.7, "cooldown_max": 1.0}, true)
		"arrow":
			base.merge({"windup": 0.55, "active": 0.10, "recover": 0.55, "cast": true, "cooldown_min": 1.1, "cooldown_max": 1.6}, true)
		"dash_slash":
			base.merge({"windup": 0.32, "active": 0.16, "recover": 0.50, "reach": 12.0, "dash": 150.0, "hit_w": 18.0, "kb": 220.0, "active_state": "dash", "active_anim": "dash", "top": -58.0, "cooldown_min": 0.5, "cooldown_max": 0.85}, true)
		"kunai":
			base.merge({"windup": 0.40, "active": 0.20, "recover": 0.35, "cast": true, "shots": 2, "interval": 0.14, "cooldown_min": 0.8, "cooldown_max": 1.2}, true)
		"teleport":
			base.merge({"windup": 0.28, "active": 0.06, "recover": 0.22, "cast": true, "cooldown_min": 0.45, "cooldown_max": 0.75}, true)
		"smash":
			base.merge({"windup": 0.80, "active": 0.12, "recover": 0.95, "reach": 88.0, "top": -70.0, "bottom": 8.0, "kb": 420.0, "heavy": true, "glint_big": true, "cooldown_min": 1.1, "cooldown_max": 1.5}, true)
		"belly":
			base.merge({"windup": 0.50, "active": 0.14, "recover": 0.80, "reach": 24.0, "dash": 90.0, "hit_w": 26.0, "top": -62.0, "bottom": 8.0, "kb": 300.0, "dmg_mult": 0.9, "heavy": true, "glint_big": true, "cooldown_min": 0.9, "cooldown_max": 1.3}, true)
		"sweep":
			base.merge({"windup": 0.42, "active": 0.12, "recover": 0.50, "reach": 105.0, "kb": 200.0, "cooldown_min": 0.8, "cooldown_max": 1.2}, true)
		"ring":
			base.merge({"windup": 0.65, "active": 0.08, "recover": 0.80, "cast": true, "charge_sfx": true, "cooldown_min": 1.4, "cooldown_max": 1.8}, true)
		"orbs":
			base.merge({"windup": 0.55, "active": 0.24, "recover": 0.55, "cast": true, "charge_sfx": true, "shots": 1, "interval": 0.12, "cooldown_min": 1.3, "cooldown_max": 1.8}, true)
		"talisman":
			base.merge({"windup": 0.45, "active": 0.08, "recover": 0.45, "cast": true, "charge_sfx": true, "cooldown_min": 1.5, "cooldown_max": 2.0}, true)
	return base


func _begin_step(id: String, overrides: Dictionary = {}) -> void:
	_act_id = id
	_act = _attack_def(id)
	for k in overrides:
		_act[k] = overrides[k]
	_act_phase = "windup"
	_act_t = 0.0
	_hit_done = false
	_cast_fired = 0
	_act_start_x = position.x
	_face_target()
	var is_cast := bool(_act.get("cast", false))
	state = "cast" if is_cast else "windup"
	_play("cast" if is_cast else "windup")
	_glint(bool(_act.get("glint_big", false)) or bool(_act.get("heavy", false)))
	if bool(_act.get("charge_sfx", false)):
		_sfx("sfx_charge", 1.05, -5.0)
	if id == "dash_slash":
		var p = _player()
		var adx := 120.0
		if p != null:
			adx = absf(p.position.x - position.x)
		_act["dash"] = clampf(adx + 46.0, 112.0, 172.0)
	elif id == "orbs":
		_act["shots"] = 2 if (_rng.randf() < 0.55 or elite) else 1
		_act["active"] = 0.12 * float(int(_act["shots"]) - 1) + 0.10
	_align_attack_for_action()


func _cancel_action() -> void:
	_act_id = ""
	_act_phase = ""
	_act = {}
	_act_t = 0.0
	_hit_done = false
	_cast_fired = 0
	_clear_attack_rect()


func _tick_action(delta: float) -> void:
	_act_t += delta
	match _act_phase:
		"windup":
			_align_attack_for_action()
			var w := float(_act.get("windup", 0.4))
			if _act_t >= w:
				_act_t -= w
				_act_phase = "active"
				state = String(_act.get("active_state", "attack"))
				_play(String(_act.get("active_anim", "attack")))
				_on_active_begin()
		"active":
			_tick_active(delta)
			if _act_id == "" or _act_phase != "active" or not alive:
				return
			var a := float(_act.get("active", 0.1))
			if _act_t >= a:
				_act_t -= a
				_act_phase = "recover"
				_clear_attack_rect()
				state = "recover"
				_play("recover")
		"recover":
			if _act_t >= float(_act.get("recover", 0.5)):
				_finish_step()


func _finish_step() -> void:
	if not alive or state == "stagger" or state == "hurt" or state == "death":
		return
	var nxt := String(_act.get("next", ""))
	if nxt != "" and _player_alive() and not _stage_bool("finished", false):
		_begin_step(nxt)
		return
	var old_id := _act_id
	var cd_min := float(_act.get("cooldown_min", 0.8))
	var cd_max := float(_act.get("cooldown_max", 1.3))
	_ai_cd = _cd(_rng.randf_range(cd_min, cd_max))
	_last_attack = old_id
	_cancel_action()
	state = "idle"
	_play("idle")
	_state_t = 0.0
	_face_target()


## Aligns the AttackArea with the rectangle the current action will hit during windup/active.
func _align_attack_for_action() -> void:
	if _act.is_empty():
		_clear_attack_rect()
		return
	var rect := Rect2()
	var use := false
	match _act_id:
		"thrust", "poke1", "poke2", "slash", "smash", "sweep":
			rect = _melee_rect(float(_act.get("reach", 64.0)), float(_act.get("top", -56.0)), float(_act.get("bottom", 6.0)), float(_act.get("back", 10.0)))
			use = true
		"lunge", "dash_slash", "belly":
			var end_x := position.x
			if _act_phase == "active":
				var dash := float(_act.get("dash", 110.0))
				var dur := maxf(float(_act.get("active", 0.12)), 0.01)
				end_x = clampf(position.x + float(facing) * (dash / dur) * _last_delta, _bounds().x, _bounds().y)
			rect = _swept_rect(_act_start_x, end_x, float(_act.get("hit_w", 18.0)), float(_act.get("top", -58.0)), float(_act.get("bottom", 6.0)), float(_act.get("reach", 12.0)))
			use = true
	if use:
		_set_attack_rect(rect)
	else:
		_clear_attack_rect()


func _tick_active(delta: float) -> void:
	match _act_id:
		"thrust", "poke1", "poke2", "slash", "smash", "sweep":
			_align_attack_for_action()
			if not _hit_done:
				_try_melee_hit(_atk_rect)
		"lunge", "dash_slash", "belly":
			var dash := float(_act.get("dash", 110.0))
			var dur := maxf(float(_act.get("active", 0.12)), 0.01)
			_move_vx = float(facing) * (dash / dur)
			_align_attack_for_action()
			if not _hit_done:
				_try_melee_hit(_atk_rect)
		"kunai", "orbs":
			_clear_attack_rect()
			_tick_shots()
		_:
			_clear_attack_rect()


func _tick_shots() -> void:
	var shots := int(_act.get("shots", 1))
	var interval := float(_act.get("interval", 0.12))
	if _cast_fired < shots and _act_t >= float(_cast_fired) * interval:
		_fire_shot(_cast_fired)
		_cast_fired += 1


func _on_active_begin() -> void:
	match _act_id:
		"smash":
			var gx := position.x + float(facing) * 52.0
			_fx_shockwave(Vector2(gx, 0.0), 56.0, Color(1.0, 0.78, 0.45), 0.3)
			_stage_shake(5.0)
			_fx_spark(Vector2(gx, -4.0), Color(1.0, 0.8, 0.5), 10, 180.0)
		"belly":
			_fx_spark(get_center() + Vector2(float(facing) * 20.0, 10.0), Color(1.0, 0.8, 0.5), 6, 140.0)
			_stage_shake(2.5)
		"sweep":
			_fx_slash(get_center() + Vector2(float(facing) * 26.0, 0.0), facing, "light", Color(1.0, 0.85, 0.6), 1.25)
		"slash", "thrust", "poke1", "poke2":
			_fx_slash(get_center() + Vector2(float(facing) * 14.0, 0.0), facing, "light", Color(0.95, 0.9, 0.85), 0.9)
		"lunge", "dash_slash":
			_fx_slash(get_center() + Vector2(float(facing) * 10.0, 0.0), facing, "light", Color(0.85, 0.92, 1.0), 1.1)
		"arrow", "kunai", "orbs":
			_fire_shot(0)
			_cast_fired = 1
		"ring":
			_spawn_ring_zone()
		"talisman":
			_spawn_talisman_zone()
		"teleport":
			_do_teleport()
		_:
			pass


func _fire_shot(index: int) -> void:
	var p = _player()
	if p == null:
		return
	var origin := get_center()
	var target := _player_center(p)
	var to_target := target - origin
	if to_target.length() < 0.01:
		to_target = Vector2(float(facing), 0.0)
	match _act_id:
		"arrow":
			_spawn_projectile(origin, to_target.normalized() * 340.0, stat_damage * damage_mult, {
				"owner_enemy": self, "color": Color(0.95, 0.85, 0.5), "radius": 7.0,
				"sprite": "arrow", "parryable": true, "lifetime": 3.5,
			})
		"kunai":
			var aim := to_target.normalized()
			if index == 1:
				aim = aim.rotated(-0.15 * float(facing))
			_spawn_projectile(origin, aim * 300.0, stat_damage * 0.9 * damage_mult, {
				"owner_enemy": self, "color": Color(0.72, 0.92, 1.0), "radius": 6.0,
				"sprite": "shard", "parryable": true, "lifetime": 2.4,
				"silent": index > 0,
			})
		"orbs":
			var aim2 := to_target.normalized()
			if index == 1:
				aim2 = aim2.rotated(0.24 if _rng.randf() < 0.5 else -0.24)
			_spawn_projectile(origin, aim2 * 190.0, stat_damage * damage_mult, {
				"owner_enemy": self, "color": Color(0.75, 0.55, 1.0), "radius": 8.0,
				"homing": 2.2, "lifetime": 4.5, "sprite": "orb", "parryable": true,
				"silent": index > 0,
			})
		_:
			pass


func _spawn_ring_zone() -> void:
	var b := _bounds()
	var zx := clampf(position.x + float(facing) * 24.0, b.x, b.y)
	_spawn_zone(Vector2(zx, 0.0), 85.0, 0.65, stat_damage * 1.15 * damage_mult, {
		"owner_enemy": self, "color": Color(1.0, 0.75, 0.3), "parryable": false,
	})
	_fx_spark(Vector2(zx, -6.0), Color(1.0, 0.75, 0.3), 10, 160.0)
	_stage_shake(3.0)


func _spawn_talisman_zone() -> void:
	var p = _player()
	if p == null:
		return
	var b := _bounds()
	var zx := clampf(p.position.x, b.x + 8.0, b.y - 8.0)
	_spawn_zone(Vector2(zx, 0.0), 70.0, 0.75, stat_damage * 1.1 * damage_mult, {
		"owner_enemy": self, "color": Color(0.9, 0.4, 1.0), "parryable": false,
	})
	_fx_spark(Vector2(zx, -8.0), Color(0.9, 0.4, 1.0), 8, 130.0)


func _do_teleport() -> void:
	var p = _player()
	if p == null:
		return
	var b := _bounds()
	var pf = p.get("facing")
	var side := 1.0
	if pf != null:
		side = -float(int(pf))
	elif p.position.x >= position.x:
		side = -1.0
	var ppx: float = p.position.x
	var tx: float = ppx + side * 74.0
	if tx < b.x + 4.0 or tx > b.y - 4.0:
		tx = ppx - side * 74.0
	tx = clampf(tx, b.x, b.y)
	if absf(tx - ppx) < 60.0:
		var alt: float = clampf(ppx - signf(side) * 74.0, b.x, b.y)
		if absf(alt - ppx) > absf(tx - ppx):
			tx = alt
	var from_c := get_center()
	_fx_spark(from_c, Color(0.62, 0.58, 0.8), 12, 160.0)
	position.x = tx
	_clear_attack_rect()
	_fx_spark(get_center(), Color(0.62, 0.58, 0.8), 12, 160.0)
	_face_target()


func _try_melee_hit(rect: Rect2) -> String:
	if _hit_done:
		return ""
	if not _player_alive():
		return ""
	var p = _query_player_hit(rect)
	if p == null:
		return ""
	var attack := {
		"damage": stat_damage * float(_act.get("dmg_mult", 1.0)) * damage_mult,
		"attacker": self,
		"knockback": Vector2(float(facing) * float(_act.get("kb", 180.0)), -60.0),
		"parryable": bool(_act.get("parryable", true)),
		"heavy": bool(_act.get("heavy", false)),
		"source": "melee",
	}
	var res: String = p.take_hit(attack)
	match res:
		"parried":
			_hit_done = true
			# Player normally called on_parried() on us; make sure the attack aborts even if it did not.
			if alive and state != "stagger" and state != "death":
				_cancel_action()
				_enter_stagger(_tune("parry_stagger", 0.95))
		"hit", "dead":
			_hit_done = true
		_:
			pass
	return res


# =====================================================================
# AI
# =====================================================================

func _ai_tick(delta: float) -> void:
	_face_target()
	var kind := archetype
	if not STYLE.has(kind):
		kind = "ashigaru"
	match kind:
		"ronin":
			_ai_ronin(delta)
		"archer":
			_ai_archer(delta)
		"shinobi":
			_ai_shinobi(delta)
		"brute":
			_ai_brute(delta)
		"sohei":
			_ai_sohei(delta)
		"onmyoji":
			_ai_onmyoji(delta)
		_:
			_ai_ashigaru(delta)


func _ai_ashigaru(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	if _ai_cd <= 0.0 and adx <= 76.0:
		if _last_attack == "thrust" and _rng.randf() < 0.45:
			_begin_step("poke1")
		elif _rng.randf() < 0.32:
			_begin_step("poke1")
		else:
			_begin_step("thrust")
		return
	if adx > 68.0:
		_walk_step(delta, dir, move_speed)
	else:
		_set_idle_visual()
		if adx < 42.0:
			_walk_step(delta, -dir, move_speed * 0.8)
	_enemy_separation(delta)


func _ai_ronin(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	if _ai_cd <= 0.0 and adx <= 150.0:
		if adx > 78.0:
			if _last_attack != "lunge":
				_begin_step("lunge")
				return
		else:
			if _last_attack != "lunge" and adx >= 64.0 and _rng.randf() < 0.25:
				_begin_step("lunge")
			else:
				_begin_step("slash")
			return
	if adx > 60.0:
		_walk_step(delta, dir, move_speed)
	else:
		_set_idle_visual()
		if adx < 36.0:
			_walk_step(delta, -dir, move_speed * 0.7)
	_enemy_separation(delta)


func _ai_archer(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	var b := _bounds()
	if _retreat_t > 0.0:
		_retreat_t -= delta
		var moved := _walk_step(delta, -dir, move_speed * 2.3)
		if not moved:
			_cornered = true
			_retreat_t = 0.0
		_enemy_separation(delta)
		if _retreat_t <= 0.0:
			if not _cornered:
				_ai_cd = maxf(_ai_cd, 0.15)
			elif _ai_cd <= 0.0 and adx <= 180.0:
				_cornered = false
				_begin_step("arrow", {"windup": 0.30, "recover": 0.6})
			else:
				_cornered = false
		return
	if adx < 140.0:
		var away_room := (position.x - b.x) if dir > 0.0 else (b.y - position.x)
		if away_room < 18.0:
			if _ai_cd <= 0.0:
				_begin_step("arrow", {"windup": 0.30, "recover": 0.6})
			else:
				_set_idle_visual()
			_enemy_separation(delta)
			return
		_retreat_t = 0.4
		_cornered = false
		_set_walk_visual()
		_enemy_separation(delta)
		return
	if _ai_cd <= 0.0 and adx <= 440.0:
		_begin_step("arrow")
		return
	if adx > 336.0:
		_walk_step(delta, dir, move_speed)
	else:
		_set_idle_visual()
		if adx < 200.0:
			_walk_step(delta, -dir, move_speed * 0.6)
	_enemy_separation(delta)


func _ai_shinobi(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	if _ai_cd <= 0.0:
		if adx > 195.0:
			if _last_attack != "teleport" and _rng.randf() < 0.6:
				_begin_step("teleport")
			else:
				_walk_step(delta, dir, move_speed)
			_enemy_separation(delta)
			return
		if _last_attack == "dash_slash" and adx >= 70.0 and _rng.randf() < 0.35:
			_begin_step("teleport")
			return
		if adx >= 80.0:
			if _last_attack == "kunai":
				_begin_step("dash_slash")
			elif _rng.randf() < 0.62:
				_begin_step("dash_slash")
			else:
				_begin_step("kunai")
		else:
			if _last_attack == "dash_slash":
				_begin_step("kunai")
			else:
				_begin_step("dash_slash")
		return
	if adx > 120.0:
		_walk_step(delta, dir, move_speed)
	elif adx < 52.0:
		_walk_step(delta, -dir, move_speed * 0.9)
	else:
		_set_idle_visual()
	_enemy_separation(delta)


func _ai_brute(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	if _ai_cd <= 0.0 and adx <= 96.0:
		if _last_attack == "belly" or adx > 92.0:
			_begin_step("smash")
		elif _rng.randf() < 0.42:
			_begin_step("belly")
		else:
			_begin_step("smash")
		return
	if adx > 84.0:
		_walk_step(delta, dir, move_speed)
	else:
		_set_idle_visual()
		if adx < 48.0:
			_walk_step(delta, -dir, move_speed * 0.6)
	_enemy_separation(delta)


func _ai_sohei(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	if adx <= 120.0:
		_close_timer += delta
	else:
		_close_timer = maxf(-1.0, _close_timer - delta * 1.5)
	if _ai_cd <= 0.0 and adx <= 108.0:
		if _close_timer >= 3.0:
			_close_timer = -1.4
			_begin_step("ring")
		else:
			_begin_step("sweep")
		return
	if adx > 92.0:
		_walk_step(delta, dir, move_speed)
	else:
		_set_idle_visual()
		if adx < 52.0:
			_walk_step(delta, -dir, move_speed * 0.6)
	_enemy_separation(delta)


func _ai_onmyoji(delta: float) -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	var b := _bounds()
	if _retreat_t > 0.0:
		_retreat_t -= delta
		var moved := _walk_step(delta, -dir, move_speed * 2.3)
		if not moved:
			_cornered = true
			_retreat_t = 0.0
		_enemy_separation(delta)
		if _retreat_t <= 0.0:
			_ai_cd = maxf(_ai_cd, 0.15)
			if _cornered and adx <= 180.0:
				_cornered = false
				_begin_step("orbs", {"windup": 0.34})
			else:
				_cornered = false
		return
	if adx < 150.0:
		var away_room := (position.x - b.x) if dir > 0.0 else (b.y - position.x)
		if away_room < 18.0:
			if _ai_cd <= 0.0:
				if _talisman_cd <= 0.0:
					_talisman_cd = _cd(_rng.randf_range(2.0, 2.6))
					_begin_step("talisman", {"windup": 0.30})
				else:
					_begin_step("orbs", {"windup": 0.34})
			else:
				_set_idle_visual()
			_enemy_separation(delta)
			return
		_retreat_t = 0.4
		_cornered = false
		_set_walk_visual()
		_enemy_separation(delta)
		return
	if _ai_cd <= 0.0 and adx <= 440.0:
		if _talisman_cd <= 0.0 and adx <= 300.0 and _last_attack != "talisman":
			_talisman_cd = _cd(_rng.randf_range(2.0, 2.6))
			_begin_step("talisman")
		elif _talisman_cd <= 0.0 and adx <= 300.0 and _last_attack == "orbs":
			_talisman_cd = _cd(_rng.randf_range(2.0, 2.6))
			_begin_step("talisman")
		else:
			_begin_step("orbs")
		return
	if adx > 326.0:
		_walk_step(delta, dir, move_speed)
	else:
		_set_idle_visual()
		if adx < 205.0:
			_walk_step(delta, -dir, move_speed * 0.55)
	_enemy_separation(delta)


# =====================================================================
# Movement helpers
# =====================================================================

func _walk_step(delta: float, dir: float, speed: float) -> bool:
	if dir == 0.0 or delta <= 0.0:
		return false
	var before := position.x
	var b := _bounds()
	var target := clampf(before + dir * speed * delta, b.x, b.y)
	if absf(target - before) > 0.005:
		_move_vx += dir * speed
		_set_walk_visual()
		return true
	return false


func _enemy_separation(delta: float) -> void:
	if stage == null or not stage.has_method("get_enemies"):
		return
	if delta <= 0.0:
		return
	var arr = stage.get_enemies()
	if not (arr is Array):
		return
	var min_d := _tune("separation_dist", 26.0)
	for e in arr:
		if e == null or e == self or not is_instance_valid(e):
			continue
		if not (e is Enemy):
			continue
		if e.is_boss:
			continue
		var d: float = position.x - e.position.x
		if absf(d) < min_d:
			var push_dir := signf(d)
			if push_dir == 0.0:
				push_dir = 1.0 if facing > 0 else -1.0
			var gap := min_d - absf(d)
			_move_vx += push_dir * gap * minf(1.0, 8.0 * delta) / delta


func _set_facing(f: int) -> void:
	if f == 0 or f == facing:
		return
	facing = f
	_apply_facing()


func _face_target() -> void:
	var p = _player()
	if p == null:
		return
	var dx: float = p.position.x - position.x
	if absf(dx) > 1.0:
		_set_facing(1 if dx > 0.0 else -1)


# =====================================================================
# Geometry helpers
# =====================================================================

func _melee_rect(reach: float, top: float = -56.0, bottom: float = 6.0, back: float = 10.0) -> Rect2:
	if facing >= 0:
		return Rect2(position.x - back, position.y + top, reach + back, bottom - top)
	return Rect2(position.x - reach, position.y + top, reach + back, bottom - top)


func _swept_rect(from_x: float, to_x: float, half_w: float, top: float, bottom: float, reach: float) -> Rect2:
	var lo := minf(from_x, to_x) - half_w - reach
	var hi := maxf(from_x, to_x) + half_w + reach
	return Rect2(lo, position.y + top, hi - lo, bottom - top)


# =====================================================================
# Stage / FX / audio wrappers (contract-only stage surface)
# =====================================================================

func _player():
	if stage == null:
		return null
	var p = stage.player
	if p == null or not is_instance_valid(p):
		return null
	return p


func _player_alive() -> bool:
	var p = _player()
	if p == null:
		return false
	var d = p.get("is_dead")
	return d == null or not bool(d)


func _can_act() -> bool:
	if stage == null:
		return false
	if _stage_bool("finished", false):
		return false
	return _player_alive()


func _player_center(p) -> Vector2:
	if p.has_method("get_hurt_rect"):
		var r: Rect2 = p.get_hurt_rect()
		if r.size.x > 0.0 and r.size.y > 0.0:
			return r.get_center()
	return p.position + Vector2(0.0, -24.0)


func _bounds() -> Vector2:
	if stage != null and stage.has_method("get_enemy_bounds"):
		var b = stage.get_enemy_bounds()
		if b is Vector2 and b.y >= b.x:
			return b
	return Vector2(-1000000.0, 1000000.0)


func _clamp_to_bounds() -> void:
	var b := _bounds()
	position.x = clampf(position.x, b.x, b.y)


func _stage_i(key: String, def: int = 0) -> int:
	if stage == null:
		return def
	var v = stage.get(key)
	if v == null:
		return def
	return int(v)


func _stage_bool(key: String, def: bool = false) -> bool:
	if stage == null:
		return def
	var v = stage.get(key)
	if v == null:
		return def
	return bool(v)


func _tune(key: String, def: float = 0.0) -> float:
	if tuning.has(key):
		var v = tuning[key]
		if v is float or v is int:
			return float(v)
	return def


func _root_node(name: String):
	if not is_inside_tree():
		return null
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null(name)


func _game_setting(key: String, default_value = null):
	var g = _root_node("Game")
	if g == null:
		return default_value
	if g.has_method("get_setting"):
		return g.get_setting(key, default_value)
	var sd = g.get("save_data")
	if sd is Dictionary:
		var st = (sd as Dictionary).get("settings", {})
		if st is Dictionary and (st as Dictionary).has(key):
			return (st as Dictionary)[key]
	return default_value


func _reduce_motion() -> bool:
	return bool(_game_setting("reduce_motion", false))


func _vibration_enabled() -> bool:
	return bool(_game_setting("vibration", true))


func _rumble(weak: float, strong: float, duration: float) -> void:
	if not _vibration_enabled():
		return
	if Input.get_connected_joypads().size() <= 0:
		return
	Input.start_joy_vibration(0, weak, strong, duration)


func _duck_music(amount_db: float = -3.0, hold: float = 0.10, release: float = 0.25) -> void:
	var audio = _root_node("Audio")
	if audio != null and audio.has_method("duck_music"):
		audio.duck_music(amount_db, hold, release)


func _has_fx() -> bool:
	return stage != null and stage.get("fx") != null and is_instance_valid(stage.fx)


func _fx_spark(pos: Vector2, color: Color, count: int = 6, speed: float = 100.0) -> void:
	if _has_fx() and stage.fx.has_method("spark_burst"):
		stage.fx.spark_burst(pos, color, count, speed)


func _fx_slash(pos: Vector2, dir: int, kind: String = "light", color: Color = Color.WHITE, scale: float = 1.0) -> void:
	if _has_fx() and stage.fx.has_method("slash"):
		stage.fx.slash(pos, dir, kind, color, scale)


func _fx_shockwave(pos: Vector2, radius: float, color: Color, duration: float = 0.35) -> void:
	if _has_fx() and stage.fx.has_method("shockwave"):
		stage.fx.shockwave(pos, radius, color, duration)


func _fx_lightning(pos: Vector2, height: float, color: Color) -> void:
	if _has_fx() and stage.fx.has_method("lightning_bolt"):
		stage.fx.lightning_bolt(pos, height, color)


func _screen_flash_fx(color: Color, strength: float = 0.35) -> void:
	if not _has_fx() or not stage.fx.has_method("screen_flash"):
		return
	var s := strength
	if _reduce_motion():
		s *= _tune("screen_flash_reduce_mult", 0.35)
	stage.fx.screen_flash(color, s)


func _popup(pos: Vector2, text: String, color: Color = Color.WHITE, size: int = 12) -> void:
	if _has_fx() and stage.fx.has_method("text_popup"):
		stage.fx.text_popup(pos, text, color, size)


func _stage_shake(amount: float) -> void:
	if stage != null and stage.has_method("shake"):
		stage.shake(amount)


func _stage_hitstop(seconds: float) -> void:
	if stage != null and stage.has_method("hitstop"):
		stage.hitstop(seconds)


func _spawn_projectile(pos: Vector2, vel: Vector2, dmg: float, opts: Dictionary) -> void:
	if stage != null and stage.has_method("spawn_projectile"):
		stage.spawn_projectile(pos, vel, dmg, opts)


func _spawn_zone(pos: Vector2, radius: float, delay: float, dmg: float, opts: Dictionary) -> void:
	if stage != null and stage.has_method("spawn_zone"):
		stage.spawn_zone(pos, radius, delay, dmg, opts)


func _sfx(sfx_name: String, pitch: float = 1.0, volume_db: float = 0.0) -> void:
	var audio = _root_node("Audio")
	if audio != null and audio.has_method("play_sfx"):
		audio.play_sfx(sfx_name, pitch, volume_db)


func _cd(base: float) -> float:
	return base * (_tune("elite_cooldown_mult", 0.85) if elite else 1.0) * maxf(0.0, attack_cooldown_mult)


func _glint(big: bool = false) -> void:
	_glint_t = 0.12
	var c := get_center() + Vector2(float(facing) * 18.0, -6.0)
	_fx_spark(c, GLINT_RED, 10 if big else 6, 150.0 if big else 100.0)
	if big:
		_fx_spark(c, Color(1.0, 0.9, 0.8), 4, 70.0)
