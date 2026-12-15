class_name Boss
extends Enemy
## Boss implementation for BLADE ECHO (V2 contract §6.4.1 + addendum).
## Pattern-table driven executor with phases, posture BREAK and summons.

# --- V2 @export tuning (contract §4) ---
@export var break_duration: float = 1.2
@export var phase_speed_scales: Array[float] = [1.0, 0.90, 0.84]
@export var parry_posture_pcts: Dictionary = {
	"idle": 0.10,
	"light": 0.11,
	"heavy": 0.18,
	"boss_aorashi": {"light": 0.11, "heavy": 0.18},
	"boss_enma": {"light": 0.11, "heavy": 0.18},
	"boss_sekka": {"light": 0.11, "heavy": 0.18},
	"boss_jinrai": {"light": 0.11, "heavy": 0.18},
	"boss_rasetsu": {"light": 0.11, "heavy": 0.18},
}
@export var hit_posture_mult: float = 0.75

# --- contract extra fields ---
var boss_id: String = ""
var broken: bool = false
var broken_timer: float = 0.0

# --- pattern engine state ---
var _pat: Dictionary = {}
var _pat_phase: String = ""      # "windup" | "active" | "gap" | "recover"
var _pat_t: float = 0.0
var _pat_step: int = 0
var _step_hit_done: bool = false
var _step_fired: int = 0
var _step_start_x: float = 0.0
var _step_target_x: float = 0.0
var _dash_fx_t: float = 0.0

# --- selection / pacing ---
var _last_pattern: String = ""
var _repeat_count: int = 0
var _pattern_cd: float = 0.6
var _summon_ready: bool = true
var _summon_cd: float = 0.0

# --- phases / death ---
var _phase_t: float = 0.0
var _phase_dur: float = 0.95
var _pending_phase_check: bool = false
var _boss_died_notified: bool = false
var _pat_cache: Dictionary = {}

const BOSS_ACCENTS := {
	"boss_aorashi": Color(0.498, 0.906, 1.0),
	"boss_enma": Color(1.0, 0.541, 0.361),
	"boss_sekka": Color(0.663, 0.847, 1.0),
	"boss_jinrai": Color(1.0, 0.878, 0.4),
	"boss_rasetsu": Color(1.0, 0.302, 0.427),
}
const BOSS_POSTURE := {
	"boss_aorashi": 110.0,
	"boss_enma": 125.0,
	"boss_sekka": 120.0,
	"boss_jinrai": 130.0,
	"boss_rasetsu": 160.0,
}
const BOSS_RANGES := {
	"boss_aorashi": 230.0,
	"boss_enma": 150.0,
	"boss_sekka": 170.0,
	"boss_jinrai": 190.0,
	"boss_rasetsu": 170.0,
}


func _init() -> void:
	is_boss = true
	boss_id = ""
	# V1 boss defaults: slower materialise, longer death fade.
	spawn_duration = 0.8
	death_duration = 1.2
	death_fade_start = 0.55


# =====================================================================
# Setup
# =====================================================================

func setup(p_stage, type_key: String, x: float, opts: Dictionary = {}) -> void:
	super.setup(p_stage, type_key, x, opts)
	is_boss = true
	passive = false
	elite = false
	phase = 1
	broken = false
	broken_timer = 0.0
	boss_id = archetype
	# EnemyData.base_params is live tuning for boss archetype params; fall back to
	# the exported defaults when the resource or key is absent.
	if _data != null:
		var bp_break = _data.base_params.get("break_duration", null)
		if bp_break is float or bp_break is int:
			break_duration = float(bp_break)
		var bp_hit = _data.base_params.get("hit_posture_mult", null)
		if bp_hit is float or bp_hit is int:
			hit_posture_mult = float(bp_hit)
	max_posture = float(BOSS_POSTURE.get(archetype, roundf(poise * 0.8)))
	posture = 0.0
	_spawn_dur = maxf(0.0, _spawn_duration())
	spawn_timer = _spawn_dur
	state = "spawn"
	_pattern_cd = 0.75
	_summon_ready = true
	_summon_cd = 0.0
	_phase_t = 0.0
	_phase_dur = 0.95
	_visual_y = 0.0
	_pending_phase_check = false
	_boss_died_notified = false
	_pat_cache = {}
	_cancel_pattern()
	_hide_sprite_y()
	_rng.seed = (hash(archetype) * 2654435761 + 977) & 0x7fffffff
	if _rng.seed == 0:
		_rng.seed = 424242
	_clamp_to_bounds()
	position.y = 0.0
	_apply_modulate()
	queue_redraw()


# =====================================================================
# Hook overrides
# =====================================================================

func _center_y() -> float:
	return -52.0


func _body_width() -> float:
	return 64.0


func _body_height() -> float:
	return 104.0


func _shadow_radius() -> float:
	return 44.0


func _placeholder_style() -> Dictionary:
	return {"w": 56.0, "h": 100.0, "color": _accent(), "weapon": 44.0}


func _accent() -> Color:
	if BOSS_ACCENTS.has(archetype):
		return BOSS_ACCENTS[archetype]
	return Color(0.9, 0.4, 0.45)


func _glint_color() -> Color:
	return _accent()


func _invulnerable() -> bool:
	return state == "phase"


func _damage_multiplier() -> float:
	return 1.35 if broken else 1.0


func _posture_gain_mult() -> float:
	return hit_posture_mult


func _can_gain_posture() -> bool:
	return alive and state != "phase" and state != "spawn" and state != "death" and not broken


func _knockback_factor() -> float:
	return 0.0


func _hitstun_factor() -> float:
	return 0.0


func _has_super_armor(_kind_heavy: bool) -> bool:
	return true


func _should_interrupt(_kind_heavy: bool) -> bool:
	return false


func _on_posture_full() -> void:
	_trigger_break()


func _post_damage() -> void:
	if not alive or state == "death" or state == "phase":
		return
	var target := _target_phase_for_hp()
	if target > phase:
		if broken:
			_pending_phase_check = true
		else:
			_begin_phase_transition(phase + 1)


func _windup_progress() -> float:
	if alive and not _pat.is_empty() and _pat_phase == "windup":
		var w := maxf(0.22, float(_cur_step().get("windup", 0.4)) * _speed_scale())
		return clampf(_pat_t / w, 0.0, 1.0)
	return -1.0


func _on_spawn_complete() -> void:
	state = "idle"
	_play("idle")
	_pattern_cd = 0.55
	_fx_spark(get_center(), _accent(), 18, 220.0)
	_fx_shockwave(Vector2(position.x, -4.0), 100.0, _accent(), 0.45)
	_stage_shake(4.0)


# =====================================================================
# Parry / posture BREAK / phases
# =====================================================================

func on_parried(by: Node2D = null) -> void:
	if not alive or spawn_timer > 0.0 or state == "death" or state == "phase":
		return
	if broken:
		return
	if by != null and is_instance_valid(by):
		var dx: float = by.position.x - position.x
		if absf(dx) > 0.5:
			_set_facing(1 if dx > 0.0 else -1)
	var frac := float(parry_posture_pcts.get("idle", 0.10))
	if not _pat.is_empty():
		var step := _cur_step()
		var heavy_attack := bool(step.get("heavy", false)) or bool(_pat.get("heavy", false))
		frac = _parry_frac(heavy_attack)
		if _pat_phase == "active":
			_step_hit_done = true
		_clear_attack_rect()
	posture += max_posture * frac
	# Own feedback only (V2 §6.2): hit-flash + drawn posture glint ring.
	_flash_t = maxf(_flash_t, 0.07)
	_glint_t = maxf(_glint_t, 0.1)
	if posture >= max_posture:
		_trigger_break()


func _parry_frac(heavy: bool) -> float:
	var key := "heavy" if heavy else "light"
	var sub = parry_posture_pcts.get(archetype, null)
	if sub is Dictionary and (sub as Dictionary).has(key):
		return float((sub as Dictionary)[key])
	if parry_posture_pcts.has(key):
		return float(parry_posture_pcts[key])
	return float(parry_posture_pcts.get("light", 0.11))


func _trigger_break() -> void:
	if broken or not alive:
		return
	broken = true
	broken_timer = break_duration
	posture = 0.0
	_pending_phase_check = false
	_cancel_pattern()
	_hide_sprite_y()
	_dash_fx_t = 0.0
	state = "stagger"
	_state_t = 0.0
	_state_dur = break_duration
	_glint_t = 0.0
	_play("stagger")
	var gc := get_center()
	_popup(gc + Vector2(0.0, -40.0), "BREAK", GOLD, 16)
	_sfx("sfx_break", 1.0, 0.0)
	_stage_shake(6.0)
	_stage_hitstop(0.12)
	_rumble(0.5, 0.9, 0.2)
	_duck_music()
	_fx_spark(gc, Color(1.0, 0.88, 0.55), 18, 240.0)
	_screen_flash_fx(Color(1.0, 0.9, 0.6), 0.18)


func _target_phase_for_hp() -> int:
	var ratio := hp / maxf(max_hp, 1.0)
	if archetype == "boss_rasetsu":
		if ratio <= 0.25:
			return 3
		if ratio <= 0.60:
			return 2
		return 1
	if ratio <= 0.5:
		return 2
	return 1


func _begin_phase_transition(new_phase: int) -> void:
	_cancel_pattern()
	_hide_sprite_y()
	broken = false
	broken_timer = 0.0
	_pending_phase_check = false
	phase = new_phase
	state = "phase"
	_phase_t = 0.0
	_phase_dur = 0.95
	_state_t = 0.0
	_glint_t = 0.0
	_play("phase")
	var acc := _accent()
	var gc := get_center()
	_fx_shockwave(Vector2(position.x, -6.0), 130.0, acc, 0.5)
	_fx_spark(gc, acc, 24, 280.0)
	_screen_flash_fx(acc, 0.35)
	_stage_shake(7.0)
	_popup(gc + Vector2(0.0, -62.0), "第二相" if new_phase == 2 else "第三相", GOLD, 16)
	_sfx("sfx_charge", 0.8, 0.0)
	_summon_ready = true
	_summon_cd = 0.0
	_pattern_cd = 0.4


func _tick_phase(delta: float) -> void:
	_phase_t += delta
	_visual_y = 0.0
	if _phase_t >= _phase_dur:
		_phase_t = 0.0
		state = "idle"
		_play("idle")
		_pattern_cd = 0.4
		if alive and _target_phase_for_hp() > phase:
			_begin_phase_transition(phase + 1)


# =====================================================================
# Death
# =====================================================================

func _die() -> void:
	if not alive:
		return
	hp = 0.0
	alive = false
	broken = false
	broken_timer = 0.0
	state = "death"
	death_timer = 0.0
	_cancel_pattern()
	_clear_attack_rect()
	_hide_sprite_y()
	_kb = Vector2.ZERO
	_move_vx = 0.0
	velocity.x = 0.0
	posture = 0.0
	_glint_t = 0.0
	_play("death")
	# Death extras (burst / shockwave / screen flash / shake / hitstop / sfx_boss_die)
	# are owned by Stage.on_enemy_died + Stage.on_boss_died (V2 §6.2).
	# Boss only owns state, death animation, fade and the once-only callbacks.
	if not _death_notified:
		_death_notified = true
		if stage != null and stage.has_method("on_enemy_died"):
			stage.on_enemy_died(self)
	if not _boss_died_notified:
		_boss_died_notified = true
		if stage != null and stage.has_method("on_boss_died"):
			stage.on_boss_died(self)


# =====================================================================
# Body tick
# =====================================================================

func _tick_body(delta: float) -> void:
	_state_t += delta
	if not _summon_ready:
		_summon_cd -= delta
		if _summon_cd <= 0.0:
			_summon_ready = true
	match state:
		"stagger":
			_tick_stagger(delta)
			return
		"phase":
			_tick_phase(delta)
			return
	if not _can_act():
		if not _pat.is_empty():
			_cancel_pattern()
		_hide_sprite_y()
		_set_idle_visual()
		return
	if not _pat.is_empty():
		_tick_pattern(delta)
		return
	_tick_idle(delta)


func _tick_stagger(delta: float) -> void:
	if broken:
		broken_timer -= delta
		if broken_timer <= 0.0:
			broken = false
			broken_timer = 0.0
			posture = 0.0
			state = "idle"
			_play("idle")
			_pattern_cd = 0.35
			if alive and _pending_phase_check and _target_phase_for_hp() > phase:
				_begin_phase_transition(phase + 1)
		return
	if _state_t >= _state_dur:
		state = "idle"
		_play("idle")
		_pattern_cd = 0.3


func _tick_idle(delta: float) -> void:
	_face_target()
	if _pattern_cd > 0.0:
		_pattern_cd -= delta
	var p = _player()
	if p == null:
		_set_idle_visual()
		return
	var dx: float = p.position.x - position.x
	var adx := absf(dx)
	var dir := signf(dx)
	var pref := float(BOSS_RANGES.get(archetype, 170.0))
	var spd := move_speed * 0.85
	var moved := false
	if adx > pref + 36.0:
		moved = _walk_step(delta, dir, spd)
	elif adx < pref - 70.0:
		moved = _walk_step(delta, -dir, spd * 0.75)
	if not moved:
		if adx < 56.0:
			moved = _walk_step(delta, -dir, spd)
		if not moved:
			_set_idle_visual()
	if _pattern_cd <= 0.0:
		_choose_and_start()


# =====================================================================
# Pattern selection
# =====================================================================

func _patterns() -> Array:
	if _pat_cache.is_empty():
		match archetype:
			"boss_aorashi":
				_pat_cache = _build_aorashi()
			"boss_enma":
				_pat_cache = _build_enma()
			"boss_sekka":
				_pat_cache = _build_sekka()
			"boss_jinrai":
				_pat_cache = _build_jinrai()
			"boss_rasetsu":
				_pat_cache = _build_rasetsu()
			_:
				_pat_cache = _build_aorashi()
	var ph := clampi(phase, 1, 3)
	var list = _pat_cache.get(ph, null)
	if list == null:
		list = _pat_cache.get(1, [])
	return list


func _pattern_available(pat: Dictionary) -> bool:
	for st in pat.get("steps", []):
		if String(st.get("action", "swing")) == "summon":
			if not _summon_ready or _living_summons() >= 2:
				return false
	return true


func _choose_and_start() -> void:
	var list: Array = _patterns()
	var adx := 0.0
	var p = _player()
	if p != null:
		adx = absf(p.position.x - position.x)
	var total := 0.0
	var scored: Array = []
	for pat in list:
		if not (pat is Dictionary):
			continue
		if not _pattern_available(pat):
			continue
		var pid := String(pat.get("id", ""))
		if pid == _last_pattern and _repeat_count >= 2:
			continue
		var sc := float(pat.get("weight", 1.0))
		var mn := float(pat.get("min_range", 0.0))
		var mx := float(pat.get("max_range", 9999.0))
		if adx < mn or adx > mx:
			sc *= 0.22
		if pid == _last_pattern:
			sc *= 0.55
		if sc <= 0.0:
			continue
		total += sc
		scored.append({"p": pat, "acc": total})
	if scored.is_empty() or total <= 0.0:
		_pattern_cd = 0.2
		return
	var r := _rng.randf() * total
	var chosen: Dictionary = scored[scored.size() - 1]["p"]
	for item in scored:
		if r <= float(item["acc"]):
			chosen = item["p"]
			break
	_begin_pattern(chosen)


func _begin_pattern(pat: Dictionary) -> void:
	var pid := String(pat.get("id", ""))
	if pid == _last_pattern:
		_repeat_count += 1
	else:
		_repeat_count = 1
	_last_pattern = pid
	_pat = pat
	_pat_step = 0
	_pat_phase = ""
	_pat_t = 0.0
	_begin_pat_step()


func _cancel_pattern() -> void:
	_pat = {}
	_pat_phase = ""
	_pat_t = 0.0
	_pat_step = 0
	_step_hit_done = false
	_step_fired = 0
	_dash_fx_t = 0.0
	_clear_attack_rect()


func _cur_step() -> Dictionary:
	var steps: Array = _pat.get("steps", [])
	if steps.is_empty():
		return {}
	return steps[clampi(_pat_step, 0, steps.size() - 1)]


func _speed_scale() -> float:
	if phase_speed_scales.is_empty():
		return 1.0
	return float(phase_speed_scales[clampi(phase - 1, 0, phase_speed_scales.size() - 1)])


func _mul_accent(mul: float, alpha: float = 1.0) -> Color:
	var c := _accent()
	return Color(clampf(c.r * mul, 0.0, 1.0), clampf(c.g * mul, 0.0, 1.0), clampf(c.b * mul, 0.0, 1.0), alpha)


# =====================================================================
# Pattern engine
# =====================================================================

func _begin_pat_step() -> void:
	var step := _cur_step()
	_pat_phase = "windup"
	_pat_t = 0.0
	_step_hit_done = false
	_step_fired = 0
	_dash_fx_t = 0.0
	_visual_y = 0.0
	_update_sprite_y()
	_step_start_x = position.x
	_face_target()
	var wa := String(step.get("windup_anim", "windup"))
	state = "cast" if wa == "cast" else "windup"
	_play(wa)
	_glint(bool(step.get("heavy", false)) or bool(step.get("glint_big", false)) or bool(step.get("big", false)))
	if bool(step.get("charge_sfx", false)):
		_sfx("sfx_charge", 1.05, -5.0)
	var act := String(step.get("action", "swing"))
	if act == "spin":
		var dist0 := float(step.get("dist", 0.0))
		var tx := position.x + float(facing) * dist0
		var p = _player()
		if p != null:
			var adx0 := absf(p.position.x - position.x)
			tx = position.x + float(facing) * minf(dist0, adx0 + 12.0)
		_step_target_x = clampf(tx, _bounds().x, _bounds().y)
	else:
		_step_target_x = position.x
	_align_attack_for_step(step)


func _tick_pattern(delta: float) -> void:
	_pat_t += delta
	var step := _cur_step()
	if step.is_empty():
		_end_pattern()
		return
	var sc := _speed_scale()
	match _pat_phase:
		"windup":
			_align_attack_for_step(step)
			var w := maxf(0.22, float(step.get("windup", 0.4)) * sc)
			if _pat_t >= w:
				_pat_t = 0.0
				_pat_phase = "active"
				var aa := String(step.get("active_anim", "attack"))
				if aa == "dash":
					state = "dash"
				elif aa == "cast":
					state = "cast"
				else:
					state = "attack"
				_play(aa)
				_on_step_active_begin(step)
		"active":
			_tick_step_active(step, delta)
			if _pat.is_empty() or _pat_phase != "active":
				return
			var a := float(step.get("active", 0.1)) * sc
			if _pat_t >= a:
				_pat_t = 0.0
				_clear_attack_rect()
				_after_step_active(step)
				var steps: Array = _pat.get("steps", [])
				if _pat_step + 1 < steps.size():
					_pat_phase = "gap"
				else:
					_pat_phase = "recover"
				state = "recover"
				_play("recover")
		"gap":
			_clear_attack_rect()
			var g := float(step.get("gap", 0.12)) * sc
			if _pat_t >= g:
				_pat_t = 0.0
				_pat_step += 1
				_begin_pat_step()
		"recover":
			_clear_attack_rect()
			var rv := maxf(0.2, float(_pat.get("recover", 0.6)) * sc)
			if _pat_t >= rv:
				_end_pattern()
		_:
			_end_pattern()


func _end_pattern() -> void:
	var cd := float(_pat.get("cooldown", 0.6))
	_cancel_pattern()
	_hide_sprite_y()
	_pattern_cd = maxf(0.3, cd * _speed_scale())
	state = "idle"
	_play("idle")
	_state_t = 0.0


func _on_step_active_begin(step: Dictionary) -> void:
	var act := String(step.get("action", "swing"))
	match act:
		"swing":
			_step_swing_fx(step)
		"shockwave_swing":
			_step_swing_fx(step)
			var sr := float(step.get("shock_radius", 60.0))
			var rp := position.x + float(facing) * (float(step.get("reach", 100.0)) * 0.45)
			_fx_shockwave(Vector2(rp, 0.0), sr, _accent(), 0.35)
			_stage_shake(float(step.get("shake", 4.0)))
		"spin":
			_step_swing_fx(step)
		"dash", "charge_dash", "teleport_dash":
			_step_dash_fx_begin(step)
		"leap":
			_step_dash_fx_begin(step)
		"teleport":
			_do_boss_teleport(step)
		"projectile_fan":
			_fire_fan(step)
		"zone":
			_spawn_boss_zone(step, _zone_x_for(step, 0))
		"zone_sequence", "lightning":
			_spawn_boss_zone(step, _zone_x_for(step, 0))
			_step_fired = 1
		"orb_rain":
			_fire_orb_rain_wave(step, 0)
			_step_fired = 1
		"summon":
			_do_summon(step)
		_:
			pass


func _tick_step_active(step: Dictionary, delta: float) -> void:
	var act := String(step.get("action", "swing"))
	var sc := _speed_scale()
	match act:
		"swing", "shockwave_swing":
			_align_attack_for_step(step)
			if not _step_hit_done:
				_boss_try_hit(_atk_rect, step)
		"spin":
			var dur := maxf(0.02, float(step.get("active", 0.12)) * sc)
			var dist_total := _step_target_x - _step_start_x
			if absf(dist_total) > 0.5 and delta > 0.0:
				var dirx := signf(dist_total)
				var remaining := absf(_step_target_x - position.x)
				if remaining > 0.0001:
					var step_dist := minf((absf(dist_total) / dur) * delta, remaining)
					_move_vx = dirx * step_dist / delta
			_align_attack_for_step(step)
			if not _step_hit_done:
				_boss_try_hit(_atk_rect, step)
		"dash", "charge_dash", "teleport_dash":
			var total := float(step.get("dist", 200.0))
			var dur2 := maxf(0.02, float(step.get("active", 0.14)) * sc)
			_move_vx = float(facing) * (total / dur2)
			_dash_fx_t -= delta
			if _dash_fx_t <= 0.0:
				_dash_fx_t = 0.035
				_dash_trail_fx()
			_align_attack_for_step(step)
			if not _step_hit_done:
				_boss_try_hit(_atk_rect, step)
		"leap":
			var dur3 := maxf(0.02, float(step.get("active", 0.34)) * sc)
			var t := clampf(_pat_t / dur3, 0.0, 1.0)
			var ld := float(step.get("dist", 180.0))
			_move_vx = float(facing) * (ld / dur3)
			_visual_y = -sin(t * PI) * float(step.get("height", 70.0))
			_update_sprite_y()
			_align_attack_for_step(step)
			if t >= 0.35 and not _step_hit_done:
				_boss_try_hit(_atk_rect, step)
		"zone_sequence", "lightning":
			_clear_attack_rect()
			var count := int(step.get("count", 3))
			var interval := float(step.get("interval", 0.2)) * sc
			while _step_fired < count and _pat_t >= float(_step_fired) * interval:
				_spawn_boss_zone(step, _zone_x_for(step, _step_fired))
				_step_fired += 1
		"orb_rain":
			_clear_attack_rect()
			var waves := int(step.get("waves", 2))
			var interval2 := float(step.get("interval", 0.32)) * sc
			while _step_fired < waves and _pat_t >= float(_step_fired) * interval2:
				_fire_orb_rain_wave(step, _step_fired)
				_step_fired += 1
		_:
			_clear_attack_rect()


## Aligns the AttackArea with the rectangle the current boss step hits on windup/active.
func _align_attack_for_step(step: Dictionary) -> void:
	if step.is_empty() or _pat.is_empty():
		_clear_attack_rect()
		return
	var act := String(step.get("action", "swing"))
	var rect := Rect2()
	var use := false
	match act:
		"swing", "shockwave_swing", "spin":
			rect = _melee_rect(float(step.get("reach", 100.0)), float(step.get("top", -62.0)), float(step.get("bottom", 8.0)), float(step.get("back", 14.0)))
			use = true
		"dash", "charge_dash", "teleport_dash":
			var end_x := position.x
			if _pat_phase == "active":
				var total := float(step.get("dist", 200.0))
				var dur := maxf(0.02, float(step.get("active", 0.14)) * _speed_scale())
				end_x = clampf(position.x + float(facing) * (total / dur) * _last_delta, _bounds().x, _bounds().y)
			rect = _swept_rect(_step_start_x, end_x, float(step.get("half_w", 34.0)), float(step.get("top", -74.0)), float(step.get("bottom", 6.0)), float(step.get("reach", 10.0)))
			use = true
		"leap":
			rect = _melee_rect(float(step.get("reach", 74.0)), float(step.get("top", -64.0)) + _visual_y, float(step.get("bottom", 8.0)) + _visual_y, float(step.get("back", 14.0)))
			use = true
	if use:
		_set_attack_rect(rect)
	else:
		_clear_attack_rect()


func _after_step_active(step: Dictionary) -> void:
	var act := String(step.get("action", "swing"))
	if act == "leap" or act == "charge_dash":
		_hide_sprite_y()
		var rp := position.x + float(facing) * 30.0
		_fx_shockwave(Vector2(clampf(rp, _bounds().x, _bounds().y), 0.0), 56.0, _accent(), 0.3)
		_stage_shake(4.0)
	else:
		_hide_sprite_y()


func _step_swing_fx(step: Dictionary) -> void:
	var col := _color_or(step.get("color", null), _accent())
	var kind := "heavy" if bool(step.get("heavy", false)) else "light"
	_fx_slash(get_center() + Vector2(float(facing) * 30.0, 0.0), facing, kind, col, float(step.get("fx_scale", 1.35)))
	var sh := float(step.get("shake", 0.0))
	if sh > 0.0:
		_stage_shake(sh)


func _step_dash_fx_begin(step: Dictionary) -> void:
	var col := _color_or(step.get("color", null), _accent())
	var kind := "heavy" if bool(step.get("heavy", false)) else "light"
	_fx_slash(get_center() + Vector2(float(facing) * 34.0, 0.0), facing, kind, col, 1.6)
	_stage_shake(float(step.get("start_shake", 2.5)))


func _dash_trail_fx() -> void:
	if not _has_fx():
		return
	var col := _mul_accent(1.0, 0.55)
	var c := get_center()
	if stage.fx.has_method("ghost_afterimage"):
		stage.fx.ghost_afterimage(c, facing, col, 1.2)
	if stage.fx.has_method("spark_burst"):
		stage.fx.spark_burst(c, col, 2, 60.0)


func _boss_try_hit(rect: Rect2, step: Dictionary) -> String:
	if _step_hit_done:
		return ""
	if not _player_alive():
		return ""
	var p = _query_player_hit(rect)
	if p == null:
		return ""
	var attack := {
		"damage": stat_damage * float(step.get("dmg_mult", 1.0)) * damage_mult,
		"attacker": self,
		"knockback": Vector2(float(facing) * float(step.get("kb", 260.0)), -60.0),
		"parryable": bool(step.get("parryable", true)),
		"heavy": bool(step.get("heavy", false)),
		"source": "melee",
	}
	var res: String = p.take_hit(attack)
	match res:
		"parried", "hit", "dead":
			_step_hit_done = true
		_:
			pass
	return res


# =====================================================================
# Pattern actions
# =====================================================================

func _color_or(v, fb: Color) -> Color:
	if v is Color:
		return v
	return fb


func _fire_fan(step: Dictionary) -> void:
	var p = _player()
	if p == null:
		return
	var origin := get_center() + Vector2(float(facing) * 26.0, 0.0)
	var target := _player_center(p)
	var base_dir := target - origin
	if base_dir.length() < 0.01:
		base_dir = Vector2(float(facing), 0.0)
	base_dir = base_dir.normalized()
	var count := int(step.get("count", 3))
	var spread := float(step.get("spread", 0.4))
	var speed := float(step.get("speed", 300.0))
	var col := _color_or(step.get("color", null), _accent())
	var jitter := float(step.get("y_jitter", 0.0))
	var dmg := stat_damage * float(step.get("dmg_mult", 0.85)) * damage_mult
	for i in range(count):
		var off := 0.0
		if count > 1:
			off = lerpf(-spread * 0.5, spread * 0.5, float(i) / float(count - 1))
		var d := base_dir.rotated(off)
		if jitter > 0.0:
			d = d.rotated(_rng.randf_range(-jitter, jitter))
		var opts := {
			"owner_enemy": self, "color": col, "radius": float(step.get("radius", 10.0)),
			"sprite": String(step.get("sprite", "orb")), "parryable": bool(step.get("parryable", true)),
			"lifetime": float(step.get("lifetime", 3.4)), "homing": float(step.get("homing", 0.0)),
		}
		if i > 0:
			opts["silent"] = true
		_spawn_projectile(origin, d * speed, dmg, opts)
	_fx_spark(origin, col, 6, 120.0)


func _fire_orb_rain_wave(step: Dictionary, wave_index: int) -> void:
	var p = _player()
	if p == null:
		return
	var b := _bounds()
	var px: float = p.position.x
	var per := int(step.get("per_wave", 3))
	var speed := float(step.get("speed", 280.0))
	var col := _color_or(step.get("color", null), _accent())
	var radius := float(step.get("radius", 10.0))
	var spread := float(step.get("ground_spread", 130.0))
	var dmg := stat_damage * float(step.get("dmg_mult", 0.8)) * damage_mult
	for i in range(per):
		var gx := px
		if per > 1:
			var k := float(i) / float(per - 1) - 0.5
			gx = px + k * 2.0 * spread * 0.5
		if wave_index % 2 == 1:
			gx = px + (gx - px) * 0.55 - float(facing) * 40.0
		gx = clampf(gx + _rng.randf_range(-14.0, 14.0), b.x, b.y)
		var start := Vector2(gx - float(facing) * 18.0, -230.0)
		var aim := Vector2(gx, -6.0) - start
		if aim.length() < 0.01:
			aim = Vector2(0.0, 1.0)
		aim = aim.normalized()
		var opts := {
			"owner_enemy": self, "color": col, "radius": radius,
			"sprite": String(step.get("sprite", "orb")), "parryable": bool(step.get("parryable", true)),
			"lifetime": 3.0, "homing": 0.0,
		}
		_spawn_projectile(start, aim * speed, dmg, opts)


func _zone_x_for(step: Dictionary, index: int) -> float:
	var p = _player()
	var b := _bounds()
	var px: float = p.position.x if p != null else position.x
	var bx: float = position.x
	var mode := String(step.get("positions", "player_seq"))
	match mode:
		"toward":
			var seq := [px, bx, px]
			return float(seq[index % 3])
		"thunder":
			var pv := _player_velocity_x()
			var pred := px + clampf(pv * 0.35, -120.0, 120.0)
			if index == 0:
				return px
			if index == 1:
				return pred
			return pred + (90.0 if (pred - px) * float(facing) >= 0.0 else -90.0)
		"spread":
			var offs := [0.0, -96.0, 96.0, -168.0, 168.0]
			return px + float(offs[index % offs.size()])
		"pillars":
			if index == 0:
				return px
			if index == 1:
				return px + clampf(_player_velocity_x() * 0.35, -110.0, 110.0)
			return bx + (110.0 if px >= bx else -110.0)
		"fixed_right":
			return bx + 170.0
		"fixed_left":
			return bx - 170.0
		_:
			return px


func _player_velocity_x() -> float:
	var p = _player()
	if p == null:
		return 0.0
	var v = p.get("velocity")
	if v is Vector2:
		return (v as Vector2).x
	return 0.0


func _spawn_boss_zone(step: Dictionary, world_x: float) -> void:
	var b := _bounds()
	var zx := clampf(world_x, b.x + 8.0, b.y - 8.0)
	var pos := Vector2(zx, 0.0)
	var radius := float(step.get("radius", 64.0))
	var delay := float(step.get("delay", 0.7))
	var dmg := stat_damage * float(step.get("dmg_mult", 1.05)) * damage_mult
	var col := _color_or(step.get("color", null), _accent())
	var opts := {"owner_enemy": self, "color": col, "parryable": false}
	if float(step.get("stay_time", 0.0)) > 0.0:
		opts["stay_time"] = float(step.get("stay_time", 0.0))
	_spawn_zone(pos, radius, delay, dmg, opts)
	if bool(step.get("lightning", false)):
		_fx_lightning(pos, float(step.get("bolt_height", 220.0)), col)
	_fx_spark(pos + Vector2(0.0, -6.0), col, 6, 110.0)


func _do_summon(step: Dictionary) -> void:
	var types: Array = step.get("types", ["ashigaru"])
	var count := int(step.get("count", 2))
	var made := _spawn_summons(types, count)
	if made > 0:
		_summon_ready = false
		_summon_cd = float(step.get("summon_cd", 14.0))


func _living_summons() -> int:
	if stage == null or not stage.has_method("get_enemies"):
		return 0
	var arr = stage.get_enemies()
	if not (arr is Array):
		return 0
	var n := 0
	for e in arr:
		if e == null or e == self or not is_instance_valid(e):
			continue
		if bool(e.get("is_summon")) and bool(e.get("alive")):
			n += 1
	return n


func _spawn_summons(types: Array, count: int) -> int:
	if stage == null or not stage.has_method("spawn_enemy"):
		return 0
	var slots := 2 - _living_summons()
	var n := mini(count, slots)
	if n <= 0:
		return 0
	var b := _bounds()
	var p = _player()
	var px: float = p.position.x if p != null else position.x
	var made := 0
	var first_side := 1.0 if px <= position.x else -1.0
	var sides := [first_side, -first_side, first_side, -first_side]
	for i in range(n):
		var off: float = float(sides[i % sides.size()]) * (190.0 + 40.0 * float(i))
		var sx := clampf(position.x + off, b.x + 6.0, b.y - 6.0)
		if absf(sx - px) < 46.0:
			var away := clampf(sx + (90.0 if sx >= px else -90.0), b.x + 6.0, b.y - 6.0)
			if absf(away - px) > absf(sx - px):
				sx = away
		var tk := "ashigaru"
		if not types.is_empty():
			tk = String(types[i % types.size()])
		# Summons inherit the boss's V2 scaling opts (endless wave multipliers).
		var sopts := {
			"is_summon": true,
			"hp_mult": hp_mult,
			"damage_mult": damage_mult,
			"speed_mult": speed_mult,
			"souls_mult": souls_mult,
		}
		if stage.spawn_enemy(tk, sx, sopts) != null:
			made += 1
			_fx_spark(Vector2(sx, -24.0), _accent(), 8, 140.0)
	return made


func _do_boss_teleport(step: Dictionary) -> void:
	var p = _player()
	if p == null:
		return
	var b := _bounds()
	var px: float = p.position.x
	var side := -1.0 if position.x >= px else 1.0
	var want := float(step.get("distance", 210.0))
	var tx := px + side * want
	if tx < b.x + 12.0 or tx > b.y - 12.0:
		tx = px - side * want
	tx = clampf(tx, b.x, b.y)
	if absf(tx - px) < 80.0:
		var alt := clampf(px - side * want, b.x, b.y)
		if absf(alt - px) > absf(tx - px):
			tx = alt
	_fx_spark(get_center(), _accent(), 14, 200.0)
	_dash_trail_fx()
	position.x = tx
	_clear_attack_rect()
	_fx_spark(get_center(), _accent(), 14, 200.0)
	_dash_trail_fx()
	_face_target()


# =====================================================================
# Pattern table helpers
# =====================================================================

func _mk_step(d: Dictionary) -> Dictionary:
	var base := {
		"action": "swing", "windup": 0.4, "active": 0.1, "windup_anim": "windup", "active_anim": "attack",
		"gap": 0.12, "dmg_mult": 1.0, "kb": 260.0, "heavy": false, "parryable": true, "reach": 100.0,
		"top": -62.0, "bottom": 8.0, "back": 14.0, "fx_scale": 1.35,
	}
	for k in d:
		base[k] = d[k]
	return base


func _mk_pat(id: String, steps: Array, recover: float, cooldown: float, extra: Dictionary = {}) -> Dictionary:
	var p := {
		"id": id, "steps": steps, "recover": recover, "cooldown": cooldown,
		"weight": 1.0, "min_range": 0.0, "max_range": 9999.0,
	}
	for k in extra:
		p[k] = extra[k]
	return p


# =====================================================================
# Boss pattern tables
# =====================================================================

func _build_aorashi() -> Dictionary:
	var green := Color(0.55, 0.95, 0.8)
	var p1_wave := _mk_pat("aorashi_wave", [
		_mk_step({"action": "projectile_fan", "windup": 0.52, "active": 0.14, "windup_anim": "cast", "active_anim": "cast", "count": 3, "spread": 0.42, "speed": 320.0, "sprite": "crescent", "color": green, "radius": 11.0, "dmg_mult": 0.85, "parryable": true, "lifetime": 3.2, "y_jitter": 0.03}),
	], 0.55, 0.55, {"min_range": 170.0, "max_range": 430.0, "weight": 1.25})
	var p1_iai := _mk_pat("aorashi_iai", [
		_mk_step({"action": "dash", "windup": 0.44, "active": 0.16, "active_anim": "dash", "dist": 210.0, "half_w": 36.0, "reach": 10.0, "dmg_mult": 1.25, "kb": 320.0, "heavy": true, "parryable": true, "top": -72.0}),
	], 0.62, 0.6, {"min_range": 90.0, "max_range": 270.0, "weight": 1.15})
	var p1_combo := _mk_pat("aorashi_combo", [
		_mk_step({"windup": 0.34, "active": 0.10, "reach": 98.0, "dmg_mult": 0.95, "kb": 240.0, "gap": 0.14}),
		_mk_step({"windup": 0.28, "active": 0.10, "reach": 106.0, "dmg_mult": 1.0, "kb": 280.0, "gap": 0.12}),
	], 0.6, 0.5, {"min_range": 0.0, "max_range": 132.0, "weight": 1.25})
	var p2_bamboo := _mk_pat("aorashi_bamboo", [
		_mk_step({"action": "zone_sequence", "windup": 0.5, "active": 0.56, "windup_anim": "cast", "active_anim": "cast", "count": 3, "interval": 0.22, "radius": 60.0, "delay": 0.8, "dmg_mult": 1.0, "color": Color(0.45, 0.9, 0.55), "lightning": true, "positions": "spread"}),
	], 0.7, 0.65, {"min_range": 0.0, "max_range": 520.0, "weight": 0.6})
	var p2_fan := _mk_pat("aorashi_fan", [
		_mk_step({"action": "projectile_fan", "windup": 0.48, "active": 0.14, "windup_anim": "cast", "active_anim": "cast", "count": 3, "spread": 0.8, "speed": 340.0, "sprite": "crescent", "color": green, "radius": 11.0, "dmg_mult": 0.85, "parryable": true, "lifetime": 3.2, "y_jitter": 0.03}),
	], 0.5, 0.5, {"min_range": 150.0, "max_range": 430.0, "weight": 1.2})
	var p2_summon := _mk_pat("aorashi_summon", [
		_mk_step({"action": "summon", "windup": 0.6, "active": 0.12, "windup_anim": "cast", "active_anim": "cast", "types": ["ashigaru", "archer"], "count": 2, "summon_cd": 14.0}),
	], 0.55, 0.7, {"weight": 0.5, "min_range": 80.0, "max_range": 520.0})
	return {
		1: [p1_wave, p1_iai, p1_combo],
		2: [p1_wave, p1_iai, p1_combo, p2_bamboo, p2_fan, p2_summon],
	}


func _build_enma() -> Dictionary:
	var fire := Color(1.0, 0.52, 0.25)
	var p1_cleave := _mk_pat("enma_cleave", [
		_mk_step({"action": "shockwave_swing", "windup": 0.66, "active": 0.14, "reach": 114.0, "top": -78.0, "bottom": 10.0, "dmg_mult": 1.3, "kb": 420.0, "heavy": true, "shock_radius": 64.0, "shake": 5.0, "charge_sfx": true, "fx_scale": 1.6}),
	], 0.85, 0.6, {"min_range": 0.0, "max_range": 152.0, "weight": 1.35})
	var p1_combo := _mk_pat("enma_combo", [
		_mk_step({"windup": 0.36, "active": 0.10, "reach": 106.0, "dmg_mult": 0.95, "kb": 260.0, "gap": 0.15}),
		_mk_step({"windup": 0.30, "active": 0.11, "reach": 114.0, "dmg_mult": 1.05, "kb": 320.0, "gap": 0.12, "fx_scale": 1.5}),
	], 0.65, 0.55, {"min_range": 0.0, "max_range": 138.0, "weight": 1.3})
	var p1_fire := _mk_pat("enma_fireline", [
		_mk_step({"action": "zone", "windup": 0.45, "active": 0.1, "windup_anim": "cast", "active_anim": "cast", "radius": 70.0, "delay": 0.7, "dmg_mult": 1.0, "color": fire, "lightning": true, "positions": "player_seq"}),
	], 0.5, 0.9, {"min_range": 0.0, "max_range": 460.0, "weight": 0.45})
	var p2_pillars := _mk_pat("enma_pillars", [
		_mk_step({"action": "zone_sequence", "windup": 0.5, "active": 0.6, "windup_anim": "cast", "active_anim": "cast", "count": 3, "interval": 0.24, "radius": 65.0, "delay": 0.7, "dmg_mult": 1.05, "color": fire, "lightning": true, "positions": "player_seq"}),
	], 0.7, 0.65, {"min_range": 0.0, "max_range": 500.0, "weight": 0.45})
	var p2_charge := _mk_pat("enma_charge", [
		_mk_step({"action": "charge_dash", "windup": 0.5, "active": 0.34, "active_anim": "dash", "dist": 340.0, "half_w": 40.0, "reach": 16.0, "dmg_mult": 1.3, "kb": 420.0, "heavy": true, "parryable": true, "top": -80.0, "start_shake": 3.5}),
	], 0.85, 0.65, {"min_range": 150.0, "max_range": 500.0, "weight": 1.25})
	var p2_sweep := _mk_pat("enma_sweep", [
		_mk_step({"action": "spin", "windup": 0.40, "active": 0.14, "reach": 118.0, "dist": 46.0, "dmg_mult": 1.15, "kb": 340.0, "heavy": true, "gap": 0.12, "fx_scale": 1.55, "back": 20.0, "start_shake": 2.0}),
	], 0.72, 0.6, {"min_range": 0.0, "max_range": 152.0, "weight": 1.35})
	var p2_summon := _mk_pat("enma_summon", [
		_mk_step({"action": "summon", "windup": 0.6, "active": 0.12, "windup_anim": "cast", "active_anim": "cast", "types": ["ronin", "sohei"], "count": 2, "summon_cd": 14.0}),
	], 0.6, 0.7, {"weight": 0.35, "min_range": 80.0, "max_range": 520.0})
	return {
		1: [p1_cleave, p1_combo, p1_fire],
		2: [p1_cleave, p1_combo, p1_fire, p2_sweep, p2_pillars, p2_charge, p2_summon],
	}


func _build_sekka() -> Dictionary:
	var ice := Color(0.66, 0.88, 1.0)
	var p1_dance := _mk_pat("sekka_dance", [
		_mk_step({"action": "spin", "windup": 0.36, "active": 0.12, "reach": 94.0, "dist": 30.0, "dmg_mult": 0.8, "kb": 200.0, "gap": 0.10, "fx_scale": 1.5, "back": 22.0}),
		_mk_step({"action": "spin", "windup": 0.34, "active": 0.12, "reach": 98.0, "dist": 34.0, "dmg_mult": 0.8, "kb": 220.0, "gap": 0.10, "fx_scale": 1.5, "back": 22.0}),
		_mk_step({"action": "spin", "windup": 0.36, "active": 0.13, "reach": 104.0, "dist": 38.0, "dmg_mult": 0.95, "kb": 280.0, "heavy": true, "gap": 0.12, "fx_scale": 1.6, "back": 22.0}),
	], 0.72, 0.55, {"min_range": 0.0, "max_range": 136.0, "weight": 1.25})
	var p1_icicles := _mk_pat("sekka_icicles", [
		_mk_step({"action": "projectile_fan", "windup": 0.46, "active": 0.14, "windup_anim": "cast", "active_anim": "cast", "count": 3, "spread": 0.36, "speed": 330.0, "sprite": "shard", "color": ice, "radius": 8.0, "dmg_mult": 0.8, "parryable": true, "lifetime": 3.2}),
	], 0.5, 0.5, {"min_range": 140.0, "max_range": 430.0, "weight": 1.1})
	var p1_slide := _mk_pat("sekka_slide", [
		_mk_step({"action": "dash", "windup": 0.38, "active": 0.20, "active_anim": "dash", "dist": 190.0, "half_w": 34.0, "reach": 10.0, "dmg_mult": 1.15, "kb": 280.0, "heavy": false, "parryable": true, "top": -70.0}),
	], 0.6, 0.6, {"min_range": 80.0, "max_range": 270.0, "weight": 1.15})
	var p2_ice := _mk_pat("sekka_freeze", [
		_mk_step({"action": "zone", "windup": 0.5, "active": 0.1, "windup_anim": "cast", "active_anim": "cast", "radius": 95.0, "delay": 0.85, "dmg_mult": 1.0, "color": Color(0.6, 0.85, 1.0), "stay_time": 1.2, "positions": "player_seq"}),
	], 0.6, 0.75, {"min_range": 0.0, "max_range": 480.0, "weight": 0.55})
	var p2_tp := _mk_pat("sekka_teleport", [
		_mk_step({"action": "teleport", "windup": 0.32, "active": 0.06, "windup_anim": "cast", "active_anim": "cast", "distance": 210.0, "gap": 0.10}),
		_mk_step({"action": "dash", "windup": 0.40, "active": 0.18, "active_anim": "dash", "dist": 230.0, "half_w": 34.0, "reach": 10.0, "dmg_mult": 1.2, "kb": 300.0, "heavy": false, "parryable": true, "top": -70.0}),
	], 0.65, 0.65, {"min_range": 60.0, "max_range": 520.0, "weight": 1.1})
	var p2_summon := _mk_pat("sekka_summon", [
		_mk_step({"action": "summon", "windup": 0.6, "active": 0.12, "windup_anim": "cast", "active_anim": "cast", "types": ["shinobi", "onmyoji"], "count": 2, "summon_cd": 14.0}),
	], 0.55, 0.7, {"weight": 0.45, "min_range": 80.0, "max_range": 520.0})
	return {
		1: [p1_dance, p1_icicles, p1_slide],
		2: [p1_dance, p1_icicles, p1_slide, p2_ice, p2_tp, p2_summon],
	}


func _build_jinrai() -> Dictionary:
	var bolt := Color(1.0, 0.88, 0.4)
	var p1_iai := _mk_pat("jinrai_iai", [
		_mk_step({"action": "dash", "windup": 0.40, "active": 0.14, "active_anim": "dash", "dist": 300.0, "half_w": 34.0, "reach": 10.0, "dmg_mult": 1.35, "kb": 340.0, "heavy": true, "parryable": true, "top": -72.0, "charge_sfx": true, "start_shake": 3.0, "color": bolt}),
	], 0.7, 0.6, {"min_range": 110.0, "max_range": 440.0, "weight": 1.25})
	var p1_combo := _mk_pat("jinrai_combo", [
		_mk_step({"windup": 0.30, "active": 0.09, "reach": 100.0, "dmg_mult": 0.8, "kb": 180.0, "gap": 0.10}),
		_mk_step({"windup": 0.28, "active": 0.09, "reach": 104.0, "dmg_mult": 0.8, "kb": 200.0, "gap": 0.10}),
		_mk_step({"windup": 0.34, "active": 0.11, "reach": 114.0, "dmg_mult": 1.15, "kb": 340.0, "heavy": true, "gap": 0.12, "fx_scale": 1.5}),
	], 0.68, 0.55, {"min_range": 0.0, "max_range": 132.0, "weight": 1.2})
	var p1_leap := _mk_pat("jinrai_leap", [
		_mk_step({"action": "leap", "windup": 0.42, "active": 0.34, "active_anim": "dash", "dist": 180.0, "height": 70.0, "reach": 76.0, "top": -64.0, "bottom": 10.0, "dmg_mult": 1.2, "kb": 320.0, "heavy": true, "parryable": true, "color": bolt}),
	], 0.68, 0.6, {"min_range": 110.0, "max_range": 310.0, "weight": 1.05})
	var p2_thunder := _mk_pat("jinrai_thunder", [
		_mk_step({"action": "lightning", "windup": 0.45, "active": 0.44, "windup_anim": "cast", "active_anim": "cast", "count": 3, "interval": 0.16, "radius": 58.0, "delay": 0.65, "dmg_mult": 1.2, "color": bolt, "lightning": true, "positions": "thunder"}),
	], 0.65, 0.6, {"min_range": 0.0, "max_range": 500.0, "weight": 0.6})
	var p2_chain := _mk_pat("jinrai_chain", [
		_mk_step({"action": "dash", "windup": 0.38, "active": 0.13, "active_anim": "dash", "dist": 240.0, "half_w": 34.0, "reach": 10.0, "dmg_mult": 1.15, "kb": 280.0, "parryable": true, "gap": 0.28, "top": -72.0, "color": bolt}),
		_mk_step({"action": "dash", "windup": 0.38, "active": 0.13, "active_anim": "dash", "dist": 260.0, "half_w": 34.0, "reach": 10.0, "dmg_mult": 1.2, "kb": 320.0, "parryable": true, "gap": 0.12, "top": -72.0, "color": bolt}),
	], 0.72, 0.65, {"min_range": 80.0, "max_range": 500.0, "weight": 1.1})
	var p2_summon := _mk_pat("jinrai_summon", [
		_mk_step({"action": "summon", "windup": 0.58, "active": 0.12, "windup_anim": "cast", "active_anim": "cast", "types": ["ronin", "shinobi"], "count": 2, "summon_cd": 14.0}),
	], 0.55, 0.7, {"weight": 0.45, "min_range": 80.0, "max_range": 520.0})
	return {
		1: [p1_iai, p1_combo, p1_leap],
		2: [p1_iai, p1_combo, p1_leap, p2_thunder, p2_chain, p2_summon],
	}


func _build_rasetsu() -> Dictionary:
	var crimson := Color(0.85, 0.3, 0.45)
	var violet := Color(0.72, 0.45, 0.95)
	var r1_cleave := _mk_pat("rasetsu_cleave", [
		_mk_step({"action": "shockwave_swing", "windup": 0.62, "active": 0.14, "reach": 120.0, "top": -80.0, "bottom": 10.0, "dmg_mult": 1.3, "kb": 400.0, "heavy": true, "shock_radius": 72.0, "shake": 5.0, "charge_sfx": true, "fx_scale": 1.65}),
	], 0.8, 0.55, {"min_range": 0.0, "max_range": 156.0, "weight": 1.15})
	var r1_orbs := _mk_pat("rasetsu_orbs", [
		_mk_step({"action": "projectile_fan", "windup": 0.5, "active": 0.14, "windup_anim": "cast", "active_anim": "cast", "count": 3, "spread": 0.44, "speed": 250.0, "sprite": "orb", "color": crimson, "radius": 10.0, "dmg_mult": 0.85, "parryable": true, "lifetime": 4.0}),
	], 0.52, 0.5, {"min_range": 150.0, "max_range": 440.0, "weight": 1.1})
	var r1_dash := _mk_pat("rasetsu_dash", [
		_mk_step({"action": "dash", "windup": 0.42, "active": 0.16, "active_anim": "dash", "dist": 260.0, "half_w": 38.0, "reach": 10.0, "dmg_mult": 1.15, "kb": 300.0, "parryable": true, "top": -76.0}),
	], 0.65, 0.55, {"min_range": 90.0, "max_range": 370.0, "weight": 1.1})
	var r2_fire := _mk_pat("rasetsu_ghostfire", [
		_mk_step({"action": "zone_sequence", "windup": 0.48, "active": 0.6, "windup_anim": "cast", "active_anim": "cast", "count": 3, "interval": 0.22, "radius": 65.0, "delay": 0.7, "dmg_mult": 1.05, "color": violet, "lightning": true, "positions": "player_seq"}),
	], 0.65, 0.6, {"min_range": 0.0, "max_range": 500.0, "weight": 0.5})
	var r2_orbs5 := _mk_pat("rasetsu_orbs5", [
		_mk_step({"action": "projectile_fan", "windup": 0.5, "active": 0.14, "windup_anim": "cast", "active_anim": "cast", "count": 5, "spread": 0.85, "speed": 260.0, "sprite": "orb", "color": crimson, "radius": 10.0, "dmg_mult": 0.8, "parryable": true, "lifetime": 4.0}),
	], 0.55, 0.55, {"min_range": 120.0, "max_range": 450.0, "weight": 1.05})
	var r2_combo := _mk_pat("rasetsu_combo", [
		_mk_step({"windup": 0.30, "active": 0.09, "reach": 106.0, "dmg_mult": 0.85, "kb": 200.0, "gap": 0.10}),
		_mk_step({"windup": 0.28, "active": 0.09, "reach": 110.0, "dmg_mult": 0.85, "kb": 220.0, "gap": 0.10}),
		_mk_step({"action": "shockwave_swing", "windup": 0.34, "active": 0.12, "reach": 120.0, "dmg_mult": 1.15, "kb": 340.0, "heavy": true, "gap": 0.12, "shock_radius": 56.0, "shake": 4.0, "fx_scale": 1.55}),
	], 0.62, 0.5, {"min_range": 0.0, "max_range": 142.0, "weight": 1.2})
	var r2_summon := _mk_pat("rasetsu_summon", [
		_mk_step({"action": "summon", "windup": 0.6, "active": 0.12, "windup_anim": "cast", "active_anim": "cast", "types": ["sohei", "onmyoji"], "count": 2, "summon_cd": 14.0}),
	], 0.55, 0.7, {"weight": 0.45, "min_range": 80.0, "max_range": 520.0})
	var r3_pillars := _mk_pat("rasetsu_pillars", [
		_mk_step({"action": "lightning", "windup": 0.42, "active": 0.46, "windup_anim": "cast", "active_anim": "cast", "count": 3, "interval": 0.16, "radius": 62.0, "delay": 0.6, "dmg_mult": 1.15, "color": Color(0.9, 0.35, 0.6), "lightning": true, "positions": "pillars"}),
	], 0.6, 0.5, {"min_range": 0.0, "max_range": 520.0, "weight": 0.55})
	var r3_multidash := _mk_pat("rasetsu_multidash", [
		_mk_step({"action": "dash", "windup": 0.32, "active": 0.13, "active_anim": "dash", "dist": 250.0, "half_w": 38.0, "reach": 10.0, "dmg_mult": 1.0, "kb": 260.0, "parryable": true, "gap": 0.14, "top": -76.0}),
		_mk_step({"action": "dash", "windup": 0.32, "active": 0.13, "active_anim": "dash", "dist": 250.0, "half_w": 38.0, "reach": 10.0, "dmg_mult": 1.0, "kb": 260.0, "parryable": true, "gap": 0.14, "top": -76.0}),
		_mk_step({"action": "dash", "windup": 0.34, "active": 0.14, "active_anim": "dash", "dist": 260.0, "half_w": 38.0, "reach": 10.0, "dmg_mult": 1.15, "kb": 320.0, "heavy": true, "parryable": true, "gap": 0.12, "top": -76.0}),
	], 0.7, 0.6, {"min_range": 60.0, "max_range": 520.0, "weight": 1.1})
	var r3_rain := _mk_pat("rasetsu_orb_rain", [
		_mk_step({"action": "orb_rain", "windup": 0.55, "active": 0.72, "windup_anim": "cast", "active_anim": "cast", "waves": 2, "interval": 0.34, "per_wave": 3, "speed": 280.0, "sprite": "orb", "color": Color(0.8, 0.32, 0.5), "radius": 10.0, "dmg_mult": 0.8, "parryable": true, "ground_spread": 130.0}),
	], 0.7, 0.65, {"min_range": 80.0, "max_range": 520.0, "weight": 1.0})
	var r3_summon := _mk_pat("rasetsu_summon3", [
		_mk_step({"action": "summon", "windup": 0.6, "active": 0.12, "windup_anim": "cast", "active_anim": "cast", "types": ["brute", "shinobi"], "count": 2, "summon_cd": 13.0}),
	], 0.55, 0.7, {"weight": 0.45, "min_range": 80.0, "max_range": 520.0})
	return {
		1: [r1_cleave, r1_orbs, r1_dash],
		2: [r1_cleave, r1_orbs, r1_dash, r2_fire, r2_orbs5, r2_combo, r2_summon],
		3: [r1_cleave, r1_dash, r2_fire, r2_orbs5, r2_combo, r3_pillars, r3_multidash, r3_rain, r3_summon],
	}
