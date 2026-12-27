extends Node

# Centralized audio manager using exclusively 《极品飞车17》 (NFS: Most Wanted 2012 Mobile) assets.
# Engine layer ranges & autopitch references are aligned to the original NFS17 FMOD .fev banks
# (refined to sub-0.05 Hz FFT harmonic lock to eliminate beating and loudness dips).
# See AGENTS.md for asset source policy.

const AUDIO_ROOT: String = "res://assets/audio"
const BUS_MUSIC: String = "Music"
const BUS_ENGINE: String = "Engine"
const BUS_SFX: String = "SFX"
const BUS_AMBIENCE: String = "Ambience"
const BUS_UI: String = "UI"

const FRONTEND_TRACK: String = "music/race_chase.mp3"
const RACE_TRACKS: Array[String] = [
	"music/race_chase.mp3",
]

# Each layer dict:
#   wav: relative path under AUDIO_ROOT
#   s, e: normalized FEV RPM parameter range [0..1]
#   ap: autopitch reference parameter (pitch_scale = fev_p / ap)
#   fi, fo: fade-in / fade-out fractions of (e - s)
const ENGINE_BANK_DEFS: Dictionary = {
	"amg": {
		# mer_sls_amg_10.fev (0..8000 RPM param, MaxRPM=7050)
		"p_min": 0.130,
		"p_max": 0.870,
		"limiter": "engines/amg/slsamg_limiter.wav",
		"on": [
			{"wav": "engines/amg/slsamg_idle.wav", "s": 0.000, "e": 0.235, "ap": 0.13968, "fi": 0.000, "fo": 0.250},
			{"wav": "engines/amg/slsamg_onverylow.wav", "s": 0.175, "e": 0.343, "ap": 0.34951, "fi": 0.320, "fo": 0.233},
			{"wav": "engines/amg/slsamg_onlow.wav", "s": 0.263, "e": 0.551, "ap": 0.58617, "fi": 0.277, "fo": 0.239},
			{"wav": "engines/amg/slsamg_onmid.wav", "s": 0.482, "e": 0.693, "ap": 0.63074, "fi": 0.327, "fo": 0.289},
			{"wav": "engines/amg/slsamg_onhigh.wav", "s": 0.632, "e": 0.906, "ap": 0.73339, "fi": 0.222, "fo": 0.000},
		],
		"off": [
			{"wav": "engines/amg/slsamg_idle.wav", "s": 0.000, "e": 0.264, "ap": 0.13968, "fi": 0.000, "fo": 0.228},
			{"wav": "engines/amg/slsamg_offverylow.wav", "s": 0.204, "e": 0.421, "ap": 0.42217, "fi": 0.277, "fo": 0.272},
			{"wav": "engines/amg/slsamg_offlow.wav", "s": 0.362, "e": 0.540, "ap": 0.51797, "fi": 0.332, "fo": 0.373},
			{"wav": "engines/amg/slsamg_offmid.wav", "s": 0.474, "e": 0.675, "ap": 0.65145, "fi": 0.329, "fo": 0.286},
			{"wav": "engines/amg/slsamg_offhigh.wav", "s": 0.617, "e": 0.908, "ap": 0.69301, "fi": 0.198, "fo": 0.000},
		],
	},
	"m3": {
		# bmw_m3_gts_10.fev (0..10000 RPM param, active onhigh ends at 0.688)
		"p_min": 0.085,
		"p_max": 0.665,
		"limiter": "engines/m3/m3_limiter.wav",
		"on": [
			{"wav": "engines/m3/m3_onidle.wav", "s": 0.000, "e": 0.224, "ap": 0.17831, "fi": 0.000, "fo": 0.247},
			{"wav": "engines/m3/m3_onverylow_1.wav", "s": 0.169, "e": 0.312, "ap": 0.25453, "fi": 0.386, "fo": 0.309},
			{"wav": "engines/m3/m3_onverylow_2.wav", "s": 0.268, "e": 0.383, "ap": 0.30538, "fi": 0.384, "fo": 0.384},
			{"wav": "engines/m3/m3_onlow.wav", "s": 0.339, "e": 0.467, "ap": 0.40728, "fi": 0.346, "fo": 0.360},
			{"wav": "engines/m3/m3_onmid.wav", "s": 0.421, "e": 0.617, "ap": 0.50950, "fi": 0.236, "fo": 0.404},
			{"wav": "engines/m3/m3_onhigh.wav", "s": 0.538, "e": 0.688, "ap": 0.61133, "fi": 0.529, "fo": 0.000},
		],
		"off": [
			{"wav": "engines/m3/m3_idle.wav", "s": 0.000, "e": 0.144, "ap": 0.07481, "fi": 0.000, "fo": 0.291},
			{"wav": "engines/m3/m3_offidle.wav", "s": 0.102, "e": 0.293, "ap": 0.25480, "fi": 0.220, "fo": 0.318},
			{"wav": "engines/m3/m3_offverylow.wav", "s": 0.233, "e": 0.407, "ap": 0.35659, "fi": 0.350, "fo": 0.255},
			{"wav": "engines/m3/m3_offlow.wav", "s": 0.362, "e": 0.503, "ap": 0.45910, "fi": 0.315, "fo": 0.332},
			{"wav": "engines/m3/m3_offmid.wav", "s": 0.456, "e": 0.615, "ap": 0.56032, "fi": 0.295, "fo": 0.444},
			{"wav": "engines/m3/m3_offhigh.wav", "s": 0.545, "e": 0.733, "ap": 0.61136, "fi": 0.374, "fo": 0.000},
		],
	},
	"porsche": {
		# por_gt3_rs_10.fev (0..10000 RPM param, MaxRPM=8150)
		"p_min": 0.095,
		"p_max": 0.815,
		"limiter": "engines/porsche/gt3rs_onlimiter.wav",
		"on": [
			{"wav": "engines/porsche/gt3rs_onverylow.wav", "s": 0.000, "e": 0.260, "ap": 0.16709, "fi": 0.000, "fo": 0.190},
			{"wav": "engines/porsche/gt3rs_onlow.wav", "s": 0.210, "e": 0.484, "ap": 0.29993, "fi": 0.220, "fo": 0.326},
			{"wav": "engines/porsche/gt3rs_onmid.wav", "s": 0.391, "e": 0.690, "ap": 0.50055, "fi": 0.310, "fo": 0.263},
			{"wav": "engines/porsche/gt3rs_onhigh.wav", "s": 0.611, "e": 0.841, "ap": 0.78386, "fi": 0.341, "fo": 0.000},
		],
		"off": [
			{"wav": "engines/porsche/gt3rs_idle.wav", "s": 0.000, "e": 0.161, "ap": 0.10000, "fi": 0.000, "fo": 0.294},
			{"wav": "engines/porsche/gt3rs_offverylow.wav", "s": 0.114, "e": 0.265, "ap": 0.14776, "fi": 0.313, "fo": 0.369},
			{"wav": "engines/porsche/gt3rs_offlow.wav", "s": 0.209, "e": 0.431, "ap": 0.30114, "fi": 0.253, "fo": 0.319},
			{"wav": "engines/porsche/gt3rs_offmid.wav", "s": 0.360, "e": 0.609, "ap": 0.49919, "fi": 0.284, "fo": 0.358},
			{"wav": "engines/porsche/gt3rs_offhigh.wav", "s": 0.520, "e": 0.816, "ap": 0.71809, "fi": 0.300, "fo": 0.000},
		],
	},
}

# Transmission banks aligned to transmission.fev.
# Note: "race" skips tw_onlow_4 (5.3 dB surge) in favor of the 3 rock-solid layers (<1.2 dB span).
const TRANS_BANK_DEFS: Dictionary = {
	"sports": {
		"p_min": 0.240,
		"p_max": 0.960,
		"layers": [
			{"wav": "engines/trans/tw_onlow_3.wav", "s": 0.000, "e": 0.661, "ap": 0.39941, "fi": 0.000, "fo": 0.306},
			{"wav": "engines/trans/tw_onhigh_3.wav", "s": 0.459, "e": 1.000, "ap": 0.78640, "fi": 0.374, "fo": 0.000},
		],
	},
	"race": {
		"p_min": 0.320,
		"p_max": 0.960,
		"layers": [
			{"wav": "engines/trans/tw_onlowmid_4.wav", "s": 0.000, "e": 0.548, "ap": 0.41096, "fi": 0.000, "fo": 0.214},
			{"wav": "engines/trans/tw_onmid_4.wav", "s": 0.450, "e": 0.739, "ap": 0.50352, "fi": 0.240, "fo": 0.310},
			{"wav": "engines/trans/tw_onhigh_4.wav", "s": 0.640, "e": 1.000, "ap": 0.68922, "fi": 0.250, "fo": 0.000},
		],
	},
}

const CAR_ENGINE_BANKS: Dictionary = {
	"FERRARI_488_CHALLENGE_EVO": {"bank": "m3", "trans": "race", "trans_gain": -13.5},
	"AMG_GT_BLACK_SERIES": {"bank": "amg", "trans": "sports", "trans_gain": -17.0},
	"BMWM3GTRE46": {"bank": "m3", "trans": "race", "trans_gain": -12.0},
	"BMWM3GTR": {"bank": "m3", "trans": "sports", "trans_gain": -16.0},
	"911GT2": {"bank": "porsche", "trans": "sports", "trans_gain": -16.0},
	"911TURBO": {"bank": "porsche", "trans": "sports", "trans_gain": -18.0},
	"997S": {"bank": "porsche", "trans": "sports", "trans_gain": -19.0},
}

const SILENT_DB: float = -72.0

var _stream_cache: Dictionary = {}
var _music_player: AudioStreamPlayer
var _ambience_player: AudioStreamPlayer
var _music_mode: String = ""
var _music_load_token: int = 0
var _race_track_idx: int = 0
var _drive_loops_loaded: bool = false

var _eng_on_pool: Array[AudioStreamPlayer] = []
var _eng_off_pool: Array[AudioStreamPlayer] = []
var _trans_pool: Array[AudioStreamPlayer] = []
var _eng_limiter_player: AudioStreamPlayer
var _eng_on_entries: Array[Dictionary] = []  # {player, s, e, ap, fi, fo}
var _eng_off_entries: Array[Dictionary] = []
var _trans_entries: Array[Dictionary] = []
var _eng_bank_p_min: float = 0.1
var _eng_bank_p_max: float = 0.9
var _trans_p_min: float = 0.25
var _trans_p_max: float = 0.95
var _trans_gain_db: float = -16.0

var _roll_player: AudioStreamPlayer
var _skid_player: AudioStreamPlayer
var _nitro_player: AudioStreamPlayer

var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_pool_idx: int = 0
var _ui_pool: Array[AudioStreamPlayer] = []
var _ui_pool_idx: int = 0

var _car: Node3D = null
var _attached_car_id: String = ""
var _was_boosting: bool = false
var _was_nitro_full: bool = false
var _shift_dip_timer: float = 0.0
var _smooth_rpm_r: float = 0.0
var _smooth_throttle: float = 0.0
var _smooth_limiter: float = 0.0
var _smooth_boost_gain: float = 1.0
var _smooth_roll_lin: float = 0.0
var _smooth_skid_lin: float = 0.0
var _last_impact_ms: int = 0
var _last_backfire_ms: int = 0
var _is_driving_scene: bool = false
var _scratch_weights: PackedFloat32Array = PackedFloat32Array()
var _music_lpf: AudioEffectLowPassFilter = null
var _music_lpf_idx: int = -1
var _countdown_ducking: bool = false
var _smooth_duck_t: float = 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_buses()
	GameState.apply_audio_settings()
	_setup_players()
	_race_track_idx = randi() % RACE_TRACKS.size()


func _exit_tree() -> void:
	detach_player_car()
	_clear_layer_entries(_eng_on_entries)
	_clear_layer_entries(_eng_off_entries)
	_clear_layer_entries(_trans_entries)
	if _music_player != null:
		if _music_player.finished.is_connected(_on_music_finished):
			_music_player.finished.disconnect(_on_music_finished)
		_music_player.stop()
		_music_player.stream = null
	if _ambience_player != null:
		_ambience_player.stop()
		_ambience_player.stream = null
	if _roll_player != null:
		_roll_player.stop()
		_roll_player.stream = null
	if _skid_player != null:
		_skid_player.stop()
		_skid_player.stream = null
	if _nitro_player != null:
		_nitro_player.stop()
		_nitro_player.stream = null
	if _eng_limiter_player != null:
		_eng_limiter_player.stop()
		_eng_limiter_player.stream = null
	for p in _eng_on_pool:
		p.stop()
		p.stream = null
	for p in _eng_off_pool:
		p.stop()
		p.stream = null
	for p in _trans_pool:
		p.stop()
		p.stream = null
	for p in _sfx_pool:
		p.stop()
		p.stream = null
	for p in _ui_pool:
		p.stop()
		p.stream = null
	_eng_on_pool.clear()
	_eng_off_pool.clear()
	_trans_pool.clear()
	_sfx_pool.clear()
	_ui_pool.clear()
	_stream_cache.clear()


func _setup_buses() -> void:
	for cfg in [
		[BUS_MUSIC, -9.5],
		[BUS_ENGINE, -2.0],
		[BUS_SFX, -2.5],
		[BUS_AMBIENCE, -13.0],
		[BUS_UI, -4.0],
	]:
		var bname := str(cfg[0])
		if AudioServer.get_bus_index(bname) == -1:
			var idx := AudioServer.get_bus_count()
			AudioServer.add_bus(idx)
			AudioServer.set_bus_name(idx, bname)
			AudioServer.set_bus_send(idx, "Master")
			AudioServer.set_bus_volume_db(idx, float(cfg[1]))
	var eng_idx := AudioServer.get_bus_index(BUS_ENGINE)
	if eng_idx >= 0 and AudioServer.get_bus_effect_count(eng_idx) == 0:
		var lim := AudioEffectLimiter.new()
		lim.ceiling_db = -1.0
		lim.threshold_db = -6.0
		AudioServer.add_bus_effect(eng_idx, lim)
	var music_idx := AudioServer.get_bus_index(BUS_MUSIC)
	if music_idx >= 0:
		if AudioServer.get_bus_effect_count(music_idx) == 0:
			_music_lpf = AudioEffectLowPassFilter.new()
			_music_lpf.cutoff_hz = 20500.0
			_music_lpf.resonance = 0.5
			AudioServer.add_bus_effect(music_idx, _music_lpf)
			_music_lpf_idx = 0
			AudioServer.set_bus_effect_enabled(music_idx, _music_lpf_idx, false)
		else:
			var existing := AudioServer.get_bus_effect(music_idx, 0)
			if existing is AudioEffectLowPassFilter:
				_music_lpf = existing as AudioEffectLowPassFilter
				_music_lpf_idx = 0


func _setup_players() -> void:
	# Zero synchronous resource loading at startup (Web progressive loading friendly).
	# Music, drive loops, engine banks, SFX, and UI sounds load lazily / asynchronously on demand.
	_music_player = AudioStreamPlayer.new()
	_music_player.bus = BUS_MUSIC
	_music_player.finished.connect(_on_music_finished)
	add_child(_music_player)

	_ambience_player = AudioStreamPlayer.new()
	_ambience_player.bus = BUS_AMBIENCE
	add_child(_ambience_player)

	_roll_player = AudioStreamPlayer.new()
	_roll_player.bus = BUS_SFX
	_roll_player.volume_db = SILENT_DB
	add_child(_roll_player)

	_skid_player = AudioStreamPlayer.new()
	_skid_player.bus = BUS_SFX
	_skid_player.volume_db = SILENT_DB
	add_child(_skid_player)

	_nitro_player = AudioStreamPlayer.new()
	_nitro_player.bus = BUS_SFX
	_nitro_player.volume_db = -4.0
	add_child(_nitro_player)

	_eng_limiter_player = AudioStreamPlayer.new()
	_eng_limiter_player.bus = BUS_ENGINE
	_eng_limiter_player.volume_db = SILENT_DB
	add_child(_eng_limiter_player)

	for _i in range(6):
		var op := AudioStreamPlayer.new()
		op.bus = BUS_ENGINE
		op.volume_db = SILENT_DB
		add_child(op)
		_eng_on_pool.append(op)
		var fp := AudioStreamPlayer.new()
		fp.bus = BUS_ENGINE
		fp.volume_db = SILENT_DB
		add_child(fp)
		_eng_off_pool.append(fp)

	for _i in range(3):
		var tp := AudioStreamPlayer.new()
		tp.bus = BUS_ENGINE
		tp.volume_db = SILENT_DB
		add_child(tp)
		_trans_pool.append(tp)

	for _i in range(8):
		var sp := AudioStreamPlayer.new()
		sp.bus = BUS_SFX
		add_child(sp)
		_sfx_pool.append(sp)

	for _i in range(8):
		var up := AudioStreamPlayer.new()
		up.bus = BUS_UI
		add_child(up)
		_ui_pool.append(up)


func _load_stream(rel_path: String) -> AudioStream:
	if _stream_cache.has(rel_path):
		return _stream_cache[rel_path] as AudioStream
	var full := "%s/%s" % [AUDIO_ROOT, rel_path]
	if not ResourceLoader.exists(full):
		return null
	var st := load(full) as AudioStream
	if st != null:
		_stream_cache[rel_path] = st
	return st


func _load_stream_async(rel_path: String) -> AudioStream:
	if _stream_cache.has(rel_path):
		return _stream_cache[rel_path] as AudioStream
	var full := "%s/%s" % [AUDIO_ROOT, rel_path]
	if not ResourceLoader.exists(full):
		return null
	var use_sub_threads := not OS.has_feature("web")
	var status := ResourceLoader.load_threaded_get_status(full)
	if status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		var err := ResourceLoader.load_threaded_request(full, "AudioStream", use_sub_threads)
		if err != OK:
			return _load_stream(rel_path)
	while true:
		if _stream_cache.has(rel_path):
			return _stream_cache[rel_path] as AudioStream
		status = ResourceLoader.load_threaded_get_status(full)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			var st := ResourceLoader.load_threaded_get(full) as AudioStream
			if st != null:
				_stream_cache[rel_path] = st
			return st
		elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			return _load_stream(rel_path)
		await get_tree().process_frame
	return null


func _ensure_drive_loops_assigned() -> void:
	if _ambience_player != null and _ambience_player.stream == null:
		_ambience_player.stream = _load_wav_loop("ambience/ambience_chicago_1.wav")
	if _roll_player != null and _roll_player.stream == null:
		_roll_player.stream = _load_wav_loop("sfx/tyres_road_roll_fast.wav")
	if _skid_player != null and _skid_player.stream == null:
		_skid_player.stream = _load_wav_loop("sfx/tyres_road_skid_1.wav")
	if _nitro_player != null and _nitro_player.stream == null:
		_nitro_player.stream = _load_wav_loop("sfx/nitro_loop.wav")
	_drive_loops_loaded = true


## Asynchronously preloads frontend music and core UI SFX during cold boot.
func preload_frontend_audio_async(on_progress: Callable = Callable()) -> void:
	var paths: Array[String] = [
		FRONTEND_TRACK,
		"ui/ui_event_menu_in.wav",
		"ui/ui_generic_press.wav",
		"ui/ui_generic_back.wav",
		"ui/ui_swipe_change.wav",
	]
	var total := maxi(paths.size(), 1)
	for i in range(paths.size()):
		await _load_stream_async(paths[i])
		if on_progress.is_valid():
			on_progress.call(float(i + 1) / float(total))


## Asynchronously preloads road/ambience/nitro loops and the specified car's engine/transmission bank
## so entering Free Roam or Race never stalls the main thread on audio disk/network reads.
func preload_drive_audio_async(car_id: String, on_progress: Callable = Callable()) -> void:
	var paths: Array[String] = [
		"ambience/ambience_chicago_1.wav",
		"sfx/tyres_road_roll_fast.wav",
		"sfx/tyres_road_skid_1.wav",
		"sfx/nitro_loop.wav",
		"sfx/nitro_on.wav",
		"sfx/nitro_off.wav",
		"sfx/bottom_out_1.wav",
		"sfx/cutscene_out.wav",
		"ui/ui_btn_generic_01.wav",
		"ui/ui_generic_continue.wav",
		"ui/ui_event_select.wav",
		"ui/ui_checkpoint.wav",
		"ui/ui_event_award.wav",
		"ui/ui_event_failed.wav",
		"ui/ui_event_menu_in.wav",
	]
	var cfg: Dictionary = CAR_ENGINE_BANKS.get(car_id, CAR_ENGINE_BANKS["FERRARI_488_CHALLENGE_EVO"])
	var eng_def: Dictionary = ENGINE_BANK_DEFS[str(cfg["bank"])]
	var trans_def: Dictionary = TRANS_BANK_DEFS[str(cfg["trans"])]
	for d in eng_def["on"] as Array:
		var w := str((d as Dictionary)["wav"])
		if not paths.has(w):
			paths.append(w)
	for d in eng_def["off"] as Array:
		var w := str((d as Dictionary)["wav"])
		if not paths.has(w):
			paths.append(w)
	var lim_wav := str(eng_def.get("limiter", ""))
	if not lim_wav.is_empty() and not paths.has(lim_wav):
		paths.append(lim_wav)
	for d in trans_def["layers"] as Array:
		var w := str((d as Dictionary)["wav"])
		if not paths.has(w):
			paths.append(w)

	var total := maxi(paths.size(), 1)
	for i in range(paths.size()):
		await _load_stream_async(paths[i])
		if on_progress.is_valid():
			on_progress.call(float(i + 1) / float(total))
	_ensure_drive_loops_assigned()


func _load_wav_loop(rel_path: String) -> AudioStream:
	var cache_key := rel_path + "#loop"
	if _stream_cache.has(cache_key):
		return _stream_cache[cache_key] as AudioStream
	var st := _load_stream(rel_path)
	if st is AudioStreamWAV:
		var dup := (st as AudioStreamWAV).duplicate() as AudioStreamWAV
		var bytes_per_sample := 2 * (2 if dup.stereo else 1)
		var frame_count := int(dup.data.size() / max(bytes_per_sample, 1))
		dup.loop_mode = AudioStreamWAV.LOOP_FORWARD
		dup.loop_begin = 0
		dup.loop_end = maxi(frame_count - 1, 0)
		_stream_cache[cache_key] = dup
		return dup
	return st


func _load_mp3(rel_path: String, looped: bool) -> AudioStreamMP3:
	var st := _load_stream(rel_path)
	if st is AudioStreamMP3:
		var mp3 := st as AudioStreamMP3
		mp3.loop = looped
		return mp3
	return null


func _clear_layer_entries(entries: Array[Dictionary]) -> void:
	for e in entries:
		var p := e.get("player") as AudioStreamPlayer
		if p != null and is_instance_valid(p):
			p.stop()
			p.volume_db = SILENT_DB
			p.stream = null
	entries.clear()


func _build_layer_entries(pool: Array[AudioStreamPlayer], defs: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(mini(defs.size(), pool.size())):
		var d: Dictionary = defs[i]
		var p: AudioStreamPlayer = pool[i]
		p.stop()
		p.volume_db = SILENT_DB
		var st := _load_wav_loop(str(d["wav"]))
		p.stream = st
		if st != null:
			p.play()
			p.stream_paused = true
		out.append({
			"player": p,
			"s": float(d["s"]),
			"e": float(d["e"]),
			"ap": float(d["ap"]),
			"fi": float(d["fi"]),
			"fo": float(d["fo"]),
		})
	return out


func _stop_layer_entries(entries: Array[Dictionary]) -> void:
	for e in entries:
		var p := e.get("player") as AudioStreamPlayer
		if p != null and is_instance_valid(p):
			p.stop()


func _mute_layer_entries(entries: Array[Dictionary]) -> void:
	for e in entries:
		var p := e.get("player") as AudioStreamPlayer
		if p != null and is_instance_valid(p):
			p.volume_db = SILENT_DB
			p.stream_paused = true


func play_music_mode(mode: String) -> void:
	if mode == "frontend":
		_is_driving_scene = false
		set_countdown_ducking(false)
		detach_player_car()
		if _ambience_player.playing:
			_ambience_player.stop()
		if _music_mode == "frontend" and _music_player.playing:
			return
		_music_mode = "frontend"
		_music_load_token += 1
		var tok := _music_load_token
		_start_music_async(FRONTEND_TRACK, true, tok)
	elif mode == "drive":
		_is_driving_scene = true
		if not _drive_loops_loaded:
			_ensure_drive_loops_assigned()
		if _ambience_player.stream != null and not _ambience_player.playing:
			_ambience_player.play()
		if _music_mode == "drive" and _music_player.playing:
			return
		_music_mode = "drive"
		_music_load_token += 1
		_play_next_race_track(_music_load_token)


func _start_music_async(rel_path: String, looped: bool, token: int) -> void:
	var st := await _load_stream_async(rel_path)
	if token != _music_load_token or not is_inside_tree():
		return
	if st is AudioStreamMP3:
		var mp3 := st as AudioStreamMP3
		mp3.loop = looped
		var target_db := 0.0 if _music_mode == "frontend" else -3.0
		if _music_player.stream == mp3 and _music_player.playing:
			_music_player.volume_db = target_db
			return
		_music_player.stream = mp3
		_music_player.volume_db = target_db
		_music_player.play()


func _play_next_race_track(token: int = -1) -> void:
	if RACE_TRACKS.is_empty():
		return
	if token < 0:
		_music_load_token += 1
		token = _music_load_token
	var pick := RACE_TRACKS[_race_track_idx % RACE_TRACKS.size()]
	_race_track_idx = (_race_track_idx + 1) % RACE_TRACKS.size()
	_start_music_async(pick, RACE_TRACKS.size() == 1, token)


func _on_music_finished() -> void:
	if _music_mode == "drive":
		_play_next_race_track()


func attach_player_car(car: Node3D, car_id: String) -> void:
	detach_player_car()
	_car = car
	_attached_car_id = car_id
	_was_boosting = false
	_was_nitro_full = false
	_shift_dip_timer = 0.0
	_smooth_rpm_r = 0.0
	_smooth_throttle = 0.0
	_smooth_limiter = 0.0
	_smooth_boost_gain = 1.0
	_smooth_roll_lin = 0.0
	_smooth_skid_lin = 0.0
	if _car == null:
		return
	if _car.has_signal("impact_occurred"):
		_car.connect("impact_occurred", _on_car_impact)
	if _car.has_signal("shifted_gear"):
		_car.connect("shifted_gear", _on_car_shift)
	if _car.has_signal("backfire_popped"):
		_car.connect("backfire_popped", _on_car_backfire)

	var cfg: Dictionary = CAR_ENGINE_BANKS.get(car_id, CAR_ENGINE_BANKS["FERRARI_488_CHALLENGE_EVO"])
	var eng_def: Dictionary = ENGINE_BANK_DEFS[str(cfg["bank"])]
	var trans_def: Dictionary = TRANS_BANK_DEFS[str(cfg["trans"])]
	_eng_bank_p_min = float(eng_def["p_min"])
	_eng_bank_p_max = float(eng_def["p_max"])
	_trans_p_min = float(trans_def["p_min"])
	_trans_p_max = float(trans_def["p_max"])
	_trans_gain_db = float(cfg["trans_gain"])

	_eng_on_entries = _build_layer_entries(_eng_on_pool, eng_def["on"] as Array)
	_eng_off_entries = _build_layer_entries(_eng_off_pool, eng_def["off"] as Array)
	_trans_entries = _build_layer_entries(_trans_pool, trans_def["layers"] as Array)
	if _eng_limiter_player != null:
		_eng_limiter_player.stop()
		_eng_limiter_player.volume_db = SILENT_DB
		var lim_path := str(eng_def.get("limiter", ""))
		var lim_st := _load_wav_loop(lim_path) if not lim_path.is_empty() else null
		_eng_limiter_player.stream = lim_st
		if lim_st != null:
			_eng_limiter_player.play()
			_eng_limiter_player.stream_paused = true

	if not _drive_loops_loaded:
		_ensure_drive_loops_assigned()
	if _roll_player.stream != null and not _roll_player.playing:
		_roll_player.volume_db = SILENT_DB
		_roll_player.play()
		_roll_player.stream_paused = true
	if _skid_player.stream != null and not _skid_player.playing:
		_skid_player.volume_db = SILENT_DB
		_skid_player.play()
		_skid_player.stream_paused = true


func detach_player_car() -> void:
	set_countdown_ducking(false)
	if _car != null and is_instance_valid(_car):
		if _car.has_signal("impact_occurred") and _car.is_connected("impact_occurred", _on_car_impact):
			_car.disconnect("impact_occurred", _on_car_impact)
		if _car.has_signal("shifted_gear") and _car.is_connected("shifted_gear", _on_car_shift):
			_car.disconnect("shifted_gear", _on_car_shift)
		if _car.has_signal("backfire_popped") and _car.is_connected("backfire_popped", _on_car_backfire):
			_car.disconnect("backfire_popped", _on_car_backfire)
	_car = null
	_attached_car_id = ""
	_clear_layer_entries(_eng_on_entries)
	_clear_layer_entries(_eng_off_entries)
	_clear_layer_entries(_trans_entries)
	if _eng_limiter_player != null:
		_eng_limiter_player.stop()
		_eng_limiter_player.volume_db = SILENT_DB
		_eng_limiter_player.stream = null
	if _roll_player != null:
		_roll_player.stop()
	if _skid_player != null:
		_skid_player.stop()
	if _nitro_player != null:
		_nitro_player.stop()


func _fev_layer_weight(p: float, s: float, e: float, fi: float, fo: float) -> float:
	if p <= s or p >= e:
		return 0.0
	var span := e - s
	var w := 1.0
	if fi > 0.0:
		var fi_end := s + span * fi
		if p < fi_end:
			var u := (p - s) / maxf(fi_end - s, 0.0001)
			w = minf(w, sin(u * PI * 0.5))
	if fo > 0.0:
		var fo_start := e - span * fo
		if p > fo_start:
			var u := (e - p) / maxf(e - fo_start, 0.0001)
			w = minf(w, sin(u * PI * 0.5))
	return maxf(w, 0.0)


func _apply_bank(entries: Array[Dictionary], fev_p: float, master_gain: float, delta: float) -> void:
	var n := entries.size()
	if n == 0:
		return
	if _scratch_weights.size() < n:
		_scratch_weights.resize(n)
	var sum_sq := 0.0
	for i in range(n):
		var e: Dictionary = entries[i]
		var w := _fev_layer_weight(fev_p, float(e["s"]), float(e["e"]), float(e["fi"]), float(e["fo"]))
		_scratch_weights[i] = w
		sum_sq += w * w
	var norm := 1.0 / maxf(sqrt(sum_sq), 0.25) if sum_sq > 0.000001 else 0.0
	var k_pitch := 1.0 - exp(-28.0 * delta)
	for i in range(n):
		var e: Dictionary = entries[i]
		var p := e["player"] as AudioStreamPlayer
		var lin := _scratch_weights[i] * norm * master_gain
		if lin > 0.002:
			if p.stream_paused:
				p.stream_paused = false
			p.volume_db = linear_to_db(lin)
			var target_pitch := clampf(fev_p / maxf(float(e["ap"]), 0.01), 0.45, 2.20)
			p.pitch_scale = lerpf(p.pitch_scale, target_pitch, k_pitch)
		else:
			if not p.stream_paused:
				p.volume_db = SILENT_DB
				p.stream_paused = true


func _process(delta: float) -> void:
	var paused := get_tree().paused
	var duck_target := 1.0 if (_countdown_ducking and _is_driving_scene and not paused) else 0.0
	var duck_rate := 7.0 if duck_target > _smooth_duck_t else 11.0
	_smooth_duck_t = lerpf(_smooth_duck_t, duck_target, 1.0 - exp(-duck_rate * delta))
	if absf(_smooth_duck_t - duck_target) < 0.004:
		_smooth_duck_t = duck_target
	var music_idx := AudioServer.get_bus_index(BUS_MUSIC)
	if music_idx >= 0 and _music_lpf != null and _music_lpf_idx >= 0:
		var want_lpf := _smooth_duck_t > 0.008
		if AudioServer.is_bus_effect_enabled(music_idx, _music_lpf_idx) != want_lpf:
			AudioServer.set_bus_effect_enabled(music_idx, _music_lpf_idx, want_lpf)
		if want_lpf:
			# Exponential cutoff sweep matching NFS17 LowPassIntro (1250 Hz during grid countdown -> 20.5 kHz on GO!)
			_music_lpf.cutoff_hz = exp(lerpf(log(20500.0), log(1250.0), _smooth_duck_t))

	var base_music_db := -9.0 if paused else (-3.0 if _is_driving_scene else 0.0)
	var target_music_db := base_music_db - 5.5 * _smooth_duck_t
	_music_player.volume_db = lerpf(_music_player.volume_db, target_music_db, minf(delta * 10.0, 1.0))

	if not _is_driving_scene or _car == null or not is_instance_valid(_car):
		return
	if paused:
		_mute_layer_entries(_eng_on_entries)
		_mute_layer_entries(_eng_off_entries)
		_mute_layer_entries(_trans_entries)
		if _eng_limiter_player != null:
			_eng_limiter_player.volume_db = SILENT_DB
			_eng_limiter_player.stream_paused = true
		_roll_player.volume_db = SILENT_DB
		_roll_player.stream_paused = true
		_skid_player.volume_db = SILENT_DB
		_skid_player.stream_paused = true
		if _nitro_player.playing:
			_nitro_player.stop()
		return

	var rpm_raw: float = clampf(float(_car.get("rpm_ratio")), 0.0, 1.0)
	var kmh: float = float(_car.get("displayed_kmh"))
	var throttle_raw: float = clampf(float(_car.get("current_throttle")), 0.0, 1.0)
	var on_grid: bool = bool(_car.get("on_start_grid"))
	var rev_lim_raw: float = clampf(float(_car.get("grid_rev_limiter")), 0.0, 1.0)
	var launch_spin: float = clampf(float(_car.get("launch_wheelspin")), 0.0, 1.0)
	var drifting: bool = bool(_car.get("is_drifting"))
	var braking: bool = bool(_car.get("is_braking"))
	var boosting: bool = bool(_car.get("is_boosting"))
	var nitro: float = float(_car.get("nitro_amount"))
	var surf: String = str(_car.get("current_surface_type"))
	var slip_abs: float = absf(float(_car.call("get_slip_angle_deg")))
	var grounded: bool = (_car as CharacterBody3D).is_on_floor() if _car is CharacterBody3D else true

	# Crisp throttle/RPM tracking on the start grid makes every rev blip & drop punchy.
	var rpm_rate := 30.0 if on_grid else 22.0
	var th_rate := 18.0 if on_grid else 12.0
	_smooth_rpm_r = lerpf(_smooth_rpm_r, rpm_raw, 1.0 - exp(-rpm_rate * delta))
	_smooth_throttle = lerpf(_smooth_throttle, throttle_raw, 1.0 - exp(-th_rate * delta))
	_smooth_limiter = lerpf(_smooth_limiter, rev_lim_raw, 1.0 - exp(-18.0 * delta))

	var shift_dip := 1.0
	if _shift_dip_timer > 0.0:
		_shift_dip_timer = maxf(0.0, _shift_dip_timer - delta)
		var dt_u := 1.0 - (_shift_dip_timer / 0.075)
		shift_dip = lerpf(0.55, 1.0, dt_u * dt_u)
	var target_boost := 1.12 if boosting else (1.06 if on_grid else 1.0)
	_smooth_boost_gain = lerpf(_smooth_boost_gain, target_boost, 1.0 - exp(-10.0 * delta))

	# Equal-power ON-load / OFF-load crossfade locked to the exact FEV RPM parameter.
	var eng_fev_p := lerpf(_eng_bank_p_min, _eng_bank_p_max, _smooth_rpm_r)
	var lim_dip := 1.0 - 0.16 * _smooth_limiter
	var on_gain := sin(_smooth_throttle * PI * 0.5) * 0.95 * shift_dip * _smooth_boost_gain * lim_dip
	var off_gain := cos(_smooth_throttle * PI * 0.5) * 0.72 * shift_dip
	_apply_bank(_eng_on_entries, eng_fev_p, on_gain, delta)
	_apply_bank(_eng_off_entries, eng_fev_p, off_gain, delta)

	# Authentic NFS17 engine rev-limiter layer when pinned in launch control on the starting grid.
	if _eng_limiter_player != null and _eng_limiter_player.stream != null:
		var lim_lin := _smooth_limiter * 0.58
		if lim_lin > 0.008:
			if _eng_limiter_player.stream_paused:
				_eng_limiter_player.stream_paused = false
			_eng_limiter_player.volume_db = linear_to_db(lim_lin)
			_eng_limiter_player.pitch_scale = lerpf(0.95, 1.06, _smooth_rpm_r)
		elif not _eng_limiter_player.stream_paused:
			_eng_limiter_player.volume_db = SILENT_DB
			_eng_limiter_player.stream_paused = true

	# Transmission whine aligned to transmission.fev (smoothly ramps in with speed).
	var speed_t := clampf(kmh / 260.0, 0.0, 1.0)
	var trans_fev_p := lerpf(_trans_p_min, _trans_p_max, speed_t)
	var trans_env := smoothstep(0.06, 0.45, speed_t) * lerpf(0.55, 1.0, _smooth_throttle)
	var trans_lin := db_to_linear(_trans_gain_db) * trans_env * shift_dip
	_apply_bank(_trans_entries, trans_fev_p, trans_lin, delta)

	# Road roll noise modulated by speed & off-road roughness.
	var target_roll := 0.0
	if grounded and kmh > 4.0:
		var is_offroad := surf in ["park_grass", "coastal_grass", "hill_grass", "hill_rock", "sand", "shallow_water"]
		var roll_gain := clampf(kmh / 180.0, 0.0, 1.0) * (1.20 if is_offroad else 0.70)
		target_roll = roll_gain * 0.38
		_roll_player.pitch_scale = lerpf(0.68, 1.38, speed_t) * (0.76 if is_offroad else 1.0)
	_smooth_roll_lin = lerpf(_smooth_roll_lin, target_roll, 1.0 - exp(-12.0 * delta))
	if _smooth_roll_lin > 0.002:
		if _roll_player.stream_paused:
			_roll_player.stream_paused = false
		_roll_player.volume_db = linear_to_db(_smooth_roll_lin)
	elif not _roll_player.stream_paused:
		_roll_player.volume_db = SILENT_DB
		_roll_player.stream_paused = true

	# Drift tire screech, hard braking squeal, and standing-start launch wheelspin bite.
	var target_skid := 0.0
	if grounded:
		if (not on_grid) and launch_spin > 0.08:
			target_skid = maxf(target_skid, launch_spin * 0.58)
			_skid_player.pitch_scale = lerpf(0.92, 1.14, clampf(kmh / 50.0, 0.0, 1.0))
		if kmh > 18.0:
			if drifting:
				target_skid = maxf(target_skid, clampf((slip_abs - 5.0) / 26.0, 0.16, 1.0) * clampf(kmh / 90.0, 0.35, 1.0) * 0.65)
				_skid_player.pitch_scale = lerpf(0.86, 1.24, clampf(slip_abs / 42.0, 0.0, 1.0))
			elif braking and kmh > 36.0:
				target_skid = maxf(target_skid, clampf((kmh - 36.0) / 140.0, 0.15, 0.52) * 0.65)
				_skid_player.pitch_scale = lerpf(0.86, 1.18, clampf(kmh / 180.0, 0.0, 1.0))
	_smooth_skid_lin = lerpf(_smooth_skid_lin, target_skid, 1.0 - exp(-14.0 * delta))
	if _smooth_skid_lin > 0.002:
		if _skid_player.stream_paused:
			_skid_player.stream_paused = false
		_skid_player.volume_db = linear_to_db(_smooth_skid_lin)
	elif not _skid_player.stream_paused:
		_skid_player.volume_db = SILENT_DB
		_skid_player.stream_paused = true

	# Nitro state machine.
	if boosting and not _was_boosting:
		_play_sfx("sfx/nitro_on.wav", -3.0, 1.0)
		if _nitro_player.stream != null:
			_nitro_player.volume_db = -4.5
			_nitro_player.play()
	elif not boosting and _was_boosting:
		_nitro_player.stop()
		_play_sfx("sfx/nitro_off.wav", -4.0, 1.0)
	_was_boosting = boosting

	if nitro >= 0.99 and not _was_nitro_full:
		_play_ui("ui/ui_event_positive.wav", -5.0, 1.15)
	_was_nitro_full = nitro >= 0.99


func _on_car_shift(_new_gear: int) -> void:
	_shift_dip_timer = 0.075


func _on_car_backfire(strength: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_backfire_ms < 190:
		return
	_last_backfire_ms = now
	# Crisp muted exhaust crackle built exclusively from NFS17 sfx assets.
	var vol := lerpf(-17.5, -12.5, clampf(strength, 0.0, 1.0))
	_play_sfx("sfx/bottom_out_1.wav", vol, randf_range(1.42, 1.66))


func _on_car_impact(intensity: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _last_impact_ms < 95:
		return
	_last_impact_ms = now
	var clip := "sfx/impact_car_light_1.wav"
	if intensity >= 0.68:
		clip = "sfx/impact_car_heavy_1.wav"
	elif intensity >= 0.34:
		clip = "sfx/impact_car_medium_1.wav" if (now % 2 == 0) else "sfx/impact_car_medium_2.wav"
	else:
		clip = "sfx/impact_car_light_1.wav" if (now % 2 == 0) else "sfx/impact_car_light_2.wav"
	_play_sfx(clip, linear_to_db(clampf(0.35 + intensity * 0.65, 0.25, 1.0)), randf_range(0.94, 1.06))


func _play_sfx(rel_path: String, vol_db: float = -3.0, pitch: float = 1.0) -> void:
	var st := _load_stream(rel_path)
	if st == null or _sfx_pool.is_empty():
		return
	var p := _sfx_pool[_sfx_pool_idx]
	_sfx_pool_idx = (_sfx_pool_idx + 1) % _sfx_pool.size()
	p.stream = st
	p.volume_db = vol_db
	p.pitch_scale = pitch
	p.play()


func _play_ui(rel_path: String, vol_db: float = -2.0, pitch: float = 1.0) -> void:
	var st := _load_stream(rel_path)
	if st == null or _ui_pool.is_empty():
		return
	var p := _ui_pool[_ui_pool_idx]
	_ui_pool_idx = (_ui_pool_idx + 1) % _ui_pool.size()
	p.stream = st
	p.volume_db = vol_db
	p.pitch_scale = pitch
	p.play()


func play_ui_click() -> void:
	_play_ui("ui/ui_generic_press.wav", -2.5, 1.0)


func play_ui_back() -> void:
	_play_ui("ui/ui_generic_back.wav", -2.5, 1.0)


func play_ui_swipe() -> void:
	_play_ui("ui/ui_swipe_change.wav", -3.5, 1.0)


func play_boot_ready() -> void:
	_play_ui("ui/ui_event_menu_in.wav", -2.0, 1.04)


## Enables/disables NFS17-style pre-start music ducking & low-pass intro filter.
## Releasing on GO! swells the BGM cleanly back to full brightness and drive energy.
func set_countdown_ducking(active: bool) -> void:
	_countdown_ducking = active
	if active:
		var music_idx := AudioServer.get_bus_index(BUS_MUSIC)
		if music_idx >= 0 and _music_lpf != null and _music_lpf_idx >= 0:
			AudioServer.set_bus_effect_enabled(music_idx, _music_lpf_idx, true)


## Layered NFS17 race start countdown cues:
##   3 / 2 / 1: crisp motorsport digital light tone + escalating Fairhaven industrial lock pulse
##   0 (GO!):   musical fifth-up green-light ping + checkpoint shimmer + award impact slam + cutscene_out sub-drop
func play_countdown_step(step: int) -> void:
	if step <= 0:
		_play_ui("ui/ui_btn_generic_01.wav", -1.2, 1.498)
		_play_ui("ui/ui_checkpoint.wav", -0.5, 1.04)
		_play_ui("ui/ui_event_award.wav", -1.8, 1.06)
		_play_sfx("sfx/cutscene_out.wav", -3.0, 1.00)
	elif step == 1:
		_play_ui("ui/ui_btn_generic_01.wav", -0.4, 1.00)
		_play_ui("ui/ui_event_select.wav", -5.5, 1.02)
	elif step == 2:
		_play_ui("ui/ui_btn_generic_01.wav", -0.8, 1.00)
		_play_ui("ui/ui_generic_continue.wav", -5.0, 1.00)
	else:
		_play_ui("ui/ui_btn_generic_01.wav", -1.2, 1.00)
		_play_ui("ui/ui_generic_continue.wav", -6.0, 0.96)


func play_countdown_tick(is_go: bool) -> void:
	play_countdown_step(0 if is_go else 2)


func play_finish(won: bool) -> void:
	if won:
		_play_ui("ui/ui_checkpoint.wav", -1.0, 1.05)
		_play_sfx("sfx/cutscene_out.wav", -5.5, 0.98)
	else:
		_play_ui("ui/ui_event_failed.wav", -2.0, 1.0)


func play_finish_overlay_in(won: bool) -> void:
	_play_ui("ui/ui_event_menu_in.wav", -2.5, 1.02)
	if won:
		_play_ui("ui/ui_event_award.wav", -5.0, 1.02)
