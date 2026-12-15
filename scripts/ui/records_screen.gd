class_name RecordsScreen
extends Control
## RecordsScreen — 「記録」 with four tabs:
##   戦績 (stats), 章別成績 (best ranks per stage, 常 / 修羅), 実績 (16
##   achievements) and 妖怪図鑑 (7 normal enemies + 5 bosses).
## Content lives in a styled ScrollContainer; the tab row keeps focus and
## ui_up / ui_down scroll the list (ui_up at the top returns to the back button).

var root: Node = null

const TAB_LABELS: Array = ["戦績", "章別成績", "実績", "妖怪図鑑"]
const TAB_WIDTHS: Array = [76.0, 100.0, 76.0, 100.0]
const TAB_Y := 40.0
const TAB_H := 26.0
const TAB_FONT := 14
const TAB_GAP := 6.0
const PANEL_RECT := Rect2(14.0, 72.0, 612.0, 254.0)
const SCROLL_PAD := 8.0
const ROW_W := 584.0
const BACK_W := 102.0
const BACK_H := 28.0

var _t: float = 0.0
var _bg: Texture2D = null
var _tab: int = 0
var _btn_back: Button = null
var _tabs: Array[Button] = []
var _tab_box: HBoxContainer = null
var _panel: Panel = null
var _scroll: ScrollContainer = null
var _vbox: VBoxContainer = null


func _ready() -> void:
	UiKit.setup_screen_root(self, "RecordsScreen")
	_bg = UiKit.find_texture(["res://assets/bg/dojo_bg.png"])
	UiKit.arm_hover_focus()
	_build()
	_select_tab(0)
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.18)
	if not _tabs.is_empty():
		_tabs[0].call_deferred("grab_focus")
	set_process(true)


func _process(delta: float) -> void:
	_t += delta
	queue_redraw()


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build() -> void:
	_btn_back = UiKit.make_button("タイトルへ", Vector2(BACK_W, BACK_H), UiKit.GOLD, false, 15)
	_btn_back.name = "BtnTitle"
	_btn_back.position = Vector2(14.0, 5.0)
	add_child(_btn_back)
	_btn_back.pressed.connect(_go_title)

	# Tab row: HBoxContainer of toggle buttons --------------------------------
	_tab_box = HBoxContainer.new()
	_tab_box.name = "TabRow"
	_tab_box.position = Vector2(14.0, TAB_Y)
	var total_w := 0.0
	for i in TAB_LABELS.size():
		total_w += float(TAB_WIDTHS[i]) + (TAB_GAP if i > 0 else 0.0)
	_tab_box.size = Vector2(total_w, TAB_H)
	_tab_box.add_theme_constant_override("separation", int(TAB_GAP))
	add_child(_tab_box)

	var group := ButtonGroup.new()
	group.allow_unpress = false
	for i in TAB_LABELS.size():
		var b := UiKit.make_button(str(TAB_LABELS[i]), Vector2(float(TAB_WIDTHS[i]), TAB_H), UiKit.GOLD, false, TAB_FONT)
		b.name = "Tab%d" % i
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(float(TAB_WIDTHS[i]), TAB_H)
		_tab_box.add_child(b)
		b.pressed.connect(_on_tab_pressed.bind(i))
		b.focus_entered.connect(_on_tab_focus.bind(i))
		_tabs.append(b)

	# Content panel (anchored scroll area inside a pinned Panel) --------------
	_panel = Panel.new()
	_panel.name = "ContentPanel"
	_panel.position = PANEL_RECT.position
	_panel.size = PANEL_RECT.size
	_panel.add_theme_stylebox_override("panel", UiKit.flat_style(Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.94), UiKit.BORDER, 1, 0, 0))
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_panel)

	_scroll = ScrollContainer.new()
	_scroll.name = "Scroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.focus_mode = Control.FOCUS_NONE
	_panel.add_child(_scroll)
	_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scroll.offset_left = SCROLL_PAD
	_scroll.offset_top = SCROLL_PAD
	_scroll.offset_right = -SCROLL_PAD
	_scroll.offset_bottom = -SCROLL_PAD
	UiKit.style_scrollbar(_scroll)

	_vbox = VBoxContainer.new()
	_vbox.name = "Content"
	_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_theme_constant_override("separation", 4)
	_scroll.add_child(_vbox)

	# focus wiring: back <-> tabs; left/right between tabs
	_link(_btn_back, "bottom", _tabs[0])
	_link(_btn_back, "right", _tabs[0])
	_link(_btn_back, "top", _btn_back)
	_link(_btn_back, "left", _btn_back)
	for i in _tabs.size():
		var b := _tabs[i]
		_link(b, "top", _btn_back)
		_link(b, "bottom", b)
		_link(b, "left", _tabs[i - 1] if i > 0 else b)
		_link(b, "right", _tabs[i + 1] if i < _tabs.size() - 1 else b)


func _link(from: Control, dir: String, to: Control) -> void:
	from.set("focus_neighbor_" + dir, from.get_path_to(to))


# ---------------------------------------------------------------------------
# Tabs & scrolling
# ---------------------------------------------------------------------------

## Tabs switch as soon as they receive focus (keyboard/gamepad arrows), so
## moving across the tab row shows each section without pressing anything.
func _on_tab_focus(i: int) -> void:
	if i != _tab:
		_select_tab(i)


func _on_tab_pressed(i: int) -> void:
	if i == _tab:
		_tabs[i].button_pressed = true
		return
	_select_tab(i)


func _select_tab(i: int) -> void:
	_tab = clampi(i, 0, TAB_LABELS.size() - 1)
	for k in _tabs.size():
		_tabs[k].button_pressed = k == _tab
	_rebuild_content()
	call_deferred("_reset_scroll")


func _reset_scroll() -> void:
	if _scroll != null and is_instance_valid(_scroll):
		_scroll.scroll_vertical = 0


func _scroll_by(dy: float) -> void:
	var vs := _scroll.get_v_scroll_bar()
	if vs == null:
		return
	var maxv := maxf(0.0, vs.max_value - vs.page)
	_scroll.scroll_vertical = int(roundf(clampf(float(_scroll.scroll_vertical) + dy, 0.0, maxv)))


## While a tab button holds focus, Up/Down scroll the list instead of moving focus.
## Up at the very top is left to default navigation (focus returns to タイトルへ).
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	var fo := get_viewport().gui_get_focus_owner()
	if fo == null or not _tabs.has(fo):
		return
	if event.is_action_pressed("ui_down", true):
		_scroll_by(44.0)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_up", true):
		if _scroll.scroll_vertical > 0:
			_scroll_by(-44.0)
			get_viewport().set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		UiKit.sfx("sfx_back")
		_go_title()


func _go_title() -> void:
	if root != null and root.has_method("show_title"):
		root.show_title()


func _rebuild_content() -> void:
	for c in _vbox.get_children():
		_vbox.remove_child(c)
		c.queue_free()
	_vbox.add_theme_constant_override("separation", 4)
	match _tab:
		0:
			_build_stats_tab()
		1:
			_build_chapters_tab()
		2:
			_vbox.add_theme_constant_override("separation", 3)
			_build_achievements_tab()
		_:
			_build_bestiary_tab()


# ---------------------------------------------------------------------------
# Tab 0 — 戦績
# ---------------------------------------------------------------------------

func _build_stats_tab() -> void:
	var stats: Dictionary = Game.save_data.get("stats", {})
	var sd: Dictionary = Game.save_data
	var shura_cleared: Dictionary = sd.get("shura_cleared", {})
	var shura_count := 0
	for k in shura_cleared:
		if bool(shura_cleared[k]):
			shura_count += 1
	var achieved := 0
	var ach: Dictionary = sd.get("achievements", {})
	for a in GameData.ACHIEVEMENTS:
		if bool(ach.get(str(a.get("id", "")), false)):
			achieved += 1
	var stances: Array = sd.get("unlocked_stances", ["shippu"])
	var best_wave := int(sd.get("endless_best_wave", 0))

	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	_vbox.add_child(hb)

	var col_l := _make_stat_column(hb, "戦歴")
	var left_rows: Array = [
		["討伐数", UiKit.fmt_int(int(stats.get("kills", 0))), UiKit.IVORY],
		["最大コンボ", UiKit.fmt_int(int(stats.get("max_combo", 0))), UiKit.IVORY],
		["パリィ", UiKit.fmt_int(int(stats.get("parries", 0))), UiKit.IVORY],
		["完璧な回避", UiKit.fmt_int(int(stats.get("perfect_dodges", 0))), UiKit.IVORY],
		["踏破数", UiKit.fmt_int(int(stats.get("stage_clears", 0))), UiKit.IVORY],
		["敗北数", UiKit.fmt_int(int(stats.get("deaths", 0))), UiKit.MUTED.lightened(0.15)],
		["プレイ時間", Game.format_time(float(stats.get("play_seconds", 0.0))), UiKit.IVORY],
		["総獲得魂", UiKit.fmt_int(int(stats.get("total_souls", 0))), UiKit.GOLD],
	]
	for r in left_rows:
		UiKit.add_sketch(col_l, Rect2(0.0, 0.0, 282.0, 24.0), _paint_kv_row.bind(str(r[0]), str(r[1]), r[2]))

	var col_r := _make_stat_column(hb, "挑戦")
	var right_rows: Array = [
		["所持魂", UiKit.fmt_int(Game.get_souls()), UiKit.GOLD],
		["百鬼夜行 最高到達波", ("第%d波" % best_wave) if best_wave > 0 else "—", UiKit.IVORY],
		["踏破舞台", "%d / 25" % int(stats.get("stages_cleared", 0)), UiKit.IVORY],
		["解放した章", "%d / 5" % clampi(int(sd.get("unlocked_chapters", 1)), 1, 5), UiKit.IVORY],
		["修羅踏破", "%d / 5" % shura_count, UiKit.DANGER_TEXT],
		["修羅の道", "解放" if Game.is_shura_unlocked(0) else "未解放", (UiKit.DANGER_TEXT if Game.is_shura_unlocked(0) else UiKit.MUTED)],
		["解放した型", "%d / %d" % [stances.size(), GameData.STANCE_ORDER.size()], UiKit.IVORY],
		["実績", "%d / %d" % [achieved, GameData.ACHIEVEMENTS.size()], UiKit.GOLD],
	]
	for r in right_rows:
		UiKit.add_sketch(col_r, Rect2(0.0, 0.0, 282.0, 24.0), _paint_kv_row.bind(str(r[0]), str(r[1]), r[2]))


func _make_stat_column(parent: Node, title: String) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.custom_minimum_size = Vector2(282.0, 0.0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 2)
	parent.add_child(col)
	UiKit.add_sketch(col, Rect2(0.0, 0.0, 282.0, 26.0), _paint_card_header.bind(title))
	return col


func _paint_card_header(canvas: Control, title: String) -> void:
	UiKit.draw_section(canvas, 4.0, 19.0, title, canvas.size.x - 4.0, UiKit.GOLD, 16)


func _paint_kv_row(canvas: Control, label: String, value: String, value_col: Color) -> void:
	var w := canvas.size.x
	var h := canvas.size.y
	UiKit.text_v(canvas, Rect2(6.0, 0.0, 140.0, h), label, 12, UiKit.MUTED)
	UiKit.text_v(canvas, Rect2(0.0, 0.0, w - 8.0, h), value, 16, value_col, HORIZONTAL_ALIGNMENT_RIGHT)
	canvas.draw_rect(Rect2(4.0, h - 1.0, w - 8.0, 1.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.55), true)


# ---------------------------------------------------------------------------
# Tab 1 — 章別成績
# ---------------------------------------------------------------------------

func _build_chapters_tab() -> void:
	for ch in 5:
		UiKit.add_sketch(_vbox, Rect2(0.0, 0.0, ROW_W, 44.0), _paint_chapter_result.bind(ch))


func _paint_chapter_result(canvas: Control, ch: int) -> void:
	var w := canvas.size.x
	var h := canvas.size.y
	var info: Dictionary = GameData.chapter(ch)
	var accent: Color = info.get("accent", UiKit.GOLD)
	var unlocked := Game.is_chapter_unlocked(ch)
	canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.92), true)
	canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), UiKit.BORDER, false, 1.0)
	canvas.draw_rect(Rect2(0.0, 0.0, 3.0, h), accent if unlocked else UiKit.BORDER, true)
	# chapter block
	UiKit.text(canvas, Vector2(11.0, 17.0), str(info.get("numeral", "")), 11, accent if unlocked else UiKit.MUTED.darkened(0.15))
	UiKit.text(canvas, Vector2(11.0, 36.0), str(info.get("name", "")), 16, UiKit.IVORY if unlocked else UiKit.MUTED.darkened(0.1))
	# 5 stage cells
	var cx0 := 122.0
	var cell_w := (w - cx0 - 2.0) / 5.0
	for i in 5:
		var cx := cx0 + float(i) * cell_w
		var st: Dictionary = GameData.stage(ch, i)
		if i > 0:
			canvas.draw_rect(Rect2(roundf(cx - 2.0), 6.0, 1.0, h - 12.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.75), true)
		var nm := str(st.get("name", ""))
		UiKit.text(canvas, Vector2(cx + 2.0, 13.5), nm, 11, UiKit.MUTED if unlocked else UiKit.MUTED.darkened(0.1))
		var rn: String = Game.best_stage_rank(ch, i, 0) if unlocked else "-"
		var rs: String = Game.best_stage_rank(ch, i, 1) if unlocked else "-"
		var by := 21.0
		var has_n: bool = rn != "-" and rn != ""
		var has_s: bool = rs != "-" and rs != ""
		UiKit.text(canvas, Vector2(cx + 2.0, by + 13.0), "常", 11, UiKit.GOLD if has_n else UiKit.MUTED.darkened(0.1))
		UiKit.draw_rank_badge(canvas, Rect2(cx + 15.0, by, 23.0, 17.0), rn, not unlocked)
		UiKit.text(canvas, Vector2(cx + 42.0, by + 13.0), "修", 11, UiKit.DANGER_TEXT if has_s else UiKit.MUTED.darkened(0.1))
		UiKit.draw_rank_badge(canvas, Rect2(cx + 56.0, by, 23.0, 17.0), rs, not unlocked)


# ---------------------------------------------------------------------------
# Tab 2 — 実績
# ---------------------------------------------------------------------------

func _build_achievements_tab() -> void:
	var got: Dictionary = Game.save_data.get("achievements", {})
	for i in GameData.ACHIEVEMENTS.size():
		var a: Dictionary = GameData.ACHIEVEMENTS[i]
		var unlocked: bool = bool(got.get(str(a.get("id", "")), false))
		UiKit.add_sketch(_vbox, Rect2(0.0, 0.0, ROW_W, 26.0), _paint_achievement_row.bind(i, unlocked))


func _paint_achievement_row(canvas: Control, i: int, unlocked: bool) -> void:
	var w := canvas.size.x
	var h := canvas.size.y
	var a: Dictionary = GameData.ACHIEVEMENTS[i]
	var hidden: bool = bool(a.get("hidden", false))
	var nm := str(a.get("name", ""))
	var desc := str(a.get("desc", ""))
	if hidden and not unlocked:
		nm = "？？？"
		desc = "？？？"
	canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.92 if unlocked else 0.66), true)
	canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.5) if unlocked else Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.8), false, 1.0)
	if unlocked:
		canvas.draw_rect(Rect2(0.0, 0.0, 3.0, h), UiKit.GOLD, true)
		UiKit.draw_diamond(canvas, Vector2(17.0, h * 0.5), 5.0, UiKit.GOLD, true)
	else:
		UiKit.draw_diamond(canvas, Vector2(17.0, h * 0.5), 5.0, UiKit.BORDER.lightened(0.2), false, 2.0)
	# index
	UiKit.text_v(canvas, Rect2(30.0, 0.0, 26.0, h), "%02d" % (i + 1), 11, UiKit.GOLD.darkened(0.1) if unlocked else UiKit.MUTED.darkened(0.15))
	# name
	UiKit.text_v(canvas, Rect2(58.0, 0.0, 150.0, h), nm, 14, UiKit.GOLD.lightened(0.1) if unlocked else UiKit.MUTED)
	# description
	UiKit.text_v(canvas, Rect2(212.0, 0.0, w - 212.0 - 60.0, h), desc, 12, UiKit.IVORY.lerp(UiKit.MUTED, 0.4) if unlocked else UiKit.MUTED.darkened(0.1))
	# state
	if unlocked:
		UiKit.text_v(canvas, Rect2(0.0, 0.0, w - 10.0, h), "達成", 11, UiKit.GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
	else:
		UiKit.text_v(canvas, Rect2(0.0, 0.0, w - 10.0, h), "未達成", 11, UiKit.MUTED.darkened(0.1), HORIZONTAL_ALIGNMENT_RIGHT)


# ---------------------------------------------------------------------------
# Tab 3 — 妖怪図鑑
# ---------------------------------------------------------------------------

func _build_bestiary_tab() -> void:
	var normals: Array = []
	var bosses: Array = []
	for key in GameData.ENEMIES:
		var e: Dictionary = GameData.ENEMIES[key]
		if bool(e.get("boss", false)):
			bosses.append(str(key))
		else:
			normals.append(str(key))
	bosses.sort_custom(func(a: String, b: String) -> bool:
		return int(GameData.ENEMIES[a].get("chapter", 0)) < int(GameData.ENEMIES[b].get("chapter", 0))
	)
	UiKit.add_sketch(_vbox, Rect2(0.0, 0.0, ROW_W, 22.0), _paint_bestiary_header.bind("妖怪", normals.size()))
	var i := 0
	while i < normals.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		_vbox.add_child(row)
		for k in 2:
			if i + k < normals.size():
				var sk := UiKit.add_sketch(row, Rect2(0.0, 0.0, 284.0, 42.0), _paint_enemy_cell.bind(str(normals[i + k])))
				sk.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			else:
				# Odd count: an empty twin cell holds the other half so the last
				# card keeps the same half-width as every other cell.
				var spacer := Control.new()
				spacer.name = "BestiaryCellSpacer"
				spacer.custom_minimum_size = Vector2(284.0, 42.0)
				spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
				row.add_child(spacer)
		i += 2
	UiKit.add_sketch(_vbox, Rect2(0.0, 0.0, ROW_W, 24.0), _paint_bestiary_header.bind("宿敵", bosses.size()))
	for key in bosses:
		UiKit.add_sketch(_vbox, Rect2(0.0, 0.0, ROW_W, 38.0), _paint_boss_cell.bind(str(key)))


func _paint_bestiary_header(canvas: Control, title: String, count: int) -> void:
	var w := canvas.size.x
	UiKit.draw_section(canvas, 4.0, 16.5, title, w - 70.0, UiKit.GOLD, 15)
	UiKit.text(canvas, Vector2(0.0, 16.0), "全%d体" % count, 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, w - 6.0)


func _paint_enemy_cell(canvas: Control, key: String) -> void:
	var e: Dictionary = GameData.ENEMIES.get(key, {})
	var w := canvas.size.x
	var h := canvas.size.y
	canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.92), true)
	canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), UiKit.BORDER, false, 1.0)
	UiKit.text(canvas, Vector2(9.0, 17.5), str(e.get("name", "")), 16, UiKit.IVORY)
	UiKit.text(canvas, Vector2(0.0, 15.5), "体力 %d　攻撃 %d　魂 %d" % [int(e.get("hp", 0)), int(e.get("damage", 0)), int(e.get("souls", 0))], 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, w - 9.0)
	UiKit.text(canvas, Vector2(9.0, 35.0), str(e.get("desc", "")), 12, UiKit.MUTED.lerp(UiKit.IVORY, 0.35))


func _paint_boss_cell(canvas: Control, key: String) -> void:
	var e: Dictionary = GameData.ENEMIES.get(key, {})
	var ch: Dictionary = GameData.chapter(int(e.get("chapter", 0)))
	var accent: Color = ch.get("accent", UiKit.GOLD)
	var w := canvas.size.x
	var h := canvas.size.y
	canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.93), true)
	canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), UiKit.BORDER, false, 1.0)
	canvas.draw_rect(Rect2(0.0, 0.0, 3.0, h), accent, true)
	UiKit.text(canvas, Vector2(13.0, 16.5), str(e.get("name", "")), 14, accent.lerp(UiKit.IVORY, 0.4))
	UiKit.text(canvas, Vector2(0.0, 15.5), str(ch.get("title", "")), 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, w - 10.0)
	UiKit.text(canvas, Vector2(13.0, 33.5), str(e.get("desc", "")), 12, UiKit.MUTED.lerp(UiKit.IVORY, 0.35))
	UiKit.text(canvas, Vector2(0.0, 31.5), "体力 %d　攻撃 %d　魂 %d" % [int(e.get("hp", 0)), int(e.get("damage", 0)), int(e.get("souls", 0))], 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, w - 10.0)


# ---------------------------------------------------------------------------
# Painting (frame)
# ---------------------------------------------------------------------------

func _draw() -> void:
	UiKit.draw_backdrop(self, _bg, "dojo", _t, UiKit.GOLD, 0.64, "motes", 22)
	UiKit.draw_heading(self, 118.0, 28.0, "記録", "", 20, UiKit.IVORY)
	var souls_w := UiKit.draw_souls(self, 620.0, 27.0, Game.get_souls(), 16)
	UiKit.draw_stance_chip(self, 622.0 - souls_w - 4.0, 27.0, Game.selected_stance(), 12)
	# (the content frame is the `ContentPanel` child node, drawn above this backdrop)
	# footer
	UiKit.draw_hints(self, _hint_left(), "↑↓ 選択・スクロール　←→ タブ　Esc 戻る", 349.0, 18.0, 622.0, 11)


func _hint_left() -> String:
	match _tab:
		0:
			return "旅の歩み"
		1:
			return "章別　常・修羅の最高評価"
		2:
			var got: Dictionary = Game.save_data.get("achievements", {})
			var n := 0
			for a in GameData.ACHIEVEMENTS:
				if bool(got.get(str(a.get("id", "")), false)):
					n += 1
			return "達成 %d / %d" % [n, GameData.ACHIEVEMENTS.size()]
		_:
			return "妖怪 七体 ・ 宿敵 五体"
