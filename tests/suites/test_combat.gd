extends RefCounted
## Suite 4: Combat integration with the real Stage scene + physics frames.
## Covers scene/physics structure, @export tuning, light combo via Area2D,
## parry, perfect dodge, heal (F-H2), hitstop time_scale restore, FX single
## ownership, enemy death flow and a natural enemy attack (hit + dash avoid).
## Covers CONTRACT_V2 §3–§6 and V1 §6.

class ParryStub extends Node2D:
	var parried_count: int = 0
	var last_by = null

	func on_parried(by = null) -> void:
		parried_count += 1
		last_by = by


func run(t) -> void:
	t.begin_suite("combat")
	await _test_structure_and_tuning(t)
	await _test_light_combo_and_fx(t)
	await _test_parry(t)
	await _test_perfect_dodge(t)
	await _test_heal(t)
	await _test_hitstop(t)
	await _test_enemy_death_and_fx_ownership(t)
	await _test_natural_enemy_attack(t)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

func _open_stage(t, mode: String = "story", chapter: int = 0, s_idx: int = 0, difficulty: int = 0, endless_wave: int = 1):
	var st = t.make_stage(mode, chapter, s_idx, difficulty, endless_wave)
	await t.physics_frames(3)
	return st


func _close_stage(t, st) -> void:
	t.release_all_actions()
	Engine.time_scale = 1.0
	if st != null and is_instance_valid(st):
		st.queue_free()
	await t.tree.process_frame
	await t.tree.process_frame
	Engine.time_scale = 1.0
	t.tree.paused = false


func _count_exports(obj) -> int:
	var n := 0
	for p in obj.get_property_list():
		var usage: int = int(p.get("usage", 0))
		if (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0 and (usage & PROPERTY_USAGE_EDITOR) != 0:
			n += 1
	return n


func _has_prop(obj, prop_name: String) -> bool:
	for p in obj.get_property_list():
		if str(p.get("name", "")) == prop_name:
			return true
	return false


func _wait_scale(t, target: float, max_frames: int) -> int:
	return await t.wait_until(func() -> bool: return is_equal_approx(Engine.time_scale, target), max_frames)


# ---------------------------------------------------------------------------
# 1. Structure, scene types, physics bodies, @export tuning
# ---------------------------------------------------------------------------

func _test_structure_and_tuning(t) -> void:
	# --- standalone scene root types ---
	var scene_expect := [
		["res://scenes/player.tscn", "CharacterBody2D", "Player"],
		["res://scenes/enemies/enemy.tscn", "CharacterBody2D", "Enemy"],
		["res://scenes/enemies/boss.tscn", "CharacterBody2D", "Boss"],
		["res://scenes/enemies/projectile.tscn", "Area2D", "Projectile"],
		["res://scenes/enemies/zone.tscn", "Area2D", "Zone"],
		["res://scenes/stage.tscn", "Node2D", "Stage"],
		["res://scenes/ui/hud.tscn", "CanvasLayer", "HUD"],
		["res://scenes/main.tscn", "Node", "GameRoot"],
	]
	for item in scene_expect:
		var path: String = item[0]
		if not ResourceLoader.exists(path):
			t.fail("scene.%s_exists" % path.get_file(), "missing %s" % path)
			continue
		var res = load(path)
		if not (res is PackedScene):
			t.fail("scene.%s_is_packed_scene" % path.get_file(), "not a PackedScene")
			continue
		var inst = (res as PackedScene).instantiate()
		var ok: bool = inst != null and inst.get_class() == str(item[1]) and str(inst.name) == str(item[2])
		t.check(ok, "scene.%s_root_%s_%s" % [path.get_file().get_basename(), str(item[1]), str(item[2])], "got %s named %s" % [inst.get_class() if inst != null else "null", str(inst.name) if inst != null else ""])
		if inst != null:
			inst.free()

	# --- real story stage ---
	var st = await _open_stage(t)
	var p = st.player
	t.check(st is Stage and st is Node2D, "combat.stage_is_Node2D")
	t.check(st.mode == "story" and st.chapter == 0 and st.stage_index == 0 and st.difficulty == 0, "combat.stage_fields_assigned")
	# floor physics body (layer 2 world, top surface y=0)
	var floor_body = st.get_node_or_null("Floor")
	t.check(floor_body is StaticBody2D, "combat.floor_StaticBody2D_exists", "got %s" % str(floor_body))
	if floor_body is StaticBody2D:
		t.eq((floor_body as StaticBody2D).collision_layer, 2, "combat.floor_layer_2_world")
		t.eq((floor_body as StaticBody2D).collision_mask, 0, "combat.floor_mask_0")
		var fshape: CollisionShape2D = null
		for c in floor_body.get_children():
			if c is CollisionShape2D:
				fshape = c
				break
		t.check(fshape != null and fshape.shape is RectangleShape2D, "combat.floor_has_rect_shape")
		if fshape != null and fshape.shape is RectangleShape2D:
			var rs := (fshape.shape as RectangleShape2D).size
			t.check(rs == Vector2(2400.0 + 800.0, 120.0), "combat.floor_size_width+800_x_120", "size=%s" % str(rs))
			t.check(fshape.position == Vector2(1200.0, 60.0), "combat.floor_shape_centre_y60", "pos=%s" % str(fshape.position))
	# player body / floor contact
	t.check(p is Player and p is CharacterBody2D, "combat.player_is_CharacterBody2D")
	t.eq(p.collision_layer, 1, "combat.player_layer_1")
	t.eq(p.collision_mask, 2, "combat.player_mask_2_world_only")
	t.check(p.is_on_floor(), "combat.player_on_floor_after_physics_frames", "is_on_floor=%s pos=%s" % [str(p.is_on_floor()), str(p.position)])
	t.approx(p.position.y, 0.0, 0.01, "combat.player_feet_at_y0")
	t.approx(p.position.x, 110.0, 0.01, "combat.story_player_start_x_110")
	# player child areas
	var hurtbox = p.get_node_or_null("Hurtbox")
	t.check(hurtbox is Area2D, "combat.player_hurtbox_Area2D")
	if hurtbox is Area2D:
		var hb: Area2D = hurtbox
		t.check(hb.collision_layer == 16 and hb.collision_mask == 0 and hb.monitoring == false and hb.monitorable == true, "combat.player_hurtbox_layer5_monitorable_only", "layer=%d mask=%d mon=%s monable=%s" % [hb.collision_layer, hb.collision_mask, str(hb.monitoring), str(hb.monitorable)])
		t.check(hb.get_meta("player", null) == p, "combat.player_hurtbox_meta_player")
	var atk_area = p.get_node_or_null("AttackArea")
	t.check(atk_area is Area2D, "combat.player_attack_area_Area2D")
	if atk_area is Area2D:
		var aa: Area2D = atk_area
		t.check(aa.collision_layer == 0 and aa.collision_mask == 8 and aa.monitoring == true and aa.monitorable == false, "combat.player_attack_area_mask_enemy_hurtbox", "layer=%d mask=%d mon=%s monable=%s" % [aa.collision_layer, aa.collision_mask, str(aa.monitoring), str(aa.monitorable)])

	# --- Player.State enum names ---
	var state_keys: Array = []
	for k in Player.State.keys():
		state_keys.append(str(k))
	t.eq(state_keys, ["IDLE", "RUN", "AIR", "LIGHT1", "LIGHT2", "LIGHT3", "HEAVY", "DASH", "PARRY", "HURT", "HEAL", "ULTIMATE", "DEAD"], "combat.player_state_enum_exact")
	t.eq(p.get_state_name(), "idle", "combat.player_get_state_name_idle")
	var map_bad: Array = []
	for v in Player.State.values():
		var want: String = str(Player.State.keys()[int(v)]).to_lower()
		if p._state_key(int(v)) != want:
			map_bad.append("%d" % int(v))
	t.check(map_bad.is_empty(), "combat.player_state_names_lowercase", str(map_bad))
	# HUD does not rely on state being a String: sanity (player.state is int, not String)
	t.check(typeof(p.state) == TYPE_INT, "combat.player_state_is_enum_int", "typeof state = %d" % typeof(p.state))

	# --- @export tuning (CONTRACT_V2 §4) ---
	var ex_player := _count_exports(p)
	var probe_enemy = Enemy.new()
	var ex_enemy := _count_exports(probe_enemy)
	probe_enemy.free()
	var probe_boss = Boss.new()
	var ex_boss := _count_exports(probe_boss)
	probe_boss.free()
	var probe_fx = FXLayer.new()
	var ex_fx := _count_exports(probe_fx)
	probe_fx.free()
	var ex_stage := _count_exports(st)
	var ex_total: int = ex_player + ex_enemy + ex_boss + ex_fx + ex_stage
	t.check(ex_total >= 15, "tuning.export_count_total_ge_15", "player=%d enemy=%d boss=%d fx=%d stage=%d total=%d" % [ex_player, ex_enemy, ex_boss, ex_fx, ex_stage, ex_total])
	t.check(ex_player >= 20 and ex_enemy >= 8 and ex_boss >= 3 and ex_fx >= 4 and ex_stage >= 8, "tuning.export_counts_per_script", "player=%d enemy=%d boss=%d fx=%d stage=%d" % [ex_player, ex_enemy, ex_boss, ex_fx, ex_stage])
	var missing_props: Array = []
	for prop in ["run_speed", "jump_velocity", "gravity", "dash_speed", "dash_duration", "base_iframes", "parry_total", "counter_window", "parry_resolve", "heal_time", "heal_commit_time", "heal_amount", "post_hit_invuln", "ultimate_cost", "ultimate_damage", "light_swings", "heavy_swing", "perfect_dodge_resolve", "perfect_dodge_buff_mult"]:
		if not _has_prop(p, prop):
			missing_props.append("player." + prop)
	for prop2 in ["hitstop_slow_scale", "max_shake", "camera_smooth", "camera_y", "wave_gap", "endless_hp_growth", "endless_damage_growth", "endless_speed_growth", "endless_speed_cap"]:
		if not _has_prop(st, prop2):
			missing_props.append("stage." + prop2)
	for prop3 in ["flash_duration", "max_particles_per_burst", "max_effects", "max_particles"]:
		if not _has_prop(st.fx, prop3):
			missing_props.append("fx." + prop3)
	t.check(missing_props.is_empty(), "tuning.key_value_exports_exist", str(missing_props))

	t.approx(float(p.run_speed), 235.0, 0.001, "tuning.player_run_speed_235")
	t.approx(float(p.jump_velocity), -520.0, 0.001, "tuning.player_jump_velocity_-520")
	t.approx(float(p.gravity), 1500.0, 0.001, "tuning.player_gravity_1500")
	t.approx(float(p.dash_speed), 560.0, 0.001, "tuning.player_dash_speed_560")
	t.approx(float(p.dash_duration), 0.17, 0.001, "tuning.player_dash_duration_0.17")
	t.approx(float(p.base_iframes), 0.22, 0.001, "tuning.player_base_iframes_0.22")
	t.approx(float(p.parry_total), 0.34, 0.001, "tuning.player_parry_total_0.34")
	t.approx(float(p.counter_window), 1.4, 0.001, "tuning.player_counter_window_1.4")
	t.approx(float(p.parry_resolve), 12.0, 0.001, "tuning.player_parry_resolve_12")
	t.approx(float(p.heal_time), 0.6, 0.001, "tuning.player_heal_time_0.6")
	t.approx(float(p.heal_commit_time), 0.30, 0.001, "tuning.player_heal_commit_time_0.30")
	t.approx(float(p.heal_amount), 45.0, 0.001, "tuning.player_heal_amount_45")
	t.approx(float(p.post_hit_invuln), 0.55, 0.001, "tuning.player_post_hit_invuln_0.55")
	t.approx(float(p.ultimate_cost), 100.0, 0.001, "tuning.player_ultimate_cost_100")
	t.approx(float(p.ultimate_damage), 70.0, 0.001, "tuning.player_ultimate_damage_70")
	t.approx(float(p.perfect_dodge_resolve), 8.0, 0.001, "tuning.player_perfect_dodge_resolve_8")
	t.approx(float(p.perfect_dodge_buff_mult), 1.5, 0.001, "tuning.player_perfect_dodge_buff_mult_1.5")

	var ls: Array = p.light_swings
	t.check(ls.size() == 3, "tuning.player_light_swings_3_entries", "size=%d" % ls.size())
	if ls.size() == 3:
		var exp_light := [
			["light1", 0.06, 0.08, 0.13, 66.0, 62.0, 12.0, 10.0, 3.5, 0.035, 2.2, 60.0, 0.0, 0.22, 0.95],
			["light2", 0.06, 0.08, 0.14, 70.0, 62.0, 13.0, 10.0, 3.5, 0.04, 2.4, 75.0, -10.0, 0.24, 1.02],
			["light3", 0.09, 0.10, 0.20, 86.0, 62.0, 20.0, 22.0, 3.5, 0.065, 4.5, 260.0, -80.0, 0.40, 1.28],
		]
		var l_bad: Array = []
		for i in 3:
			var sw: Dictionary = ls[i]
			var ex: Array = exp_light[i]
			if str(sw.get("state", "")) != ex[0] or str(sw.get("kind", "")) != "light":
				l_bad.append("%s state/kind" % ex[0])
			var fields := ["startup", "active", "recover", "range", "height", "damage", "posture", "resolve", "hitstop", "shake"]
			for fi in fields.size():
				if absf(float(sw.get(fields[fi], -999.0)) - float(ex[1 + fi])) > 0.0001:
					l_bad.append("%s.%s=%s want %s" % [ex[0], fields[fi], str(sw.get(fields[fi])), str(ex[1 + fi])])
			var kb = sw.get("knockback", Vector2.ZERO)
			if not (kb is Vector2) or absf(float(kb.x) - float(ex[11])) > 0.001 or absf(float(kb.y) - float(ex[12])) > 0.001:
				l_bad.append("%s.knockback" % ex[0])
			if absf(float(sw.get("hitstun", -9.0)) - float(ex[13])) > 0.0001 or absf(float(sw.get("fx_scale", -9.0)) - float(ex[14])) > 0.0001:
				l_bad.append("%s.hitstun/fx_scale" % ex[0])
		t.check(l_bad.is_empty(), "tuning.player_light_swings_exact_defaults", "; ".join(l_bad))
	var hv: Dictionary = p.heavy_swing
	t.check(str(hv.get("kind", "")) == "heavy" and str(hv.get("state", "")) == "heavy" and absf(float(hv.get("startup", 0.0)) - 0.20) < 0.0001 and absf(float(hv.get("active", 0.0)) - 0.10) < 0.0001 and absf(float(hv.get("recover", 0.0)) - 0.22) < 0.0001 and absf(float(hv.get("range", 0.0)) - 102.0) < 0.001 and absf(float(hv.get("height", 0.0)) - 68.0) < 0.001 and absf(float(hv.get("damage", 0.0)) - 26.0) < 0.001 and absf(float(hv.get("posture", 0.0)) - 30.0) < 0.001 and absf(float(hv.get("resolve", 0.0)) - 6.0) < 0.001 and absf(float(hv.get("hitstop", 0.0)) - 0.07) < 0.001 and absf(float(hv.get("shake", 0.0)) - 5.5) < 0.001, "tuning.player_heavy_swing_exact_defaults", str(hv))
	var kbv = hv.get("knockback", Vector2.ZERO)
	t.check(kbv is Vector2 and kbv == Vector2(360.0, -110.0), "tuning.player_heavy_swing_knockback", str(kbv))
	t.check(hv.has("hitstun") and absf(float(hv.get("hitstun", 0.0)) - 0.45) < 0.001 and absf(float(hv.get("fx_scale", 0.0)) - 1.45) < 0.001, "tuning.player_heavy_swing_hitstun_fx_scale")

	# stage exports / defaults
	t.approx(float(st.hitstop_slow_scale), 0.05, 0.0001, "tuning.stage_hitstop_slow_scale_0.05")
	t.approx(float(st.max_shake), 12.0, 0.001, "tuning.stage_max_shake_12")
	t.approx(float(st.camera_smooth), 8.0, 0.001, "tuning.stage_camera_smooth_8")
	t.approx(float(st.camera_y), -72.0, 0.001, "tuning.stage_camera_y_-72")
	t.approx(float(st.wave_gap), 0.6, 0.001, "tuning.stage_wave_gap_0.6")
	t.approx(float(st.endless_hp_growth), 0.075, 0.0001, "tuning.stage_endless_hp_growth_0.075")
	t.approx(float(st.endless_damage_growth), 0.03, 0.0001, "tuning.stage_endless_damage_growth_0.03")
	t.approx(float(st.endless_speed_growth), 0.008, 0.0001, "tuning.stage_endless_speed_growth_0.008")
	t.approx(float(st.endless_speed_cap), 0.20, 0.0001, "tuning.stage_endless_speed_cap_0.20")

	# enemy / boss / fx exports
	var e_probe = Enemy.new()
	t.check(absf(float(e_probe.spawn_duration) - 0.35) < 0.001 and absf(float(e_probe.walk_speed_mult) - 1.0) < 0.001 and e_probe.tuning is Dictionary, "tuning.enemy_exports_defaults", "spawn=%s walk=%s" % [str(e_probe.spawn_duration), str(e_probe.walk_speed_mult)])
	e_probe.free()
	var b_probe = Boss.new()
	t.check(absf(float(b_probe.break_duration) - 1.2) < 0.001 and b_probe.phase_speed_scales == [1.0, 0.90, 0.84] and b_probe.parry_posture_pcts is Dictionary, "tuning.boss_exports_defaults", "break=%s scales=%s" % [str(b_probe.break_duration), str(b_probe.phase_speed_scales)])
	t.approx(float(b_probe.break_duration), 1.2, 0.0001, "tuning.boss_break_duration_1.2")
	b_probe.set("broken", false)
	t.approx(float(b_probe._damage_multiplier()), 1.0, 0.0001, "tuning.boss_damage_multiplier_normal_1.0")
	b_probe.set("broken", true)
	t.approx(float(b_probe._damage_multiplier()), 1.35, 0.0001, "tuning.boss_broken_damage_multiplier_1.35")
	b_probe.free()
	t.check(st.fx.flash_duration > 0.0 and int(st.fx.max_particles_per_burst) == 48 and int(st.fx.max_effects) == 110 and int(st.fx.max_particles) == 160, "tuning.fx_exports_defaults", "flash=%s burst=%s eff=%s parts=%s" % [str(st.fx.flash_duration), str(st.fx.max_particles_per_burst), str(st.fx.max_effects), str(st.fx.max_particles)])

	# --- child scene root types through the Stage factories ---
	var e = st.spawn_enemy("ashigaru", 200.0, {"passive": true})
	t.check(e is Enemy and e is CharacterBody2D, "combat.spawn_enemy_returns_Enemy_CharacterBody2D")
	if e is Enemy:
		t.check(e.collision_layer == 4 and e.collision_mask == 2, "combat.enemy_body_layer3_mask_world", "layer=%d mask=%d" % [e.collision_layer, e.collision_mask])
		t.check(e.hurtbox is Area2D and e.hurtbox.collision_layer == 8 and e.hurtbox.collision_mask == 0 and e.hurtbox.monitoring == false and e.hurtbox.monitorable == true, "combat.enemy_hurtbox_layer4_monitorable_only")
		t.check(e.hurtbox != null and e.hurtbox.get_meta("enemy", null) == e, "combat.enemy_hurtbox_meta_enemy")
		t.check(e.attack_area is Area2D and e.attack_area.collision_layer == 0 and e.attack_area.collision_mask == 16 and e.attack_area.monitoring == true and e.attack_area.monitorable == false, "combat.enemy_attack_area_mask_player_hurtbox")
	var pr = st.spawn_projectile(Vector2(400.0, -30.0), Vector2.ZERO, 5.0, {"lifetime": 0.5, "silent": true})
	t.check(pr is Projectile and pr is Area2D, "combat.spawn_projectile_returns_Projectile_Area2D")
	if pr is Area2D:
		t.check((pr as Area2D).collision_layer == 128 and (pr as Area2D).collision_mask == 16, "combat.projectile_layer8_mask_player_hurtbox", "layer=%d mask=%d" % [(pr as Area2D).collision_layer, (pr as Area2D).collision_mask])
	t.check(st.projectiles.has(pr), "combat.projectile_tracked_in_stage_list")
	var zn = st.spawn_zone(Vector2(420.0, 0.0), 50.0, 0.3, 5.0)
	t.check(zn is Area2D, "combat.spawn_zone_returns_Area2D")
	if zn is Area2D:
		var za: Area2D = zn
		var zscr = za.get_script()
		t.check(za.collision_layer == 0 and za.collision_mask == 16 and zscr != null and str(zscr.resource_path) == "res://scripts/game/zone.gd", "combat.zone_layer10_mask_player_hurtbox_script", "layer=%d mask=%d script=%s" % [za.collision_layer, za.collision_mask, str(zscr.resource_path) if zscr != null else "null"])
	t.check(st.zones.has(zn), "combat.zone_tracked_in_stage_list")
	t.check(st.hitstop_active == false, "combat.hitstop_active_compat_always_false")
	t.check(st.hud != null and st.hud is HUD and (st.hud as HUD).stage == st, "combat.stage_hud_bound_from_hud_scene")
	t.check(st.hud.player == p, "combat.stage_hud_player_bound")
	t.check(st.fx is FXLayer, "combat.stage_fx_is_FXLayer")

	await _close_stage(t, st)
	t.approx(Engine.time_scale, 1.0, 0.0001, "combat.time_scale_1_after_stage_free")


# ---------------------------------------------------------------------------
# 2. Light combo through AttackArea + FX ownership + hitstop
# ---------------------------------------------------------------------------

func _test_light_combo_and_fx(t) -> void:
	var st = await _open_stage(t)
	var p = st.player
	var fx = st.fx
	var enemy = st.spawn_enemy("ashigaru", p.position.x + 52.0, {"passive": true})
	var sw = await t.wait_until(func() -> bool: return enemy.spawn_timer <= 0.0 and str(enemy.state) != "spawn", 60)
	t.check(sw >= 0, "combat.light_enemy_materialised", "spawn_timer=%s state=%s" % [str(enemy.spawn_timer), str(enemy.state)])
	t.approx(enemy.hp, 48.0, 0.001, "combat.light_enemy_initial_hp_48")
	t.check(enemy.passive and enemy.alive, "combat.light_enemy_passive_alive")
	await t.physics_frames(2)

	t.clear_fx(fx)
	var sfx0: int = t.sfx_serial()
	var tok0: int = int(st._hitstop_token)

	# --- first light hit ---
	Input.action_press("light_attack", 1.0)
	await t.physics_frames(2)
	Input.action_release("light_attack")
	t.eq(p.get_state_name(), "light1", "combat.light_press_enters_light1")
	t.eq(t.fx_count(fx, "slash"), 0, "combat.light_no_duplicate_fx_slash_at_swing_start")
	t.eq(t.fx_count(fx, "hit_spark"), 0, "combat.light_no_spark_before_active")

	var hit_frames: int = await t.wait_until(func() -> bool: return enemy.hp < 47.999, 30)
	t.check(hit_frames >= 0, "combat.light_hit_lands_within_30_frames", "hp=%s state=%s" % [str(enemy.hp), p.get_state_name()])
	t.approx(enemy.hp, 36.0, 0.001, "combat.light1_damage_12_hp_36")
	t.approx(Engine.time_scale, st.hitstop_slow_scale, 0.0001, "combat.light_hit_sets_time_scale_0.05")
	t.eq(int(st._hitstop_token) - tok0, 1, "combat.light_hit_single_hitstop_token")
	t.eq(st.combo, 1, "combat.light_hit_combo_1")
	t.eq(st.max_combo, 1, "combat.light_hit_max_combo_1")
	t.approx(p.resolve, 3.5, 0.001, "combat.light_hit_resolve_gain_3.5")
	t.eq(t.fx_count(fx, "hit_spark"), 1, "combat.light_hit_exactly_one_hit_spark_from_player", "types=%s" % str(t.fx_types(fx)))
	t.eq(t.fx_count(fx, "slash"), 0, "combat.light_hit_no_fx_slash_during_swing", "types=%s" % str(t.fx_types(fx)))
	t.eq(t.fx_count(fx, "ring"), 0, "combat.light_hit_no_extra_ring_for_light", "types=%s" % str(t.fx_types(fx)))
	var labels1: Array = t.fx_label_texts(fx)
	t.check(labels1.has("12"), "combat.light_hit_damage_number_12", str(labels1))
	t.check(fx._particles.size() > 0, "combat.light_hit_spark_particles_spawned")
	t.eq(t.sfx_serial() - sfx0, 2, "combat.light_hit_sfx_slash_plus_hit_only", "delta=%d" % (t.sfx_serial() - sfx0))

	# hitstop restores in real time
	var restore_frames: int = await _wait_scale(t, 1.0, 30)
	t.check(restore_frames >= 0 and restore_frames <= 10, "combat.light_hit_hitstop_restores_time_scale_1.0", "restore_frames=%d scale=%s" % [restore_frames, str(Engine.time_scale)])
	t.approx(Engine.time_scale, 1.0, 0.0001, "combat.light_hit_time_scale_restored_1.0")
	t.eq(st.kills, 0, "combat.light_hit_enemy_survives")

	# --- chain into light2 then light3 by pressing during the combo ---
	# We are inside light1 (after the hit). Press light now -> queued into light2.
	await t.tap("light_attack", 1)
	var got_l2: int = await t.wait_until(func() -> bool: return p.get_state_name() == "light2", 40)
	t.check(got_l2 >= 0, "combat.light_chain_enters_light2", "state=%s" % p.get_state_name())
	await t.tap("light_attack", 1)
	var got_l3: int = await t.wait_until(func() -> bool: return p.get_state_name() == "light3", 45)
	t.check(got_l3 >= 0, "combat.light_chain_enters_light3", "state=%s" % p.get_state_name())
	var hp_after_l2_frames: int = await t.wait_until(func() -> bool: return enemy.hp <= 23.001, 45)
	t.check(hp_after_l2_frames >= 0, "combat.light2_hits_for_13", "hp=%s" % str(enemy.hp))
	t.approx(enemy.hp, 23.0, 0.001, "combat.light2_damage_13_hp_23")
	t.eq(t.fx_count(fx, "hit_spark"), 1, "combat.light2_hit_single_hit_spark", "types=%s" % str(t.fx_types(fx)))
	t.check(t.fx_label_texts(fx).has("13"), "combat.light2_hit_damage_number_13", str(t.fx_label_texts(fx)))
	# Wait for the light3 hit to land (hp 23 -> 3).
	var hp_after_l3_frames: int = await t.wait_until(func() -> bool: return enemy.hp <= 3.001, 45)
	t.check(hp_after_l3_frames >= 0, "combat.light3_hits_for_20", "hp=%s" % str(enemy.hp))
	t.approx(enemy.hp, 3.0, 0.01, "combat.combo_3hits_total_damage_45_hp_3")
	t.eq(t.fx_count(fx, "hit_spark"), 1, "combat.light3_hit_single_hit_spark", "types=%s" % str(t.fx_types(fx)))
	t.check(t.fx_label_texts(fx).has("20"), "combat.light3_hit_damage_number_20", str(t.fx_label_texts(fx)))
	t.eq(st.combo, 3, "combat.combo_counter_3_after_three_hits")
	t.eq(st.max_combo, 3, "combat.max_combo_3")
	t.check(int(st._hitstop_token) - tok0 == 3, "combat.three_hits_three_hitstops", "token delta=%d" % (int(st._hitstop_token) - tok0))
	await _wait_scale(t, 1.0, 30)
	await t.wait_until(func() -> bool: return p.get_state_name() == "idle", 60)

	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# 3. Parry (window, feedback ownership, attacker callback, counter buff)
# ---------------------------------------------------------------------------

func _test_parry(t) -> void:
	var st = await _open_stage(t)
	var p = st.player
	var fx = st.fx
	var stub := ParryStub.new()
	stub.name = "ParryStub"
	st.add_child(stub)
	stub.position = Vector2(p.position.x + 40.0, 0.0)

	# --- successful parry ---
	t.clear_fx(fx)
	var sfx0: int = t.sfx_serial()
	Input.action_press("parry", 1.0)
	await t.physics_frames(2)
	Input.action_release("parry")
	t.eq(p.get_state_name(), "parry", "parry.press_enters_parry_state")
	t.check(p.is_parrying(), "parry.is_parrying_true_in_window")
	t.check(float(p.parry_window_left) > 0.0, "parry.parry_window_left_positive")
	var tok0: int = int(st._hitstop_token)
	var res: String = p.take_hit({"damage": 10.0, "attacker": stub, "knockback": Vector2(-100.0, -40.0), "parryable": true, "source": "melee"})
	t.eq(res, "parried", "parry.take_hit_returns_parried")
	t.approx(p.hp, 100.0, 0.001, "parry.hp_unchanged")
	t.eq(st.parries, 1, "parry.stage_parries_incremented")
	t.eq(st.combo, 1, "parry.combo_added_1")
	t.eq(st.max_combo, 1, "parry.max_combo_1")
	t.approx(st.damage_taken, 0.0, 0.001, "parry.no_damage_taken")
	t.approx(p.resolve, 12.0, 0.001, "parry.resolve_gain_12")
	t.eq(stub.parried_count, 1, "parry.attacker_on_parried_called_once")
	t.check(stub.last_by == p, "parry.attacker_on_parried_receives_player")
	t.check(p.counter_buff > 0.0, "parry.counter_buff_active")
	t.approx(p.get_buff_mult(), 1.4, 0.001, "parry.counter_buff_mult_1.4_shippu")
	t.eq(p.facing, 1, "parry.player_faces_attacker")
	t.approx(Engine.time_scale, 0.05, 0.0001, "parry.hitstop_time_scale_0.05")
	t.eq(int(st._hitstop_token) - tok0, 1, "parry.single_hitstop_owner")
	t.approx(float(st._shake), 4.0, 0.01, "parry.single_shake_owner_4.0")
	t.eq(t.fx_count(fx, "hit_spark"), 1, "parry.parry_flash_single_hit_spark", "types=%s" % str(t.fx_types(fx)))
	t.eq(t.fx_count(fx, "ring"), 2, "parry.parry_flash_two_rings", "types=%s" % str(t.fx_types(fx)))
	t.eq(t.sfx_serial() - sfx0, 1, "parry.single_sfx_parry", "delta=%d" % (t.sfx_serial() - sfx0))
	t.eq(t.fx_label_texts(fx).size(), 0, "parry.no_stray_labels")

	var pr_frames: int = await _wait_scale(t, 1.0, 30)
	t.check(pr_frames >= 0 and pr_frames <= 12, "parry.hitstop_restores_time_scale", "frames=%d" % pr_frames)
	t.approx(Engine.time_scale, 1.0, 0.0001, "parry.time_scale_restored_1.0")
	await t.wait_until(func() -> bool: return p.get_state_name() == "idle", 40)
	t.eq(p.get_state_name(), "idle", "parry.player_returns_to_idle_after_parry")

	# --- counter buff applies to the next damaging hit ---
	var enemy = st.spawn_enemy("ashigaru", p.position.x + 52.0, {"passive": true})
	var sw = await t.wait_until(func() -> bool: return enemy.spawn_timer <= 0.0 and str(enemy.state) != "spawn", 60)
	t.check(sw >= 0, "parry.counter_enemy_spawned")
	await t.physics_frames(2)
	t.check(p.counter_buff > 0.0, "parry.counter_buff_still_active_before_counter_hit", "counter_buff=%s" % str(p.counter_buff))
	t.clear_fx(fx)
	await t.tap("light_attack", 1)
	var hitw: int = await t.wait_until(func() -> bool: return enemy.hp < 47.999, 45)
	t.check(hitw >= 0, "parry.counter_hit_lands", "hp=%s state=%s" % [str(enemy.hp), p.get_state_name()])
	# 12 (light1) * 1.4 (shippu counter mult) = 16.8
	t.approx(enemy.hp, 48.0 - 16.8, 0.01, "parry.counter_hit_damage_16.8")
	t.approx(float(p.counter_buff), 0.0, 0.0001, "parry.counter_buff_consumed_by_hit")
	t.eq(t.fx_count(fx, "hit_spark"), 1, "parry.counter_hit_one_crit_spark", "types=%s" % str(t.fx_types(fx)))
	t.eq(t.fx_count(fx, "ring"), 2, "parry.counter_hit_big_and_crit_rings", "types=%s" % str(t.fx_types(fx)))
	t.check(t.fx_label_texts(fx).has("17"), "parry.counter_hit_damage_number_17", str(t.fx_label_texts(fx)))
	await _wait_scale(t, 1.0, 30)
	await t.wait_until(func() -> bool: return p.get_state_name() == "idle" and float(p.parry_cooldown_left) <= 0.0, 60)

	# --- non-parryable attack during the parry window is NOT parried ---
	await t.wait_until(func() -> bool: return float(p.invuln_left) <= 0.0 and p.get_state_name() == "idle" and float(p.parry_cooldown_left) <= 0.0, 60)
	Input.action_press("parry", 1.0)
	await t.physics_frames(2)
	Input.action_release("parry")
	t.check(p.is_parrying(), "parry.nonparryable_setup_window_active")
	var res_np: String = p.take_hit({"damage": 5.0, "attacker": stub, "knockback": Vector2.ZERO, "parryable": false, "source": "melee"})
	t.eq(res_np, "hit", "parry.nonparryable_attack_returns_hit")
	t.approx(p.hp, 95.0, 0.001, "parry.nonparryable_attack_deals_damage")
	t.eq(st.parries, 1, "parry.nonparryable_no_parry_count")
	t.eq(stub.parried_count, 1, "parry.nonparryable_no_on_parried")
	await _wait_scale(t, 1.0, 30)

	# --- zone source is never parried even if parryable=true ---
	await t.wait_until(func() -> bool: return float(p.invuln_left) <= 0.0 and p.get_state_name() == "idle" and float(p.parry_cooldown_left) <= 0.0 and is_equal_approx(Engine.time_scale, 1.0), 80)
	Input.action_press("parry", 1.0)
	await t.physics_frames(2)
	Input.action_release("parry")
	t.check(p.is_parrying(), "parry.zone_setup_window_active")
	var res_z: String = p.take_hit({"damage": 5.0, "attacker": stub, "knockback": Vector2.ZERO, "parryable": true, "source": "zone"})
	t.eq(res_z, "hit", "parry.zone_source_returns_hit")
	t.approx(p.hp, 90.0, 0.001, "parry.zone_source_deals_damage")
	t.eq(st.parries, 1, "parry.zone_source_no_parry_count")
	await _wait_scale(t, 1.0, 30)

	# --- real Enemy attacker: on_parried puts the enemy into stagger, no HP damage ---
	await t.wait_until(func() -> bool: return float(p.invuln_left) <= 0.0 and p.get_state_name() == "idle" and float(p.parry_cooldown_left) <= 0.0 and is_equal_approx(Engine.time_scale, 1.0), 80)
	var real_e = st.spawn_enemy("ashigaru", p.position.x + 46.0, {"passive": true})
	var sw2 = await t.wait_until(func() -> bool: return real_e.spawn_timer <= 0.0 and str(real_e.state) != "spawn", 60)
	t.check(sw2 >= 0, "parry.real_enemy_spawned")
	await t.physics_frames(2)
	var real_hp: float = float(real_e.hp)
	Input.action_press("parry", 1.0)
	await t.physics_frames(2)
	Input.action_release("parry")
	var res_re: String = p.take_hit({"damage": 10.0, "attacker": real_e, "knockback": Vector2(-80.0, -40.0), "parryable": true, "source": "melee"})
	t.eq(res_re, "parried", "parry.real_enemy_parried")
	t.eq(str(real_e.state), "stagger", "parry.real_enemy_enters_stagger")
	t.approx(float(real_e.hp), real_hp, 0.001, "parry.real_enemy_no_hp_damage")
	t.eq(st.parries, 2, "parry.real_enemy_parries_incremented")
	await _wait_scale(t, 1.0, 30)

	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# 4. Perfect dodge (dash i-frames, once per dash, buff, feedback)
# ---------------------------------------------------------------------------

func _test_perfect_dodge(t) -> void:
	var st = await _open_stage(t)
	var p = st.player
	var fx = st.fx
	var x0: float = float(p.position.x)
	t.clear_fx(fx)
	var sfx0: int = t.sfx_serial()
	var tok0: int = int(st._hitstop_token)

	Input.action_press("dash", 1.0)
	await t.physics_frames(2)
	Input.action_release("dash")
	t.eq(p.get_state_name(), "dash", "dodge.press_enters_dash_state")
	t.check(float(p.dash_iframes_left) > 0.0, "dodge.dash_iframes_active")
	t.check(is_equal_approx(Engine.time_scale, 1.0), "dodge.no_hitstop_on_dash_start")

	var res1: String = p.take_hit({"damage": 10.0, "attacker": null, "knockback": Vector2(-100.0, -40.0), "parryable": true, "source": "melee"})
	t.eq(res1, "dodged", "dodge.take_hit_in_iframes_returns_dodged")
	t.approx(p.hp, 100.0, 0.001, "dodge.hp_unchanged")
	t.eq(st.perfect_dodges, 1, "dodge.perfect_dodges_incremented")
	t.eq(st.combo, 1, "dodge.combo_added_1")
	t.approx(st.damage_taken, 0.0, 0.001, "dodge.no_damage_taken")
	t.approx(p.resolve, 8.0, 0.001, "dodge.resolve_gain_8")
	t.check(float(p.perfect_dodge_buff) > 0.0, "dodge.buff_active")
	t.approx(p.get_buff_mult(), 1.5, 0.001, "dodge.buff_mult_1.5")
	t.approx(Engine.time_scale, 0.05, 0.0001, "dodge.hitstop_time_scale_0.05")
	t.eq(int(st._hitstop_token) - tok0, 1, "dodge.single_hitstop")
	t.check(t.fx_label_texts(fx).has("見切り"), "dodge.text_popup_mikiri", str(t.fx_label_texts(fx)))
	t.eq(t.fx_count(fx, "hit_spark"), 0, "dodge.no_hit_spark")
	t.check(t.fx_count(fx, "ghost") >= 1, "dodge.ghost_effect_present", "types=%s" % str(t.fx_types(fx)))
	t.check(t.sfx_serial() - sfx0 >= 2, "dodge.sfx_dodge_played", "delta=%d" % (t.sfx_serial() - sfx0))

	# Second call inside the same dash: still "dodged" but counted once.
	var res2: String = p.take_hit({"damage": 10.0, "attacker": null, "knockback": Vector2(-100.0, -40.0), "parryable": true, "source": "melee"})
	t.eq(res2, "dodged", "dodge.second_call_same_dash_dodged")
	t.eq(st.perfect_dodges, 1, "dodge.second_call_does_not_double_count")
	t.eq(st.combo, 1, "dodge.second_call_no_extra_combo")
	t.approx(p.resolve, 8.0, 0.001, "dodge.second_call_no_extra_resolve")
	t.eq(int(st._hitstop_token) - tok0, 1, "dodge.second_call_no_extra_hitstop")
	t.approx(p.hp, 100.0, 0.001, "dodge.second_call_still_no_damage")
	t.check(float(p.invuln_left) == 0.0, "dodge.no_post_hit_invuln_applied")

	var rf: int = await _wait_scale(t, 1.0, 30)
	t.check(rf >= 0 and rf <= 12, "dodge.hitstop_restores_time_scale", "frames=%d" % rf)
	var idle_w: int = await t.wait_until(func() -> bool: return p.get_state_name() == "idle", 60)
	t.check(idle_w >= 0, "dodge.dash_ends_back_to_idle", "state=%s" % p.get_state_name())
	t.check(float(p.position.x) > x0 + 40.0, "dodge.dash_moved_player_forward", "x0=%.2f x=%.2f" % [x0, float(p.position.x)])
	# after the dash ends the buff still lets the next hit deal 1.5x; buff expires later
	t.approx(float(p.get_buff_mult()), 1.5, 0.001, "dodge.buff_persists_after_dash")

	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# 5. Heal (F-H2): charge on press, commit at 0.30 s, ends 0.6 s, uncancelable,
#    interrupted heal loses the charge without healing.
# ---------------------------------------------------------------------------

func _test_heal(t) -> void:
	var st = await _open_stage(t)
	var p = st.player
	var x0: float = float(p.position.x)

	# Damage the player to 40 HP.
	var r0: String = p.take_hit({"damage": 60.0, "attacker": null, "knockback": Vector2.ZERO, "parryable": true, "source": "melee"})
	t.eq(r0, "hit", "heal.setup_damage_60_returns_hit")
	t.approx(p.hp, 40.0, 0.001, "heal.setup_hp_40")
	t.check(str(p.get_state_name()) == "hurt", "heal.setup_player_hurt_state", p.get_state_name())
	var hw: int = await t.wait_until(func() -> bool: return p.get_state_name() == "idle", 40)
	t.check(hw >= 0, "heal.setup_hurt_recovers_to_idle")
	t.eq(p.max_heal_charges, 2, "heal.max_heal_charges_2_default")
	t.eq(p.heal_charges, 2, "heal.charges_start_2")
	await t.physics_frames(2)

	# --- press heal: charge spent immediately, HP untouched ---
	Input.action_press("heal", 1.0)
	await t.physics_frames(2)
	Input.action_release("heal")
	t.eq(p.get_state_name(), "heal", "heal.press_enters_heal_state")
	t.eq(p.heal_charges, 1, "heal.charge_decremented_immediately_on_press")
	t.approx(p.hp, 40.0, 0.001, "heal.hp_unchanged_at_start")

	# --- uncancelable: dash / parry / jump / light / heavy / ultimate are ignored ---
	var frame_count := 1
	var tap_actions := ["dash", "parry", "jump", "light_attack", "heavy_attack", "ultimate"]
	var cancel_bad: Array = []
	for a in tap_actions:
		await t.tap(a, 1)
		frame_count += 2
		var stn: String = p.get_state_name()
		if stn != "heal":
			cancel_bad.append("%s -> %s" % [a, stn])
		if int(p.heal_charges) != 1:
			cancel_bad.append("%s charge=%d" % [a, int(p.heal_charges)])
	t.check(cancel_bad.is_empty(), "heal.uncancelable_by_dash_parry_jump_attacks_ultimate", "; ".join(cancel_bad))
	t.approx(p.hp, 40.0, 0.001, "heal.no_hp_before_commit_after_taps")
	# movement lock: holding move_right does not move the player while healing
	Input.action_press("move_right", 1.0)
	await t.physics_frames(3)
	Input.action_release("move_right")
	frame_count += 3
	t.eq(p.get_state_name(), "heal", "heal.still_healing_after_move_input")
	t.check(absf(float(p.position.x) - x0) <= 0.75, "heal.no_horizontal_movement_while_healing", "dx=%.3f" % (float(p.position.x) - x0))
	t.approx(p.hp, 40.0, 0.001, "heal.no_hp_before_commit_time_0.30")

	# --- commit at 0.30 s (18 frames), end at 0.60 s (36 frames); exactly one heal ---
	var hp_events := 0
	var commit_frame := -1
	var exit_frame := -1
	var prev_hp: float = float(p.hp)
	for i in 60:
		await t.tree.physics_frame
		frame_count += 1
		if float(p.hp) > prev_hp + 0.001:
			hp_events += 1
			commit_frame = frame_count
			prev_hp = float(p.hp)
		if p.get_state_name() != "heal":
			exit_frame = frame_count
			break
	t.eq(hp_events, 1, "heal.hp_restored_exactly_once")
	t.check(commit_frame >= 17 and commit_frame <= 20, "heal.commit_at_about_0.30s_18_frames", "commit_frame=%d" % commit_frame)
	t.approx(p.hp, 85.0, 0.001, "heal.hp_40_plus_45_equals_85")
	t.check(exit_frame >= 34 and exit_frame <= 40, "heal.ends_at_about_0.60s_36_frames", "exit_frame=%d" % exit_frame)
	t.eq(p.get_state_name(), "idle", "heal.returns_to_idle_after_heal")
	t.eq(p.heal_charges, 1, "heal.remaining_charge_1_after_first_heal")
	t.eq(p.get_state_name() == "dash" or p.get_state_name() == "parry" or p.get_state_name() == "light1" or p.get_state_name() == "heavy", false, "heal.buffered_inputs_do_not_fire_after_heal")

	# --- interrupted heal: charged, hit before 0.30 s -> no heal, charge stays spent ---
	var iw: int = await t.wait_until(func() -> bool: return float(p.invuln_left) <= 0.001 and p.get_state_name() == "idle", 80)
	t.check(iw >= 0, "heal.interrupt_setup_invuln_cleared")
	await t.physics_frames(2)
	Input.action_press("heal", 1.0)
	await t.physics_frames(2)
	Input.action_release("heal")
	t.eq(p.get_state_name(), "heal", "heal.interrupt_second_heal_started")
	t.eq(p.heal_charges, 0, "heal.interrupt_second_charge_spent_0")
	t.approx(p.hp, 85.0, 0.001, "heal.interrupt_hp_85_before_hit")
	await t.physics_frames(5)
	t.eq(p.get_state_name(), "heal", "heal.interrupt_still_healing_before_hit")
	var ri: String = p.take_hit({"damage": 20.0, "attacker": null, "knockback": Vector2.ZERO, "parryable": true, "source": "melee"})
	t.eq(ri, "hit", "heal.interrupt_hit_returns_hit")
	t.approx(p.hp, 65.0, 0.001, "heal.interrupt_only_hit_damage_applied_85_to_65")
	t.eq(p.get_state_name(), "hurt", "heal.interrupt_enters_hurt_state")
	t.eq(p.heal_charges, 0, "heal.interrupt_charge_stays_spent")
	await _wait_scale(t, 1.0, 30)
	await t.physics_frames(45)
	t.approx(p.hp, 65.0, 0.001, "heal.interrupt_no_hp_restored_after_wait")
	t.eq(p.heal_charges, 0, "heal.interrupt_charge_not_refunded")
	t.ne(p.get_state_name(), "heal", "heal.interrupt_does_not_resume_heal")

	# reset_for_stage refills heal charges
	p.reset_for_stage()
	t.eq(p.heal_charges, 2, "heal.reset_for_stage_refills_charges")
	t.approx(p.hp, 100.0, 0.001, "heal.reset_for_stage_full_hp")

	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# 6. Hitstop (F-M7): Engine.time_scale owned by Stage, restores on timer /
#    finish_stage / _exit_tree; newer token owns restore.
# ---------------------------------------------------------------------------

func _test_hitstop(t) -> void:
	var st = await _open_stage(t)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.initial_time_scale_1.0")
	t.eq(st.hitstop_active, false, "hitstop.hitstop_active_false")
	var tok0: int = int(st._hitstop_token)
	st.hitstop(0.08)
	t.approx(Engine.time_scale, 0.05, 0.0001, "hitstop.sets_time_scale_to_hitstop_slow_scale_0.05")
	t.eq(int(st._hitstop_token) - tok0, 1, "hitstop.token_incremented")
	var w: int = await _wait_scale(t, 1.0, 40)
	t.check(w >= 0 and w <= 12, "hitstop.restores_after_0.08s_real_time", "frames=%d scale=%s" % [w, str(Engine.time_scale)])
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.time_scale_back_to_1.0")
	t.eq(st.hitstop_active, false, "hitstop.hitstop_active_still_false_after")

	# non-positive hitstop is a no-op
	var tok1: int = int(st._hitstop_token)
	st.hitstop(0.0)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.zero_is_noop_scale")
	t.eq(int(st._hitstop_token), tok1, "hitstop.zero_is_noop_token")

	# newer hitstop owns the restore
	st.hitstop(0.30)
	t.approx(Engine.time_scale, 0.05, 0.0001, "hitstop.long_hitstop_starts")
	await t.physics_frames(1)
	st.hitstop(0.04)
	t.approx(Engine.time_scale, 0.05, 0.0001, "hitstop.newer_hitstop_active")
	var w2: int = await _wait_scale(t, 1.0, 40)
	t.check(w2 >= 0 and w2 <= 8, "hitstop.newer_short_hitstop_owns_restore", "frames=%d scale=%s" % [w2, str(Engine.time_scale)])
	await t.physics_frames(22)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.old_long_hitstop_does_not_reapply_or_break_scale")

	# finish_stage restores immediately
	st.hitstop(0.5)
	t.approx(Engine.time_scale, 0.05, 0.0001, "hitstop.hitstop_before_finish_stage")
	var got: Array = []
	st.stage_finished.connect(func(r: Dictionary) -> void: got.append(r))
	st.finish_stage("victory")
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.finish_stage_restores_time_scale")
	t.eq(got.size(), 1, "hitstop.finish_stage_emits_once")
	st.hitstop(0.2)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.hitstop_after_finish_is_noop")
	await _close_stage(t, st)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.time_scale_after_freed_stage_1.0")

	# _exit_tree restores a pending hitstop
	var st2 = await _open_stage(t)
	st2.hitstop(0.5)
	t.approx(Engine.time_scale, 0.05, 0.0001, "hitstop.exit_tree_setup_hitstop_active")
	st2.queue_free()
	await t.process_frames(3)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hitstop.exit_tree_restores_time_scale")
	t.eq(t.tree.paused, false, "hitstop.exit_tree_leaves_tree_unpaused")


# ---------------------------------------------------------------------------
# 7. Enemy death & FX/SFX ownership (Stage emits death burst + sfx once)
# ---------------------------------------------------------------------------

func _test_enemy_death_and_fx_ownership(t) -> void:
	var st = await _open_stage(t)
	var p = st.player
	var fx = st.fx
	var e = st.spawn_enemy("ashigaru", 190.0, {"passive": true})
	var sw = await t.wait_until(func() -> bool: return e.spawn_timer <= 0.0 and str(e.state) != "spawn", 60)
	t.check(sw >= 0, "death.enemy_materialised")
	await t.physics_frames(2)

	# --- direct non-lethal take_hit: Enemy itself emits no FX/SFX ---
	t.clear_fx(fx)
	var sfx0: int = t.sfx_serial()
	var ok1: bool = e.take_hit(p, {"damage": 10.0, "posture_damage": 0.0, "knockback": Vector2(50.0, 0.0), "hitstun": 0.2, "kind": "light", "heavy": false})
	t.eq(ok1, true, "death.nonlethal_take_hit_returns_true")
	t.approx(float(e.hp), 38.0, 0.001, "death.nonlethal_hp_48_to_38")
	t.check(fx._effects.is_empty(), "ownership.enemy_emits_no_fx_effects_on_hit", str(t.fx_types(fx)))
	t.check(fx._particles.is_empty(), "ownership.enemy_emits_no_particles_on_hit", "particles=%d" % fx._particles.size())
	t.check(fx._labels.is_empty(), "ownership.enemy_emits_no_damage_number_on_hit", str(t.fx_label_texts(fx)))
	t.eq(t.sfx_serial(), sfx0, "ownership.enemy_emits_no_sfx_on_hit")
	t.approx(float(e.position.x), 190.0, 0.001, "ownership.passive_enemy_no_knockback")
	t.eq(st.kills, 0, "death.nonlethal_kills_0")

	# --- lethal hit: Stage.on_enemy_died owns death burst + sfx_ex_enemy_die, once ---
	t.clear_fx(fx)
	var sfx1: int = t.sfx_serial()
	var tok1: int = int(st._hitstop_token)
	var ok2: bool = e.take_hit(p, {"damage": 999.0, "posture_damage": 0.0, "knockback": Vector2.ZERO, "hitstun": 0.2, "kind": "ultimate", "heavy": true})
	t.eq(ok2, true, "death.lethal_take_hit_returns_true")
	t.eq(e.alive, false, "death.enemy_alive_false")
	t.approx(float(e.hp), 0.0, 0.001, "death.enemy_hp_0")
	t.eq(str(e.state), "death", "death.enemy_state_death")
	t.eq(st.kills, 1, "death.stage_kills_incremented_once")
	var types: Dictionary = t.fx_types(fx)
	t.check(int(types.get("hit_spark", 0)) == 1 and int(types.get("ring", 0)) == 1 and int(types.get("slash", 0)) == 0 and fx._effects.size() == 2, "ownership.stage_emits_single_death_burst_hit_spark_and_ring", "types=%s" % str(types))
	t.check(fx._labels.is_empty(), "ownership.death_no_stray_labels")
	t.eq(t.sfx_serial() - sfx1, 1, "ownership.stage_plays_sfx_enemy_die_once", "delta=%d" % (t.sfx_serial() - sfx1))
	t.check(fx._particles.size() > 0, "ownership.death_burst_particles_spawned")
	t.eq(int(st._hitstop_token), tok1, "ownership.enemy_death_itself_does_not_hitstop")
	t.approx(Engine.time_scale, 1.0, 0.0001, "ownership.enemy_death_direct_call_no_time_scale_change")

	# double reporting must be ignored
	var ok3: bool = e.take_hit(p, {"damage": 999.0, "posture_damage": 0.0, "knockback": Vector2.ZERO, "hitstun": 0.2, "kind": "ultimate", "heavy": true})
	t.eq(ok3, false, "death.dead_enemy_take_hit_returns_false")
	st.on_enemy_died(e)
	t.eq(st.kills, 1, "death.kills_not_doubled_by_repeat_on_enemy_died")
	t.eq(fx._effects.size(), 2, "ownership.no_duplicate_death_burst_on_repeat")
	t.eq(t.sfx_serial() - sfx1, 1, "ownership.no_duplicate_death_sfx_on_repeat")

	# freed after the death animation (~0.6 s). (Manual loop: a lambda must not
	# capture `e` across its free or Godot prints a "Lambda capture freed" error.)
	var freed: int = -1
	for i in 90:
		await t.tree.physics_frame
		if not is_instance_valid(e):
			freed = i + 1
			break
	t.check(freed >= 0, "death.enemy_freed_within_90_frames", "still valid")
	t.check(freed >= 20 and freed <= 55, "death.enemy_freed_after_about_0.6s", "frames=%d" % freed)
	t.eq(st.kills, 1, "death.kills_stays_1_after_free")

	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# 8. Natural enemy attack: AttackArea hits standing player, dash avoids;
#    player hit feedback single ownership.
# ---------------------------------------------------------------------------

func _test_natural_enemy_attack(t) -> void:
	var st = await _open_stage(t)
	var p = st.player
	var fx = st.fx
	await t.physics_frames(2)

	# --- standing player is hit by the enemy's real attack ---
	t.clear_fx(fx)
	var sfx0: int = t.sfx_serial()
	var tok0: int = int(st._hitstop_token)
	var e = st.spawn_enemy("ashigaru", float(p.position.x) + 60.0)
	var sw = await t.wait_until(func() -> bool: return e.spawn_timer <= 0.0 and str(e.state) != "spawn", 60)
	t.check(sw >= 0, "enemy_attack.enemy_materialised")
	t.check(not e.passive, "enemy_attack.enemy_is_not_passive")
	var hitw: int = await t.wait_until(func() -> bool: return float(p.hp) < 99.999, 200)
	t.check(hitw >= 0, "enemy_attack.natural_attack_hits_standing_player", "hp=%s enemy_state=%s act=%s" % [str(p.hp), str(e.state), str(e._act_id)])
	# ashigaru "thrust" has dmg_mult 1.0 (14), "poke1"/"poke2" have 0.9 (12.6).
	var atk_id: String = str(e._act_id)
	var dmg_mult: float = 0.9 if atk_id in ["poke1", "poke2"] else 1.0
	var expected_dmg: float = 14.0 * dmg_mult
	t.check(atk_id in ["thrust", "poke1", "poke2"], "enemy_attack.first_attack_is_ashigaru_melee", "act_id=%s" % atk_id)
	t.approx(float(p.hp), 100.0 - expected_dmg, 0.001, "enemy_attack.ashigaru_hit_deals_expected_damage", "atk=%s" % atk_id)
	t.approx(float(st.damage_taken), expected_dmg, 0.001, "enemy_attack.stage_damage_taken_equals_damage", "atk=%s" % atk_id)
	t.eq(st.combo, 0, "enemy_attack.player_hit_resets_combo")
	t.check(str(p.get_state_name()) == "hurt", "enemy_attack.player_enters_hurt_state", p.get_state_name())
	t.approx(Engine.time_scale, 0.05, 0.0001, "enemy_attack.player_hit_starts_hitstop_0.05")
	t.eq(int(st._hitstop_token) - tok0, 1, "enemy_attack.single_hitstop_for_player_hit")
	t.eq(bool(e._hit_done), true, "enemy_attack.enemy_attack_hit_confirmed_once")
	t.eq(t.fx_count(fx, "hit_spark"), 1, "enemy_attack.player_owns_single_hit_spark", "types=%s" % str(t.fx_types(fx)))
	t.check(t.fx_label_texts(fx).has(str(int(round(expected_dmg)))), "enemy_attack.player_damage_number_matches_damage", "labels=%s expected=%d" % [str(t.fx_label_texts(fx)), int(round(expected_dmg))])
	t.check(t.sfx_serial() - sfx0 == 1, "enemy_attack.player_hit_single_sfx_hurt", "delta=%d" % (t.sfx_serial() - sfx0))
	var rf: int = await _wait_scale(t, 1.0, 30)
	t.check(rf >= 0 and rf <= 12, "enemy_attack.hitstop_restores_after_player_hit", "frames=%d" % rf)

	# cleanup wave 1: let the knockback land and the hurt state finish, then reset
	await t.wait_until(func() -> bool: return p.get_state_name() == "idle" and p.is_on_floor(), 60)
	e.queue_free()
	await t.process_frames(2)
	p.reset_for_stage()
	await t.physics_frames(3)
	t.eq(p.get_state_name(), "idle", "enemy_attack.player_reset_idle")
	t.approx(float(p.hp), 100.0, 0.001, "enemy_attack.player_reset_hp_100")
	t.check(p.is_on_floor(), "enemy_attack.player_reset_on_floor")

	# --- dash i-frames avoid the natural attack (dash through the active frames) ---
	var e2 = st.spawn_enemy("ashigaru", float(p.position.x) + 60.0)
	var sw2 = await t.wait_until(func() -> bool: return e2.spawn_timer <= 0.0 and str(e2.state) != "spawn", 60)
	t.check(sw2 >= 0, "enemy_attack.dodge_enemy_materialised")
	var windup_w: int = await t.wait_until(func() -> bool:
		if str(e2.state) != "windup" or str(e2._act_phase) != "windup":
			return false
		var w: float = float(e2._act.get("windup", 0.4))
		return w - float(e2._act_t) <= 0.11
	, 220)
	t.check(windup_w >= 0, "enemy_attack.dodge_enemy_windup_detected", "state=%s act=%s" % [str(e2.state), str(e2._act_id)])
	Input.action_press("dash", 1.0)
	await t.physics_frames(2)
	Input.action_release("dash")
	t.check(str(p.get_state_name()) == "dash", "enemy_attack.dodge_pressed_during_windup", p.get_state_name())
	var rec_w: int = await t.wait_until(func() -> bool: return str(e2.state) == "recover" or str(e2.state) == "idle" or str(e2._act_phase) == "", 60)
	t.check(rec_w >= 0, "enemy_attack.enemy_attack_cycle_completed", "state=%s phase=%s" % [str(e2.state), str(e2._act_phase)])
	await t.physics_frames(4)
	t.approx(float(p.hp), 100.0, 0.001, "enemy_attack.dash_avoids_natural_attack_no_damage")
	t.eq(st.perfect_dodges, 1, "enemy_attack.dodge_through_attack_counts_perfect_dodge_once")

	await _close_stage(t, st)
