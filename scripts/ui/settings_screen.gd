class_name SettingsScreen
extends Control
## SettingsScreen — 「設定」 (CONTRACT_V2 §7.3 / §8).
##
## Rows live in one VBoxContainer inside the centre panel:
##   音量        : マスター音量 / 音楽音量 / 効果音量   (HSlider, 0..100 step 5)
##   表示・演出  : 画面揺れ / ダメージ表示 / フルスクリーン /
##                 演出を控えめに / パーティクル / 振動   (CheckBox)
## Every change is written straight through `Game.set_setting()` which saves
## and applies it. Initial values are read with `Game.get_setting(key, default)`.
## The controls themselves are real HSlider / CheckBox nodes styled by the shared
## Theme (blade_echo_theme.tres); the focused row gets a gold frame so keyboard
## and gamepad focus is always obvious.

var root: Node = null

const PANEL_RECT := Rect2(112.0, 38.0, 416.0, 286.0)
const ROWS_PAD_X := 10.0
const ROWS_PAD_Y := 8.0
const ROWS_W := 396.0
const ROW_GAP := 1
const SECTION_H := 16.0
## Extra breathing space inserted above the 「表示・演出」 section header.
const SECTION_GAP_H := 4.0
const VOL_H := 26.0
const CHK_H := 24.0
const SLIDER_ANCHOR_L := 0.40
const SLIDER_ANCHOR_R := 0.78
const SLIDER_H := 22.0
const BACK_W := 102.0
const BACK_H := 28.0

const VOL_KEYS: Array = ["master_volume", "music_volume", "sfx_volume"]
const VOL_LABELS: Array = ["マスター音量", "音楽音量", "効果音量"]
const VOL_DEFAULTS: Array = [0.8, 0.65, 0.8]
const CHK_KEYS: Array = ["screen_shake", "damage_numbers", "fullscreen", "reduce_motion", "particles", "vibration"]
const CHK_LABELS: Array = ["画面揺れ", "ダメージ表示", "フルスクリーン", "演出を控えめに", "パーティクル", "振動"]
const CHK_DEFAULTS: Array = [true, true, false, false, true, true]

var _t: float = 0.0
var _bg: Texture2D = null
var _loading: bool = true
var _btn_back: Button = null
var _rows_box: VBoxContainer = null
var _sliders: Dictionary = {}
var _checks: Dictionary = {}
var _value_sketches: Dictionary = {}
var _last_tick_ms: int = 0


func _ready() -> void:
	UiKit.setup_screen_root(self, "SettingsScreen")
	_bg = UiKit.find_texture(["res://assets/bg/dojo_bg.png"])
	UiKit.arm_hover_focus()
	_build()
	_loading = false
	_apply_initial_values()
	_wire_focus()
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.18)
	if not _sliders.is_empty():
		(_sliders["master_volume"] as HSlider).call_deferred("grab_focus")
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

	_rows_box = VBoxContainer.new()
	_rows_box.name = "SettingsRows"
	_rows_box.position = Vector2(PANEL_RECT.position.x + ROWS_PAD_X, PANEL_RECT.position.y + ROWS_PAD_Y)
	_rows_box.size = Vector2(ROWS_W, PANEL_RECT.size.y - ROWS_PAD_Y * 2.0)
	_rows_box.add_theme_constant_override("separation", ROW_GAP)
	add_child(_rows_box)

	# Row order: [section 音量] vol x3 [section 表示・演出] chk x6 -------------
	_rows_box.add_child(_make_section("音量"))
	for i in VOL_KEYS.size():
		_rows_box.add_child(_make_volume_row(i))
	var sec_gap := Control.new()
	sec_gap.name = "SectionGap"
	sec_gap.custom_minimum_size = Vector2(0.0, SECTION_GAP_H)
	sec_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows_box.add_child(sec_gap)
	_rows_box.add_child(_make_section("表示・演出"))
	for i in CHK_KEYS.size():
		_rows_box.add_child(_make_check_row(i))


func _make_section(label: String) -> UiKit.Sketch:
	var sk := UiKit.Sketch.new()
	sk.name = "Section"
	sk.painter = _paint_section.bind(label)
	sk.size = Vector2(ROWS_W, SECTION_H)
	sk.custom_minimum_size = Vector2(ROWS_W, SECTION_H)
	sk.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return sk


func _paint_section(canvas: Control, label: String) -> void:
	UiKit.draw_section(canvas, 6.0, 14.0, label, canvas.size.x - 6.0, UiKit.GOLD, 15)


func _make_volume_row(i: int) -> Control:
	var key := str(VOL_KEYS[i])
	var row := Control.new()
	row.name = "VolRow_" + key
	row.custom_minimum_size = Vector2(ROWS_W, VOL_H)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var s := HSlider.new()
	s.name = "Slider_" + key
	s.min_value = 0.0
	s.max_value = 100.0
	s.step = 5.0
	s.focus_mode = Control.FOCUS_ALL
	s.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	# anchored inside the row (no absolute row coordinates)
	s.anchor_left = SLIDER_ANCHOR_L
	s.anchor_right = SLIDER_ANCHOR_R
	s.anchor_top = 0.5
	s.anchor_bottom = 0.5
	s.offset_left = 0.0
	s.offset_right = 0.0
	s.offset_top = -SLIDER_H * 0.5
	s.offset_bottom = SLIDER_H * 0.5
	s.custom_minimum_size = Vector2(0.0, SLIDER_H)
	s.size_flags_horizontal = Control.SIZE_FILL
	row.add_child(s)
	_sliders[key] = s

	# background/focus frame behind the slider, text on top (both ignore the mouse)
	var bg := UiKit.add_sketch(row, Rect2(0.0, 0.0, ROWS_W, VOL_H), _paint_row_bg.bind(s))
	row.move_child(bg, 0)
	var txt := UiKit.add_sketch(row, Rect2(0.0, 0.0, ROWS_W, VOL_H), _paint_vol_text.bind(i))
	_value_sketches[key] = txt

	s.focus_entered.connect(_on_ctrl_focus.bind(bg))
	s.focus_exited.connect(_on_ctrl_blur.bind(bg))
	s.focus_entered.connect(_play_select)
	s.value_changed.connect(_on_volume_changed.bind(key, txt))
	return row


func _make_check_row(i: int) -> Control:
	var key := str(CHK_KEYS[i])
	var row := Control.new()
	row.name = "ChkRow_" + key
	row.custom_minimum_size = Vector2(ROWS_W, CHK_H)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var bg := UiKit.add_sketch(row, Rect2(0.0, 0.0, ROWS_W, CHK_H), _paint_check_bg.bind(key))
	_checks[key] = null  # placeholder so _paint_check_bg can resolve the control lazily

	var c := CheckBox.new()
	c.name = "Check_" + key
	c.text = str(CHK_LABELS[i])
	c.focus_mode = Control.FOCUS_ALL
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.clip_contents = false
	row.add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_checks[key] = c

	row.move_child(bg, 0)
	c.focus_entered.connect(_on_ctrl_focus.bind(bg))
	c.focus_exited.connect(_on_ctrl_blur.bind(bg))
	c.focus_entered.connect(_play_select)
	c.mouse_entered.connect(_on_check_hover.bind(c))
	c.toggled.connect(_on_check_toggled.bind(key))
	return row


func _on_ctrl_focus(bg_sketch: UiKit.Sketch) -> void:
	if bg_sketch != null and is_instance_valid(bg_sketch):
		bg_sketch.queue_redraw()


func _on_ctrl_blur(bg_sketch: UiKit.Sketch) -> void:
	if bg_sketch != null and is_instance_valid(bg_sketch):
		bg_sketch.queue_redraw()


func _play_select() -> void:
	UiKit.sfx("sfx_select")


func _on_check_hover(c: CheckBox) -> void:
	if UiKit.is_hover_focus_armed() and not c.disabled and c.is_visible_in_tree() and not c.has_focus():
		c.grab_focus()


# ---------------------------------------------------------------------------
# Initial values & focus wiring
# ---------------------------------------------------------------------------

func _apply_initial_values() -> void:
	for i in VOL_KEYS.size():
		var key := str(VOL_KEYS[i])
		var v := clampf(float(UiKit.get_setting(key, VOL_DEFAULTS[i])), 0.0, 1.0)
		var s: HSlider = _sliders[key]
		s.set_value_no_signal(roundf(v * 100.0))
		(_value_sketches[key] as UiKit.Sketch).queue_redraw()
	for i in CHK_KEYS.size():
		var key := str(CHK_KEYS[i])
		var c: CheckBox = _checks.get(key, null)
		if c != null:
			c.set_pressed_no_signal(bool(UiKit.get_setting(key, CHK_DEFAULTS[i])))


func _wire_focus() -> void:
	# vertical chain: back -> sliders -> checks -> back
	var order: Array = [_btn_back]
	for key_v in VOL_KEYS:
		order.append(_sliders[str(key_v)])
	for key_v in CHK_KEYS:
		order.append(_checks[str(key_v)])
	for i in order.size():
		var c: Control = order[i]
		var prev: Control = order[(i - 1 + order.size()) % order.size()]
		var next: Control = order[(i + 1) % order.size()]
		c.set("focus_neighbor_top", c.get_path_to(prev))
		c.set("focus_neighbor_bottom", c.get_path_to(next))
		c.set("focus_neighbor_left", c.get_path_to(c))
		c.set("focus_neighbor_right", c.get_path_to(c))
		c.set("focus_previous", c.get_path_to(prev))
		c.set("focus_next", c.get_path_to(next))


# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------

func _call_root(method: String, args: Array = []) -> void:
	if root != null and root.has_method(method):
		root.callv(method, args)


func _go_title() -> void:
	_call_root("show_title")


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		UiKit.sfx("sfx_back")
		_go_title()


func _on_volume_changed(value: float, key: String, txt_sketch: UiKit.Sketch) -> void:
	if _loading:
		return
	var v := clampf(value / 100.0, 0.0, 1.0)
	Game.set_setting(key, v)
	if txt_sketch != null and is_instance_valid(txt_sketch):
		txt_sketch.queue_redraw()
	# soft ticking while dragging / holding left-right (throttled)
	var now := Time.get_ticks_msec()
	if now - _last_tick_ms > 70:
		_last_tick_ms = now
		UiKit.sfx("sfx_select", 0.92 + value / 420.0)


func _on_check_toggled(pressed: bool, key: String) -> void:
	if _loading:
		return
	Game.set_setting(key, pressed)
	UiKit.sfx("sfx_confirm")
	# reduce_motion may have just changed: drop any in-flight button feel tween
	if key == "reduce_motion" and _btn_back != null:
		UiKit.reset_button_feel(_btn_back)


# ---------------------------------------------------------------------------
# Row painters
# ---------------------------------------------------------------------------

func _paint_row_bg(canvas: Control, ctrl: Control) -> void:
	var w := canvas.size.x
	var h := canvas.size.y
	var focused: bool = ctrl != null and is_instance_valid(ctrl) and ctrl.has_focus()
	if focused:
		canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.09), true)
		canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), UiKit.GOLD, false, 1.0)
		canvas.draw_rect(Rect2(0.0, 0.0, 3.0, h), UiKit.GOLD, true)
	else:
		canvas.draw_rect(Rect2(10.0, h - 1.0, w - 20.0, 1.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.65), true)


## Check rows repaint their focus frame from the CheckBox's own focus state
## (the Sketch is connected only through the CheckBox signals, so it looks up
## the control by key).
func _paint_check_bg(canvas: Control, key: String) -> void:
	var c: CheckBox = _checks.get(key, null)
	_paint_row_bg(canvas, c)


func _paint_vol_text(canvas: Control, i: int) -> void:
	var key := str(VOL_KEYS[i])
	var w := canvas.size.x
	var h := canvas.size.y
	UiKit.text_v(canvas, Rect2(16.0, 0.0, 150.0, h), str(VOL_LABELS[i]), 15, UiKit.IVORY)
	var s: HSlider = _sliders.get(key, null)
	var pct := 0
	if s != null:
		pct = int(roundf(s.value))
	UiKit.text_v(canvas, Rect2(0.0, 0.0, w - 14.0, h), "%d%%" % pct, 15, UiKit.GOLD if pct > 0 else UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT)


# ---------------------------------------------------------------------------
# Painting (frame)
# ---------------------------------------------------------------------------

func _draw() -> void:
	UiKit.draw_backdrop(self, _bg, "dojo", _t, UiKit.GOLD, 0.64, "motes", 22)
	UiKit.draw_heading(self, 122.0, 28.0, "設定", "", 20, UiKit.IVORY)
	UiKit.text(self, Vector2(0.0, 28.0), "設定は自動保存されます", 12, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, 622.0)
	# centre panel
	UiKit.draw_panel(self, PANEL_RECT, Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.96), UiKit.BORDER, 1)
	draw_rect(Rect2(PANEL_RECT.position.x, PANEL_RECT.position.y, PANEL_RECT.size.x, 2.0), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.55), true)
	# bottom hints
	UiKit.draw_hints(self, "↑↓ 選択　←→ 調整　Enter 決定　Esc 戻る", "v" + GameData.VERSION, 349.0, 18.0, 622.0, 11)
