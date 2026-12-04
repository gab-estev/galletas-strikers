extends Node
## Genera la «realidad» de los casos de prueba del Asistente de jugada con la física y la IA del propio juego.
## Para cada caso (distancia a la portería, rivales cerca) coloca la jugada N veces con semillas distintas,
## una vez TIRANDO y otra PASANDO al compañero mejor situado, simula 6 s y cuenta los goles.
## Lo correcto es la acción que marcó más goles (si empatan, «pasa»: conservar el balón).
## Uso:  godot --headless --path . res://tools/evaluar_casos.tscn
## Imprime las líneas listas para pegar en GameData.ASSIST_CASES.

const GD := preload("res://scripts/game_data.gd")
const N := 40
const SIM_SECONDS := 6.0

var m: MatchManager


func _ready() -> void:
	m = load("res://scenes/match.tscn").instantiate()
	m.config = {"team_a": 0, "team_b": 1, "human_team": -1, "duration": 99999.0, "seed": 1}
	m.external_drive = true
	m.visuals = false
	add_child(m)
	var cases: Array = GD.ASSIST_CASES if GD.ASSIST_CASES.size() > 0 else []
	var out: Array = []
	for c in cases:
		var d: float = c["d"]
		var r: int = c["r"]
		var goals_shot := 0
		var goals_pass := 0
		for k in N:
			goals_shot += _trial(d, r, "tira", 5000 + k * 7)
			goals_pass += _trial(d, r, "pasa", 5000 + k * 7)
		var truth := "tira" if goals_shot > goals_pass else "pasa"
		out.append('\t{"d": %.1f, "r": %d, "real": "%s", "gol_tirando": %d, "gol_pasando": %d, "n": %d},' % [d, r, truth, goals_shot, goals_pass, N])
		print("caso %4.1f m, %d rivales: tirando %2d/%d goles, pasando %2d/%d -> %s" % [d, r, goals_shot, N, goals_pass, N, truth])
	print("\n--- para pegar en game_data.gd ---")
	for l in out:
		print(l)
	get_tree().quit()


func _trial(d: float, r: int, action: String, seed_: int) -> int:
	m.rng.seed = seed_
	var rng := m.rng
	var atk: MatchManager.Team = m.teams[0]
	var dfn: MatchManager.Team = m.teams[1]
	m._place_kickoff(atk)
	m.state = "playing"
	m.time_left = 99999.0
	atk.hyper_t = 0.0
	dfn.hyper_t = 0.0
	m.orb = {}
	m.orb_timer = 9999.0
	for bx in m.boxes:
		bx["active"] = false
		bx["t"] = 9999.0
	var gx := atk.attack_x()
	var z0 := rng.randf_range(-4.0, 4.0)
	var to_goal := Vector2(1, 0)
	var shooter: Footballer = atk.players[2]                  # delantero (sin bonus de capitán)
	shooter.position = Vector3(gx - d, 0, z0)
	shooter.heading = 90.0
	# compañeros: uno de apoyo por delante en el otro carril y el resto detrás
	var mates: Array = []
	for q in atk.players:
		if q != shooter:
			mates.append(q)
	var lane := -signf(z0) if absf(z0) > 0.5 else 1.0
	mates[0].position = Vector3(clampf(gx - d + 6.0, -30.0, gx - 4.0), 0, clampf(z0 + lane * 9.0, -18.0, 18.0))
	mates[1].position = Vector3(gx - d - 6.0, 0, z0 - lane * 7.0)
	mates[2].position = Vector3(gx - d - 14.0, 0, rng.randf_range(-8, 8))
	# rivales: r cerca (a 2,5–4,5 m, delante o a los lados) y el resto lejos, detrás de la jugada
	for i in dfn.players.size():
		var q: Footballer = dfn.players[i]
		if i < r:
			var ang := deg_to_rad(rng.randf_range(-75.0, 75.0))
			var dist := rng.randf_range(2.5, 4.5)
			var v := to_goal.rotated(ang) * dist
			q.position = Vector3(shooter.position.x + v.x, 0, shooter.position.z + v.y)
		else:
			q.position = Vector3(gx - d - rng.randf_range(10.0, 18.0), 0, rng.randf_range(-14, 14))
	m.ball.holder = shooter
	m._update_ball(0.0)
	var before := atk.score
	if action == "tira":
		var tz := rng.randf_range(-3.0, 3.0)
		var aim := Vector2(gx - shooter.position.x, tz - shooter.position.z).normalized()
		shooter.inp.mx = aim.x
		shooter.inp.mz = aim.y
		m._release_shot(shooter, 0.7, false)
	else:
		shooter.inp.mx = 1.0
		shooter.inp.mz = 0.0
		shooter.inp.target = mates[0]
		m._do_pass(shooter, false)
	var steps := int(SIM_SECONDS * 30.0)
	for s in steps:
		m.step(1.0 / 30.0)
		if m.state != "playing":
			break
	return 1 if atk.score > before else 0
