class_name MatchManager
extends Node3D
## Partido 5v5: flujo (saque, juego, gol, final, gol de oro), lectura del mando, habilidades (pase, globo,
## tiro cargado, disparo potenciado con animación del líder, placajes, esquivas), objetos y cajas, Orbe e
## Hyper Strike (cámara lenta con Engine.time_scale, medidor y duelo de botones), porteros automáticos,
## cámara dinámica y traducción de eventos a partículas y sonido.
##
## Se configura con `config` ANTES de añadirlo al árbol (ui_hud.gd lo hace). Si se ejecuta match.tscn
## directamente, usa la selección guardada en GameData.

signal match_event(name: String, data: Dictionary)
signal match_finished(result: Dictionary)

const GD := preload("res://scripts/game_data.gd")
const R_BALL := GD.BALL_RADIUS
const GATE := GD.GOAL_HALF
const FORMATION := {"defender": Vector2(-22, 0), "mid": Vector2(-8, 9), "forward": Vector2(6, -9), "leader": Vector2(1, 8)}


class Team:
	extends RefCounted
	var tdef: Dictionary
	var side := 1
	var gear: Dictionary
	var is_human := false
	var level_name := ""
	var level: Dictionary
	var players: Array = []
	var keeper: Footballer
	var opponent: Team
	var controlled: Footballer
	var score := 0
	var hyper_t := 0.0
	var shots := 0

	func attack_x() -> float:
		return side * GD.HALF_L

	func own_x() -> float:
		return -side * GD.HALF_L

	func everyone() -> Array:
		return players + [keeper]


class Projectile:
	extends RefCounted
	var kind := ""
	var owner_p: Footballer
	var pos := Vector3.ZERO
	var vel := Vector3.ZERO
	var life := 5.0
	var fuse := 0.0
	var target: Footballer
	var dead := false
	var node: Node3D


## Configuración del partido (equipos, equipamiento, niveles, duración, gol de oro, semilla).
var config: Dictionary = {}
## true = la simulación la avanza un test llamando a step(); false = _process.
var external_drive := false
var visuals := true

var teams: Array = []
var players: Array = []
var keepers: Array = []
var everyone: Array = []
var ball: Ball
var fx: FX
var stadium: StadiumBuilder
var ai: AIController
var cam: Camera3D

var state := "countdown"            # countdown | playing | meter | duel | goal | finished
var clock := 0.0
var time_scale := 1.0
var duration := GD.MATCH_DURATION
var time_left := GD.MATCH_DURATION
var golden_goal := false
var overtime := false
var countdown_t := GD.KICKOFF_COUNTDOWN
var _cd_last := -1
var goal_t := 0.0
var last_scorer: Footballer
var conceding: Team
var kicking_team: Team
var winner: Team
var _end_after_goal := false
var boxes: Array = []                # {x, z, active, t, node}
var orb: Dictionary = {}             # vacío = sin orbe
var orb_timer := 20.0
var _orb_node: Node3D
var projectiles: Array = []
var sync: Dictionary = {}            # medidor del Hyper Strike
var duel: Dictionary = {}
var rng := RandomNumberGenerator.new()
var hi := Footballer.Intent.new()   # entrada humana del frame
var _signature: Dictionary = {}     # disparo potenciado en curso {player, charge, hyper}
var _bolt_t := 0.0
var _finished_t := 0.0
var _finished_sent := false

# cámara
var _cfx := 0.0
var _cfz := 0.0
var _zoom := 1.0
var _fov := GD.CAMERA_FOV
var _shake := 0.0
var _focus: Footballer
var _focus_t := 0.0


# =============================================================================== montaje
func _ready() -> void:
	fx = get_node_or_null("FX") as FX
	stadium = get_node_or_null("Stadium") as StadiumBuilder
	ball = get_node_or_null("Ball") as Ball
	ai = get_node_or_null("AI") as AIController
	cam = get_node_or_null("Camera3D") as Camera3D
	if fx == null:
		fx = FX.new()
		add_child(fx)
	if stadium == null:
		stadium = StadiumBuilder.new()
		add_child(stadium)
	if ball == null:
		ball = Ball.new()
		add_child(ball)
	if ai == null:
		ai = AIController.new()
		add_child(ai)
	if cam == null:
		cam = Camera3D.new()
		add_child(cam)
	stadium.setup(fx)
	cam.fov = GD.CAMERA_FOV
	cam.current = true
	var c := config
	if c.is_empty():
		c = {"team_a": GameData.team_id, "team_b": GameData.opp_id, "human_team": GameData.team_id,
			"gear_a": GameData.gear, "level_b": GameData.level}
	var ta: int = c.get("team_a", 0)
	var tb: int = c.get("team_b", 1)
	var human: int = c.get("human_team", -1)
	var ga: Dictionary = c.get("gear_a", GameData.default_gear())
	var gb: Dictionary = c.get("gear_b", GameData.default_gear())
	var la: String = c.get("level_a", GD.AI_TEAMMATE_LEVEL if human == ta else "Profesional")
	var lb: String = c.get("level_b", "Profesional")
	if human >= 0 and human == tb and human != ta:      # el humano siempre ataca hacia +X
		var tmp := ta
		ta = tb
		tb = tmp
		var tg := ga
		ga = gb
		gb = tg
		var tl := la
		la = lb
		lb = tl
	duration = c.get("duration", GD.MATCH_DURATION)
	time_left = duration
	golden_goal = c.get("golden_goal", false)
	if c.has("seed"):
		rng.seed = int(c["seed"])
	else:
		rng.randomize()
	teams = [_build_team(GameData.get_team(ta), 1, ga, human == ta, la),
		_build_team(GameData.get_team(tb), -1, gb, human == tb and human != ta, lb)]
	teams[0].opponent = teams[1]
	teams[1].opponent = teams[0]
	for t in teams:
		players += t.players
		keepers.append(t.keeper)
	everyone = players + keepers
	ball.ball_event.connect(_on_ball_event)
	orb_timer = rng.randf_range(GD.ORB_FIRST_SPAWN.x, GD.ORB_FIRST_SPAWN.y)
	_spawn_boxes()
	_place_kickoff(teams[0])
	ai.setup(self)
	_cfx = 0.0
	_update_camera(1.0)
	if visuals:
		SoundSynth.start_ambience()


func _exit_tree() -> void:
	Engine.time_scale = 1.0
	SoundSynth.stop_ambience()


func _build_team(tdef: Dictionary, side: int, gear: Dictionary, is_human: bool, level_name: String) -> Team:
	var t := Team.new()
	t.tdef = tdef
	t.side = side
	t.gear = gear
	t.is_human = is_human
	t.level_name = GD.AI_TEAMMATE_LEVEL if is_human else level_name
	t.level = GD.AI_LEVELS[t.level_name]
	var roster: Array = tdef["players"]
	for i in roster.size():
		var pd: Dictionary = roster[i]
		var f := Footballer.new()
		add_child(f)
		f.setup(pd, tdef, gear)
		f.team = t
		f.idx = i
		f.stats = GameData.final_stats(tdef, gear, f.is_leader)
		f.attrs = GameData.derive_attrs(f.stats, f.is_leader)
		f.ai_speed = t.level["velocidad"]
		var h: Vector2 = FORMATION[pd["role"]]
		f.home = Vector2(side * h.x, h.y)
		t.players.append(f)
	var k := Footballer.new()
	add_child(k)
	k.setup(tdef["keeper"], tdef, gear)
	k.team = t
	k.idx = 4
	k.stats = GameData.final_stats(tdef, gear, false)
	k.attrs = GameData.derive_attrs(k.stats, false)
	t.keeper = k
	t.controlled = t.players[0] if is_human else null
	return t


func human_team() -> Team:
	for t in teams:
		if t.is_human:
			return t
	return null


func emit(name_: String, data := {}) -> void:
	match_event.emit(name_, data)
	if visuals:
		_on_event(name_, data)


func _spawn_boxes() -> void:
	for i in GD.ITEM_BOXES_ON_FIELD:
		var bx := {"x": 0.0, "z": 0.0, "active": true, "t": 0.0, "node": null}
		boxes.append(bx)
		_move_box(bx)
		if visuals:
			bx["node"] = _make_box_node()


func _move_box(bx: Dictionary) -> void:
	var x := 0.0
	var z := 0.0
	for i in 20:
		x = rng.randf_range(-24, 24)
		z = rng.randf_range(-15, 15)
		var ok := Vector2(x, z).length() > 9.0
		for o in boxes:
			if o != bx and Vector2(x - o["x"], z - o["z"]).length() < 10.0:
				ok = false
		if ok:
			break
	bx["x"] = x
	bx["z"] = z


func _place_kickoff(kicking: Team) -> void:
	kicking_team = kicking
	for t in teams:
		for p in t.players:
			var f: Footballer = p
			var hu: float = f.home.x * t.side
			var u := hu if hu < -7.5 else -7.5
			var x: float = t.side * u
			var z: float = f.home.y
			if t == kicking and f.pdef["role"] == "leader":
				x = t.side * -1.8
				z = 0.0
			elif t == kicking and f.pdef["role"] == "forward":
				x = t.side * -6.5
				z = -7.0
			f.reset_dynamic()
			f.position = Vector3(x, 0, z)
			f.heading = rad_to_deg(atan2(t.side, 0.0))
		var k: Footballer = t.keeper
		k.reset_dynamic()
		k.position = Vector3(t.own_x() + t.side * 1.5, 0, 0)
		k.heading = rad_to_deg(atan2(t.side, 0.0))
		if t.is_human:
			t.controlled = t.players[0]
	ball.reset_at(Vector3(0, R_BALL, 0))
	for pr in projectiles:
		if pr.node:
			pr.node.queue_free()
	projectiles.clear()
	_signature = {}


# =============================================================================== bucle
func _process(delta: float) -> void:
	if external_drive:
		return
	var real := delta / maxf(Engine.time_scale, 0.001)
	step(real)


func step(dt_real: float) -> void:
	dt_real = minf(dt_real, 0.05)
	var target := GD.HYPER_SLOWMO if state == "meter" or state == "duel" else 1.0
	time_scale += (target - time_scale) * minf(1.0, dt_real * 9.0)
	if not external_drive:
		Engine.time_scale = time_scale
	var dt := dt_real * time_scale
	clock += dt
	_read_human()
	match state:
		"countdown":
			_step_countdown(dt_real)
			_step_world(dt, false)
		"playing":
			_step_world(dt, true)
			_tick_clock(dt)
		"meter":
			_step_meter(dt_real)
			_step_world(dt, true)
		"duel":
			_step_duel(dt_real)
			_step_world(dt, false)
		"goal":
			_step_goal(dt_real)
			_step_world(dt, false)
		"finished":
			_step_world(dt, false)
			_finished_t += dt_real
			if _finished_t > 4.0 and not _finished_sent:
				_finished_sent = true
				match_finished.emit(result())
	if visuals:
		_sync_visuals(dt, dt_real)


func result() -> Dictionary:
	var h := human_team()
	return {"team_a": teams[0].tdef["id"], "team_b": teams[1].tdef["id"], "score_a": teams[0].score,
		"score_b": teams[1].score, "shots_a": teams[0].shots, "shots_b": teams[1].shots,
		"human_index": teams.find(h) if h else -1, "winner": teams.find(winner) if winner else -1}


func _step_world(dt: float, ai_on: bool) -> void:
	if ai_on:
		ai.think_all(dt)
	else:
		for p in players:
			if p.charging != "hyper":
				p.inp.reset()
	for p in everyone:
		_update_player(p, dt)
	_separate_players()
	_update_ball(dt)
	_ball_pickups()
	_update_projectiles(dt)
	_update_boxes_orb(dt)
	for t in teams:
		t.hyper_t = maxf(0.0, t.hyper_t - dt)
		if t.is_human and ball.target != null and ball.holder == null:
			var q: Footballer = ball.target
			if q.team == t and Vector2(ball.position.x - q.position.x, ball.position.z - q.position.z).length() < 9.0:
				t.controlled = q
				ball.target = null


func _step_countdown(dt_real: float) -> void:
	countdown_t -= dt_real
	var n := ceili(countdown_t)
	if n != _cd_last and n > 0:
		_cd_last = n
		emit("countdown", {"n": n})
	if countdown_t <= 0.0:
		state = "playing"
		emit("whistle_start")


func _tick_clock(dt: float) -> void:
	time_left -= dt
	if time_left > 0.0:
		return
	time_left = 0.0
	if teams[0].score == teams[1].score and golden_goal and not overtime:
		overtime = true
		time_left = 60.0
		emit("golden_goal")
		return
	_finish()


func _finish() -> void:
	var a: Team = teams[0]
	var b: Team = teams[1]
	if a.score > b.score:
		winner = a
	elif b.score > a.score:
		winner = b
	else:
		winner = null
	state = "finished"
	Engine.time_scale = 1.0
	emit("whistle_final")
	for p in players:
		p.celebrate = winner != null and p.team == winner


func _step_goal(dt_real: float) -> void:
	goal_t -= dt_real
	if goal_t > 0.0:
		return
	if _end_after_goal:
		_finish()
		return
	_place_kickoff(conceding)
	state = "countdown"
	countdown_t = 2.0
	_cd_last = -1
	emit("whistle_short")


# =============================================================================== entrada humana
func _read_human() -> void:
	var h := human_team()
	if h == null or external_drive and not config.get("bot_human", false):
		return
	if not external_drive:
		var v := Input.get_vector("move_left", "move_right", "move_up", "move_down")
		hi.mx = v.x
		hi.mz = v.y
		hi.sprint = Input.is_action_pressed("sprint")
		hi.pass_p = Input.is_action_just_pressed("pass")
		hi.lob_p = Input.is_action_just_pressed("lob")
		hi.shoot_p = Input.is_action_just_pressed("shoot")
		hi.shoot_held = Input.is_action_pressed("shoot")
		hi.shoot_rel = Input.is_action_just_released("shoot")
		hi.item_p = Input.is_action_just_pressed("item")
		hi.dodge_p = Input.is_action_just_pressed("dodge")
	if state != "playing" and state != "meter":
		return
	var p: Footballer = h.controlled
	if hi.pass_p and state == "playing" and ball.holder != p:
		_switch_control(h)
		hi.pass_p = false
		p = h.controlled
	p.inp.copy_from(hi)


func _switch_control(t: Team) -> void:
	var best: Footballer = null
	var bd := 1e9
	for q in t.players:
		if q == t.controlled or q.air:
			continue
		var d := Vector2(q.position.x - ball.position.x, q.position.z - ball.position.z).length()
		if d < bd:
			bd = d
			best = q
	if best:
		t.controlled = best
		best.inp.reset()
		emit("switch", {"player": best})


# =============================================================================== jugadores
func _update_player(p: Footballer, dt: float) -> void:
	if p.is_keeper:
		_keeper_control(p, dt)
	p.has_ball = ball.holder == p
	p.no_ball_t = maxf(0.0, p.no_ball_t - dt)
	p.dodge_cd = maxf(0.0, p.dodge_cd - dt)
	p.fence_cd = maxf(0.0, p.fence_cd - dt)
	p.recover_t = maxf(0.0, p.recover_t - dt)
	p.boost_t = maxf(0.0, p.boost_t - dt)
	p.turbo_t = maxf(0.0, p.turbo_t - dt)
	p.shield_t = maxf(0.0, p.shield_t - dt)
	p.stun_t = maxf(0.0, p.stun_t - dt)
	p.save_cd = maxf(0.0, p.save_cd - dt)
	p.special_t = maxf(0.0, p.special_t - dt)
	p.dodge_age += dt
	if p.dodge_t > 0.0:
		p.dodge_t = maxf(0.0, p.dodge_t - dt)
	if p.air:
		p.vy += GD.GRAVITY * dt
		p.position += Vector3(p.vel.x * dt, p.vy * dt, p.vel.z * dt)
		if p.position.y <= 0.0:
			p.position.y = 0.0
			p.vy = 0.0
			p.air = false
			p.down_t = 0.55
			emit("land", {"x": p.position.x, "z": p.position.z})
		_bounds(p)
	elif p.down_t > 0.0 or p.stun_t > 0.0:
		p.down_t = maxf(0.0, p.down_t - dt)
		var damp := exp(-7.0 * dt)
		p.vel.x *= damp
		p.vel.z *= damp
		p.position.x += p.vel.x * dt
		p.position.z += p.vel.z * dt
		p.charging = ""
		p.charge = 0.0
		_bounds(p)
	elif p.special_t > 0.0:
		p.vel = Vector3.ZERO
	else:
		_active_step(p, dt)
	p.inp.clear_edges()


func _active_step(p: Footballer, dt: float) -> void:
	var inp := p.inp
	var A := p.attrs
	var t: Team = p.team
	if p.recover_t <= 0.0 and not p.is_keeper:
		_abilities(p, dt)
	var mv := Vector2(inp.mx, inp.mz)
	var mag := minf(1.0, mv.length())
	var dir := mv.normalized() if mag > 1e-4 else Vector2.ZERO
	var mult := 1.0 if (t.is_human and t.controlled == p) else p.ai_speed
	var vmax: float = A["run_speed"] * mult * (0.95 if p.is_keeper else 1.0)
	var sprint := inp.sprint and p.stamina > 2.0 and mag > 0.2 and p.charging == "" and not p.is_keeper
	p.sprinting = sprint
	if sprint:
		vmax *= A["sprint_mult"]
		p.stamina = maxf(0.0, p.stamina - GD.SPRINT_COST * dt)
		p.stamina_delay = GD.STAMINA_REGEN_DELAY
	else:
		p.stamina_delay -= dt
		if p.stamina_delay <= 0.0:
			p.stamina = minf(GD.STAMINA_MAX, p.stamina + GD.STAMINA_REGEN * dt)
	if p.boost_t > 0.0:
		vmax *= p.boost_mult
	if p.turbo_t > 0.0:
		vmax *= GD.ITEM_DEFS["turbo"]["mult"]
	match p.charging:
		"shot":
			vmax *= 0.62
		"tackle":
			vmax *= 0.5
		"hyper":
			vmax = 0.0
	if p.recover_t > 0.0:
		vmax *= 0.4
	var lunging := p.tackle_t > 0.0
	if lunging:
		var sp := 16.0 if p.tackle_kind == "quick" else 19.0
		p.vel.x = p.tackle_dir.x * sp
		p.vel.z = p.tackle_dir.y * sp
		p.tackle_t -= dt
		_tackle_hits(p)
		if p.tackle_t <= 0.0:
			p.tackle_t = 0.0
			if not p.tackle_hit:
				p.recover_t = 0.45
	elif p.dodge_t > 0.0:
		p.vel.x = p.dodge_dir.x * GD.DODGE_SPEED
		p.vel.z = p.dodge_dir.y * GD.DODGE_SPEED
	else:
		var k := 1.0 - exp(-10.0 * dt)
		p.vel.x += (dir.x * mag * vmax - p.vel.x) * k
		p.vel.z += (dir.y * mag * vmax - p.vel.z) * k
	p.position.x += p.vel.x * dt
	p.position.z += p.vel.z * dt
	var spd := p.speed2d()
	var tgt := p.heading
	if lunging or p.dodge_t > 0.0 or (mag <= 0.15 and spd > 1.0):
		tgt = rad_to_deg(atan2(p.vel.x, p.vel.z))
	elif mag > 0.15:
		tgt = rad_to_deg(atan2(dir.x, dir.y))
	p.heading += wrapf(tgt - p.heading, -180.0, 180.0) * (1.0 - exp(-16.0 * dt))
	_bounds(p)


func _bounds(p: Footballer) -> void:
	var r := GD.PLAYER_RADIUS
	var bx := GD.BOUND_X
	var bz := GD.BOUND_Z
	var hit := Vector2.ZERO
	var touched := false
	if p.position.z > bz - r:
		p.position.z = bz - r
		hit = Vector2(0, -1)
		touched = true
	elif p.position.z < -bz + r:
		p.position.z = -bz + r
		hit = Vector2(0, 1)
		touched = true
	if absf(p.position.x) > bx - r:
		var sx := signf(p.position.x)
		p.position.x = sx * (bx - r)
		if absf(p.position.z) >= GD.FENCE_GOAL_GAP and not touched:
			hit = Vector2(-sx, 0)
			touched = true
	if absf(p.position.z) < GATE + 0.6 and absf(p.position.x) > GD.HALF_L - 0.3:
		p.position.x = signf(p.position.x) * (GD.HALF_L - 0.3)
	if not touched or p.is_keeper:
		return
	if p.busy():
		if hit.x != 0.0:
			p.vel.x = hit.x * absf(p.vel.x) * 0.5
		if hit.y != 0.0:
			p.vel.z = hit.y * absf(p.vel.z) * 0.5
	elif p.dodge_t <= 0.0 and p.fence_cd <= 0.0 and p.special_t <= 0.0:
		p.fence_cd = 0.6
		_stun(p, GD.FENCE_STUN_TIME)
		p.vel.x = hit.x * GD.FENCE_KNOCKBACK * 0.5
		p.vel.z = hit.y * GD.FENCE_KNOCKBACK * 0.5
		p.anim_events.append("hit")
		emit("fence_zap", {"x": p.position.x - hit.x * r, "z": p.position.z - hit.y * r, "nx": hit.x, "nz": hit.y, "player": p})


func _separate_players() -> void:
	var rr := GD.PLAYER_RADIUS * 2.0
	for i in everyone.size():
		var a: Footballer = everyone[i]
		if a.air:
			continue
		for j in range(i + 1, everyone.size()):
			var b: Footballer = everyone[j]
			if b.air:
				continue
			var dx := b.position.x - a.position.x
			var dz := b.position.z - a.position.z
			var d2 := dx * dx + dz * dz
			if d2 < rr * rr:
				var d := sqrt(d2)
				var push := (rr - d) * 0.5
				var u := Vector2(dx / d, dz / d) if d > 1e-4 else Vector2(1, 0)
				a.position.x -= u.x * push
				a.position.z -= u.y * push
				b.position.x += u.x * push
				b.position.z += u.y * push


# =============================================================================== habilidades
func _abilities(p: Footballer, dt: float) -> void:
	var inp := p.inp
	var has := ball.holder == p
	if p.charging == "hyper":
		return
	if inp.dodge_p and p.dodge_cd <= 0.0 and p.dodge_t <= 0.0 and p.tackle_t <= 0.0:
		var d := Vector2(inp.mx, inp.mz)
		if d.length() < 0.2:
			d = _head_vec(p.heading)
		p.dodge_t = GD.DODGE_DURATION
		p.dodge_age = 0.0
		p.dodge_cd = GD.DODGE_COOLDOWN
		p.dodge_dir = d.normalized()
		p.charging = ""
		p.charge = 0.0
		p.anim_events.append("dodge")
		emit("dodge", {"x": p.position.x, "z": p.position.z})
	if inp.item_p and p.item != "":
		_use_item(p)
	if p.tackle_t > 0.0 or p.dodge_t > 0.0:
		return
	if has:
		if p.charging == "tackle":
			p.charging = ""
			p.charge = 0.0
		if inp.pass_p:
			_do_pass(p, false)
		elif inp.lob_p:
			_do_pass(p, true)
		elif inp.shoot_p and p.charging == "":
			p.charging = "shot"
			p.charge = 0.0
			p.hold_t = 0.0
			emit("charge_start", {"x": p.position.x, "z": p.position.z, "player": p})
		if p.charging == "shot":
			p.hold_t += dt
			p.charge = minf(1.0, p.hold_t / GD.CHARGE_TIME_MAX)
			if p.hold_t >= GD.HYPER_HOLD_TIME and _hyper_ready(p):
				_start_meter(p)
			elif inp.shoot_rel or not inp.shoot_held:
				var ch := maxf(0.15, p.charge)
				p.charging = ""
				p.charge = 0.0
				emit("charge_end")
				_do_shot(p, ch)
	else:
		if p.charging == "shot":
			p.charging = ""
			p.charge = 0.0
			emit("charge_end")
		if inp.lob_p:
			_start_tackle(p, "quick", 1.0)
		elif inp.shoot_p and p.charging == "":
			p.charging = "tackle"
			p.charge = 0.0
			p.hold_t = 0.0
		if p.charging == "tackle":
			p.hold_t += dt
			p.charge = minf(1.0, p.hold_t / GD.TACKLE_STRONG_CHARGE)
			if inp.shoot_rel or not inp.shoot_held:
				var power := maxf(0.35, p.charge)
				p.charging = ""
				p.charge = 0.0
				_start_tackle(p, "strong", power)


func _head_vec(deg: float) -> Vector2:
	var r := deg_to_rad(deg)
	return Vector2(sin(r), cos(r))


func _aim(p: Footballer) -> Vector2:
	var a := Vector2(p.inp.mx, p.inp.mz)
	return a.normalized() if a.length() >= 0.25 else _head_vec(p.heading)


func _kick(p: Footballer, d: Vector2, speed: float, vy: float, curve: float, kind: String) -> void:
	d = d.normalized()
	ball.holder = null
	ball.hyper = false
	ball.vel = Vector3(d.x * speed + p.vel.x * 0.25, vy, d.y * speed + p.vel.z * 0.25)
	ball.curve = curve
	ball.last_touch = p
	if ball.mode != "power":
		ball.mode = "normal"
	p.no_ball_t = 0.4
	p.charging = ""
	p.charge = 0.0
	p.anim_events.append("lob" if kind == "lob" else "kick")
	if kind == "shot":
		p.team.shots += 1
	emit("kick", {"kind": kind, "power": clampf(speed / GD.SHOT_POWER_MAX, 0.0, 1.5), "x": ball.position.x, "z": ball.position.z, "player": p})


func _ai_error(p: Footballer, base_deg: float) -> float:
	var human: bool = p.team.is_human and p.team.controlled == p
	var sc: float = 1.0 if human else 1.0 + p.team.level["error"] * 4.0
	return rng.randf_range(-1.0, 1.0) * base_deg * sc


func _pick_target(p: Footballer, a: Vector2, lob: bool) -> Footballer:
	var aim := rad_to_deg(atan2(a.x, a.y))
	var best: Footballer = null
	var best_s := 1e9
	for q in p.team.players:
		if q == p or q.busy():
			continue
		var dv := Vector2(q.position.x - p.position.x, q.position.z - p.position.z)
		var d := dv.length()
		if d < 3.0 or d > (46.0 if lob else 34.0):
			continue
		var ang := absf(wrapf(rad_to_deg(atan2(dv.x, dv.y)) - aim, -180.0, 180.0))
		if ang > 55.0:
			continue
		var s: float = ang + d * 0.35 - (q.position.x - p.position.x) * p.team.side * 0.1
		if s < best_s:
			best = q
			best_s = s
	return best


func _do_pass(p: Footballer, lob: bool) -> void:
	var A := p.attrs
	var a := _aim(p)
	var q: Footballer = p.inp.target if p.inp.target is Footballer else _pick_target(p, a, lob)
	var vy := 0.0
	var d := a
	var speed: float
	if q != null:
		var d0 := Vector2(q.position.x - p.position.x, q.position.z - p.position.z).length()
		var t := d0 / maxf(12.0, A["pass_speed"])
		var tgt := Vector2(q.position.x + q.vel.x * t * 0.8, q.position.z + q.vel.z * t * 0.8)
		var dv := tgt - Vector2(p.position.x, p.position.z)
		var dist := dv.length()
		d = dv.normalized()
		if lob:
			var T := clampf(dist / GD.LOB_SPEED, 0.55, 1.7)
			speed = dist / T
			vy = -GD.GRAVITY * T / 2.0
		else:
			speed = clampf(dist * 1.5 + 11.0, 15.0, A["pass_speed"] * 1.15)
		ball.target = q
	else:
		speed = GD.LOB_SPEED if lob else A["pass_speed"] * 0.85
		vy = GD.LOB_UP if lob else 0.0
	d = d.rotated(deg_to_rad(_ai_error(p, A["pass_error_deg"] * 0.5)))
	_kick(p, d, speed, vy, 0.0, "lob" if lob else "pass")


## Asistente de jugada en vivo: distancia a la portería rival y rivales a 5 m o menos.
func assist_live(p: Footballer) -> Dictionary:
	var t: Team = p.team
	var d := Vector2(t.attack_x() - p.position.x, p.position.z).length()
	var r := 0
	for q in t.opponent.players:
		if Vector2(q.position.x - p.position.x, q.position.z - p.position.z).length() <= GD.ASSIST_NEAR_RADIUS:
			r += 1
	return {"d": roundf(d), "r": r, "decision": GameData.assist_decide(roundf(d), r)}


func in_danger_zone(p: Footballer) -> bool:
	var t: Team = p.team
	return p.position.x * t.side > GD.DANGER_ZONE_X and Vector2(t.attack_x() - p.position.x, p.position.z).length() < GD.DANGER_ZONE_DIST


func is_sweet(charge: float) -> bool:
	return charge >= GD.SWEET_SPOT.x and charge <= GD.SWEET_SPOT.y


func _do_shot(p: Footballer, charge: float) -> void:
	var sweet := is_sweet(charge)
	if sweet and p.is_leader and in_danger_zone(p) and _signature.is_empty():
		_start_signature(p, charge, false)
		return
	_release_shot(p, charge, sweet)


func _release_shot(p: Footballer, charge: float, sweet: bool, signature := false) -> void:
	if ball.holder != p:
		return
	var A := p.attrs
	var t: Team = p.team
	var a := _aim(p)
	var gx := t.attack_x()
	var to_goal := Vector2(gx - p.position.x, -p.position.z).normalized()
	var d: Vector2
	if a.dot(to_goal) > 0.35 or signature:
		var ray := absf(gx - p.position.x) / maxf(absf(a.x), 0.25)
		var tz := clampf(p.position.z + a.y * ray, -(GATE - 0.7), GATE - 0.7)
		if signature:
			var keeper_z: float = t.opponent.keeper.position.z
			tz = -signf(keeper_z if absf(keeper_z) > 0.4 else rng.randf_range(-1, 1)) * (GATE - 1.1)
		d = Vector2(gx - p.position.x, tz - p.position.z)
	else:
		d = a
	var power: float = A["shot_power"] * (0.45 + 0.55 * charge)
	var lift := 0.6 + 4.2 * charge * charge
	var err := maxf(0.5, 6.5 - 0.45 * p.stats["tiro"]) * (1.3 - 0.5 * charge)
	var curve: float = A["shot_curve"] * charge * 16.0 * (1.0 if a.y * t.side >= 0.0 else -1.0) * (0.0 if charge < 0.4 else 1.0)
	if sweet:
		power *= GD.SWEET_POWER_MULT
		err *= 0.45
		lift = 2.2
		ball.mode = "power"
		var tc: Dictionary = t.tdef["colors"]
		ball.set_trail_colors(Color.html(tc["trail"]), Color.html(tc["trail2"]))
	if signature:
		err = 0.6
		match str(p.pdef["key"]):
			"messi":
				curve = -signf(d.y if absf(d.y) > 0.1 else 1.0) * 14.0
				d = d.rotated(deg_to_rad(signf(d.y) * 9.0 * t.side))
			"cr7":
				lift = 1.0
				power *= 1.08
			"mbappe":
				power *= 1.1
				lift = 1.4
	d = d.rotated(deg_to_rad(_ai_error(p, err)))
	_kick(p, d, power, lift, curve, "shot")
	if sweet:
		emit("power_shot", {"player": p, "signature": signature, "x": p.position.x, "z": p.position.z,
			"dir": Vector3(d.x, 0, d.y).normalized()})


## Disparo potenciado de un líder en zona de peligro: animación encadenada; el balón sale en el impacto.
func _start_signature(p: Footballer, charge: float, hyper: bool) -> void:
	_signature = {"player": p, "charge": charge, "hyper": hyper}
	var dur := 0.8
	if visuals:
		dur = p.play_signature(_on_signature_impact)
	else:
		_on_signature_impact.call_deferred()
	p.special_t = dur + 0.05
	p.vel = Vector3.ZERO
	var to_goal := Vector2(p.team.attack_x() - p.position.x, -p.position.z)
	p.heading = rad_to_deg(atan2(to_goal.x, to_goal.y))
	_focus = p
	_focus_t = dur + 0.35
	emit("signature_start", {"player": p, "name": GD.SIGNATURE.get(p.pdef["key"], ""), "hyper": hyper})


func _on_signature_impact() -> void:
	if _signature.is_empty():
		return
	var p: Footballer = _signature["player"]
	var hyper: bool = _signature["hyper"]
	var charge: float = _signature["charge"]
	_signature = {}
	if ball.holder != p:
		return
	if hyper:
		_launch_hyper(p)
	else:
		_release_shot(p, charge, true, true)


func _start_tackle(p: Footballer, kind: String, power: float) -> void:
	var d := Vector2(p.inp.mx, p.inp.mz)
	if d.length() < 0.2:
		d = _head_vec(p.heading)
	p.tackle_kind = kind
	p.tackle_power = power
	p.tackle_dir = d.normalized()
	p.tackle_hit = false
	p.tackle_t = 0.28 if kind == "quick" else 0.36
	p.anim_events.append("tackle_quick" if kind == "quick" else "tackle_strong")


func _tackle_hits(p: Footballer) -> void:
	if p.tackle_hit:
		return
	var rng_ := GD.TACKLE_QUICK_RANGE if p.tackle_kind == "quick" else GD.TACKLE_STRONG_RANGE
	for q in p.team.opponent.players:
		if q.busy():
			continue
		var dv := Vector2(q.position.x - p.position.x, q.position.z - p.position.z)
		var d := dv.length()
		if d <= rng_ and dv.normalized().dot(p.tackle_dir) > 0.25:
			p.tackle_hit = true
			_hit_player(p, q, p.tackle_kind, p.tackle_power)
			p.tackle_t = minf(p.tackle_t, 0.1)
			return


func _hit_player(att: Footballer, vic: Footballer, kind: String, power: float) -> bool:
	var dv := Vector2(vic.position.x - att.position.x, vic.position.z - att.position.z).normalized()
	if vic.dodge_t > 0.0 or vic.special_t > 0.0:
		if vic.dodge_t > 0.0 and vic.dodge_age <= GD.PERFECT_DODGE_WINDOW:     # ¡esquiva perfecta!
			vic.boost_t = GD.PERFECT_DODGE_BOOST_TIME
			vic.boost_mult = GD.PERFECT_DODGE_BOOST
			vic.anim_events.append("perfect_dodge")
			emit("perfect_dodge", {"x": vic.position.x, "z": vic.position.z, "player": vic})
		att.recover_t = maxf(att.recover_t, 0.55)
		return false
	if vic.shield_t > 0.0:
		vic.shield_t = 0.0
		att.recover_t = maxf(att.recover_t, 0.5)
		emit("shield_hit", {"x": vic.position.x, "z": vic.position.z})
		return false
	var had_ball := ball.holder == vic
	if kind == "quick":
		_stun(vic, GD.TACKLE_QUICK_STUN)
		vic.vel = Vector3(dv.x * 5.0, 0, dv.y * 5.0)
	else:
		var pw: float = power * att.attrs["tackle_power"]
		var L := GD.TACKLE_STRONG_LAUNCH
		_stun(vic, GD.TACKLE_STRONG_STUN * (0.6 + 0.4 * power), Vector3(dv.x * L.x * pw, L.y * (0.6 + 0.4 * pw), dv.y * L.x * pw))
	vic.anim_events.append("hit")
	if not had_ball and vic.item == "":
		vic.item = GD.ITEM_IDS[rng.randi() % GD.ITEM_IDS.size()]      # el equipo placado recibe una caja
		emit("item_gift", {"player": vic, "kind": vic.item})
	emit("tackle", {"kind": kind, "x": vic.position.x, "z": vic.position.z, "attacker": att, "victim": vic})
	return true


func _stun(p: Footballer, t: float, launch := Vector3.ZERO) -> void:
	p.stun_t = maxf(p.stun_t, t)
	p.charging = ""
	p.charge = 0.0
	p.tackle_t = 0.0
	p.dodge_t = 0.0
	if ball.holder == p:
		_drop_ball(p)
	if launch != Vector3.ZERO:
		p.air = true
		p.position.y = 0.05
		p.vel = Vector3(launch.x, 0, launch.z)
		p.vy = launch.y


func _drop_ball(p: Footballer) -> void:
	ball.holder = null
	ball.last_touch = p
	ball.target = null
	ball.vel = Vector3(p.vel.x * 0.5 + rng.randf_range(-2, 2), 3.5, p.vel.z * 0.5 + rng.randf_range(-2, 2))
	ball.hyper = false
	ball.mode = "normal"
	p.no_ball_t = 0.9


# =============================================================================== objetos
func _use_item(p: Footballer) -> void:
	var kind := p.item
	p.item = ""
	var D: Dictionary = GD.ITEM_DEFS[kind]
	var d := Vector2(p.inp.mx, p.inp.mz)
	if d.length() < 0.3:
		d = _head_vec(p.heading)
	d = d.normalized()
	p.anim_events.append("item")
	emit("item_use", {"kind": kind, "x": p.position.x, "z": p.position.z, "player": p})
	match kind:
		"bomba":
			_add_projectile("bomba", p, Vector3(p.position.x + d.x, 1.2, p.position.z + d.y),
				Vector3(d.x * 13 + p.vel.x * 0.4, 7.0, d.y * 13 + p.vel.z * 0.4), D["fuse"] + 1.0, D["fuse"])
		"misil":
			var opp: Array = p.team.opponent.players
			var tgt: Footballer = ball.holder if opp.has(ball.holder) else _nearest(opp, p.position)
			var pr := _add_projectile("misil", p, Vector3(p.position.x + d.x * 1.2, 1.0, p.position.z + d.y * 1.2),
				Vector3(d.x, 0, d.y) * float(D["speed"]), D["life"], 0.0)
			pr.target = tgt
		"turbo":
			p.turbo_t = D["duracion"]
		"escudo":
			p.shield_t = D["duracion"]
		"trampa":
			var pos := Vector3(p.position.x - d.x * 1.3, 0.05, p.position.z - d.y * 1.3)
			_add_projectile("trampa", p, pos, Vector3.ZERO, D["vida"], 0.0)
			emit("trap_set", {"x": pos.x, "z": pos.z})


func _nearest(list: Array, pos: Vector3) -> Footballer:
	var best: Footballer = null
	var bd := 1e9
	for q in list:
		var d := Vector2(q.position.x - pos.x, q.position.z - pos.z).length()
		if d < bd:
			bd = d
			best = q
	return best


func _add_projectile(kind: String, owner_p: Footballer, pos: Vector3, vel: Vector3, life: float, fuse: float) -> Projectile:
	var pr := Projectile.new()
	pr.kind = kind
	pr.owner_p = owner_p
	pr.pos = pos
	pr.vel = vel
	pr.life = life
	pr.fuse = fuse
	if visuals:
		pr.node = _make_item_node(kind)
		pr.node.position = pos
	projectiles.append(pr)
	return pr


func _update_projectiles(dt: float) -> void:
	for pr in projectiles:
		pr.life -= dt
		match pr.kind:
			"bomba":
				pr.vel.y += GD.GRAVITY * dt
				pr.pos += pr.vel * dt
				if pr.pos.y <= 0.45:
					pr.pos.y = 0.45
					pr.vel.y = -pr.vel.y * 0.4 if pr.vel.y < -3.0 else 0.0
					var f := exp(-2.5 * dt)
					pr.vel.x *= f
					pr.vel.z *= f
				pr.fuse -= dt
				var near := false
				for q in pr.owner_p.team.opponent.players:
					if not q.busy() and Vector2(q.position.x - pr.pos.x, q.position.z - pr.pos.z).length() < 1.3:
						near = true
				if pr.fuse <= 0.0 or near:
					_explode(pr)
			"misil":
				var D: Dictionary = GD.ITEM_DEFS["misil"]
				if pr.target != null:
					var want := atan2(pr.target.position.x - pr.pos.x, pr.target.position.z - pr.pos.z)
					var cur := atan2(pr.vel.x, pr.vel.z)
					cur += clampf(wrapf(want - cur, -PI, PI), -D["turn"] * dt, D["turn"] * dt)
					pr.vel = Vector3(sin(cur), 0, cos(cur)) * float(D["speed"])
				pr.pos += Vector3(pr.vel.x, 0, pr.vel.z) * dt
				if absf(pr.pos.x) > GD.BOUND_X or absf(pr.pos.z) > GD.BOUND_Z or pr.life <= 0.0:
					emit("explosion", {"x": pr.pos.x, "y": 1.0, "z": pr.pos.z, "small": true})
					pr.dead = true
					continue
				for q in pr.owner_p.team.opponent.players:
					if q.busy() or Vector2(q.position.x - pr.pos.x, q.position.z - pr.pos.z).length() >= 1.3:
						continue
					pr.dead = true
					if q.dodge_t > 0.0 or q.special_t > 0.0:
						pass
					elif q.shield_t > 0.0:
						q.shield_t = 0.0
						emit("shield_hit", {"x": q.position.x, "z": q.position.z})
					else:
						var dd := Vector2(pr.vel.x, pr.vel.z).normalized()
						_stun(q, D["stun"], Vector3(dd.x * 6, 7.0, dd.y * 6))
						q.anim_events.append("hit")
					emit("explosion", {"x": pr.pos.x, "y": 1.0, "z": pr.pos.z, "small": true})
					break
			"trampa":
				var D2: Dictionary = GD.ITEM_DEFS["trampa"]
				for q in pr.owner_p.team.opponent.players:
					if q.busy() or q.dodge_t > 0.0 or Vector2(q.position.x - pr.pos.x, q.position.z - pr.pos.z).length() >= D2["radio"]:
						continue
					pr.dead = true
					if q.shield_t > 0.0:
						q.shield_t = 0.0
						emit("shield_hit", {"x": q.position.x, "z": q.position.z})
					else:
						_stun(q, D2["stun"])
						q.vel = Vector3.ZERO
						emit("trap_trigger", {"x": q.position.x, "z": q.position.z, "player": q})
					break
				if pr.life <= 0.0:
					pr.dead = true
	var alive: Array = []
	for pr in projectiles:
		if pr.dead:
			if pr.node:
				pr.node.queue_free()
		else:
			alive.append(pr)
	projectiles = alive


func _explode(pr: Projectile) -> void:
	var D: Dictionary = GD.ITEM_DEFS["bomba"]
	var r: float = D["radio"]
	pr.dead = true
	for q in players:
		var dv := Vector2(q.position.x - pr.pos.x, q.position.z - pr.pos.z)
		var d := dv.length()
		if d >= r or q.dodge_t > 0.0 or q.special_t > 0.0:
			continue
		if q.shield_t > 0.0:
			q.shield_t = 0.0
			emit("shield_hit", {"x": q.position.x, "z": q.position.z})
			continue
		var u := dv.normalized() if d > 0.01 else Vector2(1, 0)
		if d < r * 0.55:
			_stun(q, D["stun"], Vector3(u.x * 8, D["launch"] * 0.8, u.y * 8))
		else:
			_stun(q, D["stun"] * 0.6)
			q.vel = Vector3(u.x * 6, 0, u.y * 6)
		q.anim_events.append("hit")
	var bd := Vector2(ball.position.x - pr.pos.x, ball.position.z - pr.pos.z)
	if bd.length() < r and ball.holder == null and not ball.hyper:
		var u2 := bd.normalized()
		ball.vel += Vector3(u2.x * 14, 6.0, u2.y * 14)
	emit("explosion", {"x": pr.pos.x, "y": maxf(pr.pos.y, 0.5), "z": pr.pos.z, "small": false})


func _update_boxes_orb(dt: float) -> void:
	for bx in boxes:
		if bx["active"]:
			for p in players:
				if p.item == "" and not p.busy() and Vector2(p.position.x - bx["x"], p.position.z - bx["z"]).length() < 1.6:
					p.item = GD.ITEM_IDS[rng.randi() % GD.ITEM_IDS.size()]
					bx["active"] = false
					bx["t"] = GD.ITEM_BOX_RESPAWN
					emit("item_pickup", {"player": p, "kind": p.item, "x": bx["x"], "z": bx["z"]})
					break
		else:
			bx["t"] -= dt
			if bx["t"] <= 0.0:
				_move_box(bx)
				bx["active"] = true
				emit("box_respawn", {"x": bx["x"], "z": bx["z"]})
	if orb.is_empty():
		var any_hyper := false
		for t in teams:
			if t.hyper_t > 0.0:
				any_hyper = true
		if not any_hyper:
			orb_timer -= dt
			if orb_timer <= 0.0:
				orb = {"x": rng.randf_range(-16, 16), "z": rng.randf_range(-10, 10)}
				emit("orb_spawn", orb)
	else:
		for p in players:
			if not p.busy() and Vector2(p.position.x - orb["x"], p.position.z - orb["z"]).length() < 1.9:
				p.team.hyper_t = GD.HYPER_DURATION
				emit("orb_pickup", {"team": p.team, "player": p, "x": orb["x"], "z": orb["z"]})
				orb = {}
				orb_timer = rng.randf_range(GD.ORB_RESPAWN.x, GD.ORB_RESPAWN.y)
				break


# =============================================================================== Hyper Strike
func _hyper_ready(p: Footballer) -> bool:
	var t: Team = p.team
	return t.hyper_t > 0.0 and p.position.x * t.side > GD.HYPER_MIN_ADVANCE \
		and Vector2(t.attack_x() - p.position.x, p.position.z).length() < GD.HYPER_MAX_DISTANCE and state == "playing"


func _start_meter(p: Footballer) -> void:
	var bonus: float = p.attrs["sync_zone_bonus"]
	var zones: Array = []
	for z in GD.SYNC_GREEN_ZONES:
		zones.append(Vector2(z.x - bonus, z.y + bonus))
	sync = {"active": true, "player": p, "t": 0.0, "phase": rng.randf() * 2.0, "pos": 0.0, "zones": zones, "tick": 0.0}
	p.charging = "hyper"
	state = "meter"
	emit("hyper_meter_start", {"x": p.position.x, "z": p.position.z, "player": p})
	ai.on_meter_start(p)


## Posición del cursor del medidor (0..1) en un instante t (segundos reales) desde su inicio.
func meter_pos_at(t: float) -> float:
	var ph := fmod(float(sync["phase"]) + t * GD.SYNC_METER_SPEED * 2.0, 2.0)
	return ph if ph <= 1.0 else 2.0 - ph


func _step_meter(dt: float) -> void:
	var p: Footballer = sync["player"]
	sync["t"] += dt
	sync["pos"] = meter_pos_at(sync["t"])
	sync["tick"] += dt
	if sync["tick"] > 0.12:
		sync["tick"] = 0.0
		emit("sync_tick")
	if p.busy() or ball.holder != p:
		_end_meter(false, p)
		return
	if not p.inp.shoot_held or sync["t"] > GD.SYNC_TIME_LIMIT:
		var hit := false
		for z in sync["zones"]:
			if sync["pos"] >= z.x and sync["pos"] <= z.y:
				hit = true
		_end_meter(hit, p)


func _end_meter(hit: bool, p: Footballer) -> void:
	sync["active"] = false
	sync["result"] = hit
	p.charging = ""
	p.charge = 0.0
	state = "playing"
	if not hit:
		emit("sync_fail")
		if ball.holder == p and not p.busy():
			_release_shot(p, 0.55, false)
		return
	emit("sync_hit", {"player": p})
	if p.is_leader:
		_start_signature(p, 1.0, true)
	else:
		_launch_hyper(p)


func _launch_hyper(p: Footballer) -> void:
	var t: Team = p.team
	var a := _aim(p)
	var tz := 0.0
	if a.x * t.side > 0.2:
		tz = clampf(p.position.z + a.y * 12.0, -(GATE - 1.0), GATE - 1.0)
	else:
		tz = clampf(-p.position.z * 0.4, -3.0, 3.0)
	var dv := Vector2(t.attack_x() - p.position.x, tz - p.position.z)
	var dist := dv.length()
	var d := dv.normalized()
	var spd := clampf(dist / (GD.HYPER_DUEL_TIME * GD.HYPER_SLOWMO), 18.0, GD.HYPER_SHOT_SPEED * 1.2)
	ball.holder = null
	ball.hyper = true
	ball.mode = "hyper"
	ball.last_touch = p
	ball.target = null
	ball.curve = 0.0
	ball.position.y = 1.3
	ball.vel = Vector3(d.x * spd, 0, d.y * spd)
	p.no_ball_t = 1.0
	p.anim_events.append("kick")
	t.hyper_t = 0.0
	t.shots += 1
	var need: float = GD.HYPER_DUEL_PRESSES + (int(p.stats["tiro"]) - 5)
	var defender: Team = t.opponent
	var saves := rng.randf() < 0.25 + 0.55 * float(defender.level["punteria"])
	var rate := need * (rng.randf_range(1.1, 1.3) if saves else rng.randf_range(0.35, 0.75)) / GD.HYPER_DUEL_TIME
	duel = {"t": 0.0, "presses": 0.0, "need": need, "defender": defender, "shooter": p, "rate": rate}
	state = "duel"
	emit("hyper_shot", {"x": p.position.x, "z": p.position.z, "player": p, "dir": Vector3(d.x, 0, d.y)})


func _step_duel(dt: float) -> void:
	duel["t"] += dt
	var defender: Team = duel["defender"]
	if defender.is_human:
		if hi.pass_p or hi.shoot_p:
			duel["presses"] += 1.0
			emit("duel_press")
	else:
		duel["presses"] += duel["rate"] * dt
	if duel["t"] > GD.HYPER_DUEL_TIME + 2.0 and ball.hyper:
		_resolve_duel()


func _resolve_duel() -> void:
	if duel.is_empty():
		ball.hyper = false
		return
	var shooter: Footballer = duel["shooter"]
	var defender: Team = duel["defender"]
	ball.hyper = false
	ball.mode = "normal"
	state = "playing"
	if duel["presses"] >= duel["need"]:
		ball.position.x = shooter.team.attack_x() - shooter.team.side * 1.2
		ball.vel = Vector3(-shooter.team.side * 6.0, 6.0, -7.0 if rng.randf() < 0.5 else 7.0)
		emit("hyper_saved", {"x": ball.position.x, "z": ball.position.z, "team": defender})
		defender.keeper.anim_events.append("dive_+" if ball.vel.z > 0.0 else "dive_-")
	else:
		_score(shooter.team, GD.HYPER_GOALS, shooter, true)
	duel = {}


# =============================================================================== porteros
func _keeper_control(k: Footballer, dt: float) -> void:
	var t: Team = k.team
	var side := t.side
	var inp := k.inp
	inp.reset()
	var skill: float = t.level["punteria"]
	var line_x := t.own_x() + side * 1.4
	if ball.holder == k:
		k.keeper_hold += dt
		if k.keeper_hold > 0.9:
			k.keeper_hold = 0.0
			var best: Footballer = null
			var bs := -1e9
			for m in t.players:
				if m.busy():
					continue
				var s: float = (m.position.x - k.position.x) * side - absf(m.position.z) * 0.3
				if s > bs:
					bs = s
					best = m
			if best:
				_kick(k, Vector2(best.position.x - k.position.x, best.position.z - k.position.z), 22.0, 0.0, 0.0, "pass")
				ball.target = best
			else:
				_kick(k, Vector2(side, 0), 22.0, 3.0, 0.0, "pass")
		return
	var gz := GATE - 0.6
	var b := ball
	var incoming := b.holder == null and not b.hyper and b.vel.x * (-side) > 5.0 and absf(b.position.x - line_x) < 42.0
	var tz := clampf(b.position.z * 0.4, -gz, gz)
	var tx := line_x + side * clampf((absf(b.position.x - t.own_x()) - 20.0) * 0.08, 0.0, 2.5)
	if incoming:
		var tt := (line_x - b.position.x) / b.vel.x
		if tt > 0.0:
			var zp := b.position.z + b.vel.z * tt
			if absf(zp) < GATE + 1.2:
				tz = clampf(zp, -gz, gz)
				tx = line_x
				var d := Vector2(b.position.x - k.position.x, b.position.z - k.position.z).length()
				if d < 2.8 and b.position.y < 3.4 and k.save_cd <= 0.0:
					k.save_cd = 0.8
					var reach := 1.9 + 1.0 * skill
					var chance := 0.55 + 0.4 * skill - (0.25 if b.mode == "power" else 0.0)
					if absf(b.position.z - k.position.z) < reach and rng.randf() < chance:
						_keeper_save(k)
	elif b.holder == null and not b.hyper and Vector2(b.vel.x, b.vel.z).length() < 12.0 and b.position.y < 2.0:
		var d2 := Vector2(b.position.x - k.position.x, b.position.z - k.position.z).length()
		var in_area := absf(b.position.x - t.own_x()) < GD.PENALTY_AREA.x and absf(b.position.z) < GD.PENALTY_AREA.y / 2
		var closest := _nearest(players, b.position)
		var cd := Vector2(closest.position.x - b.position.x, closest.position.z - b.position.z).length()
		if in_area and (cd > d2 * 0.8 or closest.team == t):
			tx = b.position.x
			tz = clampf(b.position.z, -gz - 2.0, gz + 2.0)
			if d2 < GD.BALL_CONTROL_RADIUS * 1.3:
				b.holder = k
				b.vel = Vector3.ZERO
				b.last_touch = k
				b.mode = "normal"
				k.keeper_hold = 0.0
				emit("pickup", {"x": k.position.x, "z": k.position.z, "player": k})
	inp.mx = clampf((tx - k.position.x) * 2.5, -1.0, 1.0)
	inp.mz = clampf((tz - k.position.z) * 3.0, -1.0, 1.0)


func _keeper_save(k: Footballer) -> void:
	var sp := Vector2(ball.vel.x, ball.vel.z).length()
	var sgn := 1.0 if ball.position.z >= k.position.z else -1.0
	k.anim_events.append("dive_+" if sgn > 0.0 else "dive_-")
	emit("save", {"x": k.position.x, "z": k.position.z, "player": k, "speed": sp})
	ball.mode = "normal"
	if sp < 30.0:
		ball.holder = k
		ball.vel = Vector3.ZERO
		ball.last_touch = k
		k.keeper_hold = 0.0
	else:
		ball.vel = Vector3(-ball.vel.x * 0.35, 3.5, sgn * 8.0)
		ball.last_touch = k


# =============================================================================== balón
func _ball_pickups() -> void:
	if ball.holder != null or ball.hyper:
		return
	var best: Footballer = null
	var bd := 1e9
	for p in players:
		if p.busy() or p.no_ball_t > 0.0:
			continue
		var d := Vector2(p.position.x - ball.position.x, p.position.z - ball.position.z).length()
		if d < p.attrs["control_radius"] and ball.position.y < 1.9 and d < bd:
			best = p
			bd = d
	if best == null:
		return
	var spd := Vector2(ball.vel.x, ball.vel.z).length()
	var lt := ball.last_touch
	if spd > 26.0 and lt != null and lt.team != best.team:      # tiro fuerte: el rival lo bloquea
		ball.vel = Vector3(-ball.vel.x * 0.35 + rng.randf_range(-3, 3), 3.0, -ball.vel.z * 0.35 + rng.randf_range(-3, 3))
		ball.last_touch = best
		ball.mode = "normal"
		best.no_ball_t = 0.3
		emit("block", {"x": ball.position.x, "z": ball.position.z})
		return
	ball.holder = best
	ball.last_touch = best
	ball.target = null
	ball.curve = 0.0
	ball.vel = Vector3.ZERO
	ball.mode = "normal"
	best.charging = ""
	best.charge = 0.0
	if best.team.is_human:
		best.team.controlled = best
	emit("pickup", {"x": best.position.x, "z": best.position.z, "player": best})


func _update_ball(dt: float) -> void:
	var o: Footballer = ball.holder
	if o != null:
		if o.busy():
			_drop_ball(o)
		else:
			var h := _head_vec(o.heading)
			var off: float = 0.95 + 0.25 * (1.0 - float(o.attrs["dribble_stick"]))
			var y := 1.1 if o.is_keeper else R_BALL + 0.08 * absf(sin(clock * 7.0 * (0.4 + o.speed2d() / 8.0)))
			ball.position = Vector3(o.position.x + h.x * off, y, o.position.z + h.y * off)
			ball.vel = Vector3(o.vel.x, 0, o.vel.z)
			return
	ball.step(dt)
	if ball.mode == "power" and Vector2(ball.vel.x, ball.vel.z).length() < 12.0:
		ball.mode = "normal"


func _on_ball_event(name_: String, data: Dictionary) -> void:
	match name_:
		"goal_line":
			if state == "playing":
				var side: int = data["side"]
				var t: Team = teams[0] if teams[0].side == side else teams[1]
				_score(t, 1, ball.last_touch)
			else:
				ball.live = true
		"hyper_arrive":
			_resolve_duel()
		_:
			emit(name_, data)


func _score(t: Team, points: int, scorer: Footballer, hyper := false) -> void:
	t.score += points
	if scorer == null or scorer.team != t:
		scorer = t.players[0]
	conceding = t.opponent
	last_scorer = scorer
	state = "goal"
	goal_t = GD.GOAL_CELEBRATION_TIME
	_end_after_goal = overtime
	ball.hyper = false
	ball.holder = null
	ball.live = false
	ball.mode = "normal"
	for p in t.players:
		p.celebrate = true
	for p in everyone:
		p.charging = ""
		p.charge = 0.0
	emit("goal", {"team": t, "points": points, "scorer": scorer, "hyper": hyper, "side": t.side})


# =============================================================================== presentación
func _sync_visuals(dt: float, dt_real: float) -> void:
	var h := human_team()
	for p in everyone:
		var f: Footballer = p
		f.rotation.y = deg_to_rad(f.heading)
		var st := "normal"
		if f.air:
			st = "airborne"
		elif f.down_t > 0.0:
			st = "down"
		elif f.stun_t > 0.0:
			st = "stunned"
		elif f.celebrate and (state == "goal" or state == "finished"):
			st = "celebrate"
		f.set_vis_state(st)
		for ev in f.anim_events:
			if str(ev).begins_with("dive"):
				f.trigger("dive", 1.0 if str(ev).ends_with("+") else -1.0)
			else:
				f.trigger(ev)
		f.anim_events.clear()
		f.set_charging(f.charging == "shot", f.charge)
		f.animate(dt, f.speed2d() / maxf(1.0, f.attrs["run_speed"]), f.sprinting)
		f.set_shield(f.shield_t > 0.0)
		f.set_turbo(f.turbo_t > 0.0 or f.boost_t > 0.0)
		f.set_ghost(f.dodge_t > 0.0)
		var mine := h != null and f == h.controlled
		f.set_selected(mine, mine)
		if mine and (f.charging == "shot" or f.has_ball):
			var a := Vector2(f.inp.mx, f.inp.mz)
			var deg := rad_to_deg(atan2(a.x, a.y)) if a.length() > 0.25 else f.heading
			f.set_aim(deg, f.charge, f.charging == "shot" and is_sweet(f.charge))
		else:
			f.set_aim(NAN)
		f.set_flair(f.team.hyper_t > 0.0 or f.charging == "shot" or f.charging == "hyper" or f.special_t > 0.0 or (f.sprinting and f.is_leader))
	var holder := ball.holder
	if holder != null:
		if (holder.charging != "" or holder.special_t > 0.0) and ball.mode == "normal":
			ball.mode = "charge"
		elif holder.charging == "" and holder.special_t <= 0.0 and ball.mode == "charge":
			ball.mode = "normal"
	ball.update_visual(dt)
	# rayos que siguen al latigazo eléctrico
	if ball.mode == "power" and ball.last_touch and str(ball.last_touch.pdef["key"]) == "mbappe":
		_bolt_t -= dt
		if _bolt_t <= 0.0:
			_bolt_t = 0.07
			var bp := ball.position
			var back := -Vector3(ball.vel.x, 0, ball.vel.z).normalized() * 2.5
			fx.lightning(bp, bp + back + Vector3(randf_range(-0.5, 0.5), randf_range(-0.4, 0.6), randf_range(-0.5, 0.5)), Color("#35e0ff"), 0.12, 0.35, 0.09)
	for bx in boxes:
		var n: Node3D = bx["node"]
		if n == null:
			continue
		if n.visible != bool(bx["active"]):
			n.visible = bx["active"]
			if not bx["active"]:
				fx.burst(Vector3(bx["x"], 1.2, bx["z"]), Color("#ffd166"))
			else:
				n.scale = Vector3.ONE * 0.05
		n.position = Vector3(bx["x"], 0, bx["z"])
		_animate_box(n, dt_real)
	if not orb.is_empty() and _orb_node == null:
		_orb_node = _make_orb_node()
		_orb_node.position = Vector3(orb["x"], 0, orb["z"])
	elif orb.is_empty() and _orb_node != null:
		_orb_node.queue_free()
		_orb_node = null
	if _orb_node:
		_animate_orb(_orb_node, dt_real)
	for pr in projectiles:
		if pr.node == null:
			continue
		pr.node.position = Vector3(pr.pos.x, pr.pos.y if pr.kind == "bomba" else (0.0 if pr.kind == "trampa" else pr.pos.y - 0.2), pr.pos.z)
		if pr.kind == "misil":
			pr.node.rotation.y = atan2(pr.vel.x, pr.vel.z)
		elif pr.kind == "bomba":
			pr.node.rotation.y += dt * 4.0
	_update_camera(dt_real)
	SoundSynth.set_excitement(stadium.excitement)
	stadium.set_shot_zone(h != null and GameData.assist_show_zones, h.attack_x() if h else GD.HALF_L, GameData.assist_max_dist)


func _update_camera(dt: float) -> void:
	var h := human_team()
	var ctrl: Footballer = h.controlled if h else null
	var tx: float = ball.position.x * GD.CAMERA_FOLLOW_X + (ctrl.position.x if ctrl else ball.position.x) * (1.0 - GD.CAMERA_FOLLOW_X)
	var tz := clampf(ball.position.z * 0.45, -9.0, 9.0)
	var zoom_t := 1.0
	var fov_t := GD.CAMERA_FOV
	if absf(ball.position.x) > GD.HALF_L - GD.PENALTY_AREA.x - 3.0:
		zoom_t = GD.CAMERA_ZOOM_NEAR_GOAL
	_focus_t = maxf(0.0, _focus_t - dt)
	if _focus_t > 0.0 and _focus != null:
		tx = _focus.position.x
		tz = _focus.position.z * 0.8
		zoom_t = 0.5
		fov_t = 40.0
	elif state == "goal" and last_scorer != null:
		tx = last_scorer.position.x
		tz = last_scorer.position.z * 0.5
		zoom_t = 0.6
		fov_t = 44.0
	elif state == "meter" and not sync.is_empty():
		var p: Footballer = sync["player"]
		tx = p.position.x
		tz = p.position.z * 0.5
		zoom_t = 0.62
		fov_t = 44.0
	elif state == "duel":
		tx = ball.position.x * 0.9
		zoom_t = 0.7
		fov_t = 46.0
	tx = clampf(tx, -(GD.HALF_L - 10.0), GD.HALF_L - 10.0)
	var k := minf(1.0, GD.CAMERA_SMOOTH * dt * (1.8 if _focus_t > 0.0 else 1.0))
	_cfx += (tx - _cfx) * k
	_cfz += (tz - _cfz) * k
	_zoom += (zoom_t - _zoom) * minf(1.0, 2.4 * dt)
	_fov += (fov_t - _fov) * minf(1.0, 2.5 * dt)
	var off := GD.CAMERA_OFFSET
	var sh := Vector2.ZERO
	if _shake > 0.01:
		sh = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake
		_shake *= exp(-GD.CAMERA_SHAKE_DECAY * dt)
	cam.position = Vector3(_cfx + off.x + sh.x, off.y * _zoom + sh.y, _cfz + off.z * _zoom)
	cam.look_at(Vector3(_cfx + sh.x * 0.3, 0.0, _cfz))
	cam.fov = _fov


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


# ------------------------------------------------------------------------------- nodos de objetos
func _make_box_node() -> Node3D:
	var n := Node3D.new()
	add_child(n)
	var shell_m := StandardMaterial3D.new()
	shell_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shell_m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shell_m.albedo_color = Color(1.0, 0.72, 0.0, 0.45)
	shell_m.cull_mode = BaseMaterial3D.CULL_DISABLED
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE * 1.25
	var shell := MeshKit.mesh_instance(n, bm, Vector3(0, 1.2, 0), false)
	shell.material_override = shell_m
	shell.name = "shell"
	var core_m := StandardMaterial3D.new()
	core_m.albedo_color = Color.WHITE
	core_m.emission_enabled = true
	core_m.emission = Color("#ffd166")
	var cm := BoxMesh.new()
	cm.size = Vector3.ONE * 0.62
	var core := MeshKit.mesh_instance(n, cm, Vector3(0, 1.2, 0), false)
	core.material_override = core_m
	core.name = "core"
	var l := Label3D.new()
	l.text = "?"
	l.font_size = 96
	l.pixel_size = 0.009
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.modulate = Color("#15151a")
	l.outline_size = 14
	l.outline_modulate = Color.WHITE
	l.position = Vector3(0, 1.2, 0)
	l.no_depth_test = true
	n.add_child(l)
	var halo := MeshKit.quad_instance(n, Vector2(3.4, 3.4), MeshKit.halo_material(Color(1.0, 0.72, 0.0, 0.5)), Vector3(0, 1.2, 0))
	halo.name = "halo"
	MeshKit.quad_instance(n, Vector2(1.6, 1.6), MeshKit.blob_material(), Vector3(0, 0.03, 0), true)
	n.set_meta("t", randf() * 6.0)
	return n


func _animate_box(n: Node3D, dt: float) -> void:
	var t: float = n.get_meta("t") + dt
	n.set_meta("t", t)
	n.scale = n.scale.lerp(Vector3.ONE, minf(1.0, dt * 4.0))
	var bob := sin(t * 2.4) * 0.18
	var shell: Node3D = n.get_node("shell")
	var core: Node3D = n.get_node("core")
	shell.position.y = 1.2 + bob
	core.position.y = 1.2 + bob
	shell.rotation = Vector3(t * 0.7, t * 1.2, 0)
	core.rotation = Vector3(-t, t * 0.5, 0)


func _make_orb_node() -> Node3D:
	var n := Node3D.new()
	add_child(n)
	var core_m := StandardMaterial3D.new()
	core_m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	core_m.albedo_color = Color("#ffd60a")
	var sm := SphereMesh.new()
	sm.radius = 0.5
	sm.height = 1.0
	var core := MeshKit.mesh_instance(n, sm, Vector3(0, 1.5, 0), false)
	core.material_override = core_m
	core.name = "core"
	var shell_m := MeshKit.halo_material(Color(0.2, 0.88, 1.0, 0.25), false)
	shell_m.albedo_texture = null
	var sm2 := SphereMesh.new()
	sm2.radius = 0.85
	sm2.height = 1.7
	var shell := MeshKit.mesh_instance(n, sm2, Vector3(0, 1.5, 0), false)
	shell.material_override = shell_m
	shell.name = "shell"
	for i in 3:
		var r := MeshKit.mesh_instance(n, MeshKit.flat_ring(1.15, 1.28, "glow", 40), Vector3(0, 1.5, 0), false)
		r.name = "ring%d" % i
	var halo := MeshKit.quad_instance(n, Vector2(6, 6), MeshKit.halo_material(Color(1.0, 0.84, 0.04, 0.55)), Vector3(0, 1.5, 0))
	halo.name = "halo"
	n.set_meta("t", 0.0)
	return n


func _animate_orb(n: Node3D, dt: float) -> void:
	var t: float = n.get_meta("t") + dt
	n.set_meta("t", t)
	var y := 1.5 + sin(t * 2.2) * 0.25
	var core: Node3D = n.get_node("core")
	core.position.y = y
	core.scale = Vector3.ONE * (1.0 + 0.12 * sin(t * 8.0))
	(n.get_node("shell") as Node3D).position.y = y
	(n.get_node("halo") as Node3D).position.y = y
	for i in 3:
		var r: Node3D = n.get_node("ring%d" % i)
		r.position.y = y
		r.rotation = Vector3(t * (1.0 + 0.4 * i) + i, t * (0.7 - 0.25 * i), t * 0.6 + i * 0.7)
	if randf() < dt * 10.0:
		fx.sparks(n.position + Vector3(randf_range(-1, 1), y, randf_range(-1, 1)), Vector3.UP, Color("#ffd166"))


func _make_item_node(kind: String) -> Node3D:
	var n := Node3D.new()
	add_child(n)
	var b := MeshKit.builder()
	match kind:
		"bomba":
			b.sphere(MeshKit.xf(Vector3.ZERO), Vector3.ONE * 0.45, Color("#1b1d26"), "metal", 14, 10)
			b.cylinder(MeshKit.xf(Vector3(0, 0.4, 0)), 0.07, 0.07, 0.25, Color("#8a6d3b"), "matte", 8)
			MeshKit.quad_instance(n, Vector2(0.8, 0.8), MeshKit.halo_material(Color(1, 0.72, 0.0, 0.9)), Vector3(0, 0.75, 0))
		"misil":
			b.cylinder(MeshKit.xf(Vector3(0, 0, -0.6), Vector3(90, 0, 0)), 0.22, 0.22, 1.2, Color("#e63946"), "metal", 12)
			b.cylinder(MeshKit.xf(Vector3(0, 0, 0.6), Vector3(90, 0, 0)), 0.22, 0.02, 0.45, Color("#f1f1f1"), "metal", 12)
			for i in 4:
				b.box(MeshKit.xf(Vector3(0, 0, -0.5), Vector3(0, 0, i * 90)) * MeshKit.xf(Vector3(0, 0.3, 0)), Vector3(0.04, 0.3, 0.3), Color("#1b1d26"), "metal")
			MeshKit.quad_instance(n, Vector2(1.2, 1.2), MeshKit.halo_material(Color(1, 0.48, 0.0, 0.9)), Vector3(0, 0, -0.75))
		"trampa":
			b.ring_flat(MeshKit.xf(Vector3(0, 0.05, 0)), 0.0, GD.ITEM_DEFS["trampa"]["radio"], Color("#7bd389"), "glow", 28)
			for i in 6:
				var a := i * PI / 3.0
				b.cylinder(MeshKit.xf(Vector3(cos(a) * 0.9, 0, sin(a) * 0.9)), 0.12, 0.01, 0.5, Color("#2d6a4f"), "plastic", 6)
	MeshKit.mesh_instance(n, b.commit())
	return n


# ------------------------------------------------------------------------------- eventos → efectos y sonido
func _snd(name_: String, vol := 1.0, x: Variant = null, z := 0.0) -> void:
	SoundSynth.play(name_, vol, Vector3(x, 1.0, z) if x != null else null)


func _on_event(name_: String, d: Dictionary) -> void:
	var x: float = d.get("x", 0.0)
	var z: float = d.get("z", 0.0)
	var pos := Vector3(x, 0.6, z)
	match name_:
		"countdown":
			_snd("beep_low")
		"whistle_start":
			_snd("whistle_long")
			_snd("beep_high")
		"whistle_short", "golden_goal":
			_snd("whistle_short")
		"whistle_final":
			_snd("whistle_final")
		"kick":
			var kind: String = d["kind"]
			var power: float = d["power"]
			var s := "kick_lob" if kind == "lob" else ("kick_hard" if kind == "shot" and power > 0.6 else "kick_soft")
			_snd(s, 0.5 + 0.5 * minf(1.0, power), x, z)
			if kind == "shot":
				_snd("shot_release", 0.7, x, z)
				fx.burst(pos, Color.WHITE)
				shake(0.18 * power)
		"charge_start":
			if d["player"].team.is_human:
				_snd("shot_charge", 0.8, x, z)
		"charge_end":
			SoundSynth.stop("shot_charge")
		"bounce", "pickup":
			_snd("bounce", 0.6 if name_ == "bounce" else 0.35, x, z)
		"block":
			_snd("save_block", 0.8, x, z)
			fx.sparks(pos, Vector3.UP, Color.WHITE)
		"tackle":
			var strong: bool = d["kind"] == "strong"
			_snd("tackle_strong" if strong else "tackle_quick", 1.0, x, z)
			fx.burst(pos, Color.WHITE)
			if strong:
				fx.shockwave(pos, Color.WHITE, 4.0, 0.35)
				shake(0.6)
		"dodge":
			_snd("dodge", 0.7, x, z)
		"perfect_dodge":
			_snd("perfect_dodge", 1.0, x, z)
			fx.shockwave(pos, Color("#ffd166"), 3.5, 0.4)
			fx.burst(pos, Color("#ffd166"))
		"fence_zap":
			_snd("fence_zap", 1.0, x, z)
			stadium.zap(Vector3(x, 1.0, z), Vector3(d["nx"], 0, d["nz"]))
			shake(0.35)
		"fence_ball":
			_snd("spark", 0.5, x, z)
			fx.sparks(pos, Vector3.UP, Color("#35e0ff"))
		"post_hit":
			_snd("post_hit", 1.0, x, z)
			shake(0.3)
		"net_hit":
			_snd("net_hit", 0.9, x, z)
		"goal":
			_snd("goal")
			stadium.goal_scored(d["side"])
			var sc: Footballer = d["scorer"]
			shake(0.9 if d["hyper"] else 0.5)
			if d["hyper"]:
				fx.explosion(Vector3(d["side"] * GD.HALF_L, 1.5, ball.position.z), 1.2)
			fx.burst(sc.position + Vector3.UP, Color.html(d["team"].tdef["colors"]["trail"]))
		"save":
			_snd("save_block", 1.0, x, z)
			_snd("crowd_groan", 0.6)
		"item_pickup", "item_gift":
			_snd("item_pickup", 0.9, x, z)
		"item_use":
			var k2: String = d["kind"]
			var snd: String = {"misil": "missile_launch", "turbo": "turbo", "escudo": "shield_up", "trampa": "trap_set"}.get(k2, "item_use")
			_snd(snd, 0.9, x, z)
		"explosion":
			var small: bool = d.get("small", false)
			_snd("explosion", 0.7 if small else 1.0, x, z)
			fx.explosion(Vector3(x, d.get("y", 0.5), z), 0.55 if small else 1.0)
			shake(0.4 if small else 0.8)
		"trap_trigger":
			_snd("trap_trigger", 1.0, x, z)
			fx.burst(pos, Color("#7bd389"))
		"shield_hit":
			_snd("shield_hit", 1.0, x, z)
			fx.shockwave(pos, Color("#35e0ff"), 3.5, 0.4)
		"orb_spawn":
			_snd("orb_spawn")
		"orb_pickup":
			_snd("orb_pickup")
			fx.shockwave(pos, Color("#ffd60a"), 9.0, 0.7)
			fx.burst(pos + Vector3.UP, Color("#ffd60a"))
		"hyper_meter_start":
			_snd("hyper_charge")
		"sync_tick":
			_snd("sync_tick", 0.5)
		"sync_hit":
			_snd("sync_hit")
		"sync_fail":
			_snd("sync_fail")
		"hyper_shot":
			_snd("hyper_shot")
			shake(0.7)
			var hd: Vector3 = d["dir"]
			fx.lightning(pos + Vector3.UP, pos + hd * 8.0 + Vector3.UP * 1.5, Color("#ffb703"), 0.3, 0.8, 0.2)
		"hyper_saved":
			_snd("save_block")
			_snd("crowd_groan", 0.8)
			fx.explosion(Vector3(x, 1.2, z), 0.7)
			shake(0.8)
		"land":
			fx.dust(Vector3(x, 0.1, z))
		"signature_start":
			_snd("signature_charge", 1.0, x, z)
		"power_shot":
			_power_fx(d)


## Efectos propios de cada líder en el impacto del disparo potenciado.
func _power_fx(d: Dictionary) -> void:
	var p: Footballer = d["player"]
	var dir: Vector3 = d["dir"]
	var foot := p.position + Vector3.UP * 0.6 + dir * 0.8
	var cols: Dictionary = p.tdef["colors"]
	var c1 := Color.html(cols["trail"])
	var c2 := Color.html(cols["trail2"])
	_snd("power_shot", 1.0, foot.x, foot.z)
	shake(0.5 if not d["signature"] else 0.85)
	fx.burst(foot, c1)
	if not d["signature"]:
		fx.shockwave(p.position, c1, 3.5, 0.35)
		return
	match str(p.pdef["key"]):
		"jengibre":
			fx.wind_spiral(foot + Vector3.UP * 0.4, dir + Vector3.UP * 0.08, 12.0, Color("#fff3e0"), 0.8)
			fx.wind_spiral(foot + Vector3.UP * 0.2, dir, 9.0, c1, 0.6)
			fx.sparks(foot + Vector3.UP * 0.5, Vector3.UP, Color("#fff3e0"))     # azúcar glas
		"messi":
			fx.burst(foot, c2)
			fx.shockwave(p.position, c2, 4.0, 0.45)
		"cr7":
			fx.shockwave(p.position + Vector3.UP * 0.1, c1, 7.5, 0.55)
			fx.shockwave(p.position + Vector3.UP * 0.1, c2, 5.0, 0.4)
			fx.sparks(foot + Vector3.UP, Vector3.UP, c2)
		"mbappe":
			for i in 3:
				fx.lightning(foot, foot + dir * (5.0 + i * 3.0) + Vector3(randf_range(-1, 1), randf_range(0, 1.5), randf_range(-1, 1)), c2, 0.25, 0.7, 0.13)
