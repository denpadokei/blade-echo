extends RefCounted
## Suite 5: Stage flow — story result dict/rank/defeat, training bounds/dummy/
## respawn, endless bounds + scaling opts + first wave, boss stage + all 5
## bosses, HUD pause overlay (resume/retry/abandon), GameRoot screen routing.
## Covers CONTRACT_V2 §2 / §6.3 / §7 / §8 and V1 §6.6 / §7.2.

const RESULT_KEYS := [
	"outcome", "mode", "chapter", "stage_index", "difficulty", "wave", "time", "kills",
	"max_combo", "parries", "perfect_dodges", "damage_taken", "no_hit", "rank", "stance_id",
]
const BOSS_KEYS := ["boss_aorashi", "boss_enma", "boss_sekka", "boss_jinrai", "boss_rasetsu"]


func run(t) -> void:
	t.begin_suite("stage_flow")
	await _test_story_result_and_rank(t)
	await _test_story_defeat_by_death(t)
	await _test_training_stage(t)
	await _test_endless_stage(t)
	await _test_boss_stage(t)
	await _test_pause_flow(t)
	await _test_game_root_routing(t)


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


func _sorted_keys(d: Dictionary) -> Array:
	var k: Array = d.keys()
	k.sort()
	return k


# ---------------------------------------------------------------------------
# Story result dict, rank mapping, finish-once guard
# ---------------------------------------------------------------------------

func _test_story_result_and_rank(t) -> void:
	var st = await _open_stage(t, "story", 0, 0, 0)
	var got: Array = []
	st.stage_finished.connect(func(r: Dictionary) -> void: got.append(r))
	t.eq(st.mode, "story", "story.mode_story")
	t.eq(st.finished, false, "story.not_finished_initially")
	t.eq(str(st.player.stance.id), "shippu", "story.player_stance_default_shippu")
	# score = 1000 - (200-90)*2 - 100*3 = 480 -> "C"
	st.elapsed = 200.0
	st.damage_taken = 100.0
	st.parries = 0
	st.max_combo = 0
	st.kills = 4
	st.finish_stage("victory")
	t.eq(got.size(), 1, "story.finish_stage_emits_once")
	t.eq(st.finished, true, "story.finished_true_after_finish")
	t.approx(Engine.time_scale, 1.0, 0.0001, "story.finish_stage_time_scale_1.0")
	t.eq(t.tree.paused, false, "story.finish_stage_tree_unpaused")
	var r: Dictionary = got[0] if got.size() > 0 else {}
	var want_keys: Array = RESULT_KEYS.duplicate()
	want_keys.sort()
	t.eq(_sorted_keys(r), want_keys, "story.result_dict_exact_keys")
	t.eq(str(r.get("outcome", "")), "victory", "story.result_outcome_victory")
	t.eq(str(r.get("mode", "")), "story", "story.result_mode_story")
	t.eq(int(r.get("chapter", -1)), 0, "story.result_chapter_0")
	t.eq(int(r.get("stage_index", -1)), 0, "story.result_stage_index_0")
	t.eq(int(r.get("difficulty", -1)), 0, "story.result_difficulty_0")
	t.eq(int(r.get("wave", -1)), 0, "story.result_wave_0")
	t.approx(float(r.get("time", 0.0)), 200.0, 0.001, "story.result_time_elapsed")
	t.eq(int(r.get("kills", -1)), 4, "story.result_kills")
	t.eq(int(r.get("max_combo", -1)), 0, "story.result_max_combo")
	t.eq(int(r.get("parries", -1)), 0, "story.result_parries")
	t.eq(int(r.get("perfect_dodges", -1)), 0, "story.result_perfect_dodges")
	t.approx(float(r.get("damage_taken", 0.0)), 100.0, 0.001, "story.result_damage_taken")
	t.eq(r.get("no_hit", true), false, "story.result_no_hit_false")
	t.eq(str(r.get("rank", "")), "C", "story.rank_score_480_is_C")
	t.eq(str(r.get("stance_id", "")), "shippu", "story.result_stance_id_shippu")

	# second finish call is ignored
	st.finish_stage("defeat")
	await t.frames(2)
	t.eq(got.size(), 1, "story.second_finish_stage_does_not_emit")
	st.finish_stage("abandon")
	t.eq(got.size(), 1, "story.third_finish_stage_does_not_emit")
	await _close_stage(t, st)

	# rank SSS: 1000 + 10*8 (80) + 30*2 (60) + 120 no_hit = 1260 -> SSS
	var st2 = await _open_stage(t, "story", 0, 1, 0)
	var got2: Array = []
	st2.stage_finished.connect(func(r2: Dictionary) -> void: got2.append(r2))
	st2.elapsed = 30.0
	st2.damage_taken = 0.0
	st2.parries = 10
	st2.max_combo = 30
	st2.finish_stage("victory")
	var r2: Dictionary = got2[0] if got2.size() > 0 else {}
	t.eq(str(r2.get("rank", "")), "SSS", "story.rank_score_1260_is_SSS")
	t.eq(r2.get("no_hit", false), true, "story.no_hit_true_when_no_damage")
	t.eq(int(r2.get("stage_index", -1)), 1, "story.result_stage_index_passed_through")
	await _close_stage(t, st2)

	# abandon in story: rank "-", outcome abandon
	var st3 = await _open_stage(t, "story", 0, 0, 0)
	var got3: Array = []
	st3.stage_finished.connect(func(r3: Dictionary) -> void: got3.append(r3))
	st3.finish_stage("abandon")
	var r3: Dictionary = got3[0] if got3.size() > 0 else {}
	t.eq(str(r3.get("outcome", "")), "abandon", "story.abandon_outcome")
	t.eq(str(r3.get("rank", "")), "-", "story.abandon_rank_dash")
	await _close_stage(t, st3)


# ---------------------------------------------------------------------------
# Story defeat: player death schedules finish_stage("defeat") after ~0.9 s
# ---------------------------------------------------------------------------

func _test_story_defeat_by_death(t) -> void:
	var st = await _open_stage(t, "story", 0, 0, 0)
	var p = st.player
	var got: Array = []
	st.stage_finished.connect(func(r: Dictionary) -> void: got.append(r))
	var res: String = p.take_hit({"damage": 1000.0, "attacker": null, "knockback": Vector2(-50.0, -30.0), "parryable": true, "source": "melee"})
	t.eq(res, "dead", "defeat.lethal_hit_returns_dead")
	t.eq(p.is_dead, true, "defeat.player_is_dead")
	t.eq(p.get_state_name(), "dead", "defeat.player_state_dead")
	t.approx(float(p.hp), 0.0, 0.001, "defeat.player_hp_0")
	t.eq(st.finished, false, "defeat.stage_not_finished_immediately")
	t.eq(got.size(), 0, "defeat.no_result_yet")
	var w: int = await t.wait_until(func() -> bool: return st.finished and got.size() == 1, 110)
	t.check(w >= 0, "defeat.finish_stage_fires_after_death_delay", "finished=%s got=%d" % [str(st.finished), got.size()])
	var r: Dictionary = got[0] if got.size() > 0 else {}
	t.eq(str(r.get("outcome", "")), "defeat", "defeat.result_outcome_defeat")
	t.eq(str(r.get("rank", "")), "-", "defeat.result_rank_dash")
	t.eq(str(r.get("mode", "")), "story", "defeat.result_mode_story")
	t.eq(r.get("no_hit", true), false, "defeat.no_hit_false")
	t.approx(float(r.get("damage_taken", 0.0)), 1000.0, 0.001, "defeat.damage_taken_recorded")
	t.approx(Engine.time_scale, 1.0, 0.0001, "defeat.time_scale_restored_1.0")
	t.eq(t.tree.paused, false, "defeat.tree_unpaused")
	await t.physics_frames(5)
	t.eq(got.size(), 1, "defeat.result_emitted_exactly_once")
	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# Training: bounds [356, 924], camera 640, dummy at 760 passive, invincibility
# ---------------------------------------------------------------------------

func _test_training_stage(t) -> void:
	var st = await _open_stage(t, "training", 0, 0, 0)
	var p = st.player
	t.eq(st.mode, "training", "training.mode")
	t.eq(st.training_mode, true, "training.training_mode_true")
	t.eq(st.difficulty, 0, "training.difficulty_0")
	t.eq(st.encounter_active, false, "training.no_encounters")
	t.eq(st.get_player_bounds(), Vector2(356.0, 924.0), "training.player_bounds_356_924")
	t.eq(st.get_enemy_bounds(), Vector2(356.0, 924.0), "training.enemy_bounds_356_924")
	t.approx(float(p.position.x), 440.0, 0.01, "training.player_start_x_440")
	t.check(p.is_on_floor(), "training.player_on_floor")
	await t.frames(4)
	t.approx(float(st.camera.position.x), 640.0, 0.001, "training.camera_fixed_x_640")
	t.approx(float(st.camera.position.y), -72.0, 0.001, "training.camera_y_-72")

	# dummy: ronin at 760, passive
	t.eq(st.get_enemies().size(), 1, "training.dummy_spawned_count_1")
	var dummy = st.get_enemies()[0] if st.get_enemies().size() > 0 else null
	t.check(dummy != null and dummy is Enemy, "training.dummy_exists")
	if dummy != null:
		t.eq(str(dummy.archetype), "ronin", "training.dummy_first_type_ronin")
		t.eq(bool(dummy.passive), true, "training.dummy_passive")
		t.approx(float(dummy.position.x), 760.0, 0.01, "training.dummy_at_x_760")
		var sw: int = await t.wait_until(func() -> bool: return dummy.spawn_timer <= 0.0 and str(dummy.state) != "spawn", 60)
		t.check(sw >= 0, "training.dummy_materialised")
		# passive dummy never attacks or moves
		var saw_attack := false
		for i in 60:
			await t.tree.physics_frame
			if str(dummy.state) in ["windup", "attack", "cast", "dash"]:
				saw_attack = true
		t.eq(saw_attack, false, "training.dummy_never_attacks")
		t.approx(float(dummy.position.x), 760.0, 0.01, "training.dummy_never_moves")
		t.approx(float(p.hp), 100.0, 0.001, "training.passive_dummy_player_hp_100")

	# player invincible
	var ri: String = p.take_hit({"damage": 50.0, "attacker": null, "knockback": Vector2(-100.0, -40.0), "parryable": true, "source": "melee"})
	t.eq(ri, "ignored", "training.take_hit_returns_ignored")
	t.approx(float(p.hp), 100.0, 0.001, "training.hp_stays_100_after_take_hit")
	t.approx(float(st.damage_taken), 0.0, 0.001, "training.damage_taken_stays_0")
	t.eq(p.get_state_name(), "idle", "training.state_stays_idle")

	# heal charge refill every 5 s (fast-forward the refill timer)
	p.heal_charges = 0
	st._training_heal_timer = 4.92
	await t.physics_frames(8)
	t.eq(p.heal_charges, p.max_heal_charges, "training.heal_charges_refilled_by_5s_timer")

	# dummy death + respawn cycle: ronin -> ashigaru after ~0.8 s at x=760
	if dummy != null:
		var ok: bool = dummy.take_hit(p, {"damage": 999.0, "posture_damage": 0.0, "knockback": Vector2.ZERO, "hitstun": 0.1, "kind": "ultimate", "heavy": true})
		t.eq(ok, true, "training.dummy_can_be_killed")
		t.eq(st.kills, 1, "training.kill_counted_once")
		t.eq(st.get_enemies().size(), 0, "training.no_living_enemy_after_dummy_death")
		var rw: int = await t.wait_until(func() -> bool: return st.get_enemies().size() == 1, 90)
		t.check(rw >= 0, "training.dummy_respawns", "frames=%d" % rw)
		t.check(rw >= 35 and rw <= 65, "training.dummy_respawn_after_about_0.8s", "frames=%d" % rw)
		var d2 = st.get_enemies()[0] if st.get_enemies().size() > 0 else null
		if d2 != null:
			t.eq(str(d2.archetype), "ashigaru", "training.second_dummy_type_ashigaru")
			t.eq(bool(d2.passive), true, "training.second_dummy_passive")
			t.approx(float(d2.position.x), 760.0, 0.01, "training.second_dummy_at_x_760")

	# abandon result
	var got: Array = []
	st.stage_finished.connect(func(r: Dictionary) -> void: got.append(r))
	st.finish_stage("abandon")
	await t.frames(2)
	t.eq(got.size(), 1, "training.abandon_emits_once")
	var r: Dictionary = got[0] if got.size() > 0 else {}
	t.eq(str(r.get("outcome", "")), "abandon", "training.abandon_outcome")
	t.eq(str(r.get("mode", "")), "training", "training.abandon_mode_training")
	t.eq(str(r.get("rank", "")), "-", "training.abandon_rank_dash")
	t.eq(int(r.get("wave", -1)), 0, "training.abandon_wave_0")
	await _close_stage(t, st)


# ---------------------------------------------------------------------------
# Endless: bounds, fixed camera, scaling opts, wave 1 spawn, scaled wave 11
# ---------------------------------------------------------------------------

func _test_endless_stage(t) -> void:
	# --- wave 1 ---
	var st = await _open_stage(t, "endless", 0, 0, 0, 1)
	var p = st.player
	t.eq(st.mode, "endless", "endless.mode")
	t.eq(st.chapter, 0, "endless.chapter_0")
	t.eq(st.difficulty, 0, "endless.difficulty_0")
	t.eq(st.wave_current, 1, "endless.wave_current_1")
	t.eq(st.wave_total, 0, "endless.wave_total_0")
	t.eq(str(st.wave_label), "WAVE 1", "endless.wave_label_wave_1")
	t.eq(st.get_player_bounds(), Vector2(356.0, 924.0), "endless.player_bounds_356_924")
	t.eq(st.get_enemy_bounds(), Vector2(356.0, 924.0), "endless.enemy_bounds_356_924")
	t.approx(float(p.position.x), 440.0, 0.01, "endless.player_start_x_440")
	await t.frames(4)
	t.approx(float(st.camera.position.x), 640.0, 0.001, "endless.camera_fixed_x_640")
	t.approx(float(st.camera.position.y), -72.0, 0.001, "endless.camera_y_-72")

	var o1: Dictionary = st.endless_scaling_opts(1)
	t.check(absf(float(o1.hp_mult) - 1.0) < 0.0001 and absf(float(o1.damage_mult) - 1.0) < 0.0001 and absf(float(o1.speed_mult) - 1.0) < 0.0001 and absf(float(o1.souls_mult) - 1.0) < 0.0001, "endless.scaling_opts_wave1_all_1.0", str(o1))
	var o10: Dictionary = st.endless_scaling_opts(10)
	t.check(absf(float(o10.hp_mult) - 1.675) < 0.0001 and absf(float(o10.damage_mult) - 1.27) < 0.0001 and absf(float(o10.speed_mult) - 1.072) < 0.0001 and absf(float(o10.souls_mult) - 1.45) < 0.0001, "endless.scaling_opts_wave10_exact", str(o10))
	var o40: Dictionary = st.endless_scaling_opts(40)
	t.check(absf(float(o40.hp_mult) - 3.925) < 0.0001 and absf(float(o40.damage_mult) - 2.17) < 0.0001 and absf(float(o40.speed_mult) - 1.20) < 0.0001 and absf(float(o40.souls_mult) - 2.95) < 0.0001, "endless.scaling_opts_wave40_speed_capped_exact", str(o40))

	# first wave spawns naturally after ~0.8 s + telegraph: 2 unscaled ashigaru
	var sw: int = await t.wait_until(func() -> bool: return st.get_enemies().size() >= 1, 160)
	t.check(sw >= 0, "endless.wave1_first_spawn_arrives", "frames=%d" % sw)
	var e1 = st.get_enemies()[0] if st.get_enemies().size() > 0 else null
	t.check(e1 != null and e1 is Enemy and not (e1 is Boss), "endless.wave1_spawn_is_normal_enemy")
	if e1 != null:
		t.eq(str(e1.archetype), "ashigaru", "endless.wave1_first_type_ashigaru")
		t.approx(float(e1.max_hp), 48.0, 0.001, "endless.wave1_enemy_unscaled_max_hp_48")
		t.approx(float(e1.stat_damage), 14.0, 0.001, "endless.wave1_enemy_unscaled_damage_14")
		t.eq(int(e1.souls), 18, "endless.wave1_enemy_unscaled_souls_18")
		t.eq(bool(e1.elite), false, "endless.wave1_not_elite")
		t.eq(int(st.wave_current), 1, "endless.wave_current_still_1")
	var sw2: int = await t.wait_until(func() -> bool: return st.get_enemies().size() >= 2, 40)
	t.check(sw2 >= 0, "endless.wave1_second_enemy_spawns")
	var all_ash := true
	for en in st.get_enemies():
		if str(en.archetype) != "ashigaru":
			all_ash = false
	t.check(all_ash, "endless.wave1_composition_two_ashigaru")
	await _close_stage(t, st)

	# --- starting at wave 11: every spawn is scaled ---
	var st2 = await _open_stage(t, "endless", 0, 0, 0, 11)
	t.eq(st2.wave_current, 11, "endless.start_wave_11_honoured")
	t.eq(str(st2.wave_label), "WAVE 11", "endless.wave_label_wave_11")
	t.eq(st2.chapter, 0, "endless.wave11_chapter_0_for_scaling")
	var nw: int = await t.wait_until(func() -> bool: return st2.get_enemies().size() >= 1, 160)
	t.check(nw >= 0, "endless.wave11_first_spawn_arrives", "frames=%d" % nw)
	var e11 = st2.get_enemies()[0] if st2.get_enemies().size() > 0 else null
	if e11 != null:
		# wave 11 pool (n <= 12) = [ronin, shinobi, sohei, archer, brute]; index (0*2+11) % 5 = 1 -> shinobi
		t.eq(str(e11.archetype), "shinobi", "endless.wave11_first_type_shinobi")
		t.approx(float(e11.max_hp), 87.5, 0.001, "endless.wave11_spawn_hp_scaled_50x1.75_87.5")
		t.approx(float(e11.hp), 87.5, 0.001, "endless.wave11_spawn_hp_current_87.5")
		t.approx(float(e11.stat_damage), 14.0, 0.001, "endless.wave11_spawn_base_damage_14")
		t.approx(float(e11.damage_mult), 1.3, 0.001, "endless.wave11_spawn_damage_mult_1.3")
		t.approx(float(e11.speed_mult), 1.08, 0.001, "endless.wave11_spawn_speed_mult_1.08")
		t.check(absf(float(e11.move_speed) - 153.36) < 0.01, "endless.wave11_spawn_speed_scaled_142x1.08", "move_speed=%s" % str(e11.move_speed))
		t.eq(int(e11.souls), 42, "endless.wave11_spawn_souls_scaled_28x1.5_42")
		t.eq(bool(e11.elite), false, "endless.wave11_spawn_not_elite")
	# direct spawns in endless also receive the current-wave scaling
	var d_ash = st2.spawn_enemy("ashigaru", 520.0, {"passive": true})
	t.approx(float(d_ash.max_hp), 84.0, 0.001, "endless.direct_spawn_ashigaru_scaled_48x1.75_84")
	t.approx(float(d_ash.damage_mult), 1.3, 0.001, "endless.direct_spawn_ashigaru_damage_mult_1.3")
	t.approx(float(d_ash.speed_mult), 1.08, 0.001, "endless.direct_spawn_ashigaru_speed_mult_1.08")
	t.approx(float(d_ash.souls_mult), 1.5, 0.001, "endless.direct_spawn_ashigaru_souls_mult_1.5")
	t.approx(float(d_ash.stat_damage), 14.0, 0.001, "endless.direct_spawn_ashigaru_base_damage_14")
	t.eq(int(d_ash.souls), 27, "endless.direct_spawn_ashigaru_souls_scaled_18x1.5_27")
	var d_boss = st2.spawn_enemy("boss_aorashi", 700.0)
	t.check(d_boss is Boss, "endless.direct_spawn_boss_is_Boss")
	if d_boss is Boss:
		# boss base HP (balance pass: aorashi 860) * wave-11 hp_mult 1.75 = 1505
		t.approx(float(d_boss.max_hp), 1505.0, 0.001, "endless.direct_spawn_boss_scaled_860x1.75_1505")
		t.approx(float(d_boss.max_hp), float(GameData.ENEMIES["boss_aorashi"].hp) * 1.75, 0.001, "endless.direct_spawn_boss_scaled_matches_formula")
		t.approx(float(d_boss.damage_mult), 1.3, 0.001, "endless.direct_spawn_boss_damage_mult_1.3")
		t.eq(str(d_boss.boss_id), "boss_aorashi", "endless.direct_spawn_boss_id")
	var got2: Array = []
	st2.stage_finished.connect(func(r: Dictionary) -> void: got2.append(r))
	st2.finish_stage("defeat")
	var r2: Dictionary = got2[0] if got2.size() > 0 else {}
	t.eq(str(r2.get("outcome", "")), "defeat", "endless.defeat_outcome")
	t.eq(str(r2.get("mode", "")), "endless", "endless.defeat_mode_endless")
	t.eq(int(r2.get("wave", -1)), 11, "endless.result_wave_equals_wave_current_11")
	t.eq(str(r2.get("rank", "")), "-", "endless.result_rank_dash")
	t.eq(int(r2.get("chapter", -1)), 0, "endless.result_chapter_0")
	await _close_stage(t, st2)


# ---------------------------------------------------------------------------
# Boss stage (ch0 s4): Boss scene, fields, HUD, single death callbacks
# ---------------------------------------------------------------------------

func _test_boss_stage(t) -> void:
	var st = await _open_stage(t, "story", 0, 4, 0)
	var p = st.player
	var fx = st.fx
	t.eq(st.mode, "story", "boss_stage.mode_story")
	t.eq(st.stage_index, 4, "boss_stage.stage_index_4")
	t.eq(st.get_player_bounds(), Vector2(40.0, 1240.0), "boss_stage.exploration_bounds_40_1240")
	var floor_body = st.get_node_or_null("Floor")
	if floor_body != null:
		for c in floor_body.get_children():
			if c is CollisionShape2D and c.shape is RectangleShape2D:
				t.check((c.shape as RectangleShape2D).size == Vector2(1280.0 + 800.0, 120.0), "boss_stage.floor_matches_width_1280")
				break

	var boss = st.spawn_enemy("boss_aorashi", 700.0)
	t.check(boss is Boss and boss is Enemy and boss is CharacterBody2D, "boss_stage.spawn_enemy_returns_Boss_CharacterBody2D")
	if boss == null:
		await _close_stage(t, st)
		return
	t.eq(bool(boss.is_boss), true, "boss_stage.is_boss_true")
	t.eq(str(boss.boss_id), "boss_aorashi", "boss_stage.boss_id")
	t.eq(str(boss.archetype), "boss_aorashi", "boss_stage.archetype")
	t.eq(str(boss.display_name), "竹林の主・青嵐", "boss_stage.display_name")
	t.eq(int(boss.phase), 1, "boss_stage.phase_1")
	t.eq(bool(boss.broken), false, "boss_stage.broken_false")
	t.approx(float(boss.broken_timer), 0.0, 0.001, "boss_stage.broken_timer_0")
	t.approx(float(boss.max_hp), 860.0, 0.001, "boss_stage.max_hp_860")
	t.approx(float(boss.hp), 860.0, 0.001, "boss_stage.hp_860")
	t.approx(float(boss.max_hp), float(GameData.ENEMIES["boss_aorashi"].hp) * GameData.boss_hp_mult(0, 0), 0.001, "boss_stage.max_hp_matches_stats_formula")
	t.approx(float(boss.max_posture), 110.0, 0.001, "boss_stage.max_posture_110")
	t.approx(float(boss.posture), 0.0, 0.001, "boss_stage.posture_0")
	t.eq(boss.collision_layer, 4, "boss_stage.boss_body_layer_3")
	t.eq(boss.collision_mask, 2, "boss_stage.boss_body_mask_world")
	t.check(st.boss == boss, "boss_stage.stage_boss_points_to_boss")
	t.check(float(boss.spawn_timer) > 0.0, "boss_stage.boss_spawn_timer_positive")
	t.check(boss.has_method("on_parried"), "boss_stage.boss_has_on_parried")
	t.eq(Audio.get_current_track(), "bgm_boss", "boss_stage.bgm_boss_playing")

	# HUD boss bar binding
	await t.frames(3)
	t.check(st.hud._ui_boss == boss, "boss_stage.hud_ui_boss_bound", "_ui_boss=%s" % str(st.hud._ui_boss))
	t.check(float(st.hud._boss_alpha) > 0.0, "boss_stage.hud_boss_alpha_ramps_up")

	# materialise (spawn_duration 0.8 s)
	var sw: int = await t.wait_until(func() -> bool: return boss.spawn_timer <= 0.0 and str(boss.state) != "spawn", 90)
	t.check(sw >= 0, "boss_stage.boss_materialises", "state=%s timer=%s" % [str(boss.state), str(boss.spawn_timer)])
	t.check(sw >= 40, "boss_stage.boss_spawn_duration_about_0.8s", "frames=%d" % sw)
	await t.physics_frames(2)
	t.check(boss.is_on_floor(), "boss_stage.boss_on_floor", "pos=%s" % str(boss.position))

	# broken (BREAK) state takes 1.35x damage (balance pass): 100 -> 135 HP lost, no phase change yet
	boss.broken = true
	var hp_before_break_hit: float = float(boss.hp)
	var ok_brk: bool = boss.take_hit(p, {"damage": 100.0, "posture_damage": 0.0, "knockback": Vector2.ZERO, "hitstun": 0.1, "kind": "light", "heavy": false})
	boss.broken = false
	t.eq(ok_brk, true, "boss_stage.broken_hit_applied")
	t.approx(hp_before_break_hit - float(boss.hp), 135.0, 0.001, "boss_stage.broken_damage_multiplier_1.35", "hp %s -> %s" % [str(hp_before_break_hit), str(boss.hp)])
	t.eq(int(boss.phase), 1, "boss_stage.broken_hit_keeps_phase_1")

	# kill the boss in one huge hit: Stage.on_enemy_died + on_boss_died each once
	t.clear_fx(fx)
	var sfx0: int = t.sfx_serial()
	var tok0: int = int(st._hitstop_token)
	var shake_before: float = float(st._shake)
	var ok: bool = boss.take_hit(p, {"damage": 999999.0, "posture_damage": 0.0, "knockback": Vector2.ZERO, "hitstun": 0.1, "kind": "ultimate", "heavy": true})
	t.eq(ok, true, "boss_stage.lethal_hit_returns_true")
	t.eq(bool(boss.alive), false, "boss_stage.boss_alive_false")
	t.approx(float(boss.hp), 0.0, 0.001, "boss_stage.boss_hp_0")
	t.eq(str(boss.state), "death", "boss_stage.boss_state_death")
	t.eq(st.kills, 1, "boss_stage.kills_incremented_once")
	t.eq(int(st._hitstop_token) - tok0, 1, "boss_stage.boss_death_hitstop_once")
	t.approx(Engine.time_scale, 0.05, 0.0001, "boss_stage.boss_death_hitstop_time_scale_0.05")
	t.check(float(st._shake) > shake_before and float(st._shake) <= float(st.max_shake) + 0.001, "boss_stage.boss_death_shake_applied", "before=%.3f after=%.3f" % [shake_before, float(st._shake)])
	t.check(fx._flash_active == true, "boss_stage.boss_death_screen_flash_once")
	var types: Dictionary = t.fx_types(fx)
	# death_burst = ring + hit_spark; Stage.on_boss_died shockwave = 2 rings
	t.check(int(types.get("hit_spark", 0)) == 1 and int(types.get("ring", 0)) == 3 and fx._effects.size() == 4, "boss_stage.boss_death_fx_single_owner_counts", "types=%s" % str(types))
	t.eq(t.fx_label_texts(fx).size(), 0, "boss_stage.boss_death_no_labels")
	t.eq(t.sfx_serial() - sfx0, 1, "boss_stage.boss_death_plays_sfx_boss_die_once", "delta=%d" % (t.sfx_serial() - sfx0))

	# duplicate callbacks are ignored
	st.on_boss_died(boss)
	st.on_enemy_died(boss)
	t.eq(st.kills, 1, "boss_stage.repeat_callbacks_do_not_increment_kills")
	t.eq(int(st._hitstop_token) - tok0, 1, "boss_stage.repeat_callbacks_no_extra_hitstop")
	t.eq(fx._effects.size(), 4, "boss_stage.repeat_callbacks_no_extra_fx")
	t.eq(t.sfx_serial() - sfx0, 1, "boss_stage.repeat_callbacks_no_extra_sfx")
	var rf: int = await t.wait_until(func() -> bool: return is_equal_approx(Engine.time_scale, 1.0), 40)
	t.check(rf >= 0 and rf <= 16, "boss_stage.boss_death_hitstop_restores_time_scale", "frames=%d" % rf)
	# boss freed after its death animation (~1.2 s)
	var freed: int = -1
	for i in 140:
		await t.tree.physics_frame
		if not is_instance_valid(boss):
			freed = i + 1
			break
	t.check(freed >= 0, "boss_stage.boss_freed_within_140_frames")
	t.check(freed >= 55 and freed <= 105, "boss_stage.boss_freed_after_about_1.2s", "frames=%d" % freed)
	await _close_stage(t, st)

	# --- all 5 bosses load through the Boss scene and set their fields ---
	var st2 = await _open_stage(t, "training", 0, 0, 0)
	for key in BOSS_KEYS:
		var b = st2.spawn_enemy(key, 700.0)
		var is_b: bool = b is Boss and b is CharacterBody2D
		t.check(is_b, "bosses.%s_loads_as_Boss_CharacterBody2D" % key, "got %s" % str(b))
		if b == null:
			continue
		var src: Dictionary = GameData.ENEMIES[key]
		var bad: Array = []
		if str(b.boss_id) != key:
			bad.append("boss_id=%s" % str(b.boss_id))
		if str(b.archetype) != key:
			bad.append("archetype=%s" % str(b.archetype))
		if bool(b.is_boss) != true:
			bad.append("is_boss")
		if str(b.display_name) != str(src.name):
			bad.append("display_name=%s" % str(b.display_name))
		if int(b.phase) != 1 or bool(b.broken) != false:
			bad.append("phase/broken")
		if not (float(b.max_posture) > 0.0):
			bad.append("max_posture")
		var exp_hp: float = float(GameData.enemy_stats(key, 0, 0, false).hp)
		if absf(float(b.max_hp) - exp_hp) > 0.001 or absf(float(b.hp) - exp_hp) > 0.001:
			bad.append("hp=%s want %s" % [str(b.max_hp), str(exp_hp)])
		if not b.has_method("on_parried") or not b.has_method("take_hit"):
			bad.append("methods")
		if b.collision_layer != 4 or b.collision_mask != 2:
			bad.append("collision %d/%d" % [b.collision_layer, b.collision_mask])
		t.check(bad.is_empty(), "bosses.%s_fields_match" % key, "; ".join(bad))
	await _close_stage(t, st2)


# ---------------------------------------------------------------------------
# HUD pause overlay: pause action, resume, retry (no stage_finished), abandon
# ---------------------------------------------------------------------------

func _test_pause_flow(t) -> void:
	var st = await _open_stage(t, "story", 0, 0, 0)
	var hud = st.hud
	var got: Array = []
	st.stage_finished.connect(func(r: Dictionary) -> void: got.append(r))
	t.check(hud.has_signal("retry_requested"), "pause.hud_has_retry_requested")
	t.check(hud.has_signal("abandon_requested"), "pause.hud_has_abandon_requested")
	t.eq(hud.process_mode, Node.PROCESS_MODE_ALWAYS, "pause.hud_process_mode_always")
	t.eq(hud.layer, 10, "pause.hud_layer_10")
	var overlay = hud.get_node_or_null("PauseOverlay")
	t.check(overlay is Control, "pause.overlay_node_exists")
	if overlay is Control:
		t.eq((overlay as Control).visible, false, "pause.overlay_hidden_initially")
		t.check((overlay as Control).theme != null, "pause.overlay_has_theme")
		t.check((overlay as Control).anchor_right == 1.0 and (overlay as Control).anchor_bottom == 1.0, "pause.overlay_full_rect")
	var center = hud.get_node_or_null("PauseOverlay/PauseCenter")
	var panel = hud.get_node_or_null("PauseOverlay/PauseCenter/PausePanel")
	var box = hud.get_node_or_null("PauseOverlay/PauseCenter/PausePanel/PauseMargin/PauseBox")
	var btn_box = hud.get_node_or_null("PauseOverlay/PauseCenter/PausePanel/PauseMargin/PauseBox/PauseButtons")
	t.check(center is CenterContainer, "pause.overlay_center_container")
	t.check(panel is PanelContainer, "pause.overlay_panel_container")
	t.check(box is VBoxContainer, "pause.overlay_vbox_container")
	t.check(btn_box is VBoxContainer, "pause.overlay_button_container")
	var resume_btn = hud.get_node_or_null("PauseOverlay/PauseCenter/PausePanel/PauseMargin/PauseBox/PauseButtons/Resume")
	var retry_btn = hud.get_node_or_null("PauseOverlay/PauseCenter/PausePanel/PauseMargin/PauseBox/PauseButtons/Retry")
	var abandon_btn = hud.get_node_or_null("PauseOverlay/PauseCenter/PausePanel/PauseMargin/PauseBox/PauseButtons/Abandon")
	t.check(resume_btn is Button and (resume_btn as Button).text == "再開", "pause.resume_button_label")
	t.check(retry_btn is Button and (retry_btn as Button).text == "最初から", "pause.retry_button_label")
	t.check(abandon_btn is Button and (abandon_btn as Button).text == "タイトルへ", "pause.abandon_button_label")
	if not (resume_btn is Button and retry_btn is Button and abandon_btn is Button):
		await _close_stage(t, st)
		return

	# --- open the pause overlay through the real "pause" input action ---
	var ev_open := InputEventAction.new()
	ev_open.action = "pause"
	ev_open.pressed = true
	Input.parse_input_event(ev_open)
	await t.frames(3)
	t.eq(hud.is_pause_open(), true, "pause.pause_action_opens_overlay", "overlay_open=%s paused=%s" % [str(hud.is_pause_open()), str(t.tree.paused)])
	t.eq(t.tree.paused, true, "pause.opening_pauses_tree")
	t.check((overlay as Control).visible == true, "pause.overlay_visible_when_open")
	t.check(t.tree.root.gui_get_focus_owner() == resume_btn, "pause.resume_button_grabs_focus_on_open", "focus=%s" % str(t.tree.root.gui_get_focus_owner()))
	# release the synthetic action so it does not repeat
	var ev_rel := InputEventAction.new()
	ev_rel.action = "pause"
	ev_rel.pressed = false
	Input.parse_input_event(ev_rel)
	await t.frames(1)
	t.eq(hud.is_pause_open(), true, "pause.pause_release_does_not_close_overlay")

	# --- resume via the button ---
	(resume_btn as Button).pressed.emit()
	await t.frames(2)
	t.eq(hud.is_pause_open(), false, "pause.resume_button_closes_overlay")
	t.eq(t.tree.paused, false, "pause.resume_button_unpauses_tree")
	t.check((overlay as Control).visible == false, "pause.overlay_hidden_after_resume")
	t.eq(st.finished, false, "pause.resume_keeps_stage_running")

	# --- toggle with pause action twice: open then close ---
	Input.parse_input_event(ev_open)
	await t.frames(3)
	t.eq(hud.is_pause_open(), true, "pause.second_pause_action_opens")
	t.eq(t.tree.paused, true, "pause.second_open_pauses")
	Input.parse_input_event(ev_open)
	await t.frames(3)
	t.eq(hud.is_pause_open(), false, "pause.pause_action_while_open_closes_overlay")
	t.eq(t.tree.paused, false, "pause.pause_action_close_unpauses")
	Input.parse_input_event(ev_rel)
	await t.frames(2)

	# --- retry button: emits retry_requested, stage finished without stage_finished ---
	var retry_fired: Array = []
	hud.retry_requested.connect(func() -> void: retry_fired.append(true))
	hud._open_pause()
	await t.frames(2)
	t.eq(hud.is_pause_open(), true, "pause.direct_open_for_retry")
	(retry_btn as Button).pressed.emit()
	await t.frames(3)
	t.eq(retry_fired.size(), 1, "pause.retry_button_emits_retry_requested_once")
	t.eq(t.tree.paused, false, "pause.retry_button_unpauses_tree")
	t.eq(st.finished, true, "pause.retry_marks_stage_finished_no_result")
	t.eq(got.size(), 0, "pause.retry_does_not_emit_stage_finished")
	await _close_stage(t, st)

	# --- abandon button: emits abandon_requested -> finish_stage("abandon") once ---
	var st2 = await _open_stage(t, "story", 0, 0, 0)
	var hud2 = st2.hud
	var got2: Array = []
	st2.stage_finished.connect(func(r2: Dictionary) -> void: got2.append(r2))
	var ab_fired: Array = []
	hud2.abandon_requested.connect(func() -> void: ab_fired.append(true))
	hud2._open_pause()
	await t.frames(2)
	t.eq(t.tree.paused, true, "pause.second_stage_paused_for_abandon")
	var ab_btn = hud2.get_node_or_null("PauseOverlay/PauseCenter/PausePanel/PauseMargin/PauseBox/PauseButtons/Abandon")
	if ab_btn is Button:
		(ab_btn as Button).pressed.emit()
	await t.frames(3)
	t.eq(ab_fired.size(), 1, "pause.abandon_button_emits_abandon_requested_once")
	t.eq(t.tree.paused, false, "pause.abandon_unpauses_tree")
	t.eq(got2.size(), 1, "pause.abandon_emits_stage_finished_once")
	var r: Dictionary = got2[0] if got2.size() > 0 else {}
	t.eq(str(r.get("outcome", "")), "abandon", "pause.abandon_result_outcome")
	t.eq(str(r.get("rank", "")), "-", "pause.abandon_result_rank_dash")
	t.eq(st2.finished, true, "pause.abandon_stage_finished_flag")
	await _close_stage(t, st2)


# ---------------------------------------------------------------------------
# GameRoot routing: menus, story start/result, retry, next, endless, training
# ---------------------------------------------------------------------------

func _victory_result() -> Dictionary:
	return {
		"outcome": "victory", "mode": "story", "chapter": 0, "stage_index": 0, "difficulty": 0,
		"wave": 0, "time": 12.0, "kills": 3, "max_combo": 5, "parries": 1, "perfect_dodges": 1,
		"damage_taken": 0.0, "no_hit": true, "rank": "S", "stance_id": "shippu",
	}


func _test_game_root_routing(t) -> void:
	var game = t.tree.root.get_node("Game")
	game.reset_save(false)
	game.load_game()
	var main_res = load("res://scenes/main.tscn")
	var gr = (main_res as PackedScene).instantiate()
	t.host.add_child(gr)
	await t.frames(3)
	await t.physics_frames(2)

	t.check(gr.current_screen is TitleScreen, "root.title_screen_on_ready", "got %s" % str(gr.current_screen))
	t.check(gr.current_screen != null and gr.current_screen.get("root") == gr, "root.title_screen_root_backref")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.title_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.title_tree_unpaused")
	t.check(gr.stage == null, "root.title_no_stage")
	t.check(gr.current_screen != null and gr.current_screen.theme != null, "root.title_screen_has_theme")

	# --- sequential menu screens ---
	var menu_seq := [
		["show_story_select", "story_select_screen", "StorySelectScreen"],
		["show_upgrade", "upgrade_screen", "UpgradeScreen"],
		["show_records", "records_screen", "RecordsScreen"],
		["show_settings", "settings_screen", "SettingsScreen"],
		["show_title", "title_screen", "TitleScreen"],
	]
	for item in menu_seq:
		gr.call(str(item[0]))
		await t.frames(3)
		var cur = gr.current_screen
		var cls_ok: bool = cur != null and cur.get_class() == "Control" and _script_file(cur) == "%s.gd" % str(item[1])
		t.check(cls_ok, "root.%s_shows_%s" % [str(item[0]), str(item[2])], "screen script=%s" % (_script_file(cur) if cur != null else "null"))
		t.check(cur != null and cur is Control and cur.get("root") == gr and cur.is_inside_tree(), "root.%s_screen_valid_bound" % str(item[0]))
		t.check(gr.current_screen != null and gr.current_screen.theme != null, "root.%s_screen_has_theme" % str(item[0]))
		t.eq(gr.get_child_count(), 1, "root.%s_only_one_child_after_clear" % str(item[0]))
		t.approx(Engine.time_scale, 1.0, 0.0001, "root.%s_time_scale_1.0" % str(item[0]))
		t.eq(t.tree.paused, false, "root.%s_not_paused" % str(item[0]))

	# --- start story stage ---
	gr.start_stage("story", 0, 0, 0)
	await t.frames(2)
	await t.physics_frames(3)
	var st = gr.stage
	t.check(st is Stage and gr.current_screen == st, "root.start_story_creates_Stage_screen", "stage=%s screen=%s" % [str(st), str(gr.current_screen)])
	t.check(gr.last_stage_config == {"mode": "story", "chapter": 0, "stage_index": 0, "difficulty": 0}, "root.last_stage_config_recorded", str(gr.last_stage_config))
	if st != null:
		t.eq(st.root, gr, "root.stage_root_backref")
		t.eq(st.mode, "story", "root.story_stage_mode")
		t.eq(st.chapter, 0, "root.story_stage_chapter_0")
		t.eq(st.stage_index, 0, "root.story_stage_index_0")
		t.eq(int(game.selected_chapter), 0, "root.story_sets_selected_chapter")
		t.eq(int(game.selected_difficulty), 0, "root.story_sets_selected_difficulty")
		t.check(st.player.is_on_floor(), "root.story_stage_player_on_floor")
	t.eq(gr.get_child_count(), 1, "root.story_stage_only_child")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.story_stage_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.story_stage_tree_unpaused")

	# --- victory -> record_stage_clear -> ResultScreen with enriched souls ---
	var old_stage_id: int = st.get_instance_id() if st != null else 0
	gr._on_stage_finished(_victory_result())
	await t.frames(3)
	var rs = gr.current_screen
	t.check(rs is ResultScreen, "root.victory_shows_ResultScreen", "got %s" % str(rs))
	t.check(gr.stage == null, "root.victory_clears_stage_ref")
	# 60 base * 1.4 (S) + 30 no_hit = 114
	t.eq(int(game.get_souls()), 114, "root.victory_souls_114")
	t.eq(str(game.best_stage_rank(0, 0, 0)), "S", "root.victory_rank_saved_S")
	if rs != null and rs is ResultScreen:
		t.eq(int(rs.result.get("souls_earned", -1)), 114, "root.result_enriched_souls_earned_114")
		t.eq(rs.result.get("first_clear", false), true, "root.result_enriched_first_clear_true")
		t.check((rs.result.get("achievements", []) as Array).has("first_blood"), "root.result_enriched_achievements", str(rs.result.get("achievements", [])))
		t.check(rs.root == gr, "root.result_screen_root_backref")
	t.check(old_stage_id != 0 and not is_instance_id_valid(old_stage_id), "root.old_stage_freed_after_result")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.victory_result_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.victory_result_tree_unpaused")
	t.eq(gr.get_child_count(), 1, "root.victory_result_only_child")

	# --- retry_stage ---
	gr.retry_stage()
	await t.frames(2)
	await t.physics_frames(2)
	var st_retry = gr.stage
	t.check(st_retry is Stage and gr.current_screen == st_retry, "root.retry_stage_creates_new_Stage")
	if st_retry != null:
		t.eq(st_retry.mode, "story", "root.retry_stage_mode")
		t.eq(st_retry.chapter, 0, "root.retry_stage_chapter")
		t.eq(st_retry.stage_index, 0, "root.retry_stage_index")
	t.check(st_retry != null and st_retry.get_instance_id() != old_stage_id, "root.retry_stage_is_new_instance")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.retry_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.retry_tree_unpaused")

	# --- next_stage after story victory on 0_0 (unlocked 0_1) ---
	gr.next_stage()
	await t.frames(2)
	await t.physics_frames(2)
	var st_next = gr.stage
	t.check(st_next is Stage, "root.next_stage_creates_Stage")
	if st_next != null:
		t.eq(st_next.mode, "story", "root.next_stage_mode_story")
		t.eq(st_next.chapter, 0, "root.next_stage_chapter_0")
		t.eq(st_next.stage_index, 1, "root.next_stage_index_1")
	t.eq(gr.get_child_count(), 1, "root.next_stage_only_child")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.next_stage_time_scale_1.0")

	# --- endless start + result enriched by record_endless ---
	gr.start_stage("endless", 0, 0, 0)
	await t.frames(2)
	await t.physics_frames(2)
	var st_end = gr.stage
	t.check(st_end is Stage and gr.current_screen == st_end, "root.start_endless_creates_Stage")
	if st_end != null:
		t.eq(st_end.mode, "endless", "root.endless_stage_mode")
	t.eq(str(gr.last_stage_config.get("mode", "")), "endless", "root.endless_last_stage_config")
	var souls_before: int = game.get_souls()
	gr._on_stage_finished({"mode": "endless", "outcome": "defeat", "wave": 12, "kills": 5, "time": 20.0, "difficulty": 0, "max_combo": 7, "parries": 2, "perfect_dodges": 1, "damage_taken": 30.0, "no_hit": false, "rank": "-", "chapter": 0, "stage_index": 0})
	await t.frames(3)
	var rs2 = gr.current_screen
	t.check(rs2 is ResultScreen, "root.endless_result_shows_ResultScreen", "got %s" % str(rs2))
	# wave 12 -> 12*6 + 5 = 77
	t.eq(game.get_souls() - souls_before, 77, "root.endless_souls_added_77")
	t.eq(int(game.save_data.endless_best_wave), 12, "root.endless_best_wave_12")
	if rs2 != null and rs2 is ResultScreen:
		t.eq(int(rs2.result.get("souls_earned", -1)), 77, "root.endless_result_enriched_souls_earned_77")
		t.eq(int(rs2.result.get("wave", -1)), 12, "root.endless_result_wave_12")
		t.eq(rs2.result.get("new_best", false), true, "root.endless_result_new_best_true")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.endless_result_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.endless_result_unpaused")

	# next_stage from an endless result retries endless
	gr.next_stage()
	await t.frames(2)
	await t.physics_frames(2)
	var st_end2 = gr.stage
	t.check(st_end2 is Stage and st_end2.mode == "endless", "root.next_stage_from_endless_retries_endless", "mode=%s" % (str(st_end2.mode) if st_end2 != null else "null"))
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.endless_retry_time_scale_1.0")

	# --- training abandon returns to title, records nothing ---
	var souls_train_before: int = game.get_souls()
	var kills_train_before: int = int(game.save_data.stats.kills)
	gr.start_stage("training")
	await t.frames(2)
	await t.physics_frames(2)
	var st_train = gr.stage
	t.check(st_train is Stage and st_train.mode == "training" and st_train.training_mode == true, "root.start_training_creates_training_Stage")
	gr._on_stage_finished({"mode": "training", "outcome": "abandon", "wave": 0, "time": 5.0, "kills": 9, "max_combo": 9, "parries": 9, "perfect_dodges": 9, "damage_taken": 0.0, "no_hit": true, "rank": "-", "chapter": 0, "stage_index": 0})
	await t.frames(3)
	t.check(gr.current_screen is TitleScreen, "root.training_abandon_returns_to_title", "got %s" % str(gr.current_screen))
	t.check(gr.stage == null, "root.training_abandon_clears_stage")
	t.eq(game.get_souls(), souls_train_before, "root.training_abandon_no_souls_recorded")
	t.eq(int(game.save_data.stats.kills), kills_train_before, "root.training_abandon_does_not_record_kills")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.training_abandon_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.training_abandon_tree_unpaused")

	# --- story defeat through the root -> record_defeat -> ResultScreen ---
	gr.start_stage("story", 0, 1, 0)
	await t.frames(2)
	await t.physics_frames(2)
	gr._on_stage_finished({"outcome": "defeat", "mode": "story", "chapter": 0, "stage_index": 1, "difficulty": 0, "wave": 0, "time": 8.0, "kills": 1, "max_combo": 2, "parries": 0, "perfect_dodges": 0, "damage_taken": 100.0, "no_hit": false, "rank": "-", "stance_id": "shippu"})
	await t.frames(3)
	t.check(gr.current_screen is ResultScreen, "root.story_defeat_shows_ResultScreen", "got %s" % str(gr.current_screen))
	t.eq(int(game.save_data.stats.deaths), 1, "root.story_defeat_recorded_deaths_1")
	t.eq(str(game.best_stage_rank(0, 1, 0)), "-", "root.story_defeat_no_rank_saved")
	if gr.current_screen is ResultScreen:
		t.eq(gr.current_screen.result.get("outcome", ""), "defeat", "root.story_defeat_result_outcome")
		t.check(not gr.current_screen.result.has("souls_earned"), "root.story_defeat_result_has_no_souls_earned")
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.story_defeat_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.story_defeat_tree_unpaused")

	# --- clean free ---
	gr.queue_free()
	await t.frames(4)
	t.approx(Engine.time_scale, 1.0, 0.0001, "root.after_free_time_scale_1.0")
	t.eq(t.tree.paused, false, "root.after_free_tree_unpaused")
	t.eq(t.host.get_child_count(), 0, "root.all_root_children_freed", "remaining=%d" % t.host.get_child_count())


func _script_file(node) -> String:
	if node == null or not (node is Object) or not is_instance_valid(node):
		return ""
	var scr = node.get_script()
	if scr == null:
		return ""
	return str(scr.resource_path).get_file()
