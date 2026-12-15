class_name TitleScreen
extends Control
## TitleScreen — 「刃響 — BLADE ECHO」 title lockup, main menu and quit confirm.
##
## Layout (640x360): left half = logo lockup (刃響 / BLADE ECHO / tagline /
## current progress), right column = 7 menu buttons in a VBoxContainer,
## top-right = souls counter, bottom = control hints + version. All visuals
## outside the controls are painted in `_draw` so the screen also works without
## any background texture. The quit confirmation modal is fully container-based.

var root: Node = null

const MENU_ITEMS: Array = [
	{"id": "story", "label": "物語"},
	{"id": "endless", "label": "百鬼夜行"},
	{"id": "training", "label": "修練場"},
	{"id": "upgrade", "label": "研鑽・型"},
	{"id": "records", "label": "記録"},
	{"id": "settings", "label": "設定"},
	{"id": "quit", "label": "終了"},
]
const MENU_X := 430.0
const MENU_W := 188.0
const MENU_H := 30.0
const MENU_GAP := 4.0
const MENU_Y := 58.0
const LOGO_X := 40.0
const LOGO_SIZE := 64
const LOGO_TOP := 56.0

var _t: float = 0.0
var _bg: Texture2D = null
var _spaced: FontVariation = null
var _menu_box: VBoxContainer = null
var _menu_buttons: Array[Button] = []
var _endless_locked: bool = false
var _confirm: Control = null


func _ready() -> void:
	UiKit.setup_screen_root(self, "TitleScreen")
	_bg = UiKit.find_texture(["res://assets/bg/title_bg.png"])
	UiKit.arm_hover_focus()
	_spaced = FontVariation.new()
	_spaced.base_font = UiKit.font()
	_spaced.spacing_glyph = 6
	_build_menu()
	_intro()
	set_process(true)
	if not _menu_buttons.is_empty():
		_menu_buttons[0].call_deferred("grab_focus")


func _process(delta: float) -> void:
	_t += delta
	queue_redraw()


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build_menu() -> void:
	_endless_locked = not Game.is_chapter_unlocked(1)
	var total_h: float = float(MENU_ITEMS.size()) * MENU_H + float(MENU_ITEMS.size() - 1) * MENU_GAP
	_menu_box = VBoxContainer.new()
	_menu_box.name = "MenuList"
	_menu_box.position = Vector2(MENU_X, MENU_Y)
	_menu_box.size = Vector2(MENU_W, total_h)
	_menu_box.custom_minimum_size = Vector2(MENU_W, total_h)
	_menu_box.add_theme_constant_override("separation", int(MENU_GAP))
	add_child(_menu_box)
	for i in MENU_ITEMS.size():
		var item: Dictionary = MENU_ITEMS[i]
		var id := str(item["id"])
		var b := UiKit.make_button(str(item["label"]), Vector2(MENU_W, MENU_H), UiKit.GOLD, false, UiKit.FONT_MENU_BUTTON)
		b.name = "Menu_" + id
		b.custom_minimum_size = Vector2(MENU_W, MENU_H)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_menu_box.add_child(b)
		if id == "endless" and _endless_locked:
			UiKit.set_enabled(b, false)
		b.pressed.connect(_on_menu.bind(id))
		_menu_buttons.append(b)
	# up/down wraps around the enabled buttons; left/right stay inside the column
	var chain: Array[Button] = []
	for b in _menu_buttons:
		if b.focus_mode == Control.FOCUS_ALL:
			chain.append(b)
	for i in chain.size():
		var b := chain[i]
		var prev: Button = chain[(i - 1 + chain.size()) % chain.size()]
		var next: Button = chain[(i + 1) % chain.size()]
		b.focus_neighbor_top = b.get_path_to(prev)
		b.focus_neighbor_bottom = b.get_path_to(next)
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)
		b.focus_previous = b.get_path_to(prev)
		b.focus_next = b.get_path_to(next)


func _intro() -> void:
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.18)
	# modulate-only stagger: button positions belong to the VBoxContainer
	UiKit.stagger_in(self, _menu_buttons, 0.028, Vector2.ZERO, 0.16)


# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

func _call_root(method: String, args: Array = []) -> void:
	if root != null and root.has_method(method):
		root.callv(method, args)


func _on_menu(id: String) -> void:
	match id:
		"story":
			_call_root("show_story_select")
		"endless":
			if _endless_locked:
				UiKit.sfx("sfx_error")
			else:
				_call_root("start_stage", ["endless", 0, 0, 0])
		"training":
			_call_root("start_stage", ["training", 0, 0, 0])
		"upgrade":
			_call_root("show_upgrade")
		"records":
			_call_root("show_records")
		"settings":
			_call_root("show_settings")
		"quit":
			_open_quit_confirm()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if _confirm != null:
			get_viewport().set_input_as_handled()
			UiKit.sfx("sfx_back")
			_close_quit_confirm()
		# Otherwise ui_cancel does nothing on the title screen (contract 7.3).


# ---------------------------------------------------------------------------
# Quit confirmation overlay (themed + container-based)
# ---------------------------------------------------------------------------

func _open_quit_confirm() -> void:
	if _confirm != null:
		return
	# Freeze focus on the menu underneath while the modal is open.
	for b in _menu_buttons:
		b.focus_mode = Control.FOCUS_NONE

	_confirm = Control.new()
	_confirm.name = "QuitConfirm"
	_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_confirm)
	_confirm.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var dim := ColorRect.new()
	dim.name = "QuitDim"
	dim.color = UiKit.DIM
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_confirm.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.name = "QuitCenter"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirm.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var panel := PanelContainer.new()
	panel.name = "QuitPanel"
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiKit.panel_style(UiKit.GOLD, Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.98), 16, true))
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.name = "QuitBox"
	box.custom_minimum_size = Vector2(288.0, 0.0)
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	var title := Label.new()
	title.name = "QuitTitle"
	title.text = "終了しますか？"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", UiKit.IVORY)
	box.add_child(title)

	var rule := ColorRect.new()
	rule.color = Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.9)
	rule.custom_minimum_size = Vector2(0.0, 1.0)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule)

	var body := Label.new()
	body.name = "QuitBody"
	body.text = "ここまでの記録は保存されています。"
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_theme_font_size_override("font_size", UiKit.FONT_BODY)
	body.add_theme_color_override("font_color", UiKit.MUTED)
	box.add_child(body)

	var row := HBoxContainer.new()
	row.name = "QuitButtons"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)

	var yes_btn := UiKit.make_button("はい", Vector2(108.0, 30.0), UiKit.CRIMSON, false, UiKit.FONT_MENU_BUTTON)
	yes_btn.name = "QuitYes"
	row.add_child(yes_btn)
	yes_btn.pressed.connect(_on_quit_yes)

	var no_btn := UiKit.make_button("いいえ", Vector2(108.0, 30.0), UiKit.GOLD, true, UiKit.FONT_MENU_BUTTON)
	no_btn.name = "QuitNo"
	row.add_child(no_btn)
	no_btn.pressed.connect(_on_quit_no)

	yes_btn.focus_neighbor_left = yes_btn.get_path_to(no_btn)
	yes_btn.focus_neighbor_right = yes_btn.get_path_to(no_btn)
	yes_btn.focus_neighbor_top = yes_btn.get_path_to(yes_btn)
	yes_btn.focus_neighbor_bottom = yes_btn.get_path_to(yes_btn)
	no_btn.focus_neighbor_left = no_btn.get_path_to(yes_btn)
	no_btn.focus_neighbor_right = no_btn.get_path_to(yes_btn)
	no_btn.focus_neighbor_top = no_btn.get_path_to(no_btn)
	no_btn.focus_neighbor_bottom = no_btn.get_path_to(no_btn)
	no_btn.call_deferred("grab_focus")


func _on_quit_yes() -> void:
	UiKit.sfx("sfx_confirm")
	var tree := get_tree()
	if tree != null:
		tree.quit()


func _on_quit_no() -> void:
	UiKit.sfx("sfx_back")
	_close_quit_confirm()


func _close_quit_confirm() -> void:
	if _confirm == null:
		return
	_confirm.queue_free()
	_confirm = null
	_endless_locked = not Game.is_chapter_unlocked(1)
	for i in _menu_buttons.size():
		var b := _menu_buttons[i]
		var locked_here: bool = i == 1 and _endless_locked
		b.focus_mode = Control.FOCUS_NONE if locked_here else Control.FOCUS_ALL
	if not _menu_buttons.is_empty():
		_menu_buttons[_menu_buttons.size() - 1].grab_focus()


# ---------------------------------------------------------------------------
# Painting
# ---------------------------------------------------------------------------

func _draw() -> void:
	UiKit.draw_backdrop(self, _bg, "night", _t, UiKit.GOLD, 0.58, "petals", 18)
	_draw_lockup()
	_draw_top_right()
	_draw_endless_hint()
	_draw_footer()


func _draw_lockup() -> void:
	var f := UiKit.font()
	var asc := f.get_ascent(LOGO_SIZE)
	var base_y := LOGO_TOP + asc
	# crimson echo shadow with a slow, 1px stepping drift (frozen under reduce_motion)
	var calm: bool = UiKit.reduce_motion()
	var drift := 0.0 if calm else roundf(sin(_t * 0.9) * 0.6)
	var sh := Vector2(3.0 + drift, 4.0)
	UiKit.text(self, Vector2(LOGO_X, base_y) + sh, "刃響", LOGO_SIZE, Color(UiKit.CRIMSON.r, UiKit.CRIMSON.g, UiKit.CRIMSON.b, 0.92))
	UiKit.text(self, Vector2(LOGO_X + 1.0, base_y + 1.0), "刃響", LOGO_SIZE, Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.85))
	UiKit.text(self, Vector2(LOGO_X, base_y), "刃響", LOGO_SIZE, UiKit.IVORY)
	# crimson seal 「斬」
	var seal_x := LOGO_X + UiKit.text_w("刃響", LOGO_SIZE) + 12.0
	var seal_col := UiKit.CRIMSON.lerp(UiKit.GOLD, 0.05 if calm else 0.05 + 0.05 * sin(_t * 2.0))
	UiKit.draw_seal(self, Rect2(seal_x, LOGO_TOP + 2.0, 26.0, 26.0), "斬", seal_col, UiKit.IVORY, 16)
	# spaced latin caps
	var echo := "BLADE ECHO"
	var ex := LOGO_X + 4.0
	var ey := base_y + 31.0
	draw_string(_spaced, Vector2(ex + 1.0, ey + 1.0), echo, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.7))
	draw_string(_spaced, Vector2(ex, ey), echo, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, UiKit.GOLD)
	var ew: float = _spaced.get_string_size(echo, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	# gold rule with crimson seal
	var rule_y := ey + 14.0
	UiKit.draw_rule(self, LOGO_X + 2.0, LOGO_X + 2.0 + maxf(ew, 200.0) + 14.0, rule_y, UiKit.GOLD, true, 0.6)
	# tagline
	var tag_y := rule_y + 30.0
	UiKit.text_shadow(self, Vector2(LOGO_X + 2.0, tag_y), "一閃、響け。", 20, UiKit.IVORY, Color(0.0, 0.0, 0.0, 0.55), Vector2(2.0, 2.0))
	UiKit.text(self, Vector2(LOGO_X + 3.0, tag_y + 21.0), "月夜に刃を鳴らし、百鬼を斬り伏せる。", 12, UiKit.MUTED)
	# progress line
	var unlocked := clampi(int(Game.save_data.get("unlocked_chapters", 1)), 1, 5)
	var ch_info: Dictionary = GameData.chapter(unlocked - 1)
	var ch_title := str(ch_info.get("title", ""))
	var px := LOGO_X + 3.0
	var py := tag_y + 46.0
	UiKit.draw_diamond(self, Vector2(px + 4.0, py - 4.0), 3.5, UiKit.CRIMSON, true)
	var lead := "現在地　" if unlocked > 1 else "物語　"
	UiKit.text(self, Vector2(px + 14.0, py), lead, 12, UiKit.MUTED)
	var lw := UiKit.text_w(lead, 12)
	UiKit.text(self, Vector2(px + 14.0 + lw, py), ch_title, 13, UiKit.IVORY)
	var cw := UiKit.text_w(ch_title, 13)
	UiKit.text(self, Vector2(px + 14.0 + lw + cw + 6.0, py), "解放中" if unlocked > 1 else "より", 12, UiKit.GOLD.darkened(0.05))


func _draw_top_right() -> void:
	UiKit.draw_souls(self, 622.0, 31.0, Game.get_souls(), 16)


func _draw_endless_hint() -> void:
	if not _endless_locked:
		return
	var idx := 1
	var by := _menu_box.position.y + float(idx) * (MENU_H + MENU_GAP)
	var hint := "第一章踏破で解放"
	var tw := UiKit.text_w(hint, 11)
	var th := 20.0
	var tag_w := tw + 26.0
	var tag := Rect2(_menu_box.position.x - 10.0 - tag_w, by + (MENU_H - th) * 0.5, tag_w, th)
	draw_rect(tag, Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.86), true)
	draw_rect(tag, Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 1.0), false, 1.0)
	# tiny padlock
	var lx := tag.position.x + 7.0
	var ly := tag.position.y + 5.0
	var lc := UiKit.MUTED.darkened(0.05)
	draw_rect(Rect2(lx, ly + 4.0, 8.0, 6.0), lc, true)
	draw_rect(Rect2(lx + 1.0, ly + 1.0, 1.0, 4.0), lc, true)
	draw_rect(Rect2(lx + 6.0, ly + 1.0, 1.0, 4.0), lc, true)
	draw_rect(Rect2(lx + 1.0, ly + 1.0, 6.0, 1.0), lc, true)
	UiKit.text(self, Vector2(tag.position.x + 20.0, tag.position.y + 14.5), hint, 11, UiKit.MUTED)


func _draw_footer() -> void:
	draw_rect(Rect2(18.0, 330.0, 604.0, 1.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.85), true)
	UiKit.text(self, Vector2(20.0, 348.0), "↑↓ 選択　Enter 決定　Esc 戻る", 11, UiKit.MUTED)
	UiKit.text(self, Vector2(0.0, 348.0), "v" + GameData.VERSION, 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, 620.0)
