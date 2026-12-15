extends RefCounted
## Shared test harness for the BLADE ECHO V2 regression suite (tests/**).
## Collects PASS/FAIL lines, offers frame/input helpers and small assertion helpers.
## Not a class_name on purpose: suites receive an instance created by the runner.

const GAME_ACTIONS := [
	"move_left", "move_right", "jump", "light_attack", "heavy_attack",
	"parry", "dash", "heal", "ultimate", "pause", "restart",
]

var tree: SceneTree = null
var host: Node = null   # runner node; all test stages/screens are parented here
var total: int = 0
var passed: int = 0
var failed: int = 0
var failures: Array = []
var current_suite: String = ""


func _init(p_tree: SceneTree) -> void:
	tree = p_tree


func begin_suite(suite_name: String) -> void:
	current_suite = suite_name
	print("# suite: %s" % suite_name)


## Normalises the runtime between suites / at the end (time scale, pause, input).
func cleanup_runtime() -> void:
	release_all_actions()
	Engine.time_scale = 1.0
	if tree != null:
		tree.paused = false


# ---------------------------------------------------------------------------
# Assertions
# ---------------------------------------------------------------------------

func check(cond: bool, name: String, detail: String = "") -> bool:
	total += 1
	if cond:
		passed += 1
		print("PASS %s" % name)
		return true
	failed += 1
	var d: String = detail if detail != "" else "condition was false"
	print("FAIL %s: %s" % [name, d])
	failures.append({"name": name, "detail": d})
	return false


func eq(actual: Variant, expected: Variant, name: String, extra: String = "") -> bool:
	var ok: bool = _values_equal(actual, expected)
	var detail: String = "expected %s, got %s" % [str(expected), str(actual)]
	if not ok and extra != "":
		detail += " [%s]" % extra
	return check(ok, name, detail)


func ne(actual: Variant, unexpected: Variant, name: String, extra: String = "") -> bool:
	var ok: bool = not _values_equal(actual, unexpected)
	var detail: String = "expected anything except %s" % str(unexpected)
	if not ok and extra != "":
		detail += " [%s]" % extra
	return check(ok, name, detail)


func approx(actual: float, expected: float, eps: float, name: String, extra: String = "") -> bool:
	var ok: bool = absf(actual - expected) <= eps
	var detail: String = "expected %.5f +/- %.5f, got %.5f" % [expected, eps, actual]
	if not ok and extra != "":
		detail += " [%s]" % extra
	return check(ok, name, detail)


func between(actual: float, lo: float, hi: float, name: String, extra: String = "") -> bool:
	var ok: bool = actual >= lo and actual <= hi
	var detail: String = "expected %.4f..%.4f, got %.4f" % [lo, hi, actual]
	if not ok and extra != "":
		detail += " [%s]" % extra
	return check(ok, name, detail)


func fail(name: String, detail: String) -> void:
	check(false, name, detail)


func ok_type(value: Variant, type_id: int, name: String) -> bool:
	return check(typeof(value) == type_id, name, "expected type %d, got %d (%s)" % [type_id, typeof(value), str(value)])


static func _values_equal(a: Variant, b: Variant) -> bool:
	# Numeric int/float cross-equality, everything else through Godot's ==.
	var ta: int = typeof(a)
	var tb: int = typeof(b)
	if (ta == TYPE_INT or ta == TYPE_FLOAT) and (tb == TYPE_INT or tb == TYPE_FLOAT):
		return float(a) == float(b)
	return a == b


# ---------------------------------------------------------------------------
# Frame / input helpers
# ---------------------------------------------------------------------------

func frames(n: int) -> void:
	for i in n:
		await tree.process_frame


func physics_frames(n: int) -> void:
	for i in n:
		await tree.physics_frame


func process_frames(n: int) -> void:
	for i in n:
		await tree.process_frame


## Awaits one physics frame at a time until `pred.call()` is true.
## Returns the number of physics frames waited, or -1 on timeout.
func wait_until(pred: Callable, max_frames: int) -> int:
	for i in max_frames:
		await tree.physics_frame
		if pred.call():
			return i + 1
	return -1


func release_all_actions() -> void:
	for a in GAME_ACTIONS:
		Input.action_release(a)


## Presses an action and releases it after `hold_frames` physics frames have
## been processed with the press active. `Input.action_press()` becomes the
## "just pressed" action in the physics frame *after* the current emit point,
## so with hold_frames = 1 this awaits 2 physics_frame signals: the press is
## processed in the first frame and observed at the next emit.
func tap(action: String, hold_frames: int = 1) -> void:
	Input.action_press(action, 1.0)
	for i in maxi(1, hold_frames) + 1:
		await tree.physics_frame
	Input.action_release(action)


## Frees a node (if still valid) and lets the tree settle for a couple of frames.
func free_node(n) -> void:
	if n != null and is_instance_valid(n):
		n.queue_free()
	await tree.process_frame
	await tree.process_frame


func make_stage(mode: String = "story", chapter: int = 0, stage_index: int = 0, difficulty: int = 0, endless_start_wave: int = 1, parent: Node = null):
	var ps: PackedScene = load("res://scenes/stage.tscn")
	var st = ps.instantiate()
	st.set("root", null)
	st.set("mode", mode)
	st.set("chapter", chapter)
	st.set("stage_index", stage_index)
	st.set("difficulty", difficulty)
	if mode == "endless":
		st.set("endless_start_wave", endless_start_wave)
	var target: Node = parent if parent != null else host
	target.add_child(st)
	return st


## Clears stage FX buffers (test sampling helper).
func clear_fx(fx) -> void:
	if fx == null or not is_instance_valid(fx):
		return
	fx._effects.clear()
	fx._particles.clear()
	var labels: Array = fx._labels
	for l in labels:
		var n = l.get("node", null)
		if n != null and is_instance_valid(n):
			n.queue_free()
	labels.clear()


func fx_count(fx, type_name: String) -> int:
	var n := 0
	if fx == null or not is_instance_valid(fx):
		return 0
	for e in fx._effects:
		if e is Dictionary and str(e.get("type", "")) == type_name:
			n += 1
	return n


func fx_types(fx) -> Dictionary:
	var out: Dictionary = {}
	if fx == null or not is_instance_valid(fx):
		return out
	for e in fx._effects:
		if e is Dictionary:
			var k: String = str(e.get("type", "?"))
			out[k] = int(out.get(k, 0)) + 1
	return out


func fx_label_texts(fx) -> Array:
	var out: Array = []
	if fx == null or not is_instance_valid(fx):
		return out
	for l in fx._labels:
		var n = l.get("node", null)
		if n != null and is_instance_valid(n):
			out.append(str(n.text))
	return out


func sfx_serial() -> int:
	var audio = tree.root.get_node_or_null("Audio")
	if audio == null:
		return 0
	return int(audio.get("_sfx_serial"))


## Relative-luminance contrast ratio (WCAG 2.x) with alpha compositing of `fg`
## over `bg` when fg is translucent.
static func contrast_ratio(fg: Color, bg: Color) -> float:
	var f: Color = fg
	if f.a < 0.999:
		f = Color(f.r * f.a + bg.r * (1.0 - f.a), f.g * f.a + bg.g * (1.0 - f.a), f.b * f.a + bg.b * (1.0 - f.a), 1.0)
	var l1: float = _rel_luminance(f)
	var l2: float = _rel_luminance(bg)
	var hi: float = maxf(l1, l2)
	var lo: float = minf(l1, l2)
	return (hi + 0.05) / (lo + 0.05)


static func _rel_luminance(c: Color) -> float:
	return 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b)


static func _lin(v: float) -> float:
	var x: float = clampf(v, 0.0, 1.0)
	if x <= 0.04045:
		return x / 12.92
	return pow((x + 0.055) / 1.055, 2.4)
