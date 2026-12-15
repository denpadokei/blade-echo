extends Node
## Autoload `Audio` — music playback, cross-fading and pooled sound effects for 刃響 — BLADE ECHO.
## Implements docs/CONTRACT.md section 4.
##
## Buses: Master (index 0), Music and SFX (both sending to Master). Music and SFX
## stream caches use fixed keys under res://assets/audio/<key>.wav; no user input
## ever reaches a path.

const AUDIO_DIR := "res://assets/audio/"
const MASTER_BUS := "Master"
const MUSIC_BUS := "Music"
const SFX_BUS := "SFX"
const SFX_POOL_SIZE := 10
const MUSIC_PLAYER_COUNT := 2
const SILENCE_DB := -80.0
const DEFAULT_MASTER_VOLUME := 0.8
const DEFAULT_MUSIC_VOLUME := 0.65
const DEFAULT_SFX_VOLUME := 0.8
const MAX_KEY_LENGTH := 48
const SFX_PITCH_MIN := 0.3
const SFX_PITCH_MAX := 3.0
const GAMEPLAY_PITCH_JITTER := 0.04
const UI_PITCH_JITTER := 0.05
const UI_SFX_KEYS := {
	"sfx_select": true,
	"sfx_confirm": true,
	"sfx_back": true,
}
const MAX_BUS_DB := 24.0
const DUCK_MIN_DB := -12.0
const DEFAULT_DUCK_HOLD := 0.10
const DEFAULT_DUCK_RELEASE := 0.25
const DUCK_MAX_SECONDS := 60.0
const DUCK_PHASE_IDLE := 0
const DUCK_PHASE_HOLD := 1
const DUCK_PHASE_RELEASE := 2

var _setup_done: bool = false
var _music_players: Array[AudioStreamPlayer] = []
var _sfx_players: Array[AudioStreamPlayer] = []
var _active_music_idx: int = 0
var _current_track: String = ""
var _music_tween: Tween = null
var _music_generation: int = 0
var _sfx_next: int = 0
var _sfx_serial: int = 0
var _sfx_stamps: Array[int] = []
var _music_cache: Dictionary = {}
var _sfx_cache: Dictionary = {}
var _missing_music: Dictionary = {}
var _missing_sfx: Dictionary = {}
# Volume settings currently applied to the buses (linear 0..1).
var _master_volume: float = DEFAULT_MASTER_VOLUME
var _music_volume: float = DEFAULT_MUSIC_VOLUME
var _sfx_volume: float = DEFAULT_SFX_VOLUME
# Music ducking state (real-time offsets on top of the Music bus baseline).
var _duck_phase: int = DUCK_PHASE_IDLE
var _duck_offset_db: float = 0.0
var _duck_hold_end_usec: int = 0
var _duck_release_start_usec: int = 0
var _duck_release_sec: float = 0.0
var _duck_release_from_db: float = 0.0


func _process(_delta: float) -> void:
	# Real-time update (ignores pause/time_scale) so ducking always restores.
	if _duck_phase != DUCK_PHASE_IDLE:
		_update_duck()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_setup()
	_connect_game()
	set_volumes_from_settings()
	# Autoload order puts Game before Audio; this deferred pass covers isolated setups
	# where the Game node enters the tree later than Audio.
	if _get_game() == null:
		call_deferred("_deferred_ready_sync")


# ---------------------------------------------------------------------------
# Public API (contract section 4.2)
# ---------------------------------------------------------------------------
func play_music(track: String, fade: float = 0.25) -> void:
	_ensure_setup()
	var key: String = _sanitize_key(track)
	if key.is_empty():
		return
	if key == _current_track:
		return

	var stream: AudioStreamWAV = _get_music_stream(key)
	_music_generation += 1
	var gen: int = _music_generation
	_kill_music_tween()

	if stream == null:
		# Missing asset: stay silent rather than crash or spam errors.
		_current_track = ""
		_fade_out_all_music(fade, gen)
		return

	if _music_players.is_empty():
		return
	var old_idx: int = _active_music_idx
	var new_idx: int = old_idx
	if _music_players[old_idx].playing:
		new_idx = 1 - old_idx
	var new_player: AudioStreamPlayer = _music_players[new_idx]

	# The incoming slot may still hold a track fading out from an earlier switch.
	new_player.stop()
	new_player.stream = stream
	var use_fade: bool = fade > 0.0 and _can_tween()
	new_player.volume_db = SILENCE_DB if use_fade else 0.0
	new_player.play()
	_active_music_idx = new_idx
	_current_track = key

	if not use_fade:
		for i in _music_players.size():
			var p: AudioStreamPlayer = _music_players[i]
			if i == new_idx:
				p.volume_db = 0.0
			elif p.playing:
				p.stop()
		return

	var tw: Tween = create_tween()
	if tw == null:
		# No tween available: switch immediately.
		for i in _music_players.size():
			var p: AudioStreamPlayer = _music_players[i]
			if i == new_idx:
				p.volume_db = 0.0
			elif p.playing:
				p.stop()
		return
	tw.set_parallel(true)
	tw.tween_property(new_player, "volume_db", 0.0, fade)
	for i in _music_players.size():
		if i == new_idx:
			continue
		var old_player: AudioStreamPlayer = _music_players[i]
		if old_player.playing:
			tw.tween_property(old_player, "volume_db", SILENCE_DB, fade)
			tw.tween_callback(_stop_music_player_if_current.bind(i, gen)).set_delay(fade)
	_music_tween = tw


func stop_music(fade: float = 0.25) -> void:
	_ensure_setup()
	_music_generation += 1
	var gen: int = _music_generation
	_current_track = ""
	_kill_music_tween()
	_fade_out_all_music(fade, gen)


func play_sfx(sfx_name: String, pitch: float = 1.0, volume_db: float = 0.0) -> void:
	_ensure_setup()
	if _sfx_players.is_empty():
		return
	var key: String = _sanitize_key(sfx_name)
	if key.is_empty():
		return
	var stream: AudioStream = _get_sfx_stream(key)
	if stream == null:
		return

	var count: int = _sfx_players.size()
	var start: int = _sfx_next % count
	var chosen: int = -1
	# Prefer the first idle player in round-robin order.
	for offset in count:
		var i: int = (start + offset) % count
		if not _sfx_players[i].playing:
			chosen = i
			break
	if chosen < 0:
		# All busy: steal the slot that started earliest.
		chosen = start
		var oldest_stamp: int = 0x7FFFFFFFFFFFFFFF
		for i in count:
			if _sfx_stamps[i] < oldest_stamp:
				oldest_stamp = _sfx_stamps[i]
				chosen = i
	_sfx_next = (chosen + 1) % count
	_sfx_serial += 1
	_sfx_stamps[chosen] = _sfx_serial

	# Automatic pitch jitter: gameplay SFX +/-4%, UI SFX +/-5%, around the
	# caller-provided pitch, then clamped to a safe range.
	var jitter: float = UI_PITCH_JITTER if UI_SFX_KEYS.has(key) else GAMEPLAY_PITCH_JITTER
	var base_pitch: float = pitch if not is_nan(pitch) else 1.0
	var jittered_pitch: float = base_pitch * randf_range(1.0 - jitter, 1.0 + jitter)

	var player: AudioStreamPlayer = _sfx_players[chosen]
	player.stop()
	player.stream = stream
	player.pitch_scale = clampf(jittered_pitch, SFX_PITCH_MIN, SFX_PITCH_MAX)
	player.volume_db = clampf(volume_db, -80.0, 24.0)
	player.play()


## Temporarily lowers the Music bus by `amount_db` for `hold` seconds, then
## restores it smoothly over `release` seconds (real time, works while paused).
## Repeated calls stack (clamped to DUCK_MIN_DB) and restart the hold timer.
func duck_music(amount_db: float = -3.0, hold: float = DEFAULT_DUCK_HOLD, release: float = DEFAULT_DUCK_RELEASE) -> void:
	_ensure_setup()
	if is_nan(amount_db) or is_nan(hold) or is_nan(release):
		return
	var amount: float = clampf(amount_db, DUCK_MIN_DB, 0.0)
	if amount >= 0.0:
		return
	var hold_sec: float = clampf(hold, 0.0, DUCK_MAX_SECONDS)
	var release_sec: float = clampf(release, 0.0, DUCK_MAX_SECONDS)
	var new_level: float = clampf(_duck_offset_db + amount, DUCK_MIN_DB, 0.0)
	var now: int = Time.get_ticks_usec()

	_duck_offset_db = new_level
	_duck_release_sec = release_sec
	_duck_release_from_db = new_level
	_apply_bus_volumes()

	if hold_sec > 0.0:
		_duck_phase = DUCK_PHASE_HOLD
		_duck_hold_end_usec = now + int(round(hold_sec * 1000000.0))
		_duck_release_start_usec = 0
	elif release_sec > 0.0:
		_duck_phase = DUCK_PHASE_RELEASE
		_duck_hold_end_usec = 0
		_duck_release_start_usec = now
	else:
		_finish_duck()


func set_volumes_from_settings() -> void:
	_ensure_setup()
	_master_volume = _read_setting_volume("master", DEFAULT_MASTER_VOLUME)
	_music_volume = _read_setting_volume("music", DEFAULT_MUSIC_VOLUME)
	_sfx_volume = _read_setting_volume("sfx", DEFAULT_SFX_VOLUME)
	# Re-applies the current duck offset on top of the new Music baseline, so a
	# slider change during a duck neither cancels nor double-applies it.
	_apply_bus_volumes()


## Optional helper: returns the logical key of the current music track ("" if stopped).
func get_current_track() -> String:
	return _current_track


# ---------------------------------------------------------------------------
# Setup helpers
# ---------------------------------------------------------------------------
func _ensure_setup() -> void:
	if _setup_done:
		return
	_setup_done = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	_ensure_buses()
	_ensure_players()


func _ensure_buses() -> void:
	for bus_name in [MUSIC_BUS, SFX_BUS]:
		var idx: int = AudioServer.get_bus_index(bus_name)
		if idx < 0:
			AudioServer.add_bus()
			idx = AudioServer.bus_count - 1
			AudioServer.set_bus_name(idx, bus_name)
		AudioServer.set_bus_send(idx, MASTER_BUS)


func _ensure_players() -> void:
	var music_idx: int = AudioServer.get_bus_index(MUSIC_BUS)
	var sfx_idx: int = AudioServer.get_bus_index(SFX_BUS)
	if _music_players.is_empty():
		for i in MUSIC_PLAYER_COUNT:
			var mp: AudioStreamPlayer = AudioStreamPlayer.new()
			mp.name = "MusicPlayer%d" % i
			if music_idx >= 0:
				mp.bus = MUSIC_BUS
			mp.process_mode = Node.PROCESS_MODE_ALWAYS
			mp.volume_db = SILENCE_DB
			add_child(mp)
			_music_players.append(mp)
	if _sfx_players.is_empty():
		for i in SFX_POOL_SIZE:
			var sp: AudioStreamPlayer = AudioStreamPlayer.new()
			sp.name = "SfxPlayer%d" % i
			if sfx_idx >= 0:
				sp.bus = SFX_BUS
			sp.process_mode = Node.PROCESS_MODE_ALWAYS
			add_child(sp)
			_sfx_players.append(sp)
			_sfx_stamps.append(0)


func _connect_game() -> void:
	var game: Node = _get_game()
	if game == null:
		return
	if game.has_signal("settings_changed"):
		var cb: Callable = Callable(self, "set_volumes_from_settings")
		if not game.is_connected("settings_changed", cb):
			game.connect("settings_changed", cb)


func _deferred_ready_sync() -> void:
	_connect_game()
	set_volumes_from_settings()


func _get_game() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/Game") as Node


func _can_tween() -> bool:
	return is_inside_tree() and get_tree() != null


# ---------------------------------------------------------------------------
# Volume helpers
# ---------------------------------------------------------------------------
func _read_setting_volume(key: String, fallback: float) -> float:
	var game: Node = _get_game()
	if game == null or not game.has_method("get_audio_volume"):
		return fallback
	# Guard against being called before Game has populated save_data.
	var data: Variant = game.get("save_data")
	if typeof(data) != TYPE_DICTIONARY:
		return fallback
	var data_dict: Dictionary = data
	var settings_v: Variant = data_dict.get("settings")
	if typeof(settings_v) != TYPE_DICTIONARY:
		return fallback
	var value: Variant = game.call("get_audio_volume", key)
	if typeof(value) == TYPE_FLOAT or typeof(value) == TYPE_INT:
		return clampf(float(value), 0.0, 1.0)
	return fallback


func _apply_bus_volumes() -> void:
	_apply_bus_volume(0, _master_volume)
	var music_idx: int = AudioServer.get_bus_index(MUSIC_BUS)
	if music_idx >= 0:
		_apply_music_bus_volume(music_idx)
	var sfx_idx: int = AudioServer.get_bus_index(SFX_BUS)
	if sfx_idx >= 0:
		_apply_bus_volume(sfx_idx, _sfx_volume)


func _apply_bus_volume(bus_idx: int, value: float) -> void:
	if bus_idx < 0 or bus_idx >= AudioServer.bus_count:
		return
	var v: float = clampf(value, 0.0, 1.0)
	var db: float = linear_to_db(clampf(v, 0.0001, 1.0))
	AudioServer.set_bus_volume_db(bus_idx, db)
	AudioServer.set_bus_mute(bus_idx, v <= 0.0)


func _apply_music_bus_volume(bus_idx: int) -> void:
	if bus_idx < 0 or bus_idx >= AudioServer.bus_count:
		return
	var v: float = clampf(_music_volume, 0.0, 1.0)
	var base_db: float = linear_to_db(clampf(v, 0.0001, 1.0))
	var effective_db: float = clampf(base_db + _duck_offset_db, SILENCE_DB, MAX_BUS_DB)
	AudioServer.set_bus_volume_db(bus_idx, effective_db)
	AudioServer.set_bus_mute(bus_idx, v <= 0.0)


# ---------------------------------------------------------------------------
# Music duck helpers
# ---------------------------------------------------------------------------
func _update_duck() -> void:
	var now: int = Time.get_ticks_usec()
	if _duck_phase == DUCK_PHASE_HOLD:
		if now < _duck_hold_end_usec:
			return
		# Release timeline starts at the hold deadline so a late frame does not
		# shorten the release.
		_duck_phase = DUCK_PHASE_RELEASE
		_duck_release_start_usec = _duck_hold_end_usec
		_duck_release_from_db = _duck_offset_db
		if _duck_release_sec <= 0.0:
			_finish_duck()
			return
	if _duck_phase != DUCK_PHASE_RELEASE:
		return
	var elapsed: float = float(now - _duck_release_start_usec) / 1000000.0
	if elapsed >= _duck_release_sec:
		_finish_duck()
		return
	var t: float = clampf(elapsed / _duck_release_sec, 0.0, 1.0)
	var smooth: float = t * t * (3.0 - 2.0 * t)
	_set_duck_offset(lerpf(_duck_release_from_db, 0.0, smooth))


func _set_duck_offset(value: float) -> void:
	if is_equal_approx(_duck_offset_db, value):
		return
	_duck_offset_db = value
	_apply_bus_volumes()


func _finish_duck() -> void:
	_duck_phase = DUCK_PHASE_IDLE
	_duck_offset_db = 0.0
	_duck_hold_end_usec = 0
	_duck_release_start_usec = 0
	_duck_release_sec = 0.0
	_duck_release_from_db = 0.0
	_apply_bus_volumes()


# ---------------------------------------------------------------------------
# Music fade helpers
# ---------------------------------------------------------------------------
func _kill_music_tween() -> void:
	if _music_tween != null and _music_tween.is_valid():
		_music_tween.kill()
	_music_tween = null


func _fade_out_all_music(fade: float, gen: int) -> void:
	if _music_players.is_empty():
		return
	var any_playing: bool = false
	for p in _music_players:
		if p.playing:
			any_playing = true
			break
	if not any_playing:
		return
	var use_fade: bool = fade > 0.0 and _can_tween()
	if not use_fade:
		for p in _music_players:
			p.stop()
		return
	var tw: Tween = create_tween()
	if tw == null:
		for p in _music_players:
			p.stop()
		return
	tw.set_parallel(true)
	for i in _music_players.size():
		var p: AudioStreamPlayer = _music_players[i]
		if p.playing:
			tw.tween_property(p, "volume_db", SILENCE_DB, fade)
			tw.tween_callback(_stop_music_player_if_current.bind(i, gen)).set_delay(fade)
	_music_tween = tw


func _stop_music_player_if_current(idx: int, gen: int) -> void:
	if gen != _music_generation:
		return
	if idx >= 0 and idx < _music_players.size():
		_music_players[idx].stop()


# ---------------------------------------------------------------------------
# Asset loading
# ---------------------------------------------------------------------------
func _sanitize_key(raw_key: String) -> String:
	# Internal asset keys are fixed lowercase identifiers; reject anything else so
	# no caller-controlled text can escape the audio directory.
	if raw_key.is_empty() or raw_key.length() > MAX_KEY_LENGTH:
		return ""
	for i in raw_key.length():
		var c: int = raw_key.unicode_at(i)
		var is_digit: bool = c >= 48 and c <= 57
		var is_lower: bool = c >= 97 and c <= 122
		if not (is_digit or is_lower or c == 95):
			return ""
	return raw_key


func _get_music_stream(key: String) -> AudioStreamWAV:
	if _music_cache.has(key):
		return _music_cache[key] as AudioStreamWAV
	if _missing_music.has(key):
		return null
	var path: String = AUDIO_DIR + key + ".wav"
	if not ResourceLoader.exists(path):
		_missing_music[key] = true
		return null
	var res: Resource = ResourceLoader.load(path)
	if res == null or not (res is AudioStreamWAV):
		_missing_music[key] = true
		return null
	# Duplicate so loop settings are local to Audio and never mutate a shared resource.
	var stream: AudioStreamWAV = (res as AudioStreamWAV).duplicate() as AudioStreamWAV
	if stream == null:
		_missing_music[key] = true
		return null
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	var frames: int = int(round(stream.get_length() * float(stream.mix_rate)))
	if frames <= 0:
		frames = int(round(stream.get_length() * 22050.0))
	stream.loop_end = maxi(frames, 1)
	_music_cache[key] = stream
	return stream


func _get_sfx_stream(key: String) -> AudioStream:
	if _sfx_cache.has(key):
		return _sfx_cache[key] as AudioStream
	if _missing_sfx.has(key):
		return null
	var path: String = AUDIO_DIR + key + ".wav"
	if not ResourceLoader.exists(path):
		_missing_sfx[key] = true
		return null
	var res: Resource = ResourceLoader.load(path)
	if res == null or not (res is AudioStream):
		_missing_sfx[key] = true
		return null
	var stream: AudioStream = res.duplicate() as AudioStream
	if stream == null:
		_missing_sfx[key] = true
		return null
	if stream is AudioStreamWAV:
		(stream as AudioStreamWAV).loop_mode = AudioStreamWAV.LOOP_DISABLED
	_sfx_cache[key] = stream
	return stream
