extends RefCounted
## Input-driven playtest bot for 刃響 — BLADE ECHO.
##
## The bot ONLY plays through real Input actions (`move_left`, `move_right`,
## `light_attack`, `heavy_attack`, `parry`, `dash`, `heal`, `ultimate`) and
## reads game state. It never writes HP, positions, resolve, combo or stage
## flow and never calls take_hit / finish_stage.
##
## Telemetry / skill simulation disclosure:
## - Public Player fields/methods (position, hp, max_hp, resolve, heal_charges,
##   get_state_name(), facing, on_ground, stance, cooldowns, buffs, ultimate_radius).
## - Public Enemy/Boss/Projectile/Zone/Stage fields (state, alive, hp, max_hp,
##   spawn_timer, facing, broken, broken_timer, is_boss, phase, elapsed,
##   encounter_active, wave_current, enemy list, projectile list, zone list,
##   projectile velocity/parryable/radius, zone delay/radius/is_telegraph()).
## - Private read-only timing fields for threat prediction / metrics:
##   Enemy `_act_id`, `_act_phase`, `_act_t`, `_act`, `_act_start_x`,
##   `_state_t`, `_state_dur`; Boss `_pat_phase`, `_pat_t`, `_pat_step`,
##   `_cur_step()`, `_pat`, `_step_start_x`, `_step_target_x`,
##   `phase_speed_scales` (public); Zone `_t`, `_phase`.
##   This is documented "simulated skill" (especially Expert reading enemy
##   windup timers directly); it is NOT a human reaction model.

const ACTIONS := [
	"move_left", "move_right", "jump", "light_attack", "heavy_attack",
	"parry", "dash", "heal", "ultimate", "pause", "restart",
]

const DT := 1.0 / 60.0

## Three simulated competence profiles. Reaction values are drawn per threat
## event from the given range; parry_rate / dodge_rate are independent rolls.
const PROFILES := {
	"novice": {
		"reaction_min": 0.35, "reaction_max": 0.45,
		"parry_rate": 0.20, "dodge_rate": 0.10,
		"heal_threshold": 0.25, "heal_strict": false,
		"heavy_rate": 0.06, "counter_heavy": false,
		"zone_runout": false,
	},
	"standard": {
		"reaction_min": 0.18, "reaction_max": 0.25,
		"parry_rate": 0.58, "dodge_rate": 0.70,
		"heal_threshold": 0.40, "heal_strict": true,
		"heavy_rate": 0.16, "counter_heavy": true,
		"zone_runout": true,
	},
	"expert": {
		"reaction_min": 0.10, "reaction_max": 0.15,
		"parry_rate": 0.86, "dodge_rate": 0.95,
		"heal_threshold": 0.45, "heal_strict": true,
		"heavy_rate": 0.20, "counter_heavy": true,
		"zone_runout": true,
	},
}

const ENEMY_MELEE_ACTIONS := ["thrust", "poke1", "poke2", "slash", "lunge", "smash", "belly", "sweep", "dash_slash"]
const BOSS_MELEE_ACTIONS := ["swing", "shockwave_swing", "spin", "dash", "charge_dash", "teleport_dash", "leap"]

var tree: SceneTree = null
var stage = null
var profile_name: String = "standard"
var profile: Dictionary = {}
var rng := RandomNumberGenerator.new()
var run_seed: int = 1
var tick: int = 0
var sim_now: float = 0.0

# Input driver state.
var _release_tick: Dictionary = {}   # action -> tick at which it is released
var _free_tick: Dictionary = {}      # action -> earliest tick the action may be pressed again
var _move_dir: int = 0
var _move_action: String = ""

# Per-enemy action tracking for stable threat-event keys.
var _act_prev_phase: Dictionary = {}
var _act_sig: Dictionary = {}
var _act_serial: Dictionary = {}
var _boss_prev_phase: Dictionary = {}
var _boss_sig: Dictionary = {}
var _boss_serial: Dictionary = {}

# Threat events: key -> {first_seen, reaction, will_parry, will_dodge, pressed, kind, last_seen_tick}
var _events: Dictionary = {}

# Decision timing (sim seconds).
var _last_light_tap_t: float = -99.0
var _last_heavy_tap_t: float = -99.0
var _last_heal_tap_t: float = -99.0

# Progress / stuck tracking.
var _progress_enemy_sig: String = ""
var _progress_hp_sum: float = 0.0
var _progress_wave: int = -999
var _progress_enc_index: int = -999
var _progress_enc_active: bool = false
var _last_progress_t: float = 0.0
var _last_approach_x: float = 0.0
var _last_approach_t: float = 0.0
var _last_explore_x: float = 0.0
var _last_explore_t: float = 0.0
var _stuck_last_t: Dictionary = {}

# Stats accumulated by the bot.
var stats: Dictionary = {
	"attack_inputs": 0,
	"light_inputs": 0,
	"heavy_inputs": 0,
	"ultimate_inputs": 0,
	"parry_inputs": 0,
	"dash_inputs": 0,
	"heal_inputs": 0,
	"jump_inputs": 0,
	"stuck_events": [],
	"heal_attempts": 0,
	"heal_charge_spent": 0,
	"events_created": 0,
	"events_parry_intent": 0,
	"events_dodge_intent": 0,
}


func _init(p_tree: SceneTree, p_stage, p_profile: String, p_seed: int) -> void:
	tree = p_tree
	stage = p_stage
	profile_name = p_profile
	profile = (PROFILES[p_profile] as Dictionary).duplicate(true)
	run_seed = p_seed
	rng = RandomNumberGenerator.new()
	rng.seed = p_seed
	_reset_state()


func _reset_state() -> void:
	tick = 0
	sim_now = 0.0
	_act_prev_phase.clear()
	_act_sig.clear()
	_act_serial.clear()
	_boss_prev_phase.clear()
	_boss_sig.clear()
	_boss_serial.clear()
	_events.clear()
	_stuck_last_t.clear()
	_release_tick.clear()
	_free_tick.clear()
	_move_dir = 0
	_move_action = ""
	var p = _player()
	if p != null:
		_last_approach_x = float(p.position.x)
		_last_explore_x = float(p.position.x)
		_last_progress_t = 0.0
		_last_approach_t = 0.0
		_last_explore_t = 0.0
		_progress_enc_active = bool(stage.get("encounter_active"))
		_progress_enc_index = int(stage.get("encounter_index"))
		_progress_wave = int(stage.get("wave_current"))
	_last_light_tap_t = -99.0
	_last_heavy_tap_t = -99.0
	_last_heal_tap_t = -99.0


# ===========================================================================
# Input helpers
# ===========================================================================

func release_all_inputs() -> void:
	for a in ACTIONS:
		Input.action_release(a)
	_release_tick.clear()
	_free_tick.clear()
	_move_dir = 0
	_move_action = ""


func _begin_tick() -> void:
	for a in _release_tick.keys():
		if tick >= int(_release_tick[a]):
			Input.action_release(str(a))
			_release_tick.erase(a)


func _tap(action: String) -> bool:
	if _release_tick.has(action):
		return false
	if int(_free_tick.get(action, -1)) > tick:
		return false
	Input.action_press(action, 1.0)
	_release_tick[action] = tick + 2
	_free_tick[action] = tick + 3
	return true


func _set_move_dir(dir: int) -> void:
	dir = clampi(dir, -1, 1)
	if dir == _move_dir:
		return
	if _move_action != "":
		Input.action_release(_move_action)
		_move_action = ""
	_move_dir = dir
	if dir < 0:
		_move_action = "move_left"
		Input.action_press("move_left", 1.0)
	elif dir > 0:
		_move_action = "move_right"
		Input.action_press("move_right", 1.0)


func _face_dir_if_needed(p, dir: int) -> void:
	if dir != 0 and int(p.facing) != dir:
		_set_move_dir(dir)
	else:
		_set_move_dir(0)


func _player():
	if stage == null or not is_instance_valid(stage):
		return null
	var p = stage.get("player")
	if p == null or not is_instance_valid(p):
		return null
	return p


# ===========================================================================
# Main step (called once per physics frame, immediately after physics_frame)
# ===========================================================================

func step() -> void:
	tick += 1
	_begin_tick()
	_prune_events()
	var p = _player()
	if p == null:
		return
	if bool(p.get("is_dead")):
		_set_move_dir(0)
		return
	sim_now = float(stage.get("elapsed"))
	var state: String = str(p.get_state_name())

	# Heal is an uncancelable commitment; inputs are dropped by the game too.
	if state == "heal":
		_set_move_dir(0)
		_track_heal_result(p)
		return
	if state == "dead":
		_set_move_dir(0)
		return
	_track_heal_result(p)

	var enemies: Array = stage.get_enemies()
	var target = _pick_target(p, enemies)
	var threats: Array = _collect_threats(p, sim_now)
	_update_progress(p, enemies, target, sim_now)

	# 1) Immediate parry / dash response.
	var response: Dictionary = _process_threats(threats, p, sim_now)
	if not response.is_empty():
		return

	# 2) Zone linger / run-out evasion (Standard / Expert).
	var evade_dir: int = _zone_evade_dir(p, sim_now)
	if evade_dir != 0:
		_set_move_dir(evade_dir)
		return

	# 3) Hurt / ultimate / dash / parry / air states: no new actions this tick.
	if state == "hurt" or state == "ultimate" or state == "air" or state == "dash" or state == "parry":
		_set_move_dir(0)
		return

	# 4) No enemies: story exploration or waiting for spawns / victory delay.
	if enemies.is_empty() or target == null:
		_set_move_dir(0)
		_explore_if_needed(p)
		return

	# 5) Heal decision.
	var hp_frac: float = float(p.hp) / maxf(1.0, float(p.max_hp))
	var wants_heal: bool = hp_frac <= float(profile.heal_threshold) \
		and int(p.heal_charges) > 0 \
		and float(p.hp) < float(p.max_hp) - 1.0
	var attacking: bool = state in ["light1", "light2", "light3", "heavy"]
	if wants_heal:
		var safe: bool = _heal_safe(p, threats, enemies)
		if safe and (state == "idle" or state == "run") and bool(p.on_ground):
			_set_move_dir(0)
			if _tap("heal"):
				stats["heal_inputs"] += 1
				stats["heal_attempts"] += 1
				_last_heal_tap_t = sim_now
			return
		if attacking:
			# Stop extending the combo; heal once neutral and safe.
			_set_move_dir(0)
			return

	# 6) Ultimate when resolve is full and target is in range.
	var target_alive: bool = target != null and bool(target.get("alive"))
	if target_alive and float(p.resolve) >= float(p.ultimate_cost) - 0.01:
		var tstate: String = str(target.get("state"))
		var t_spawn: bool = float(target.get("spawn_timer")) > 0.0 or tstate == "spawn"
		var t_phase_invuln: bool = bool(target.get("is_boss")) and tstate == "phase"
		var dxu: float = absf(float(target.position.x) - float(p.position.x))
		if not t_spawn and not t_phase_invuln and dxu <= float(p.ultimate_radius) - 25.0:
			_set_move_dir(0)
			if _tap("ultimate"):
				stats["ultimate_inputs"] += 1
			return

	var tx: float = float(target.position.x)
	var dx: float = tx - float(p.position.x)
	var adx: float = absf(dx)
	var dir: int = 1 if dx >= 0.0 else -1
	var tstate2: String = str(target.get("state"))
	var spawning: bool = float(target.get("spawn_timer")) > 0.0 or tstate2 == "spawn"
	if bool(target.get("is_boss")) and tstate2 == "phase":
		spawning = true

	# 7) Attack states.
	if state == "heavy":
		_set_move_dir(0)
		return
	if state == "light1" or state == "light2" or state == "light3":
		if spawning or adx > 90.0:
			_set_move_dir(0)
			return
		var want_counter_heavy: bool = _wants_counter_heavy(p, target)
		if want_counter_heavy and state != "light3" and adx <= 94.0:
			_face_dir_if_needed(p, dir)
			if _tap("heavy_attack"):
				stats["heavy_inputs"] += 1
				stats["attack_inputs"] += 1
				_last_heavy_tap_t = sim_now
			return
		if sim_now - _last_light_tap_t >= 0.095:
			_face_dir_if_needed(p, dir)
			if _tap("light_attack"):
				stats["light_inputs"] += 1
				stats["attack_inputs"] += 1
				_last_light_tap_t = sim_now
			return
		_set_move_dir(0)
		return

	# 8) Neutral: spawning target -> approach but do not waste swings.
	if spawning:
		if adx > 62.0:
			_set_move_dir(dir)
		else:
			_set_move_dir(0)
		return

	# 9) Neutral: choose heavy / light / approach.
	var counter_heavy: bool = _wants_counter_heavy(p, target)
	var can_heavy: bool = adx <= 92.0
	if counter_heavy and can_heavy:
		_face_dir_if_needed(p, dir)
		if _tap("heavy_attack"):
			stats["heavy_inputs"] += 1
			stats["attack_inputs"] += 1
			_last_heavy_tap_t = sim_now
		return
	if adx <= 58.0:
		var roll_heavy: bool = false
		if float(profile.heavy_rate) > 0.0:
			roll_heavy = rng.randf() < float(profile.heavy_rate)
		if roll_heavy and can_heavy:
			_face_dir_if_needed(p, dir)
			if _tap("heavy_attack"):
				stats["heavy_inputs"] += 1
				stats["attack_inputs"] += 1
				_last_heavy_tap_t = sim_now
			return
		_face_dir_if_needed(p, dir)
		if _tap("light_attack"):
			stats["light_inputs"] += 1
			stats["attack_inputs"] += 1
			_last_light_tap_t = sim_now
		return

	# Approach the target.
	_set_move_dir(dir)


# ===========================================================================
# Target / exploration
# ===========================================================================

func _pick_target(p, enemies: Array):
	var best = null
	var best_d: float = 1.0e12
	var fallback = null
	var fallback_d: float = 1.0e12
	for e in enemies:
		if e == null or not is_instance_valid(e):
			continue
		if not bool(e.get("alive")):
			continue
		var d: float = absf(float(e.position.x) - float(p.position.x))
		if d < fallback_d:
			fallback = e
			fallback_d = d
		var spawning: bool = float(e.get("spawn_timer")) > 0.0 or str(e.get("state")) == "spawn"
		if spawning:
			continue
		if d < best_d:
			best = e
			best_d = d
	if best != null:
		return best
	return fallback


func _explore_if_needed(p) -> void:
	if stage == null or str(stage.get("mode")) != "story":
		return
	if bool(stage.get("finished")) or p == null or bool(p.get("is_dead")):
		return
	if bool(stage.get("encounter_active")):
		return
	var total_enc: int = 0
	var info: Dictionary = GameData.stage(int(stage.get("chapter")), int(stage.get("stage_index")))
	if info.has("encounters") and info["encounters"] is Array:
		total_enc = (info["encounters"] as Array).size()
	if int(stage.get("encounter_index")) < total_enc:
		_set_move_dir(1)


# ===========================================================================
# Threat collection (read-only state inspection)
# ===========================================================================

func _collect_threats(p, now: float) -> Array:
	var out: Array = []
	var enemies: Array = stage.get_enemies()
	var is_dashing: bool = str(p.get_state_name()) == "dash"
	var p_half: float = 7.0 if is_dashing else 12.0
	var px_lo: float = float(p.position.x) - p_half
	var px_hi: float = float(p.position.x) + p_half
	for e in enemies:
		if e == null or not is_instance_valid(e):
			continue
		if bool(e.get("passive")):
			continue
		if float(e.get("spawn_timer")) > 0.0:
			continue
		if bool(e.get("is_boss")):
			_collect_boss_threat(e, p, px_lo, px_hi, out)
		else:
			_collect_enemy_threat(e, p, px_lo, px_hi, out)
	_collect_projectile_threats(p, out)
	_collect_zone_threats(p, out)
	return out


func _collect_enemy_threat(e, p, px_lo: float, px_hi: float, out: Array) -> void:
	var eid: int = e.get_instance_id()
	var act_id: String = str(e.get("_act_id"))
	var phase: String = str(e.get("_act_phase"))
	var prev_phase: String = str(_act_prev_phase.get(eid, ""))
	var prev_sig: String = str(_act_sig.get(eid, ""))
	var serial: int = int(_act_serial.get(eid, 0))
	if act_id == "" or not (phase in ["windup", "active", "recover"]):
		_act_prev_phase[eid] = ""
		return
	if phase == "windup":
		if prev_phase != "windup" or prev_sig != act_id:
			serial += 1
			_act_serial[eid] = serial
		_act_sig[eid] = act_id
	elif phase == "active":
		if (prev_phase != "windup" and prev_phase != "active") or (prev_sig != "" and prev_sig != act_id):
			serial += 1
			_act_serial[eid] = serial
		_act_sig[eid] = act_id
	_act_prev_phase[eid] = phase
	if phase != "windup":
		return
	if not (act_id in ENEMY_MELEE_ACTIONS):
		return
	var act_raw = e.get("_act")
	if not (act_raw is Dictionary) or (act_raw as Dictionary).is_empty():
		return
	var act: Dictionary = act_raw
	if bool(act.get("cast", false)):
		return
	var windup: float = float(act.get("windup", 0.4))
	var act_t: float = float(e.get("_act_t"))
	var rem: float = maxf(0.0, windup - act_t)
	var facing: int = int(e.get("facing"))
	var ex: float = float(e.position.x)
	var lo: float = 0.0
	var hi: float = 0.0
	var overlaps: bool = false
	if act_id in ["thrust", "poke1", "poke2", "slash", "smash", "sweep"]:
		var reach: float = float(act.get("reach", 64.0))
		var back: float = float(act.get("back", 10.0))
		if facing >= 0:
			lo = ex - back
			hi = ex + reach
		else:
			lo = ex - reach
			hi = ex + back
		overlaps = hi >= px_lo and lo <= px_hi
	elif act_id in ["lunge", "dash_slash", "belly"]:
		var dash: float = float(act.get("dash", 0.0))
		var start_x: float = float(e.get("position").x)
		var raw_start = e.get("_act_start_x")
		if raw_start != null and absf(float(raw_start)) > 0.01:
			start_x = float(raw_start)
		var end_x: float = start_x + float(facing) * dash
		var half_w: float = float(act.get("hit_w", 18.0))
		var reach2: float = float(act.get("reach", 12.0))
		lo = minf(start_x, end_x) - half_w - reach2
		hi = maxf(start_x, end_x) + half_w + reach2
		overlaps = hi >= px_lo and lo <= px_hi
	if not overlaps:
		return
	out.append({
		"key": "e:%d:%d" % [eid, serial],
		"kind": "melee",
		"node": e,
		"enemy": e,
		"parryable": bool(act.get("parryable", true)),
		"remaining": rem,
		"action": act_id,
		"heavy": bool(act.get("heavy", false)),
		"source": "enemy_melee",
	})


func _collect_boss_threat(b, p, px_lo: float, px_hi: float, out: Array) -> void:
	var eid: int = b.get_instance_id()
	var phase: String = str(b.get("_pat_phase"))
	var pat_raw = b.get("_pat")
	if not (pat_raw is Dictionary) or (pat_raw as Dictionary).is_empty() or not (phase in ["windup", "active"]):
		_boss_prev_phase[eid] = phase
		return
	var step_raw = b.call("_cur_step")
	if not (step_raw is Dictionary) or (step_raw as Dictionary).is_empty():
		return
	var step: Dictionary = step_raw
	var action: String = str(step.get("action", "swing"))
	var step_idx: int = int(b.get("_pat_step"))
	var sig: String = "%s#%d" % [action, step_idx]
	var prev_phase: String = str(_boss_prev_phase.get(eid, ""))
	var prev_sig: String = str(_boss_sig.get(eid, ""))
	var serial: int = int(_boss_serial.get(eid, 0))
	if phase == "windup":
		if prev_phase != "windup" or prev_sig != sig:
			serial += 1
			_boss_serial[eid] = serial
		_boss_sig[eid] = sig
	elif phase == "active":
		if (prev_phase != "windup" and prev_phase != "active") or (prev_sig != "" and prev_sig != sig):
			serial += 1
			_boss_serial[eid] = serial
		_boss_sig[eid] = sig
	_boss_prev_phase[eid] = phase
	if not (action in BOSS_MELEE_ACTIONS):
		return
	var sc: float = 1.0
	var scales = b.get("phase_speed_scales")
	if scales is Array and not (scales as Array).is_empty():
		sc = float((scales as Array)[clampi(int(b.get("phase")) - 1, 0, (scales as Array).size() - 1)])
	var windup: float = maxf(0.22, float(step.get("windup", 0.4)) * sc)
	var active: float = float(step.get("active", 0.1)) * sc
	var pat_t: float = float(b.get("_pat_t"))
	var rem: float = 0.0
	if phase == "windup":
		rem = maxf(0.0, windup - pat_t)
	else:
		if action == "leap":
			if pat_t > 0.35 * active + 0.04:
				return
			rem = maxf(0.0, 0.35 * active - pat_t)
		else:
			return
	var facing: int = int(b.get("facing"))
	var bx: float = float(b.position.x)
	var start_raw = b.get("_step_start_x")
	var start_x: float = bx
	if start_raw != null and absf(float(start_raw)) > 0.01:
		start_x = float(start_raw)
	var lo: float = 0.0
	var hi: float = 0.0
	var overlaps: bool = false
	if action == "swing" or action == "shockwave_swing":
		var reach: float = float(step.get("reach", 100.0))
		var back: float = float(step.get("back", 14.0))
		if facing >= 0:
			lo = bx - back
			hi = bx + reach
		else:
			lo = bx - reach
			hi = bx + back
		overlaps = hi >= px_lo and lo <= px_hi
	elif action == "spin":
		var reach_s: float = float(step.get("reach", 100.0))
		var target_raw = b.get("_step_target_x")
		var target_x: float = float(target_raw) if target_raw != null else bx
		lo = minf(start_x, target_x) - reach_s
		hi = maxf(start_x, target_x) + reach_s + 14.0
		overlaps = hi >= px_lo and lo <= px_hi
	elif action in ["dash", "charge_dash", "teleport_dash", "leap"]:
		var dist: float = float(step.get("dist", 200.0))
		var end_x: float = start_x + float(facing) * dist
		var half_w: float = float(step.get("half_w", 34.0)) if action != "leap" else 0.0
		var reach3: float = float(step.get("reach", 10.0)) if action != "leap" else float(step.get("reach", 74.0))
		var back3: float = 14.0
		if action == "leap":
			lo = minf(start_x, end_x) - reach3 - back3
			hi = maxf(start_x, end_x) + reach3 + back3
		else:
			lo = minf(start_x, end_x) - half_w - reach3
			hi = maxf(start_x, end_x) + half_w + reach3
		overlaps = hi >= px_lo and lo <= px_hi
	if not overlaps:
		return
	out.append({
		"key": "b:%d:%d" % [eid, serial],
		"kind": "melee",
		"node": b,
		"enemy": b,
		"parryable": bool(step.get("parryable", true)),
		"remaining": rem,
		"action": action,
		"heavy": bool(step.get("heavy", false)),
		"source": "boss_melee",
	})


func _collect_projectile_threats(p, out: Array) -> void:
	var plist = stage.get("projectiles")
	if not (plist is Array):
		return
	var p_center: Vector2 = Vector2(float(p.position.x), float(p.position.y) - 27.0)
	for pr in plist:
		if pr == null or not is_instance_valid(pr):
			continue
		if bool(pr.get("dead")) or bool(pr.get("from_player")):
			continue
		var pos_raw = pr.get("position")
		if not (pos_raw is Vector2):
			continue
		var pos: Vector2 = pos_raw
		var vel_raw = pr.get("velocity")
		if not (vel_raw is Vector2):
			continue
		var vel: Vector2 = vel_raw
		var sp: float = vel.length()
		if sp < 1.0:
			continue
		var rad: float = float(pr.get("radius"))
		var dirv: Vector2 = vel / sp
		var to: Vector2 = p_center - pos
		var forward: float = to.dot(dirv)
		if forward < -rad - 14.0:
			continue
		var closest: Vector2 = pos + dirv * maxf(forward, 0.0)
		var miss: float = closest.distance_to(p_center)
		var hit_r: float = rad + 15.0
		if miss > hit_r:
			continue
		var gap: float = forward - rad - 8.0
		var rem: float = 0.0
		if forward > 0.0:
			rem = maxf(0.0, gap / sp)
		if rem > 1.25:
			continue
		out.append({
			"key": "p:%d" % pr.get_instance_id(),
			"kind": "projectile",
			"node": pr,
			"parryable": bool(pr.get("parryable")),
			"remaining": rem,
			"source": "projectile",
		})


func _collect_zone_threats(p, out: Array) -> void:
	var zlist = stage.get("zones")
	if not (zlist is Array):
		return
	for z in zlist:
		if z == null or not is_instance_valid(z):
			continue
		if not z.has_method("is_telegraph") or not bool(z.call("is_telegraph")):
			continue
		var pos_raw = z.get("position")
		if not (pos_raw is Vector2):
			continue
		var pos: Vector2 = pos_raw
		var radius: float = float(z.get("radius"))
		if absf(float(p.position.x) - pos.x) > radius + 12.0:
			continue
		var delay: float = float(z.get("delay"))
		var zt: float = float(z.get("_t"))
		var rem: float = maxf(0.0, delay - zt)
		out.append({
			"key": "z:%d" % z.get_instance_id(),
			"kind": "zone",
			"node": z,
			"parryable": false,
			"remaining": rem,
			"zone_x": pos.x,
			"radius": radius,
			"source": "zone",
		})


# ===========================================================================
# Threat response
# ===========================================================================

func _player_parry_window(p) -> float:
	var st = p.get("stance")
	var w: float = 0.16
	if st is Dictionary:
		w = float((st as Dictionary).get("parry_window", 0.16))
	return w + 0.015 * float(Game.upgrade_level("parry"))


func _player_dash_iframes(p) -> float:
	var st = p.get("stance")
	var bonus: float = 0.0
	if st is Dictionary:
		bonus = float((st as Dictionary).get("dash_iframe_bonus", 0.0))
	return float(p.get("base_iframes")) + bonus + float(p.get("iframe_per_level")) * float(Game.upgrade_level("dash"))


func _can_parry_now(p) -> bool:
	var s: String = str(p.get_state_name())
	if s in ["hurt", "dead", "ultimate", "dash", "parry", "heal"]:
		return false
	if float(p.get("parry_cooldown_left")) > 0.0:
		return false
	return true


func _can_dash_now(p) -> bool:
	var s: String = str(p.get_state_name())
	if s in ["hurt", "dead", "ultimate", "dash", "heal"]:
		return false
	if float(p.get("dash_cooldown_left")) > 0.0:
		return false
	if not bool(p.get("on_ground")) and bool(p.get("_air_dash_used")):
		return false
	return true


func _make_event(t: Dictionary, now: float) -> Dictionary:
	var reaction: float = rng.randf_range(float(profile.reaction_min), float(profile.reaction_max))
	var parryable: bool = bool(t.get("parryable", true))
	var will_parry: bool = parryable and rng.randf() < float(profile.parry_rate)
	var will_dodge: bool = rng.randf() < float(profile.dodge_rate)
	stats["events_created"] = int(stats["events_created"]) + 1
	if will_parry:
		stats["events_parry_intent"] = int(stats["events_parry_intent"]) + 1
	if will_dodge:
		stats["events_dodge_intent"] = int(stats["events_dodge_intent"]) + 1
	return {
		"first_seen": now,
		"reaction": reaction,
		"will_parry": will_parry,
		"will_dodge": will_dodge,
		"pressed": false,
		"kind": str(t.get("kind", "")),
		"last_seen_tick": tick,
	}


func _process_threats(threats: Array, p, now: float) -> Dictionary:
	if threats.is_empty():
		return {}
	var parry_window: float = _player_parry_window(p)
	var parry_threshold: float = maxf(0.045, parry_window - 2.5 * DT)
	var iframe: float = _player_dash_iframes(p)
	var dash_threshold: float = clampf(iframe - 3.0 * DT, 0.05, 0.15)
	var zone_threshold: float = 0.10
	var can_parry_now: bool = _can_parry_now(p)
	var can_dash_now: bool = _can_dash_now(p)
	var parry_candidate: Dictionary = {}
	var dash_candidate: Dictionary = {}

	for t in threats:
		var key: String = str(t.get("key", ""))
		if key == "":
			continue
		var ev = _events.get(key, null)
		if ev == null:
			ev = _make_event(t, now)
			_events[key] = ev
		ev["last_seen_tick"] = tick
		if bool(ev.get("pressed", false)):
			continue
		if now < float(ev.get("first_seen", 0.0)) + float(ev.get("reaction", 0.0)):
			continue
		var ekind: String = str(ev.get("kind", ""))
		var rem: float = float(t.get("remaining", 0.0))
		var will_parry: bool = bool(ev.get("will_parry", false))
		var will_dodge: bool = bool(ev.get("will_dodge", false))
		var parryable: bool = bool(t.get("parryable", true))

		if ekind == "zone":
			if will_dodge and rem <= zone_threshold:
				if dash_candidate.is_empty() or rem < float((dash_candidate["t"] as Dictionary).get("remaining", 9.0)):
					dash_candidate = {"t": t, "ev": ev}
			continue

		if will_parry and parryable:
			if can_parry_now:
				if rem <= parry_threshold:
					if parry_candidate.is_empty() or rem < float((parry_candidate["t"] as Dictionary).get("remaining", 9.0)):
						parry_candidate = {"t": t, "ev": ev}
					# Dash fallback if the parry press cannot be issued this frame.
					if will_dodge and can_dash_now and rem <= dash_threshold:
						if dash_candidate.is_empty() or rem < float((dash_candidate["t"] as Dictionary).get("remaining", 9.0)):
							dash_candidate = {"t": t, "ev": ev}
				# else: wait for the parry window to arrive
			else:
				# Parry on cooldown / locked state: dodge instead if intended.
				if will_dodge and can_dash_now and rem <= dash_threshold:
					if dash_candidate.is_empty() or rem < float((dash_candidate["t"] as Dictionary).get("remaining", 9.0)):
						dash_candidate = {"t": t, "ev": ev}
			continue

		if will_dodge and can_dash_now and rem <= dash_threshold:
			if dash_candidate.is_empty() or rem < float((dash_candidate["t"] as Dictionary).get("remaining", 9.0)):
				dash_candidate = {"t": t, "ev": ev}

	if not parry_candidate.is_empty():
		if _tap("parry"):
			var pev = parry_candidate["ev"]
			pev["pressed"] = true
			stats["parry_inputs"] = int(stats["parry_inputs"]) + 1
			return {"action": "parry", "threat": parry_candidate["t"]}

	if not dash_candidate.is_empty():
		var dt_t: Dictionary = dash_candidate["t"]
		var dir: int = _dash_dir_for(dt_t, p)
		_set_move_dir(dir)
		if _tap("dash"):
			var dev = dash_candidate["ev"]
			dev["pressed"] = true
			stats["dash_inputs"] = int(stats["dash_inputs"]) + 1
			return {"action": "dash", "threat": dt_t, "dir": dir}
	return {}


func _dash_dir_for(t: Dictionary, p) -> int:
	var bounds: Vector2 = stage.get_player_bounds()
	var x: float = float(p.position.x)
	var dir: int = 1
	var kind: String = str(t.get("kind", ""))
	if kind == "melee":
		var ex: float = float(t["node"].position.x)
		dir = 1 if ex >= x else -1
	elif kind == "projectile":
		var vel_raw = t["node"].get("velocity")
		var vx: float = 0.0
		if vel_raw is Vector2:
			vx = (vel_raw as Vector2).x
		if absf(vx) > 1.0:
			# Dash through the projectile to guarantee i-frame overlap (perfect dodge).
			dir = -1 if vx >= 0.0 else 1
		else:
			dir = -1 if int(p.facing) >= 0 else 1
	elif kind == "zone":
		var zx: float = float(t.get("zone_x", x))
		if absf(x - zx) >= 4.0:
			dir = 1 if x >= zx else -1
		else:
			dir = 1 if (bounds.y - x) >= (x - bounds.x) else -1
	# Do not dash into the arena wall if the opposite direction has room.
	if dir > 0 and x + 30.0 > bounds.y and x - 30.0 >= bounds.x:
		dir = -1
	elif dir < 0 and x - 30.0 < bounds.x and x + 30.0 <= bounds.y:
		dir = 1
	return dir


func _zone_evade_dir(p, now: float) -> int:
	if not bool(profile.zone_runout):
		return 0
	# 1) Linger zone under the player: run out regardless of dash state.
	var zlist = stage.get("zones")
	if zlist is Array:
		for z in zlist:
			if z == null or not is_instance_valid(z):
				continue
			var phase_raw = z.get("_phase")
			var phase: int = int(phase_raw) if phase_raw != null else -1
			if phase != 1:
				continue
			var pos_raw = z.get("position")
			if not (pos_raw is Vector2):
				continue
			var zx: float = (pos_raw as Vector2).x
			var radius: float = float(z.get("radius"))
			var x: float = float(p.position.x)
			if absf(x - zx) <= radius + 24.0:
				if absf(x - zx) < 2.0:
					var bounds: Vector2 = stage.get_player_bounds()
					return 1 if (bounds.y - x) >= (x - bounds.x) else -1
				return 1 if x > zx else -1
	# 2) Telegraph zone and the dash cannot be ready in time: run out early.
	for key in _events.keys():
		var ev = _events[key]
		if str(ev.get("kind", "")) != "zone":
			continue
		if not bool(ev.get("will_dodge", false)) or bool(ev.get("pressed", false)):
			continue
		if tick - int(ev.get("last_seen_tick", -9999)) > 2:
			continue
		# Find the matching live zone threat by reconstructing from stage list.
		var zid: int = int(str(key).trim_prefix("z:"))
		var znode = instance_from_id(zid)
		if znode == null or not is_instance_valid(znode):
			continue
		if not znode.has_method("is_telegraph") or not bool(znode.call("is_telegraph")):
			continue
		var pos_raw2 = znode.get("position")
		if not (pos_raw2 is Vector2):
			continue
		var zx2: float = (pos_raw2 as Vector2).x
		var radius2: float = float(znode.get("radius"))
		var x2: float = float(p.position.x)
		if absf(x2 - zx2) > radius2 + 12.0:
			continue
		var rem: float = maxf(0.0, float(znode.get("delay")) - float(znode.get("_t")))
		var cd: float = float(p.get("dash_cooldown_left"))
		if rem <= 0.65 and cd > rem - 0.08:
			if absf(x2 - zx2) < 2.0:
				var bounds2: Vector2 = stage.get_player_bounds()
				return 1 if (bounds2.y - x2) >= (x2 - bounds2.x) else -1
			return 1 if x2 > zx2 else -1
	return 0


func _prune_events() -> void:
	for key in _events.keys():
		var ev = _events[key]
		if tick - int(ev.get("last_seen_tick", -9999)) > 100:
			_events.erase(key)


# ===========================================================================
# Heal safety
# ===========================================================================

func _heal_safe(p, threats: Array, enemies: Array) -> bool:
	var heal_time: float = float(p.get("heal_time"))
	if not bool(profile.heal_strict):
		# Novice: late, rushed heals - only avoids hits that are already imminent.
		for t in threats:
			var k: String = str(t.get("kind", ""))
			var rem: float = float(t.get("remaining", 0.0))
			if k == "melee" and rem <= 0.28:
				return false
			if k == "zone" and rem <= 0.50:
				return false
			if k == "projectile" and rem <= 0.18:
				return false
		return true
	# Standard / Expert: safe window long enough to finish the 0.6 s heal.
	for t in threats:
		var rem2: float = float(t.get("remaining", 0.0))
		if rem2 <= heal_time + 0.10:
			return false
	var zlist = stage.get("zones")
	if zlist is Array:
		for z in zlist:
			if z == null or not is_instance_valid(z):
				continue
			var zph_raw = z.get("_phase")
			var zph: int = int(zph_raw) if zph_raw != null else -1
			if zph == 1:
				var zpos_raw = z.get("position")
				if zpos_raw is Vector2 and absf(float(p.position.x) - (zpos_raw as Vector2).x) <= float(z.get("radius")) + 24.0:
					return false
	for e in enemies:
		if e == null or not is_instance_valid(e):
			continue
		if not bool(e.get("alive")):
			continue
		if not _enemy_safe_during_heal(e, p):
			return false
	return true


func _enemy_safe_during_heal(e, p) -> bool:
	var st: String = str(e.get("state"))
	var dist: float = absf(float(p.position.x) - float(e.position.x))
	if bool(e.get("is_boss")):
		if st in ["spawn", "phase", "recover", "stagger", "death"]:
			return true
		if st == "idle" or st == "walk":
			return dist >= 280.0
		return false
	# Normal enemies.
	if st in ["spawn", "death", "recover"]:
		return true
	if st == "stagger" or st == "hurt":
		var rem: float = float(e.get("_state_dur")) - float(e.get("_state_t"))
		return rem >= 0.32
	if st == "idle" or st == "walk":
		return dist >= 215.0
	return false


func _track_heal_result(p) -> void:
	# Count heal charges actually spent (server-side effect of our input).
	var charges: int = int(p.heal_charges)
	var last: int = int(stats.get("_last_charges", -1))
	if last < 0:
		stats["_last_charges"] = charges
	elif charges < last:
		stats["heal_charge_spent"] = int(stats["heal_charge_spent"]) + (last - charges)
	stats["_last_charges"] = charges


# ===========================================================================
# Combat choices
# ===========================================================================

func _target_broken_or_staggered(e) -> bool:
	if e == null or not is_instance_valid(e):
		return false
	var st: String = str(e.get("state"))
	if bool(e.get("is_boss")):
		return bool(e.get("broken")) or st == "stagger"
	return st == "stagger"


func _wants_counter_heavy(p, target) -> bool:
	if not bool(profile.counter_heavy):
		return false
	if float(p.get("counter_buff")) > 0.12 or float(p.get("perfect_dodge_buff")) > 0.12:
		return true
	return _target_broken_or_staggered(target)


# ===========================================================================
# Progress / stuck tracking
# ===========================================================================

func _update_progress(p, enemies: Array, target, now: float) -> void:
	var sig: String = ""
	var hp_sum: float = 0.0
	for e in enemies:
		if e == null or not is_instance_valid(e):
			continue
		sig += "%d," % e.get_instance_id()
		hp_sum += float(e.get("hp"))
	var wave: int = int(stage.get("wave_current"))
	var eidx: int = int(stage.get("encounter_index"))
	var eact: bool = bool(stage.get("encounter_active"))
	var changed: bool = sig != _progress_enemy_sig \
		or hp_sum < _progress_hp_sum - 0.01 \
		or wave != _progress_wave \
		or eidx != _progress_enc_index \
		or eact != _progress_enc_active
	if changed:
		_progress_enemy_sig = sig
		_progress_hp_sum = hp_sum
		_progress_wave = wave
		_progress_enc_index = eidx
		_progress_enc_active = eact
		_last_progress_t = now

	if not enemies.is_empty() and target != null and not bool(p.get("is_dead")):
		var dist: float = absf(float(target.position.x) - float(p.position.x))
		var st: String = str(p.get_state_name())
		var neutral_move: bool = st in ["idle", "run"]
		if dist > 110.0 and _move_dir != 0 and neutral_move:
			if absf(float(p.position.x) - _last_approach_x) > 4.0:
				_last_approach_x = float(p.position.x)
				_last_approach_t = now
			elif now - _last_approach_t > 3.0:
				_record_stuck("combat_approach_stalled", now, p, target)
				_last_approach_t = now
		else:
			_last_approach_x = float(p.position.x)
			_last_approach_t = now
		if now - _last_progress_t > 14.0:
			_record_stuck("combat_no_progress", now, p, target)
			_last_progress_t = now
	else:
		_last_approach_x = float(p.position.x)
		_last_approach_t = now

	# Story exploration stall: holding right toward the next trigger without moving.
	var exploring: bool = str(stage.get("mode")) == "story" and enemies.is_empty() \
		and not bool(stage.get("encounter_active")) and not bool(stage.get("finished")) \
		and not bool(p.get("is_dead"))
	if exploring:
		var total_enc: int = 0
		var info: Dictionary = GameData.stage(int(stage.get("chapter")), int(stage.get("stage_index")))
		if info.has("encounters") and info["encounters"] is Array:
			total_enc = (info["encounters"] as Array).size()
		if int(stage.get("encounter_index")) < total_enc and _move_dir == 1:
			if absf(float(p.position.x) - _last_explore_x) > 2.0:
				_last_explore_x = float(p.position.x)
				_last_explore_t = now
			elif now - _last_explore_t > 4.0:
				_record_stuck("exploration_stalled", now, p, null)
				_last_explore_t = now
		else:
			_last_explore_x = float(p.position.x)
			_last_explore_t = now
	else:
		_last_explore_x = float(p.position.x)
		_last_explore_t = now


func _record_stuck(kind: String, now: float, p, target) -> void:
	var last: float = float(_stuck_last_t.get(kind, -999.0))
	if now - last < 3.0:
		return
	_stuck_last_t[kind] = now
	var arr = stats["stuck_events"]
	if not (arr is Array):
		arr = []
		stats["stuck_events"] = arr
	if (arr as Array).size() < 20:
		(arr as Array).append({
			"kind": kind,
			"time": snappedf(now, 0.01),
			"player_x": snappedf(float(p.position.x), 0.1),
			"player_state": str(p.get_state_name()),
			"target_type": str(target.get("archetype")) if target != null and is_instance_valid(target) else "",
			"target_x": snappedf(float(target.position.x), 0.1) if target != null and is_instance_valid(target) else 0.0,
			"wave": int(stage.get("wave_current")),
			"encounter_index": int(stage.get("encounter_index")),
		})


# ===========================================================================
# Introspection for runner
# ===========================================================================

func get_stats() -> Dictionary:
	var out: Dictionary = {}
	for k in stats.keys():
		if str(k).begins_with("_"):
			continue
		out[k] = stats[k]
	return out


func get_event_count() -> int:
	return _events.size()
