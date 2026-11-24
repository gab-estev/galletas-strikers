extends Node
## Autoload «SoundSynth»: audio 100 % procedural, sin archivos .wav/.ogg.
##   · Ambiente del estadio (público + zumbido de la valla) generado EN TIEMPO REAL con AudioStreamGenerator;
##     su intensidad sigue la emoción del partido (goles, ocasiones).
##   · Efectos (silbatos, patadas, placajes, descargas, explosiones, carga de tiro, disparo potenciado…)
##     sintetizados una vez al arrancar y guardados como AudioStreamWAV en memoria, que el motor reproduce
##     sin coste de CPU. Los del partido suenan en 3D (panorama según la posición en el campo).

const SR := 22050

var _bank := {}                       # nombre -> Array[AudioStreamWAV]
var _queue: Array = []
var _total := 0
var _p2d: Array = []
var _p3d: Array = []
var _i2d := 0
var _i3d := 0
var _rng := RandomNumberGenerator.new()
var master_db := 0.0

# ambiente en tiempo real
var _amb_player: AudioStreamPlayer
var _amb_pb: AudioStreamGeneratorPlayback
var _amb_on := false
var _excite := 0.0
var _excite_s := 0.0
var _n1 := 0.0
var _n2 := 0.0
var _n3 := 0.0
var _lfo := 0.0
var _lfo_t := 0.0
var _hum_ph := 0.0
var _amb_gain := 0.0

const RECIPES := {
	"whistle_short": 1, "whistle_long": 1, "whistle_final": 1, "kick_soft": 2, "kick_hard": 2, "kick_lob": 1,
	"shot_release": 1, "shot_charge": 1, "hyper_charge": 1, "hyper_shot": 1, "signature_charge": 1, "power_shot": 1,
	"tackle_quick": 2, "tackle_strong": 1, "fence_zap": 2, "spark": 2, "explosion": 1, "goal": 1,
	"crowd_cheer": 1, "crowd_groan": 1, "item_pickup": 1, "item_use": 1, "missile_launch": 1, "shield_up": 1,
	"shield_hit": 1, "trap_set": 1, "trap_trigger": 1, "turbo": 1, "dodge": 1, "perfect_dodge": 1,
	"orb_spawn": 1, "orb_pickup": 1, "sync_tick": 1, "sync_hit": 1, "sync_fail": 1, "save_block": 1,
	"post_hit": 1, "net_hit": 1, "bounce": 1, "menu_move": 1, "menu_select": 1, "menu_back": 1,
	"beep_low": 1, "beep_high": 1,
}
const VOLUMES := {"shot_charge": 0.6, "crowd_cheer": 0.8, "sync_tick": 0.5, "menu_move": 0.6, "bounce": 0.6}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.seed = 1234
	for i in 8:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_p2d.append(p)
	for i in 20:
		var p3 := AudioStreamPlayer3D.new()
		p3.unit_size = 30.0
		p3.max_db = 3.0
		p3.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p3.panning_strength = 1.2
		add_child(p3)
		_p3d.append(p3)
	_amb_player = AudioStreamPlayer.new()
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = SR
	gen.buffer_length = 0.2
	_amb_player.stream = gen
	_amb_player.volume_db = -4.0
	add_child(_amb_player)
	for k in RECIPES:
		for v in RECIPES[k]:
			_queue.append([k, v])
	_total = _queue.size()


# =============================================================================== API
## Sintetiza el siguiente sonido pendiente. Devuelve el progreso 0..1 (1 = todo listo).
func build_next(count := 1) -> float:
	for i in count:
		if _queue.is_empty():
			break
		var it: Array = _queue.pop_front()
		_rng.seed = hash(it[0]) + int(it[1]) * 7919
		var data: PackedFloat32Array = call("_r_" + str(it[0]), int(it[1]))
		if not _bank.has(it[0]):
			_bank[it[0]] = []
		_bank[it[0]].append(_to_wav(data))
	return 1.0 - float(_queue.size()) / maxf(1.0, _total)


func is_ready() -> bool:
	return _queue.is_empty()


func build_all() -> void:
	while not _queue.is_empty():
		build_next(4)


## Reproduce un efecto. Con `pos` (Vector3) suena en 3D en ese punto del campo.
func play(name_: String, volume := 1.0, pos: Variant = null) -> void:
	if not _bank.has(name_):
		return
	var arr: Array = _bank[name_]
	var stream: AudioStreamWAV = arr[_rng.randi() % arr.size()]
	var db := linear_to_db(maxf(0.0001, volume * VOLUMES.get(name_, 1.0))) + master_db
	if pos is Vector3 and get_viewport().get_camera_3d() != null:
		var p3: AudioStreamPlayer3D = _p3d[_i3d]
		_i3d = (_i3d + 1) % _p3d.size()
		p3.stream = stream
		p3.global_position = pos
		p3.volume_db = db
		p3.play()
	else:
		var p: AudioStreamPlayer = _p2d[_i2d]
		_i2d = (_i2d + 1) % _p2d.size()
		p.stream = stream
		p.volume_db = db
		p.play()


func stop(name_: String) -> void:
	if not _bank.has(name_):
		return
	for p in _p2d + _p3d:
		if p.playing and _bank[name_].has(p.stream):
			p.stop()


func stop_all() -> void:
	for p in _p2d + _p3d:
		p.stop()


func set_excitement(e: float) -> void:
	_excite = clampf(e, 0.0, 1.0)


func start_ambience() -> void:
	_amb_on = true
	if not _amb_player.playing:
		_amb_player.play()
		_amb_pb = _amb_player.get_stream_playback() as AudioStreamGeneratorPlayback


func stop_ambience() -> void:
	_amb_on = false


# =============================================================================== ambiente en tiempo real
func _process(delta: float) -> void:
	if _amb_pb == null:
		return
	var target := 1.0 if _amb_on and not get_tree().paused else (0.35 if _amb_on else 0.0)
	var n := _amb_pb.get_frames_available()
	if n <= 0:
		return
	var buf := PackedVector2Array()
	buf.resize(n)
	var dt := 1.0 / SR
	for i in n:
		_amb_gain += (target - _amb_gain) * 0.0004
		_excite_s += (_excite - _excite_s) * 0.0002
		_lfo_t -= dt
		if _lfo_t <= 0.0:
			_lfo_t = 0.4
			_lfo = _rng.randf()
		var w := _rng.randf() * 2.0 - 1.0
		_n1 += (w - _n1) * (0.05 + 0.08 * _excite_s)    # rumor del público (paso bajo)
		_n2 += (_n1 - _n2) * 0.2
		_n3 += (w - _n3) * 0.6                           # “siseo” de voces lejanas
		var crowd := _n2 * (0.55 + 0.25 * _lfo + 0.9 * _excite_s) * 2.2 + (_n3 - _n2) * 0.12 * (0.3 + _excite_s)
		_hum_ph = fmod(_hum_ph + 100.0 * dt, 1.0)
		var hum := sin(TAU * _hum_ph) * 0.03 + sin(TAU * _hum_ph * 2.0) * 0.018 + sin(TAU * _hum_ph * 3.0) * 0.01
		var s := (crowd + hum) * _amb_gain
		buf[i] = Vector2(s, s * 0.97)
	_amb_pb.push_buffer(buf)


# =============================================================================== primitivas de síntesis
func _n(dur: float) -> int:
	return maxi(1, int(dur * SR))


func _zeros(dur: float) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(_n(dur))
	return a


## Oscilador con barrido exponencial f0 -> f1. wave: sine | square | saw | tri.
func _osc(f0: float, f1: float, dur: float, wave := "sine", curve := 1.0, vib := 0.0, vib_rate := 6.0) -> PackedFloat32Array:
	var n := _n(dur)
	var a := PackedFloat32Array()
	a.resize(n)
	var ph := 0.0
	var ratio := f1 / f0
	for i in n:
		var u := pow(float(i) / n, curve)
		var f := f0 * pow(ratio, u) * (1.0 + vib * sin(TAU * vib_rate * i / SR))
		ph = fmod(ph + f / SR, 1.0)
		match wave:
			"square":
				a[i] = 1.0 if ph < 0.5 else -1.0
			"saw":
				a[i] = 2.0 * ph - 1.0
			"tri":
				a[i] = 4.0 * absf(ph - 0.5) - 1.0
			_:
				a[i] = sin(TAU * ph)
	return a


func _noise(dur: float) -> PackedFloat32Array:
	var n := _n(dur)
	var a := PackedFloat32Array()
	a.resize(n)
	for i in n:
		a[i] = _rng.randf() * 2.0 - 1.0
	return a


## Paso bajo de un polo con corte que va de c0 a c1 (Hz).
func _lp(a: PackedFloat32Array, c0: float, c1 := -1.0) -> PackedFloat32Array:
	if c1 < 0.0:
		c1 = c0
	var y := 0.0
	var n := a.size()
	var k := 0.0
	for i in n:
		if i % 32 == 0:
			var c := c0 * pow(c1 / c0, float(i) / n)
			k = 1.0 - exp(-TAU * c / SR)
		y += (a[i] - y) * k
		a[i] = y
	return a


func _hp(a: PackedFloat32Array, c: float) -> PackedFloat32Array:
	var k := exp(-TAU * c / SR)
	var y := 0.0
	var xp := 0.0
	for i in a.size():
		var x := a[i]
		y = k * (y + x - xp)
		xp = x
		a[i] = y
	return a


## Envolvente: ataque lineal + caída exponencial (tau) + fundido final.
func _env(a: PackedFloat32Array, tau: float, attack := 0.003, release := 0.01) -> PackedFloat32Array:
	var n := a.size()
	var na := _n(attack)
	var nr := _n(release)
	for i in n:
		var e := exp(-(float(i) / SR) / tau)
		if i < na:
			e *= float(i) / na
		if i > n - nr:
			e *= float(n - i) / nr
		a[i] *= e
	return a


## Envolvente de meseta (ataque, sostenido, salida).
func _env_ar(a: PackedFloat32Array, attack: float, release: float) -> PackedFloat32Array:
	var n := a.size()
	var na := _n(attack)
	var nr := _n(release)
	for i in n:
		var e := 1.0
		if i < na:
			e = float(i) / na
		if i > n - nr:
			e = minf(e, float(n - i) / nr)
		a[i] *= e
	return a


func _mix(dst: PackedFloat32Array, src: PackedFloat32Array, t0 := 0.0, gain := 1.0) -> PackedFloat32Array:
	var off := int(t0 * SR)
	if off + src.size() > dst.size():
		dst.resize(off + src.size())
	for i in src.size():
		dst[off + i] += src[i] * gain
	return dst


func _mul(a: PackedFloat32Array, b: PackedFloat32Array) -> PackedFloat32Array:
	for i in mini(a.size(), b.size()):
		a[i] *= b[i]
	return a


func _clip(a: PackedFloat32Array, drive := 1.5) -> PackedFloat32Array:
	for i in a.size():
		a[i] = tanh(a[i] * drive)
	return a


func _crackle(dur: float, density: float, decay := 0.004) -> PackedFloat32Array:
	var a := _zeros(dur)
	var count := int(density * dur)
	var tail := _n(decay * 6.0)
	for c in count:
		var start := _rng.randi() % a.size()
		var amp := _rng.randf_range(0.3, 1.0) * (1.0 if _rng.randf() < 0.5 else -1.0)
		for j in tail:
			if start + j >= a.size():
				break
			a[start + j] += amp * (_rng.randf() * 2.0 - 1.0) * exp(-float(j) / (decay * SR))
	return a


func _thump(f0: float, f1: float, dur: float, tau: float) -> PackedFloat32Array:
	return _env(_osc(f0, f1, dur, "sine", 0.5), tau)


func _bell(f: float, dur: float, tau: float) -> PackedFloat32Array:
	var a := _env(_osc(f, f, dur), tau)
	_mix(a, _env(_osc(f * 2.0, f * 2.0, dur), tau * 0.7), 0.0, 0.4)
	_mix(a, _env(_osc(f * 3.0, f * 3.0, dur), tau * 0.5), 0.0, 0.2)
	return a


func _whistle(dur: float) -> PackedFloat32Array:
	var tone := _osc(2850.0, 2850.0, dur, "sine", 1.0, 0.012, 5.5)
	var n := tone.size()
	for i in n:
		tone[i] *= 0.55 + 0.45 * sin(TAU * 34.0 * i / SR)     # la bolita del silbato
	_mix(tone, _hp(_noise(dur), 2200.0), 0.0, 0.25)
	return _env_ar(tone, 0.012, 0.07)


func _to_wav(a: PackedFloat32Array, peak := 0.9) -> AudioStreamWAV:
	var m := 0.0
	for v in a:
		m = maxf(m, absf(v))
	var g := peak / m if m > 1e-6 else 1.0
	var bytes := PackedByteArray()
	bytes.resize(a.size() * 2)
	for i in a.size():
		bytes.encode_s16(i * 2, int(clampf(a[i] * g, -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = SR
	w.stereo = false
	w.data = bytes
	return w


# =============================================================================== recetas
func _r_whistle_short(_v: int) -> PackedFloat32Array:
	return _whistle(0.35)


func _r_whistle_long(_v: int) -> PackedFloat32Array:
	return _whistle(0.85)


func _r_whistle_final(_v: int) -> PackedFloat32Array:
	var a := _zeros(2.2)
	_mix(a, _whistle(0.38), 0.0)
	_mix(a, _whistle(0.38), 0.5)
	_mix(a, _whistle(1.0), 1.0)
	return a


func _r_kick_soft(v: int) -> PackedFloat32Array:
	var a := _thump(185.0 - 12.0 * v, 60.0, 0.2, 0.05)
	_mix(a, _env(_hp(_noise(0.04), 2000.0), 0.007), 0.0, 0.45)
	return a


func _r_kick_hard(v: int) -> PackedFloat32Array:
	var a := _thump(240.0 - 15.0 * v, 48.0, 0.34, 0.09)
	_mix(a, _env(_osc(55, 55, 0.34), 0.12), 0.0, 0.5)
	_mix(a, _env(_lp(_hp(_noise(0.09), 500.0), 3500.0), 0.018), 0.0, 0.8)
	return _clip(a, 1.4)


func _r_kick_lob(v: int) -> PackedFloat32Array:
	var a := _r_kick_soft(v)
	_mix(a, _env(_osc(280, 720, 0.22), 0.1), 0.02, 0.22)
	return a


func _r_shot_release(_v: int) -> PackedFloat32Array:
	var a := _env(_lp(_noise(0.5), 6000.0, 500.0), 0.14, 0.01)
	_mix(a, _thump(210, 40, 0.3, 0.08), 0.0, 0.9)
	return a


func _r_shot_charge(_v: int) -> PackedFloat32Array:
	var d := 1.3
	var a := _osc(110, 1100, d, "saw", 1.4)
	var n := a.size()
	for i in n:
		var u := float(i) / n
		a[i] *= (0.62 + 0.38 * sin(TAU * (4.0 + 20.0 * u) * i / SR)) * pow(0.15 + 0.85 * u, 1.3)
	return _lp(a, 500.0, 6000.0)


func _r_hyper_charge(_v: int) -> PackedFloat32Array:
	var d := 3.0
	var a := _lp(_osc(55, 55, d, "saw"), 280.0)
	var riser := _lp(_osc(180, 2600, d, "saw", 1.6), 300.0, 5000.0)
	var n := riser.size()
	for i in n:
		riser[i] *= pow(float(i) / n, 2.0) * 0.5
	_mix(a, riser)
	var t := 0.0
	while t < d - 0.2:
		_mix(a, _thump(90, 38, 0.16, 0.05), t, 0.9 * (0.5 + 0.5 * t / d))
		t += maxf(0.28, 0.55 - 0.09 * t)
	return a


func _r_signature_charge(_v: int) -> PackedFloat32Array:
	var a := _env_ar(_lp(_noise(0.7), 300.0, 4500.0), 0.3, 0.08)
	_mix(a, _env_ar(_osc(220, 1320, 0.7, "saw", 1.3), 0.25, 0.1), 0.0, 0.35)
	return a


func _r_power_shot(_v: int) -> PackedFloat32Array:
	var d := 1.1
	var a := _env(_lp(_noise(d), 7000.0, 300.0), 0.35, 0.005)
	_mix(a, _thump(120, 28, d, 0.28), 0.0, 1.4)
	_mix(a, _env_ar(_osc(400, 2400, 0.25, "saw"), 0.01, 0.1), 0.0, 0.35)
	_mix(a, _env(_hp(_crackle(d, 140, 0.003), 900.0), 0.4), 0.0, 0.6)
	return _clip(a, 1.3)


func _r_hyper_shot(_v: int) -> PackedFloat32Array:
	var d := 1.6
	var a := _env(_lp(_noise(d), 7000.0, 300.0), 0.5, 0.01)
	_mix(a, _thump(95, 24, d, 0.35), 0.0, 1.2)
	_mix(a, _env(_hp(_crackle(d, 160, 0.0025), 900.0), 0.5), 0.0, 0.5)
	_mix(a, _env_ar(_osc(350, 2200, 0.28, "saw"), 0.01, 0.1), 0.0, 0.5)
	return _clip(a, 1.3)


func _r_tackle_quick(v: int) -> PackedFloat32Array:
	var a := _thump(155.0 - 8.0 * v, 48.0, 0.2, 0.045)
	_mix(a, _env(_lp(_hp(_noise(0.14), 700.0), 3500.0), 0.03), 0.0, 0.55)
	return a


func _r_tackle_strong(_v: int) -> PackedFloat32Array:
	var a := _thump(105, 30, 0.7, 0.13)
	_mix(a, _env(_hp(_noise(0.1), 1500.0), 0.02), 0.0, 0.9)
	_mix(a, _env(_lp(_noise(0.45), 380.0), 0.14), 0.02, 2.4)
	return _clip(a, 1.2)


func _r_fence_zap(v: int) -> PackedFloat32Array:
	var d := 0.9
	var buzz := _osc(190, 95, d, "saw")
	var mod := _osc(55.0 + 5.0 * v, 55.0 + 5.0 * v, d)
	for i in buzz.size():
		buzz[i] *= 0.6 + 0.4 * mod[i]
	_env(_clip(buzz, 2.2), 0.32, 0.004)
	_mix(buzz, _env(_hp(_crackle(d, 260, 0.0022), 700.0), 0.45), 0.0, 1.4)
	_mix(buzz, _env(_osc(5200, 320, 0.28, "saw", 0.6), 0.09), 0.0, 0.7)
	return buzz


func _r_spark(_v: int) -> PackedFloat32Array:
	return _env(_hp(_crackle(0.2, 380, 0.0016), 2500.0), 0.06)


func _r_explosion(_v: int) -> PackedFloat32Array:
	var d := 2.2
	var a := _env(_lp(_lp(_noise(d), 4200.0, 70.0), 2000.0), 0.55, 0.004)
	_mix(a, _thump(70, 22, d, 0.5), 0.0, 1.5)
	_mix(a, _env(_lp(_crackle(d, 90, 0.004), 5000.0), 0.9), 0.0, 1.0)
	return _clip(a, 1.3)


func _r_goal(_v: int) -> PackedFloat32Array:
	var d := 1.7
	var horn := _zeros(d)
	for f in [277.18, 349.23, 415.30]:
		_mix(horn, _osc(f, f, d, "saw"), 0.0, 0.4)
		_mix(horn, _osc(f * 1.004, f * 1.004, d, "saw"), 0.0, 0.3)
	_env_ar(_lp(horn, 3200.0), 0.03, 0.35)
	var a := _zeros(3.4)
	_mix(a, _clip(horn, 1.4), 0.0, 0.8)
	var notes := [523.25, 659.25, 783.99, 1046.5]
	for i in notes.size():
		_mix(a, _env_ar(_osc(notes[i], notes[i], 0.14, "square"), 0.004, 0.05), 0.2 + i * 0.11, 0.25)
	for f in [523.25, 659.25, 783.99]:
		_mix(a, _env_ar(_osc(f, f, 0.8, "square"), 0.005, 0.4), 0.66, 0.2)
	_mix(a, _r_crowd_cheer(0), 0.15, 0.8)
	return a


func _r_crowd_cheer(_v: int) -> PackedFloat32Array:
	var d := 3.6
	var a := _lp(_hp(_noise(d), 260.0), 3000.0)
	for k in 12:
		var f0 := _rng.randf_range(190.0, 340.0)
		var t0 := _rng.randf_range(0.0, d * 0.45)
		var dd := minf(_rng.randf_range(0.6, 1.8), d - t0 - 0.05)
		_mix(a, _env_ar(_lp(_hp(_osc(f0, f0 * 0.95, dd, "saw", 1.0, 0.03, 5.0), 500.0), 1400.0), 0.2, 0.4), t0, 0.5)
	_mix(a, _hp(_crackle(d, 140, 0.003), 1200.0), 0.0, 0.5)
	var n := a.size()
	for i in n:
		var u := float(i) / n
		a[i] *= sin(PI * minf(1.0, u / 0.35) * 0.5) * (1.0 if u < 0.6 else cos((u - 0.6) / 0.4 * PI * 0.5))
	return a


func _r_crowd_groan(_v: int) -> PackedFloat32Array:
	var d := 1.8
	var a := _lp(_hp(_noise(d), 300.0), 900.0, 380.0)
	_mix(a, _lp(_osc(260, 170, d, "saw"), 900.0, 380.0), 0.0, 0.8)
	return _env_ar(a, 0.35, 0.9)


func _r_item_pickup(_v: int) -> PackedFloat32Array:
	var a := _zeros(0.7)
	var notes := [660.0, 880.0, 1108.7, 1318.5]
	for i in notes.size():
		_mix(a, _bell(notes[i], 0.35, 0.12), i * 0.06, 0.5)
	return a


func _r_item_use(_v: int) -> PackedFloat32Array:
	var a := _env_ar(_lp(_hp(_noise(0.5), 400.0), 600.0, 3500.0), 0.08, 0.3)
	_mix(a, _bell(1000, 0.4, 0.1), 0.05, 0.4)
	return a


func _r_missile_launch(_v: int) -> PackedFloat32Array:
	var a := _env_ar(_lp(_hp(_noise(1.0), 300.0), 600.0, 2600.0), 0.15, 0.5)
	_mix(a, _thump(160, 40, 0.35, 0.1), 0.0, 0.9)
	_mix(a, _env_ar(_osc(500, 1700, 1.0), 0.05, 0.5), 0.0, 0.15)
	return a


func _r_shield_up(_v: int) -> PackedFloat32Array:
	var a := _zeros(0.9)
	for f in [440.0, 554.4, 659.3, 880.0]:
		_mix(a, _osc(f, f, 0.9, "sine", 1.0, 0.006, 6.0), 0.0, 0.25)
	_env_ar(a, 0.25, 0.5)
	_mix(a, _bell(2637, 0.6, 0.25), 0.1, 0.25)
	return a


func _r_shield_hit(_v: int) -> PackedFloat32Array:
	var a := _bell(1760, 0.5, 0.15)
	_mix(a, _env(_osc(4224, 4224, 0.5), 0.1), 0.0, 0.3)
	return a


func _r_trap_set(_v: int) -> PackedFloat32Array:
	return _env(_osc(300, 120, 0.35, "sine", 1.0, 0.4, 35.0), 0.1)


func _r_trap_trigger(_v: int) -> PackedFloat32Array:
	var a := _env(_lp(_osc(700, 90, 0.8, "square", 1.0, 0.25, 18.0), 1200.0), 0.3)
	_mix(a, _env(_lp(_hp(_noise(0.15), 200.0), 2500.0), 0.04), 0.0, 0.8)
	return a


func _r_turbo(_v: int) -> PackedFloat32Array:
	var a := _env_ar(_lp(_hp(_noise(0.9), 200.0), 400.0, 5000.0), 0.45, 0.35)
	_mix(a, _env_ar(_lp(_osc(150, 1400, 0.9, "saw", 1.3), 3500.0), 0.45, 0.35), 0.0, 0.35)
	return a


func _r_dodge(_v: int) -> PackedFloat32Array:
	return _env_ar(_lp(_hp(_noise(0.22), 600.0), 1000.0, 3800.0), 0.02, 0.12)


func _r_perfect_dodge(_v: int) -> PackedFloat32Array:
	var a := _r_dodge(0)
	_mix(a, _bell(1318.5, 0.5, 0.14), 0.05, 0.5)
	_mix(a, _bell(1975.5, 0.5, 0.1), 0.05, 0.35)
	return a


func _r_orb_spawn(_v: int) -> PackedFloat32Array:
	var a := _osc(400, 1600, 1.4, "sine", 1.2, 0.0)
	for i in a.size():
		a[i] *= 0.6 + 0.4 * sin(TAU * 9.0 * i / SR)
	_mix(a, _osc(800, 3200, 1.4, "sine", 1.2), 0.0, 0.3)
	return _env_ar(a, 0.6, 0.5)


func _r_orb_pickup(_v: int) -> PackedFloat32Array:
	var a := _zeros(1.4)
	_mix(a, _env_ar(_lp(_osc(200, 1760, 0.9, "saw", 1.5), 600.0, 6000.0), 0.01, 0.2), 0.0, 0.7)
	for f in [523.25, 659.25, 783.99, 1046.5]:
		_mix(a, _bell(f, 0.8, 0.3), 0.55, 0.28)
	return a


func _r_sync_tick(_v: int) -> PackedFloat32Array:
	return _env(_osc(1900, 1900, 0.04), 0.008)


func _r_sync_hit(_v: int) -> PackedFloat32Array:
	var a := _bell(1568, 0.6, 0.2)
	_mix(a, _bell(2093, 0.6, 0.18), 0.0, 0.8)
	_mix(a, _thump(120, 60, 0.15, 0.05), 0.0, 0.8)
	return a


func _r_sync_fail(_v: int) -> PackedFloat32Array:
	var a := _lp(_osc(110, 110, 0.4, "square", 1.0, 0.3, 30.0), 600.0)
	return _env(a, 0.18)


func _r_save_block(_v: int) -> PackedFloat32Array:
	var a := _thump(130, 70, 0.15, 0.04)
	_mix(a, _env(_lp(_hp(_noise(0.07), 900.0), 4500.0), 0.012), 0.0, 0.9)
	return a


func _r_post_hit(_v: int) -> PackedFloat32Array:
	var a := _zeros(1.2)
	var parts := [[1.0, 1.0], [2.76, 0.7], [5.4, 0.5], [8.93, 0.35]]
	for i in parts.size():
		var f: float = 520.0 * parts[i][0]
		_mix(a, _env(_osc(f, f, 1.2), 0.35 / (1.0 + 0.4 * i)), 0.0, parts[i][1])
	return a


func _r_net_hit(_v: int) -> PackedFloat32Array:
	var a := _env(_lp(_hp(_noise(0.5), 150.0), 1400.0), 0.12, 0.01)
	_mix(a, _thump(100, 60, 0.2, 0.06), 0.0, 0.5)
	return a


func _r_bounce(_v: int) -> PackedFloat32Array:
	return _thump(210, 95, 0.1, 0.03)


func _r_menu_move(_v: int) -> PackedFloat32Array:
	return _env(_osc(880, 880, 0.05), 0.012)


func _r_menu_select(_v: int) -> PackedFloat32Array:
	var a := _env_ar(_osc(660, 660, 0.07), 0.003, 0.03)
	_mix(a, _env_ar(_osc(990, 990, 0.12), 0.003, 0.08), 0.06)
	return a


func _r_menu_back(_v: int) -> PackedFloat32Array:
	var a := _env_ar(_osc(660, 660, 0.07), 0.003, 0.03)
	_mix(a, _env_ar(_osc(440, 440, 0.1), 0.003, 0.07), 0.06)
	return a


func _r_beep_low(_v: int) -> PackedFloat32Array:
	return _env_ar(_osc(880, 880, 0.22), 0.005, 0.05)


func _r_beep_high(_v: int) -> PackedFloat32Array:
	var a := _osc(1320, 1320, 0.5)
	_mix(a, _osc(2640, 2640, 0.5), 0.0, 0.3)
	return _env_ar(a, 0.005, 0.2)
