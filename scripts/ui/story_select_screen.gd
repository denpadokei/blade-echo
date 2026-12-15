class_name StorySelectScreen
extends Control
## StorySelectScreen — 「物語 — 章選択」.
##
## Left column: 5 chapter cards (numeral, name, accent bar, lock / clear state).
## Right column: chapter detail (title, tagline, description), 5 stage rows,
## difficulty toggle (常 / 修羅), reward line and current stance summary.
## Bottom bar: 出撃 (primary) / 研鑽・型 / 記録 / 設定.
## Selection follows focus on the chapter cards and stage rows, so mouse and
## keyboard/gamepad share the same highlight.

var root: Node = null

# Layout (640x360)
const CARD_X := 14.0
const CARD_W := 192.0
const CARD_H := 53.0
const CARD_GAP := 3.0
const CARD_Y := 42.0
const PANEL_X := 222.0
const PANEL_W := 404.0
const PANEL_Y := 38.0
const PANEL_H := 84.0
const ROW_Y := 125.0
const ROW_H := 27.0
const ROW_GAP := 1.0
const DIFF_Y := 269.0
const DIFF_W := 56.0
const DIFF_H := 26.0
const DIFF_GAP := 6.0
const ACTION_Y := 327.0
const ACTION_H := 28.0
const BACK_W := 102.0
const BACK_H := 28.0
## Footer plate: toggle at the top, stance summary (baseline 313) gets clear
## space above the bottom border at y = 320 and below the toggle at y = 295.
const FOOT_Y := 267.0
const FOOT_H := 53.0
const STANCE_LINE_Y := 313.0

var _t: float = 0.0
var _bg: Texture2D = null
var _sel_chapter: int = 0
var _sel_stage: int = 0
var _sel_diff: int = 0

var _ch_box: VBoxContainer = null
var _stage_box: VBoxContainer = null
var _diff_box: HBoxContainer = null
var _action_box: HBoxContainer = null
var _ch_btns: Array[Button] = []
var _ch_sketches: Array[UiKit.Sketch] = []
var _stage_btns: Array[Button] = []
var _stage_sketches: Array[UiKit.Sketch] = []
var _diff_btns: Array[Button] = []
var _btn_launch: Button = null
var _btn_upgrade: Button = null
var _btn_records: Button = null
var _btn_settings: Button = null
var _btn_back: Button = null
var _rows_styled_chapter: int = -1


func _ready() -> void:
	UiKit.setup_screen_root(self, "StorySelectScreen")
	_bg = UiKit.find_texture(["res://assets/bg/dojo_bg.png"])
	UiKit.arm_hover_focus()
	_sel_chapter = clampi(Game.selected_chapter, 0, 4)
	if not Game.is_chapter_unlocked(_sel_chapter):
		_sel_chapter = 0
	_sel_diff = 0
	_sel_stage = _default_stage(_sel_chapter)
	_build()
	_refresh()
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.18)
	if not _ch_btns.is_empty():
		_ch_btns[_sel_chapter].call_deferred("grab_focus")
	set_process(true)


func _process(delta: float) -> void:
	_t += delta
	queue_redraw()


# ---------------------------------------------------------------------------
# State helpers
# ---------------------------------------------------------------------------

func _call_root(method: String, args: Array = []) -> void:
	if root != null and root.has_method(method):
		root.callv(method, args)


func _default_stage(ch: int) -> int:
	if not Game.is_chapter_unlocked(ch):
		return 0
	for i in 5:
		if Game.is_stage_unlocked(ch, i) and Game.best_stage_rank(ch, i, 0) == "-":
			return i
	return 4


## Whether stage `idx` of the selected chapter can be launched on the current
## difficulty (chapter must be unlocked).
func _stage_playable(ch: int, idx: int) -> bool:
	if not Game.is_chapter_unlocked(ch):
		return false
	var base_ok: bool = Game.is_stage_unlocked(ch, idx)
	if _sel_diff == 1:
		return base_ok and Game.is_shura_unlocked(ch)
	return base_ok


func _shura_ok(ch: int) -> bool:
	return Game.is_chapter_unlocked(ch) and Game.is_shura_unlocked(ch)


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build() -> void:
	_btn_back = UiKit.make_button("タイトルへ", Vector2(BACK_W, BACK_H), UiKit.GOLD, false, 15)
	_btn_back.name = "BtnTitle"
	_btn_back.position = Vector2(14.0, 8.0)
	add_child(_btn_back)
	_btn_back.pressed.connect(_go_title)

	# Chapter cards (VBoxContainer column) ------------------------------------
	_ch_box = VBoxContainer.new()
	_ch_box.name = "ChapterList"
	_ch_box.position = Vector2(CARD_X, CARD_Y)
	_ch_box.size = Vector2(CARD_W, 5.0 * CARD_H + 4.0 * CARD_GAP)
	_ch_box.add_theme_constant_override("separation", int(CARD_GAP))
	add_child(_ch_box)
	for i in 5:
		var accent: Color = GameData.chapter(i).get("accent", UiKit.GOLD)
		var b := UiKit.make_card(Vector2(CARD_W, CARD_H), accent, "sfx_confirm")
		b.name = "Chapter%d" % i
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_ch_box.add_child(b)
		var sk := UiKit.add_sketch(b, Rect2(0.0, 0.0, CARD_W, CARD_H), _paint_chapter_card.bind(i))
		_ch_btns.append(b)
		_ch_sketches.append(sk)
		b.focus_entered.connect(_on_chapter_focus.bind(i))
		b.focus_exited.connect(sk.queue_redraw)
		b.pressed.connect(_on_chapter_pressed.bind(i))

	# Stage rows (VBoxContainer list) -----------------------------------------
	_stage_box = VBoxContainer.new()
	_stage_box.name = "StageList"
	_stage_box.position = Vector2(PANEL_X, ROW_Y)
	_stage_box.size = Vector2(PANEL_W, 5.0 * ROW_H + 4.0 * ROW_GAP)
	_stage_box.add_theme_constant_override("separation", int(ROW_GAP))
	add_child(_stage_box)
	for i in 5:
		var b := UiKit.make_card(Vector2(PANEL_W, ROW_H), GameData.chapter(0).get("accent", UiKit.GOLD), "sfx_confirm")
		b.name = "Stage%d" % i
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_stage_box.add_child(b)
		var sk := UiKit.add_sketch(b, Rect2(0.0, 0.0, PANEL_W, ROW_H), _paint_stage_row.bind(i))
		_stage_btns.append(b)
		_stage_sketches.append(sk)
		b.focus_entered.connect(_on_stage_focus.bind(i))
		b.pressed.connect(_on_stage_pressed.bind(i))

	# Difficulty toggle (HBoxContainer) ---------------------------------------
	var group := ButtonGroup.new()
	group.allow_unpress = false
	_diff_box = HBoxContainer.new()
	_diff_box.name = "DiffRow"
	_diff_box.position = Vector2(PANEL_X + 6.0, DIFF_Y)
	_diff_box.size = Vector2(2.0 * DIFF_W + DIFF_GAP, DIFF_H)
	_diff_box.add_theme_constant_override("separation", int(DIFF_GAP))
	add_child(_diff_box)
	var names := ["常", "修羅"]
	for i in 2:
		var accent_d := UiKit.CRIMSON if i == 1 else UiKit.GOLD
		var b := UiKit.make_button(names[i], Vector2(DIFF_W, DIFF_H), accent_d, false, 15)
		b.name = "Diff%d" % i
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(DIFF_W, DIFF_H)
		_diff_box.add_child(b)
		_diff_btns.append(b)
		b.pressed.connect(_on_diff_pressed.bind(i))
		b.focus_entered.connect(_on_diff_focus.bind(i))

	# Bottom action bar (HBoxContainer) ---------------------------------------
	_action_box = HBoxContainer.new()
	_action_box.name = "ActionBar"
	_action_box.position = Vector2(PANEL_X, ACTION_Y)
	_action_box.size = Vector2(PANEL_W, ACTION_H)
	_action_box.add_theme_constant_override("separation", 6)
	add_child(_action_box)

	_btn_launch = UiKit.make_button("出撃", Vector2(132.0, ACTION_H), UiKit.GOLD, true, 16)
	_btn_launch.name = "BtnLaunch"
	_action_box.add_child(_btn_launch)
	_btn_launch.pressed.connect(_on_launch)

	_btn_upgrade = UiKit.make_button("研鑽・型", Vector2(96.0, ACTION_H), UiKit.GOLD, false, 16)
	_btn_upgrade.name = "BtnUpgrade"
	_action_box.add_child(_btn_upgrade)
	_btn_upgrade.pressed.connect(_go_upgrade)

	_btn_records = UiKit.make_button("記録", Vector2(80.0, ACTION_H), UiKit.GOLD, false, 16)
	_btn_records.name = "BtnRecords"
	_action_box.add_child(_btn_records)
	_btn_records.pressed.connect(_go_records)

	_btn_settings = UiKit.make_button("設定", Vector2(78.0, ACTION_H), UiKit.GOLD, false, 16)
	_btn_settings.name = "BtnSettings"
	_action_box.add_child(_btn_settings)
	_btn_settings.pressed.connect(_go_settings)
	for b in [_btn_launch, _btn_upgrade, _btn_records, _btn_settings]:
		(b as Button).size_flags_horizontal = Control.SIZE_EXPAND_FILL


# ---------------------------------------------------------------------------
# Refresh
# ---------------------------------------------------------------------------

func _refresh() -> void:
	var ch_unlocked := Game.is_chapter_unlocked(_sel_chapter)
	var accent: Color = GameData.chapter(_sel_chapter).get("accent", UiKit.GOLD)
	var shura_ok := _shura_ok(_sel_chapter)
	if _sel_diff == 1 and not shura_ok:
		_sel_diff = 0
	if _rows_styled_chapter != _sel_chapter:
		for b in _stage_btns:
			UiKit.style_card(b, accent)
		_rows_styled_chapter = _sel_chapter
	for i in 5:
		_ch_sketches[i].queue_redraw()
		var playable := _stage_playable(_sel_chapter, i)
		UiKit.set_enabled(_stage_btns[i], playable)
		_stage_sketches[i].queue_redraw()
	_diff_btns[0].button_pressed = _sel_diff == 0
	_diff_btns[1].button_pressed = _sel_diff == 1
	UiKit.set_enabled(_diff_btns[0], ch_unlocked)
	UiKit.set_enabled(_diff_btns[1], shura_ok)
	UiKit.set_enabled(_btn_launch, _stage_playable(_sel_chapter, _sel_stage))
	_wire_focus()
	queue_redraw()


func _link(from: Control, dir: String, to: Control) -> void:
	from.set("focus_neighbor_" + dir, from.get_path_to(to))


func _wire_focus() -> void:
	var ch := _ch_btns
	var rows := _stage_btns
	# Right-hand target of the chapter cards: the selected stage row, else the
	# difficulty toggle, else (locked chapter) the first enabled action button.
	var row_target: Button = rows[_sel_stage] if not rows[_sel_stage].disabled else _diff_btns[0]
	if row_target.disabled:
		row_target = _btn_upgrade
	# chapter cards
	for i in 5:
		_link(ch[i], "left", _btn_back)
		_link(ch[i], "top", _btn_back if i == 0 else ch[i - 1])
		_link(ch[i], "bottom", ch[i + 1] if i < 4 else (_btn_launch if not _btn_launch.disabled else _btn_back))
		_link(ch[i], "right", row_target)
	_link(_btn_back, "left", _btn_back)
	_link(_btn_back, "top", _btn_back)
	_link(_btn_back, "bottom", ch[_sel_chapter])
	_link(_btn_back, "right", ch[_sel_chapter])
	# stage rows
	var last_row: int = -1
	for i in 5:
		if not rows[i].disabled:
			last_row = i
	var below_rows: Button = _diff_btns[_sel_diff] if not _diff_btns[_sel_diff].disabled else _diff_btns[0]
	if below_rows.disabled:
		below_rows = _btn_launch if not _btn_launch.disabled else _btn_upgrade
	for i in 5:
		var r := rows[i]
		if r.disabled:
			continue
		_link(r, "left", ch[_sel_chapter])
		_link(r, "right", r)
		_link(r, "top", rows[i - 1] if (i > 0 and not rows[i - 1].disabled) else r)
		_link(r, "bottom", rows[i + 1] if (i < 4 and not rows[i + 1].disabled) else below_rows)
	# difficulty toggle
	for d in 2:
		var b := _diff_btns[d]
		if b.disabled:
			continue
		_link(b, "top", rows[last_row] if last_row >= 0 else ch[_sel_chapter])
		_link(b, "bottom", _btn_launch if not _btn_launch.disabled else _btn_upgrade)
		if d == 0:
			_link(b, "left", ch[_sel_chapter])
			_link(b, "right", _diff_btns[1] if not _diff_btns[1].disabled else b)
		else:
			_link(b, "left", _diff_btns[0])
			_link(b, "right", b)
	# action bar
	_link(_btn_launch, "up", below_rows)
	_link(_btn_launch, "down", _btn_launch)
	_link(_btn_launch, "left", _btn_launch)
	_link(_btn_launch, "right", _btn_upgrade)
	_link(_btn_upgrade, "up", _btn_upgrade)
	_link(_btn_upgrade, "down", _btn_upgrade)
	_link(_btn_upgrade, "left", _btn_launch if not _btn_launch.disabled else ch[_sel_chapter])
	_link(_btn_upgrade, "right", _btn_records)
	_link(_btn_records, "up", _btn_records)
	_link(_btn_records, "down", _btn_records)
	_link(_btn_records, "left", _btn_upgrade)
	_link(_btn_records, "right", _btn_settings)
	_link(_btn_settings, "up", _btn_settings)
	_link(_btn_settings, "down", _btn_settings)
	_link(_btn_settings, "left", _btn_records)
	_link(_btn_settings, "right", _btn_settings)


# ---------------------------------------------------------------------------
# Input handlers
# ---------------------------------------------------------------------------

func _on_chapter_focus(i: int) -> void:
	if i == _sel_chapter:
		return
	_sel_chapter = i
	Game.selected_chapter = _sel_chapter
	_sel_diff = 0
	_sel_stage = _default_stage(i)
	_refresh()


func _on_chapter_pressed(i: int) -> void:
	if i != _sel_chapter:
		_on_chapter_focus(i)


func _on_stage_focus(i: int) -> void:
	if i == _sel_stage or _stage_btns[i].disabled:
		return
	_sel_stage = i
	_refresh()


func _on_stage_pressed(i: int) -> void:
	if _stage_btns[i].disabled:
		return
	if i != _sel_stage:
		_on_stage_focus(i)


## Difficulty follows focus (常 ↔ 修羅 toggle as soon as one receives focus).
func _on_diff_focus(i: int) -> void:
	if _diff_btns[i].disabled or i == _sel_diff:
		return
	_sel_diff = i
	if not _stage_playable(_sel_chapter, _sel_stage):
		_sel_stage = _default_stage(_sel_chapter)
	_refresh()


func _on_diff_pressed(i: int) -> void:
	if _diff_btns[i].disabled:
		return
	if i == _sel_diff:
		_diff_btns[i].button_pressed = true
		return
	_on_diff_focus(i)


func _on_launch() -> void:
	if _btn_launch.disabled:
		UiKit.sfx("sfx_error")
		return
	Game.selected_chapter = _sel_chapter
	Game.selected_difficulty = _sel_diff
	_call_root("start_stage", ["story", _sel_chapter, _sel_stage, _sel_diff])


func _go_title() -> void:
	_call_root("show_title")


func _go_upgrade() -> void:
	_call_root("show_upgrade")


func _go_records() -> void:
	_call_root("show_records")


func _go_settings() -> void:
	_call_root("show_settings")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		UiKit.sfx("sfx_back")
		_go_title()


# ---------------------------------------------------------------------------
# Painting
# ---------------------------------------------------------------------------

func _draw() -> void:
	UiKit.draw_backdrop(self, _bg, "dojo", _t, UiKit.GOLD, 0.62, "motes", 22)
	_draw_header()
	_draw_detail_panel()
	_draw_bottom_info()


func _draw_header() -> void:
	UiKit.draw_heading(self, 118.0, 28.0, "物語", "— 章選択", 20, UiKit.IVORY)
	var souls_w := UiKit.draw_souls(self, 620.0, 27.0, Game.get_souls(), 16)
	UiKit.draw_stance_chip(self, 622.0 - souls_w - 4.0, 27.0, Game.selected_stance(), 12)


func _draw_detail_panel() -> void:
	var ch: Dictionary = GameData.chapter(_sel_chapter)
	var accent: Color = ch.get("accent", UiKit.GOLD)
	var unlocked := Game.is_chapter_unlocked(_sel_chapter)
	UiKit.draw_panel(self, Rect2(PANEL_X, PANEL_Y, PANEL_W, PANEL_H), Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.95), UiKit.BORDER, 1)
	draw_rect(Rect2(PANEL_X, PANEL_Y, 3.0, PANEL_H), accent if unlocked else UiKit.BORDER, true)
	var tx := PANEL_X + 16.0
	# title + lock hint
	UiKit.text(self, Vector2(tx, PANEL_Y + 25.0), str(ch.get("title", "")), 20, UiKit.IVORY if unlocked else UiKit.MUTED)
	if not unlocked:
		UiKit.text(self, Vector2(PANEL_X, PANEL_Y + 24.0), "前章踏破で解放", 12, UiKit.GOLD.darkened(0.12), HORIZONTAL_ALIGNMENT_RIGHT, PANEL_W - 12.0)
	else:
		var tw := UiKit.text_w(str(ch.get("title", "")), 20)
		UiKit.draw_diamond(self, Vector2(tx + tw + 14.0, PANEL_Y + 18.0), 4.0, accent, true)
	# tagline
	UiKit.text(self, Vector2(tx, PANEL_Y + 43.0), str(ch.get("tagline", "")), 12, accent.lerp(UiKit.MUTED, 0.2) if unlocked else UiKit.MUTED.darkened(0.1))
	# description (body copy, wraps to 2 lines at 12px)
	var lines := UiKit.wrap_text(str(ch.get("desc", "")), 12, PANEL_W - 30.0)
	var y := PANEL_Y + 58.0
	for i in mini(lines.size(), 2):
		UiKit.text(self, Vector2(tx, y), lines[i], 12, UiKit.MUTED)
		y += 15.0


func _draw_bottom_info() -> void:
	var unlocked := Game.is_chapter_unlocked(_sel_chapter)
	var shura_ok := _shura_ok(_sel_chapter)
	var info: Dictionary = GameData.stage(_sel_chapter, _sel_stage)
	var kind := str(info.get("kind", "standard"))
	var base_souls: int = GameData.stage_soul_base(_sel_chapter, _sel_stage, kind)
	# footer block: difficulty toggle, reward line and stance summary sit on their
	# own dark plate so they stay readable over any backdrop artwork
	UiKit.draw_panel(self, Rect2(PANEL_X, FOOT_Y, PANEL_W, FOOT_H), Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.78), UiKit.BORDER, 1)
	var ty := DIFF_Y + 17.0
	# hint right of the toggle
	if unlocked and not shura_ok:
		UiKit.text(self, Vector2(PANEL_X + 136.0, ty), "章踏破で解放", 11, UiKit.MUTED)
	elif _sel_diff == 1:
		UiKit.text(self, Vector2(PANEL_X + 136.0, ty), "敵強化・魂1.6倍", 11, UiKit.DANGER_TEXT)
	# reward (right aligned)
	UiKit.text(self, Vector2(PANEL_X, ty), "基本報酬　魂 +" + str(base_souls), 12, UiKit.GOLD.darkened(0.04), HORIZONTAL_ALIGNMENT_RIGHT, PANEL_W - 2.0)
	# current stance summary
	var st: Dictionary = Game.selected_stance()
	var st_col: Color = st.get("color", UiKit.GOLD)
	var sx := PANEL_X + 8.0
	var sy := STANCE_LINE_Y
	UiKit.text(self, Vector2(sx, sy), "型：", 12, UiKit.MUTED)
	var x := sx + UiKit.text_w("型：", 12)
	UiKit.text(self, Vector2(x, sy), str(st.get("name", "")), 12, st_col)
	x += UiKit.text_w(str(st.get("name", "")), 12) + 6.0
	var dl := UiKit.wrap_text(str(st.get("desc", "")), 12, PANEL_X + PANEL_W - 8.0 - x)
	if not dl.is_empty():
		UiKit.text(self, Vector2(x, sy), dl[0], 12, UiKit.MUTED)


## Small crimson 「修」 seal shown next to a clear badge when the slot has also
## been cleared on 修羅. `right_x` is its right edge, `center_y` its centre.
func _draw_shura_mark(canvas: CanvasItem, right_x: float, center_y: float) -> void:
	var r := Rect2(roundf(right_x - 16.0), roundf(center_y - 8.0), 16.0, 16.0)
	canvas.draw_rect(r, Color(UiKit.CRIMSON.r, UiKit.CRIMSON.g, UiKit.CRIMSON.b, 0.22), true)
	canvas.draw_rect(r, Color(UiKit.CRIMSON.r, UiKit.CRIMSON.g, UiKit.CRIMSON.b, 0.9), false, 1.0)
	UiKit.text_mid(canvas, r, "修", 11, UiKit.DANGER_TEXT)


func _paint_chapter_card(canvas: Control, i: int) -> void:
	var ch: Dictionary = GameData.chapter(i)
	var accent: Color = ch.get("accent", UiKit.GOLD)
	var unlocked := Game.is_chapter_unlocked(i)
	var selected := i == _sel_chapter
	var focused: bool = i < _ch_btns.size() and _ch_btns[i].has_focus()
	var w := canvas.size.x
	var h := canvas.size.y
	# left accent bar
	canvas.draw_rect(Rect2(0.0, 0.0, 4.0, h), accent if unlocked else UiKit.BORDER, true)
	# selected frame (the button's own focus style takes over while focused)
	if selected:
		var fc := accent if unlocked else UiKit.MUTED.darkened(0.1)
		if focused:
			canvas.draw_rect(Rect2(4.0, 2.0, w - 4.0, h - 4.0), Color(fc.r, fc.g, fc.b, 0.08), true)
		else:
			canvas.draw_rect(Rect2(2.0, 1.0, w - 3.0, h - 2.0), Color(fc.r, fc.g, fc.b, 0.10), true)
			canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), fc, false, 1.0)
	# numeral + name
	UiKit.text_v(canvas, Rect2(14.0, 5.0, 110.0, 15.0), str(ch.get("numeral", "")), 11, accent if unlocked else UiKit.MUTED.darkened(0.15))
	UiKit.text_v(canvas, Rect2(14.0, 21.0, 130.0, 24.0), str(ch.get("name", "")), 16, UiKit.IVORY if unlocked else UiKit.MUTED.darkened(0.12))
	# right side status
	if not unlocked:
		UiKit.text_v(canvas, Rect2(0.0, 0.0, w - 10.0, h), "未開放", 11, UiKit.MUTED.darkened(0.15), HORIZONTAL_ALIGNMENT_RIGHT)
	else:
		var boss_rank := Game.best_stage_rank(i, 4, 0)
		if boss_rank != "-" and boss_rank != "":
			UiKit.draw_rank_badge(canvas, Rect2(w - 36.0, 14.0, 24.0, 24.0), boss_rank)
			if bool(Game.save_data.get("shura_cleared", {}).get(str(i), false)):
				_draw_shura_mark(canvas, w - 40.0, 26.0)
		else:
			UiKit.text_v(canvas, Rect2(0.0, 0.0, w - 10.0, h), "未踏破", 11, UiKit.MUTED.darkened(0.05), HORIZONTAL_ALIGNMENT_RIGHT)


func _paint_stage_row(canvas: Control, i: int) -> void:
	var ch: Dictionary = GameData.chapter(_sel_chapter)
	var accent: Color = ch.get("accent", UiKit.GOLD)
	var info: Dictionary = GameData.stage(_sel_chapter, i)
	var unlocked := _stage_playable(_sel_chapter, i)
	var selected := i == _sel_stage
	var w := canvas.size.x
	var h := canvas.size.y
	if selected:
		var fc := accent if unlocked else UiKit.MUTED.darkened(0.15)
		canvas.draw_rect(Rect2(1.0, 1.0, w - 2.0, h - 2.0), Color(fc.r, fc.g, fc.b, 0.11 if unlocked else 0.04), true)
		canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), fc, false, 1.0)
		canvas.draw_rect(Rect2(2.0, 3.0, 3.0, h - 6.0), fc, true)
	# stage number
	UiKit.text_v(canvas, Rect2(13.0, 0.0, 22.0, h), "%02d" % (i + 1), 11, accent if unlocked else UiKit.MUTED.darkened(0.2))
	# stage name
	var nm := str(info.get("name", ""))
	UiKit.text_v(canvas, Rect2(40.0, 0.0, 150.0, h), nm, 16, UiKit.IVORY if unlocked else UiKit.MUTED.darkened(0.12))
	var nx := 40.0 + UiKit.text_w(nm, 16) + 10.0
	# kind tag
	var kind := str(info.get("kind", "standard"))
	var kind_label := "通常"
	var kind_col := UiKit.MUTED
	if kind == "elite":
		kind_label = "強敵"
		kind_col = UiKit.GOLD
	elif kind == "boss":
		kind_label = "宿敵"
		kind_col = UiKit.DANGER_TEXT
	var tag_col := kind_col if unlocked else UiKit.MUTED.darkened(0.2)
	var tw := UiKit.draw_tag(canvas, Vector2(nx, floorf((h - 16.0) * 0.5)), kind_label, tag_col, 11, 16.0)
	nx += tw + 8.0
	if kind == "boss":
		UiKit.text_v(canvas, Rect2(nx, 0.0, 150.0, h), str(ch.get("boss_name", "")), 11, accent.lerp(UiKit.MUTED, 0.25) if unlocked else UiKit.MUTED.darkened(0.2))
	# right side: lock / clear state + best rank badge
	var rx := w - 10.0
	if not unlocked:
		UiKit.text_v(canvas, Rect2(0.0, 0.0, rx, h), "未開放", 11, UiKit.MUTED.darkened(0.15), HORIZONTAL_ALIGNMENT_RIGHT)
	else:
		var rank := Game.best_stage_rank(_sel_chapter, i, _sel_diff)
		if rank != "-" and rank != "":
			var bw := 28.0 if rank == "SSS" else 24.0
			var badge_rect := Rect2(rx - bw, floorf((h - 22.0) * 0.5), bw, 22.0)
			UiKit.draw_rank_badge(canvas, badge_rect, rank)
			var label_right := badge_rect.position.x - 6.0
			# on 常, flag slots that have also been cleared on 修羅
			if _sel_diff == 0:
				var rs := Game.best_stage_rank(_sel_chapter, i, 1)
				if rs != "-" and rs != "":
					_draw_shura_mark(canvas, label_right, h * 0.5)
					label_right -= 20.0
			UiKit.text_v(canvas, Rect2(0.0, 0.0, label_right, h), "踏破", 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)
		else:
			UiKit.text_v(canvas, Rect2(0.0, 0.0, rx - 2.0, h), "未踏破", 11, UiKit.MUTED.darkened(0.05), HORIZONTAL_ALIGNMENT_RIGHT)
