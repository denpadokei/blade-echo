class_name UpgradeScreen
extends Control
## UpgradeScreen — 「研鑽・型」.
##
## Left pane: 8 permanent upgrades (badge, name, level pips, description, cost,
## 「鍛える」 button). Right pane: 3 stance cards (emblem, name, description,
## stat line, 「装備」 button / 「装備中」 / unlock note). Everything refreshes
## immediately after a purchase or stance change.

var root: Node = null

# Layout (640x360)
# Row height leaves clear padding under the 12px description baseline (28.0)
# above the bottom border and still fits all 8 rows above the footer hints.
const ROW_X := 14.0
const ROW_W := 396.0
const ROW_H := 33.0
const ROW_Y := 55.0
const ROW_STEP := 34.0
const ROW_GAP := 1.0
const BUY_W := 68.0
const BUY_H := 24.0
const BUY_FONT := 13
const CARD_X := 418.0
const CARD_W := 208.0
const CARD_H := 86.0
const CARD_Y := 58.0
const CARD_STEP := 90.0
const CARD_GAP := 4.0
const EQUIP_W := 56.0
const EQUIP_H := 24.0
const EQUIP_FONT := 13
const BACK_W := 100.0
const BACK_H := 28.0

var _t: float = 0.0
var _bg: Texture2D = null
var _flash_id: String = ""
var _flash_until: float = -1.0
var _btn_back: Button = null
var _rows_box: VBoxContainer = null
var _cards_box: VBoxContainer = null
var _buy_btns: Dictionary = {}
var _row_sketches: Dictionary = {}
var _stance_btns: Dictionary = {}
var _stance_sketches: Dictionary = {}


func _ready() -> void:
	UiKit.setup_screen_root(self, "UpgradeScreen")
	_bg = UiKit.find_texture(["res://assets/bg/dojo_bg.png"])
	UiKit.arm_hover_focus()
	_build()
	_refresh()
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.18)
	# focus: first affordable upgrade, else first focusable control
	var first := _first_focusable()
	if first != null:
		first.call_deferred("grab_focus")
	set_process(true)


func _process(delta: float) -> void:
	_t += delta
	queue_redraw()
	if _flash_id != "" and _t < _flash_until:
		var sk: UiKit.Sketch = _row_sketches.get(_flash_id, null)
		if sk != null and is_instance_valid(sk):
			sk.queue_redraw()


# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------

func _build() -> void:
	_btn_back = UiKit.make_button("タイトルへ", Vector2(BACK_W, BACK_H), UiKit.GOLD, false, 15)
	_btn_back.name = "BtnTitle"
	_btn_back.position = Vector2(14.0, 5.0)
	add_child(_btn_back)
	_btn_back.pressed.connect(_go_title)

	# Left pane: upgrades (VBoxContainer; each row is a Control whose buy button
	# is anchored to the row's right edge) --------------------------------------
	var row_count: int = GameData.UPGRADE_ORDER.size()
	_rows_box = VBoxContainer.new()
	_rows_box.name = "UpgradeList"
	_rows_box.position = Vector2(ROW_X, ROW_Y)
	_rows_box.size = Vector2(ROW_W, float(row_count) * ROW_H + float(maxi(0, row_count - 1)) * ROW_GAP)
	_rows_box.add_theme_constant_override("separation", int(ROW_GAP))
	add_child(_rows_box)
	for i in row_count:
		var id := str(GameData.UPGRADE_ORDER[i])
		var row := Control.new()
		row.name = "Row_" + id
		row.custom_minimum_size = Vector2(ROW_W, ROW_H)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_rows_box.add_child(row)
		var sk := UiKit.add_sketch(row, Rect2(0.0, 0.0, ROW_W, ROW_H), _paint_upgrade_row.bind(id))
		_row_sketches[id] = sk
		var b := UiKit.make_button("鍛える", Vector2(BUY_W, BUY_H), UiKit.GOLD, false, BUY_FONT, "")
		b.name = "Buy_" + id
		_anchor_right_center(b, BUY_W, BUY_H, 4.0)
		row.add_child(b)
		b.pressed.connect(_on_buy.bind(id))
		_buy_btns[id] = b

	# Right pane: stances (VBoxContainer; each card is a Control whose equip
	# button is anchored to the card's bottom-right corner) --------------------
	var card_count: int = GameData.STANCE_ORDER.size()
	_cards_box = VBoxContainer.new()
	_cards_box.name = "StanceList"
	_cards_box.position = Vector2(CARD_X, CARD_Y)
	_cards_box.size = Vector2(CARD_W, float(card_count) * CARD_H + float(maxi(0, card_count - 1)) * CARD_GAP)
	_cards_box.add_theme_constant_override("separation", int(CARD_GAP))
	add_child(_cards_box)
	for i in card_count:
		var id := str(GameData.STANCE_ORDER[i])
		var st: Dictionary = GameData.STANCES[id]
		var col: Color = st.get("color", UiKit.GOLD)
		var card := Control.new()
		card.name = "Stance_" + id
		card.custom_minimum_size = Vector2(CARD_W, CARD_H)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_cards_box.add_child(card)
		var sk := UiKit.add_sketch(card, Rect2(0.0, 0.0, CARD_W, CARD_H), _paint_stance_card.bind(id))
		_stance_sketches[id] = sk
		var b := UiKit.make_button("装備", Vector2(EQUIP_W, EQUIP_H), col, false, EQUIP_FONT, "")
		b.name = "Equip_" + id
		_anchor_bottom_right(b, EQUIP_W, EQUIP_H, 8.0, 2.0)
		card.add_child(b)
		b.pressed.connect(_on_equip.bind(id))
		_stance_btns[id] = b


## Anchors `c` to the right edge of its parent, vertically centred, `margin_r`
## pixels from the edge. `c` keeps its size on any parent width.
static func _anchor_right_center(c: Control, w: float, h: float, margin_r: float) -> void:
	c.anchor_left = 1.0
	c.anchor_right = 1.0
	c.anchor_top = 0.5
	c.anchor_bottom = 0.5
	c.offset_left = -(margin_r + w)
	c.offset_right = -margin_r
	c.offset_top = -h * 0.5
	c.offset_bottom = h * 0.5
	c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	c.grow_vertical = Control.GROW_DIRECTION_BOTH


## Anchors `c` to the bottom-right corner of its parent with the given margins.
static func _anchor_bottom_right(c: Control, w: float, h: float, margin_r: float, margin_b: float) -> void:
	c.anchor_left = 1.0
	c.anchor_right = 1.0
	c.anchor_top = 1.0
	c.anchor_bottom = 1.0
	c.offset_left = -(margin_r + w)
	c.offset_right = -margin_r
	c.offset_top = -(margin_b + h)
	c.offset_bottom = -margin_b
	c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	c.grow_vertical = Control.GROW_DIRECTION_BEGIN


# ---------------------------------------------------------------------------
# Refresh
# ---------------------------------------------------------------------------

func _refresh() -> void:
	var souls: int = Game.get_souls()
	for id_v in GameData.UPGRADE_ORDER:
		var id := str(id_v)
		var cost: int = Game.upgrade_cost(id)
		var can: bool = cost >= 0 and cost <= souls
		UiKit.set_enabled(_buy_btns[id], can)
		(_row_sketches[id] as UiKit.Sketch).queue_redraw()
	var equipped := str(Game.selected_stance().get("id", "shippu"))
	for id_v in GameData.STANCE_ORDER:
		var sid := str(id_v)
		var show_btn: bool = Game.is_stance_unlocked(sid) and sid != equipped
		var b: Button = _stance_btns[sid]
		UiKit.set_enabled(b, show_btn)
		b.visible = show_btn
		(_stance_sketches[sid] as UiKit.Sketch).queue_redraw()
	queue_redraw()


func _first_focusable() -> Control:
	for id_v in GameData.UPGRADE_ORDER:
		var b: Button = _buy_btns[str(id_v)]
		if not b.disabled:
			return b
	for id_v in GameData.STANCE_ORDER:
		var b: Button = _stance_btns[str(id_v)]
		if b.visible and not b.disabled:
			return b
	return _btn_back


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


func _on_buy(id: String) -> void:
	if not Game.buy_upgrade(id):
		UiKit.sfx("sfx_error")
		return
	UiKit.sfx("sfx_buy")
	_flash_id = id
	_flash_until = _t + 0.3
	var was_focused: bool = (_buy_btns[id] as Button).has_focus()
	_refresh()
	if was_focused and (_buy_btns[id] as Button).disabled:
		_focus_next_buy(id)


func _focus_next_buy(after_id: String) -> void:
	var order: Array = GameData.UPGRADE_ORDER
	var start := order.find(after_id)
	for step in order.size():
		var id := str(order[(start + 1 + step) % order.size()])
		var b: Button = _buy_btns[id]
		if not b.disabled:
			b.grab_focus()
			return
	for id_v in GameData.STANCE_ORDER:
		var sb: Button = _stance_btns[str(id_v)]
		if sb.visible and not sb.disabled:
			sb.grab_focus()
			return
	_btn_back.grab_focus()


func _on_equip(id: String) -> void:
	if not Game.select_stance(id):
		UiKit.sfx("sfx_error")
		return
	UiKit.sfx("sfx_stance")
	_refresh()
	# the pressed button is hidden now; move focus somewhere useful
	for id_v in GameData.STANCE_ORDER:
		var sb: Button = _stance_btns[str(id_v)]
		if sb.visible and not sb.disabled:
			sb.grab_focus()
			return
	for id_v in GameData.UPGRADE_ORDER:
		var b: Button = _buy_btns[str(id_v)]
		if not b.disabled:
			b.grab_focus()
			return
	_btn_back.grab_focus()


# ---------------------------------------------------------------------------
# Painting
# ---------------------------------------------------------------------------

func _draw() -> void:
	UiKit.draw_backdrop(self, _bg, "dojo", _t, UiKit.GOLD, 0.64, "motes", 22)
	# header
	UiKit.draw_heading(self, 118.0, 28.0, "研鑽・型", "", 20, UiKit.IVORY)
	var souls_w := UiKit.draw_souls(self, 620.0, 27.0, Game.get_souls(), 16)
	UiKit.draw_stance_chip(self, 622.0 - souls_w - 4.0, 27.0, Game.selected_stance(), 12)
	# section headers on a dark strip so they read over any backdrop artwork
	draw_rect(Rect2(14.0, 35.0, 612.0, 20.0), Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.6), true)
	UiKit.draw_section(self, 18.0, 50.0, "研鑽", ROW_X + ROW_W, UiKit.GOLD, 16)
	UiKit.draw_section(self, CARD_X + 4.0, 50.0, "型", CARD_X + CARD_W - 2.0, UiKit.GOLD, 16)
	# bottom hints
	UiKit.draw_hints(self, "強化は即時反映・セーブされます", "↑↓ 選択　Enter 決定　Esc 戻る", 349.0, 18.0, 622.0, 11)


func _paint_upgrade_row(canvas: Control, id: String) -> void:
	var info: Dictionary = GameData.UPGRADES[id]
	var lvl: int = Game.upgrade_level(id)
	var maxl: int = int(info.get("max_level", 5))
	var cost: int = Game.upgrade_cost(id)
	var souls: int = Game.get_souls()
	var maxed := cost < 0
	var affordable := (not maxed) and cost <= souls
	var w := canvas.size.x
	var h := canvas.size.y

	# face
	canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.96), true)
	canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), UiKit.BORDER, false, 1.0)
	if maxed:
		canvas.draw_rect(Rect2(1.0, 1.0, w - 2.0, h - 2.0), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.055), true)
		canvas.draw_rect(Rect2(0.0, 0.0, 3.0, h), UiKit.GOLD, true)
	elif affordable:
		canvas.draw_rect(Rect2(0.0, 0.0, 3.0, h), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.55), true)
	# purchase flash
	if _flash_id == id and _t < _flash_until:
		var fa := clampf((_flash_until - _t) / 0.3, 0.0, 1.0)
		canvas.draw_rect(Rect2(0.0, 0.0, w, h), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.34 * fa), true)

	# kanji badge (24x24, vertically centred in the row)
	canvas.draw_rect(Rect2(5.0, 4.0, 24.0, 24.0), UiKit.INK, true)
	canvas.draw_rect(Rect2(5.5, 4.5, 23.0, 23.0), UiKit.GOLD if maxed else UiKit.GOLD.darkened(0.35), false, 1.0)
	UiKit.text_mid(canvas, Rect2(5.0, 4.0, 24.0, 24.0), UiKit.badge_char(info), 16, UiKit.IVORY if maxed else UiKit.GOLD)

	# name + level pips
	var nm := str(info.get("name", ""))
	UiKit.text(canvas, Vector2(36.0, 16.5), nm, 16, UiKit.IVORY)
	var px := 36.0 + maxf(48.0, UiKit.text_w(nm, 16)) + 8.0
	var pip_col := UiKit.GOLD if not maxed else UiKit.GOLD.lightened(0.25)
	for k in maxl:
		var pr := Rect2(px + float(k) * 8.5, 8.0, 6.0, 6.0)
		if k < lvl:
			canvas.draw_rect(pr, pip_col, true)
		else:
			canvas.draw_rect(pr, Color(UiKit.DEEP.r, UiKit.DEEP.g, UiKit.DEEP.b, 0.95), true)
			canvas.draw_rect(Rect2(pr.position.x + 0.5, pr.position.y + 0.5, 5.0, 5.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.95), false, 1.0)
	UiKit.text(canvas, Vector2(px + float(maxl) * 8.5 + 3.0, 15.5), "%d/%d" % [lvl, maxl], 11, UiKit.MUTED)

	# description (12px glyphs sit ~18..28.5; the bottom border starts at y = 32)
	UiKit.text(canvas, Vector2(36.0, 28.0), str(info.get("desc", "")), 12, UiKit.MUTED if not maxed else UiKit.MUTED.lerp(UiKit.GOLD, 0.3))

	# cost (right aligned before the buy button)
	var cost_right := w - 4.0 - BUY_W - 8.0
	if maxed:
		UiKit.text(canvas, Vector2(0.0, 21.0), "極", 14, UiKit.GOLD, HORIZONTAL_ALIGNMENT_RIGHT, cost_right)
	else:
		var ccol := UiKit.GOLD if affordable else UiKit.MUTED.darkened(0.22)
		var cs := str(cost)
		var cw := UiKit.text_w(cs, 14)
		var cx := cost_right - cw
		UiKit.text(canvas, Vector2(cx, 21.0), cs, 14, ccol)
		UiKit.draw_diamond(canvas, Vector2(cx - 8.0, 16.5), 3.0, ccol, true)


func _fmt_mult(v: float) -> String:
	var t := v * 100.0
	if absf(t - roundf(t / 10.0) * 10.0) < 0.01:
		return "%.1f" % v
	return "%.2f" % v


func _paint_stance_card(canvas: Control, id: String) -> void:
	var st: Dictionary = GameData.STANCES[id]
	var scol: Color = st.get("color", UiKit.GOLD)
	var unlocked: bool = Game.is_stance_unlocked(id)
	var equipped: bool = str(Game.selected_stance().get("id", "")) == id
	var w := canvas.size.x
	var h := canvas.size.y

	# face
	var bg := Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.96)
	if equipped:
		bg = UiKit.PANEL_LIGHT.lerp(scol, 0.08)
	canvas.draw_rect(Rect2(0.0, 0.0, w, h), bg, true)
	if equipped:
		canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), Color(scol.r, scol.g, scol.b, 0.9), false, 2.0)
	else:
		canvas.draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), UiKit.BORDER, false, 1.0)
	canvas.draw_rect(Rect2(0.0, 0.0, 4.0, h), scol if unlocked else UiKit.BORDER, true)

	# emblem box
	var emblem := UiKit.stance_emblem(st)
	var ecol := scol if unlocked else UiKit.MUTED.darkened(0.2)
	canvas.draw_rect(Rect2(9.0, 4.0, 28.0, 28.0), Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.92), true)
	canvas.draw_rect(Rect2(9.5, 4.5, 27.0, 27.0), ecol, false, 1.0)
	UiKit.text_mid(canvas, Rect2(9.0, 4.0, 28.0, 28.0), emblem, 20 if emblem.length() <= 1 else 15, ecol)

	# name
	UiKit.text(canvas, Vector2(45.0, 23.5), str(st.get("name", "")), 16, UiKit.IVORY if unlocked else UiKit.MUTED)

	# state (top right)
	if equipped:
		var sw := UiKit.text_w("装備中", 11)
		UiKit.draw_diamond(canvas, Vector2(w - 8.0 - sw - 8.0, 18.0), 3.5, UiKit.SUCCESS, true)
		UiKit.text(canvas, Vector2(0.0, 22.0), "装備中", 11, UiKit.SUCCESS, HORIZONTAL_ALIGNMENT_RIGHT, w - 8.0)
	elif not unlocked:
		# Locked state is informational, not an action: use the neutral muted
		# palette (6.3:1 on PANEL) with a small lock mark instead of action gold.
		var uc := int(st.get("unlock_chapter", -1))
		var note := UiKit.unlock_note(uc)
		var nw := UiKit.text_w(note, 11)
		var note_x := w - 8.0 - nw
		UiKit.draw_diamond(canvas, Vector2(note_x - 8.0, 18.0), 3.0, UiKit.MUTED, false, 1.5)
		UiKit.text(canvas, Vector2(0.0, 22.0), note, 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, w - 8.0)

	# description (2 lines)
	var dlines := UiKit.wrap_text(str(st.get("desc", "")), 12, w - 16.0)
	var dy := 46.0
	for k in mini(dlines.size(), 2):
		UiKit.text(canvas, Vector2(8.0, dy), dlines[k], 12, UiKit.MUTED if unlocked else UiKit.MUTED.darkened(0.1))
		dy += 14.0

	# stat line
	var stats := "攻%s 速%s パリィ%s" % [
		_fmt_mult(float(st.get("damage_mult", 1.0))),
		_fmt_mult(float(st.get("speed_mult", 1.0))),
		"%.2f" % float(st.get("parry_window", 0.16)),
	]
	UiKit.text(canvas, Vector2(8.0, 78.5), stats, 12, UiKit.IVORY.lerp(UiKit.MUTED, 0.25) if unlocked else UiKit.MUTED.darkened(0.1))
