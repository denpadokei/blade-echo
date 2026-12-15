extends RefCounted
## Suite 6: UI V2 (theme, screens, containers, focus, controls within 640x360,
## settings wiring, result screen buttons + restart action guard, HUD signal
## binding + low-HP cue + unified combo rank colours), contrast ratios,
## greybox prototype structure/attack, Audio V2 API smoke.
## Covers CONTRACT_V2 §7.3 / §8 and V1 §7 / greybox / §4.

class UiRootStub extends Node:
	var calls: Array = []

	func show_title() -> void:
		calls.append("show_title")
	func show_story_select() -> void:
		calls.append("show_story_select")
	func show_upgrade() -> void:
		calls.append("show_upgrade")
	func show_records() -> void:
		calls.append("show_records")
	func show_settings() -> void:
		calls.append("show_settings")
	func start_stage(mode: String = "story", ch: int = 0, idx: int = 0, diff: int = 0) -> void:
		calls.append("start_stage:" + mode)
	func retry_stage() -> void:
		calls.append("retry_stage")
	func next_stage() -> void:
		calls.append("next_stage")


func run(t) -> void:
	t.begin_suite("ui_audio_greybox")
	await _test_theme_contrast_rank(t)
	await _test_screens(t)
	await _test_result_screen(t)
	await _test_hud_binding(t)
	await _test_greybox(t)
	await _test_audio(t)
	await _test_accessibility_gates(t)


func _open(t, path: String, root: Node, result = null, wait_frames: int = 4):
	var scr = load(path).instantiate()
	if scr == null:
		return null
	scr.set("root", root)
	if result != null:
		scr.set("result", result)
	t.host.add_child(scr)
	await t.frames(wait_frames)
	return scr


func _close(t, n) -> void:
	if n != null and is_instance_valid(n):
		n.queue_free()
	await t.frames(2)


func _screen_rect() -> Rect2:
	return Rect2(0.0, 0.0, 640.0, 360.0)


func _inside_bad(root: Node) -> Array:
	var bad: Array = []
	var stack: Array = [root]
	var sr: Rect2 = _screen_rect()
	while not stack.is_empty():
		var n = stack.pop_back()
		if n is ScrollContainer:
			continue
		if n is Control and n != root:
			var c: Control = n
			if c.is_visible_in_tree() and (c is BaseButton or c is HSlider or c is Label or c is LineEdit):
				var r: Rect2 = c.get_global_rect()
				if r.position.x < -1.0 or r.position.y < -1.0 or r.end.x > sr.end.x + 1.0 or r.end.y > sr.end.y + 1.0:
					bad.append("%s%s" % [c.name, str(r)])
		for ch in n.get_children():
			stack.append(ch)
	return bad


func _focus_in(root: Node) -> bool:
	var fo = root.get_viewport().gui_get_focus_owner() if root != null and root.is_inside_tree() else null
	return fo != null and (fo == root or root.is_ancestor_of(fo))


# ---------------------------------------------------------------------------
# Theme, palette contrast, rank colours
# ---------------------------------------------------------------------------

func _test_theme_contrast_rank(t) -> void:
	var theme: Theme = UiKit.theme()
	t.check(theme is Theme, "ui.theme_returns_Theme")
	if theme is Theme:
		t.check(theme.default_font != null and str(theme.default_font.resource_path) == "res://assets/fonts/DotGothic16-Regular.ttf", "ui.theme_default_font_dotgothic16", str(theme.default_font.resource_path) if theme.default_font != null else "null")
		t.check(theme.has_stylebox("normal", "Button") and theme.has_stylebox("focus", "Button") and theme.has_stylebox("hover", "CheckBox") and theme.has_stylebox("slider", "HSlider"), "ui.theme_styles_button_checkbox_slider")

	# palette exact hex values
	var palette := {
		"INK": [UiKit.INK, "0b0e1a"], "DEEP": [UiKit.DEEP, "131829"], "PANEL": [UiKit.PANEL, "1b2238"],
		"IVORY": [UiKit.IVORY, "f2ead7"], "MUTED": [UiKit.MUTED, "9aa4bd"], "GOLD": [UiKit.GOLD, "f2d28a"],
		"CRIMSON": [UiKit.CRIMSON, "e23b4e"], "CYAN": [UiKit.CYAN, "8fe7ff"], "SUCCESS": [UiKit.SUCCESS, "7fe0a0"],
	}
	var pal_bad: Array = []
	for k in palette.keys():
		var got: Color = palette[k][0]
		var want := Color(str(palette[k][1]))
		if not got.is_equal_approx(want):
			pal_bad.append("%s=%s want %s" % [k, got.to_html(false), str(palette[k][1])])
	t.check(pal_bad.is_empty(), "ui.palette_exact_hex", "; ".join(pal_bad))

	# contrast ratios (WCAG relative luminance)
	var c_border: float = contrast_ratio(UiKit.BORDER, UiKit.PANEL)
	t.check(c_border >= 3.0, "contrast.border_vs_panel_ge_3", "ratio=%.3f" % c_border)
	var fg_list := [["DANGER_TEXT", UiKit.DANGER_TEXT], ["MUTED", UiKit.MUTED], ["IVORY", UiKit.IVORY], ["GOLD", UiKit.GOLD], ["CYAN", UiKit.CYAN], ["SUCCESS", UiKit.SUCCESS]]
	var low: Array = []
	for item in fg_list:
		var ratio: float = contrast_ratio(item[1], UiKit.PANEL)
		if ratio < 4.5:
			low.append("%s=%.2f" % [str(item[0]), ratio])
	t.check(low.is_empty(), "contrast.text_colors_vs_panel_ge_4.5", "; ".join(low))
	var c_danger: float = contrast_ratio(UiKit.DANGER_TEXT, UiKit.PANEL)
	t.check(c_danger >= 4.5, "contrast.danger_text_vs_panel_ge_4.5", "ratio=%.3f" % c_danger)

	# rank colours
	t.check(UiKit.rank_color("C").is_equal_approx(UiKit.MUTED) and UiKit.rank_color("B").is_equal_approx(UiKit.IVORY) and UiKit.rank_color("A").is_equal_approx(UiKit.CYAN) and UiKit.rank_color("S").is_equal_approx(UiKit.GOLD), "ui.rank_color_semantics_cba")
	t.check(not UiKit.rank_color("SS").is_equal_approx(UiKit.rank_color("SSS")) and not UiKit.rank_color("SS").is_equal_approx(UiKit.GOLD), "ui.rank_color_ss_sss_distinct")
	var rgbad: Array = []
	for rk in ["C", "B", "A", "S", "SS", "SSS"]:
		var cr: float = contrast_ratio(UiKit.rank_color(rk), UiKit.rank_bg(rk))
		if cr < 4.5:
			rgbad.append("%s=%.2f" % [rk, cr])
	t.check(rgbad.is_empty(), "contrast.rank_letter_on_rank_bg_ge_4.5", "; ".join(rgbad))

	# font helpers
	t.check(UiKit.font() == GameData.font() and UiKit.font() != null, "ui.uikit_font_is_gamedata_font")
	t.check(UiKit.make_button("x") is Button and UiKit.fmt_int(1234567) == "1,234,567" and UiKit.rank_label("-") == "—", "ui.uikit_helpers_smoke")


static func contrast_ratio(fg: Color, bg: Color) -> float:
	var l1: float = _lum(fg)
	var l2: float = _lum(bg)
	return (maxf(l1, l2) + 0.05) / (minf(l1, l2) + 0.05)


static func _lum(c: Color) -> float:
	var ch: Array = [c.r, c.g, c.b]
	var lin: Array = []
	for v in ch:
		var x: float = clampf(float(v), 0.0, 1.0)
		lin.append(x / 12.92 if x <= 0.04045 else pow((x + 0.055) / 1.055, 2.4))
	return 0.2126 * float(lin[0]) + 0.7152 * float(lin[1]) + 0.0722 * float(lin[2])


# ---------------------------------------------------------------------------
# Menu screens: scene, theme, containers, labels, focus, geometry
# ---------------------------------------------------------------------------

func _test_screens(t) -> void:
	var game = t.tree.root.get_node("Game")
	game.reset_save(false)
	var stub := UiRootStub.new()
	t.host.add_child(stub)

	# ---------- TitleScreen ----------
	var title = await _open(t, "res://scenes/ui/title_screen.tscn", stub)
	t.check(title is Control and title.get_script() != null and str(title.get_script().resource_path) == "res://scripts/ui/title_screen.gd", "ui.title_scene_script")
	if title != null:
		t.eq(title.get_class(), "Control", "ui.title_root_Control")
		t.check(title.get_global_rect().size == Vector2(640.0, 360.0), "ui.title_full_rect_640x360", str(title.get_global_rect()))
		t.check(title.theme != null and title.theme.default_font != null, "ui.title_theme_applied")
		var menu = title.find_child("MenuList", true, false)
		t.check(menu is VBoxContainer, "ui.title_menu_is_VBoxContainer")
		if menu != null:
			t.eq(menu.get_child_count(), 7, "ui.title_menu_button_count_7")
			var want_labels := ["物語", "百鬼夜行", "修練場", "研鑽・型", "記録", "設定", "終了"]
			var got_labels: Array = []
			for c in menu.get_children():
				got_labels.append((c as Button).text if c is Button else "?")
			t.eq(got_labels, want_labels, "ui.title_menu_button_labels_exact")
		t.check(title.find_child("Menu_story", true, false) is Button and not (title.find_child("Menu_story", true, false) as Button).disabled, "ui.title_story_button_enabled")
		var endless_btn = title.find_child("Menu_endless", true, false)
		t.check(endless_btn is Button and (endless_btn as Button).disabled and (endless_btn as Button).focus_mode == Control.FOCUS_NONE, "ui.title_endless_disabled_fresh_save", "disabled=%s" % (str((endless_btn as Button).disabled) if endless_btn is Button else "null"))
		t.check(_focus_in(title), "ui.title_grabs_focus_on_open")
		if title.find_child("Menu_story", true, false) is Button:
			(title.find_child("Menu_story", true, false) as Button).pressed.emit()
			t.check(stub.calls.has("show_story_select"), "ui.title_story_button_calls_show_story_select", str(stub.calls))
		var bad_t: Array = _inside_bad(title)
		t.check(bad_t.is_empty(), "ui.title_controls_within_640x360", "; ".join(bad_t))
	await _close(t, title)

	# ---------- StorySelectScreen ----------
	var ss = await _open(t, "res://scenes/ui/story_select_screen.tscn", stub)
	t.check(ss is Control and str(ss.get_script().resource_path) == "res://scripts/ui/story_select_screen.gd", "ui.story_select_scene_script")
	if ss != null:
		t.check(ss.get_global_rect().size == Vector2(640.0, 360.0) and ss.theme != null, "ui.story_select_full_rect_theme")
		t.check(ss.find_child("ChapterList", true, false) is VBoxContainer, "ui.story_select_chapter_list_VBox")
		var cl = ss.find_child("ChapterList", true, false)
		t.check(cl != null and cl.get_child_count() == 5, "ui.story_select_5_chapter_buttons")
		t.check(ss.find_child("StageList", true, false) is VBoxContainer and ss.find_child("StageList", true, false).get_child_count() == 5, "ui.story_select_stage_list_5")
		t.check(ss.find_child("DiffRow", true, false) is HBoxContainer and ss.find_child("DiffRow", true, false).get_child_count() == 2, "ui.story_select_diff_row_HBox")
		t.check(ss.find_child("ActionBar", true, false) is HBoxContainer, "ui.story_select_action_bar_HBox")
		var labels_ok := true
		for pair in [["BtnLaunch", "出撃"], ["BtnUpgrade", "研鑽・型"], ["BtnRecords", "記録"], ["BtnSettings", "設定"], ["BtnTitle", "タイトルへ"]]:
			var b = ss.find_child(str(pair[0]), true, false)
			if not (b is Button) or (b as Button).text != str(pair[1]):
				labels_ok = false
		t.check(labels_ok, "ui.story_select_button_labels_exact")
		var st1 = ss.find_child("Stage1", true, false)
		t.check(st1 is Button and (st1 as Button).disabled, "ui.story_select_locked_stage_disabled")
		var diff1 = ss.find_child("Diff1", true, false)
		t.check(diff1 is Button and (diff1 as Button).disabled, "ui.story_select_shura_disabled_fresh_save")
		# locked chapters stay selectable (to show the unlock hint) but cannot launch
		var ch1 = ss.find_child("Chapter1", true, false)
		t.check(ch1 is Button and not (ch1 as Button).disabled, "ui.story_select_locked_chapter_selectable_for_hint")
		if ch1 is Button:
			(ch1 as Button).pressed.emit()
			await t.frames(2)
			var launch_btn = ss.find_child("BtnLaunch", true, false)
			var any_stage_enabled := false
			for i in 5:
				var sb = ss.find_child("Stage%d" % i, true, false)
				if sb is Button and not (sb as Button).disabled:
					any_stage_enabled = true
			t.check(launch_btn is Button and (launch_btn as Button).disabled and not any_stage_enabled, "ui.story_select_locked_chapter_cannot_launch", "launch_disabled=%s stage_enabled=%s" % [str((launch_btn as Button).disabled) if launch_btn is Button else "null", str(any_stage_enabled)])
			var ch0 = ss.find_child("Chapter0", true, false)
			if ch0 is Button:
				(ch0 as Button).pressed.emit()
				await t.frames(2)
		t.check(_focus_in(ss), "ui.story_select_grabs_focus_on_open")
		var launch = ss.find_child("BtnLaunch", true, false)
		if launch is Button:
			stub.calls.clear()
			(launch as Button).pressed.emit()
			t.check(stub.calls.has("start_stage:story"), "ui.story_select_launch_calls_start_stage_story", str(stub.calls))
		var bad_ss: Array = _inside_bad(ss)
		t.check(bad_ss.is_empty(), "ui.story_select_controls_within_640x360", "; ".join(bad_ss))
	await _close(t, ss)

	# ---------- UpgradeScreen (with souls for purchasing) ----------
	game.reset_save(false)
	game.add_souls(100)
	var up = await _open(t, "res://scenes/ui/upgrade_screen.tscn", stub)
	t.check(up is Control and str(up.get_script().resource_path) == "res://scripts/ui/upgrade_screen.gd", "ui.upgrade_scene_script")
	if up != null:
		t.check(up.get_global_rect().size == Vector2(640.0, 360.0) and up.theme != null, "ui.upgrade_full_rect_theme")
		var ulist = up.find_child("UpgradeList", true, false)
		t.check(ulist is VBoxContainer and ulist.get_child_count() == 8, "ui.upgrade_list_VBox_8_rows")
		var slist = up.find_child("StanceList", true, false)
		t.check(slist is VBoxContainer and slist.get_child_count() == 3, "ui.upgrade_stance_list_VBox_3_cards")
		t.check(up.find_child("Buy_vitality", true, false) is Button and (up.find_child("Buy_vitality", true, false) as Button).text == "鍛える", "ui.upgrade_buy_button_label")
		var eq_shippu = up.find_child("Equip_shippu", true, false)
		var eq_tsuku = up.find_child("Equip_tsukuyomi", true, false)
		t.check(eq_shippu is Button and (eq_shippu as Button).disabled and eq_tsuku is Button and (eq_tsuku as Button).disabled, "ui.upgrade_equipped_and_locked_stance_buttons_disabled")
		t.check(_focus_in(up), "ui.upgrade_grabs_focus_on_open")
		var buy_v = up.find_child("Buy_vitality", true, false)
		if buy_v is Button:
			(buy_v as Button).pressed.emit()
			await t.frames(2)
			t.eq(game.upgrade_level("vitality"), 1, "ui.upgrade_buy_button_buys_level")
			t.eq(game.get_souls(), 30, "ui.upgrade_buy_button_deducts_souls")
			t.check((up.find_child("Buy_vitality", true, false) as Button).disabled, "ui.upgrade_buy_button_disabled_after_unaffordable_refresh")
		var bad_up: Array = _inside_bad(up)
		t.check(bad_up.is_empty(), "ui.upgrade_controls_within_640x360", "; ".join(bad_up))
	await _close(t, up)

	# ---------- RecordsScreen ----------
	var rec = await _open(t, "res://scenes/ui/records_screen.tscn", stub)
	t.check(rec is Control and str(rec.get_script().resource_path) == "res://scripts/ui/records_screen.gd", "ui.records_scene_script")
	if rec != null:
		t.check(rec.get_global_rect().size == Vector2(640.0, 360.0) and rec.theme != null, "ui.records_full_rect_theme")
		var tabrow = rec.find_child("TabRow", true, false)
		t.check(tabrow is HBoxContainer and tabrow.get_child_count() == 4, "ui.records_tabrow_HBox_4_tabs")
		var scroll = rec.find_child("Scroll", true, false)
		t.check(scroll is ScrollContainer and scroll.find_child("Content", true, false) is VBoxContainer, "ui.records_scroll_container_with_content_VBox")
		t.check(_focus_in(rec), "ui.records_grabs_focus_on_open")
		var tab1 = rec.find_child("Tab1", true, false)
		if tab1 is Button:
			(tab1 as Button).pressed.emit()
			await t.frames(2)
			var content = rec.find_child("Content", true, false)
			t.check(content != null and content.get_child_count() > 0, "ui.records_tab_switch_rebuilds_content")
		var bad_rec: Array = _inside_bad(rec)
		t.check(bad_rec.is_empty(), "ui.records_controls_within_640x360", "; ".join(bad_rec))
	await _close(t, rec)

	# ---------- SettingsScreen ----------
	game.reset_save(false)
	var setscr = await _open(t, "res://scenes/ui/settings_screen.tscn", stub)
	t.check(setscr is Control and str(setscr.get_script().resource_path) == "res://scripts/ui/settings_screen.gd", "ui.settings_scene_script")
	if setscr != null:
		t.check(setscr.get_global_rect().size == Vector2(640.0, 360.0) and setscr.theme != null, "ui.settings_full_rect_theme")
		var rows = setscr.find_child("SettingsRows", true, false)
		t.check(rows is VBoxContainer, "ui.settings_rows_VBox")
		var sliders_ok := true
		var slider_vals: Array = []
		for k in ["master_volume", "music_volume", "sfx_volume"]:
			var s = setscr.find_child("Slider_" + k, true, false)
			if not (s is HSlider):
				sliders_ok = false
			else:
				slider_vals.append(int(roundf((s as HSlider).value)))
		t.check(sliders_ok and slider_vals == [80, 65, 80], "ui.settings_3_volume_sliders_initial_values", str(slider_vals))
		var chk_expect := {
			"screen_shake": ["画面揺れ", true], "damage_numbers": ["ダメージ表示", true], "fullscreen": ["フルスクリーン", false],
			"reduce_motion": ["演出を控えめに", false], "particles": ["パーティクル", true], "vibration": ["振動", true],
		}
		var chk_bad: Array = []
		for k in chk_expect.keys():
			var c = setscr.find_child("Check_" + k, true, false)
			if not (c is CheckBox):
				chk_bad.append("%s missing" % k)
				continue
			var cb: CheckBox = c
			if cb.text != str(chk_expect[k][0]) or cb.button_pressed != bool(chk_expect[k][1]):
				chk_bad.append("%s text='%s' pressed=%s" % [k, cb.text, str(cb.button_pressed)])
		t.check(chk_bad.is_empty(), "ui.settings_6_checkboxes_labels_and_initial_values", "; ".join(chk_bad))
		t.check(_focus_in(setscr), "ui.settings_grabs_focus_on_open")
		# new keys write through Game.set_setting
		var c_rm = setscr.find_child("Check_reduce_motion", true, false) as CheckBox
		var c_pt = setscr.find_child("Check_particles", true, false) as CheckBox
		var c_vb = setscr.find_child("Check_vibration", true, false) as CheckBox
		if c_rm != null and c_pt != null and c_vb != null:
			c_rm.button_pressed = true
			c_pt.button_pressed = false
			c_vb.button_pressed = false
			await t.frames(2)
			t.check(game.get_setting("reduce_motion") == true and game.get_setting("particles") == false and game.get_setting("vibration") == false, "ui.settings_new_checkboxes_write_game_settings", "rm=%s pt=%s vb=%s" % [str(game.get_setting("reduce_motion")), str(game.get_setting("particles")), str(game.get_setting("vibration"))])
		var sl = setscr.find_child("Slider_master_volume", true, false) as HSlider
		if sl != null:
			sl.value = 40.0
			await t.frames(2)
			t.approx(float(game.get_setting("master_volume")), 0.4, 0.0001, "ui.settings_slider_writes_volume_0.4")
		var bad_set: Array = _inside_bad(setscr)
		t.check(bad_set.is_empty(), "ui.settings_controls_within_640x360", "; ".join(bad_set))
	await _close(t, setscr)
	game.reset_save(false)
	await _close(t, stub)


# ---------------------------------------------------------------------------
# ResultScreen: buttons per outcome, restart action guard, geometry
# ---------------------------------------------------------------------------

func _make_result(mode: String, outcome: String, ended_story: bool = false, rank: String = "S") -> Dictionary:
	return {
		"outcome": outcome, "mode": mode, "chapter": 0, "stage_index": 4 if ended_story else 0, "difficulty": 0,
		"wave": 12 if mode == "endless" else 0, "time": 42.5, "kills": 7, "max_combo": 12,
		"parries": 2, "perfect_dodges": 1, "damage_taken": 10.0, "no_hit": false, "rank": rank,
		"stance_id": "shippu", "souls_earned": 114, "first_clear": true, "new_best": true,
		"achievements": ["first_blood"], "unlocked": ["修羅の道 解放"], "ended_story": ended_story,
	}


func _result_button_texts(rs) -> Array:
	var out: Array = []
	var row = rs.find_child("ResultButtons", true, false) if rs != null else null
	if row != null:
		for c in row.get_children():
			out.append((c as Button).text if c is Button else "?")
	return out


func _test_result_screen(t) -> void:
	var stub := UiRootStub.new()
	t.host.add_child(stub)

	# story victory (not ended)
	var rs = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("story", "victory"), 6)
	t.check(rs is Control and str(rs.get_script().resource_path) == "res://scripts/ui/result_screen.gd", "ui.result_scene_script")
	if rs != null:
		t.check(rs.get_global_rect().size == Vector2(640.0, 360.0) and rs.theme != null, "ui.result_full_rect_theme")
		var row = rs.find_child("ResultButtons", true, false)
		t.check(row is HBoxContainer, "ui.result_buttons_HBoxContainer")
		t.eq(_result_button_texts(rs), ["次の舞台へ", "再挑戦", "章選択へ"], "ui.result_story_victory_buttons_exact")
		t.check(_focus_in(rs), "ui.result_grabs_focus_on_open")
		t.check(rs.find_child("Btn_next_stage", true, false) != null, "ui.result_has_btn_next_stage")
		var bad: Array = _inside_bad(rs)
		t.check(bad.is_empty(), "ui.result_controls_within_640x360", "; ".join(bad))
		# restart action before arming time is ignored
		var ev := InputEventAction.new()
		ev.action = "restart"
		ev.pressed = true
		stub.calls.clear()
		rs._unhandled_input(ev)
		t.eq(stub.calls, [], "ui.result_restart_action_ignored_before_arm_delay")
	await _close(t, rs)

	# story victory ended: story → no 次の舞台へ, primary 章選択へ
	var rs2 = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("story", "victory", true), 6)
	if rs2 != null:
		t.eq(_result_button_texts(rs2), ["章選択へ", "再挑戦", "タイトルへ"], "ui.result_ended_story_buttons_exact")
		t.check(rs2.find_child("Btn_next_stage", true, false) == null, "ui.result_ended_story_has_no_next_stage_button")
	await _close(t, rs2)

	# story defeat
	var rs3 = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("story", "defeat", false, "-"), 6)
	if rs3 != null:
		t.eq(_result_button_texts(rs3), ["再挑戦", "章選択へ", "タイトルへ"], "ui.result_story_defeat_buttons_exact")
	await _close(t, rs3)

	# endless
	var rs4 = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("endless", "defeat", false, "-"), 6)
	if rs4 != null:
		t.eq(_result_button_texts(rs4), ["再挑戦", "章選択へ", "タイトルへ"], "ui.result_endless_buttons_exact")
	await _close(t, rs4)

	# restart action: armed + no press tween → retries on non-training result
	var rs5 = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("story", "victory"), 22)
	if rs5 != null:
		var ev2 := InputEventAction.new()
		ev2.action = "restart"
		ev2.pressed = true
		stub.calls.clear()
		rs5._unhandled_input(ev2)
		t.check(stub.calls == ["retry_stage"], "ui.result_restart_action_armed_calls_retry_stage", str(stub.calls))
		# ui_cancel on story result → story select
		var ev3 := InputEventAction.new()
		ev3.action = "ui_cancel"
		ev3.pressed = true
		stub.calls.clear()
		rs5._unhandled_input(ev3)
		t.check(stub.calls == ["show_story_select"], "ui.result_ui_cancel_story_goes_story_select", str(stub.calls))
	await _close(t, rs5)

	# training/abandon result ignores restart
	var rs6 = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("training", "abandon", false, "-"), 22)
	if rs6 != null:
		var ev4 := InputEventAction.new()
		ev4.action = "restart"
		ev4.pressed = true
		stub.calls.clear()
		rs6._unhandled_input(ev4)
		t.eq(stub.calls, [], "ui.result_training_restart_action_ignored")
	await _close(t, rs6)

	# retry button wiring
	var rs7 = await _open(t, "res://scenes/ui/result_screen.tscn", stub, _make_result("story", "victory"), 6)
	if rs7 != null:
		var rbtn = rs7.find_child("Btn_retry_stage", true, false)
		stub.calls.clear()
		if rbtn is Button:
			(rbtn as Button).pressed.emit()
		t.check(stub.calls == ["retry_stage"], "ui.result_retry_button_calls_retry_stage", str(stub.calls))
	await _close(t, rs7)

	await _close(t, stub)


# ---------------------------------------------------------------------------
# HUD: theme, pause overlay theme, player signal binding, low-HP cue, combo ranks
# ---------------------------------------------------------------------------

func _test_hud_binding(t) -> void:
	var st = t.make_stage("story", 0, 0, 0)
	await t.physics_frames(3)
	var p = st.player
	var hud = st.hud
	await t.frames(3)
	t.check(hud != null and hud is HUD, "hud.stage_hud_is_HUD")
	if hud == null:
		await _close(t, st)
		return
	t.check(hud._bound_player == p, "hud.bound_to_player")
	t.check(p.is_connected("hp_changed", Callable(hud, "_on_player_hp_changed")), "hud.hp_changed_signal_connected")
	t.check(p.is_connected("resolve_changed", Callable(hud, "_on_player_resolve_changed")), "hud.resolve_changed_signal_connected")
	t.check(p.is_connected("heal_changed", Callable(hud, "_on_player_heal_changed")), "hud.heal_changed_signal_connected")
	t.approx(float(hud._ui_hp), 100.0, 0.001, "hud.initial_ui_hp_100")
	t.eq(bool(hud._low_hp), false, "hud.low_hp_cue_off_at_full_hp")

	# low HP cue via hp_changed signal (hp 20/100 = 20% <= 25%)
	p.hp = 20.0
	p.hp_changed.emit(20.0, 100.0)
	t.approx(float(hud._ui_hp), 20.0, 0.001, "hud.hp_changed_updates_ui_hp_20")
	t.eq(bool(hud._low_hp), true, "hud.low_hp_cue_on_at_20pct")
	t.check(float(hud._hp_flash) > 0.0, "hud.hp_loss_flash_triggered")
	t.check(hud._low_hp_pulse() >= 0.0 and hud._low_hp_pulse() <= 1.0, "hud.low_hp_pulse_cue_bounded")
	# restore via signal
	p.hp = 100.0
	p.hp_changed.emit(100.0, 100.0)
	t.eq(bool(hud._low_hp), false, "hud.low_hp_cue_off_after_restore")

	# resolve / heal signal handlers
	p.resolve = 55.0
	p.resolve_changed.emit(55.0)
	t.approx(float(hud._ui_resolve), 55.0, 0.001, "hud.resolve_changed_updates_55")
	p.heal_charges = 1
	p.heal_changed.emit(1, 2)
	t.check(int(hud._ui_heal) == 1 and int(hud._ui_max_heal) == 2, "hud.heal_changed_updates_1_of_2", "%d/%d" % [int(hud._ui_heal), int(hud._ui_max_heal)])

	# combo rank thresholds + unified colours with UiKit.rank_color
	var rank_expect := [[0, "D"], [7, "D"], [8, "C"], [15, "C"], [16, "B"], [27, "B"], [28, "A"], [44, "A"], [45, "S"], [64, "S"], [65, "SS"], [89, "SS"], [90, "SSS"], [200, "SSS"]]
	var rk_bad: Array = []
	for item in rank_expect:
		var rk: Dictionary = hud._combo_rank(int(item[0]))
		if str(rk.get("rank", "")) != str(item[1]):
			rk_bad.append("%d -> %s want %s" % [int(item[0]), str(rk.get("rank", "")), str(item[1])])
		var want_col: Color = UiKit.rank_color(str(item[1]))
		if not (rk.get("col") is Color) or not (rk.get("col") as Color).is_equal_approx(want_col):
			rk_bad.append("%d colour" % int(item[0]))
	t.check(rk_bad.is_empty(), "hud.combo_rank_thresholds_and_uikit_colors", "; ".join(rk_bad))
	for item2 in [[8, "C"], [16, "B"], [28, "A"], [45, "S"], [65, "SS"], [90, "SSS"]]:
		var rk2: Dictionary = hud._combo_rank(int(item2[0]))
		t.check((rk2.get("col") as Color).is_equal_approx(UiKit.rank_color(str(item2[1]))), "hud.combo_rank_%s_color_matches_uikit" % str(item2[1]))

	# pause overlay uses the shared theme
	var overlay = hud.get_node_or_null("PauseOverlay")
	t.check(overlay is Control and (overlay as Control).theme != null, "hud.pause_overlay_uses_theme")

	# extra HUD scene instance binds a fake/real player before add_child (no errors)
	var extra = load("res://scenes/ui/hud.tscn").instantiate()
	extra.set("stage", st)
	extra.set("player", p)
	extra.set("root", null)
	st.add_child(extra)
	await t.frames(2)
	t.check(extra._bound_player == p, "hud.extra_hud_binds_player_before_add")
	t.check(p.is_connected("hp_changed", Callable(extra, "_on_player_hp_changed")), "hud.extra_hud_connects_signals")
	await _close(t, extra)
	t.check(not p.is_connected("hp_changed", Callable(extra, "_on_player_hp_changed")), "hud.extra_hud_unbinds_on_exit")

	await _close(t, st)
	t.approx(Engine.time_scale, 1.0, 0.0001, "hud.time_scale_1_after_stage")


# ---------------------------------------------------------------------------
# Greybox prototype
# ---------------------------------------------------------------------------

func _test_greybox(t) -> void:
	var path := "res://scenes/prototype/greybox.tscn"
	t.check(ResourceLoader.exists(path), "greybox.scene_exists")
	if not ResourceLoader.exists(path):
		return
	var gb = load(path).instantiate()
	t.host.add_child(gb)
	await t.physics_frames(15)
	var floor_body = gb.get_node_or_null("World/Floor")
	t.check(floor_body is StaticBody2D, "greybox.floor_is_StaticBody2D", str(floor_body))
	t.check(gb.player is CharacterBody2D, "greybox.player_is_CharacterBody2D")
	t.check(gb.enemy is CharacterBody2D, "greybox.enemy_is_CharacterBody2D")
	if gb.player is CharacterBody2D:
		t.check(gb.player.is_on_floor(), "greybox.player_on_floor_after_frames", "y=%s" % str(gb.player.position.y))
		t.approx(float(gb.player.position.y), 280.0, 0.01, "greybox.player_stands_on_ground_y280")
	t.approx(float(gb.enemy.hp), 60.0, 0.001, "greybox.enemy_initial_hp_60")

	# light attack hits the enemy through its Area2D hurtbox
	gb.player.reset_full(Vector2(380.0, 280.0))
	await t.physics_frames(3)
	gb.player.press("light_attack")
	var hit: int = await t.wait_until(func() -> bool: return float(gb.enemy.hp) < 59.999, 40)
	t.check(hit >= 0, "greybox.light_attack_hits_enemy", "enemy_hp=%s player_state=%s" % [str(gb.enemy.hp), str(gb.player.state_name())])
	t.check(float(gb.enemy.hp) < 59.0, "greybox.light_attack_reduces_enemy_hp", "hp=%s" % str(gb.enemy.hp))
	t.approx(float(gb.enemy.hp), 48.0, 0.01, "greybox.light1_damage_12_hp_48")
	t.check(int(gb.kills) >= 0, "greybox.kills_counter_present")

	gb.queue_free()
	await t.frames(3)
	t.approx(Engine.time_scale, 1.0, 0.0001, "greybox.time_scale_1_after_free")
	t.eq(t.tree.paused, false, "greybox.tree_unpaused")


# ---------------------------------------------------------------------------
# Audio V2 API
# ---------------------------------------------------------------------------

func _test_audio(t) -> void:
	var audio = t.tree.root.get_node_or_null("Audio")
	t.check(audio != null, "audio.autoload_present")
	if audio == null:
		return
	t.check(audio.has_method("duck_music"), "audio.has_duck_music")
	t.check(audio.has_method("play_sfx") and audio.has_method("play_music") and audio.has_method("stop_music") and audio.has_method("set_volumes_from_settings"), "audio.core_api_methods_present")
	t.check(AudioServer.get_bus_index("Music") >= 0 and AudioServer.get_bus_index("SFX") >= 0, "audio.music_sfx_buses_exist")
	var s0: int = int(audio.get("_sfx_serial"))
	audio.play_sfx("sfx_hit")
	t.eq(int(audio.get("_sfx_serial")) - s0, 1, "audio.play_sfx_dispatches_pooled_player")
	audio.play_sfx("sfx_does_not_exist")
	t.eq(int(audio.get("_sfx_serial")) - s0, 1, "audio.play_sfx_missing_asset_is_safe_noop")
	audio.duck_music(-3.0, 0.0, 0.02)
	await t.frames(4)
	audio.stop_music(0.0)
	await t.frames(2)
	t.check(int(audio.get("_sfx_serial")) >= s0 + 1, "audio.stable_after_duck_and_stop")


# ---------------------------------------------------------------------------
# Accessibility gates (V2 §7.3): shake no-op, button feel skipped under reduce_motion
# ---------------------------------------------------------------------------

func _test_accessibility_gates(t) -> void:
	var game = t.tree.root.get_node("Game")
	game.reset_save(false)
	var st = t.make_stage("story", 0, 0, 0)
	await t.physics_frames(3)
	st._shake = 0.0
	st.shake(5.0)
	t.approx(float(st._shake), 5.0, 0.001, "a11y.stage_shake_applies_by_default")
	st._shake = 0.0
	game.set_setting("reduce_motion", true)
	st.shake(5.0)
	t.approx(float(st._shake), 0.0, 0.0001, "a11y.stage_shake_noop_under_reduce_motion")
	game.set_setting("reduce_motion", false)
	game.set_setting("screen_shake", false)
	st.shake(5.0)
	t.approx(float(st._shake), 0.0, 0.0001, "a11y.stage_shake_noop_when_screen_shake_false")
	game.reset_save(false)
	await _close(t, st)

	var holder := Control.new()
	holder.name = "FeelHolder"
	t.host.add_child(holder)
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await t.frames(2)
	var btn: Button = UiKit.make_button("テスト", Vector2(120.0, 30.0))
	btn.position = Vector2(40.0, 40.0)
	holder.add_child(btn)
	await t.frames(3)
	btn.button_down.emit()
	await t.frames(6)
	t.check(float(btn.scale.x) < 0.999, "a11y.button_press_scales_down_by_default", "scale=%s" % str(btn.scale))
	btn.button_up.emit()
	await t.frames(8)
	t.check(float(btn.scale.x) > 0.99, "a11y.button_release_returns_to_scale_1", "scale=%s" % str(btn.scale))
	game.set_setting("reduce_motion", true)
	await t.frames(1)
	btn.button_down.emit()
	await t.frames(6)
	t.check(absf(float(btn.scale.x) - 1.0) < 0.001, "a11y.button_press_scale_skipped_under_reduce_motion", "scale=%s" % str(btn.scale))
	btn.button_up.emit()
	await t.frames(2)
	game.reset_save(false)
	await _close(t, holder)
