class_name UiKit
extends RefCounted
## UiKit — shared palette, text/draw helpers, button & panel factories and
## backdrop painting for every menu screen of 刃響 — BLADE ECHO.
##
## Pure static API (never instantiated) plus two tiny helper classes:
##  - `Sketch`: a non-interactive Control whose `_draw()` calls a Callable, used
##    to paint crisp custom content inside Buttons and scroll rows.
##  - `UiKit.Backdrop` is not needed: screens call `UiKit.draw_backdrop(self, ...)`
##    from their own `_draw()`.

# ── Palette (CONTRACT 5.4) ──────────────────────────────────────────────────
const INK := Color("0b0e1a")
const DEEP := Color("131829")
const PANEL := Color("1b2238")
const PANEL_LIGHT := Color("242d4a")
const IVORY := Color("f2ead7")
const MUTED := Color("9aa4bd")
const GOLD := Color("f2d28a")
const CRIMSON := Color("e23b4e")
const CYAN := Color("8fe7ff")
const SUCCESS := Color("7fe0a0")
## Raised border (V2 §8): 3.70:1 on PANEL, 3.18:1 on PANEL_LIGHT, 4.51:1 on INK.
const BORDER := Color("6b79a8")
## Small danger text on PANEL (V2 §8): 7.81:1 on PANEL. Never use CRIMSON (3.73:1)
## for small text on dark panels; CRIMSON stays for fills, seals and large marks.
const DANGER_TEXT := Color("ff9aa3")
const DIM := Color(0.043, 0.055, 0.102, 0.78)
const SHADOW := Color(0.0, 0.0, 0.0, 0.5)
const SCREEN := Vector2(640.0, 360.0)

# ── UI V2 theme + typography floors (logical px at 640x360) ─────────────────
const THEME_PATH := "res://resources/theme/blade_echo_theme.tres"
## Font floors (V2 §8) — every screen keeps text at or above these sizes:
## HUD numeric/critical labels 12, HUD main values 13-16, boss name 14,
## menu button text 15-16, body copy 12 (prefer 13+), section labels 11.
const FONT_HUD_LABEL := 12
const FONT_HUD_VALUE := 13
const FONT_HUD_VALUE_MAX := 16
const FONT_BOSS_NAME := 15
const FONT_MENU_BUTTON := 16
const FONT_BODY := 12
const FONT_SECTION := 11
const FONT_BUTTON := 16

## Button feel (V2 §8): hover 1.05 (+70ms), press 0.95 (+50ms), release 1.0 (+80ms).
const FEEL_HOVER_SCALE := 1.05
const FEEL_PRESS_SCALE := 0.95
const FEEL_HOVER_TIME := 0.07
const FEEL_PRESS_TIME := 0.05
const FEEL_RELEASE_TIME := 0.08

static var _theme_cache: Theme = null

## Characters that must not start a wrapped line (Japanese kinsoku shori).
const _NO_LINE_HEAD := "、。，．」』）？！：；…ー"

## Hover-to-focus is ignored until this tick (set by `arm_hover_focus()` when a
## screen opens) so a resting mouse cursor never steals the initial focus.
static var _hover_arm_msec: int = 0


## Call from a screen's `_ready()`: enables hover-to-focus after `delay_ms`.
static func arm_hover_focus(delay_ms: int = 320) -> void:
	_hover_arm_msec = Time.get_ticks_msec() + delay_ms


static func is_hover_focus_armed() -> bool:
	return Time.get_ticks_msec() >= _hover_arm_msec


# ===========================================================================
# Settings (safe access through the Game autoload) & motion preference
# ===========================================================================

## Returns `Game.get_setting(key, default_value)`. Falls back to
## `Game.save_data.settings[key]` when the autoload lacks `get_setting`, and to
## `default_value` when the autoload is absent (isolated tests).
static func get_setting(key: String, default_value = null):
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var game := (loop as SceneTree).root.get_node_or_null("Game")
		if game != null:
			if game.has_method("get_setting"):
				return game.call("get_setting", key, default_value)
			var sd = game.get("save_data")
			if sd is Dictionary:
				var st = sd.get("settings", {})
				if st is Dictionary and st.has(key):
					return st[key]
	return default_value


## True when the player asked for calmer presentation (V2 §7.3).
static func reduce_motion() -> bool:
	return bool(get_setting("reduce_motion", false))


# ===========================================================================
# Theme (resources/theme/blade_echo_theme.tres) + screen root setup
# ===========================================================================

## Shared Theme resource. All screens/HUD overlays assign it to their root
## control so Buttons, CheckBoxes, sliders, scroll bars, panels and labels are
## styled consistently without per-node overrides. Pixel icons (check marks,
## slider grabbers) that cannot live in the text resource are added once in
## memory.
static func theme() -> Theme:
	if _theme_cache != null:
		return _theme_cache
	var t: Theme = null
	if ResourceLoader.exists(THEME_PATH):
		var res: Resource = load(THEME_PATH)
		if res is Theme:
			t = res
	if t == null:
		t = _build_fallback_theme()
	_enrich_theme(t)
	_theme_cache = t
	return _theme_cache


## Assigns the shared theme to a Control and its descendants.
static func apply_theme(ctrl: Control) -> void:
	if ctrl != null and is_instance_valid(ctrl):
		ctrl.theme = theme()


## Common setup for a full-screen menu Control (works for scene instances and
## for plain `Script.new()` instances alike).
static func setup_screen_root(screen: Control, screen_name: String) -> void:
	screen.name = screen_name
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.mouse_filter = Control.MOUSE_FILTER_STOP
	apply_theme(screen)


static func _tex_from_pixels(w: int, h: int, paint: Callable) -> ImageTexture:
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	paint.call(img)
	return ImageTexture.create_from_image(img)


static func _icon_grabber(fill: Color, edge: Color, shine: Color) -> ImageTexture:
	return _tex_from_pixels(10, 18, func(img: Image) -> void:
		img.fill_rect(Rect2i(0, 0, 10, 18), edge)
		img.fill_rect(Rect2i(1, 1, 8, 16), fill)
		img.fill_rect(Rect2i(2, 2, 1, 14), shine)
		img.fill_rect(Rect2i(7, 1, 2, 16), fill.darkened(0.22))
		img.fill_rect(Rect2i(2, 2, 6, 1), shine)
	)


static func _icon_check(checked: bool, edge: Color, inner: Color, mark: Color) -> ImageTexture:
	return _tex_from_pixels(14, 14, func(img: Image) -> void:
		img.fill_rect(Rect2i(0, 0, 14, 14), edge)
		img.fill_rect(Rect2i(1, 1, 12, 12), inner)
		if checked:
			img.fill_rect(Rect2i(4, 4, 6, 6), mark)
			img.fill_rect(Rect2i(5, 5, 2, 2), mark.lightened(0.35))
	)


## Adds procedural pixel icons (check boxes / slider grabbers) to a Theme.
static func _enrich_theme(t: Theme) -> void:
	if t == null:
		return
	t.set_icon("grabber", "HSlider", _icon_grabber(GOLD, INK, GOLD.lightened(0.4)))
	t.set_icon("grabber_highlight", "HSlider", _icon_grabber(IVORY, INK, Color.WHITE))
	t.set_icon("grabber_disabled", "HSlider", _icon_grabber(MUTED.darkened(0.2), INK, MUTED))
	t.set_icon("unchecked", "CheckBox", _icon_check(false, MUTED.darkened(0.1), Color(INK.r, INK.g, INK.b, 0.95), GOLD))
	t.set_icon("checked", "CheckBox", _icon_check(true, GOLD, DEEP, GOLD))
	t.set_icon("unchecked_disabled", "CheckBox", _icon_check(false, BORDER, Color(INK.r, INK.g, INK.b, 0.8), MUTED))
	t.set_icon("checked_disabled", "CheckBox", _icon_check(true, MUTED, DEEP, MUTED))


## In-memory fallback used only when the .tres cannot be loaded (mirrors its
## core entries so buttons/labels still look right).
static func _build_fallback_theme() -> Theme:
	var t := Theme.new()
	if ResourceLoader.exists(GameData.FONT_PATH):
		var f: Resource = load(GameData.FONT_PATH)
		if f is Font:
			t.default_font = f
	t.default_font_size = 14
	# Button
	t.set_font_size("font_size", "Button", FONT_BUTTON)
	t.set_color("font_color", "Button", IVORY)
	t.set_color("font_focus_color", "Button", GOLD.lightened(0.12))
	t.set_color("font_hover_color", "Button", GOLD.lightened(0.12))
	t.set_color("font_pressed_color", "Button", GOLD.lightened(0.22))
	t.set_color("font_hover_pressed_color", "Button", GOLD.lightened(0.3))
	t.set_color("font_disabled_color", "Button", MUTED.darkened(0.25))
	t.set_stylebox("normal", "Button", flat_style(PANEL, BORDER, 1, 12, 2))
	t.set_stylebox("hover", "Button", flat_style(PANEL_LIGHT, GOLD.darkened(0.12), 1, 12, 2))
	t.set_stylebox("pressed", "Button", flat_style(DEEP, GOLD, 2, 12, 2))
	t.set_stylebox("hover_pressed", "Button", flat_style(DEEP.lightened(0.05), GOLD.lightened(0.25), 2, 12, 2))
	t.set_stylebox("disabled", "Button", flat_style(Color(DEEP.r, DEEP.g, DEEP.b, 0.86), Color(BORDER.r, BORDER.g, BORDER.b, 0.55), 1, 12, 2))
	t.set_stylebox("focus", "Button", focus_style(GOLD, 4, 2))
	# Panel / PanelContainer / Label
	t.set_stylebox("panel", "Panel", flat_style(PANEL, BORDER, 1, 0, 0))
	t.set_stylebox("panel", "PanelContainer", flat_style(PANEL, BORDER, 1, 12, 10))
	t.set_color("font_color", "Label", IVORY)
	t.set_font_size("font_size", "Label", 13)
	# CheckBox
	t.set_font_size("font_size", "CheckBox", 15)
	t.set_color("font_color", "CheckBox", IVORY)
	t.set_color("font_focus_color", "CheckBox", GOLD.lightened(0.1))
	t.set_color("font_hover_color", "CheckBox", GOLD.lightened(0.1))
	t.set_color("font_pressed_color", "CheckBox", IVORY)
	t.set_color("font_hover_pressed_color", "CheckBox", GOLD.lightened(0.1))
	t.set_color("font_disabled_color", "CheckBox", MUTED.darkened(0.2))
	var cb_n := flat_style(Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0, 8, 0)
	t.set_stylebox("normal", "CheckBox", cb_n)
	t.set_stylebox("pressed", "CheckBox", cb_n)
	t.set_stylebox("disabled", "CheckBox", cb_n)
	t.set_stylebox("hover", "CheckBox", flat_style(Color(PANEL_LIGHT.r, PANEL_LIGHT.g, PANEL_LIGHT.b, 0.55), Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1, 8, 0))
	t.set_stylebox("hover_pressed", "CheckBox", flat_style(Color(PANEL_LIGHT.r, PANEL_LIGHT.g, PANEL_LIGHT.b, 0.55), Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1, 8, 0))
	t.set_stylebox("focus", "CheckBox", StyleBoxEmpty.new())
	# HSlider
	var tr := flat_style(Color(INK.r, INK.g, INK.b, 0.92), BORDER, 1, 0, 0)
	tr.content_margin_top = 4.0
	tr.content_margin_bottom = 4.0
	var fa := flat_style(GOLD.darkened(0.2), GOLD.darkened(0.2), 0, 0, 0)
	fa.content_margin_top = 4.0
	fa.content_margin_bottom = 4.0
	var fh := flat_style(GOLD, GOLD, 0, 0, 0)
	fh.content_margin_top = 4.0
	fh.content_margin_bottom = 4.0
	t.set_stylebox("slider", "HSlider", tr)
	t.set_stylebox("grabber_area", "HSlider", fa)
	t.set_stylebox("grabber_area_highlight", "HSlider", fh)
	t.set_stylebox("focus", "HSlider", StyleBoxEmpty.new())
	# Scroll bars
	for bar in ["VScrollBar", "HScrollBar"]:
		var track := flat_style(Color(INK.r, INK.g, INK.b, 0.7), Color(BORDER.r, BORDER.g, BORDER.b, 0.7), 1, 0, 0)
		track.content_margin_left = 1.0
		track.content_margin_right = 1.0
		track.content_margin_top = 1.0
		track.content_margin_bottom = 1.0
		t.set_stylebox("scroll", bar, track)
		t.set_stylebox("scroll_focus", bar, track)
		t.set_stylebox("grabber", bar, flat_style(Color(GOLD.r, GOLD.g, GOLD.b, 0.65), Color(GOLD.r, GOLD.g, GOLD.b, 0.65), 0, 0, 0))
		t.set_stylebox("grabber_highlight", bar, flat_style(GOLD, GOLD, 0, 0, 0))
		t.set_stylebox("grabber_pressed", bar, flat_style(GOLD, GOLD, 0, 0, 0))
	# ScrollContainer
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	return t


# ===========================================================================
# Sketch helper
# ===========================================================================

class Sketch extends Control:
	## Non-interactive paint surface. `painter` is called with this Sketch as
	## its first argument every time the node redraws.
	var painter: Callable

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		focus_mode = Control.FOCUS_NONE

	func _draw() -> void:
		if painter.is_valid():
			painter.call(self)


## Adds a Sketch child. In a Container (VBox/HBox) the rect's size acts as the
## minimum size; in a plain Control the rect is the absolute local geometry.
static func add_sketch(parent: Node, rect: Rect2, painter: Callable) -> Sketch:
	var s := Sketch.new()
	s.painter = painter
	s.position = rect.position
	s.size = rect.size
	s.custom_minimum_size = rect.size
	parent.add_child(s)
	return s


# ===========================================================================
# Fonts & text
# ===========================================================================

## Shared UI font (DotGothic16 via GameData).
static func font() -> Font:
	return GameData.font()


## Width in pixels of `s` rendered at `size`.
static func text_w(s: String, size: int = 12) -> float:
	return font().get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x


## Draws a single line of text. `pos` is the left end of the baseline. When
## `width` >= 0 the alignment is applied inside [pos.x, pos.x + width].
static func text(ci: CanvasItem, pos: Vector2, s: String, size: int = 12, color: Color = IVORY, align: int = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0) -> void:
	ci.draw_string(font(), pos, s, align, width, size, color)


## Single line with a pixel drop shadow.
static func text_shadow(ci: CanvasItem, pos: Vector2, s: String, size: int = 12, color: Color = IVORY, shadow_color: Color = SHADOW, offset: Vector2 = Vector2(2.0, 2.0), align: int = HORIZONTAL_ALIGNMENT_LEFT, width: float = -1.0) -> void:
	ci.draw_string(font(), pos + offset, s, align, width, size, shadow_color)
	ci.draw_string(font(), pos, s, align, width, size, color)


## Text centred horizontally inside `rect` and vertically centred on its box
## (using the font's ascent + descent). `dy` nudges the baseline.
static func text_mid(ci: CanvasItem, rect: Rect2, s: String, size: int, color: Color, dy: float = 0.0, valign: int = 1) -> void:
	var f := font()
	var asc := f.get_ascent(size)
	var desc := f.get_descent(size)
	var top := rect.position.y
	if valign == 1:
		top = rect.position.y + (rect.size.y - (asc + desc)) * 0.5
	elif valign == 2:
		top = rect.position.y + rect.size.y - (asc + desc)
	ci.draw_string(f, Vector2(rect.position.x, top + asc + dy), s, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, size, color)


## Vertically centred single line, left aligned at rect.position.x.
static func text_v(ci: CanvasItem, rect: Rect2, s: String, size: int, color: Color, align: int = HORIZONTAL_ALIGNMENT_LEFT, pad_r: float = 0.0, dy: float = 0.0) -> void:
	var f := font()
	var asc := f.get_ascent(size)
	var desc := f.get_descent(size)
	var top := rect.position.y + (rect.size.y - (asc + desc)) * 0.5
	var w := -1.0
	if align != HORIZONTAL_ALIGNMENT_LEFT:
		w = rect.size.x - pad_r
	ci.draw_string(f, Vector2(rect.position.x, top + asc + dy), s, align, w, size, color)


## Greedy character wrap that works for Japanese text (breaks anywhere except
## before closing punctuation) and keeps ASCII words intact when possible.
static func wrap_text(s: String, size: int, max_width: float) -> PackedStringArray:
	var lines := PackedStringArray()
	for paragraph in s.split("\n"):
		var cur := ""
		var i := 0
		var n := paragraph.length()
		while i < n:
			var ch := paragraph[i]
			# keep a run of ASCII word characters together when it fits on a fresh line
			var is_word := ch.unicode_at(0) < 0x2000 and ch != " " and ch != "　"
			var chunk := ch
			if is_word:
				var j := i + 1
				while j < n and paragraph[j].unicode_at(0) < 0x2000 and paragraph[j] != " " and paragraph[j] != "　":
					j += 1
				chunk = paragraph.substr(i, j - i)
			var trial := cur + chunk
			if cur != "" and text_w(trial, size) > max_width:
				if _NO_LINE_HEAD.contains(chunk.substr(0, 1)) and cur.length() > 1:
					var last := cur.substr(cur.length() - 1)
					lines.append(cur.substr(0, cur.length() - 1))
					cur = last + chunk
				else:
					lines.append(cur)
					cur = chunk.lstrip(" ")
			else:
				cur = trial
			i += chunk.length()
		lines.append(cur)
	return lines


## Draws pre-wrapped lines. Returns the y coordinate just below the last line.
static func draw_lines(ci: CanvasItem, pos: Vector2, lines: PackedStringArray, size: int, color: Color, line_h: float) -> float:
	var y := pos.y
	for ln in lines:
		text(ci, Vector2(pos.x, y), ln, size, color)
		y += line_h
	return y


# ===========================================================================
# Shapes & ornaments
# ===========================================================================

static func flat_style(bg: Color, border: Color, border_w: int = 1, pad_h: int = 12, pad_v: int = 3, left_bar: int = 0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	if left_bar > 0:
		sb.border_width_left = maxi(left_bar, border_w)
	sb.content_margin_left = float(pad_h + maxi(0, left_bar - border_w))
	sb.content_margin_right = float(pad_h)
	sb.content_margin_top = float(pad_v)
	sb.content_margin_bottom = float(pad_v)
	sb.anti_aliasing = false
	sb.corner_radius_top_left = 0
	sb.corner_radius_top_right = 0
	sb.corner_radius_bottom_left = 0
	sb.corner_radius_bottom_right = 0
	return sb


## Crisp focus overlay: hollow box with a thicker left "ink bar".
static func focus_style(accent: Color, left_bar: int = 4, ring: int = 2) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.border_color = accent
	sb.set_border_width_all(ring)
	sb.border_width_left = left_bar
	sb.anti_aliasing = false
	return sb


## Panel style for PanelContainer (1px border, optional accent bar on the left).
static func panel_style(accent: Color = GOLD, bg: Color = PANEL, pad: int = 10, accent_bar: bool = true) -> StyleBoxFlat:
	var sb := flat_style(bg, accent.lerp(BORDER, 0.35), 1, pad, pad)
	if accent_bar:
		sb.border_width_left = 3
		sb.border_color = accent
		sb.content_margin_left = float(pad + 3)
	return sb


static func make_panel(accent: Color = GOLD, bg: Color = PANEL, pad: int = 10) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", panel_style(accent, bg, pad))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


## Filled rect with a crisp 1px border.
static func draw_panel(ci: CanvasItem, rect: Rect2, fill: Color = PANEL, border: Color = BORDER, border_w: int = 1) -> void:
	ci.draw_rect(rect, fill, true)
	if border_w > 0 and border.a > 0.0:
		ci.draw_rect(rect, border, false, float(border_w))


## Panel with a left accent bar (3px) plus border.
static func draw_panel_accent(ci: CanvasItem, rect: Rect2, accent: Color, fill: Color = PANEL, border: Color = BORDER) -> void:
	draw_panel(ci, rect, fill, border, 1)
	ci.draw_rect(Rect2(rect.position.x, rect.position.y, 3.0, rect.size.y), accent, true)


## Horizontal ratio bar (crisp, with a 1px inner track).
static func draw_bar(ci: CanvasItem, rect: Rect2, ratio: float, fill: Color, back: Color = DEEP) -> void:
	ci.draw_rect(rect, back, true)
	var inner := Rect2(rect.position.x + 1.0, rect.position.y + 1.0, rect.size.x - 2.0, rect.size.y - 2.0)
	var w := floorf(inner.size.x * clampf(ratio, 0.0, 1.0))
	if w > 0.0:
		ci.draw_rect(Rect2(inner.position.x, inner.position.y, w, inner.size.y), fill, true)
	ci.draw_rect(rect, Color(BORDER.r, BORDER.g, BORDER.b, 0.9), false, 1.0)


## Crisp diamond (seal) centred at `c`.
static func draw_diamond(ci: CanvasItem, c: Vector2, r: float, color: Color, filled: bool = true, thickness: float = 1.5) -> void:
	var cx := roundf(c.x)
	var cy := roundf(c.y)
	var pts := PackedVector2Array([Vector2(cx, cy - r), Vector2(cx + r, cy), Vector2(cx, cy + r), Vector2(cx - r, cy)])
	if filled:
		ci.draw_colored_polygon(pts, color)
	else:
		ci.draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), color, thickness)


## Thin rule with a crimson diamond seal in the middle.
static func draw_rule(ci: CanvasItem, x1: float, x2: float, y: float, color: Color = GOLD, seal: bool = true, alpha: float = 0.55) -> void:
	var yy := roundf(y)
	var col := Color(color.r, color.g, color.b, alpha)
	if seal and x2 - x1 > 30.0:
		var mid := roundf((x1 + x2) * 0.5)
		ci.draw_rect(Rect2(x1, yy, mid - x1 - 7.0, 1.0), col, true)
		ci.draw_rect(Rect2(mid + 7.0, yy, x2 - mid - 7.0, 1.0), col, true)
		draw_diamond(ci, Vector2(mid, yy + 0.5), 3.5, CRIMSON, true)
	else:
		ci.draw_rect(Rect2(x1, yy, x2 - x1, 1.0), col, true)


## Crisp pixel circle built from 1px scanline rects.
static func pixel_circle(ci: CanvasItem, center: Vector2, radius: float, color: Color, clip: Rect2 = Rect2()) -> void:
	var r := int(roundf(radius))
	if r <= 0:
		return
	var cx := roundf(center.x)
	var cy := roundf(center.y)
	for dy in range(-r, r + 1):
		var half := int(floor(sqrt(float(r * r - dy * dy))))
		if half <= 0:
			continue
		var x0 := cx - float(half)
		var w := float(half * 2)
		var y := cy + float(dy) - 0.5
		if clip.size.x > 0.0 and clip.size.y > 0.0:
			var x1 := clampf(x0, clip.position.x, clip.end.x)
			var x2 := clampf(x0 + w, clip.position.x, clip.end.x)
			if x2 <= x1:
				continue
			if y < clip.position.y or y > clip.end.y:
				continue
			x0 = x1
			w = x2 - x1
		ci.draw_rect(Rect2(x0, y, w, 1.0), color, true)


# ===========================================================================
# Number / rank / stance helpers
# ===========================================================================

## 1234567 -> "1,234,567"
static func fmt_int(n: int) -> String:
	var neg := n < 0
	var s := str(absi(n))
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	return ("-" if neg else "") + out


## Rank colours: SSS/SS crimson-gold, S gold, A cyan, B ivory, C muted.
static func rank_color(rank: String) -> Color:
	match rank:
		"SSS":
			return GOLD.lerp(CRIMSON, 0.52).lightened(0.08)
		"SS":
			return GOLD.lerp(CRIMSON, 0.26).lightened(0.05)
		"S":
			return GOLD
		"A":
			return CYAN
		"B":
			return IVORY
		"C":
			return MUTED
		_:
			return MUTED.darkened(0.2)


## Backing colour for a rank badge carrying `rank_color(rank)` text. Every
## floor keeps the letter at >= 4.5:1; SSS is gold-on-crimson (deep crimson).
static func rank_bg(rank: String) -> Color:
	match rank:
		"SSS":
			return Color("56161d")
		"SS":
			return INK.lerp(rank_color("SS"), 0.20)
		"S":
			return INK.lerp(GOLD, 0.16)
		"A":
			return INK.lerp(CYAN, 0.15)
		"B":
			return INK.lerp(IVORY, 0.13)
		"C":
			return INK.lerp(MUTED, 0.15)
		_:
			return INK.lerp(MUTED, 0.08)


## Rank display text; "-" becomes an em dash.
static func rank_label(rank: String) -> String:
	if rank == "" or rank == "-":
		return "—"
	return rank


## Rank badge: dark square, 1px border + rank letter in the rank colour.
static func draw_rank_badge(ci: CanvasItem, rect: Rect2, rank: String, dim: bool = false) -> void:
	var has: bool = rank != "" and rank != "-"
	var col := rank_color(rank) if has else MUTED.darkened(0.25)
	if dim:
		col = col.lerp(PANEL, 0.45)
	ci.draw_rect(rect, Color(INK.r, INK.g, INK.b, 0.92), true)
	ci.draw_rect(rect, Color(col.r, col.g, col.b, 0.85 if has else 0.6), false, 1.0)
	if has:
		if rank.length() >= 3:
			ci.draw_rect(rect, Color(col.r, col.g, col.b, 0.16), true)
		text_mid(ci, rect, rank, badge_font_size(rect.size.y, rank), col)
	else:
		var cxm := roundf(rect.position.x + rect.size.x * 0.5)
		var cym := roundf(rect.position.y + rect.size.y * 0.5)
		ci.draw_rect(Rect2(cxm - 3.0, cym - 1.0, 6.0, 2.0), col, true)


static func badge_font_size(box_h: float, rank: String) -> int:
	if rank.length() >= 3:
		return clampi(int(roundf(box_h * 0.44)), 8, 20)
	if rank.length() == 2:
		return clampi(int(roundf(box_h * 0.56)), 8, 22)
	return clampi(int(roundf(box_h * 0.62)), 9, 24)


## Emblem character for a stance / upgrade entry (falls back to the first
## character of the name when `kanji` is missing or duplicates a long name).
static func badge_char(info: Dictionary) -> String:
	var k := str(info.get("kanji", ""))
	var n := str(info.get("name", ""))
	if k == "":
		return n.substr(0, 1)
	if k == n and k.length() > 1:
		return k.substr(0, 1)
	return k


static func stance_emblem(stance: Dictionary) -> String:
	return badge_char(stance)


## e.g. 0 -> "第一章踏破で解放", 1 -> "第二章踏破で解放".
static func unlock_note(unlock_chapter: int) -> String:
	return str(GameData.chapter(unlock_chapter).get("numeral", "")) + "踏破で解放"


# ===========================================================================
# Composite widgets drawn in _draw
# ===========================================================================

## Small bordered tag; returns its width. `pos` is the top-left corner.
static func draw_tag(ci: CanvasItem, pos: Vector2, s: String, color: Color, size: int = 10, height: float = 15.0) -> float:
	var tw := text_w(s, size)
	var w := tw + 10.0
	var r := Rect2(pos.x, pos.y, w, height)
	ci.draw_rect(r, Color(color.r, color.g, color.b, 0.10), true)
	ci.draw_rect(r, Color(color.r, color.g, color.b, 0.72), false, 1.0)
	text_mid(ci, r, s, size, color)
	return w


## Solid seal square with a short label (e.g. crimson 「踏破」 seal).
static func draw_seal(ci: CanvasItem, rect: Rect2, label: String, bg: Color, fg: Color = IVORY, size: int = 11) -> void:
	ci.draw_rect(rect, bg, true)
	ci.draw_rect(rect.grow(-2.0), Color(fg.r, fg.g, fg.b, 0.28), false, 1.0)
	text_mid(ci, rect, label, size, fg)


## Souls counter 「◆ 魂 1,234」 right-aligned so it ends at `right_x`.
## `baseline_y` is the text baseline. Returns the consumed width.
static func draw_souls(ci: CanvasItem, right_x: float, baseline_y: float, count: int, size: int = 16, backing: bool = true) -> float:
	var s := "魂 " + fmt_int(count)
	var tw := text_w(s, size)
	var x0 := right_x - tw
	if backing:
		var br := Rect2(x0 - 24.0, baseline_y - float(size) - 4.0, tw + 34.0, float(size) + 12.0)
		ci.draw_rect(br, Color(INK.r, INK.g, INK.b, 0.62), true)
		ci.draw_rect(Rect2(br.position.x, br.end.y - 1.0, br.size.x, 1.0), Color(GOLD.r, GOLD.g, GOLD.b, 0.4), true)
	draw_diamond(ci, Vector2(x0 - 10.0, baseline_y - float(size) * 0.36), float(size) * 0.3, GOLD, true)
	text(ci, Vector2(x0, baseline_y), s, size, GOLD)
	return tw + 34.0


## Stance chip 「型：疾風」 whose right edge is at `right_x` (chip box).
## Returns chip width.
static func draw_stance_chip(ci: CanvasItem, right_x: float, baseline_y: float, stance: Dictionary, size: int = 12) -> float:
	var col: Color = stance.get("color", GOLD)
	var pre := "型："
	var nm := str(stance.get("name", ""))
	var pw := text_w(pre, size)
	var nw := text_w(nm, size)
	var h := float(size) + 9.0
	var w := pw + nw + 18.0
	var r := Rect2(right_x - w, baseline_y - h + 5.0, w, h)
	ci.draw_rect(r, Color(INK.r, INK.g, INK.b, 0.68), true)
	ci.draw_rect(r, Color(col.r, col.g, col.b, 0.72), false, 1.0)
	ci.draw_rect(Rect2(r.position.x, r.position.y, 3.0, h), col, true)
	text_v(ci, Rect2(r.position.x + 6.0, r.position.y, pw + 2.0, h), pre, size, MUTED)
	text_v(ci, Rect2(r.position.x + 6.0 + pw, r.position.y, nw + 2.0, h), nm, size, col)
	return w


## Screen heading: crimson diamond + main title + optional muted subtitle.
## `x` is the left edge, `baseline_y` the text baseline. Returns the width.
static func draw_heading(ci: CanvasItem, x: float, baseline_y: float, title: String, subtitle: String = "", size: int = 20, color: Color = IVORY) -> float:
	draw_diamond(ci, Vector2(x + 5.0, baseline_y - float(size) * 0.34), 4.5, CRIMSON, true)
	text(ci, Vector2(x + 15.0, baseline_y), title, size, color)
	var w := 15.0 + text_w(title, size)
	if subtitle != "":
		var ss := 12
		text(ci, Vector2(x + w + 8.0, baseline_y - 1.0), subtitle, ss, MUTED)
		w += 8.0 + text_w(subtitle, ss)
	return w


## Section header inside a pane: label + thin rule with crimson seal.
static func draw_section(ci: CanvasItem, x: float, baseline_y: float, label: String, right_x: float, color: Color = GOLD, size: int = 16) -> void:
	text(ci, Vector2(x, baseline_y), label, size, color)
	var lx := x + text_w(label, size) + 10.0
	if right_x - lx > 24.0:
		draw_rule(ci, lx, right_x, baseline_y - float(size) * 0.32, color, true, 0.5)


## Bottom hint line: left text and right text, small and muted.
static func draw_hints(ci: CanvasItem, left_text: String, right_text: String, baseline_y: float = 349.0, left_x: float = 16.0, right_x: float = 624.0, size: int = 11) -> void:
	ci.draw_rect(Rect2(14.0, baseline_y - float(size) - 9.0, 612.0, 1.0), Color(BORDER.r, BORDER.g, BORDER.b, 0.8), true)
	if left_text != "":
		text(ci, Vector2(left_x, baseline_y), left_text, size, MUTED)
	if right_text != "":
		text(ci, Vector2(0.0, baseline_y), right_text, size, MUTED.darkened(0.08), HORIZONTAL_ALIGNMENT_RIGHT, right_x)


# ===========================================================================
# Sound (never fails when Audio is missing)
# ===========================================================================

static func sfx(sfx_name: String, pitch: float = 1.0, volume_db: float = 0.0) -> void:
	if sfx_name == "":
		return
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		var audio := (loop as SceneTree).root.get_node_or_null("Audio")
		if audio != null and audio.has_method("play_sfx"):
			audio.play_sfx(sfx_name, pitch, volume_db)


# ===========================================================================
# Buttons & cards
# ===========================================================================

## Flat ink button: 1px border, left accent bar while focused, crisp 2px drop
## shadow. `primary` uses an accent-tinted face and a 2px accent border.
static func make_button(text_: String, min_size: Vector2 = Vector2.ZERO, accent: Color = GOLD, primary: bool = false, font_size: int = 16, confirm_sfx: String = "sfx_confirm") -> Button:
	var b := Button.new()
	b.text = text_
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = min_size
	b.size = min_size
	style_button(b, accent, primary, font_size)
	wire_button_sfx(b, confirm_sfx)
	wire_button_feel(b)
	return b


## Layers accent/primary style overrides on a Button. The default gold,
## non-primary button needs none: the shared Theme (blade_echo_theme.tres)
## already defines its normal/hover/pressed/disabled/focus styles and 16px
## DotGothic16 font, so those buttons stay override-free.
static func style_button(b: Button, accent: Color = GOLD, primary: bool = false, font_size: int = FONT_BUTTON) -> void:
	if font_size != FONT_BUTTON:
		b.add_theme_font_size_override("font_size", font_size)
	if not primary and accent == GOLD:
		return
	var bg_lo := PANEL
	var bg_hi := PANEL_LIGHT
	var bg_dn := DEEP
	var border_lo := BORDER
	var border_hi := accent.darkened(0.12)
	var border_dn := accent
	var txt_n := IVORY
	var txt_h := accent.lightened(0.12)
	var bw := 1
	if primary:
		bg_lo = INK.lerp(accent, 0.20)
		bg_hi = INK.lerp(accent, 0.36)
		bg_dn = INK.lerp(accent, 0.12)
		border_lo = accent.darkened(0.1)
		border_hi = accent.lightened(0.2)
		border_dn = accent.lightened(0.15)
		txt_n = accent
		txt_h = IVORY
		bw = 2
	var normal := flat_style(bg_lo, border_lo, bw, 13, 2)
	normal.shadow_color = Color(0.0, 0.0, 0.0, 0.38)
	normal.shadow_size = 0
	normal.shadow_offset = Vector2(0.0, 2.0)
	var hover := flat_style(bg_hi, border_hi, bw, 13, 2)
	var pressed := flat_style(bg_dn, border_dn, 2, 13, 2)
	var hover_pressed := flat_style(bg_dn.lightened(0.05), accent.lightened(0.25), 2, 13, 2)
	var disabled := flat_style(Color(DEEP.r, DEEP.g, DEEP.b, 0.86), Color(BORDER.r, BORDER.g, BORDER.b, 0.7), 1, 13, 2)
	var focus := focus_style(accent.lightened(0.35) if primary else accent, 4, 2)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", hover_pressed)
	b.add_theme_stylebox_override("disabled", disabled)
	b.add_theme_stylebox_override("focus", focus)
	b.add_theme_color_override("font_color", txt_n)
	b.add_theme_color_override("font_focus_color", txt_h)
	b.add_theme_color_override("font_hover_color", txt_h)
	b.add_theme_color_override("font_pressed_color", accent.lightened(0.22))
	b.add_theme_color_override("font_hover_pressed_color", accent.lightened(0.3))
	b.add_theme_color_override("font_disabled_color", MUTED.darkened(0.3))


## Card button for custom painted content (chapter cards, stage rows, tabs...).
## The caller attaches a Sketch child that paints the content.
static func make_card(min_size: Vector2, accent: Color = GOLD, confirm_sfx: String = "sfx_confirm") -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size = min_size
	b.size = min_size
	style_card(b, accent)
	wire_button_sfx(b, confirm_sfx)
	wire_button_feel(b)
	return b


static func style_card(b: Button, accent: Color = GOLD) -> void:
	var normal := flat_style(Color(PANEL.r, PANEL.g, PANEL.b, 0.97), BORDER, 1, 0, 0)
	var hover := flat_style(Color(PANEL_LIGHT.r, PANEL_LIGHT.g, PANEL_LIGHT.b, 0.98), accent.darkened(0.15), 1, 0, 0)
	var pressed := flat_style(DEEP, accent, 2, 0, 0)
	var disabled := flat_style(Color(DEEP.r, DEEP.g, DEEP.b, 0.80), Color(BORDER.r, BORDER.g, BORDER.b, 0.6), 1, 0, 0)
	var focus := focus_style(accent, 4, 2)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
	b.add_theme_stylebox_override("disabled", disabled)
	b.add_theme_stylebox_override("focus", focus)


## Enables/disables a button and makes sure disabled buttons are skipped by
## keyboard/gamepad focus navigation.
static func set_enabled(b: Button, enabled: bool) -> void:
	if b == null:
		return
	b.disabled = not enabled
	b.focus_mode = Control.FOCUS_ALL if enabled else Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if enabled else Control.CURSOR_ARROW


## Hover grabs focus (so keyboard and mouse share one highlight) and focus
## changes play the select sound; pressing plays `confirm_sfx`.
static func wire_button_sfx(b: BaseButton, confirm_sfx: String = "sfx_confirm") -> void:
	b.focus_entered.connect(func() -> void: sfx("sfx_select"))
	b.mouse_entered.connect(func() -> void:
		if Time.get_ticks_msec() >= _hover_arm_msec and not b.disabled and b.is_visible_in_tree() and not b.has_focus():
			b.grab_focus()
	)
	if confirm_sfx != "":
		b.pressed.connect(func() -> void: sfx(confirm_sfx))


## Adds the V2 button feel (hover 1.05, press 0.95, release 1.0) on the button
## root itself. Works in Containers and with Sketch children (they scale with
## the parent). Skipped entirely while `reduce_motion` is on. Idempotent.
static func wire_button_feel(b: BaseButton) -> void:
	if b == null or not is_instance_valid(b):
		return
	if b.has_meta("_ui_feel"):
		return
	b.set_meta("_ui_feel", true)
	b.pivot_offset = b.size * 0.5
	b.resized.connect(func() -> void:
		if is_instance_valid(b):
			b.pivot_offset = b.size * 0.5
	)
	b.tree_entered.connect(func() -> void:
		if is_instance_valid(b):
			b.pivot_offset = b.size * 0.5
	)
	b.mouse_entered.connect(func() -> void: _feel_apply(b, FEEL_HOVER_SCALE, FEEL_HOVER_TIME))
	b.mouse_exited.connect(func() -> void:
		if not b.has_focus():
			_feel_apply(b, 1.0, FEEL_RELEASE_TIME)
	)
	b.focus_entered.connect(func() -> void: _feel_apply(b, FEEL_HOVER_SCALE, FEEL_HOVER_TIME))
	b.focus_exited.connect(func() -> void:
		if not b.is_hovered():
			_feel_apply(b, 1.0, FEEL_RELEASE_TIME)
	)
	b.button_down.connect(func() -> void: _feel_apply(b, FEEL_PRESS_SCALE, FEEL_PRESS_TIME))
	b.button_up.connect(func() -> void:
		var up_scale: float = FEEL_HOVER_SCALE if (b.has_focus() or b.is_hovered()) else 1.0
		_feel_apply(b, up_scale, FEEL_RELEASE_TIME)
	)
	b.tree_exiting.connect(func() -> void: _feel_kill_tween(b))


## Stops any running feel tween and returns the button to its resting scale
## (call when a modal/menu hides while a press tween is mid-flight).
static func reset_button_feel(b: BaseButton) -> void:
	if b == null or not is_instance_valid(b):
		return
	_feel_kill_tween(b)
	b.scale = Vector2.ONE
	b.z_index = 0


static func _feel_kill_tween(b: BaseButton) -> void:
	if b == null or not is_instance_valid(b):
		return
	if not b.has_meta("_ui_feel_tw"):
		return
	var tw = b.get_meta("_ui_feel_tw")
	if tw != null and tw is Tween and (tw as Tween).is_valid():
		(tw as Tween).kill()
	b.set_meta("_ui_feel_tw", null)


static func _feel_apply(b: BaseButton, target_scale: float, duration: float) -> void:
	if b == null or not is_instance_valid(b) or not b.is_inside_tree():
		return
	if reduce_motion():
		# V2 §7.3: hover/press scale tweens are disabled under reduce_motion.
		_feel_kill_tween(b)
		b.scale = Vector2.ONE
		b.z_index = 0
		return
	_feel_kill_tween(b)
	b.pivot_offset = b.size * 0.5
	b.z_index = 1 if target_scale > 1.001 else 0
	var tw: Tween = b.create_tween()
	tw.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_property(b, "scale", Vector2(target_scale, target_scale), maxf(0.001, duration))
	b.set_meta("_ui_feel_tw", tw)


## Slim pixel scrollbar styling for a ScrollContainer.
static func style_scrollbar(scroll: ScrollContainer) -> void:
	var sb := scroll.get_v_scroll_bar()
	if sb == null:
		return
	sb.custom_minimum_size.x = 7
	var track := flat_style(Color(INK.r, INK.g, INK.b, 0.7), Color(BORDER.r, BORDER.g, BORDER.b, 0.7), 1, 0, 0)
	track.content_margin_left = 1.0
	track.content_margin_right = 1.0
	track.content_margin_top = 1.0
	track.content_margin_bottom = 1.0
	var grab := flat_style(Color(GOLD.r, GOLD.g, GOLD.b, 0.65), Color(GOLD.r, GOLD.g, GOLD.b, 0.65), 0, 0, 0)
	var grab_hi := flat_style(GOLD, GOLD, 0, 0, 0)
	sb.add_theme_stylebox_override("scroll", track)
	sb.add_theme_stylebox_override("scroll_focus", track)
	sb.add_theme_stylebox_override("grabber", grab)
	sb.add_theme_stylebox_override("grabber_highlight", grab_hi)
	sb.add_theme_stylebox_override("grabber_pressed", grab_hi)


## Staggered fade + slide-in for a row of controls.
## Container children must pass `slide = Vector2.ZERO` (their positions are
## owned by the Container). Skipped entirely under `reduce_motion`.
static func stagger_in(owner: Node, controls: Array, step: float = 0.035, slide: Vector2 = Vector2(14.0, 0.0), duration: float = 0.16) -> void:
	if owner == null or not owner.is_inside_tree():
		return
	if reduce_motion():
		return
	var tw: Tween = owner.create_tween()
	tw.set_parallel(true)
	for i in controls.size():
		var c: Control = controls[i]
		if c == null or not is_instance_valid(c):
			continue
		var in_container: bool = c.get_parent() is Container
		var target := c.position
		c.modulate.a = 0.0
		if slide != Vector2.ZERO and not in_container:
			c.position = target + slide
			tw.tween_property(c, "position", target, duration).set_delay(step * float(i)).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tw.tween_property(c, "modulate:a", 1.0, duration).set_delay(step * float(i))


# ===========================================================================
# Backdrop
# ===========================================================================

## Returns the first loadable Texture2D among `paths`, or null.
static func find_texture(paths: Array) -> Texture2D:
	for p in paths:
		var path := str(p)
		if path != "" and ResourceLoader.exists(path):
			var res: Resource = load(path)
			if res is Texture2D:
				return res
	return null


static func _rand(i: int, salt: float) -> float:
	return fposmod(sin(float(i) * 12.9898 + salt * 78.233) * 43758.5453, 1.0)


## Full-screen backdrop: texture (darkened) when available, otherwise a
## procedural ink scene for `fallback` ("night" | "dojo" | "result").
## `particles`: "petals" | "embers" | "motes" | "".
## Accessibility (V2 §7.3): under `reduce_motion` ambient motion is frozen at
## t = 0 and menu particles are skipped; `particles == false` also skips them.
## Static background art / procedural scene geometry still renders.
static func draw_backdrop(ci: CanvasItem, tex: Texture2D, fallback: String, t: float, accent: Color = GOLD, overlay: float = 0.62, particles: String = "petals", particle_count: int = 16) -> void:
	var calm: bool = reduce_motion()
	if calm:
		t = 0.0
	if tex != null:
		ci.draw_texture_rect(tex, Rect2(Vector2.ZERO, SCREEN), false)
		ci.draw_rect(Rect2(Vector2.ZERO, SCREEN), Color(INK.r, INK.g, INK.b, overlay), true)
	else:
		# Procedural scenes paint themselves slightly brighter; the overlay keeps
		# the same darkness budget as texture mode.
		match fallback:
			"dojo":
				_draw_bg_dojo(ci, t)
			"result":
				_draw_bg_result(ci, t, accent)
			_:
				_draw_bg_night(ci, t)
		ci.draw_rect(Rect2(Vector2.ZERO, SCREEN), Color(INK.r, INK.g, INK.b, overlay * 0.42), true)
	_draw_edge_shade(ci)
	if calm or not particles_enabled():
		return
	_draw_particles(ci, particles, t, particle_count, accent)


## True unless the player turned menu particles off (safe default: on).
static func particles_enabled() -> bool:
	return bool(get_setting("particles", true))


static func _draw_edge_shade(ci: CanvasItem) -> void:
	for i in 7:
		var a := (1.0 - float(i) / 7.0)
		ci.draw_rect(Rect2(0.0, float(i) * 4.0, SCREEN.x, 4.0), Color(INK.r, INK.g, INK.b, 0.34 * a), true)
		ci.draw_rect(Rect2(0.0, SCREEN.y - float(i + 1) * 4.0, SCREEN.x, 4.0), Color(INK.r, INK.g, INK.b, 0.40 * a + 0.08), true)


static func _draw_particles(ci: CanvasItem, kind: String, t: float, count: int, accent: Color) -> void:
	if kind == "" or count <= 0:
		return
	for i in count:
		var r1 := _rand(i + 1, 1.0)
		var r2 := _rand(i + 1, 2.0)
		var r3 := _rand(i + 1, 3.0)
		var r4 := _rand(i + 1, 4.0)
		match kind:
			"embers":
				var speed := 9.0 + r2 * 24.0
				var y := 372.0 - fposmod(r1 * 400.0 + t * speed, 400.0)
				var x := fposmod(r3 * 660.0 + sin(t * 0.7 + r4 * 6.2832) * 18.0 - t * 5.0, 660.0) - 10.0
				var flick := 0.35 + 0.35 * (0.5 + 0.5 * sin(t * (1.6 + r4 * 2.6) + r2 * 12.0))
				var col := accent.lerp(GOLD, 0.35 + r4 * 0.45)
				if r4 > 0.84:
					col = accent.lerp(CYAN, 0.55)
				ci.draw_rect(Rect2(floorf(x), floorf(y), 2.0, 2.0), Color(col.r, col.g, col.b, clampf(flick, 0.0, 0.85)), true)
			"motes":
				var x2 := fposmod(r3 * 640.0 + sin(t * 0.25 + r4 * 6.2832) * 28.0 + t * 5.0 * (r2 - 0.5), 640.0)
				var y2 := fposmod(r1 * 360.0 - t * (2.0 + r2 * 4.0), 360.0)
				var a := 0.08 + 0.16 * (0.5 + 0.5 * sin(t * 0.8 + r4 * 9.0))
				ci.draw_rect(Rect2(floorf(x2), floorf(y2), 2.0, 2.0), Color(IVORY.r, IVORY.g, IVORY.b, a), true)
			_:  # petals
				var speed3 := 11.0 + r2 * 17.0
				var y3 := fposmod(r1 * 390.0 + t * speed3, 390.0) - 12.0
				var x3 := fposmod(r3 * 680.0 - t * (6.0 + r4 * 9.0) + sin(t * 0.6 + r4 * 6.2832) * 24.0, 680.0) - 20.0
				var a3 := 0.20 + 0.26 * r4
				var col3 := GOLD.lerp(Color("ffc2cf"), r4).lerp(accent, 0.22)
				var px := floorf(x3)
				var py := floorf(y3)
				ci.draw_rect(Rect2(px, py, 3.0, 2.0), Color(col3.r, col3.g, col3.b, a3), true)
				var flip := 1.0 if sin(t * 1.3 + r4 * 6.0) > 0.0 else -1.0
				ci.draw_rect(Rect2(px + 1.0, py + flip, 2.0, 1.0), Color(col3.r, col3.g, col3.b, a3 * 0.75), true)


# ── Procedural fallback scenes (used when background textures are missing) ──

static func _draw_bg_night(ci: CanvasItem, t: float) -> void:
	# night sky bands: ink at the zenith, indigo toward the horizon
	for i in 26:
		var k := float(i) / 25.0
		var col := INK.lerp(Color("1b2342"), smoothstep(0.2, 1.0, k) * 0.85)
		ci.draw_rect(Rect2(0.0, float(i) * 10.0, SCREEN.x, 11.0), col, true)
	# stars
	for i in 54:
		var sx := floorf(_rand(i + 7, 1.3) * 640.0)
		var sy := floorf(_rand(i + 7, 2.7) * 214.0)
		var tw := 0.16 + 0.34 * (0.5 + 0.5 * sin(t * 0.9 + float(i) * 1.7))
		ci.draw_rect(Rect2(sx, sy, 1.0, 1.0), Color(IVORY.r, IVORY.g, IVORY.b, tw), true)
	# moon with pale halo, sitting in the gap between the logo and the menu
	var mc := Vector2(356.0, 112.0)
	pixel_circle(ci, mc, 60.0, Color(GOLD.r, GOLD.g, GOLD.b, 0.055))
	pixel_circle(ci, mc, 51.0, Color(GOLD.r, GOLD.g, GOLD.b, 0.085))
	pixel_circle(ci, mc, 42.0, Color("f5eedb"))
	# subtle maria on the disc
	pixel_circle(ci, Vector2(mc.x - 12.0, mc.y - 8.0), 7.0, Color(GOLD.r, GOLD.g, GOLD.b, 0.22))
	pixel_circle(ci, Vector2(mc.x + 10.0, mc.y + 12.0), 9.0, Color(GOLD.r, GOLD.g, GOLD.b, 0.16))
	pixel_circle(ci, Vector2(mc.x + 14.0, mc.y - 14.0), 4.0, Color(GOLD.r, GOLD.g, GOLD.b, 0.2))
	# drifting cloud bands across the moon
	var drift := sin(t * 0.07) * 12.0
	ci.draw_rect(Rect2(296.0 + drift, 124.0, 152.0, 6.0), Color("141a30"))
	ci.draw_rect(Rect2(326.0 + drift, 132.0, 104.0, 4.0), Color("10152a"))
	ci.draw_rect(Rect2(478.0 - drift * 0.6, 86.0, 124.0, 4.0), Color("141a30"))
	ci.draw_rect(Rect2(506.0 - drift * 0.6, 80.0, 70.0, 3.0), Color("10152a"))
	# far ridge
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(0.0, 262.0), Vector2(64.0, 214.0), Vector2(120.0, 234.0), Vector2(196.0, 184.0),
		Vector2(258.0, 226.0), Vector2(332.0, 204.0), Vector2(420.0, 242.0), Vector2(520.0, 200.0),
		Vector2(588.0, 232.0), Vector2(640.0, 218.0), Vector2(640.0, 360.0), Vector2(0.0, 360.0),
	]), Color("161d36"))
	# mist
	ci.draw_rect(Rect2(0.0, 252.0, 640.0, 10.0), Color("1e2745"))
	ci.draw_rect(Rect2(0.0, 266.0, 640.0, 6.0), Color("19203c"))
	# mid ridge with a small pagoda silhouette
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(0.0, 286.0), Vector2(84.0, 250.0), Vector2(160.0, 270.0), Vector2(240.0, 246.0),
		Vector2(320.0, 278.0), Vector2(420.0, 256.0), Vector2(510.0, 280.0), Vector2(590.0, 262.0),
		Vector2(640.0, 274.0), Vector2(640.0, 360.0), Vector2(0.0, 360.0),
	]), Color("0f1428"))
	_draw_pagoda(ci, Vector2(360.0, 274.0), 1.0, Color("0c1022"))
	# near ground
	ci.draw_rect(Rect2(0.0, 300.0, 640.0, 60.0), Color("080b15"))
	_draw_bamboo(ci, 596.0, 300.0, 5, Color("080b15"))


static func _draw_pagoda(ci: CanvasItem, base: Vector2, s: float, col: Color) -> void:
	# simple five-tier keep silhouette, base = bottom centre
	var y := base.y
	for tier in 4:
		var w := (46.0 - float(tier) * 9.0) * s
		var h := 13.0 * s
		ci.draw_rect(Rect2(base.x - w * 0.30, y - h, w * 0.60, h), col, true)
		# flared roof
		ci.draw_colored_polygon(PackedVector2Array([
			Vector2(base.x - w * 0.60, y - h), Vector2(base.x - w * 0.34, y - h - 5.0 * s),
			Vector2(base.x + w * 0.34, y - h - 5.0 * s), Vector2(base.x + w * 0.60, y - h),
		]), col)
		y -= h + 5.0 * s
	ci.draw_rect(Rect2(base.x - 1.0, y - 16.0 * s, 2.0, 16.0 * s), col, true)


static func _draw_bamboo(ci: CanvasItem, x: float, base_y: float, count: int, col: Color) -> void:
	for i in count:
		var bx := x - float(i) * 13.0 + _rand(i + 3, 5.1) * 8.0
		var h := 86.0 + _rand(i + 3, 6.3) * 60.0
		ci.draw_rect(Rect2(bx, base_y - h, 4.0, h), col, true)
		for k in int(h / 26.0):
			ci.draw_rect(Rect2(bx - 1.0, base_y - h + float(k) * 26.0 + 6.0, 6.0, 1.0), Color(1.0, 1.0, 1.0, 0.035), true)


static func _draw_bg_dojo(ci: CanvasItem, t: float) -> void:
	# back wall
	for i in 18:
		var k := float(i) / 17.0
		ci.draw_rect(Rect2(0.0, float(i) * 14.0, SCREEN.x, 15.0), Color("1c2440").lerp(Color("11172c"), k), true)
	# timber beams
	ci.draw_rect(Rect2(0.0, 0.0, SCREEN.x, 8.0), Color("0b0f1e"), true)
	ci.draw_rect(Rect2(0.0, 8.0, SCREEN.x, 2.0), Color("262f4e"), true)
	ci.draw_rect(Rect2(0.0, 244.0, SCREEN.x, 8.0), Color("0b0f1e"), true)
	# pillars
	for px in [116.0, 412.0, 616.0]:
		ci.draw_rect(Rect2(px, 0.0, 12.0, 252.0), Color("0b0f1e"), true)
		ci.draw_rect(Rect2(px, 0.0, 2.0, 252.0), Color("232c4b"), true)
	# shoji window (right)
	var wx := 444.0
	var wy := 40.0
	var ww := 156.0
	var wh := 196.0
	ci.draw_rect(Rect2(wx - 5.0, wy - 5.0, ww + 10.0, wh + 10.0), Color("0a0e1c"), true)
	var cols := 3
	var rows := 4
	var pw := (ww - float(cols - 1) * 4.0) / float(cols)
	var ph := (wh - float(rows - 1) * 4.0) / float(rows)
	for cx in cols:
		for ry in rows:
			var px := wx + float(cx) * (pw + 4.0)
			var py := wy + float(ry) * (ph + 4.0)
			var kk := 1.0 - float(ry) / float(rows - 1) * 0.45
			var paper := Color("1f2846").lerp(Color("374573"), kk * 0.9)
			ci.draw_rect(Rect2(px, py, pw, ph), paper, true)
			# paper fibre lines
			ci.draw_rect(Rect2(px, py + floorf(ph * 0.5), pw, 1.0), Color(0.08, 0.1, 0.2, 0.25), true)
	# moon disc glowing through the top-right shoji panel
	var mx := wx + 2.0 * (pw + 4.0) + pw * 0.5
	var my := wy + ph * 0.52
	var cell := Rect2(wx + 2.0 * (pw + 4.0), wy, pw, ph)
	pixel_circle(ci, Vector2(mx, my), 20.0, Color("50659c"), cell)
	pixel_circle(ci, Vector2(mx, my), 14.0, Color("7b90c6"), cell)
	# light shaft from the window onto the floor
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(wx, wy + wh), Vector2(wx + ww, wy + wh), Vector2(wx + ww - 44.0, 360.0), Vector2(wx - 132.0, 360.0),
	]), Color(CYAN.r, CYAN.g, CYAN.b, 0.035))
	# floor planks
	ci.draw_rect(Rect2(0.0, 252.0, SCREEN.x, 108.0), Color("1e1b2e"), true)
	for i in 5:
		var fy := 252.0 + float(i) * 20.0
		ci.draw_rect(Rect2(0.0, fy, SCREEN.x, 1.0), Color("121120"), true)
	for i in 12:
		var fx := float(i) * 56.0 + (28.0 if i % 2 == 0 else 0.0)
		var row := i % 4
		ci.draw_rect(Rect2(fx, 253.0 + float(row) * 20.0, 1.0, 19.0), Color(0.05, 0.05, 0.1, 0.55), true)
	ci.draw_rect(Rect2(0.0, 252.0, SCREEN.x, 2.0), Color("34305a"), true)
	# hanging scroll with two brushed characters
	var sr := Rect2(40.0, 58.0, 46.0, 150.0)
	ci.draw_rect(Rect2(sr.position.x - 5.0, sr.position.y - 6.0, sr.size.x + 10.0, 8.0), Color("3a3350"), true)
	ci.draw_rect(Rect2(sr.position.x - 5.0, sr.end.y - 2.0, sr.size.x + 10.0, 8.0), Color("3a3350"), true)
	ci.draw_rect(sr, Color("2a3354"), true)
	ci.draw_rect(sr, Color(GOLD.r, GOLD.g, GOLD.b, 0.35), false, 1.0)
	text_mid(ci, Rect2(sr.position.x, sr.position.y + 14.0, sr.size.x, 40.0), "刃", 34, Color(GOLD.r, GOLD.g, GOLD.b, 0.72))
	text_mid(ci, Rect2(sr.position.x, sr.position.y + 72.0, sr.size.x, 40.0), "響", 34, Color(GOLD.r, GOLD.g, GOLD.b, 0.72))
	draw_diamond(ci, Vector2(sr.position.x + 23.0, sr.position.y + 128.0), 4.0, Color(CRIMSON.r, CRIMSON.g, CRIMSON.b, 0.8), true)
	# warm lantern glow on the left (subtle breathing)
	var pulse := 0.05 + 0.02 * sin(t * 1.3)
	ci.draw_rect(Rect2(150.0, 150.0, 34.0, 44.0), Color(GOLD.r, GOLD.g, GOLD.b, pulse + 0.07), true)
	ci.draw_rect(Rect2(148.0, 146.0, 38.0, 4.0), Color("0b0f1e"), true)
	ci.draw_rect(Rect2(148.0, 194.0, 38.0, 4.0), Color("0b0f1e"), true)
	ci.draw_rect(Rect2(165.5, 112.0, 3.0, 34.0), Color("0b0f1e"), true)


static func _draw_bg_result(ci: CanvasItem, t: float, accent: Color) -> void:
	# dusk sky: ink above, smouldering crimson at the horizon
	for i in 26:
		var k := float(i) / 25.0
		var col := INK.lerp(Color("2a1a2e"), smoothstep(0.25, 0.62, k))
		col = col.lerp(Color("5a2a3a"), smoothstep(0.55, 0.86, k))
		ci.draw_rect(Rect2(0.0, float(i) * 10.0, SCREEN.x, 11.0), col, true)
	# high sun disc (upper right, glowing out from behind the stats panel)
	var sc := Vector2(548.0, 84.0)
	pixel_circle(ci, sc, 74.0, Color(accent.r, accent.g, accent.b, 0.07))
	pixel_circle(ci, sc, 63.0, Color(CRIMSON.r, CRIMSON.g, CRIMSON.b, 0.55))
	pixel_circle(ci, sc, 55.0, Color("e8584f"))
	pixel_circle(ci, Vector2(sc.x - 5.0, sc.y + 4.0), 55.0, Color("f08a5a"))
	# horizontal cloud bands cutting the disc
	var drift := sin(t * 0.06) * 14.0
	ci.draw_rect(Rect2(450.0 + drift, 74.0, 192.0, 7.0), Color("241726"))
	ci.draw_rect(Rect2(484.0 + drift, 86.0, 142.0, 5.0), Color("1d1424"))
	ci.draw_rect(Rect2(498.0 + drift, 106.0, 172.0, 6.0), Color("201424"))
	ci.draw_rect(Rect2(392.0 - drift * 0.5, 38.0, 132.0, 5.0), Color("1c1428"))
	# ink brush slashes across the sky
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(0.0, 196.0), Vector2(300.0, 60.0), Vector2(330.0, 70.0), Vector2(30.0, 208.0),
	]), Color(IVORY.r, IVORY.g, IVORY.b, 0.035))
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(180.0, 236.0), Vector2(640.0, 92.0), Vector2(640.0, 100.0), Vector2(200.0, 240.0),
	]), Color(CRIMSON.r, CRIMSON.g, CRIMSON.b, 0.06))
	# far mountains
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(0.0, 236.0), Vector2(76.0, 200.0), Vector2(150.0, 222.0), Vector2(236.0, 188.0),
		Vector2(310.0, 224.0), Vector2(402.0, 196.0), Vector2(486.0, 228.0), Vector2(566.0, 204.0),
		Vector2(640.0, 224.0), Vector2(640.0, 360.0), Vector2(0.0, 360.0),
	]), Color("241a2c"))
	# near ridge + ground
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(0.0, 276.0), Vector2(96.0, 248.0), Vector2(190.0, 272.0), Vector2(280.0, 250.0),
		Vector2(372.0, 280.0), Vector2(470.0, 256.0), Vector2(560.0, 282.0), Vector2(640.0, 264.0),
		Vector2(640.0, 360.0), Vector2(0.0, 360.0),
	]), Color("130f1e"))
	ci.draw_rect(Rect2(0.0, 300.0, SCREEN.x, 60.0), Color("080a13"), true)
	# lone blade stuck in the ground on the left horizon
	ci.draw_colored_polygon(PackedVector2Array([
		Vector2(64.0, 300.0), Vector2(70.0, 232.0), Vector2(74.0, 232.0), Vector2(72.0, 300.0),
	]), Color("0a0c16"))
	ci.draw_rect(Rect2(58.0, 226.0, 20.0, 4.0), Color("0a0c16"), true)
	ci.draw_rect(Rect2(67.0, 230.0, 4.0, 16.0), Color("0a0c16"), true)
