extends RefCounted
## Suite 3: Game autoload — save defaults, settings validation (9 keys),
## merge/migration, persistence, upgrades, stances, stage-clear/endless/defeat
## recording, achievements, reset_save, format_time and helper APIs.
## Covers CONTRACT_V2 §7.3 and V1 §3.

const DEFAULT_SETTINGS := {
	"master_volume": 0.8, "music_volume": 0.65, "sfx_volume": 0.8,
	"screen_shake": true, "damage_numbers": true, "fullscreen": false,
	"reduce_motion": false, "particles": true, "vibration": true,
}
const BOOL_KEYS := ["screen_shake", "damage_numbers", "fullscreen", "reduce_motion", "particles", "vibration"]
const VOL_KEYS := ["master_volume", "music_volume", "sfx_volume"]
const ALL_KEYS := ["master_volume", "music_volume", "sfx_volume", "screen_shake", "damage_numbers", "fullscreen", "reduce_motion", "particles", "vibration"]

var _settings_sig: Array = []
var _progress_sig: Array = []


func run(t) -> void:
	t.begin_suite("game_save")
	var game = t.tree.root.get_node("Game")
	t.eq(str(game.save_path), "user://tmp_test_save.json", "game.tests_use_tmp_save_path")
	if str(game.save_path) != "user://tmp_test_save.json":
		t.fail("game.abort_save_isolation", "refusing to run Game tests against %s" % str(game.save_path))
		return

	_settings_sig.append(0)
	_progress_sig.append(0)
	var cs := func() -> void: _settings_sig[0] = int(_settings_sig[0]) + 1
	var cp := func() -> void: _progress_sig[0] = int(_progress_sig[0]) + 1
	game.settings_changed.connect(cs)
	game.progress_changed.connect(cp)

	await _test_defaults(t, game)
	await _test_settings(t, game)
	await _test_load_merge(t, game)
	await _test_souls_upgrades(t, game)
	await _test_stances(t, game)
	await _test_stage_clear(t, game)
	await _test_endless_defeat_training(t, game)
	await _test_achievements(t, game)
	await _test_reset(t, game)
	await _test_helpers(t, game)

	if game.settings_changed.is_connected(cs):
		game.settings_changed.disconnect(cs)
	if game.progress_changed.is_connected(cp):
		game.progress_changed.disconnect(cp)


# ---------------------------------------------------------------------------
func _test_defaults(t, game) -> void:
	game.reset_save(false)
	var sd: Dictionary = game.save_data
	t.eq(int(sd.version), 1, "game.default_version_1")
	t.eq(int(sd.souls), 0, "game.default_souls_0")
	t.check(sd.upgrades is Dictionary and (sd.upgrades as Dictionary).is_empty(), "game.default_upgrades_empty")
	t.eq(int(sd.unlocked_chapters), 1, "game.default_unlocked_chapters_1")
	t.check(sd.cleared is Dictionary and (sd.cleared as Dictionary).size() == 25, "game.default_cleared_25_keys", "size %d" % ((sd.cleared as Dictionary).size() if sd.cleared is Dictionary else -1))
	var cleared_bad: Array = []
	for ch in 5:
		for s in 5:
			var k := "%d_%d" % [ch, s]
			var e = (sd.cleared as Dictionary).get(k, null)
			if not (e is Dictionary) or e.get("normal") != null or e.get("shura") != null or not e.has("normal") or not e.has("shura"):
				cleared_bad.append(k)
	t.check(cleared_bad.is_empty(), "game.default_cleared_entries_normal_shura_null", str(cleared_bad))
	t.eq(str(sd.selected_stance), "shippu", "game.default_selected_stance_shippu")
	t.eq(sd.unlocked_stances, ["shippu"], "game.default_unlocked_stances_shippu")
	t.eq(int(sd.endless_best_wave), 0, "game.default_endless_best_wave_0")
	var shura_bad: Array = []
	for ch in 5:
		if (sd.shura_cleared as Dictionary).get(str(ch), null) != false:
			shura_bad.append(str(ch))
	t.check(shura_bad.is_empty(), "game.default_shura_cleared_5_false", str(shura_bad))

	var st: Dictionary = sd.settings
	t.eq(st.size(), 9, "game.default_settings_count_9")
	var st_bad: Array = []
	for k in DEFAULT_SETTINGS.keys():
		if not st.has(k) or st[k] != DEFAULT_SETTINGS[k]:
			st_bad.append("%s: expected %s got %s" % [k, str(DEFAULT_SETTINGS[k]), str(st.get(k, "<missing>"))])
	t.check(st_bad.is_empty(), "game.default_settings_values_exact", "; ".join(st_bad))
	t.check(st.get("reduce_motion") == false and st.get("particles") == true and st.get("vibration") == true, "game.default_new_accessibility_keys")

	var stats_expected := {"kills": 0, "parries": 0, "perfect_dodges": 0, "deaths": 0, "stage_clears": 0, "max_combo": 0, "play_seconds": 0.0, "total_souls": 0, "stages_cleared": 0}
	var stats_bad: Array = []
	for k in stats_expected.keys():
		if (sd.stats as Dictionary).get(k, null) != stats_expected[k]:
			stats_bad.append(k)
	t.check(stats_bad.is_empty() and (sd.stats as Dictionary).size() == 9, "game.default_stats_values", str(stats_bad))
	t.check(sd.achievements is Dictionary and (sd.achievements as Dictionary).is_empty(), "game.default_achievements_empty")


# ---------------------------------------------------------------------------
func _test_settings(t, game) -> void:
	game.reset_save(false)
	t.eq(game.get_setting("reduce_motion"), false, "settings.get_setting_reduce_motion_default_false")
	t.eq(game.get_setting("particles"), true, "settings.get_setting_particles_default_true")
	t.eq(game.get_setting("vibration"), true, "settings.get_setting_vibration_default_true")
	t.eq(game.get_setting("no_such_key", 42), 42, "settings.get_setting_missing_returns_default")

	# accept all 9 keys
	var accept_bad: Array = []
	var before_sig: int = int(_settings_sig[0])
	for k in BOOL_KEYS:
		game.set_setting(k, not bool(DEFAULT_SETTINGS[k]))
		if bool(game.get_setting(k, null)) != (not bool(DEFAULT_SETTINGS[k])):
			accept_bad.append(k)
	for k in VOL_KEYS:
		game.set_setting(k, 0.25)
		if absf(float(game.get_setting(k, -1.0)) - 0.25) > 0.0001:
			accept_bad.append(k)
	t.check(accept_bad.is_empty(), "settings.set_setting_accepts_all_9_keys", str(accept_bad))
	t.eq(int(_settings_sig[0]) - before_sig, 9, "settings.settings_changed_emitted_per_accept")

	# reject wrong types for bool keys
	var sig0: int = int(_settings_sig[0])
	game.set_setting("reduce_motion", false)
	var sig1: int = int(_settings_sig[0])
	game.set_setting("reduce_motion", 1)
	game.set_setting("reduce_motion", 0)
	game.set_setting("reduce_motion", "true")
	game.set_setting("reduce_motion", NAN)
	game.set_setting("reduce_motion", null)
	game.set_setting("reduce_motion", [true])
	t.check(game.get_setting("reduce_motion") == false, "settings.bool_key_rejects_int_string_nan_null_array")
	t.eq(int(_settings_sig[0]), sig1, "settings.rejected_bool_writes_do_not_emit")
	t.check(sig1 > sig0, "settings.valid_write_emits_once")

	# reject wrong types for volume keys
	game.set_setting("music_volume", 0.4)
	var sig2: int = int(_settings_sig[0])
	game.set_setting("music_volume", true)
	game.set_setting("music_volume", "0.5")
	game.set_setting("music_volume", NAN)
	game.set_setting("music_volume", INF)
	game.set_setting("music_volume", [0.5])
	game.set_setting("music_volume", {"v": 0.5})
	t.approx(float(game.get_setting("music_volume")), 0.4, 0.0001, "settings.volume_key_rejects_bool_string_nan_inf_array")
	t.eq(int(_settings_sig[0]), sig2, "settings.rejected_volume_writes_do_not_emit")

	# unknown key ignored, not added to settings
	game.set_setting("bogus_key", 123)
	t.check(not (game.save_data.settings as Dictionary).has("bogus_key"), "settings.unknown_key_ignored")

	# volume clamp
	game.set_setting("master_volume", 1.7)
	t.approx(float(game.get_setting("master_volume")), 1.0, 0.0001, "settings.volume_clamped_high_to_1")
	game.set_setting("master_volume", -0.5)
	t.approx(float(game.get_setting("master_volume")), 0.0, 0.0001, "settings.volume_clamped_low_to_0")

	# signal order/count with progress
	var p0: int = int(_progress_sig[0])
	var s0: int = int(_settings_sig[0])
	game.set_setting("sfx_volume", 0.7)
	t.eq(int(_settings_sig[0]) - s0, 1, "settings.set_setting_emits_settings_changed")
	game.apply_settings()
	t.eq(int(_settings_sig[0]) - s0, 2, "settings.apply_settings_emits_settings_changed")

	# get_audio_volume
	game.reset_save(false)
	t.approx(game.get_audio_volume("master"), 0.8, 0.0001, "settings.get_audio_volume_master_default")
	t.approx(game.get_audio_volume("music"), 0.65, 0.0001, "settings.get_audio_volume_music_default")
	t.approx(game.get_audio_volume("sfx"), 0.8, 0.0001, "settings.get_audio_volume_sfx_default")
	t.approx(game.get_audio_volume("other"), 1.0, 0.0001, "settings.get_audio_volume_unknown_1")

	# persisted through save_game
	game.set_setting("reduce_motion", true)
	game.set_setting("master_volume", 0.35)
	# Mutate only the in-memory copy; load_game() must bring back the disk value.
	game.save_data.settings["master_volume"] = 0.99
	game.save_data.settings["reduce_motion"] = false
	game.load_game()
	t.approx(float(game.get_setting("master_volume")), 0.35, 0.0001, "settings.change_persisted_to_disk")
	t.eq(game.get_setting("reduce_motion"), true, "settings.reduce_motion_persisted_to_disk")


# ---------------------------------------------------------------------------
func _write_save_text(t, game, text: String) -> void:
	var f: FileAccess = FileAccess.open(str(game.save_path), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()


func _test_load_merge(t, game) -> void:
	# --- old partial save (missing new keys, unknown keys) ---
	var old_save := {
		"version": 1,
		"souls": 123,
		"settings": {"master_volume": 0.5, "screen_shake": false, "bogus_setting": true},
		"cleared": {"0_0": {"normal": {"rank": "A", "time": 12.5, "clears": 2}}},
		"stats": {"kills": 5},
		"unlocked_stances": ["shippu", "gouken"],
		"selected_stance": "gouken",
		"unknown_top": {"x": 1},
	}
	_write_save_text(t, game, JSON.stringify(old_save))
	game.load_game()
	var sd: Dictionary = game.save_data
	t.eq(int(sd.souls), 123, "merge.partial_save_keeps_souls")
	var st: Dictionary = sd.settings
	t.eq(st.size(), 9, "merge.missing_new_setting_keys_filled_9_total")
	t.approx(float(st.get("master_volume", -1.0)), 0.5, 0.0001, "merge.keeps_saved_volume")
	t.eq(st.get("screen_shake"), false, "merge.keeps_saved_bool")
	t.approx(float(st.get("music_volume", -1.0)), 0.65, 0.0001, "merge.new_key_music_volume_default")
	t.eq(st.get("reduce_motion"), false, "merge.new_key_reduce_motion_default_false")
	t.eq(st.get("particles"), true, "merge.new_key_particles_default_true")
	t.eq(st.get("vibration"), true, "merge.new_key_vibration_default_true")
	t.check(not st.has("bogus_setting"), "merge.unknown_nested_setting_dropped")
	t.check(not sd.has("unknown_top"), "merge.unknown_top_level_key_dropped")
	t.check((sd.cleared as Dictionary).size() == 25 and (sd.cleared as Dictionary).has("4_4"), "merge.cleared_filled_to_25_keys")
	var rec = (sd.cleared as Dictionary)["0_0"].normal
	t.check(rec is Dictionary and str(rec.get("rank", "")) == "A" and absf(float(rec.get("time", 0.0)) - 12.5) < 0.001 and int(rec.get("clears", 0)) == 2, "merge.keeps_partial_clear_record", str(rec))
	t.check((sd.cleared as Dictionary)["0_0"].shura == null and (sd.cleared as Dictionary)["0_1"].normal == null, "merge.fills_missing_record_keys_null")
	t.eq(int((sd.stats as Dictionary).get("kills", -1)), 5, "merge.keeps_partial_stat")
	t.eq(int((sd.stats as Dictionary).get("deaths", -1)), 0, "merge.missing_stat_defaults_0")
	t.eq(sd.unlocked_stances, ["shippu", "gouken"], "merge.unlocked_stances_preserved_ordered")
	t.eq(str(sd.selected_stance), "gouken", "merge.selected_stance_valid_unlocked_kept")

	# --- wrong types / clamps / junk ---
	var junk_save := {
		"version": 1,
		"souls": "lots",
		"upgrades": {"attack": 99, "vitality": -3, "bogus": 2},
		"unlocked_chapters": 99,
		"selected_stance": "tsukuyomi",
		"unlocked_stances": ["shippu", "bogus", 7],
		"endless_best_wave": -10,
		"shura_cleared": {"0": "yes", "1": true},
		"settings": {"master_volume": "loud", "music_volume": 5.0, "reduce_motion": "no", "particles": false},
		"stats": {"kills": "many", "play_seconds": "long"},
		"cleared": {"0_0": {"normal": {"rank": "Z", "time": "bad", "clears": 0}}, "bad": 5},
		"achievements": {"first_blood": true, "bogus": true, "chapter_1": "yes"},
	}
	_write_save_text(t, game, JSON.stringify(junk_save))
	game.load_game()
	var jd: Dictionary = game.save_data
	t.eq(int(jd.souls), 0, "junk.wrong_typed_souls_falls_back_0")
	t.eq(game.upgrade_level("attack"), 5, "junk.upgrade_level_clamped_to_max")
	t.eq(game.upgrade_level("vitality"), 0, "junk.negative_upgrade_clamped_0")
	t.check(not (jd.upgrades as Dictionary).has("bogus"), "junk.unknown_upgrade_dropped")
	t.eq(int(jd.unlocked_chapters), 5, "junk.unlocked_chapters_clamped_5")
	t.eq(str(jd.selected_stance), "shippu", "junk.locked_selected_stance_falls_back_shippu")
	t.eq(jd.unlocked_stances, ["shippu"], "junk.unlocked_stances_cleaned_ordered")
	t.eq(int(jd.endless_best_wave), 0, "junk.negative_endless_best_clamped_0")
	var jsc: Dictionary = jd.shura_cleared
	t.check(jsc.get("0") == false and jsc.get("1") == true and jsc.get("4") == false, "junk.shura_cleared_type_checked", str(jsc))
	var jst: Dictionary = jd.settings
	t.approx(float(jst.master_volume), 0.8, 0.0001, "junk.invalid_master_volume_default")
	t.approx(float(jst.music_volume), 1.0, 0.0001, "junk.music_volume_clamped_1")
	t.eq(jst.reduce_motion, false, "junk.invalid_bool_setting_default_false")
	t.eq(jst.particles, false, "junk.valid_bool_setting_kept")
	t.eq(int((jd.stats as Dictionary).kills), 0, "junk.invalid_stat_default_0")
	t.approx(float((jd.stats as Dictionary).play_seconds), 0.0, 0.0001, "junk.invalid_play_seconds_default_0")
	t.check((jd.cleared as Dictionary)["0_0"].normal == null, "junk.invalid_rank_record_rejected")
	t.check((jd.cleared as Dictionary).size() == 25, "junk.cleared_all_25_keys_present")
	t.check((jd.achievements as Dictionary).has("first_blood") and (jd.achievements as Dictionary).size() == 1 and not (jd.achievements as Dictionary).has("bogus"), "junk.achievements_only_known_true_ids", str(jd.achievements))

	# --- corrupt / non-dictionary / empty saves ---
	var corrupt_cases := {"{{{not json": "corrupt_json", "[1,2,3]": "json_array", "": "empty_file", "\"str\"": "json_string"}
	for txt in corrupt_cases.keys():
		_write_save_text(t, game, str(txt))
		game.load_game()
		var cd: Dictionary = game.save_data
		var ok: bool = int(cd.get("souls", -1)) == 0 and (cd.get("cleared", {}) as Dictionary).size() == 25 and (cd.get("settings", {}) as Dictionary).size() == 9 and int(cd.get("unlocked_chapters", -1)) == 1 and (cd.get("achievements", {"x": 1}) as Dictionary).is_empty()
		t.check(ok, "corrupt.%s_falls_back_to_defaults" % str(corrupt_cases[txt]), "not defaults")

	# --- missing file ---
	var gp: String = ProjectSettings.globalize_path(str(game.save_path))
	if FileAccess.file_exists(str(game.save_path)):
		DirAccess.remove_absolute(gp)
	game.load_game()
	t.check(int(game.save_data.souls) == 0 and (game.save_data.cleared as Dictionary).size() == 25, "save.missing_file_gives_defaults")

	# --- round trip / atomic temp cleanup ---
	game.reset_save(false)
	game.add_souls(500)
	t.eq(game.buy_upgrade("attack"), true, "save.buy_attack_for_roundtrip")
	t.eq(game.buy_upgrade("heal"), true, "save.buy_heal_for_roundtrip")
	game.set_setting("reduce_motion", true)
	game.unlock_achievement("first_blood")
	game.save_game()
	t.check(not FileAccess.file_exists(str(game.save_path) + ".tmp"), "save.tmp_file_removed_after_rename")
	game.save_data["souls"] = 1
	game.save_data["upgrades"] = {}
	game.save_data["settings"]["reduce_motion"] = false
	game.save_data["achievements"] = {}
	game.load_game()
	t.eq(game.get_souls(), 310, "save.roundtrip_souls")
	t.eq(game.upgrade_level("attack"), 1, "save.roundtrip_attack_level")
	t.eq(game.upgrade_level("heal"), 1, "save.roundtrip_heal_level")
	t.eq(game.get_setting("reduce_motion"), true, "save.roundtrip_setting")
	t.check((game.save_data.achievements as Dictionary).has("first_blood"), "save.roundtrip_achievement")
	var f2: FileAccess = FileAccess.open(str(game.save_path), FileAccess.READ)
	var txt2: String = f2.get_as_text() if f2 != null else ""
	if f2 != null:
		f2.close()
	var parsed = JSON.parse_string(txt2)
	t.check(parsed is Dictionary, "save.file_is_valid_json_dictionary")


# ---------------------------------------------------------------------------
func _test_souls_upgrades(t, game) -> void:
	game.reset_save(false)
	var p0: int = int(_progress_sig[0])
	game.add_souls(10)
	t.eq(game.get_souls(), 10, "souls.add_souls_adds")
	t.eq(int(game.save_data.stats.total_souls), 10, "souls.total_souls_tracks_positive")
	t.eq(int(_progress_sig[0]) - p0, 1, "souls.add_souls_emits_progress")
	game.add_souls(-50)
	t.eq(game.get_souls(), 0, "souls.add_souls_clamps_at_0")
	t.eq(int(game.save_data.stats.total_souls), 10, "souls.negative_add_does_not_reduce_total_souls")

	# add_souls does not save by itself (reset_save persisted souls 0)
	game.add_souls(7)
	game.load_game()
	t.eq(game.get_souls(), 0, "souls.add_souls_does_not_persist_by_itself")

	# soul_hoarder at 3000
	game.reset_save(false)
	game.add_souls(2999)
	t.check(not (game.save_data.achievements as Dictionary).has("soul_hoarder"), "souls.no_soul_hoarder_below_3000")
	game.add_souls(1)
	t.check((game.save_data.achievements as Dictionary).has("soul_hoarder"), "souls.soul_hoarder_unlocked_at_3000")

	# buy_upgrade costs / deduction / max level
	game.reset_save(false)
	t.eq(game.upgrade_level("vitality"), 0, "upgrade.initial_level_0")
	t.eq(game.upgrade_cost("vitality"), 70, "upgrade.vitality_cost_70")
	t.eq(game.upgrade_cost("bogus"), -1, "upgrade.unknown_cost_-1")
	t.eq(game.upgrade_level("bogus"), 0, "upgrade.unknown_level_0")
	t.eq(game.buy_upgrade("vitality"), false, "upgrade.buy_fails_with_0_souls")
	t.eq(game.buy_upgrade("bogus"), false, "upgrade.buy_unknown_fails")
	game.add_souls(69)
	t.eq(game.buy_upgrade("vitality"), false, "upgrade.buy_fails_when_1_short")
	t.eq(game.get_souls(), 69, "upgrade.failed_buy_does_not_deduct")
	game.add_souls(1)
	var p1: int = int(_progress_sig[0])
	t.eq(game.buy_upgrade("vitality"), true, "upgrade.buy_succeeds_with_exact_souls")
	t.eq(game.get_souls(), 0, "upgrade.souls_deducted_70")
	t.eq(game.upgrade_level("vitality"), 1, "upgrade.level_incremented")
	t.eq(int(_progress_sig[0]) - p1, 1, "upgrade.buy_emits_progress_once")
	t.eq(game.upgrade_cost("vitality"), 105, "upgrade.next_cost_105")
	game.load_game()
	t.eq(game.upgrade_level("vitality"), 1, "upgrade.buy_persisted")
	t.eq(game.get_souls(), 0, "upgrade.buy_souls_persisted")

	# max level: vitality 70,105,140,175,210 = 700
	game.reset_save(false)
	game.add_souls(1000)
	var spent := 0
	for i in 5:
		var c: int = game.upgrade_cost("vitality")
		spent += c
		t.eq(game.buy_upgrade("vitality"), true, "upgrade.vitality_buy_level_%d" % (i + 1))
	t.eq(game.upgrade_level("vitality"), 5, "upgrade.vitality_reaches_max_5")
	t.eq(spent, 700, "upgrade.vitality_total_spent_700")
	t.eq(game.get_souls(), 300, "upgrade.souls_after_maxing_vitality")
	t.eq(game.upgrade_cost("vitality"), -1, "upgrade.maxed_cost_-1")
	t.eq(game.buy_upgrade("vitality"), false, "upgrade.buy_at_max_fails")
	t.eq(game.upgrade_level("vitality"), 5, "upgrade.level_stays_5_at_max")
	t.eq(game.get_souls(), 300, "upgrade.failed_max_buy_keeps_souls")


# ---------------------------------------------------------------------------
func _test_stances(t, game) -> void:
	game.reset_save(false)
	t.eq(game.is_stance_unlocked("shippu"), true, "stance.shippu_unlocked_initially")
	t.eq(game.is_stance_unlocked("tsukuyomi"), false, "stance.tsukuyomi_locked_initially")
	t.eq(game.is_stance_unlocked("gouken"), false, "stance.gouken_locked_initially")
	t.eq(game.select_stance("tsukuyomi"), false, "stance.select_locked_fails")
	t.eq(game.select_stance("bogus"), false, "stance.select_unknown_fails")
	t.eq(str(game.selected_stance().id), "shippu", "stance.selected_stance_returns_dict")
	t.eq(game.select_stance("shippu"), true, "stance.select_shippu_true")
	game.save_data["unlocked_stances"] = ["shippu", "tsukuyomi"]
	var p0: int = int(_progress_sig[0])
	t.eq(game.select_stance("tsukuyomi"), true, "stance.select_unlocked_tsukuyomi_true")
	t.eq(str(game.save_data.selected_stance), "tsukuyomi", "stance.selected_stance_updated")
	t.eq(str(game.selected_stance().id), "tsukuyomi", "stance.selected_stance_dict_updated")
	t.eq(int(_progress_sig[0]) - p0, 1, "stance.select_emits_progress")
	t.eq(str(GameData.STANCES[game.selected_stance().id].name), "月読", "stance.selected_dict_matches_table")
	game.load_game()
	t.eq(str(game.save_data.selected_stance), "tsukuyomi", "stance.selected_persisted")
	t.eq(game.save_data.unlocked_stances, ["shippu", "tsukuyomi"], "stance.unlocked_list_persisted")


# ---------------------------------------------------------------------------
func _result(rank: String, no_hit: bool, time_s: float, kills: int = 3, max_combo: int = 5, parries: int = 1, dodges: int = 2) -> Dictionary:
	return {
		"outcome": "victory", "mode": "story", "rank": rank, "no_hit": no_hit, "time": time_s,
		"kills": kills, "max_combo": max_combo, "parries": parries, "perfect_dodges": dodges,
		"damage_taken": 0.0 if no_hit else 20.0, "wave": 0, "stance_id": "shippu",
	}


func _test_stage_clear(t, game) -> void:
	game.reset_save(false)
	# unlock checks on fresh save
	t.eq(game.is_chapter_unlocked(0), true, "unlock.chapter_0_unlocked_fresh")
	t.eq(game.is_chapter_unlocked(1), false, "unlock.chapter_1_locked_fresh")
	t.eq(game.is_stage_unlocked(0, 0), true, "unlock.stage_0_0_unlocked_fresh")
	t.eq(game.is_stage_unlocked(0, 1), false, "unlock.stage_0_1_locked_fresh")
	t.eq(game.is_stage_unlocked(1, 0), false, "unlock.stage_1_0_locked_fresh")
	t.eq(game.is_stage_unlocked(0, 5), false, "unlock.stage_idx_5_false")
	t.eq(game.is_stage_unlocked(0, -1), false, "unlock.stage_idx_-1_false")
	t.eq(game.best_stage_rank(0, 0, 0), "-", "unlock.best_rank_fresh_dash")
	t.eq(game.is_shura_unlocked(0), false, "unlock.shura_locked_fresh")

	# --- first clear ch0 s0, rank S, no_hit ---
	var out: Dictionary = game.record_stage_clear(0, 0, 0, _result("S", true, 10.0))
	t.eq(int(out.souls_earned), 114, "clear.souls_earned_S_nohit_114")
	t.eq(game.get_souls(), 114, "clear.souls_added_114")
	t.eq(out.first_clear, true, "clear.first_clear_true")
	t.eq(out.new_best, true, "clear.new_best_true")
	t.eq(out.unlocked, [], "clear.no_unlocks_for_standard_stage")
	t.eq(out.ended_story, false, "clear.ended_story_false")
	t.check((out.achievements as Array).has("first_blood") and (out.achievements as Array).has("untouchable"), "clear.achievements_first_blood_and_untouchable", str(out.achievements))
	var need_keys := ["outcome", "mode", "chapter", "stage_index", "difficulty", "rank", "time", "no_hit", "kills", "max_combo", "parries", "perfect_dodges", "damage_taken", "wave", "stance_id", "souls_earned", "first_clear", "new_best", "achievements", "unlocked", "ended_story"]
	var missing_keys: Array = []
	for k in need_keys:
		if not out.has(k):
			missing_keys.append(k)
	t.check(missing_keys.is_empty(), "clear.returned_dict_has_all_keys", str(missing_keys))
	var rec = game.save_data.cleared["0_0"].normal
	t.check(rec is Dictionary and str(rec.rank) == "S" and absf(float(rec.time) - 10.0) < 0.001 and int(rec.clears) == 1, "clear.record_saved_rank_S", str(rec))
	t.eq(game.best_stage_rank(0, 0, 0), "S", "clear.best_rank_S")
	t.eq(game.is_stage_unlocked(0, 1), true, "clear.next_stage_unlocked")
	t.eq(game.is_stage_unlocked(0, 2), false, "clear.stage_after_next_still_locked")
	t.eq(game.is_chapter_unlocked(1), false, "clear.next_chapter_still_locked")
	var stats: Dictionary = game.save_data.stats
	t.check(int(stats.stage_clears) == 1 and int(stats.kills) == 3 and int(stats.parries) == 1 and int(stats.perfect_dodges) == 2 and int(stats.max_combo) == 5 and absf(float(stats.play_seconds) - 10.0) < 0.001 and int(stats.stages_cleared) == 1, "clear.stats_accumulated", str(stats))

	# --- worse rank: no new best, clears counter increments ---
	var out2: Dictionary = game.record_stage_clear(0, 0, 0, _result("C", false, 50.0))
	t.eq(int(out2.souls_earned), 60, "clear.worse_rank_souls_60")
	t.eq(out2.first_clear, false, "clear.repeat_first_clear_false")
	t.eq(out2.new_best, false, "clear.worse_rank_new_best_false")
	t.eq(out2.achievements, [], "clear.repeat_no_new_achievements")
	var rec2 = game.save_data.cleared["0_0"].normal
	t.check(str(rec2.rank) == "S" and int(rec2.clears) == 2 and absf(float(rec2.time) - 10.0) < 0.001, "clear.worse_rank_keeps_best_and_counts_clears", str(rec2))
	# better rank
	var out3: Dictionary = game.record_stage_clear(0, 0, 0, _result("SS", false, 40.0))
	t.eq(out3.new_best, true, "clear.better_rank_new_best_true")
	var rec3 = game.save_data.cleared["0_0"].normal
	t.check(str(rec3.rank) == "SS" and int(rec3.clears) == 3 and absf(float(rec3.time) - 40.0) < 0.001, "clear.better_rank_updates_record", str(rec3))
	t.eq(game.best_stage_rank(0, 0, 0), "SS", "clear.best_rank_updated_SS")
	t.eq(int(out3.souls_earned), 90, "clear.SS_nohit_false_90")
	t.eq(int(game.save_data.stats.stage_clears), 3, "clear.stage_clears_counts_repeats")
	t.eq(int(game.save_data.stats.stages_cleared), 1, "clear.stages_cleared_distinct_normal")

	# --- ch0 boss stage (0,4): unlock ch1 + shura + tsukuyomi ---
	var outb: Dictionary = game.record_stage_clear(0, 4, 0, _result("A", false, 30.0))
	t.eq(int(outb.souls_earned), 325, "clear.boss_c0_A_souls_325")
	t.eq(outb.unlocked, ["第二章 紅蓮の城門 解放", "修羅の道 解放", "型『月読』解放"], "clear.boss_c0_unlock_labels_exact_order")
	t.eq(int(game.save_data.unlocked_chapters), 2, "clear.boss_c0_unlocks_chapter_2")
	t.eq(game.is_chapter_unlocked(1), true, "clear.chapter_1_now_unlocked")
	t.eq(game.is_stage_unlocked(1, 0), true, "clear.chapter_1_stage_0_unlocked")
	t.eq(game.is_shura_unlocked(0), true, "clear.shura_unlocked_after_c0_boss")
	t.eq(game.is_shura_unlocked(1), false, "clear.shura_ch1_still_locked")
	t.eq(game.is_stance_unlocked("tsukuyomi"), true, "clear.tsukuyomi_unlocked_after_c0_boss")
	t.eq(game.is_stance_unlocked("gouken"), false, "clear.gouken_still_locked_after_c0_boss")
	t.check((outb.achievements as Array).has("chapter_1"), "clear.boss_c0_grants_chapter_1_achievement", str(outb.achievements))
	t.eq(game.save_data.shura_cleared["0"], false, "clear.normal_boss_leaves_shura_cleared_false")
	t.eq(game.is_chapter_unlocked(2), false, "clear.chapter_2_still_locked")

	# --- ch0 boss shura (difficulty 1) ---
	var outs: Dictionary = game.record_stage_clear(0, 4, 1, _result("S", false, 60.0))
	t.eq(int(outs.souls_earned), 582, "clear.boss_c0_shura_S_souls_582")
	t.eq(outs.unlocked, [], "clear.shura_repeat_no_unlock_labels")
	t.eq(game.save_data.shura_cleared["0"], true, "clear.shura_cleared_ch0_true")
	t.check((outs.achievements as Array).has("shura_slayer"), "clear.shura_grants_shura_slayer", str(outs.achievements))
	t.eq(game.best_stage_rank(0, 4, 1), "S", "clear.shura_best_rank_saved")
	t.eq(game.best_stage_rank(0, 4, 0), "A", "clear.normal_best_rank_kept_separate")

	# --- ch1 boss normal: unlock ch2 + gouken (all stances) ---
	var outb2: Dictionary = game.record_stage_clear(1, 4, 0, _result("B", false, 45.0))
	t.eq(outb2.unlocked, ["第三章 氷刃の谷 解放", "修羅の道 解放", "型『剛剣』解放"], "clear.boss_c1_unlock_labels_exact_order")
	t.eq(int(game.save_data.unlocked_chapters), 3, "clear.boss_c1_unlocks_chapter_3")
	t.eq(game.is_stance_unlocked("gouken"), true, "clear.gouken_unlocked_after_c1_boss")
	t.eq(game.is_shura_unlocked(1), true, "clear.shura_ch1_unlocked_after_boss")
	var ach2: Array = outb2.achievements
	t.check(ach2.has("chapter_2") and ach2.has("all_stances"), "clear.boss_c1_grants_chapter_2_and_all_stances", str(ach2))

	# --- soul upgrade multiplier on souls earned ---
	game.reset_save(false)
	game.add_souls(100)
	t.eq(game.buy_upgrade("soul"), true, "clear.buy_soul_upgrade_for_multiplier")
	var out_m: Dictionary = game.record_stage_clear(1, 0, 0, _result("B", false, 20.0))
	# base ch1 s0 = 60+25 = 85; 85*1.1 = 93.5; *1.1 (soul lv1) = 102.85 -> 103
	t.eq(int(out_m.souls_earned), 103, "clear.soul_upgrade_multiplies_reward_103")

	# --- parry achievements via accumulated stats ---
	game.reset_save(false)
	game.save_data.stats.parries = 99
	var out_p: Dictionary = game.record_stage_clear(0, 0, 0, _result("S", false, 5.0, 1, 2, 1, 0))
	t.check((out_p.achievements as Array).has("parry_adept"), "clear.parry_adept_at_100_parries", str(out_p.achievements))
	t.check(not (out_p.achievements as Array).has("parry_master"), "clear.parry_master_not_yet_at_100")
	var out_c: Dictionary = game.record_stage_clear(0, 1, 0, {"outcome": "victory", "mode": "story", "rank": "C", "no_hit": false, "time": 5.0, "kills": 0, "max_combo": 100, "parries": 200, "perfect_dodges": 0, "damage_taken": 1.0})
	var ac: Array = out_c.achievements
	t.check(ac.has("parry_master") and ac.has("combo_50") and ac.has("combo_100"), "clear.parry_master_combo50_combo100", str(ac))

	# --- ending (ch4 s4) ---
	game.reset_save(false)
	var out_e: Dictionary = game.record_stage_clear(4, 4, 0, _result("S", true, 100.0))
	t.eq(out_e.ended_story, true, "clear.ch4_boss_ended_story_true")
	t.check((out_e.unlocked as Array).has("修羅の道 解放") and not (out_e.unlocked as Array).has("型『月読』解放"), "clear.ch4_boss_unlock_labels_without_chapter_or_stance", str(out_e.unlocked))
	var no_next_chapter := true
	for lab in out_e.unlocked:
		if str(lab).contains("解放") and str(lab).contains("章"):
			no_next_chapter = false
	t.check(no_next_chapter, "clear.ch4_boss_no_next_chapter_label", str(out_e.unlocked))
	# base ch4 boss = 360 * 1.4 + 30 = 534
	t.eq(int(out_e.souls_earned), 534, "clear.ch4_boss_souls_534")
	t.check((out_e.achievements as Array).has("chapter_5") and (out_e.achievements as Array).has("first_blood"), "clear.ch4_boss_grants_chapter_5", str(out_e.achievements))

	# --- shura-only clear does not unlock the next stage ---
	game.reset_save(false)
	game.record_stage_clear(0, 0, 1, _result("S", false, 10.0))
	t.eq(game.is_stage_unlocked(0, 1), false, "clear.shura_only_does_not_unlock_next_stage")
	t.eq(game.best_stage_rank(0, 0, 1), "S", "clear.shura_only_best_rank_shura")
	t.eq(game.best_stage_rank(0, 0, 0), "-", "clear.shura_only_normal_rank_dash")

	# returned dict is a copy (does not mutate the input result)
	var input_r: Dictionary = _result("S", false, 1.0)
	game.record_stage_clear(0, 0, 0, input_r)
	t.check(not input_r.has("souls_earned"), "clear.input_result_dict_not_mutated")


# ---------------------------------------------------------------------------
func _test_endless_defeat_training(t, game) -> void:
	game.reset_save(false)
	var out: Dictionary = game.record_endless(12, {"kills": 5, "time": 20.0, "difficulty": 0, "max_combo": 7, "parries": 2, "perfect_dodges": 3})
	t.eq(int(out.souls_earned), 77, "endless.wave12_kills5_souls_77")
	t.eq(out.new_best, true, "endless.first_new_best_true")
	t.eq(int(out.wave), 12, "endless.returned_wave_12")
	t.eq(out.unlocked, [], "endless.unlocked_empty")
	t.check((out.achievements as Array).has("endless_10"), "endless.endless_10_unlocked_at_wave12", str(out.achievements))
	t.eq(int(game.save_data.endless_best_wave), 12, "endless.endless_best_wave_12")
	t.eq(game.get_souls(), 77, "endless.souls_added_77")
	var st: Dictionary = game.save_data.stats
	t.check(int(st.kills) == 5 and int(st.parries) == 2 and int(st.perfect_dodges) == 3 and int(st.max_combo) == 7 and absf(float(st.play_seconds) - 20.0) < 0.001, "endless.stats_accumulated", str(st))

	var out2: Dictionary = game.record_endless(8, {"kills": 2, "time": 5.0, "difficulty": 0})
	t.eq(out2.new_best, false, "endless.lower_wave_new_best_false")
	t.eq(int(game.save_data.endless_best_wave), 12, "endless.best_wave_kept_12")
	t.eq(int(out2.souls_earned), 50, "endless.wave8_kills2_souls_50")

	var out3: Dictionary = game.record_endless(30, {"kills": 200, "time": 100.0, "difficulty": 1})
	# bonus = min(200,150)=150; (30*6+150)=330; *2.0 shura = 660
	t.eq(int(out3.souls_earned), 660, "endless.wave30_shura_kills_capped_souls_660")
	t.eq(out3.new_best, true, "endless.wave30_new_best_true")
	t.check((out3.achievements as Array).has("endless_30") and not (out3.achievements as Array).has("endless_10"), "endless.endless_30_new_only", str(out3.achievements))
	t.eq(int(game.save_data.endless_best_wave), 30, "endless.best_wave_30")

	var out4: Dictionary = game.record_endless(0, {})
	t.eq(int(out4.wave), 1, "endless.wave_clamped_to_1")
	t.eq(int(out4.souls_earned), 6, "endless.wave1_no_kills_souls_6")
	t.eq(out4.new_best, false, "endless.wave1_not_new_best_after_30")

	# --- record_defeat ---
	game.reset_save(false)
	var d: Dictionary = game.record_defeat({"time": 5.0, "kills": 2, "parries": 1, "perfect_dodges": 1, "max_combo": 4})
	t.eq(int(game.save_data.stats.deaths), 1, "defeat.deaths_incremented")
	t.eq(int(game.save_data.stats.kills), 2, "defeat.kills_accumulated")
	t.eq(int(game.save_data.stats.stage_clears), 0, "defeat.stage_clears_unchanged")
	t.eq(d.get("achievements"), [], "defeat.achievements_default_empty_array")
	t.eq(game.get_souls(), 0, "defeat.no_souls_awarded")
	t.eq(int(game.save_data.stats.max_combo), 4, "defeat.max_combo_accumulated")
	game.load_game()
	t.eq(int(game.save_data.stats.deaths), 1, "defeat.deaths_persisted")

	# --- record_training: stats only, no save by default ---
	game.reset_save(false)
	game.record_training({"kills": 3, "parries": 2, "perfect_dodges": 1, "max_combo": 6, "play_seconds": 12.5})
	t.check(int(game.save_data.stats.kills) == 3 and int(game.save_data.stats.parries) == 2 and int(game.save_data.stats.perfect_dodges) == 1 and int(game.save_data.stats.max_combo) == 6 and absf(float(game.save_data.stats.play_seconds) - 12.5) < 0.001, "training.record_training_adds_stats_only")
	t.eq(game.get_souls(), 0, "training.record_training_no_souls")


# ---------------------------------------------------------------------------
func _test_achievements(t, game) -> void:
	game.reset_save(false)
	t.eq(game.unlock_achievement("bogus_id"), false, "ach.unknown_unlock_false")
	var p0: int = int(_progress_sig[0])
	t.eq(game.unlock_achievement("first_blood"), true, "ach.first_unlock_true")
	t.eq(int(_progress_sig[0]) - p0, 1, "ach.unlock_emits_progress")
	t.eq(game.unlock_achievement("first_blood"), false, "ach.already_unlocked_false")
	t.eq((game.save_data.achievements as Dictionary).size(), 1, "ach.only_unlocked_ids_stored")
	game.save_data.achievements = {}
	game.load_game()
	t.check((game.save_data.achievements as Dictionary).has("first_blood"), "ach.unlock_persisted")


# ---------------------------------------------------------------------------
func _test_reset(t, game) -> void:
	game.reset_save(false)
	game.set_setting("reduce_motion", true)
	game.set_setting("master_volume", 0.3)
	game.add_souls(200)
	game.buy_upgrade("vitality")
	game.selected_chapter = 3
	game.selected_difficulty = 1
	var s0: int = int(_settings_sig[0])
	game.reset_save(true)
	t.eq(game.get_souls(), 0, "reset.keep_settings_resets_souls")
	t.eq(game.upgrade_level("vitality"), 0, "reset.keep_settings_resets_upgrades")
	t.eq(game.get_setting("reduce_motion"), true, "reset.keep_settings_keeps_reduce_motion")
	t.approx(float(game.get_setting("master_volume")), 0.3, 0.0001, "reset.keep_settings_keeps_master_volume")
	t.check(int(game.save_data.unlocked_chapters) == 1 and (game.save_data.achievements as Dictionary).is_empty(), "reset.keep_settings_resets_progress")
	t.check(int(game.selected_chapter) == 0 and int(game.selected_difficulty) == 0, "reset.resets_selected_chapter_difficulty")
	t.eq(int(_settings_sig[0]), s0, "reset.keep_settings_does_not_emit_settings_changed")
	game.reset_save(false)
	t.eq(game.get_setting("reduce_motion"), false, "reset.drop_settings_restores_reduce_motion_default")
	t.approx(float(game.get_setting("master_volume")), 0.8, 0.0001, "reset.drop_settings_restores_volume_default")
	t.check(int(_settings_sig[0]) > s0, "reset.drop_settings_emits_settings_changed")
	# reset persists to disk
	game.add_souls(50)
	game.reset_save(true)
	game.load_game()
	t.eq(game.get_souls(), 0, "reset.persisted_to_disk")


# ---------------------------------------------------------------------------
func _test_helpers(t, game) -> void:
	# format_time
	t.eq(game.format_time(7.3), "0:07.3", "format_time.7_3")
	t.eq(game.format_time(83.4), "1:23.4", "format_time.83_4")
	t.eq(game.format_time(725.0), "12:05.0", "format_time.725")
	t.eq(game.format_time(0.0), "0:00.0", "format_time.0")
	t.eq(game.format_time(-3.0), "0:00.0", "format_time.negative_clamped")
	t.eq(game.format_time(NAN), "0:00.0", "format_time.nan")
	t.eq(game.format_time(59.0), "0:59.0", "format_time.59_0")

	# rank_value
	var rv := {"-": 0, "D": 2, "C": 3, "B": 4, "A": 5, "S": 6, "SS": 7, "SSS": 8, "?": 0, "": 0}
	var rv_bad: Array = []
	for k in rv.keys():
		if game.rank_value(k) != rv[k]:
			rv_bad.append("%s got %d want %d" % [k, game.rank_value(k), rv[k]])
	t.check(rv_bad.is_empty(), "rank.rank_value_exact", "; ".join(rv_bad))

	# next_recommended_stage
	game.reset_save(false)
	t.eq(game.next_recommended_stage(), [0, 0, 0], "recommend.fresh_0_0_0")
	game.record_stage_clear(0, 0, 0, _result("S", false, 10.0))
	t.eq(game.next_recommended_stage(), [0, 1, 0], "recommend.after_0_0_clear_0_1_0")
	game.save_data.unlocked_chapters = 2
	for s in 5:
		game.save_data.cleared["0_%d" % s]["normal"] = {"rank": "C", "time": 1.0, "clears": 1}
	for s2 in 5:
		game.save_data.cleared["1_%d" % s2]["normal"] = {"rank": "C", "time": 1.0, "clears": 1}
	t.eq(game.next_recommended_stage(), [1, 4, 0], "recommend.all_unlocked_cleared_returns_last_boss")
