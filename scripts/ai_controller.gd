class_name AIController
extends Node
## IA heurística de compañeros y rivales. Cada jugador de campo tiene un `Brain` que PIENSA cada 0.10 s
## (escalonado para repartir la carga) y rellena su `Intent` igual que lo haría un humano con el mando:
## moverse, pasar, tirar (buscando el punto dulce), placar, esquivar, usar objetos y disputar el Orbe.
##
## Personalidad en dos capas:
##   · NIVEL (Novato / Profesional / Leyenda): reacción, puntería, placajes, uso de objetos, errores.
##   · IDENTIDAD del líder (TeamDef.ai): Messi = pase corto y precisión · Ronaldo = potencia y remate lejano ·
##     Mbappé = bandas y velocidad · Jengibre = regate y esquivas.
## Los porteros los controla match_manager.gd.

const GD := preload("res://scripts/game_data.gd")
const ROLE_PUSH := {"leader": 1.0, "forward": 1.0, "mid": 0.6, "defender": 0.15}

var m: MatchManager
var brains := {}


func setup(match_node: MatchManager) -> void:
	m = match_node
	var i := 0
	for p in m.players:
		brains[p] = Brain.new(p, m, float(i) / m.players.size() * GD.AI_THINK_INTERVAL)
		i += 1


## Llamado por el partido cada frame (dt de juego).
func think_all(dt: float) -> void:
	for t in m.teams:
		for p in t.players:
			if t.is_human and t.controlled == p:
				continue
			var b: Brain = brains[p]
			b.timer -= dt
			if m.state == "meter" and not m.sync.is_empty() and m.sync["player"] == p:
				b.meter_tick()
			elif b.timer <= 0.0:
				b.timer += GD.AI_THINK_INTERVAL
				b.think(GD.AI_THINK_INTERVAL)


func on_meter_start(p: Footballer) -> void:
	if brains.has(p):
		brains[p].plan_meter()


static func seg_dist(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	var t := 0.0 if l2 < 1e-9 else clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


class Brain:
	extends RefCounted
	var p: Footballer
	var m: MatchManager
	var rng: RandomNumberGenerator
	var timer := 0.0
	var t_decide := 0.0
	var freeze := 0.0
	var act_cd := 0.0
	var threat_t := 0.0
	var item_t := 0.0
	var charge_goal := -1.0
	var tackle_goal := -1.0
	var hyper_try := false
	var aim_z := 0.0
	var release_at := -1.0

	func _init(player: Footballer, match_node: MatchManager, offset: float) -> void:
		p = player
		m = match_node
		rng = m.rng
		timer = offset
		t_decide = rng.randf() * float(p.team.level["reaccion"])

	func pos2() -> Vector2:
		return Vector2(p.position.x, p.position.z)

	# ------------------------------------------------------------------------ ciclo
	func think(dt: float) -> void:
		var inp := p.inp
		var L: Dictionary = p.team.level
		inp.reset()
		act_cd = maxf(0.0, act_cd - dt)
		t_decide -= dt
		var decide := t_decide <= 0.0
		if decide:
			t_decide = float(L["reaccion"]) * rng.randf_range(0.4, 0.9) + 0.05
			if rng.randf() < float(L["error"]) * 0.25:
				freeze = rng.randf_range(0.2, 0.5)
		if freeze > 0.0:
			freeze -= dt
			return
		if p.busy() or p.special_t > 0.0:
			charge_goal = -1.0
			tackle_goal = -1.0
			hyper_try = false
			return
		if m.state != "playing":
			return
		_dodge_check(dt)
		if m.ball.holder == p:
			_with_ball(decide)
		else:
			_without_ball(decide)
		_maybe_item(dt, decide)
		_avoid_walls()

	# ------------------------------------------------------------------------ medidor del Hyper Strike
	## Al empezar el medidor decide si acertará (según su puntería) y calcula el instante exacto de soltar.
	func plan_meter() -> void:
		var good := rng.randf() < float(p.team.level["punteria"])
		release_at = rng.randf_range(0.3, 1.2)
		if good:
			var t := 0.25
			while t < GD.SYNC_TIME_LIMIT - 0.05:
				var pos := m.meter_pos_at(t)
				var ok := false
				for z in m.sync["zones"]:
					if pos >= z.x + 0.02 and pos <= z.y - 0.02:
						ok = true
				if ok:
					release_at = t
					break
				t += 1.0 / 240.0

	func meter_tick() -> void:
		p.inp.shoot_held = float(m.sync["t"]) < release_at
		_aim_goal(aim_z)

	# ------------------------------------------------------------------------ utilidades
	func _goto(tx: float, tz: float, arrive := 1.2, sprint := false) -> void:
		var inp := p.inp
		tx = clampf(tx, -(GD.BOUND_X - 2.4), GD.BOUND_X - 2.4)
		tz = clampf(tz, -(GD.BOUND_Z - 2.2), GD.BOUND_Z - 2.2)
		if absf(tz) < GD.GOAL_HALF + 0.8:
			tx = clampf(tx, -(GD.HALF_L - 0.7), GD.HALF_L - 0.7)
		var dv := Vector2(tx, tz) - pos2()
		var d := dv.length()
		var f := clampf(d / maxf(arrive, p.speed2d() * 0.22), 0.0, 1.0)
		var dir := dv.normalized() if d > 1e-4 else Vector2.ZERO
		inp.mx = dir.x * f
		inp.mz = dir.y * f
		inp.sprint = sprint and d > 4.0 and p.stamina > 20.0
		for q in p.team.players:
			if q == p:
				continue
			var ov := pos2() - Vector2(q.position.x, q.position.z)
			var od := ov.length()
			if od > 0.0 and od < 3.0:
				inp.mx += ov.x / od * (3.0 - od) * 0.25
				inp.mz += ov.y / od * (3.0 - od) * 0.25

	func _aim_goal(tz: float) -> void:
		var dv := Vector2(p.team.attack_x() - p.position.x, tz - p.position.z).normalized()
		p.inp.mx = dv.x * 0.35
		p.inp.mz = dv.y * 0.35

	func _nearest(list: Array, at: Vector2) -> Array:
		var best: Footballer = null
		var bd := 1e9
		for q in list:
			var d := at.distance_to(Vector2(q.position.x, q.position.z))
			if d < bd:
				bd = d
				best = q
		return [best, bd]

	func _avoid_walls() -> void:
		var inp := p.inp
		var bz := GD.BOUND_Z
		var bx := GD.BOUND_X
		var mg := 1.7
		if p.position.z > bz - mg and inp.mz > 0.0:
			inp.mz = -(p.position.z - (bz - mg)) * 1.5
		elif p.position.z < -bz + mg and inp.mz < 0.0:
			inp.mz = ((-bz + mg) - p.position.z) * 1.5
		if absf(p.position.x) > bx - mg and absf(p.position.z) >= GD.FENCE_GOAL_GAP - 1.0 and inp.mx * p.position.x > 0.0:
			inp.mx = -signf(p.position.x) * (absf(p.position.x) - (bx - mg)) * 1.5
		var v := Vector2(inp.mx, inp.mz)
		if v.length() > 1.0:
			v = v.normalized()
			inp.mx = v.x
			inp.mz = v.y

	func _lunge_safe(dir: Vector2, reach := 6.0) -> bool:
		var e := pos2() + dir * reach
		return absf(e.y) < GD.BOUND_Z - 1.4 and (absf(e.x) < GD.BOUND_X - 1.4 or absf(p.position.z) < GD.FENCE_GOAL_GAP)

	# ------------------------------------------------------------------------ esquivas
	func _dodge_check(dt: float) -> void:
		var L: Dictionary = p.team.level
		var threat := false
		for q in p.team.opponent.players:
			if q.tackle_t > 0.0 and not q.tackle_hit:
				var dv := pos2() - Vector2(q.position.x, q.position.z)
				if dv.length() < 5.0 and dv.normalized().dot(q.tackle_dir) > 0.5:
					threat = true
					break
			if q.charging == "tackle" and pos2().distance_to(Vector2(q.position.x, q.position.z)) < 3.0:
				threat = true
		if not threat:
			for pr in m.projectiles:
				if pr.kind == "misil" and pr.target == p and pos2().distance_to(Vector2(pr.pos.x, pr.pos.z)) < 5.0:
					threat = true
					break
		if not threat:
			threat_t = 0.0
			return
		threat_t += dt
		if threat_t >= float(L["reaccion"]) * 0.55 and p.dodge_cd <= 0.0 and rng.randf() < 0.5 + 0.5 * float(L["punteria"]):
			p.inp.dodge_p = true
			threat_t = 0.0

	# ------------------------------------------------------------------------ con balón
	func _with_ball(decide: bool) -> void:
		var team = p.team
		var inp := p.inp
		var L: Dictionary = team.level
		var prof: Dictionary = team.tdef["ai"]
		var side: int = team.side
		var gx: float = team.attack_x()
		var dist_goal := Vector2(gx - p.position.x, p.position.z).length()
		var opps: Array = []
		for q in team.opponent.players:
			if not q.busy():
				opps.append(q)
		var nn := _nearest(opps, pos2())
		var nopp: Footballer = nn[0]
		var dopp: float = nn[1]
		if p.charging == "shot" and charge_goal >= 0.0:          # carga en curso: suelta al llegar a la meta
			_aim_goal(aim_z)
			inp.shoot_held = p.charge < charge_goal - 0.04
			inp.shoot_rel = not inp.shoot_held
			if not inp.shoot_held:
				charge_goal = -1.0
			return
		if p.charging == "shot" and hyper_try:
			_aim_goal(aim_z)
			inp.shoot_held = true
			return
		charge_goal = -1.0
		hyper_try = false
		var k: Footballer = team.opponent.keeper
		var corner := -signf(k.position.z if absf(k.position.z) > 0.5 else rng.randf_range(-1, 1)) * (GD.GOAL_HALF - 1.3)
		if rng.randf() > float(L["punteria"]):
			corner = rng.randf_range(-2.5, 2.5)
		if decide and team.hyper_t > 0.0 and m._hyper_ready(p) and rng.randf() < 0.9:
			hyper_try = true
			aim_z = corner
			inp.shoot_p = true
			inp.shoot_held = true
			_aim_goal(corner)
			return
		var shoot_range := 13.0 + 17.0 * float(prof["rango_tiro"])
		if decide and dist_goal < shoot_range and p.position.x * side > 6.0 and act_cd <= 0.0 \
				and rng.randf() < 0.55 + 0.35 * float(L["punteria"]):
			aim_z = corner
			# apunta al punto dulce con una probabilidad que depende de la puntería (los líderes, más)
			var aim_sweet := rng.randf() < float(L["punteria"]) * (0.85 if p.is_leader else 0.5)
			if aim_sweet:
				charge_goal = rng.randf_range(GD.SWEET_SPOT.x + 0.06, GD.SWEET_SPOT.y - 0.02)
			else:
				charge_goal = clampf((0.4 + 0.6 * float(prof["potencia"])) * rng.randf_range(0.8, 1.1) * (1.0 if dist_goal > 14.0 else 0.85), 0.25, 1.0)
			act_cd = 0.8
			inp.shoot_p = true
			inp.shoot_held = true
			_aim_goal(corner)
			return
		var pressured := dopp < 4.0
		if decide and act_cd <= 0.0 and (pressured or rng.randf() < 0.06 + 0.14 * (1.0 - float(prof["regate"]))):
			var bp := _best_pass(pressured, opps)
			var q: Footballer = bp[0]
			if q != null:
				var dv := Vector2(q.position.x, q.position.z) - pos2()
				dv = dv.normalized()
				inp.mx = dv.x
				inp.mz = dv.y
				inp.target = q
				inp.pass_p = bp[1] == "pass"
				inp.lob_p = bp[1] == "lob"
				act_cd = 0.7
				return
		var wing: float = signf(p.position.z if absf(p.position.z) > 2.0 else (p.home.y if p.home.y != 0.0 else 1.0)) * float(prof["bandas"]) * 15.0
		var tx: float
		var tz: float
		if dist_goal > 26.0:
			tx = p.position.x + side * 10.0
			tz = wing
		else:
			tx = gx - side * 3.0
			tz = clampf(wing * 0.3, -4.0, 4.0)
		if nopp != null and dopp < 6.0:
			var away := (pos2() - Vector2(nopp.position.x, nopp.position.z)).normalized()
			var fw := (Vector2(tx, tz) - pos2()).normalized()
			if (Vector2(nopp.position.x, nopp.position.z) - pos2()).dot(fw) > 0.0:   # rival delante: rodéalo
				var perp := Vector2(-fw.y, fw.x) if away.dot(Vector2(-fw.y, fw.x)) > 0.0 else Vector2(fw.y, -fw.x)
				tx = p.position.x + fw.x * 8.0 + perp.x * 6.0
				tz = p.position.z + fw.y * 8.0 + perp.y * 6.0
			if dopp < 2.8 and decide and p.dodge_cd <= 0.0 and rng.randf() < float(prof["regate"]) * 0.4:
				inp.dodge_p = true
		_goto(tx, tz, 1.5, true)

	func _best_pass(pressured: bool, opps: Array) -> Array:
		var team = p.team
		var prof: Dictionary = team.tdef["ai"]
		var best: Footballer = null
		var best_s := -1e9
		var best_kind := "pass"
		for q in team.players:
			if q == p or q.busy():
				continue
			var qp := Vector2(q.position.x, q.position.z)
			var d := pos2().distance_to(qp)
			if d < 4.0 or d > 36.0:
				continue
			var progress: float = (q.position.x - p.position.x) * team.side
			var openness: float = _nearest(opps, qp)[1]
			var blocked := false
			for o in opps:
				if AIController.seg_dist(Vector2(o.position.x, o.position.z), pos2(), qp) < 2.2:
					blocked = true
			var s := 0.5 * progress + minf(openness, 12.0) - 0.08 * d - (10.0 if blocked else 0.0)
			s += 3.0 * float(prof["pase_corto"]) if d < 16.0 else 3.0 * float(prof["pase_largo"])
			if s > best_s:
				best = q
				best_s = s
				best_kind = "lob" if (blocked and d > 10.0) or (d > 20.0 and rng.randf() < float(prof["pase_largo"])) else "pass"
		if best != null and best_s > (-4.0 if pressured else 2.0):
			return [best, best_kind]
		return [null, "pass"]

	# ------------------------------------------------------------------------ sin balón
	func _without_ball(decide: bool) -> void:
		var team = p.team
		var inp := p.inp
		var L: Dictionary = team.level
		var prof: Dictionary = team.tdef["ai"]
		var ball: Ball = m.ball
		var holder: Footballer = ball.holder
		var opp_holder: Footballer = holder if holder != null and holder.team != team else null
		if p.charging == "tackle" and tackle_goal >= 0.0:
			if opp_holder == null:
				tackle_goal = -1.0
			else:
				var dv := Vector2(opp_holder.position.x, opp_holder.position.z) - pos2()
				var d := dv.length()
				dv = dv.normalized()
				inp.mx = dv.x * 0.35
				inp.mz = dv.y * 0.35
				var release := p.charge >= tackle_goal or d < 2.6
				inp.shoot_held = not release
				inp.shoot_rel = release
				if release:
					tackle_goal = -1.0
				return
		tackle_goal = -1.0
		# 1) orbe
		if not m.orb.is_empty():
			var mates: Array = []
			for q in team.players:
				if not q.busy() and not (team.is_human and team.controlled == q):
					mates.append(q)
			var nr := _nearest(mates, Vector2(m.orb["x"], m.orb["z"]))
			if nr[0] == p and nr[1] < 10.0 + 33.0 * float(L["orbe"]):
				_goto(m.orb["x"], m.orb["z"], 0.5, true)
				return
		# 2) caja de objetos cercana
		if p.item == "" and holder != p and rng.randf() < 0.9:
			var best: Dictionary = {}
			var bd := 1e9
			for bx in m.boxes:
				var d2 := pos2().distance_to(Vector2(bx["x"], bx["z"]))
				if bx["active"] and d2 < bd:
					best = bx
					bd = d2
			if not best.is_empty() and bd < 9.0 + 8.0 * float(prof["objetos"]) and (opp_holder == null or bd < 5.0):
				_goto(best["x"], best["z"], 0.5, bd > 6.0)
				return
		# 3) balón libre: el más cercano lo persigue
		if holder == null:
			var nb := _nearest(team.players, Vector2(ball.position.x, ball.position.z))
			if nb[0] == p:
				var t := minf(1.0, pos2().distance_to(Vector2(ball.position.x, ball.position.z)) / maxf(8.0, float(p.attrs["run_speed"])))
				_goto(ball.position.x + ball.vel.x * t * 0.6, ball.position.z + ball.vel.z * t * 0.6, 0.6, true)
				return
			_support(ball.position.x, ball.position.z, prof)
			return
		# 4) el rival tiene el balón: presionar o cubrir
		if opp_holder != null:
			var order: Array = team.players.duplicate()
			var hp := Vector2(opp_holder.position.x, opp_holder.position.z)
			order.sort_custom(func(a, b): return Vector2(a.position.x, a.position.z).distance_to(hp) < Vector2(b.position.x, b.position.z).distance_to(hp))
			var n_press := 2 if float(prof["presion"]) > 0.5 else 1
			if order.slice(0, n_press).has(p):
				_press(opp_holder, decide)
			else:
				_cover(opp_holder)
			return
		# 5) mi equipo tiene el balón: desmarque
		_support(holder.position.x, holder.position.z, prof)

	func _press(h: Footballer, decide: bool) -> void:
		var L: Dictionary = p.team.level
		var prof: Dictionary = p.team.tdef["ai"]
		var tgt := Vector2(h.position.x + h.vel.x * 0.25, h.position.z + h.vel.z * 0.25)
		var dv := tgt - pos2()
		var d := dv.length()
		dv = dv.normalized()
		_goto(tgt.x, tgt.y, 0.8, true)
		if act_cd > 0.0 or not decide or p.recover_t > 0.0 or not _lunge_safe(dv):
			return
		var base := float(L["placaje"]) * (0.35 + 0.65 * float(prof["placaje"]))
		if d < 2.0 and rng.randf() < base * 0.8:
			p.inp.mx = dv.x
			p.inp.mz = dv.y
			p.inp.lob_p = true                                     # placaje rápido
			act_cd = 1.0
		elif d > 2.2 and d < 4.5 and float(prof["placaje"]) > 0.5 and rng.randf() < 0.35 * float(prof["placaje"]) * float(L["placaje"]):
			tackle_goal = rng.randf_range(0.5, 1.0)              # placaje fuerte cargado
			p.inp.shoot_p = true
			p.inp.shoot_held = true
			p.inp.mx = dv.x * 0.35
			p.inp.mz = dv.y * 0.35
			act_cd = 1.4

	func _cover(h: Footballer) -> void:
		var team = p.team
		var push: float = ROLE_PUSH.get(p.pdef["role"], 0.5)
		var own_x: float = team.own_x()
		var tx := clampf(own_x + (h.position.x - own_x) * (0.30 + 0.25 * push), -GD.HALF_L + 4.0, GD.HALF_L - 4.0)
		var tz: float = h.position.z * 0.45 + p.home.y * 0.4
		_goto(tx, tz, 1.5, pos2().distance_to(Vector2(tx, tz)) > 12.0)

	## Desmarque: por delante del portador, en el carril contrario y lejos de los marcadores.
	func _support(hx: float, hz: float, prof: Dictionary) -> void:
		var team = p.team
		var side: int = team.side
		var push: float = ROLE_PUSH.get(p.pdef["role"], 0.5)
		var hu: float = p.home.x * side
		var holder_u := hx * side
		var u := clampf(maxf(hu, holder_u - 4.0 + 10.0 * push), -GD.HALF_L + 5.0, GD.HALF_L - 5.0)
		var lane := 1.0 if p.idx % 2 == 1 else -1.0
		if absf(hz) > 6.0:
			lane = -signf(hz)
		var tz := clampf(lane * (6.0 + 10.0 * float(prof["bandas"])), -GD.BOUND_Z + 5.0, GD.BOUND_Z - 5.0)
		var tx := side * u
		if Vector2(tx - hx, tz - hz).length() < 6.0:
			tx -= side * 4.0
		var nr := _nearest(team.opponent.players, Vector2(tx, tz))
		if nr[0] != null and nr[1] < 4.0:
			var o: Footballer = nr[0]
			var ov := (Vector2(tx, tz) - Vector2(o.position.x, o.position.z)).normalized()
			tx += ov.x * (4.0 - nr[1])
			tz += ov.y * (4.0 - nr[1])
		_goto(tx, tz, 2.0, pos2().distance_to(Vector2(tx, tz)) > 14.0)

	# ------------------------------------------------------------------------ objetos
	func _maybe_item(dt: float, decide: bool) -> void:
		if p.item == "" or p.recover_t > 0.0:
			item_t = 0.0
			return
		var L: Dictionary = p.team.level
		var prof: Dictionary = p.team.tdef["ai"]
		item_t += dt
		if item_t < float(L["uso_objeto"]) or not decide:
			return
		var opps: Array = []
		for q in p.team.opponent.players:
			if not q.air:
				opps.append(q)
		var nr := _nearest(opps, pos2())
		var near: Footballer = nr[0]
		var d: float = nr[1]
		var holder: Footballer = m.ball.holder
		var use := false
		var aim := Vector2.INF
		match p.item:
			"bomba":
				if near != null and d > 3.0 and d < 14.0:
					use = true
					aim = Vector2(near.position.x + near.vel.x * 0.4, near.position.z + near.vel.z * 0.4)
			"misil":
				if opps.has(holder) or (near != null and d < 30.0):
					var tg: Footballer = holder if opps.has(holder) else near
					use = true
					aim = Vector2(tg.position.x, tg.position.z)
			"turbo":
				use = p.speed2d() > 3.0 or holder == p
			"escudo":
				var tackling := false
				for o in opps:
					if o.tackle_t > 0.0:
						tackling = true
				use = (near != null and d < 6.0) or tackling
			"trampa":
				use = near != null and d < 12.0 and opps.has(holder)
		if use and rng.randf() < 0.4 + 0.5 * float(prof["objetos"]):
			if aim != Vector2.INF:
				var dv := (aim - pos2()).normalized()
				p.inp.mx = dv.x
				p.inp.mz = dv.y
			p.inp.item_p = true
			item_t = 0.0
