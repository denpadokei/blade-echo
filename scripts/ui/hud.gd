class_name HUD
extends CanvasLayer
## In-game HUD + pause overlay for BLADE ECHO (CONTRACT_V2 §8).
##
## The Stage assigns `stage`, `player` and `root` before add_child() and
## instantiates this node from res://scenes/ui/hud.tscn. The HUD root is a
## CanvasLayer (process_mode ALWAYS) holding:
##   - `HudCanvas`  : one Control that paints the whole status readout
##                    procedurally at the 640x360 logical resolution.
##   - `PauseOverlay`: full-rect Control using the shared Theme and Containers
##                    (CenterContainer > PanelContainer > MarginContainer >
##                    VBoxContainer > buttons).
##
## Player values arrive through the Player signals hp_changed / resolve_changed /
## heal_changed when a Player is bound (re-bound lazily if Stage swaps it), with
## a per-frame polling fallback for continuous values. No assumptions are made
## about the Player's internal state representation.

signal retry_requested
signal abandon_requested

# ── Palette (UiKit / V2 §8) ─────────────────────────────────────────────────
const INK: Color = UiKit.INK
const DEEP: Color = UiKit.DEEP
const PANEL: Color = UiKit.PANEL
const IVORY: Color = UiKit.IVORY
const MUTED: Color = UiKit.MUTED
const GOLD: Color = UiKit.GOLD
const CRIMSON: Color = UiKit.CRIMSON
const CYAN: Color = UiKit.CYAN
const SUCCESS: Color = UiKit.SUCCESS
const BORDER: Color = UiKit.BORDER
const DANGER_TEXT: Color = UiKit.DANGER_TEXT

const VIEW_W := 640.0
const VIEW_H := 360.0
const COMBO_WINDOW := 2.2
const ROMAN := ["I", "II", "III"]
const LOW_HP_RATIO := 0.25
## Low-HP pulse frequency in Hz (V2 §8: never faster than 1.5 Hz).
const LOW_HP_HZ := 1.2

## V2 controls (match project.godot input map: move/jump/light/heavy/parry/dash/heal/ultimate/pause).
const CONTROLS_LINES := [
	"A/D 移動　Space ジャンプ",
	"J 軽攻撃　K 重攻撃　L パリィ",
	"Shift 回避　R 回復　Q 奥義",
	"Esc ポーズ",
]

# ── Layout (logical px at 640x360; validated non-overlapping) ───────────────
const PANEL_PLAYER := Rect2(8.0, 6.0, 248.0, 64.0)
const HP_BAR := Rect2(52.0, 27.0, 154.0, 20.0)
const LOW_HP_TAG := Rect2(212.0, 28.0, 34.0, 18.0)
const RESOLVE_BAR := Rect2(90.0, 50.0, 74.0, 12.0)
const PANEL_TOP_RIGHT := Rect2(428.0, 6.0, 204.0, 46.0)
const WAVE_RECT_Y := 8.0
const WAVE_RECT_H := 24.0
const WAVE_MIN_W := 96.0
const PANEL_TRAINING := Rect2(8.0, 266.0, 200.0, 86.0)
## Right edge of the combo column (6 logical px of breathing room from x = 640).
const COMBO_RIGHT := 628.0
const COMBO_BADGE := Rect2(COMBO_RIGHT - 42.0, 76.0, 42.0, 26.0)
const BOSS_BAR := Rect2(120.0, 312.0, 400.0, 12.0)
const BOSS_POSTURE_BAR := Rect2(146.0, 331.0, 374.0, 6.0)
const HINT_RECT := Rect2(0.0, 335.0, 0.0, 18.0)

# Assigned by Stage before add_child().
var stage = null
var player = null
var root = null

# --- build handles ---
var _font: Font = null
var _canvas: HudCanvas = null
var _pause_root: Control = null
var _dim: ColorRect = null
var _pause_panel: PanelContainer = null
var _pause_info: Label = null
var _resume_btn: Button = null
var _retry_btn: Button = null
var _abandon_btn: Button = null
var _overlay_open: bool = false
var _ready_done: bool = false
var _t: float = 0.0

# --- signal binding ---
var _bound_player = null

# --- smoothed player display values ---
var _init_vals: bool = false
var _hp_shown: float = 100.0
var _hp_max_shown: float = 100.0
var _resolve_shown: float = 0.0
var _hp_prev: float = -1.0
var _hp_flash: float = 0.0

# --- snapshot of player values used by draw ---
var _ui_player_ok: bool = false
var _ui_hp: float = 0.0
var _ui_max_hp: float = 100.0
var _ui_resolve: float = 0.0
var _ui_heal: int = 0
var _ui_max_heal: int = 2
var _ui_stance_name: String = ""
var _ui_stance_kanji: String = ""
var _ui_stance_col: Color = CYAN
var _ui_dead: bool = false
var _low_hp: bool = false

# --- combo ---
var _ui_combo: int = 0
var _ui_combo_timer: float = 0.0
var _combo_alpha: float = 0.0
var _combo_pop: float = 0.0
var _last_combo: int = 0

# --- boss ---
var _ui_boss = null
var _boss_alpha: float = 0.0
var _boss_ghost: float = 1.0
var _boss_was_visible: bool = false

# --- banner ---
var _banner_active: bool = false
var _banner_title: String = ""
var _banner_sub: String = ""
var _banner_col: Color = Color.WHITE
var _banner_dur: float = 2.2
var _banner_t: float = 0.0

# --- wave toast ---
var _wave_text: String = ""
var _wave_t: float = 0.0
var _wave_dur: float = 1.2

# --- bottom hint ---
var _hint_text: String = ""
var _hint_t: float = 0.0
var _hint_dur: float = 3.0

# --- small toast ---
var _toast_text: String = ""
var _toast_t: float = 0.0
var _toast_dur: float = 2.0


## Custom Control that forwards _draw() to the HUD's draw routine.
class HudCanvas extends Control:
	var hud = null

	func _draw() -> void:
		if hud != null and is_instance_valid(hud):
			hud.draw_hud(self)


func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 10


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 10
	_font = UiKit.font()
	_build_canvas()
	_build_pause_overlay()
	_ready_done = true
	_bind_player(_active_player(stage if is_instance_valid(stage) else null))


func _exit_tree() -> void:
	_unbind_player()


func _build_canvas() -> void:
	_canvas = HudCanvas.new()
	_canvas.name = "HudCanvas"
	_canvas.hud = self
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.focus_mode = Control.FOCUS_NONE
	add_child(_canvas)
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


# ---------------------------------------------------------------------------
# Public API (called by Stage)
# ---------------------------------------------------------------------------

func show_banner(title: String, subtitle: String = "", color: Color = Color.WHITE, duration: float = 2.2) -> void:
	_banner_title = title
	_banner_sub = subtitle
	_banner_col = color
	_banner_dur = maxf(0.05, duration)
	_banner_t = 0.0
	_banner_active = title != ""


func show_wave(text: String) -> void:
	_wave_text = text
	_wave_t = 0.0
	_wave_dur = 1.2


func show_hint(text: String, duration: float = 3.0) -> void:
	_hint_text = text
	_hint_t = 0.0
	_hint_dur = maxf(0.1, duration)


func show_toast(text: String, duration: float = 2.0) -> void:
	_toast_text = text
	_toast_t = 0.0
	_toast_dur = maxf(0.1, duration)


func is_pause_open() -> bool:
	return _overlay_open


# ---------------------------------------------------------------------------
# Pause overlay construction (theme + containers, anchors only)
# ---------------------------------------------------------------------------

func _build_pause_overlay() -> void:
	_pause_root = Control.new()
	_pause_root.name = "PauseOverlay"
	_pause_root.theme = UiKit.theme()
	_pause_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause_root.visible = false
	_pause_root.z_index = 50
	add_child(_pause_root)
	_pause_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_dim = ColorRect.new()
	_dim.name = "PauseDim"
	_dim.color = Color(0.043, 0.055, 0.102, 0.80)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_pause_root.add_child(_dim)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.name = "PauseCenter"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pause_root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_pause_panel = PanelContainer.new()
	_pause_panel.name = "PausePanel"
	_pause_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_pause_panel.add_theme_stylebox_override("panel", UiKit.panel_style(GOLD, Color(PANEL.r, PANEL.g, PANEL.b, 0.98), 14, true))
	center.add_child(_pause_panel)

	var margin := MarginContainer.new()
	margin.name = "PauseMargin"
	margin.add_theme_constant_override("margin_left", 6)
	margin.add_theme_constant_override("margin_right", 6)
	margin.add_theme_constant_override("margin_top", 0)
	margin.add_theme_constant_override("margin_bottom", 0)
	_pause_panel.add_child(margin)

	var box := VBoxContainer.new()
	box.name = "PauseBox"
	box.custom_minimum_size = Vector2(224.0, 0.0)
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	var title := Label.new()
	title.name = "PauseTitle"
	title.text = "一時停止"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", GOLD)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(title)

	var rule := ColorRect.new()
	rule.name = "PauseRule"
	rule.color = Color(GOLD.r, GOLD.g, GOLD.b, 0.45)
	rule.custom_minimum_size = Vector2(0.0, 1.0)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule)

	_pause_info = Label.new()
	_pause_info.name = "PauseInfo"
	_pause_info.text = ""
	_pause_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pause_info.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pause_info.autowrap_mode = TextServer.AUTOWRAP_OFF
	_pause_info.add_theme_font_size_override("font_size", UiKit.FONT_BODY)
	_pause_info.add_theme_color_override("font_color", MUTED)
	_pause_info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_pause_info)

	var buttons := VBoxContainer.new()
	buttons.name = "PauseButtons"
	buttons.add_theme_constant_override("separation", 6)
	box.add_child(buttons)

	_resume_btn = _make_pause_button("再開", true, "Resume")
	_retry_btn = _make_pause_button("最初から", false, "Retry")
	_abandon_btn = _make_pause_button("タイトルへ", false, "Abandon")
	buttons.add_child(_resume_btn)
	buttons.add_child(_retry_btn)
	buttons.add_child(_abandon_btn)

	_resume_btn.pressed.connect(_on_resume_pressed)
	_retry_btn.pressed.connect(_on_retry_pressed)
	_abandon_btn.pressed.connect(_on_abandon_pressed)

	# explicit focus chain (wraps) so only the pause buttons are reachable
	var chain: Array[Button] = [_resume_btn, _retry_btn, _abandon_btn]
	for i in chain.size():
		var b: Button = chain[i]
		var prev: Button = chain[(i - 1 + chain.size()) % chain.size()]
		var next: Button = chain[(i + 1) % chain.size()]
		b.focus_neighbor_top = b.get_path_to(prev)
		b.focus_neighbor_bottom = b.get_path_to(next)
		b.focus_neighbor_left = b.get_path_to(b)
		b.focus_neighbor_right = b.get_path_to(b)
		b.focus_previous = b.get_path_to(prev)
		b.focus_next = b.get_path_to(next)


func _make_pause_button(label: String, primary: bool, node_name: String) -> Button:
	# confirm_sfx "" : the handlers below keep the V1 pause sounds (再開 = back,
	# 最初から / タイトルへ = confirm).
	var btn: Button = UiKit.make_button(label, Vector2(224.0, 32.0), GOLD, primary, UiKit.FONT_MENU_BUTTON, "")
	btn.name = node_name
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.mouse_filter = Control.MOUSE_FILTER_STOP
	btn.mouse_entered.connect(_on_button_hover.bind(btn))
	return btn


func _on_button_hover(btn: Button) -> void:
	if btn == null or not is_instance_valid(btn):
		return
	if _overlay_open and btn.is_visible_in_tree() and not btn.disabled and UiKit.is_hover_focus_armed() and not btn.has_focus():
		btn.grab_focus()


# ---------------------------------------------------------------------------
# Pause open / close / input
# ---------------------------------------------------------------------------

func _can_pause() -> bool:
	if not _ready_done or _overlay_open:
		return false
	if not is_instance_valid(stage):
		return false
	if get_tree() == null or get_tree().paused:
		return false
	if bool(stage.get("finished")):
		return false
	return true


func _input(event: InputEvent) -> void:
	if event == null:
		return
	if _overlay_open:
		if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			_resume_pause()
		return
	if event.is_action_pressed("pause"):
		if _can_pause():
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			_open_pause()


func _open_pause() -> void:
	if _overlay_open:
		return
	if not is_instance_valid(stage) or _pause_root == null:
		return
	_overlay_open = true
	_refresh_pause_info()
	_pause_root.visible = true
	if get_tree() != null:
		get_tree().paused = true
	if _resume_btn != null:
		_resume_btn.grab_focus()
	_play_sfx("sfx_confirm")


func _close_overlay() -> void:
	_overlay_open = false
	if _pause_root != null:
		_pause_root.visible = false
	for b in [_resume_btn, _retry_btn, _abandon_btn]:
		if b != null and is_instance_valid(b):
			UiKit.reset_button_feel(b)
			if b.has_focus():
				b.release_focus()


func _resume_pause() -> void:
	if not _overlay_open:
		return
	_close_overlay()
	if get_tree() != null:
		get_tree().paused = false
	_play_sfx("sfx_back")


func _on_resume_pressed() -> void:
	if not _overlay_open:
		return
	_resume_pause()


func _on_retry_pressed() -> void:
	if not _overlay_open:
		return
	_close_overlay()
	if get_tree() != null:
		get_tree().paused = false
	_play_sfx("sfx_confirm")
	retry_requested.emit()


func _on_abandon_pressed() -> void:
	if not _overlay_open:
		return
	_close_overlay()
	if get_tree() != null:
		get_tree().paused = false
	_play_sfx("sfx_confirm")
	abandon_requested.emit()


func _refresh_pause_info() -> void:
	if _pause_info == null:
		return
	if not is_instance_valid(stage):
		_pause_info.text = ""
		return
	var mode_s := str(_pget(stage, "mode", "story"))
	var elapsed := float(_pget(stage, "elapsed", 0.0))
	var lines: Array[String] = []
	if mode_s == "training":
		lines.append("修練場")
		lines.append("型　%s" % _stance_label())
		lines.append("経過　%s" % _fmt_time(elapsed))
	elif mode_s == "endless":
		lines.append("百鬼夜行")
		lines.append("到達　第%d波" % maxi(1, int(_pget(stage, "wave_current", 1))))
		lines.append("経過　%s" % _fmt_time(elapsed))
	else:
		var ch_i := clampi(int(_pget(stage, "chapter", 0)), 0, 4)
		var st_i := clampi(int(_pget(stage, "stage_index", 0)), 0, 4)
		var ch_title := str(GameData.chapter(ch_i).get("title", ""))
		var st_name := str(GameData.stage(ch_i, st_i).get("name", ""))
		lines.append("%s　%s" % [ch_title, st_name])
		var diff_s := "修羅" if int(_pget(stage, "difficulty", 0)) == 1 else "常"
		lines.append("難度　%s　　経過　%s" % [diff_s, _fmt_time(elapsed)])
		lines.append("型　%s" % _stance_label())
	_pause_info.text = "\n".join(lines)


func _stance_label() -> String:
	if _ui_stance_name != "":
		return _ui_stance_name
	return "疾風"


# ---------------------------------------------------------------------------
# Frame update (signals fill the snapshot; polling keeps continuous values live)
# ---------------------------------------------------------------------------

func _process(delta: float) -> void:
	if not _ready_done:
		return
	var tree := get_tree()
	if tree == null:
		return
	if _overlay_open:
		# Safety: if the stage ended or vanished under the overlay, release pause.
		if tree.paused and (not is_instance_valid(stage) or bool(stage.get("finished"))):
			_close_overlay()
			tree.paused = false
		else:
			return
	if tree.paused:
		return
	_t += delta
	_update_state(delta)
	if _canvas != null:
		_canvas.queue_redraw()


func _update_state(delta: float) -> void:
	var st: Object = stage if is_instance_valid(stage) else null
	_update_player(delta, st)
	_update_combo(delta, st)
	_update_boss(delta, st)
	# timers
	if _banner_active:
		_banner_t += delta
		if _banner_t >= _banner_dur:
			_banner_active = false
	if _wave_text != "":
		_wave_t += delta
		if _wave_t >= _wave_dur:
			_wave_text = ""
	if _hint_text != "":
		_hint_t += delta
		if _hint_t >= _hint_dur:
			_hint_text = ""
	if _toast_text != "":
		_toast_t += delta
		if _toast_t >= _toast_dur:
			_toast_text = ""


## Safe property read with default: works for Objects (missing / null property
## falls back to `def`) and Dictionaries alike.
func _pget(obj, prop: String, def = null):
	if obj == null:
		return def
	if obj is Dictionary:
		return obj.get(prop, def)
	if not is_instance_valid(obj):
		return def
	var v = obj.get(prop)
	if v == null:
		return def
	return v


func _active_player(st: Object) -> Object:
	if is_instance_valid(player) and player.is_inside_tree():
		return player
	if st != null:
		var sp = st.get("player")
		if is_instance_valid(sp):
			return sp
	return null


# --- Player signal binding ---------------------------------------------------

func _bind_player(p) -> void:
	if p == _bound_player:
		return
	_unbind_player()
	if p == null or not is_instance_valid(p) or not (p is Object):
		return
	if p.has_signal("hp_changed"):
		p.connect("hp_changed", Callable(self, "_on_player_hp_changed"))
	if p.has_signal("resolve_changed"):
		p.connect("resolve_changed", Callable(self, "_on_player_resolve_changed"))
	if p.has_signal("heal_changed"):
		p.connect("heal_changed", Callable(self, "_on_player_heal_changed"))
	_bound_player = p
	# Seed the snapshot immediately so the first frame is correct even before
	# the next _process() poll.
	_ui_player_ok = true
	var hp_v = p.get("hp")
	var max_v = p.get("max_hp")
	_apply_hp(float(hp_v) if hp_v != null else 0.0, float(max_v) if max_v != null else 1.0)
	var res_v = p.get("resolve")
	if res_v != null:
		_ui_resolve = clampf(float(res_v), 0.0, 100.0)
		if not _init_vals:
			_resolve_shown = _ui_resolve
	var heal_v = p.get("heal_charges")
	var max_heal_v = p.get("max_heal_charges")
	if heal_v != null:
		_on_player_heal_changed(int(heal_v), int(max_heal_v) if max_heal_v != null else 1)
	var sd = p.get("stance")
	if sd is Dictionary:
		_apply_stance(sd)
	_ui_dead = bool(_pget(p, "is_dead", false))
	_update_low_hp()


func _unbind_player() -> void:
	var p = _bound_player
	_bound_player = null
	if p == null or not is_instance_valid(p):
		return
	var pairs := [
		["hp_changed", "_on_player_hp_changed"],
		["resolve_changed", "_on_player_resolve_changed"],
		["heal_changed", "_on_player_heal_changed"],
	]
	for pair in pairs:
		if p.has_signal(pair[0]):
			var cb := Callable(self, pair[1])
			if p.is_connected(pair[0], cb):
				p.disconnect(pair[0], cb)


func _on_player_hp_changed(hp: float, max_hp: float) -> void:
	_apply_hp(hp, max_hp)


func _on_player_resolve_changed(resolve: float) -> void:
	_ui_resolve = clampf(resolve, 0.0, 100.0)
	if not _init_vals:
		_resolve_shown = _ui_resolve


func _on_player_heal_changed(charges: int, max_charges: int) -> void:
	_ui_heal = maxi(0, charges)
	_ui_max_heal = maxi(1, max_charges)


func _apply_hp(hp: float, max_hp: float) -> void:
	_ui_player_ok = true
	var mhp: float = maxf(1.0, max_hp)
	var h: float = clampf(hp, 0.0, mhp)
	_ui_hp = h
	_ui_max_hp = mhp
	if _hp_prev >= 0.0 and h < _hp_prev - 0.01:
		_hp_flash = 1.0
	_hp_prev = h
	if not _init_vals:
		_init_vals = true
		_hp_shown = h
		_hp_max_shown = mhp
		_resolve_shown = _ui_resolve
	_hp_max_shown = mhp
	_update_low_hp()


func _apply_stance(sd: Dictionary) -> void:
	_ui_stance_name = str(sd.get("name", _ui_stance_name))
	_ui_stance_kanji = str(sd.get("kanji", _ui_stance_kanji))
	var sc = sd.get("color", null)
	if sc is Color:
		_ui_stance_col = sc


func _update_low_hp() -> void:
	_low_hp = _ui_player_ok and not _ui_dead and _ui_hp / maxf(1.0, _ui_max_hp) <= LOW_HP_RATIO


func _update_player(delta: float, st: Object) -> void:
	var p: Object = _active_player(st)
	if p != _bound_player:
		_bind_player(p)
	if p == null:
		return
	# Polling fallback for continuous values (also catches any signal-less change).
	_ui_player_ok = true
	var mhp: float = maxf(1.0, float(p.get("max_hp")))
	var hp: float = clampf(float(p.get("hp")), 0.0, mhp)
	var res: float = clampf(float(p.get("resolve")), 0.0, 100.0)
	_ui_hp = hp
	_ui_max_hp = mhp
	_ui_resolve = res
	_ui_heal = int(p.get("heal_charges"))
	_ui_max_heal = maxi(1, int(p.get("max_heal_charges")))
	var sd = p.get("stance")
	if sd is Dictionary:
		_apply_stance(sd)
	_ui_dead = bool(_pget(p, "is_dead", false))
	if not _init_vals:
		_init_vals = true
		_hp_shown = hp
		_hp_max_shown = mhp
		_resolve_shown = res
		_hp_prev = hp
	_hp_max_shown = mhp
	var k: float = clampf(delta * 9.0, 0.0, 1.0)
	_hp_shown = lerpf(_hp_shown, hp, k)
	if absf(_hp_shown - hp) < 0.05:
		_hp_shown = hp
	_resolve_shown = lerpf(_resolve_shown, res, k)
	if absf(_resolve_shown - res) < 0.05:
		_resolve_shown = res
	if _hp_prev >= 0.0 and hp < _hp_prev - 0.01:
		_hp_flash = 1.0
	_hp_prev = hp
	_hp_flash = maxf(0.0, _hp_flash - delta * 4.0)
	_update_low_hp()


func _update_combo(delta: float, st: Object) -> void:
	var combo: int = 0
	var ctimer: float = 0.0
	if st != null:
		combo = int(_pget(st, "combo", 0))
		ctimer = float(_pget(st, "combo_timer", 0.0))
	if combo > _last_combo:
		_combo_pop = 0.0 if UiKit.reduce_motion() else 1.0
	if UiKit.reduce_motion():
		_combo_pop = 0.0
	_last_combo = combo
	_combo_pop = maxf(0.0, _combo_pop - delta * 5.0)
	_ui_combo = combo
	_ui_combo_timer = ctimer
	var visible_now: bool = combo >= 2 and ctimer > 0.0
	var target: float = 1.0 if visible_now else 0.0
	_combo_alpha = move_toward(_combo_alpha, target, delta * (8.0 if visible_now else 3.5))
	if visible_now and ctimer < 0.5:
		_combo_alpha = minf(_combo_alpha, clampf(ctimer / 0.5, 0.0, 1.0))


func _update_boss(delta: float, st: Object) -> void:
	var b = null
	if st != null:
		var bb = st.get("boss")
		if bb != null and is_instance_valid(bb) and bool(_pget(bb, "alive", false)):
			b = bb
	if b != null:
		_ui_boss = b
		_boss_alpha = move_toward(_boss_alpha, 1.0, delta * 3.5)
		var mhp: float = maxf(1.0, float(_pget(b, "max_hp", 1.0)))
		var ratio: float = clampf(float(_pget(b, "hp", 0.0)) / mhp, 0.0, 1.0)
		if not _boss_was_visible:
			_boss_ghost = ratio
			_boss_was_visible = true
		if _boss_ghost > ratio:
			_boss_ghost = maxf(ratio, _boss_ghost - delta * maxf(0.18, (_boss_ghost - ratio) * 1.8))
		else:
			_boss_ghost = ratio
	else:
		_boss_alpha = move_toward(_boss_alpha, 0.0, delta * 2.5)
		_boss_was_visible = false
		if _boss_alpha <= 0.0:
			_ui_boss = null


# ---------------------------------------------------------------------------
# Drawing helpers
# ---------------------------------------------------------------------------

func _alpha(c: Color, a: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * a)


func _fmt_time(sec: float) -> String:
	# Single source of truth with carry-aware rounding (Game.format_time).
	return Game.format_time(sec)


func _fade_alpha(t: float, dur: float, fade_in: float, fade_out: float) -> float:
	if t <= 0.0 or dur <= 0.0 or t >= dur:
		return 0.0
	var a := 1.0
	if fade_in > 0.0 and t < fade_in:
		a = minf(a, t / fade_in)
	if fade_out > 0.0 and dur - t < fade_out:
		a = minf(a, (dur - t) / fade_out)
	return clampf(a, 0.0, 1.0)


func _panel(ci: CanvasItem, r: Rect2, a: float = 1.0) -> void:
	ci.draw_rect(r, Color(INK.r, INK.g, INK.b, 0.84 * a), true)
	ci.draw_rect(r, Color(BORDER.r, BORDER.g, BORDER.b, 0.85 * a), false, 1.0)
	# crisp gold corner ticks
	var c := Color(GOLD.r, GOLD.g, GOLD.b, 0.85 * a)
	var x0 := r.position.x
	var y0 := r.position.y
	var x1 := r.end.x
	var y1 := r.end.y
	ci.draw_rect(Rect2(x0, y0, 5.0, 1.0), c, true)
	ci.draw_rect(Rect2(x0, y0, 1.0, 5.0), c, true)
	ci.draw_rect(Rect2(x1 - 5.0, y0, 5.0, 1.0), c, true)
	ci.draw_rect(Rect2(x1 - 1.0, y0, 1.0, 5.0), c, true)
	ci.draw_rect(Rect2(x0, y1 - 1.0, 5.0, 1.0), c, true)
	ci.draw_rect(Rect2(x0, y1 - 5.0, 1.0, 5.0), c, true)
	ci.draw_rect(Rect2(x1 - 5.0, y1 - 1.0, 5.0, 1.0), c, true)
	ci.draw_rect(Rect2(x1 - 1.0, y1 - 5.0, 1.0, 5.0), c, true)


func _diamond(ci: CanvasItem, c: Vector2, rad: float, col: Color) -> void:
	if rad <= 0.0:
		return
	ci.draw_colored_polygon(PackedVector2Array([
		c + Vector2(0.0, -rad), c + Vector2(rad, 0.0), c + Vector2(0.0, rad), c + Vector2(-rad, 0.0)
	]), col)


func _diamond_line(ci: CanvasItem, c: Vector2, rad: float, col: Color, width: float = 1.0) -> void:
	if rad <= 0.0:
		return
	ci.draw_polyline(PackedVector2Array([
		c + Vector2(0.0, -rad), c + Vector2(rad, 0.0), c + Vector2(0.0, rad), c + Vector2(-rad, 0.0), c + Vector2(0.0, -rad)
	]), col, width, false)


func _text(ci: CanvasItem, pos: Vector2, text: String, size: int, col: Color, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0, shadow: bool = false) -> void:
	if shadow:
		ci.draw_string(_font, pos + Vector2(1.0, 1.0), text, align, width, size, Color(0.0, 0.0, 0.0, 0.75 * col.a))
	ci.draw_string(_font, pos, text, align, width, size, col)


func _text_c(ci: CanvasItem, center_x: float, baseline_y: float, text: String, size: int, col: Color, shadow: bool = false) -> void:
	_text(ci, Vector2(center_x - 200.0, baseline_y), text, size, col, HORIZONTAL_ALIGNMENT_CENTER, 400.0, shadow)


## Vertically centred text inside `rect` (uses UiKit so metrics match the menus).
func _text_mid(ci: CanvasItem, rect: Rect2, text: String, size: int, col: Color, shadow: bool = false) -> void:
	if shadow:
		UiKit.text_mid(ci, Rect2(rect.position + Vector2(1.0, 1.0), rect.size), text, size, Color(0.0, 0.0, 0.0, 0.75 * col.a))
	UiKit.text_mid(ci, rect, text, size, col)


## Vertically centred text with an ink outline behind every glyph, so light text
## stays legible in grayscale (or over a bright hit flash) on any bar fill.
func _text_mid_outlined(ci: CanvasItem, rect: Rect2, text: String, size: int, col: Color, outline_col: Color, outline_px: int = 3) -> void:
	var asc := _font.get_ascent(size)
	var desc := _font.get_descent(size)
	var pos := Vector2(rect.position.x, rect.position.y + (rect.size.y - (asc + desc)) * 0.5 + asc)
	if outline_px > 0:
		ci.draw_string_outline(_font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, size, outline_px, outline_col)
	ci.draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, size, col)


## HP fill colours: dark enough that the ivory readout keeps >= 3.3:1 contrast
## even without its outline, while still reading green -> amber -> crimson.
func _hp_color(ratio: float) -> Color:
	if ratio > 0.5:
		return Color(0.18, 0.50, 0.36)
	if ratio > LOW_HP_RATIO:
		return Color(0.70, 0.44, 0.10)
	return Color(0.76, 0.15, 0.22)


func _is_training() -> bool:
	if not is_instance_valid(stage):
		return false
	return bool(_pget(stage, "training_mode", false)) or str(_pget(stage, "mode", "story")) == "training"


func _low_hp_pulse() -> float:
	# 1.2 Hz triangle-free sine pulse in [0, 1]; static under reduce_motion.
	if UiKit.reduce_motion():
		return 1.0
	return 0.5 + 0.5 * sin(_t * TAU * LOW_HP_HZ)


# ---------------------------------------------------------------------------
# HUD draw entry
# ---------------------------------------------------------------------------

func draw_hud(ci: CanvasItem) -> void:
	if _font == null:
		return
	_draw_low_hp_vignette(ci)
	_draw_player_panel(ci)
	_draw_top_right(ci)
	_draw_wave_counter(ci)
	_draw_training_panel(ci)
	_draw_combo(ci)
	_draw_boss(ci)
	_draw_hint(ci)
	_draw_toast(ci)
	_draw_wave_toast(ci)
	_draw_banner(ci)


## Low-HP cue part 1: pulsing crimson screen-edge bands (edges only, drawn under
## every HUD panel so readouts stay clean). Static under reduce_motion.
func _draw_low_hp_vignette(ci: CanvasItem) -> void:
	if not _low_hp:
		return
	var reduce: bool = UiKit.reduce_motion()
	var pulse: float = _low_hp_pulse()
	for i in 6:
		var band: float = float(i) * 4.0
		var k: float = 1.0 - float(i) / 6.0
		var base: float = (0.075 + 0.20 * pulse) * k * k
		if reduce:
			base *= 1.35
		var a: float = minf(base, 0.45)
		if a <= 0.004:
			continue
		var col := Color(CRIMSON.r, CRIMSON.g, CRIMSON.b, a)
		# top / bottom bands (full width inside the side strips)
		ci.draw_rect(Rect2(band, band, VIEW_W - band * 2.0, 4.0), col, true)
		ci.draw_rect(Rect2(band, VIEW_H - band - 4.0, VIEW_W - band * 2.0, 4.0), col, true)
		# left / right bands (between the top and bottom strips)
		ci.draw_rect(Rect2(band, band + 4.0, 4.0, VIEW_H - band * 2.0 - 8.0), col, true)
		ci.draw_rect(Rect2(VIEW_W - band - 4.0, band + 4.0, 4.0, VIEW_H - band * 2.0 - 8.0), col, true)


# --- top-left: player status ------------------------------------------------

func _draw_player_panel(ci: CanvasItem) -> void:
	if not _ui_player_ok:
		return
	_panel(ci, PANEL_PLAYER)

	# stance seal
	var sc := _ui_stance_col
	var c := Vector2(28.0, 38.0)
	_diamond(ci, c, 18.0, Color(sc.r, sc.g, sc.b, 0.24))
	_diamond(ci, c, 13.0, Color(0.03, 0.04, 0.08, 0.92))
	_diamond_line(ci, c, 18.0, _alpha(sc, 0.95))
	_diamond_line(ci, c, 13.0, _alpha(sc, 0.5))
	var kanji := _ui_stance_kanji if _ui_stance_kanji != "" else "刃"
	_text_c(ci, c.x, c.y + 6.0, kanji, 17, _alpha(sc.lerp(IVORY, 0.25), 1.0), true)

	# stance name
	UiKit.text_v(ci, Rect2(52.0, 8.0, 84.0, 16.0), _ui_stance_name, UiKit.FONT_HUD_LABEL, _alpha(sc.lerp(IVORY, 0.15), 1.0))

	# heal pips (薬 + diamonds), right aligned to the panel's inner edge
	var maxh: int = clampi(_ui_max_heal, 1, 8)
	var first_x: float = 246.0 - float(maxh) * 12.0 + 6.0
	UiKit.text_v(ci, Rect2(first_x - 32.0, 8.0, 24.0, 16.0), "薬", 12, _alpha(MUTED, 0.98), HORIZONTAL_ALIGNMENT_RIGHT)
	for i in range(maxh):
		var pc := Vector2(first_x + float(i) * 12.0, 16.0)
		if i < _ui_heal:
			_diamond(ci, pc, 5.0, SUCCESS)
			_diamond_line(ci, pc, 5.0, Color(1.0, 1.0, 1.0, 0.35))
		else:
			_diamond(ci, pc, 5.0, Color(0.0, 0.0, 0.0, 0.45))
			_diamond_line(ci, pc, 5.0, _alpha(MUTED, 0.7))

	# HP bar (20px tall so the 13px numeric readout sits comfortably inside)
	var bar := HP_BAR
	ci.draw_rect(bar, Color(0.02, 0.03, 0.06, 0.94), true)
	var ratio := clampf(_hp_shown / maxf(1.0, _hp_max_shown), 0.0, 1.0)
	if ratio > 0.0001:
		var hp_col := _hp_color(ratio)
		var fw := (bar.size.x - 2.0) * ratio
		var fill := Rect2(bar.position + Vector2(1.0, 1.0), Vector2(fw, bar.size.y - 2.0))
		ci.draw_rect(fill, hp_col, true)
		ci.draw_rect(Rect2(fill.position, Vector2(fw, 2.0)), Color(1.0, 1.0, 1.0, 0.22), true)
		ci.draw_rect(Rect2(fill.position + Vector2(0.0, fill.size.y - 2.0), Vector2(fw, 2.0)), Color(0.0, 0.0, 0.0, 0.22), true)
		if _hp_flash > 0.01:
			ci.draw_rect(fill, Color(1.0, 1.0, 1.0, 0.55 * _hp_flash), true)
	var bar_border: Color = DANGER_TEXT if _low_hp else _alpha(GOLD, 0.55)
	ci.draw_rect(bar, bar_border, false, 1.0)
	_text_mid_outlined(ci, bar, "HP %d/%d" % [int(round(_ui_hp)), int(round(_ui_max_hp))], UiKit.FONT_HUD_VALUE, IVORY, Color(INK.r, INK.g, INK.b, 0.95), 3)

	# Low-HP cue part 2: 「危」 tag beside the HP bar (text + shape, not colour-only)
	if _low_hp:
		var blink: float = 1.0 if UiKit.reduce_motion() else (0.70 + 0.30 * _low_hp_pulse())
		ci.draw_rect(LOW_HP_TAG, Color(0.20, 0.045, 0.075, 0.95), true)
		ci.draw_rect(LOW_HP_TAG, Color(DANGER_TEXT.r, DANGER_TEXT.g, DANGER_TEXT.b, blink), false, 1.0)
		_text_mid(ci, LOW_HP_TAG, "危", 14, Color(DANGER_TEXT.r, DANGER_TEXT.g, DANGER_TEXT.b, blink), true)

	# resolve meter (刃気)
	var full: bool = _ui_resolve >= 99.995
	var pulse: float = 0.0 if UiKit.reduce_motion() else (0.5 + 0.5 * sin(_t * 8.0))
	var label_col: Color = GOLD.lerp(CYAN, 0.5 + 0.5 * pulse) if full else CYAN
	UiKit.text_v(ci, Rect2(52.0, 49.0, 36.0, 14.0), "刃気", UiKit.FONT_HUD_LABEL, _alpha(label_col, 0.98))
	var rbar := RESOLVE_BAR
	ci.draw_rect(rbar, Color(0.02, 0.03, 0.06, 0.94), true)
	var rr := clampf(_resolve_shown / 100.0, 0.0, 1.0)
	if rr > 0.0001:
		var rcol: Color = CYAN.lerp(GOLD, pulse * 0.85) if full else CYAN
		var rw := (rbar.size.x - 2.0) * rr
		var rfill := Rect2(rbar.position + Vector2(1.0, 1.0), Vector2(rw, rbar.size.y - 2.0))
		ci.draw_rect(rfill, rcol, true)
		ci.draw_rect(Rect2(rfill.position, Vector2(rw, 1.0)), Color(1.0, 1.0, 1.0, 0.3), true)
	# numeric value / ready label sits directly after the bar (6px gap)
	var val_rect := Rect2(rbar.end.x + 6.0, 49.0, 76.0, 14.0)
	if full:
		var glow := GOLD.lerp(CYAN, pulse)
		ci.draw_rect(Rect2(rbar.position - Vector2(1.0, 1.0), rbar.size + Vector2(2.0, 2.0)), _alpha(glow, 0.45 + 0.45 * pulse), false, 1.0)
		ci.draw_rect(rbar, _alpha(GOLD, 0.9), false, 1.0)
		UiKit.text_v(ci, val_rect, "Q 奥義", UiKit.FONT_HUD_VALUE, _alpha(GOLD, 0.82 + 0.18 * pulse), HORIZONTAL_ALIGNMENT_LEFT)
	else:
		ci.draw_rect(rbar, _alpha(CYAN, 0.55), false, 1.0)
		UiKit.text_v(ci, val_rect, "%d" % int(round(_ui_resolve)), UiKit.FONT_HUD_VALUE, _alpha(IVORY.lerp(MUTED, 0.35), 0.95), HORIZONTAL_ALIGNMENT_LEFT)


# --- top-right: timer + stage label -----------------------------------------

func _draw_top_right(ci: CanvasItem) -> void:
	var mode_s := "story"
	var chapter_i := 0
	var stage_i := 0
	var difficulty := 0
	var elapsed := 0.0
	if is_instance_valid(stage):
		mode_s = str(_pget(stage, "mode", "story"))
		chapter_i = clampi(int(_pget(stage, "chapter", 0)), 0, 4)
		stage_i = clampi(int(_pget(stage, "stage_index", 0)), 0, 4)
		difficulty = int(_pget(stage, "difficulty", 0))
		elapsed = float(_pget(stage, "elapsed", 0.0))

	_panel(ci, PANEL_TOP_RIGHT)

	var line2 := ""
	var diff_s := "修羅" if difficulty == 1 else "常"
	var line2_col: Color = _alpha(MUTED, 0.98)
	if mode_s == "training":
		_text(ci, Vector2(437.0, 23.0), "修練場", 13, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, true)
		line2 = "道場"
	elif mode_s == "endless":
		_text(ci, Vector2(437.0, 23.0), "百鬼夜行", 13, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, true)
		line2 = diff_s
		if difficulty == 1:
			line2_col = DANGER_TEXT
	else:
		var ch_info: Dictionary = GameData.chapter(chapter_i)
		var st_info: Dictionary = GameData.stage(chapter_i, stage_i)
		_text(ci, Vector2(436.0, 22.0), str(ch_info.get("title", "")), UiKit.FONT_HUD_LABEL, _alpha(IVORY.lerp(GOLD, 0.45), 0.98))
		line2 = str(st_info.get("name", ""))

	# timer (main value, 15px)
	var t_str := _fmt_time(elapsed)
	_text(ci, Vector2(520.0, 23.0), t_str, 15, IVORY, HORIZONTAL_ALIGNMENT_RIGHT, 104.0, true)

	# second line (12px)
	if line2 != "":
		UiKit.text_v(ci, Rect2(436.0, 29.0, 130.0, 14.0), line2, UiKit.FONT_HUD_LABEL, line2_col)
	if mode_s == "story":
		var dc: Color = DANGER_TEXT if difficulty == 1 else _alpha(MUTED, 0.98)
		UiKit.text_v(ci, Rect2(560.0, 29.0, 64.0, 14.0), diff_s, UiKit.FONT_HUD_LABEL, dc, HORIZONTAL_ALIGNMENT_RIGHT)


# --- top-center: wave counter -----------------------------------------------

func _draw_wave_counter(ci: CanvasItem) -> void:
	if not is_instance_valid(stage):
		return
	if _boss_alpha > 0.05:
		return
	# While the wave toast is on screen it carries the same label: show only one WAVE label.
	if _wave_toast_alpha() > 0.01:
		return
	var mode_s := str(_pget(stage, "mode", "story"))
	if mode_s == "training":
		return
	var wl := str(_pget(stage, "wave_label", ""))
	var show_it := false
	if mode_s == "endless":
		show_it = true
	elif bool(_pget(stage, "encounter_active", false)):
		show_it = true
	if not show_it:
		return
	if wl == "":
		var wc := int(_pget(stage, "wave_current", 0))
		var wt := int(_pget(stage, "wave_total", 0))
		if mode_s == "endless":
			wl = "WAVE %d" % maxi(wc, 1)
		elif wt > 0:
			wl = "WAVE %d/%d" % [wc, wt]
		elif wc > 0:
			wl = "WAVE %d" % wc
	if wl == "":
		return
	var tw: float = _font.get_string_size(wl, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.FONT_HUD_LABEL).x
	var w: float = maxf(WAVE_MIN_W, tw + 46.0)
	var rect := Rect2(320.0 - w * 0.5, WAVE_RECT_Y, w, WAVE_RECT_H)
	_panel(ci, rect)
	_diamond(ci, Vector2(rect.position.x + 13.0, rect.position.y + 12.5), 3.5, GOLD)
	_diamond(ci, Vector2(rect.end.x - 13.0, rect.position.y + 12.5), 3.5, GOLD)
	_text_mid(ci, rect, wl, UiKit.FONT_HUD_LABEL, GOLD.lerp(IVORY, 0.3), true)


# --- bottom-left: training controls ------------------------------------------

func _draw_training_panel(ci: CanvasItem) -> void:
	if not _is_training():
		return
	_panel(ci, PANEL_TRAINING)
	_text(ci, Vector2(18.0, 282.0), "修練場", 12, GOLD, HORIZONTAL_ALIGNMENT_LEFT, -1.0, true)
	ci.draw_line(Vector2(18.0, 287.0), Vector2(198.0, 287.0), _alpha(GOLD, 0.4), 1.0)
	var y := 301.0
	for ln in CONTROLS_LINES:
		_text(ci, Vector2(18.0, y), str(ln), 11, _alpha(IVORY, 0.95))
		y += 15.0


# --- right side: combo display -----------------------------------------------

## Rank thresholds; colours come from UiKit.rank_color / rank_bg so a letter
## always has the same colour in the HUD and on the Result screen (V2 §8).
func _combo_rank(combo: int) -> Dictionary:
	var rank_s := "D"
	if combo >= 90:
		rank_s = "SSS"
	elif combo >= 65:
		rank_s = "SS"
	elif combo >= 45:
		rank_s = "S"
	elif combo >= 28:
		rank_s = "A"
	elif combo >= 16:
		rank_s = "B"
	elif combo >= 8:
		rank_s = "C"
	return {"rank": rank_s, "col": UiKit.rank_color(rank_s), "bg": UiKit.rank_bg(rank_s)}


func _draw_combo(ci: CanvasItem) -> void:
	if _combo_alpha <= 0.01:
		return
	var a: float = clampf(_combo_alpha, 0.0, 1.0)
	var combo: int = maxi(_ui_combo, 0)
	if combo < 2:
		return
	var rk: Dictionary = _combo_rank(combo)
	var col: Color = rk["col"]
	var bg: Color = rk["bg"]
	var rank_s: String = str(rk["rank"])
	var reduce: bool = UiKit.reduce_motion()

	# rank badge (right edge aligned with the column at x = COMBO_RIGHT)
	var br := COMBO_BADGE
	ci.draw_rect(br, Color(INK.r, INK.g, INK.b, 0.86 * a), true)
	ci.draw_rect(br, _alpha(bg, 0.92 * a), true)
	ci.draw_rect(br, _alpha(col, 0.95 * a), false, 1.0)
	var rfs: int = 17 if rank_s.length() <= 2 else 13
	_text_mid(ci, br, rank_s, rfs, _alpha(col, a), true)

	# combo number (punch pop on each hit; static under reduce_motion)
	var pop_e: float = 0.0 if reduce else _combo_pop * _combo_pop
	var fs: int = 30 + int(round(pop_e * 8.0))
	var num_s := str(combo)
	var base_y: float = 128.0 + float(fs) * 0.36
	var num_col: Color = col.lerp(IVORY, 0.55)
	if pop_e > 0.05:
		num_col = num_col.lerp(Color.WHITE, clampf(pop_e * 0.6, 0.0, 0.6))
	_text(ci, Vector2(COMBO_RIGHT - 100.0 + 2.0, base_y + 2.0), num_s, fs, Color(0.0, 0.0, 0.0, 0.72 * a), HORIZONTAL_ALIGNMENT_RIGHT, 100.0)
	_text(ci, Vector2(COMBO_RIGHT - 100.0, base_y), num_s, fs, _alpha(num_col, a), HORIZONTAL_ALIGNMENT_RIGHT, 100.0)

	# label
	_text(ci, Vector2(COMBO_RIGHT - 80.0 + 1.0, 150.0), "連撃", 12, Color(0.0, 0.0, 0.0, 0.72 * a), HORIZONTAL_ALIGNMENT_RIGHT, 80.0)
	_text(ci, Vector2(COMBO_RIGHT - 80.0, 149.0), "連撃", 12, _alpha(col.lerp(IVORY, 0.2), a), HORIZONTAL_ALIGNMENT_RIGHT, 80.0)

	# combo timer bar
	var tbar := Rect2(COMBO_RIGHT - 68.0, 153.0, 68.0, 3.0)
	ci.draw_rect(tbar, Color(INK.r, INK.g, INK.b, 0.82 * a), true)
	var tr: float = clampf(_ui_combo_timer / COMBO_WINDOW, 0.0, 1.0)
	if tr > 0.0:
		ci.draw_rect(Rect2(tbar.position, Vector2(tbar.size.x * tr, tbar.size.y)), _alpha(col, a), true)


# --- bottom-center: boss bar -------------------------------------------------

func _draw_boss(ci: CanvasItem) -> void:
	if _boss_alpha <= 0.01:
		return
	var b = _ui_boss
	if b == null or not is_instance_valid(b):
		return
	var a: float = clampf(_boss_alpha, 0.0, 1.0)
	var max_hp: float = maxf(1.0, float(_pget(b, "max_hp", 1.0)))
	var hp: float = clampf(float(_pget(b, "hp", 0.0)), 0.0, max_hp)
	var ratio: float = hp / max_hp
	var max_post: float = maxf(1.0, float(_pget(b, "max_posture", 1.0)))
	var post: float = clampf(float(_pget(b, "posture", 0.0)), 0.0, max_post)
	var post_ratio: float = post / max_post
	var phase: int = clampi(int(_pget(b, "phase", 1)), 1, 3)
	var broken: bool = bool(_pget(b, "broken", false))
	var name_s := str(_pget(b, "display_name", ""))
	var arch := str(_pget(b, "archetype", ""))
	if arch == "":
		arch = str(_pget(b, "boss_id", ""))
	var max_ph: int = 3 if arch == "boss_rasetsu" else 2

	var blink: float = 0.5 if UiKit.reduce_motion() else (0.5 + 0.5 * sin(_t * 16.0))
	var name_col: Color = GOLD.lerp(IVORY, 0.35)

	# name row (baseline 306; boss name 15px >= 14 floor)
	_text(ci, Vector2(120.0, 306.0), name_s, UiKit.FONT_BOSS_NAME, _alpha(name_col, a), HORIZONTAL_ALIGNMENT_CENTER, 400.0, true)

	# phase label + pips (left)
	_text(ci, Vector2(120.0, 306.0), "相 %s" % ROMAN[phase - 1], 12, _alpha(GOLD, 0.98 * a))
	for i in range(max_ph):
		var pc := Vector2(164.0 + float(i) * 10.0, 302.0)
		if i < phase:
			_diamond(ci, pc, 3.5, _alpha(GOLD, a))
		else:
			_diamond(ci, pc, 3.5, Color(INK.r, INK.g, INK.b, 0.8 * a))
			_diamond_line(ci, pc, 3.5, _alpha(MUTED, 0.75 * a))

	# BREAK indicator (right of the name row)
	if broken:
		var bcol: Color = DANGER_TEXT.lerp(GOLD, blink)
		_text(ci, Vector2(410.0, 306.0), "BREAK", 15, _alpha(bcol, a), HORIZONTAL_ALIGNMENT_RIGHT, 110.0, true)

	# HP bar with delayed damage ghost
	var bar := BOSS_BAR
	ci.draw_rect(bar, Color(INK.r, INK.g, INK.b, 0.86 * a), true)
	var ghost_r: float = clampf(_boss_ghost, 0.0, 1.0)
	if ghost_r > ratio + 0.0005:
		var gw: float = (bar.size.x - 2.0) * ghost_r
		ci.draw_rect(Rect2(bar.position + Vector2(1.0, 1.0), Vector2(gw, bar.size.y - 2.0)), Color(0.72, 0.30, 0.36, 0.85 * a), true)
	if ratio > 0.0001:
		var fw: float = (bar.size.x - 2.0) * ratio
		var fill := Rect2(bar.position + Vector2(1.0, 1.0), Vector2(fw, bar.size.y - 2.0))
		var fcol: Color = CRIMSON.lerp(GOLD, 0.35 + 0.3 * blink) if broken else CRIMSON
		ci.draw_rect(fill, _alpha(fcol, a), true)
		ci.draw_rect(Rect2(fill.position, Vector2(fw, 2.0)), Color(1.0, 0.82, 0.68, 0.42 * a), true)
		ci.draw_rect(Rect2(fill.position + Vector2(0.0, fill.size.y - 2.0), Vector2(fw, 2.0)), Color(0.0, 0.0, 0.0, 0.28 * a), true)
	ci.draw_rect(bar, _alpha(GOLD, 0.6 * a), false, 1.0)

	# posture gauge
	_text(ci, Vector2(120.0, 340.0), "体勢", 12, _alpha(MUTED, 0.98 * a))
	var pbar := BOSS_POSTURE_BAR
	ci.draw_rect(pbar, Color(INK.r, INK.g, INK.b, 0.82 * a), true)
	if post_ratio > 0.0005:
		var pw: float = (pbar.size.x - 2.0) * post_ratio
		var pcol: Color = GOLD.lerp(CRIMSON, clampf(post_ratio * 1.15, 0.0, 1.0))
		ci.draw_rect(Rect2(pbar.position + Vector2(1.0, 1.0), Vector2(pw, pbar.size.y - 2.0)), _alpha(pcol, a), true)
	if broken:
		ci.draw_rect(pbar, _alpha(CRIMSON.lerp(GOLD, blink), a), false, 1.0)
	else:
		ci.draw_rect(pbar, _alpha(BORDER, 0.75 * a), false, 1.0)


# --- bottom hint -------------------------------------------------------------

func _draw_hint(ci: CanvasItem) -> void:
	if _hint_text == "" or _hint_dur <= 0.0:
		return
	var a: float = _fade_alpha(_hint_t, _hint_dur, 0.3, 0.5)
	if a <= 0.01:
		return
	var fs: int = 11
	var tw: float = _font.get_string_size(_hint_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var cx := 320.0
	if _is_training():
		# Training: keep hints clear of the controls panel (which is always shown).
		var x0: float = PANEL_TRAINING.end.x + 8.0
		var x1: float = 632.0
		if tw + 24.0 > x1 - x0:
			return
		cx = (x0 + x1) * 0.5
	# Boss fights draw the boss bar at the bottom centre: lift the hint above it.
	var hy: float = 258.0 if _boss_alpha > 0.05 else 334.0
	var rect := Rect2(cx - tw * 0.5 - 12.0, hy, tw + 24.0, 19.0)
	ci.draw_rect(rect, Color(INK.r, INK.g, INK.b, 0.84 * a), true)
	ci.draw_rect(rect, _alpha(BORDER, 0.7 * a), false, 1.0)
	_text_mid(ci, rect, _hint_text, fs, _alpha(IVORY.lerp(MUTED, 0.45), a))


# --- small toast (top-left under the player panel) ----------------------------

func _draw_toast(ci: CanvasItem) -> void:
	if _toast_text == "" or _toast_dur <= 0.0:
		return
	var a: float = _fade_alpha(_toast_t, _toast_dur, 0.15, 0.35)
	if a <= 0.01:
		return
	var fs: int = 11
	var y := 88.0
	if _banner_showing():
		y = 148.0
	var tw: float = _font.get_string_size(_toast_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var rect := Rect2(8.0, y - 15.0, tw + 22.0, 20.0)
	ci.draw_rect(rect, Color(INK.r, INK.g, INK.b, 0.86 * a), true)
	ci.draw_rect(rect, _alpha(BORDER, 0.85 * a), false, 1.0)
	_text_mid(ci, rect, _toast_text, fs, _alpha(IVORY, a))


# --- wave toast (upper-middle, shifted down while a banner is showing) --------

## Visibility of the wave toast for the current frame (0 when hidden/expired).
func _wave_toast_alpha() -> float:
	if _wave_text == "" or _wave_dur <= 0.0:
		return 0.0
	return _fade_alpha(_wave_t, _wave_dur, 0.12, 0.30)


func _draw_wave_toast(ci: CanvasItem) -> void:
	var a: float = _wave_toast_alpha()
	if a <= 0.01:
		return
	var base_y := 88.0
	if _banner_showing():
		base_y = 148.0
	var fs: int = 14
	var tw: float = _font.get_string_size(_wave_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var w: float = maxf(128.0, tw + 44.0)
	var rect := Rect2(320.0 - w * 0.5, base_y - 19.0, w, 26.0)
	ci.draw_rect(rect, Color(INK.r, INK.g, INK.b, 0.86 * a), true)
	ci.draw_line(Vector2(rect.position.x, rect.position.y), Vector2(rect.end.x, rect.position.y), _alpha(GOLD, 0.6 * a), 1.0)
	ci.draw_line(Vector2(rect.position.x, rect.end.y), Vector2(rect.end.x, rect.end.y), _alpha(GOLD, 0.6 * a), 1.0)
	_diamond(ci, Vector2(rect.position.x + 13.0, base_y - 6.0), 4.0, _alpha(GOLD, a))
	_diamond(ci, Vector2(rect.end.x - 13.0, base_y - 6.0), 4.0, _alpha(GOLD, a))
	_text_mid(ci, rect, _wave_text, fs, _alpha(GOLD.lerp(IVORY, 0.3), a), true)


# --- banner ------------------------------------------------------------------

func _banner_showing() -> bool:
	if not _banner_active or _banner_title == "":
		return false
	return _fade_alpha(_banner_t, _banner_dur, 0.22, 0.35) > 0.15


func _draw_banner(ci: CanvasItem) -> void:
	if not _banner_active or _banner_title == "":
		return
	var a: float = _fade_alpha(_banner_t, _banner_dur, 0.22, 0.35)
	if a <= 0.01:
		return
	var col: Color = _banner_col
	if col.r > 0.99 and col.g > 0.99 and col.b > 0.99:
		col = IVORY
	# slide in from above, drift slightly up on exit (static under reduce_motion)
	var oy := 0.0
	if not UiKit.reduce_motion():
		var slide: float = -10.0 * (1.0 - clampf(_banner_t / 0.22, 0.0, 1.0))
		var out_start: float = maxf(0.0, _banner_dur - 0.35)
		var out_slide: float = -6.0 * clampf((_banner_t - out_start) / 0.35, 0.0, 1.0) if _banner_dur > 0.35 else 0.0
		oy = slide + out_slide

	# ink band
	ci.draw_rect(Rect2(0.0, 68.0 + oy, VIEW_W, 56.0), Color(0.03, 0.04, 0.08, 0.84 * a), true)
	ci.draw_rect(Rect2(0.0, 68.0 + oy, VIEW_W, 1.0), _alpha(col, 0.7 * a), true)
	ci.draw_rect(Rect2(0.0, 123.0 + oy, VIEW_W, 1.0), _alpha(col, 0.7 * a), true)
	_diamond(ci, Vector2(52.0, 96.0 + oy), 4.0, _alpha(col, 0.85 * a))
	_diamond(ci, Vector2(588.0, 96.0 + oy), 4.0, _alpha(col, 0.85 * a))
	ci.draw_line(Vector2(66.0, 96.0 + oy), Vector2(136.0, 96.0 + oy), _alpha(col, 0.55 * a), 1.0)
	ci.draw_line(Vector2(504.0, 96.0 + oy), Vector2(574.0, 96.0 + oy), _alpha(col, 0.55 * a), 1.0)

	var title_col: Color = col.lerp(IVORY, 0.35)
	_text_c(ci, 320.0, 99.0 + oy, _banner_title, 26, _alpha(title_col, a), true)
	if _banner_sub != "":
		_text_c(ci, 320.0, 118.0 + oy, _banner_sub, 12, _alpha(IVORY.lerp(col, 0.35), 0.95 * a), true)


# ---------------------------------------------------------------------------
# Audio helper (autoload lookup avoids hard compile-time coupling)
# ---------------------------------------------------------------------------

func _play_sfx(sfx_name: String) -> void:
	var audio := get_node_or_null("/root/Audio")
	if audio != null and audio.has_method("play_sfx"):
		audio.play_sfx(sfx_name)
