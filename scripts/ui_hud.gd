extends Node
## Escena principal: carga (síntesis del audio), menús, elección de equipo y equipamiento, rival y dificultad,
## copa de 4 equipos, HUD del partido (marcador, reloj, objeto, barras Hyper, carga de tiro con punto dulce,
## medidor CURVO con dos zonas verdes, duelo de botones, avisos), pausa y resultados.
## Todo se maneja con D-Pad / stick (o WASD / flechas), Cruz = aceptar, Círculo = volver, Options = pausa.

const GD := preload("res://scripts/game_data.gd")
const MATCH_SCENE := preload("res://scenes/match.tscn")

var ui: CanvasLayer
var screen := ""
var screens := {}
var showcase: Node3D
var show_actors: Array = []
var show_cam: Camera3D
var match_node: MatchManager
var hud: Control
var pause_box: Control
var _menus := {}                    # pantalla -> {items:[labels], i, marker, actions:[callables]}
var _t := 0.0
var _hud_refs := {}
var _toasts: Array = []
var _big_t := 0.0
var _sel_team := 0
var _gear_slot := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	ui = CanvasLayer.new()
	ui.layer = 10
	add_child(ui)
	_build_loading()
	_build_main_menu()
	_build_controls()
	_build_assist()
	_build_team_select()
	_build_gear()
	_build_opponent()
	_build_cup()
	_build_results()
	_build_pause()
	go("loading")


# =============================================================================== utilidades de interfaz
func _c(key: String) -> Color:
	return Color.html(GD.UI_COLORS.get(key, key))


func _label(parent: Control, text: String, pos: Vector2, size := 22, col := "text", align := HORIZONTAL_ALIGNMENT_CENTER, width := 0.0) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", _c(col) if GD.UI_COLORS.has(col) else Color.html(col))
	l.add_theme_constant_override("outline_size", maxi(4, size / 5))
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.75))
	l.horizontal_alignment = align
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var w := width if width > 0.0 else 1200.0
	l.size = Vector2(w, size * 1.5)
	match align:
		HORIZONTAL_ALIGNMENT_CENTER:
			l.position = pos - Vector2(w / 2.0, size * 0.75)
		HORIZONTAL_ALIGNMENT_RIGHT:
			l.position = pos - Vector2(w, size * 0.75)
		_:
			l.position = pos - Vector2(0, size * 0.75)
	parent.add_child(l)
	return l


func _rect(parent: Control, pos: Vector2, size: Vector2, col: Color, radius := 10) -> Panel:
	var p := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = col
	sb.set_corner_radius_all(radius)
	p.add_theme_stylebox_override("panel", sb)
	p.position = pos
	p.size = size
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	return p


func _screen(name_: String) -> Control:
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.visible = false
	ui.add_child(c)
	screens[name_] = c
	return c


func _bar(parent: Control, pos: Vector2, size: Vector2, col: Color) -> Array:
	var bg := _rect(parent, pos, size, Color("#1b2147"), 4)
	var fill := _rect(parent, pos, size, col, 4)
	return [bg, fill, size.x]


func _set_bar(bar: Array, frac: float, col: Variant = null) -> void:
	var fill: Panel = bar[1]
	fill.size.x = maxf(2.0, float(bar[2]) * clampf(frac, 0.0, 1.0))
	if col != null:
		(fill.get_theme_stylebox("panel") as StyleBoxFlat).bg_color = col


## Lista vertical navegable: devuelve el diccionario de estado.
func _menu(parent: Control, name_: String, items: Array, pos: Vector2, size := 30, spacing := 56.0, width := 520.0) -> Dictionary:
	var marker := _rect(parent, Vector2(pos.x - width / 2.0, pos.y - spacing * 0.42), Vector2(width, spacing * 0.84), _c("panel_hi"), 12)
	var labels: Array = []
	var actions: Array = []
	for k in items.size():
		labels.append(_label(parent, items[k][0], Vector2(pos.x, pos.y + k * spacing), size))
		actions.append(items[k][1])
	var m := {"labels": labels, "actions": actions, "i": 0, "marker": marker, "pos": pos, "spacing": spacing}
	_menus[name_] = m
	_menu_refresh(m)
	return m


func _menu_refresh(m: Dictionary) -> void:
	var marker: Panel = m["marker"]
	marker.position.y = m["pos"].y + m["i"] * m["spacing"] - m["spacing"] * 0.42
	for k in m["labels"].size():
		(m["labels"][k] as Label).add_theme_color_override("font_color", _c("neon") if k == m["i"] else _c("text"))


## Navega la lista; devuelve -1/+1 si se pulsó izquierda/derecha (filas con valores).
func _menu_input(m: Dictionary) -> int:
	var n: int = m["labels"].size()
	if Input.is_action_just_pressed("menu_up"):
		m["i"] = posmod(m["i"] - 1, n)
		SoundSynth.play("menu_move")
		_menu_refresh(m)
	elif Input.is_action_just_pressed("menu_down"):
		m["i"] = posmod(m["i"] + 1, n)
		SoundSynth.play("menu_move")
		_menu_refresh(m)
	if Input.is_action_just_pressed("menu_accept"):
		var cb: Variant = m["actions"][m["i"]]
		if cb is Callable:
			SoundSynth.play("menu_select")
			(cb as Callable).call()
	var d := 0
	if Input.is_action_just_pressed("menu_right"):
		d = 1
	elif Input.is_action_just_pressed("menu_left"):
		d = -1
	return d


func _stat_bars(parent: Control, pos: Vector2) -> Array:
	var rows: Array = []
	for k in GD.STAT_KEYS.size():
		var key: String = GD.STAT_KEYS[k]
		var y := pos.y + k * 40.0
		_label(parent, GD.STAT_LABELS[key], Vector2(pos.x - 14, y), 20, "muted", HORIZONTAL_ALIGNMENT_RIGHT, 160)
		var bar := _bar(parent, Vector2(pos.x, y - 9), Vector2(220, 18), _c("neon"))
		var val := _label(parent, "", Vector2(pos.x + 234, y), 20, "text", HORIZONTAL_ALIGNMENT_LEFT, 120)
		rows.append([key, bar, val])
	return rows


func _set_stats(rows: Array, fin: Dictionary, base: Dictionary = {}) -> void:
	for r in rows:
		var key: String = r[0]
		var d: int = int(fin[key]) - (int(base[key]) if base.has(key) else int(fin[key]))
		var col := _c("good") if d > 0 else (_c("bad") if d < 0 else _c("neon"))
		_set_bar(r[1], float(fin[key]) / 10.0, col)
		(r[2] as Label).text = str(fin[key]) + ((" (%+d)" % d) if d != 0 else "")


func go(name_: String) -> void:
	for k in screens:
		screens[k].visible = k == name_
	screen = name_
	match name_:
		"menu":
			_ensure_showcase()
			_show_team(GameData.team_id, GameData.gear, true)
		"team":
			_sel_team = GameData.team_id
			_refresh_team()
		"gear":
			_gear_slot = 0
			_refresh_gear()
			_show_team(GameData.team_id, GameData.gear, true)
		"opponent":
			if GameData.opp_id == GameData.team_id:
				GameData.opp_id = (GameData.team_id + 1) % 4
			_refresh_opponent()
		"cup":
			_refresh_cup()
		"results":
			_refresh_results()
		"assist":
			_assist_show()


# =============================================================================== escena 3D de los menús
func _ensure_showcase() -> void:
	if showcase != null:
		return
	showcase = Node3D.new()
	add_child(showcase)
	var fx := FX.new()
	showcase.add_child(fx)
	var st := StadiumBuilder.new()
	showcase.add_child(st)
	st.setup(fx)
	show_cam = Camera3D.new()
	showcase.add_child(show_cam)
	show_cam.position = Vector3(0, 3.2, 13.5)
	show_cam.look_at(Vector3(0, 1.6, 0))
	show_cam.fov = 40
	show_cam.current = true


func _free_showcase() -> void:
	if showcase:
		showcase.queue_free()
		showcase = null
		show_actors.clear()


func _show_team(team_id: int, gear: Dictionary, squad: bool, celebrate := false) -> void:
	_ensure_showcase()
	for a in show_actors:
		a.queue_free()
	show_actors.clear()
	var t: Dictionary = GameData.get_team(team_id)
	var roster: Array = [t["players"][0]]
	if squad:
		roster += t["players"].slice(1) + [t["keeper"]]
	var spots := [Vector3(0, 0, 1.2), Vector3(-4.6, 0, -1.6), Vector3(-2.3, 0, -2.6), Vector3(2.3, 0, -2.6), Vector3(4.6, 0, -1.6)]
	for i in roster.size():
		var f := Footballer.new()
		showcase.add_child(f)
		f.setup(roster[i], t, gear)
		f.position = spots[i]
		if i == 0:
			f.scale = Vector3.ONE * 1.3
		f.set_meta("ph", i * 0.9)
		if celebrate:
			f.set_vis_state("celebrate")
		show_actors.append(f)


func _animate_showcase(delta: float) -> void:
	for f in show_actors:
		var ph: float = f.get_meta("ph")
		f.rotation.y = deg_to_rad(15.0 * sin(_t * 0.7 + ph))
		f.animate(delta, 0.0, false)
		f.set_flair(f.is_leader)


# =============================================================================== pantallas
func _build_loading() -> void:
	var s := _screen("loading")
	var bg := ColorRect.new()
	bg.color = _c("bg")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	s.add_child(bg)
	_label(s, "STRIKERS ARENA 3D", Vector2(640, 300), 64, "neon")
	var msg := _label(s, "Sintetizando sonidos…", Vector2(640, 380), 24, "muted")
	var bar := _bar(s, Vector2(440, 420), Vector2(400, 14), _c("neon"))
	_hud_refs["load_msg"] = msg
	_hud_refs["load_bar"] = bar


func _build_main_menu() -> void:
	var s := _screen("menu")
	_rect(s, Vector2(380, 60), Vector2(520, 120), Color(0.03, 0.04, 0.12, 0.7), 18)
	_label(s, "STRIKERS ARENA 3D", Vector2(640, 100), 54, "neon")
	_label(s, "Fútbol arcade 5v5 · 4 equipos · 4 líderes", Vector2(640, 150), 20, "muted")
	_rect(s, Vector2(380, 392), Vector2(520, 318), Color(0.03, 0.04, 0.12, 0.72), 18)
	_menu(s, "menu", [
		["Partido rápido", func(): _start_mode("quick")],
		["Copa de 4 equipos", func(): _start_mode("cup")],
		["Calidad: " + GameData.quality.capitalize(), null],
		["Asistente de jugada", func(): go("assist")],
		["Controles", func(): go("controls")],
		["Salir", func(): get_tree().quit()],
	], Vector2(640, 420), 28, 50.0, 460.0)


## Media cancha vista desde arriba con las zonas de la regla: verde = tira (si hay 0–1 rivales cerca), azul = pasa.
class ZonePitch:
	extends Control
	const PX := 9.0                       # píxeles por metro
	var cut := 20.0
	var mark_d := -1.0                    # distancia escrita (o -1 si no hay)
	var mark_r := 0
	var mark_tira := true

	func _draw() -> void:
		var W := 44.0 * PX
		var H := 36.0 * PX
		var o := Vector2((size.x - W) / 2.0, 6.0)
		var goal := o + Vector2(W / 2.0, 0)
		draw_rect(Rect2(o, Vector2(W, H)), Color("#2f7d2c"))
		for i in 6:                                     # franjas de césped
			if i % 2 == 1:
				draw_rect(Rect2(o + Vector2(0, i * H / 6.0), Vector2(W, H / 6.0)), Color(0, 0, 0, 0.08))
		draw_rect(Rect2(o, Vector2(W, H)), Color(0.24, 0.45, 1.0, 0.22))           # todo «pasa»…
		var r := cut * PX                                                       # …salvo el círculo de «tira»
		var pts := PackedVector2Array()
		pts.append(goal)
		for k in 65:
			var a := lerpf(0.0, PI, k / 64.0)
			var pnt := goal + Vector2(cos(a), sin(a)) * r
			pts.append(Vector2(clampf(pnt.x, o.x, o.x + W), clampf(pnt.y, o.y, o.y + H)))
		draw_colored_polygon(pts, Color(0.2, 0.95, 0.4, 0.42))
		draw_arc(goal, r, 0.0, PI, 64, Color(0.75, 1.0, 0.8), 3.0, true)
		var w := Color(1, 1, 1, 0.85)
		draw_rect(Rect2(o, Vector2(W, H)), w, false, 2.0)
		draw_rect(Rect2(goal + Vector2(-13.0 * PX, 0), Vector2(26.0 * PX, 12.0 * PX)), w, false, 2.0)
		draw_rect(Rect2(goal + Vector2(-7.0 * PX, 0), Vector2(14.0 * PX, 5.0 * PX)), w, false, 2.0)
		draw_rect(Rect2(goal + Vector2(-5.5 * PX, -5), Vector2(11.0 * PX, 5)), Color.WHITE)
		draw_string(ThemeDB.fallback_font, goal + Vector2(-40, r + 22 if r < H - 30 else H - 10), "corte %d m" % int(cut), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.85, 1, 0.9))
		draw_string(ThemeDB.fallback_font, o + Vector2(8, 22), "TIRA (0–1 rivales cerca)", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.6, 1, 0.7))
		draw_string(ThemeDB.fallback_font, o + Vector2(8, H - 10), "PASA", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(0.7, 0.85, 1))
		if mark_d >= 0.0:                                                      # tu jugada
			var pos := goal + Vector2(0, minf(mark_d, 36.0) * PX)
			for i in mark_r:
				var a2 := deg_to_rad(-60.0 + 120.0 * (i + 0.5) / maxf(1.0, mark_r))
				draw_circle(pos + Vector2(sin(a2), -cos(a2)) * 22.0, 6.0, Color("#ff4d6d"))
			draw_circle(pos, 9.0, Color("#ffd166") if mark_tira else Color("#35e0ff"))
			draw_circle(pos, 9.0, Color.BLACK, false, 2.0)


## Asistente de jugada: Entrada · Sugerencia · Por qué · Límite y quién decide (decide por reglas),
## con las zonas pintadas en la cancha, un control para mover el corte, pruebas guardadas y evaluación.
func _build_assist() -> void:
	var s := _screen("assist")
	_rect(s, Vector2(30, 18), Vector2(1220, 684), Color(0.03, 0.04, 0.12, 0.95), 18)
	_label(s, "ASISTENTE DE JUGADA", Vector2(640, 48), 32, "neon")
	_label(s, "¿Tiro o pase? Escribe la jugada y pulsa Sugerir. Al final decides tú.", Vector2(640, 82), 17, "muted")
	_label(s, "ENTRADA", Vector2(60, 114), 15, "warn", HORIZONTAL_ALIGNMENT_LEFT, 300)
	_label(s, "Distancia a la portería (m)", Vector2(60, 148), 20, "text", HORIZONTAL_ALIGNMENT_LEFT, 320)
	_label(s, "Rivales cerca (0 a 4)", Vector2(60, 196), 20, "text", HORIZONTAL_ALIGNMENT_LEFT, 320)
	var fields: Array = []
	for k in 2:
		var le := LineEdit.new()
		le.position = Vector2(360, 128 + k * 48)
		le.size = Vector2(130, 40)
		le.add_theme_font_size_override("font_size", 22)
		le.placeholder_text = "ej. 14" if k == 0 else "ej. 1"
		le.text_submitted.connect(func(_t): _assist_run())
		s.add_child(le)
		fields.append(le)
	_hud_refs["assist_fields"] = fields
	_button(s, "Sugerir", Vector2(510, 128), Vector2(120, 88), _assist_run, 24)
	_hud_refs["assist_aviso"] = _label(s, "", Vector2(60, 244), 18, "bad", HORIZONTAL_ALIGNMENT_LEFT, 580)
	var y := 276.0
	for t in [["SUGERENCIA", "assist_sug", 32, 40], ["POR QUÉ", "assist_why", 18, 62], ["LÍMITE Y QUIÉN DECIDE", "assist_lim", 16, 62]]:
		_label(s, t[0], Vector2(60, y), 15, "warn", HORIZONTAL_ALIGNMENT_LEFT, 400)
		var l := _label(s, "", Vector2(60, y + 34), t[2], "text", HORIZONTAL_ALIGNMENT_LEFT, 580)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		l.position.y = y + 18
		l.size.y = t[3]
		_hud_refs[t[1]] = l
		y += 96.0 if t[0] != "SUGERENCIA" else 70.0
	_hud_refs["btn_tests"] = _button(s, "Pruebas guardadas", Vector2(60, 566), Vector2(280, 44), func(): _assist_report("tests"), 18)
	_hud_refs["btn_eval"] = _button(s, "Evaluar 10 casos nuevos", Vector2(352, 566), Vector2(288, 44), func(): _assist_report("eval"), 18)
	_hud_refs["btn_zones"] = _button(s, "", Vector2(60, 618), Vector2(580, 40), _assist_toggle_zones, 17)
	# derecha: la regla dibujada en la cancha y el control del corte
	_label(s, "LA REGLA EN LA CANCHA (la portería rival está arriba)", Vector2(670, 114), 15, "warn", HORIZONTAL_ALIGNMENT_LEFT, 560)
	var pitch := ZonePitch.new()
	pitch.position = Vector2(670, 126)
	pitch.size = Vector2(550, 340)
	pitch.clip_contents = true
	s.add_child(pitch)
	_hud_refs["assist_pitch"] = pitch
	_hud_refs["assist_cut_lbl"] = _label(s, "", Vector2(670, 494), 19, "text", HORIZONTAL_ALIGNMENT_LEFT, 560)
	var sl := HSlider.new()
	sl.min_value = GD.ASSIST_DIST_RANGE.x
	sl.max_value = GD.ASSIST_DIST_RANGE.y
	sl.step = 1.0
	sl.value = GameData.assist_max_dist
	sl.position = Vector2(670, 516)
	sl.size = Vector2(550, 32)
	sl.value_changed.connect(_assist_cut_changed)
	s.add_child(sl)
	_hud_refs["assist_slider"] = sl
	var hint := _label(s, "Mueve el corte con el ratón o con las flechas; la pantalla y las zonas del partido usan el nuevo corte.", Vector2(670, 566), 14, "muted", HORIZONTAL_ALIGNMENT_LEFT, 550)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.position.y = 556
	hint.size = Vector2(550, 44)
	hint.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_button(s, "Volver al corte de 20 m", Vector2(670, 618), Vector2(300, 40), func(): sl.value = GD.ASSIST_DEFAULT_DIST, 16)
	_hud_refs["assist_rule"] = _label(s, "", Vector2(640, 676), 15, "muted", HORIZONTAL_ALIGNMENT_CENTER, 1160)
	# informe (pruebas guardadas o evaluación) sobre la columna derecha
	var rep_box := _rect(s, Vector2(660, 104), Vector2(570, 586), Color(0.05, 0.07, 0.18, 0.99), 14)
	rep_box.visible = false
	var rt := RichTextLabel.new()
	rt.bbcode_enabled = true
	rt.fit_content = false
	rt.scroll_active = true
	rt.position = Vector2(18, 14)
	rt.size = Vector2(534, 520)
	rt.add_theme_font_size_override("normal_font_size", 14)
	rt.add_theme_font_size_override("bold_font_size", 14)
	rep_box.add_child(rt)
	_button(rep_box, "Cerrar", Vector2(400, 536), Vector2(150, 40), func(): rep_box.visible = false, 16)
	_hud_refs["assist_report"] = rep_box
	_hud_refs["assist_report_txt"] = rt
	_label(s, "Esc / Círculo: volver", Vector2(1150, 48), 13, "muted", HORIZONTAL_ALIGNMENT_RIGHT, 300)


func _button(parent: Control, text: String, pos: Vector2, size: Vector2, cb: Callable, fs := 18) -> Button:
	var b := Button.new()
	b.text = text
	b.position = pos
	b.size = size
	b.add_theme_font_size_override("font_size", fs)
	b.pressed.connect(cb)
	b.focus_mode = Control.FOCUS_ALL
	parent.add_child(b)
	return b


func _assist_show() -> void:
	(_hud_refs["assist_slider"] as HSlider).set_value_no_signal(GameData.assist_max_dist)
	(_hud_refs["assist_report"] as Control).visible = false
	_assist_refresh_static()
	(_hud_refs["assist_fields"][0] as LineEdit).grab_focus()


func _assist_refresh_static() -> void:
	var cut := GameData._num(GameData.assist_max_dist)
	(_hud_refs["assist_rule"] as Label).text = "Regla: tira si estás a %s m o menos y hay %d rival o menos cerca; si no, pasa." % [cut, GameData.assist_max_rivals]
	(_hud_refs["assist_cut_lbl"] as Label).text = "Corte de distancia: %s m" % cut
	(_hud_refs["btn_zones"] as Button).text = "Zonas y aviso en el partido: %s (pulsa para cambiar)" % ("SÍ" if GameData.assist_show_zones else "NO")
	var pitch: ZonePitch = _hud_refs["assist_pitch"]
	pitch.cut = GameData.assist_max_dist
	pitch.queue_redraw()


func _assist_cut_changed(v: float) -> void:
	GameData.assist_max_dist = v
	_assist_refresh_static()
	var f: Array = _hud_refs["assist_fields"]
	if (f[0] as LineEdit).text.strip_edges() != "":
		_assist_run(true)
	if (_hud_refs["assist_report"] as Control).visible and _hud_refs.get("assist_report_kind", "") == "eval":
		_assist_report("eval", true)


func _assist_toggle_zones() -> void:
	GameData.assist_show_zones = not GameData.assist_show_zones
	SoundSynth.play("menu_move")
	_assist_refresh_static()


func _assist_run(quiet := false) -> void:
	var f: Array = _hud_refs["assist_fields"]
	var r := GameData.assist_suggest((f[0] as LineEdit).text, (f[1] as LineEdit).text)
	var aviso: Label = _hud_refs["assist_aviso"]
	var pitch: ZonePitch = _hud_refs["assist_pitch"]
	if not r["ok"]:
		aviso.text = "Aviso: " + str(r["aviso"])
		aviso.add_theme_color_override("font_color", _c("bad"))
		for k in ["assist_sug", "assist_why", "assist_lim"]:
			(_hud_refs[k] as Label).text = ""
		pitch.mark_d = -1.0
		pitch.queue_redraw()
		if not quiet:
			SoundSynth.play("sync_fail")
		return
	aviso.text = "Entrada: " + str(r["entrada"])
	aviso.add_theme_color_override("font_color", _c("muted"))
	(_hud_refs["assist_sug"] as Label).text = r["sugerencia"]
	(_hud_refs["assist_sug"] as Label).add_theme_color_override("font_color", _c("good") if r["decision"] == "tira" else _c("neon"))
	(_hud_refs["assist_why"] as Label).text = r["porque"]
	(_hud_refs["assist_lim"] as Label).text = r["limite"]
	pitch.mark_d = float((f[0] as LineEdit).text.strip_edges().replace(",", "."))
	pitch.mark_r = int((f[1] as LineEdit).text.strip_edges())
	pitch.mark_tira = r["decision"] == "tira"
	pitch.queue_redraw()
	if not quiet:
		SoundSynth.play("menu_select")


func _assist_report(kind: String, keep_open := false) -> void:
	var box: Control = _hud_refs["assist_report"]
	if box.visible and _hud_refs.get("assist_report_kind", "") == kind and not keep_open:
		box.visible = false
		return
	_hud_refs["assist_report_kind"] = kind
	var rt: RichTextLabel = _hud_refs["assist_report_txt"]
	var t := ""
	if kind == "tests":
		var res := GameData.assist_saved_tests()
		var good := 0
		t += "[b][color=#35e0ff]PRUEBAS GUARDADAS[/color][/b]\n[color=#8f9bd6]Con la regla por defecto (20 m y 1 rival). Incluyen los bordes 20/21 m y 1/2 rivales.[/color]\n\n"
		t += "[table=5][cell][b]Distancia  [/b][/cell][cell][b]Rivales  [/b][/cell][cell][b]Esperado  [/b][/cell][cell][b]Obtenido  [/b][/cell][cell][b]Resultado[/b][/cell]"
		for e in res:
			good += 1 if e["ok"] else 0
			t += "[cell]%s m[/cell][cell]%s[/cell][cell]%s[/cell][cell]%s[/cell][cell]%s[/cell]" % [e["d"], e["r"], e["esperado"], e["obtenido"],
				"[color=#7bd389]bien[/color]" if e["ok"] else "[color=#ff4d6d]FALLA[/color]"]
		t += "[/table]\n\n[b]%d de %d bien.[/b]" % [good, res.size()]
	else:
		var ev := GameData.assist_evaluate()
		t += "[b][color=#35e0ff]EVALUACIÓN CON 10 CASOS NUEVOS[/color][/b]\n[color=#8f9bd6]«Real» = lo que marcó más goles en el propio juego: 40 simulaciones tirando y 40 pasando por caso. La línea base responde siempre lo mismo: «tira».[/color]\n\n"
		t += "[table=4][cell][b]Caso  [/b][/cell][cell][b]Real (goles T/P)  [/b][/cell][cell][b]Regla %s m  [/b][/cell][cell][b]Siempre tira[/b][/cell]" % GameData._num(GameData.assist_max_dist)
		for e in ev["rows"]:
			var ok_r: bool = e["regla"] == e["real"]
			var ok_b: bool = e["base"] == e["real"]
			t += "[cell]%s m · %d riv.[/cell][cell]%s (%d/%d)[/cell][cell]%s[/cell][cell]%s[/cell]" % [GameData._num(e["d"]), e["r"], e["real"], e["gol_tirando"], e["gol_pasando"],
				("[color=#7bd389]%s[/color]" if ok_r else "[color=#ff4d6d]%s (mal)[/color]") % e["regla"],
				("[color=#7bd389]%s[/color]" if ok_b else "[color=#ff4d6d]%s (mal)[/color]") % e["base"]]
		t += "[/table]\n\n[b]Errores de la regla (corte %s m): %d de %d · Línea base «siempre tira»: %d de %d[/b]\n" % [GameData._num(GameData.assist_max_dist), ev["err_regla"], ev["total"], ev["err_base"], ev["total"]]
		if ev["err_regla"] < ev["err_base"]:
			t += "[color=#7bd389]Con este corte la regla le gana a la línea base.[/color]\n"
		elif ev["err_regla"] == ev["err_base"]:
			t += "[color=#ffd166]Con este corte la regla empata con la línea base.[/color]\n"
		else:
			t += "[color=#ff4d6d]Con este corte la línea base le gana a la regla.[/color]\n"
		t += "[color=#8f9bd6]Mueve el corte con el control para ver cómo cambian los errores. Si eliges el corte mirando estos mismos 10 casos, necesitarás casos nuevos para comprobarlo.[/color]"
	rt.text = t
	box.visible = true
	SoundSynth.play("menu_select")


func _start_mode(mode: String) -> void:
	GameData.mode = mode
	GameData.cup = {}
	go("team")


func _build_controls() -> void:
	var s := _screen("controls")
	_rect(s, Vector2(90, 60), Vector2(1100, 600), Color(0.03, 0.04, 0.12, 0.9), 18)
	_label(s, "CONTROLES · DualShock 4 / teclado", Vector2(640, 105), 34, "neon")
	var lines := [
		["Stick izquierdo", "Mover (360°) · WASD / flechas"],
		["Cruz (X)", "Pase raso · sin balón: cambiar al jugador más cercano · K"],
		["Cuadrado", "Pase elevado / globo · sin balón: placaje rápido · J"],
		["Círculo", "Mantén: tiro cargado (suelta en la zona dorada = disparo potenciado) · L"],
		["", "En campo rival con Hyper activo: medidor de sincronización · sin balón: placaje fuerte"],
		["Triángulo", "Usar objeto · I"],
		["R1", "Esquiva (a tiempo = esquiva perfecta con impulso) · Espacio"],
		["R2", "Sprint / turbo (gasta estamina: anillo bajo los pies) · Shift"],
		["D-Pad", "Menús, equipos y piezas de equipamiento"],
		["Options", "Pausa · Esc / P"],
	]
	for k in lines.size():
		_label(s, lines[k][0], Vector2(320, 170 + k * 44), 22, "warn", HORIZONTAL_ALIGNMENT_RIGHT, 250)
		_label(s, lines[k][1], Vector2(345, 170 + k * 44), 20, "text", HORIZONTAL_ALIGNMENT_LEFT, 820)
	_label(s, "Los 4 líderes, cerca del área, ejecutan su animación de disparo potenciado al soltar en la zona dorada.", Vector2(640, 610), 18, "muted")
	_label(s, "Círculo / Retroceso: volver", Vector2(640, 642), 18, "muted")


func _build_team_select() -> void:
	var s := _screen("team")
	_rect(s, Vector2(20, 20), Vector2(1240, 130), Color(0.03, 0.04, 0.12, 0.75), 18)
	_label(s, "ELIGE TU EQUIPO", Vector2(640, 50), 26, "muted")
	_hud_refs["team_name"] = _label(s, "", Vector2(640, 92), 46, "text")
	_hud_refs["team_sub"] = _label(s, "", Vector2(640, 132), 20, "warn")
	_rect(s, Vector2(830, 230), Vector2(420, 250), Color(0.03, 0.04, 0.12, 0.75), 16)
	_hud_refs["team_stats"] = _stat_bars(s, Vector2(960, 270))
	_rect(s, Vector2(160, 560), Vector2(960, 100), Color(0.03, 0.04, 0.12, 0.75), 16)
	_hud_refs["team_tag"] = _label(s, "", Vector2(640, 590), 22, "text")
	_hud_refs["team_style"] = _label(s, "", Vector2(640, 625), 18, "muted")
	_label(s, "Izq/Der: cambiar equipo    Cruz: aceptar    Círculo: volver", Vector2(640, 690), 18, "muted")


func _refresh_team() -> void:
	var t: Dictionary = GameData.get_team(_sel_team)
	(_hud_refs["team_name"] as Label).text = str(t["name"]).to_upper()
	(_hud_refs["team_name"] as Label).add_theme_color_override("font_color", Color.html(t["colors"]["primary"]).lightened(0.2))
	(_hud_refs["team_sub"] as Label).text = "%s  ·  Líder: %s  ·  Equipo %d/4" % [t["nickname"], t["leader"], _sel_team + 1]
	(_hud_refs["team_tag"] as Label).text = t["tagline"]
	(_hud_refs["team_style"] as Label).text = "%s   Disparo potenciado: %s" % [t["style"], GD.SIGNATURE.get(t["players"][0]["key"], "")]
	_set_stats(_hud_refs["team_stats"], GameData.final_stats(t, GameData.default_gear(), true))
	_show_team(_sel_team, GameData.default_gear(), true)


func _build_gear() -> void:
	var s := _screen("gear")
	_rect(s, Vector2(20, 20), Vector2(1240, 70), Color(0.03, 0.04, 0.12, 0.75), 18)
	_label(s, "EQUIPAMIENTO", Vector2(640, 55), 34, "neon")
	_rect(s, Vector2(30, 140), Vector2(430, 250), Color(0.03, 0.04, 0.12, 0.78), 16)
	_hud_refs["gear_stats"] = _stat_bars(s, Vector2(170, 180))
	_rect(s, Vector2(820, 120), Vector2(430, 420), Color(0.03, 0.04, 0.12, 0.78), 16)
	var rows: Array = []
	for k in GD.GEAR_SLOTS.size():
		var y := 160.0 + k * 92.0
		_label(s, GD.GEAR_SLOT_LABELS[GD.GEAR_SLOTS[k]], Vector2(850, y), 18, "muted", HORIZONTAL_ALIGNMENT_LEFT, 200)
		rows.append(_label(s, "", Vector2(850, y + 30), 24, "text", HORIZONTAL_ALIGNMENT_LEFT, 380))
	_hud_refs["gear_rows"] = rows
	_hud_refs["gear_cursor"] = _rect(s, Vector2(832, 140), Vector2(406, 78), Color(0.21, 0.88, 1.0, 0.16), 12)
	_hud_refs["gear_blurb"] = _label(s, "", Vector2(1035, 520), 17, "warn", HORIZONTAL_ALIGNMENT_CENTER, 420)
	_label(s, "Arriba/Abajo: pieza    Izq/Der: cambiar    Cruz: confirmar    Círculo: volver", Vector2(640, 690), 18, "muted")


func _refresh_gear() -> void:
	var g := GameData.gear
	var rows: Array = _hud_refs["gear_rows"]
	for k in GD.GEAR_SLOTS.size():
		var opt: Dictionary = GameData.gear_option(GD.GEAR_SLOTS[k], g[GD.GEAR_SLOTS[k]])
		(rows[k] as Label).text = "‹  %s  ›" % opt["name"] if k == _gear_slot else str(opt["name"])
		(rows[k] as Label).add_theme_color_override("font_color", _c("neon") if k == _gear_slot else _c("text"))
	(_hud_refs["gear_cursor"] as Panel).position.y = 140.0 + _gear_slot * 92.0
	var cur: Dictionary = GameData.gear_option(GD.GEAR_SLOTS[_gear_slot], g[GD.GEAR_SLOTS[_gear_slot]])
	var mods := ""
	for k2 in cur["mods"]:
		mods += "  %s %+d" % [GD.STAT_LABELS[k2], cur["mods"][k2]]
	(_hud_refs["gear_blurb"] as Label).text = str(cur["blurb"]) + mods
	var t: Dictionary = GameData.get_team(GameData.team_id)
	_set_stats(_hud_refs["gear_stats"], GameData.final_stats(t, g, true), GameData.final_stats(t, GameData.default_gear(), true))


func _build_opponent() -> void:
	var s := _screen("opponent")
	_rect(s, Vector2(20, 20), Vector2(1240, 120), Color(0.03, 0.04, 0.12, 0.75), 18)
	_label(s, "PARTIDO RÁPIDO", Vector2(640, 50), 26, "muted")
	_hud_refs["vs"] = _label(s, "", Vector2(640, 100), 44, "text")
	_rect(s, Vector2(380, 480), Vector2(520, 200), Color(0.03, 0.04, 0.12, 0.8), 18)
	_menu(s, "opponent", [["", null], ["", null], ["¡A JUGAR!", func(): start_match()]], Vector2(640, 520), 26, 56.0, 480.0)
	_label(s, "Arriba/Abajo: opción    Izq/Der: cambiar    Cruz: aceptar    Círculo: volver", Vector2(640, 700), 18, "muted")


func _refresh_opponent() -> void:
	var me: Dictionary = GameData.get_team(GameData.team_id)
	var op: Dictionary = GameData.get_team(GameData.opp_id)
	(_hud_refs["vs"] as Label).text = "%s  vs  %s" % [me["short"], op["short"]]
	var m: Dictionary = _menus["opponent"]
	(m["labels"][0] as Label).text = "Rival:  ‹ %s ›" % op["name"]
	(m["labels"][1] as Label).text = "Dificultad:  ‹ %s ›" % GameData.level
	_show_team(GameData.opp_id, GameData.default_gear(), true)


func _build_cup() -> void:
	var s := _screen("cup")
	_rect(s, Vector2(240, 30), Vector2(800, 470), Color(0.03, 0.04, 0.12, 0.85), 18)
	_label(s, "COPA DE 4 EQUIPOS", Vector2(640, 70), 34, "neon")
	var rows: Array = []
	for k in 5:
		rows.append(_label(s, "", Vector2(640, 130 + k * 46), 24 if k else 18, "text"))
	_hud_refs["cup_rows"] = rows
	_hud_refs["cup_next"] = _label(s, "", Vector2(640, 400), 26, "warn")
	_hud_refs["cup_log"] = _label(s, "", Vector2(640, 450), 16, "muted")
	_hud_refs["cup_hint"] = _label(s, "", Vector2(640, 690), 18, "muted")


func _refresh_cup() -> void:
	var rows: Array = _hud_refs["cup_rows"]
	(rows[0] as Label).text = "EQUIPO                         PJ     GF     GC     PTS"
	var st := GameData.cup_standings()
	for k in st.size():
		var tid: int = st[k][0]
		var r: Dictionary = st[k][1]
		var t: Dictionary = GameData.get_team(tid)
		var mark := "► " if tid == GameData.cup["human"] else "   "
		(rows[k + 1] as Label).text = "%s%-22s %4d %6d %6d %7d" % [mark, t["name"], r["pj"], r["gf"], r["gc"], r["pts"]]
		(rows[k + 1] as Label).add_theme_color_override("font_color", _c("neon") if tid == GameData.cup["human"] else _c("text"))
	var log: Array = GameData.cup["log"]
	(_hud_refs["cup_log"] as Label).text = "   ·   ".join(log.slice(maxi(0, log.size() - 4)))
	if GameData.cup_done():
		var champ: Dictionary = GameData.get_team(GameData.cup_champion())
		(_hud_refs["cup_next"] as Label).text = ("¡CAMPEÓN: %s!" if GameData.cup_champion() == GameData.cup["human"] else "Campeón: %s") % champ["name"]
		(_hud_refs["cup_hint"] as Label).text = "Cruz: volver al menú"
		_show_team(GameData.cup_champion(), GameData.default_gear(), true, true)
	else:
		var op: Dictionary = GameData.get_team(GameData.cup_opponent())
		(_hud_refs["cup_next"] as Label).text = "Jornada %d/3:  %s  vs  %s" % [int(GameData.cup["round"]) + 1, GameData.get_team(GameData.team_id)["short"], op["short"]]
		(_hud_refs["cup_hint"] as Label).text = "Cruz: jugar     Círculo: abandonar la copa"
		_show_team(GameData.team_id, GameData.gear, true)


func _build_results() -> void:
	var s := _screen("results")
	_rect(s, Vector2(290, 30), Vector2(700, 210), Color(0.03, 0.04, 0.12, 0.8), 18)
	_hud_refs["res_title"] = _label(s, "", Vector2(640, 80), 54, "neon")
	_hud_refs["res_score"] = _label(s, "", Vector2(640, 150), 40, "text")
	_hud_refs["res_detail"] = _label(s, "", Vector2(640, 205), 20, "muted")
	_rect(s, Vector2(380, 540), Vector2(520, 140), Color(0.03, 0.04, 0.12, 0.8), 18)
	_menu(s, "results", [["", null], ["", null]], Vector2(640, 580), 26, 56.0, 480.0)


func _refresh_results() -> void:
	var r: Dictionary = GameData.last_result
	var ta: Dictionary = GameData.get_team(r["team_a"])
	var tb: Dictionary = GameData.get_team(r["team_b"])
	var hi: int = r["human_index"]
	var w: int = r["winner"]
	var title := "¡EMPATE!" if w < 0 else ("¡VICTORIA!" if w == hi else "DERROTA")
	(_hud_refs["res_title"] as Label).text = title
	(_hud_refs["res_score"] as Label).text = "%s  %d - %d  %s" % [ta["short"], r["score_a"], r["score_b"], tb["short"]]
	(_hud_refs["res_detail"] as Label).text = "Tiros: %d - %d" % [r["shots_a"], r["shots_b"]]
	var m: Dictionary = _menus["results"]
	if GameData.cup_active():
		m["actions"] = [func(): _cup_continue(), func(): go("menu")]
		(m["labels"][0] as Label).text = "Continuar la copa"
	else:
		m["actions"] = [func(): start_match(), func(): go("menu")]
		(m["labels"][0] as Label).text = "Revancha"
	(m["labels"][1] as Label).text = "Menú principal"
	m["i"] = 0
	_menu_refresh(m)
	var win_team: int = (r["team_a"] if w == 0 else r["team_b"]) if w >= 0 else GameData.team_id
	_show_team(win_team, GameData.gear if win_team == GameData.team_id else GameData.default_gear(), true, true)


func _cup_continue() -> void:
	var r: Dictionary = GameData.last_result
	var hi: int = r["human_index"]
	var mine: int = r["score_a"] if hi == 0 else r["score_b"]
	var theirs: int = r["score_b"] if hi == 0 else r["score_a"]
	GameData.cup_finish_round(mine, theirs)
	go("cup")


func _build_pause() -> void:
	pause_box = Control.new()
	pause_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	pause_box.visible = false
	ui.add_child(pause_box)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	pause_box.add_child(dim)
	_rect(pause_box, Vector2(390, 200), Vector2(500, 320), _c("panel"), 18)
	_label(pause_box, "PAUSA", Vector2(640, 250), 44, "neon")
	_menu(pause_box, "pause", [["Continuar", func(): _resume()], ["Reiniciar partido", func(): _restart()],
		["Salir al menú", func(): _quit_match()]], Vector2(640, 330), 26, 56.0, 420.0)


# =============================================================================== partido
func start_match() -> void:
	_close_match()
	_free_showcase()
	for k in screens:
		screens[k].visible = false
	screen = "match"
	var cfg := {"team_a": GameData.team_id, "team_b": GameData.opp_id, "human_team": GameData.team_id,
		"gear_a": GameData.gear, "gear_b": GameData.default_gear(), "level_b": GameData.level,
		"golden_goal": GameData.cup_active()}
	if GameData.cup_active():
		cfg["team_b"] = GameData.cup_opponent()
		cfg["level_b"] = GameData.cup["level"]
	match_node = MATCH_SCENE.instantiate()
	match_node.config = cfg
	match_node.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(match_node)
	match_node.match_event.connect(_on_match_event)
	match_node.match_finished.connect(_on_match_finished)
	_build_hud()


func _close_match() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	if hud:
		hud.queue_free()
		hud = null
	for t in _toasts:
		if is_instance_valid(t[0]):
			t[0].queue_free()
	_toasts.clear()
	if match_node:
		match_node.queue_free()
		match_node = null
	SoundSynth.stop_all()
	SoundSynth.stop_ambience()


func _on_match_finished(result: Dictionary) -> void:
	GameData.last_result = result
	_close_match()
	go("results")


func _pause() -> void:
	get_tree().paused = true
	pause_box.visible = true
	_menus["pause"]["i"] = 0
	_menu_refresh(_menus["pause"])
	SoundSynth.play("menu_select")


func _resume() -> void:
	pause_box.visible = false
	get_tree().paused = false


func _restart() -> void:
	pause_box.visible = false
	start_match()


func _quit_match() -> void:
	pause_box.visible = false
	_close_match()
	GameData.cup = {}
	go("menu")


# =============================================================================== HUD
## Medidor curvo del Hyper Strike: arco con dos zonas verdes y aguja.
class MeterArc:
	extends Control
	var zones: Array = []
	var pos := 0.0
	const A0 := PI * 1.15
	const A1 := PI * 1.85

	func _draw() -> void:
		var c := size / 2.0 + Vector2(0, 60)
		var r := 150.0
		draw_arc(c, r, A0, A1, 64, Color(0.03, 0.04, 0.12, 0.92), 34.0, true)
		draw_arc(c, r, A0, A1, 64, Color("#2a2f55"), 22.0, true)
		for z in zones:
			draw_arc(c, r, lerpf(A0, A1, z.x), lerpf(A0, A1, z.y), 16, Color("#44ff88"), 22.0, true)
		var a := lerpf(A0, A1, pos)
		var tip := c + Vector2(cos(a), sin(a)) * (r + 22.0)
		var base := c + Vector2(cos(a), sin(a)) * (r - 26.0)
		draw_line(base, tip, Color("#fff1a8"), 7.0, true)
		draw_circle(tip, 7.0, Color("#fff1a8"))


func _build_hud() -> void:
	hud = Control.new()
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(hud)
	ui.move_child(hud, 0)
	var m := match_node
	var a: Dictionary = m.teams[0].tdef
	var b: Dictionary = m.teams[1].tdef
	_rect(hud, Vector2(400, 10), Vector2(480, 66), Color(0.02, 0.03, 0.1, 0.85), 14)
	_rect(hud, Vector2(410, 18), Vector2(10, 50), Color.html(a["colors"]["primary"]), 4)
	_rect(hud, Vector2(860, 18), Vector2(10, 50), Color.html(b["colors"]["primary"]), 4)
	_label(hud, a["short"], Vector2(430, 43), 20, "text", HORIZONTAL_ALIGNMENT_LEFT, 140)
	_label(hud, b["short"], Vector2(850, 43), 20, "text", HORIZONTAL_ALIGNMENT_RIGHT, 140)
	_hud_refs["sa"] = _label(hud, "0", Vector2(590, 43), 40, "text")
	_hud_refs["sb"] = _label(hud, "0", Vector2(690, 43), 40, "text")
	_hud_refs["clock"] = _label(hud, "3:00", Vector2(640, 43), 22, "warn")
	_hud_refs["hyper"] = [_bar(hud, Vector2(420, 82), Vector2(180, 8), Color("#ffd60a")), _bar(hud, Vector2(680, 82), Vector2(180, 8), Color("#ffd60a"))]
	_hud_refs["hyper_lbl"] = [_label(hud, "HYPER", Vector2(510, 100), 14, "#ffd60a"), _label(hud, "HYPER", Vector2(770, 100), 14, "#ffd60a")]
	# tarjeta del jugador controlado
	_rect(hud, Vector2(16, 610), Vector2(380, 94), Color(0.02, 0.03, 0.1, 0.82), 14)
	_hud_refs["pname"] = _label(hud, "", Vector2(32, 636), 22, "text", HORIZONTAL_ALIGNMENT_LEFT, 260)
	_label(hud, "ESTAMINA", Vector2(32, 668), 13, "muted", HORIZONTAL_ALIGNMENT_LEFT, 100)
	_hud_refs["stam"] = _bar(hud, Vector2(110, 661), Vector2(170, 12), _c("good"))
	_hud_refs["item_box"] = _rect(hud, Vector2(300, 620), Vector2(80, 60), _c("panel_hi"), 10)
	_hud_refs["item_txt"] = _label(hud, "—", Vector2(340, 650), 16, "text", HORIZONTAL_ALIGNMENT_CENTER, 80)
	_label(hud, "Triángulo", Vector2(340, 692), 12, "warn", HORIZONTAL_ALIGNMENT_CENTER, 80)
	# barra de carga con punto dulce
	var cb := Control.new()
	hud.add_child(cb)
	_rect(cb, Vector2(490, 640), Vector2(300, 22), Color(0.02, 0.03, 0.1, 0.85), 8)
	var sweet_x := 490.0 + 4.0 + 292.0 * GD.SWEET_SPOT.x
	_rect(cb, Vector2(sweet_x, 640), Vector2(292.0 * (GD.SWEET_SPOT.y - GD.SWEET_SPOT.x), 22), Color("#ffd166"), 4)
	_hud_refs["charge"] = _bar(cb, Vector2(494, 646), Vector2(292, 10), Color.WHITE)
	_label(cb, "CARGA · suelta en la zona dorada", Vector2(640, 678), 14, "muted")
	_hud_refs["charge_box"] = cb
	# aviso del asistente cuando tienes el balón (sugiere; decides tú)
	_hud_refs["assist_hint"] = _label(hud, "", Vector2(640, 604), 20, "text")
	# textos centrales
	_hud_refs["big"] = _label(hud, "", Vector2(640, 250), 96, "text")
	_hud_refs["mid"] = _label(hud, "", Vector2(640, 330), 30, "warn")
	# medidor curvo
	var meter := MeterArc.new()
	meter.position = Vector2(440, 380)
	meter.size = Vector2(400, 200)
	meter.visible = false
	hud.add_child(meter)
	_hud_refs["meter"] = meter
	_hud_refs["meter_lbl"] = _label(hud, "", Vector2(640, 600), 22, "warn")
	# duelo
	var dbox := Control.new()
	dbox.visible = false
	hud.add_child(dbox)
	_hud_refs["duel"] = dbox
	_hud_refs["duel_txt"] = _label(dbox, "", Vector2(640, 520), 30, "warn")
	_hud_refs["duel_bar"] = _bar(dbox, Vector2(440, 555), Vector2(400, 18), _c("neon"))


func _toast(text: String, col := "warn", ttl := 1.6, size := 32) -> void:
	if hud == null:
		return
	var l := _label(hud, text, Vector2(640, 180), size, col)
	_toasts.append([l, ttl, ttl])


func _on_match_event(name_: String, d: Dictionary) -> void:
	var m := match_node
	var h := m.human_team()
	match name_:
		"countdown":
			_big(str(d["n"]), 0.9)
		"whistle_start":
			_big("¡YA!", 0.7)
		"goal":
			var sc: Footballer = d["scorer"]
			_big("¡HYPER STRIKE! ×2" if d["hyper"] else "¡GOL!", 3.0, str(d["team"].tdef["colors"]["primary"]))
			(_hud_refs["mid"] as Label).text = "%s  ·  %s" % [sc.pdef["name"], d["team"].tdef["name"]]
		"whistle_final":
			_big("FINAL", 3.5)
		"golden_goal":
			_big("¡GOL DE ORO!", 2.0)
		"perfect_dodge":
			if h and d["player"].team == h:
				_toast("¡ESQUIVA PERFECTA!", "#ffd166")
		"item_gift":
			if h and d["player"].team == h:
				_toast("¡CAJA DE OBJETOS!", "good")
		"orb_spawn":
			_toast("¡Ha aparecido el ORBE!", "neon")
		"orb_pickup":
			_toast("¡HYPER STRIKE para %s!" % d["team"].tdef["short"], "#ffd60a", 2.2)
		"hyper_saved":
			_toast("¡PARADÓN!", "good", 1.8)
		"signature_start":
			var p: Footballer = d["player"]
			_toast("¡%s!" % str(d["name"]).to_upper(), str(p.tdef["colors"]["trail"]), 1.4, 40)
		"power_shot":
			if not d["signature"]:
				_toast("¡DISPARO POTENCIADO!", "#ffd166", 0.9, 26)
		"fence_zap":
			if h and d["player"].team == h:
				_toast("¡VALLA ELÉCTRICA!", "neon", 1.0)
		"tackle":
			if d["kind"] == "strong":
				_toast("¡PLACAJE!", "text", 0.8)


func _big(text: String, ttl: float, col := "text") -> void:
	var l: Label = _hud_refs["big"]
	l.text = text
	l.add_theme_color_override("font_color", _c(col) if GD.UI_COLORS.has(col) else Color.html(col).lightened(0.25))
	_big_t = ttl
	if ttl < 2.5:
		(_hud_refs["mid"] as Label).text = ""


func _update_hud(delta: float) -> void:
	var m := match_node
	if m == null or hud == null:
		return
	(_hud_refs["sa"] as Label).text = str(m.teams[0].score)
	(_hud_refs["sb"] as Label).text = str(m.teams[1].score)
	var secs := maxi(0, ceili(m.time_left))
	(_hud_refs["clock"] as Label).text = "%d:%02d%s" % [secs / 60, secs % 60, "  ORO" if m.overtime else ""]
	for k in 2:
		var on: bool = m.teams[k].hyper_t > 0.0
		var bar: Array = _hud_refs["hyper"][k]
		bar[0].visible = on
		bar[1].visible = on
		_hud_refs["hyper_lbl"][k].visible = on
		if on:
			_set_bar(bar, m.teams[k].hyper_t / GD.HYPER_DURATION)
	var h := m.human_team()
	var p: Footballer = h.controlled if h else null
	if p:
		(_hud_refs["pname"] as Label).text = "%s  #%d" % [p.pdef["name"], p.pdef["number"]]
		var f := p.stamina / GD.STAMINA_MAX
		_set_bar(_hud_refs["stam"], f, _c("good") if f > 0.5 else (_c("warn") if f > 0.2 else _c("bad")))
		var box: Panel = _hud_refs["item_box"]
		var sb := box.get_theme_stylebox("panel") as StyleBoxFlat
		if p.item != "":
			var D: Dictionary = GD.ITEM_DEFS[p.item]
			(_hud_refs["item_txt"] as Label).text = D["nombre"]
			sb.bg_color = Color.html(D["color"])
		else:
			(_hud_refs["item_txt"] as Label).text = "—"
			sb.bg_color = _c("panel_hi")
		var charging := p.charging == "shot"
		(_hud_refs["charge_box"] as Control).visible = charging
		if charging:
			_set_bar(_hud_refs["charge"], p.charge, Color("#ffd166") if m.is_sweet(p.charge) else Color.WHITE)
	var hint: Label = _hud_refs["assist_hint"]
	hint.text = ""
	if p and GameData.assist_show_zones and m.state == "playing" and m.ball.holder == p and p.charging == "":
		var a := m.assist_live(p)
		hint.text = "Asistente: %s · %s m, %d %s cerca · decides tú" % ["TIRA" if a["decision"] == "tira" else "PASA", GameData._num(a["d"]), a["r"], "rival" if a["r"] == 1 else "rivales"]
		hint.add_theme_color_override("font_color", _c("good") if a["decision"] == "tira" else _c("neon"))
	var meter: MeterArc = _hud_refs["meter"]
	meter.visible = m.state == "meter" and not m.sync.is_empty()
	(_hud_refs["meter_lbl"] as Label).visible = meter.visible
	if meter.visible:
		meter.zones = m.sync["zones"]
		meter.pos = m.sync["pos"]
		meter.queue_redraw()
		var mine: bool = h != null and m.sync["player"].team == h
		(_hud_refs["meter_lbl"] as Label).text = "¡SUELTA CÍRCULO EN UNA ZONA VERDE!" if mine else "HYPER STRIKE RIVAL…"
	var dbox: Control = _hud_refs["duel"]
	dbox.visible = m.state == "duel" and not m.duel.is_empty()
	if dbox.visible:
		var defending: bool = h != null and m.duel["defender"] == h
		(_hud_refs["duel_txt"] as Label).text = "¡MACHACA CRUZ / CÍRCULO PARA PARARLO!" if defending else "¡HYPER STRIKE!"
		var bar2: Array = _hud_refs["duel_bar"]
		bar2[0].visible = defending
		bar2[1].visible = defending
		_set_bar(bar2, m.duel["presses"] / maxf(1.0, m.duel["need"]), _c("good") if m.duel["presses"] >= m.duel["need"] else _c("neon"))
	if _big_t > 0.0:
		_big_t -= delta
		if _big_t <= 0.0:
			(_hud_refs["big"] as Label).text = ""
			(_hud_refs["mid"] as Label).text = ""
	var alive: Array = []
	for t in _toasts:
		t[1] -= delta
		var l: Label = t[0]
		var k2: float = 1.0 - t[1] / t[2]
		l.position.y = 180.0 - 20.0 * k2 - l.size.y / 2.0
		l.modulate.a = clampf(t[1] / 0.3, 0.0, 1.0)
		if t[1] <= 0.0:
			l.queue_free()
		else:
			alive.append(t)
	_toasts = alive


# =============================================================================== bucle
func _process(delta: float) -> void:
	var real := delta / maxf(Engine.time_scale, 0.001)
	_t += real
	match screen:
		"loading":
			var prog := SoundSynth.build_next(2)
			_set_bar(_hud_refs["load_bar"], prog)
			if SoundSynth.is_ready():
				(_hud_refs["load_msg"] as Label).text = "Construyendo el estadio…"
				go("menu")
		"match":
			if pause_box.visible:
				_menu_input(_menus["pause"])
				if Input.is_action_just_pressed("pause") or Input.is_action_just_pressed("menu_back"):
					_resume()
			else:
				if Input.is_action_just_pressed("pause") and match_node and match_node.state != "finished":
					_pause()
				_update_hud(real)
		"menu":
			var d := _menu_input(_menus["menu"])
			if d != 0 and _menus["menu"]["i"] == 2:
				var qs := ["baja", "media", "alta"]
				GameData.quality = qs[posmod(qs.find(GameData.quality) + d, 3)]
				(_menus["menu"]["labels"][2] as Label).text = "Calidad: " + GameData.quality.capitalize()
				SoundSynth.play("menu_move")
				_free_showcase()
				_show_team(GameData.team_id, GameData.gear, true)
		"assist":
			if Input.is_action_just_pressed("menu_back") and not Input.is_key_pressed(KEY_BACKSPACE):
				SoundSynth.play("menu_back")
				if (_hud_refs["assist_report"] as Control).visible:
					(_hud_refs["assist_report"] as Control).visible = false
				else:
					go("menu")
			elif Input.is_action_just_pressed("menu_accept") and get_viewport().gui_get_focus_owner() == null:
				_assist_run()
		"controls":
			if Input.is_action_just_pressed("menu_back") or Input.is_action_just_pressed("menu_accept"):
				SoundSynth.play("menu_back")
				go("menu")
		"team":
			var d2 := 0
			if Input.is_action_just_pressed("menu_right"):
				d2 = 1
			elif Input.is_action_just_pressed("menu_left"):
				d2 = -1
			if d2 != 0:
				_sel_team = posmod(_sel_team + d2, 4)
				SoundSynth.play("menu_move")
				_refresh_team()
			if Input.is_action_just_pressed("menu_accept"):
				SoundSynth.play("menu_select")
				GameData.team_id = _sel_team
				GameData.gear = GameData.default_gear()
				go("gear")
			elif Input.is_action_just_pressed("menu_back"):
				SoundSynth.play("menu_back")
				go("menu")
		"gear":
			if Input.is_action_just_pressed("menu_up"):
				_gear_slot = posmod(_gear_slot - 1, 4)
				SoundSynth.play("menu_move")
				_refresh_gear()
			elif Input.is_action_just_pressed("menu_down"):
				_gear_slot = posmod(_gear_slot + 1, 4)
				SoundSynth.play("menu_move")
				_refresh_gear()
			var d3 := 0
			if Input.is_action_just_pressed("menu_right"):
				d3 = 1
			elif Input.is_action_just_pressed("menu_left"):
				d3 = -1
			if d3 != 0:
				GameData.gear = GameData.cycle_gear(GameData.gear, GD.GEAR_SLOTS[_gear_slot], d3)
				SoundSynth.play("menu_move")
				for f in show_actors:
					f.apply_gear(GameData.gear)
				_refresh_gear()
			if Input.is_action_just_pressed("menu_accept"):
				SoundSynth.play("menu_select")
				if GameData.mode == "cup":
					GameData.start_cup()
					go("cup")
				else:
					go("opponent")
			elif Input.is_action_just_pressed("menu_back"):
				SoundSynth.play("menu_back")
				go("team")
		"opponent":
			var m: Dictionary = _menus["opponent"]
			var d4 := _menu_input(m)
			if d4 != 0:
				if m["i"] == 0:
					var others: Array = []
					for t in 4:
						if t != GameData.team_id:
							others.append(t)
					GameData.opp_id = others[posmod(others.find(GameData.opp_id) + d4, 3)]
				elif m["i"] == 1:
					var lv: Array = GD.AI_LEVEL_NAMES
					GameData.level = lv[posmod(lv.find(GameData.level) + d4, 3)]
				SoundSynth.play("menu_move")
				_refresh_opponent()
			if Input.is_action_just_pressed("menu_back"):
				SoundSynth.play("menu_back")
				go("gear")
		"cup":
			if Input.is_action_just_pressed("menu_accept"):
				SoundSynth.play("menu_select")
				if GameData.cup_done():
					GameData.cup = {}
					go("menu")
				else:
					start_match()
			elif Input.is_action_just_pressed("menu_back"):
				SoundSynth.play("menu_back")
				GameData.cup = {}
				go("menu")
		"results":
			_menu_input(_menus["results"])
	if showcase:
		_animate_showcase(real)
