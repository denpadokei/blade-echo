class_name ResultScreen
extends Control
## ResultScreen — 勝利 / 無念 / 百鬼夜行 終了.
##
## `result` (enriched by Game) and `root` are assigned before add_child.
## Left column: headline, chapter/stage, rank seal (stamped in on victory),
## souls earned (count-up) and 初踏破 / 自己ベスト / 無傷 badges.
## Right column: stats panel + unlock / achievement / ending panel.
## Bottom bar: outcome-specific buttons; the primary one grabs focus.

var root: Node = null
var result: Dictionary = {}

const ENDING_TEXT: Array = [
	"羅刹は斃れ、暁の光が五つの領を照らす。",
	"長き夜は明け、刃に宿った響きは静かな風へと溶けていく。",
	"朔の旅はここに終わる。だが、修羅の道はなお続く。",
]
const COL_L := 22.0
const COL_L_W := 210.0
const COL_R := 244.0
const COL_R_W := 374.0
const LEFT_CX := 127.0
const STATS_RECT := Rect2(244.0, 26.0, 374.0, 116.0)
const NOTICE_RECT := Rect2(244.0, 150.0, 374.0, 158.0)
## Notice list metrics (title-only row height, dense grid pitch, description line pitch).
const NOTICE_ROW_H := 19.0
const NOTICE_ROW_DENSE_H := 17.0
const NOTICE_LINE_STEP := 13.0
const BTN_Y := 317.0
const BTN_H := 30.0
const BTN_ROW_W := 374.0
const BTN_GAP := 8
## Short arming delay so a held/pressed key from gameplay never restarts by accident.
const RESTART_ARM_TIME := 0.12

var _t: float = 0.0
var _bg: Texture2D = null
var _accent: Color = UiKit.GOLD
var _parsed: bool = false
var _btn_row: HBoxContainer = null

# parsed result
var _mode: String = "story"
var _outcome: String = "victory"
var _chapter: int = 0
var _stage_index: int = 0
var _difficulty: int = 0
var _rank: String = "-"
var _ended_story: bool = false
var _wave: int = 0
var _stance: Dictionary = {}
var _headline: String = "勝利"
var _headline_color: Color = UiKit.IVORY
var _headline_shadow: Color = UiKit.CRIMSON
var _sub1: String = ""
var _sub1_color: Color = UiKit.GOLD
var _sub2: String = ""
var _show_seal: bool = false
var _show_badge_seal: bool = false
var _souls_earned: int = 0
var _badges: Array = []
var _notices: Array = []
var _ending_lines: PackedStringArray = PackedStringArray()
var _left_rows: Array = []
var _right_rows: Array = []
var _buttons: Array[Button] = []

var _seal_t: float = 0.0
var _souls_shown: float = 0.0


func _ready() -> void:
	UiKit.setup_screen_root(self, "ResultScreen")
	_bg = UiKit.find_texture(["res://assets/bg/result_bg.png", "res://assets/bg/title_bg.png"])
	UiKit.arm_hover_focus()
	_parse_result()
	_build_buttons()
	_play_sounds()
	_animate()
	set_process(true)
	if not _buttons.is_empty():
		_buttons[0].call_deferred("grab_focus")


func _process(delta: float) -> void:
	_t += delta
	queue_redraw()


# ---------------------------------------------------------------------------
# Result parsing
# ---------------------------------------------------------------------------

func _find_achievement(id: String) -> Dictionary:
	for a in GameData.ACHIEVEMENTS:
		if str(a.get("id", "")) == id:
			return a
	return {"id": id, "name": id, "desc": "", "hidden": false}


func _parse_result() -> void:
	var r: Dictionary = result if result != null else {}
	_mode = str(r.get("mode", "story"))
	_outcome = str(r.get("outcome", "victory"))
	_chapter = clampi(int(r.get("chapter", 0)), 0, 4)
	_stage_index = clampi(int(r.get("stage_index", 0)), 0, 4)
	_difficulty = clampi(int(r.get("difficulty", 0)), 0, 1)
	_rank = str(r.get("rank", "-"))
	_ended_story = bool(r.get("ended_story", false))
	_wave = maxi(0, int(r.get("wave", 0)))
	_souls_earned = maxi(0, int(r.get("souls_earned", 0)))
	var stance_id := str(r.get("stance_id", "shippu"))
	_stance = GameData.STANCES.get(stance_id, GameData.STANCES.get("shippu", {}))
	if Game.selected_stance().get("id", "") == stance_id:
		_stance = Game.selected_stance()

	var ch: Dictionary = GameData.chapter(_chapter)
	var ch_accent: Color = ch.get("accent", UiKit.GOLD)
	var st: Dictionary = GameData.stage(_chapter, _stage_index)
	var is_victory: bool = _outcome == "victory" and _mode != "endless"
	var is_defeat: bool = _outcome == "defeat" or _outcome == "abandon"

	# --- headline, sub lines, seal ------------------------------------------
	if _mode == "endless":
		_headline = "百鬼夜行 終了"
		_headline_color = UiKit.GOLD
		_headline_shadow = UiKit.CRIMSON.darkened(0.15)
		_sub1 = "百鬼夜行"
		_sub1_color = UiKit.GOLD
		_sub2 = "果てなき夜の記録"
		_accent = UiKit.GOLD
		if bool(r.get("new_best", false)):
			_badges.append(["自己ベスト", UiKit.GOLD, UiKit.GOLD])
	elif _mode == "training":
		_headline = "修行終了"
		_headline_color = UiKit.IVORY
		_headline_shadow = UiKit.INK.lightened(0.12)
		_sub1 = "修練場"
		_sub1_color = UiKit.CYAN
		_sub2 = ""
		_accent = UiKit.CYAN
	elif is_victory:
		_headline = "勝利"
		_headline_color = UiKit.IVORY
		_headline_shadow = UiKit.CRIMSON
		_sub1 = str(ch.get("title", ""))
		_sub1_color = ch_accent
		_sub2 = str(st.get("name", ""))
		_show_seal = _rank != "-" and _rank != ""
		_show_badge_seal = _stage_index == 4
		_accent = UiKit.rank_color(_rank) if _show_seal else UiKit.GOLD
		# badges
		if bool(r.get("first_clear", false)):
			_badges.append(["初踏破", UiKit.CRIMSON, UiKit.IVORY])
		elif bool(r.get("new_best", false)):
			_badges.append(["自己ベスト", UiKit.GOLD, UiKit.GOLD])
		if bool(r.get("no_hit", false)):
			_badges.append(["無傷", UiKit.CYAN, UiKit.CYAN])
	else:
		_headline = "撤退" if _outcome == "abandon" else "無念"
		_headline_color = Color("d2a6ad")
		_headline_shadow = UiKit.CRIMSON.darkened(0.55)
		_sub1 = str(ch.get("title", ""))
		_sub1_color = ch_accent.lerp(UiKit.MUTED, 0.35)
		_sub2 = str(st.get("name", ""))
		_accent = UiKit.CRIMSON

	# --- notices (unlocked labels + achievements) ---------------------------
	for u in r.get("unlocked", []):
		_notices.append({"kind": "unlock", "title": str(u), "desc": ""})
	for aid in r.get("achievements", []):
		var a := _find_achievement(str(aid))
		_notices.append({"kind": "achievement", "title": str(a.get("name", str(aid))), "desc": str(a.get("desc", ""))})

	# --- ending text --------------------------------------------------------
	if _ended_story:
		for sentence in ENDING_TEXT:
			for ln in UiKit.wrap_text(str(sentence), 12, COL_R_W - 28.0):
				_ending_lines.append(ln)

	# --- stats rows ---------------------------------------------------------
	var kills := int(r.get("kills", 0))
	var max_combo := int(r.get("max_combo", 0))
	var parries := int(r.get("parries", 0))
	var dodges := int(r.get("perfect_dodges", 0))
	var dmg := float(r.get("damage_taken", 0.0))
	var time_s := float(r.get("time", 0.0))
	var no_hit: bool = bool(r.get("no_hit", false))
	var stance_col: Color = _stance.get("color", UiKit.GOLD)
	var stance_name := str(_stance.get("name", ""))
	var dmg_col := UiKit.CYAN if no_hit else UiKit.IVORY
	var stance_row := ["型", stance_name, stance_col]
	if _mode == "endless":
		_left_rows = [
			["到達波", "第%d波" % _wave, UiKit.GOLD],
			["討伐数", UiKit.fmt_int(kills), UiKit.IVORY],
			["最大コンボ", UiKit.fmt_int(max_combo), UiKit.IVORY],
			["パリィ", UiKit.fmt_int(parries), UiKit.IVORY],
		]
		_right_rows = [
			["完璧な回避", UiKit.fmt_int(dodges), UiKit.IVORY],
			["被ダメージ", str(roundi(dmg)), dmg_col],
			["時間", Game.format_time(time_s), UiKit.IVORY],
			stance_row,
		]
	else:
		var diff_row := ["難易度", "修羅" if _difficulty == 1 else "常", UiKit.DANGER_TEXT if _difficulty == 1 else UiKit.IVORY]
		_left_rows = [
			["討伐数", UiKit.fmt_int(kills), UiKit.IVORY],
			["最大コンボ", UiKit.fmt_int(max_combo), UiKit.IVORY],
			["パリィ", UiKit.fmt_int(parries), UiKit.IVORY],
			["完璧な回避", UiKit.fmt_int(dodges), UiKit.IVORY],
		]
		_right_rows = [
			["被ダメージ", str(roundi(dmg)), dmg_col],
			["時間", Game.format_time(time_s), UiKit.IVORY],
			diff_row,
			stance_row,
		]
	_parsed = true


# ---------------------------------------------------------------------------
# Buttons & sounds
# ---------------------------------------------------------------------------

func _call_root(method: String, args: Array = []) -> void:
	if root != null and root.has_method(method):
		root.callv(method, args)


func _build_buttons() -> void:
	# [label, method, primary, width]
	var defs: Array = []
	if _mode == "training" or _outcome == "abandon":
		defs = [["タイトルへ", "show_title", true, 130.0]]
	elif _mode == "endless":
		defs = [
			["再挑戦", "retry_stage", true, 130.0],
			["章選択へ", "show_story_select", false, 112.0],
			["タイトルへ", "show_title", false, 112.0],
		]
	elif _outcome == "victory":
		if _ended_story:
			defs = [
				["章選択へ", "show_story_select", true, 130.0],
				["再挑戦", "retry_stage", false, 112.0],
				["タイトルへ", "show_title", false, 112.0],
			]
		else:
			defs = [
				["次の舞台へ", "next_stage", true, 140.0],
				["再挑戦", "retry_stage", false, 100.0],
				["章選択へ", "show_story_select", false, 112.0],
			]
	else:
		defs = [
			["再挑戦", "retry_stage", true, 130.0],
			["章選択へ", "show_story_select", false, 112.0],
			["タイトルへ", "show_title", false, 112.0],
		]
	# Bottom button row: HBoxContainer anchored at the bottom of the right column.
	_btn_row = HBoxContainer.new()
	_btn_row.name = "ResultButtons"
	_btn_row.position = Vector2(COL_R, BTN_Y)
	_btn_row.size = Vector2(BTN_ROW_W, BTN_H)
	_btn_row.add_theme_constant_override("separation", BTN_GAP)
	add_child(_btn_row)
	for d in defs:
		var b := UiKit.make_button(str(d[0]), Vector2(float(d[3]), BTN_H), UiKit.GOLD, bool(d[2]), UiKit.FONT_MENU_BUTTON)
		b.name = "Btn_" + str(d[1])
		b.custom_minimum_size = Vector2(float(d[3]), BTN_H)
		if defs.size() > 1:
			# share the 374px row between the buttons (a lone button keeps its own width)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_btn_row.add_child(b)
		b.pressed.connect(_on_button.bind(str(d[1])))
		_buttons.append(b)
	# left/right focus chain along the row
	for i in _buttons.size():
		var b: Button = _buttons[i]
		var prev: Button = _buttons[maxi(0, i - 1)]
		var next: Button = _buttons[mini(_buttons.size() - 1, i + 1)]
		b.focus_neighbor_left = b.get_path_to(prev)
		b.focus_neighbor_right = b.get_path_to(next)


func _on_button(method: String) -> void:
	_call_root(method)


## `restart` (R / joypad Back) acts as 再挑戦 on non-training, non-abandon
## results. Ignored before the result is parsed/armed, while the key repeats,
## or while a button press animation is in progress (held press or its
## press/release scale tween).
func _can_restart_action() -> bool:
	if not _parsed or result == null or result.is_empty():
		return false
	if _mode == "training" or _outcome == "abandon":
		return false
	if _t < RESTART_ARM_TIME:
		return false
	if _buttons.is_empty() or not is_inside_tree():
		return false
	# a button press / click in progress (anywhere on the row) blocks the shortcut
	for b in _buttons:
		if b == null or not is_instance_valid(b):
			continue
		var btn: BaseButton = b
		if btn.is_pressed():
			return false
		if btn.has_meta("_ui_feel_tw"):
			var tw = btn.get_meta("_ui_feel_tw")
			if tw is Tween and (tw as Tween).is_valid() and (tw as Tween).is_running():
				return false
	var vp := get_viewport()
	if vp != null:
		var fo := vp.gui_get_focus_owner()
		if fo is BaseButton and (fo as BaseButton).is_pressed():
			return false
	return true


func _play_sounds() -> void:
	if _outcome == "victory" and _mode != "endless":
		UiKit.sfx("sfx_victory")
	elif _outcome == "defeat" or _outcome == "abandon":
		UiKit.sfx("sfx_defeat")
	if not _notices.is_empty():
		# let the victory / defeat sting breathe before the achievement chime
		var tw := create_tween()
		tw.tween_interval(0.55)
		tw.tween_callback(func() -> void: UiKit.sfx("sfx_achievement"))


func _animate() -> void:
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.2)
	# V2 §7.3: under reduce_motion the seal pops in already stamped (scale 1.0,
	# no ring) and the souls counter shows the final total immediately.
	var calm: bool = UiKit.reduce_motion()
	if _show_seal:
		if calm:
			_seal_t = 1.0
		else:
			_seal_t = 0.0
			var tw2 := create_tween()
			tw2.tween_method(_set_seal_t, 0.0, 1.0, 0.24).set_delay(0.14).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	else:
		_seal_t = 1.0
	if _souls_earned > 0:
		if calm:
			_souls_shown = float(_souls_earned)
		else:
			_souls_shown = 0.0
			var tw3 := create_tween()
			tw3.tween_method(_set_souls_shown, 0.0, float(_souls_earned), 0.5).set_delay(0.3).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	else:
		_souls_shown = 0.0


func _set_seal_t(v: float) -> void:
	_seal_t = v


func _set_souls_shown(v: float) -> void:
	_souls_shown = v


func _unhandled_input(event: InputEvent) -> void:
	if event == null:
		return
	if event.is_action_pressed("restart") and not event.is_echo():
		# Key repeat never re-triggers; only the initial press is considered.
		if _can_restart_action():
			get_viewport().set_input_as_handled()
			UiKit.sfx("sfx_confirm")
			_call_root("retry_stage")
		return
	if event.is_action_pressed("ui_cancel") and not event.is_echo():
		get_viewport().set_input_as_handled()
		UiKit.sfx("sfx_back")
		# story → 章選択へ, everything else (endless / training) → タイトルへ
		if _mode == "story":
			_call_root("show_story_select")
		else:
			_call_root("show_title")


# ---------------------------------------------------------------------------
# Painting
# ---------------------------------------------------------------------------

func _draw() -> void:
	UiKit.draw_backdrop(self, _bg, "result", _t, _accent, 0.66, "embers", 24)
	# left column ink wash so the headline always reads over the artwork
	for i in 16:
		var a := 0.22 + 0.42 * (1.0 - float(i) / 16.0)
		draw_rect(Rect2(0.0, float(i) * 21.0, 240.0, 22.0), Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, a), true)
	_draw_left_column()
	_draw_stats_panel()
	_draw_notice_panel()


# ── Left column ─────────────────────────────────────────────────────────────

func _headline_size(text: String) -> int:
	if text.length() <= 2:
		return 44
	if text.length() <= 4:
		return 34
	return 28


func _draw_left_column() -> void:
	var f := UiKit.font()
	var hsize := _headline_size(_headline)
	var base_y := 64.0
	var x := 24.0
	# headline with echo shadow
	draw_string(f, Vector2(x + 3.0, base_y + 3.0), _headline, HORIZONTAL_ALIGNMENT_LEFT, -1.0, hsize, _headline_shadow)
	draw_string(f, Vector2(x + 1.0, base_y + 1.0), _headline, HORIZONTAL_ALIGNMENT_LEFT, -1.0, hsize, Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.85))
	draw_string(f, Vector2(x, base_y), _headline, HORIZONTAL_ALIGNMENT_LEFT, -1.0, hsize, _headline_color)
	var hw := UiKit.text_w(_headline, hsize)
	# 「踏破」 seal for boss / chapter clears
	if _show_badge_seal:
		UiKit.draw_seal(self, Rect2(x + hw + 10.0, base_y - float(hsize) * 0.82, 42.0, 22.0), "踏破", UiKit.CRIMSON, UiKit.IVORY, 12)
	# chapter / stage lines
	UiKit.text(self, Vector2(x + 1.0, 84.0), _sub1, 12, _sub1_color)
	if _sub2 != "":
		UiKit.text(self, Vector2(x + 1.0, 104.0), _sub2, 16, UiKit.IVORY)
		var sw := UiKit.text_w(_sub2, 16)
		if _difficulty == 1 and _mode == "story":
			UiKit.draw_tag(self, Vector2(x + 8.0 + sw, 89.0), "修羅", UiKit.DANGER_TEXT, 11, 16.0)

	if _show_seal:
		_draw_rank_seal(Vector2(LEFT_CX, 152.0))
	elif _mode == "endless":
		_draw_endless_block()
	elif _mode == "training" or _outcome == "abandon":
		UiKit.text(self, Vector2(COL_L, 168.0), "お疲れさまでした。", 13, UiKit.MUTED, HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)
	else:
		_draw_defeat_block()

	# souls earned (count-up) — hidden when nothing was earned (defeat)
	# Clear gap after the rank block / endless record line above (baseline 222),
	# then the value at 252 and badges at 268 so nothing is crowded.
	if _souls_earned > 0:
		UiKit.draw_diamond(self, Vector2(LEFT_CX - 32.0, 218.0), 3.0, UiKit.GOLD, true)
		UiKit.text(self, Vector2(COL_L, 222.0), "獲得魂", 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)
		var shown := int(roundf(_souls_shown))
		var s := "+" + UiKit.fmt_int(shown) + " 魂"
		UiKit.text_shadow(self, Vector2(COL_L, 252.0), s, 26, UiKit.GOLD, Color(0.0, 0.0, 0.0, 0.6), Vector2(2.0, 2.0), HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)

	# badges
	if not _badges.is_empty():
		_draw_badges(268.0)


func _draw_defeat_block() -> void:
	var lines: Array = [
		["刃は折れど、志は消えず。", 14, UiKit.IVORY],
		["息を整え、再び刃を握れ。", 14, UiKit.IVORY],
		["挑戦は何度でも許される。", 12, UiKit.MUTED],
	]
	var y := 152.0
	for ln in lines:
		UiKit.text(self, Vector2(COL_L, y), str(ln[0]), int(ln[1]), ln[2], HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)
		y += 24.0 if int(ln[1]) >= 14 else 21.0
	# small broken-blade mark
	UiKit.draw_rule(self, LEFT_CX - 46.0, LEFT_CX + 46.0, 124.0, UiKit.MUTED, false, 0.45)
	UiKit.draw_diamond(self, Vector2(LEFT_CX, 124.0), 4.0, UiKit.CRIMSON.darkened(0.2), true)


func _draw_endless_block() -> void:
	UiKit.text(self, Vector2(COL_L, 128.0), "到達", 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)
	var big := "第%d波" % _wave
	UiKit.text_shadow(self, Vector2(COL_L, 172.0), big, 36, UiKit.GOLD, Color(0.0, 0.0, 0.0, 0.6), Vector2(2.0, 2.0), HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)
	var best := maxi(_wave, int(Game.save_data.get("endless_best_wave", _wave)))
	var note := "最高記録　第%d波" % best
	UiKit.draw_rule(self, LEFT_CX - 50.0, LEFT_CX + 50.0, 185.0, UiKit.GOLD, true, 0.45)
	UiKit.text(self, Vector2(COL_L, 197.0), note, 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_CENTER, COL_L_W)


func _draw_badges(y: float) -> void:
	# measure
	var h := 18.0
	var gap := 6.0
	var total := 0.0
	for b in _badges:
		total += UiKit.text_w(str(b[0]), 11) + 16.0
	total += gap * float(maxi(0, _badges.size() - 1))
	var x := LEFT_CX - total * 0.5
	for b in _badges:
		var label := str(b[0])
		var col: Color = b[1]
		var fg: Color = b[2]
		var w := UiKit.text_w(label, 11) + 16.0
		var r := Rect2(roundf(x), y, w, h)
		draw_rect(r, Color(col.r, col.g, col.b, 0.22 if col != UiKit.CRIMSON else 0.95), true)
		draw_rect(r, col, false, 1.0)
		UiKit.text_mid(self, r, label, 11, fg)
		x += w + gap


func _draw_rank_seal(center: Vector2) -> void:
	var t := clampf(_seal_t, 0.0, 1.0)
	if t <= 0.0:
		return
	var col := UiKit.rank_color(_rank)
	var s := lerpf(1.45, 1.0, t)
	var alpha := clampf(t * 3.5, 0.0, 1.0)
	var c := center + Vector2(0.0, -5.0 * (1.0 - t))
	var half := 43.0
	draw_set_transform(c, 0.0, Vector2(s, s))
	# face + tinted wash
	draw_rect(Rect2(-half, -half, half * 2.0, half * 2.0), Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.85 * alpha), true)
	draw_rect(Rect2(-half + 4.0, -half + 4.0, half * 2.0 - 8.0, half * 2.0 - 8.0), Color(col.r, col.g, col.b, 0.10 * alpha), true)
	# rings
	draw_rect(Rect2(-half, -half, half * 2.0, half * 2.0), Color(col.r, col.g, col.b, alpha), false, 3.0)
	draw_rect(Rect2(-half + 7.0, -half + 7.0, half * 2.0 - 14.0, half * 2.0 - 14.0), Color(col.r, col.g, col.b, 0.45 * alpha), false, 1.0)
	# bracket ticks just outside the four corners
	var tick_col := Color(col.r, col.g, col.b, alpha * 0.9)
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			var hx := (half + 3.0) if sx > 0.0 else -(half + 6.0)
			var vy := (half + 3.0) if sy > 0.0 else -(half + 6.0)
			draw_rect(Rect2(hx, sy * half - 1.0, 3.0, 2.0), tick_col, true)
			draw_rect(Rect2(sx * half - 1.0, vy, 2.0, 3.0), tick_col, true)
	# rank letter
	var fs := 48 if _rank.length() <= 1 else (36 if _rank.length() == 2 else 26)
	UiKit.text_mid(self, Rect2(-half, -half - 3.0, half * 2.0, half * 2.0), _rank, fs, Color(col.r, col.g, col.b, alpha))
	# small caption bar inside the seal bottom
	draw_rect(Rect2(-16.0, half - 17.0, 32.0, 2.0), Color(col.r, col.g, col.b, 0.7 * alpha), true)
	draw_rect(Rect2(-16.0, half - 12.0, 32.0, 1.0), Color(col.r, col.g, col.b, 0.35 * alpha), true)
	if t < 1.0:
		var ex := half + (1.0 - t) * 26.0
		draw_rect(Rect2(-ex, -ex, ex * 2.0, ex * 2.0), Color(col.r, col.g, col.b, (1.0 - t) * 0.65), false, 2.0)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ── Right column: stats ─────────────────────────────────────────────────────

func _draw_stats_panel() -> void:
	var r := STATS_RECT
	UiKit.draw_panel(self, r, Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.92), UiKit.BORDER, 1)
	draw_rect(Rect2(r.position.x, r.position.y, r.size.x, 2.0), Color(UiKit.GOLD.r, UiKit.GOLD.g, UiKit.GOLD.b, 0.5), true)
	UiKit.draw_section(self, r.position.x + 14.0, r.position.y + 21.0, "戦績", r.end.x - 14.0, UiKit.GOLD, 15)
	for i in 4:
		var ry := r.position.y + 26.0 + float(i) * 19.0
		_draw_stat_row(r.position.x + 14.0, r.position.x + 186.0, ry, _left_rows[i])
		_draw_stat_row(r.position.x + 200.0, r.end.x - 14.0, ry, _right_rows[i])


func _draw_stat_row(lx: float, rx: float, y: float, row: Array) -> void:
	var label := str(row[0])
	var value := str(row[1])
	var col: Color = row[2]
	UiKit.text_v(self, Rect2(lx, y, 110.0, 19.0), label, 12, UiKit.MUTED)
	UiKit.text_v(self, Rect2(lx, y, rx - lx, 19.0), value, 16, col, HORIZONTAL_ALIGNMENT_RIGHT)
	draw_rect(Rect2(lx, y + 18.0, rx - lx, 1.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.5), true)


# ── Right column: unlocks, achievements, ending ─────────────────────────────

func _draw_notice_panel() -> void:
	var r := NOTICE_RECT
	UiKit.draw_panel(self, r, Color(UiKit.PANEL.r, UiKit.PANEL.g, UiKit.PANEL.b, 0.88), UiKit.BORDER, 1)
	var x0 := r.position.x + 14.0
	var x1 := r.end.x - 14.0
	var w := x1 - x0
	var bottom := r.end.y - 8.0
	var y := r.position.y + 8.0

	if _ended_story:
		# Compact ending block (line pitch 14) so the unlock / achievement list
		# below keeps enough height to show every notice individually.
		UiKit.text(self, Vector2(x0, y + 14.0), "終幕", 15, UiKit.GOLD)
		UiKit.draw_rule(self, x0 + 42.0, x1, y + 9.0, UiKit.GOLD, true, 0.5)
		y += 22.0
		for ln in _ending_lines:
			UiKit.text(self, Vector2(x0, y + 10.0), ln, 12, UiKit.IVORY)
			y += 14.0
		UiKit.text(self, Vector2(x0, y + 11.0), "── 刃響 完 ──", 12, UiKit.GOLD, HORIZONTAL_ALIGNMENT_CENTER, w)
		y += 21.0
		if not _notices.is_empty():
			draw_rect(Rect2(x0, y, w, 1.0), Color(UiKit.BORDER.r, UiKit.BORDER.g, UiKit.BORDER.b, 0.85), true)
			y += 5.0
		_draw_notice_list(x0, w, y, bottom)
	else:
		var header := "解放・実績" if not _notices.is_empty() else "戦果"
		UiKit.text(self, Vector2(x0, y + 14.0), header, 15, UiKit.GOLD)
		UiKit.draw_rule(self, x0 + (UiKit.text_w(header, 15) + 12.0), x1, y + 9.0, UiKit.GOLD, true, 0.5)
		y += 24.0
		if _notices.is_empty():
			var msg := "新たな解放や実績はありません。" if _outcome != "defeat" else "次なる挑戦で、新たな力が目覚める。"
			UiKit.text(self, Vector2(x0, y + 22.0), msg, 12, UiKit.MUTED)
		else:
			_draw_notice_list(x0, w, y, bottom)


func _notice_kind(n: Dictionary) -> String:
	return "achievement" if str(n.get("kind", "unlock")) == "achievement" else "unlock"


func _notice_tag_w(n: Dictionary) -> float:
	var label := "実績" if _notice_kind(n) == "achievement" else "解放"
	return UiKit.text_w(label, 11) + 10.0


func _notice_desc_lines(n: Dictionary, col_w: float) -> PackedStringArray:
	var desc := str(n.get("desc", ""))
	if desc == "":
		return PackedStringArray()
	var avail_w: float = maxf(24.0, col_w - _notice_tag_w(n) - 8.0)
	return UiKit.wrap_text(desc, 12, avail_w)


## Height of one notice row at column width `col_w`: 19 px for a title-only row,
## or title + wrapped description lines (13 px pitch).
func _notice_row_height(n: Dictionary, col_w: float, with_desc: bool) -> float:
	if not with_desc:
		return NOTICE_ROW_H
	var lines := _notice_desc_lines(n, col_w)
	if lines.is_empty():
		return NOTICE_ROW_H
	return 17.0 + NOTICE_LINE_STEP * float(lines.size())


## Title size for narrow columns: 14 px when it fits beside the tag, else 13 / 12.
func _notice_title_size(n: Dictionary, col_w: float) -> int:
	for fs in [14, 13, 12]:
		if _notice_tag_w(n) + 8.0 + UiKit.text_w(str(n.get("title", "")), fs) <= col_w:
			return fs
	return 12


## Draws every notice individually whenever any layout (single column with
## descriptions, single column compact, two columns) fits; only falls back to
## 「他 N 件」 when the panel truly cannot hold them.
func _draw_notice_list(x0: float, w: float, y: float, bottom: float) -> void:
	var total := _notices.size()
	if total <= 0:
		return
	var avail := bottom - y

	# 1) single column, descriptions shown when present
	var heights: Array = []
	var sum_full := 0.0
	for n in _notices:
		var hh := _notice_row_height(n, w, true)
		heights.append(hh)
		sum_full += hh
	if sum_full <= avail:
		var yy := y
		for i in total:
			_draw_notice_row(x0, w, yy, _notices[i], true)
			yy += float(heights[i])
		return

	# 2) two columns with descriptions (keeps achievement descriptions readable)
	var gap := 10.0
	var col_w := floorf((w - gap) * 0.5)
	if _try_draw_notice_columns(x0, col_w, gap, y, avail, true, NOTICE_ROW_H):
		return

	# 3) single column, titles only
	if NOTICE_ROW_H * float(total) <= avail:
		for i in total:
			_draw_notice_row(x0, w, y + NOTICE_ROW_H * float(i), _notices[i], false)
		return

	# 4) two columns, titles only (19 px, then dense 17 px pitch)
	if _try_draw_notice_columns(x0, col_w, gap, y, avail, false, NOTICE_ROW_H):
		return
	if _try_draw_notice_columns(x0, col_w, gap, y, avail, false, NOTICE_ROW_DENSE_H):
		return

	# 4) not enough room even for a dense grid: compact column + 「他 N 件」
	var shown := 0
	for i in total:
		var ry := y + NOTICE_ROW_H * float(shown)
		if ry + NOTICE_ROW_H + 18.0 > bottom:
			break
		_draw_notice_row(x0, w, ry, _notices[i], false)
		shown += 1
	var hidden := total - shown
	if hidden > 0:
		UiKit.text(self, Vector2(x0, bottom - 1.0), "他 %d 件" % hidden, 11, UiKit.MUTED, HORIZONTAL_ALIGNMENT_RIGHT, w)


## Column-major two-column layout: items 0..split-1 in the left column and the
## rest in the right. Picks the most balanced split that fits `avail` height.
func _try_draw_notice_columns(x0: float, col_w: float, gap: float, y: float, avail: float, with_desc: bool, row_h: float) -> bool:
	var total := _notices.size()
	if total < 2:
		return false
	var heights: Array = []
	for n in _notices:
		if with_desc:
			heights.append(_notice_row_height(n, col_w, true))
		else:
			heights.append(row_h)
	for split in range(1, total):
		var h1 := 0.0
		var h2 := 0.0
		for i in total:
			if i < split:
				h1 += float(heights[i])
			else:
				h2 += float(heights[i])
		if h1 > avail or h2 > avail:
			continue
		var yy := y
		for i in split:
			_draw_notice_row(x0, col_w, yy, _notices[i], with_desc, _notice_title_size(_notices[i], col_w))
			yy += float(heights[i])
		yy = y
		for i in range(split, total):
			_draw_notice_row(x0 + col_w + gap, col_w, yy, _notices[i], with_desc, _notice_title_size(_notices[i], col_w))
			yy += float(heights[i])
		return true
	return false


func _draw_notice_row(x0: float, w: float, y: float, n: Dictionary, show_desc: bool, title_size: int = 14) -> void:
	var kind := _notice_kind(n)
	var title := str(n.get("title", ""))
	var desc := str(n.get("desc", ""))
	var tag_label := "実績" if kind == "achievement" else "解放"
	var tag_col: Color = UiKit.CYAN if kind == "achievement" else UiKit.GOLD
	var tw := UiKit.draw_tag(self, Vector2(x0, y + 0.5), tag_label, tag_col, 11, 16.0)
	var tx := x0 + tw + 8.0
	if kind == "achievement":
		UiKit.text(self, Vector2(tx, y + 14.0), title, title_size, UiKit.IVORY)
		if show_desc and desc != "":
			var lines := _notice_desc_lines(n, w)
			var dy := y + 27.0
			for ln in lines:
				UiKit.text(self, Vector2(tx, dy), ln, 12, UiKit.MUTED)
				dy += NOTICE_LINE_STEP
	else:
		UiKit.text(self, Vector2(tx, y + 14.0), title, title_size, UiKit.GOLD.lightened(0.12))
