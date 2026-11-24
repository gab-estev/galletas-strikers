class_name Footballer
extends Node3D
## Futbolista 3D articulado y procedural (humano, zorro u oso) con equipamiento visible, dorsales,
## brazalete de capitán, anillo de selección con barra de estamina bajo los pies, flecha de puntería,
## animaciones de locomoción/placaje/esquiva/portero y las secuencias de DISPARO POTENCIADO de los
## 4 líderes (Tween + interpolación de articulaciones).
##
## Además guarda el estado de juego del jugador (velocidad, estamina, aturdimiento, objeto…);
## las reglas que lo modifican están en match_manager.gd.
##
## Ejes locales: el personaje mira hacia +Z. Rotación X positiva = la extremidad que cuelga va hacia atrás
## (pierna adelante = negativa) y el torso se inclina hacia delante. Rotación Z negativa abre el brazo izquierdo.

const GD := preload("res://scripts/game_data.gd")
const POSE_KEYS := ["hipL", "hipR", "kneeL", "kneeR", "armL", "armR", "armLz", "armRz", "elbL", "elbR",
	"lean", "roll", "bodyY", "twist", "head"]
const ROOT_KEYS := ["lift", "spin", "pitch", "slide", "side"]
const ONESHOT_DUR := {"kick": 0.34, "lob": 0.38, "tackle_quick": 0.55, "tackle_strong": 0.7, "dodge": 0.36,
	"perfect_dodge": 0.36, "item": 0.32, "dive": 0.7, "hit": 0.25}
const KIND_CFG := {
	"human": {"head": 1.00, "limb": 1.00, "torso": 1.00, "width": 1.00, "leg": 1.00},
	"ginger": {"head": 1.25, "limb": 1.15, "torso": 0.95, "width": 1.08, "leg": 0.9},
	"wood": {"head": 1.02, "limb": 0.85, "torso": 0.95, "width": 0.9, "leg": 1.0},
	"hare": {"head": 1.05, "limb": 0.9, "torso": 0.92, "width": 0.9, "leg": 1.06},
	"wolf": {"head": 1.1, "limb": 1.05, "torso": 1.05, "width": 1.1, "leg": 1.0},
	"bear": {"head": 1.12, "limb": 1.18, "torso": 1.05, "width": 1.18, "leg": 0.9},
}
const RING_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 col : source_color = vec4(1.0);
uniform float stamina = 1.0;
uniform float sel = 0.35;
uniform float arc_on = 0.0;
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float ring = smoothstep(0.80, 0.84, r) * (1.0 - smoothstep(0.94, 0.98, r));
	float ang = atan(p.x, p.y) / 6.2831 + 0.5;
	float arc = smoothstep(0.60, 0.64, r) * (1.0 - smoothstep(0.73, 0.77, r)) * step(ang, stamina) * arc_on;
	float back = smoothstep(0.60, 0.64, r) * (1.0 - smoothstep(0.73, 0.77, r)) * arc_on * 0.25;
	vec3 stc = mix(vec3(1.0, 0.3, 0.3), vec3(0.48, 0.9, 0.55), smoothstep(0.2, 0.6, stamina));
	ALBEDO = col.rgb * ring + stc * arc + vec3(0.1) * back;
	ALPHA = clamp(max(ring * sel, max(arc * 0.95, back)), 0.0, 1.0);
}
"""


class Intent:
	extends RefCounted
	var mx := 0.0
	var mz := 0.0
	var sprint := false
	var pass_p := false
	var lob_p := false
	var shoot_p := false
	var shoot_held := false
	var shoot_rel := false
	var item_p := false
	var dodge_p := false
	var target: Variant = null

	func clear_edges() -> void:
		pass_p = false
		lob_p = false
		shoot_p = false
		shoot_rel = false
		item_p = false
		dodge_p = false
		target = null

	func reset() -> void:
		mx = 0.0
		mz = 0.0
		sprint = false
		shoot_held = false
		clear_edges()

	func copy_from(o: Intent) -> void:
		mx = o.mx
		mz = o.mz
		sprint = o.sprint
		pass_p = o.pass_p
		lob_p = o.lob_p
		shoot_p = o.shoot_p
		shoot_held = o.shoot_held
		shoot_rel = o.shoot_rel
		item_p = o.item_p
		dodge_p = o.dodge_p
		target = null


# ------------------------------------------------------------------------------- definición
var pdef: Dictionary
var tdef: Dictionary
var team: Variant = null              # MatchManager.Team
var idx := 0
var is_keeper := false
var is_leader := false
var stats: Dictionary = {}
var attrs: Dictionary = {}
var inp := Intent.new()
var home := Vector2.ZERO
var ai_speed := 1.0

# ------------------------------------------------------------------------------- estado de juego
var vel := Vector3.ZERO
var vy := 0.0
var air := false
var heading := 0.0                   # grados, 0 = +Z
var stamina := GD.STAMINA_MAX
var stamina_delay := 0.0
var stun_t := 0.0
var down_t := 0.0
var dodge_t := 0.0
var dodge_age := 9.0
var dodge_cd := 0.0
var dodge_dir := Vector2(0, 1)
var tackle_t := 0.0
var tackle_kind := ""
var tackle_dir := Vector2(0, 1)
var tackle_hit := false
var tackle_power := 1.0
var recover_t := 0.0
var no_ball_t := 0.0
var fence_cd := 0.0
var save_cd := 0.0
var boost_t := 0.0
var boost_mult := 1.0
var turbo_t := 0.0
var shield_t := 0.0
var special_t := 0.0                 # bloqueado durante la animación de disparo potenciado
var charge := 0.0
var charging := ""                   # "" | shot | tackle | hyper
var hold_t := 0.0
var item := ""
var sprinting := false
var has_ball := false
var celebrate := false
var keeper_hold := 0.0
var anim_events: Array = []

# ------------------------------------------------------------------------------- visual
var visual: Node3D
var body: Node3D
var parts := {}
var dim := {}
var jersey_col := Color.WHITE
var vis_state := "normal"
var pose := {}
var _procedural := true
var _meshes: Array = []
var _gear_nodes := {}
var _shot: Array = []                # [nombre, t, dur, dir]
var _phase := 0.0
var _amp := 0.0
var _clock := 0.0
var _jit: Array = [0, 0, 0, 0, 0, 0, 0, 0]
var _jit_t := 0.0
var _tumble := 0.0
var _vis_charging := false
var _vis_charge := 0.0
var _flash: Array = []               # [color, t, dur]
var _overlay: StandardMaterial3D
var _overlay_on := false
var _ghost := false
var flair_on := false
var _flair_nodes: Array = []
var _ears: Array = []                # [pivote, signo, ángulo, velocidad]
var _tail: Node3D
var _scarf: Array = []
var ring: MeshInstance3D
var _ring_mat: ShaderMaterial
var _blob: MeshInstance3D
var _aim_pivot: Node3D
var _arrow: MeshInstance3D
var _arrow_mat: StandardMaterial3D
var _aura: MeshInstance3D
var _shield: MeshInstance3D
var _turbo: GPUParticles3D
var _sig_active := false
var _sig_pose := {}
var _sig_tween: Tween


# =============================================================================== construcción
func setup(p: Dictionary, t: Dictionary, gear_sel: Dictionary, captain: Variant = null) -> void:
	pdef = p
	tdef = t
	is_keeper = p["role"] == "keeper"
	is_leader = (p["role"] == "leader") if captain == null else bool(captain)
	var k: Dictionary = KIND_CFG.get(p.get("kind", "human"), KIND_CFG["human"])
	dim = {"thigh": 0.40 * k["leg"], "shin": 0.36 * k["leg"], "torso": 0.54 * k["torso"], "R": 0.31 * k["head"],
		"lb": k["limb"] * float(p.get("build", 1.0)), "tb": k["width"] * float(p.get("build", 1.0))}
	dim["hip"] = 0.06 + dim["thigh"] + dim["shin"]
	jersey_col = Color.html(t["colors"]["keeper"] if is_keeper else t["colors"]["primary"])
	if p.get("kind", "") == "ginger":          # el hombre de jengibre es todo galleta
		jersey_col = Color.html(p["skin"])
	for key in POSE_KEYS + ROOT_KEYS:
		pose[key] = 0.0
	_phase = randf() * TAU
	_clock = randf() * 10.0
	visual = Node3D.new()
	visual.scale = Vector3.ONE * float(p.get("height", 1.0))
	add_child(visual)
	body = Node3D.new()
	body.position.y = dim["hip"]
	visual.add_child(body)
	_overlay = StandardMaterial3D.new()
	_overlay.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_overlay.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_overlay.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	var ext := _load_external(p["key"])
	if ext:
		_procedural = false
		visual.add_child(ext)
	else:
		_build_rig()
	_build_helpers()
	apply_gear(gear_sel)


## Gancho para modelos reales: res://assets/models/<clave>.glb (p. ej. messi.glb) sustituye al procedural.
func _load_external(key: String) -> Node3D:
	for ext in [".glb", ".gltf"]:
		var path := "res://assets/models/%s%s" % [key, ext]
		if ResourceLoader.exists(path):
			var ps := load(path) as PackedScene
			if ps:
				return ps.instantiate() as Node3D
	return null


func C(h: String) -> Color:
	return Color.html(h)


var _builders := {}


func _b(joint: String) -> MeshKit.Builder:
	if not _builders.has(joint):
		_builders[joint] = MeshKit.builder()
	return _builders[joint]


func _joint(name_: String, parent: Node3D, pos: Vector3) -> Node3D:
	var n := Node3D.new()
	n.name = name_
	n.position = pos
	parent.add_child(n)
	parts[name_] = n
	return n


func _flush_builders() -> void:
	for joint in _builders:
		var mi := MeshKit.mesh_instance(parts[joint], _builders[joint].commit())
		_meshes.append(mi)
	_builders.clear()


func _build_rig() -> void:
	var d := dim
	var cols: Dictionary = tdef["colors"]
	var kind: String = pdef.get("kind", "human")
	var lb: float = d["lb"]
	var tb: float = d["tb"]
	var th: float = d["torso"]
	var skin := C(pdef["skin"])
	var shorts := C(cols["dark"] if is_keeper else cols["shorts"])
	var socks := jersey_col if is_keeper else C(cols["socks"])
	var ginger := kind == "ginger"
	var wood := kind == "wood"
	if ginger:
		shorts = skin
		socks = skin
	parts["body"] = body
	_b("body").box(MeshKit.xf(Vector3(0, -0.03, 0)), Vector3(0.46 * tb, 0.2, 0.3 * tb), shorts, "cloth")
	for side in [["L", -1.0], ["R", 1.0]]:
		var nm: String = side[0]
		var sx: float = side[1]
		var hip := _joint("hip" + nm, body, Vector3(sx * 0.15 * tb, 0, 0))
		_b(hip.name).cylinder(Transform3D.IDENTITY, 0.115 * lb, 0.094 * lb, d["thigh"], skin, "skin", 10, false, true)
		_b(hip.name).cylinder(MeshKit.xf(Vector3(0, 0.02, 0)), 0.135 * lb, 0.14 * lb, 0.17, shorts, "cloth", 10, true, true)
		var knee := _joint("knee" + nm, hip, Vector3(0, -d["thigh"], 0))
		_b(knee.name).cylinder(Transform3D.IDENTITY, 0.085 * lb, 0.068 * lb, d["shin"], skin, "skin", 10, false, true)
		_b(knee.name).cylinder(MeshKit.xf(Vector3(0, -d["shin"] * 0.36, 0)), 0.095 * lb, 0.082 * lb, d["shin"] * 0.62, socks, "cloth", 10, true, true)
		if wood:
			_b(knee.name).sphere(Transform3D.IDENTITY, Vector3.ONE * 0.1 * lb, skin.darkened(0.25), "plastic", 8, 6)
		if ginger:
			_icing_ring(_b(knee.name), Vector3(0, -d["shin"] * 0.55, 0), 0.085 * lb)
	var chest := _joint("chest", body, Vector3(0, 0.02, 0))
	_torso(_b("chest"), th, tb)
	for side in [["L", -1.0], ["R", 1.0]]:
		var nm: String = side[0]
		var sx: float = side[1]
		_b("chest").sphere(MeshKit.xf(Vector3(sx * 0.31 * tb, th * 0.93, 0)), Vector3.ONE * 0.11 * lb, jersey_col, "cloth", 10, 6)
		var arm := _joint("arm" + nm, chest, Vector3(sx * 0.335 * tb, th * 0.93, 0))
		_b(arm.name).cylinder(Transform3D.IDENTITY, 0.082 * lb, 0.074 * lb, 0.15, jersey_col, "cloth", 10, false, true)
		_b(arm.name).cylinder(MeshKit.xf(Vector3(0, -0.12, 0)), 0.07 * lb, 0.064 * lb, 0.16, skin, "skin", 10, false, true)
		var elbow := _joint("elbow" + nm, arm, Vector3(0, -0.27, 0))
		_b(elbow.name).cylinder(Transform3D.IDENTITY, 0.064 * lb, 0.054 * lb, 0.24, skin, "skin", 10, false, true)
		if wood:
			_b(elbow.name).sphere(Transform3D.IDENTITY, Vector3.ONE * 0.075 * lb, skin.darkened(0.25), "plastic", 8, 6)
		if ginger:
			_icing_ring(_b(elbow.name), Vector3(0, -0.17, 0), 0.07 * lb)
	if is_leader:      # brazalete de capitán
		_b("armL").cylinder(MeshKit.xf(Vector3(0, -0.04, 0)), 0.092 * lb, 0.092 * lb, 0.08, C("#ffd166"), "plastic", 12, false, true)
	_b("chest").cylinder(MeshKit.xf(Vector3(0, th - 0.04, 0)), 0.075 * lb, 0.07 * lb, 0.13, skin, "skin", 10, false)
	if ginger:            # botones de gominola y cuello de glaseado
		var front := 0.29 * tb * 0.52
		var gum := [C(cols["primary"]), Color.WHITE, C(cols["primary"])]
		for i in 3:
			var y: float = th * (0.28 + 0.24 * i)
			_b("chest").sphere(MeshKit.xf(Vector3(0, y, front + 0.01)), Vector3(0.05, 0.05, 0.035), gum[i], "glass", 10, 6)
		_icing_ring(_b("chest"), Vector3(0, th * 0.96, 0), 0.2 * tb, 0.52)
	var head := _joint("head", chest, Vector3(0, th + 0.05, 0))
	match kind:
		"ginger":
			_head_ginger(head)
		"wood":
			_head_wood(head)
		"hare":
			_head_hare(head)
		"wolf":
			_head_wolf(head)
		"bear":
			_head_bear(head)
		_:
			_head_human(head)
	if is_leader and kind != "human":
		_build_scarf()
	_flush_builders()
	_numbers(chest, th, tb)


## Torso con patrón de camiseta (aros, rayas verticales, banda o lisa) mediante colores por vértice.
func _torso(b: MeshKit.Builder, th: float, tb: float) -> void:
	var cols: Dictionary = tdef["colors"]
	var pattern: String = "plain" if is_keeper else str(pdef.get("jersey", tdef["jersey"]))
	var prim := jersey_col
	var sec := C(cols["secondary"])
	var acc := C(cols["accent"])
	var st := b._st("cloth")
	var seg := 16
	var rings := 6
	var r0 := 0.27
	var r1 := 0.30
	var sz := 0.52 if pdef.get("kind", "") == "ginger" else 0.66
	var pts: Array = []
	var nrm: Array = []
	for i in rings + 1:
		var y := th * i / rings
		var r := lerpf(r0, r1, float(i) / rings)
		var row: Array = []
		var nrow: Array = []
		for j in seg + 1:
			var a := TAU * j / seg
			row.append(Vector3(r * cos(a) * tb, y, r * sin(a) * tb * sz))
			nrow.append(Vector3(cos(a) / tb, 0.05, sin(a) / (tb * sz)).normalized())
		pts.append(row)
		nrm.append(nrow)
	for i in rings:
		for j in seg:
			var c := prim
			match pattern:
				"hoops":
					c = sec if i % 2 == 1 else prim
				"stripes_v":
					c = sec if j % 2 == 1 else prim
				"band":
					c = sec if i == 3 else (acc if i == 2 else prim)
			b.quad(st, [pts[i][j], pts[i][j + 1], pts[i + 1][j + 1], pts[i + 1][j]],
				[nrm[i][j], nrm[i][j + 1], nrm[i + 1][j + 1], nrm[i + 1][j]], c)
	var top_n := Vector3.UP
	var center := Vector3(0, th, 0)
	for j in seg:
		b.tri(st, center, pts[rings][j], pts[rings][j + 1], top_n, top_n, top_n, prim)
	var bc := Vector3.ZERO
	for j in seg:
		b.tri(st, bc, pts[0][j], pts[0][j + 1], Vector3.DOWN, Vector3.DOWN, Vector3.DOWN, prim)


func _numbers(chest: Node3D, th: float, tb: float) -> void:
	var acc := C(tdef["colors"]["accent"])
	if (acc.get_luminance() < 0.2 and jersey_col.get_luminance() < 0.25) or pdef.get("kind", "") == "ginger":
		acc = Color.WHITE
	for spec in [[-1.0, 0.0034, th * 0.6], [1.0, 0.0016, th * 0.72]]:
		var l := Label3D.new()
		l.text = str(pdef["number"])
		l.font_size = 64
		l.pixel_size = spec[1]
		l.modulate = acc
		l.outline_size = 10
		l.outline_modulate = Color(0, 0, 0, 0.6) if acc.get_luminance() > 0.5 else Color(1, 1, 1, 0.5)
		l.double_sided = false
		l.position = Vector3(0.0 if spec[0] < 0 else 0.08 * tb, spec[2], spec[0] * (0.205 * tb + 0.01))
		if spec[0] < 0:
			l.rotation_degrees.y = 180.0
		chest.add_child(l)


func _eyes(b: MeshKit.Builder, cy: float, R: float, z: float, brows := true) -> void:
	for sx in [-1.0, 1.0]:
		var ex: float = sx * 0.36 * R
		b.sphere(MeshKit.xf(Vector3(ex, cy + 0.1 * R, z)), Vector3(0.135 * R, 0.155 * R, 0.07 * R), Color.WHITE, "plastic", 8, 6)
		b.sphere(MeshKit.xf(Vector3(ex, cy + 0.09 * R, z + 0.06 * R)), Vector3(0.07 * R, 0.09 * R, 0.04 * R), C("#10131c"), "glass", 8, 6)
		if brows:
			b.box(MeshKit.xf(Vector3(ex, cy + 0.36 * R, z - 0.03 * R), Vector3(0, 0, -sx * 8)), Vector3(0.3 * R, 0.06 * R, 0.06 * R), C(pdef["hair"]), "matte")


func _head_human(head: Node3D) -> void:
	var R: float = dim["R"]
	var cy := R * 0.92
	var skin := C(pdef["skin"])
	var b := _b("head")
	b.sphere(MeshKit.xf(Vector3(0, cy, 0)), Vector3(R, 1.03 * R, 0.98 * R), skin, "skin", 14, 10)
	for sx in [-1.0, 1.0]:
		b.sphere(MeshKit.xf(Vector3(sx * 0.96 * R, cy - 0.02 * R, 0)), Vector3(0.11 * R, 0.18 * R, 0.1 * R), skin, "skin", 8, 6)
	_eyes(b, cy, R, 0.9 * R)
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.1 * R, 0.98 * R)), Vector3(0.1 * R, 0.13 * R, 0.1 * R), skin.darkened(0.08), "skin", 8, 6)
	if pdef.has("beard"):
		b.sphere(MeshKit.xf(Vector3(0, cy - 0.42 * R, 0.16 * R)), Vector3(0.9 * R, 0.52 * R, 0.86 * R), C(pdef["beard"]), "matte", 12, 8)
		b.box(MeshKit.xf(Vector3(0, cy - 0.33 * R, 0.93 * R)), Vector3(0.28 * R, 0.04 * R, 0.05 * R), C("#7a2e2e"), "matte")
	else:
		b.box(MeshKit.xf(Vector3(0, cy - 0.42 * R, 0.9 * R)), Vector3(0.3 * R, 0.045 * R, 0.05 * R), C("#7a2e2e"), "matte")
	_hair(b, cy, R, str(pdef.get("hair_style", "short")), C(pdef["hair"]))


func _hair(b: MeshKit.Builder, cy: float, R: float, style: String, col: Color) -> void:
	if style == "bald":
		return
	var k := 1.02 if style == "fade" else 1.06
	b.sphere(MeshKit.xf(Vector3(0, cy + 0.22 * R, -0.1 * R)), Vector3(1.05 * R * k, 0.82 * R * k, 1.05 * R * k), col, "matte", 14, 8)
	match style:
		"quiff":
			b.box(MeshKit.xf(Vector3(0, cy + 0.98 * R, 0.38 * R), Vector3(-16, 0, 0)), Vector3(0.95 * R, 0.36 * R, 0.85 * R), col, "matte")
		"spiky":
			for i in 7:
				var a := i * TAU / 7
				b.cylinder(MeshKit.xf(Vector3(0.55 * R * cos(a), cy + 0.82 * R, 0.55 * R * sin(a)), Vector3(sin(a) * 25, 0, -cos(a) * 25)),
					0.17 * R, 0.02 * R, 0.55 * R, col, "matte", 6)
		"mohawk":
			for i in 5:
				b.cylinder(MeshKit.xf(Vector3(0, cy + 0.88 * R, (i - 2) * 0.3 * R)), 0.16 * R, 0.1 * R, (0.5 + 0.1 * (2 - abs(i - 2))) * R, col, "matte", 6)
		"curly":
			for i in 10:
				var a := i * TAU / 10
				b.sphere(MeshKit.xf(Vector3(0.7 * R * cos(a), cy + (0.85 + 0.1 * (i % 2)) * R, 0.7 * R * sin(a))), Vector3.ONE * 0.26 * R, col, "matte", 8, 6)


## Anillo de glaseado ondulado (puños, tobillos y cuello del hombre de jengibre).
func _icing_ring(b: MeshKit.Builder, center: Vector3, r: float, sz := 1.0) -> void:
	var n := 14
	for i in n:
		var a := TAU * i / n
		var y := center.y + 0.018 * sin(a * 4.0)
		b.sphere(MeshKit.xf(Vector3(center.x + cos(a) * r, y, center.z + sin(a) * r * sz)), Vector3.ONE * 0.022, C("#fff8f0"), "plastic", 6, 4)


## Superficie frontal de una cabeza elipsoidal (para pegar detalles encima).
func _face_z(x: float, y: float, rx: float, ry: float, rz: float) -> float:
	return rz * sqrt(maxf(0.0, 1.0 - pow(x / rx, 2.0) - pow(y / ry, 2.0)))


## Capitán: hombre de jengibre (diseño propio del cuento popular): galleta con glaseado y gominolas.
func _head_ginger(head: Node3D) -> void:
	var R: float = dim["R"]
	var cy := R * 0.95
	var cookie := C(pdef["skin"])
	var icing := C("#fff8f0")
	var b := _b("head")
	var rx := 1.05 * R
	var ry := 1.0 * R
	var rz := 0.66 * R
	b.sphere(MeshKit.xf(Vector3(0, cy, 0)), Vector3(rx, ry, rz), cookie, "skin", 18, 12)
	for sx in [-1.0, 1.0]:                       # ojos de caramelo con glaseado
		var ex: float = sx * 0.36 * R
		var ey := 0.16 * R
		var ez := _face_z(ex, ey, rx, ry, rz)
		b.sphere(MeshKit.xf(Vector3(ex, cy + ey, ez)), Vector3(0.15 * R, 0.17 * R, 0.06 * R), icing, "plastic", 10, 6)
		b.sphere(MeshKit.xf(Vector3(ex, cy + ey, ez + 0.04 * R)), Vector3(0.08 * R, 0.09 * R, 0.04 * R), C("#2b1a10"), "glass", 8, 6)
		var cx: float = sx * 0.58 * R
		b.sphere(MeshKit.xf(Vector3(cx, cy - 0.18 * R, _face_z(cx, -0.18 * R, rx, ry, rz))), Vector3(0.11 * R, 0.08 * R, 0.03 * R), C("#ff8fa3"), "matte", 8, 4)
	for i in 9:                                    # sonrisa de glaseado
		var a := lerpf(-1.0, 1.0, i / 8.0)
		var x := 0.38 * R * a
		var y := -0.3 * R - 0.12 * R * (1.0 - a * a)
		b.sphere(MeshKit.xf(Vector3(x, cy + y, _face_z(x, y, rx, ry, rz) + 0.005)), Vector3.ONE * 0.05 * R, icing, "plastic", 6, 4)
	for i in 11:                                   # ola de glaseado sobre la cabeza
		var a2 := lerpf(-0.85, 0.85, i / 10.0)
		var x2 := rx * 0.92 * sin(a2)
		var y2 := ry * 0.92 * cos(a2)
		b.sphere(MeshKit.xf(Vector3(x2, cy + y2, rz * 0.35 + 0.03 * R * sin(i * 1.7))), Vector3.ONE * 0.05 * R, icing, "plastic", 6, 4)


## Niño de madera con nariz larga y gorro de cucurucho (diseño propio, cuento de Collodi).
var _nose: Node3D


func _head_wood(head: Node3D) -> void:
	var R: float = dim["R"]
	var cy := R * 0.92
	var wood := C(pdef["skin"])
	var b := _b("head")
	b.sphere(MeshKit.xf(Vector3(0, cy, 0)), Vector3(R, 1.04 * R, 0.96 * R), wood, "skin", 14, 10)
	for sx in [-1.0, 1.0]:
		b.sphere(MeshKit.xf(Vector3(sx * 0.98 * R, cy, 0)), Vector3(0.1 * R, 0.16 * R, 0.1 * R), wood.darkened(0.1), "skin", 8, 6)
		b.sphere(MeshKit.xf(Vector3(sx * 0.55 * R, cy - 0.22 * R, 0.78 * R)), Vector3(0.12 * R, 0.09 * R, 0.04 * R), C("#ff7f8a"), "matte", 8, 4)
	_eyes(b, cy, R, 0.86 * R)
	b.box(MeshKit.xf(Vector3(0, cy - 0.45 * R, 0.86 * R)), Vector3(0.32 * R, 0.04 * R, 0.05 * R), C("#7a2e2e"), "matte")
	for i in 5:                                    # flequillo pintado
		b.sphere(MeshKit.xf(Vector3((i - 2) * 0.22 * R, cy + 0.6 * R, 0.62 * R)), Vector3(0.16 * R, 0.12 * R, 0.1 * R), C(pdef["hair"]), "matte", 8, 4)
	var cap := C(tdef["colors"]["primary"])
	b.cylinder(MeshKit.xf(Vector3(0, cy + 0.62 * R, -0.08 * R), Vector3(-18, 0, 0)), 0.82 * R, 0.04 * R, 1.25 * R, cap, "cloth", 14)
	b.sphere(MeshKit.xf(Vector3(0, cy + 1.8 * R, -0.5 * R)), Vector3.ONE * 0.13 * R, Color.WHITE, "cloth", 8, 6)
	_nose = _joint("nose", head, Vector3(0, cy - 0.05 * R, 0.9 * R))
	_b("nose").cylinder(MeshKit.xf(Vector3.ZERO, Vector3(90, 0, 0)), 0.075 * R, 0.035 * R, 0.55 * R, wood.darkened(0.05), "skin", 8)


## Liebre veloz (la del cuento de la tortuga): orejas largas que rebotan, dientes y bigotes.
func _head_hare(head: Node3D) -> void:
	var R: float = dim["R"]
	var cy := R * 0.9
	var fur := C(pdef["skin"])
	var white := C("#fff6ea")
	var b := _b("head")
	b.sphere(MeshKit.xf(Vector3(0, cy, 0)), Vector3(0.96 * R, 0.95 * R, 0.95 * R), fur, "skin", 14, 10)
	for sx in [-1.0, 1.0]:
		b.sphere(MeshKit.xf(Vector3(sx * 0.28 * R, cy - 0.3 * R, 0.68 * R)), Vector3(0.3 * R, 0.25 * R, 0.25 * R), white, "skin", 10, 6)
		b.sphere(MeshKit.xf(Vector3(sx * 0.36 * R, cy + 0.18 * R, 0.78 * R)), Vector3(0.15 * R, 0.19 * R, 0.08 * R), C("#2a1a12"), "glass", 8, 6)
		b.sphere(MeshKit.xf(Vector3(sx * 0.32 * R, cy + 0.26 * R, 0.85 * R)), Vector3.ONE * 0.04 * R, Color.WHITE, "glass", 6, 4)
		for k in 2:                               # bigotes
			b.box(MeshKit.xf(Vector3(sx * 0.62 * R, cy - (0.24 + 0.1 * k) * R, 0.78 * R), Vector3(0, 0, sx * (8.0 - 14.0 * k))), Vector3(0.6 * R, 0.015 * R, 0.015 * R), C("#3a2a20"), "matte")
		var ep := _joint("ear" + ("L" if sx < 0 else "R"), head, Vector3(sx * 0.3 * R, cy + 0.72 * R, -0.05 * R))
		var eb := _b(ep.name)
		eb.sphere(MeshKit.xf(Vector3(sx * 0.08 * R, 0.85 * R, 0), Vector3(0, 0, -sx * 10)), Vector3(0.17 * R, 0.9 * R, 0.08 * R), fur, "skin", 10, 8)
		eb.sphere(MeshKit.xf(Vector3(sx * 0.08 * R, 0.85 * R, 0.05 * R), Vector3(0, 0, -sx * 10)), Vector3(0.1 * R, 0.72 * R, 0.04 * R), C("#ffb3c1"), "skin", 8, 6)
		_ears.append([ep, sx, 0.0, 0.0])
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.15 * R, 0.92 * R)), Vector3(0.1 * R, 0.08 * R, 0.06 * R), C("#ff8fa3"), "glass", 8, 6)
	for sx in [-1.0, 1.0]:
		b.box(MeshKit.xf(Vector3(sx * 0.055 * R, cy - 0.46 * R, 0.86 * R)), Vector3(0.1 * R, 0.17 * R, 0.04 * R), Color.WHITE, "plastic")
	_tail = _joint("tail", body, Vector3(0, 0.02, -0.17 * dim["tb"]))
	_b("tail").sphere(MeshKit.xf(Vector3(0, 0, -0.08)), Vector3.ONE * 0.11, white, "cloth", 10, 8)


## Lobo feroz (cuentos populares): hocico largo, colmillos, orejas puntiagudas y cola peluda.
func _head_wolf(head: Node3D) -> void:
	var R: float = dim["R"]
	var cy := R * 0.9
	var fur := C(pdef["skin"])
	var light := fur.lightened(0.45)
	var dark := C(pdef["hair"]).darkened(0.3)
	var black := C("#15151a")
	var b := _b("head")
	b.sphere(MeshKit.xf(Vector3(0, cy, 0)), Vector3(1.0 * R, 0.95 * R, 0.95 * R), fur, "skin", 14, 10)
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.2 * R, 0.72 * R)), Vector3(0.34 * R, 0.27 * R, 0.66 * R), light, "skin", 10, 8)
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.04 * R, 0.78 * R)), Vector3(0.28 * R, 0.2 * R, 0.56 * R), fur, "skin", 10, 8)
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.06 * R, 1.33 * R)), Vector3(0.15 * R, 0.11 * R, 0.1 * R), black, "glass", 8, 6)
	for sx in [-1.0, 1.0]:
		b.cylinder(MeshKit.xf(Vector3(sx * 0.13 * R, cy - 0.38 * R, 1.08 * R)), 0.045 * R, 0.005 * R, 0.13 * R, Color.WHITE, "plastic", 6, false, true)
		b.sphere(MeshKit.xf(Vector3(sx * 0.37 * R, cy + 0.2 * R, 0.8 * R)), Vector3(0.15 * R, 0.13 * R, 0.07 * R), C("#ffd23f"), "glass", 8, 6)
		b.sphere(MeshKit.xf(Vector3(sx * 0.37 * R, cy + 0.19 * R, 0.86 * R)), Vector3(0.06 * R, 0.1 * R, 0.04 * R), black, "glass", 6, 6)
		b.box(MeshKit.xf(Vector3(sx * 0.37 * R, cy + 0.38 * R, 0.82 * R), Vector3(0, 0, sx * 22)), Vector3(0.34 * R, 0.07 * R, 0.07 * R), dark, "matte")
		b.cylinder(MeshKit.xf(Vector3(sx * 0.85 * R, cy - 0.3 * R, 0.1 * R), Vector3(0, 0, -sx * 75)), 0.2 * R, 0.01 * R, 0.4 * R, light, "skin", 6)
		var ep := _joint("ear" + ("L" if sx < 0 else "R"), head, Vector3(sx * 0.5 * R, cy + 0.66 * R, -0.08 * R))
		var eb := _b(ep.name)
		eb.cylinder(MeshKit.xf(Vector3.ZERO, Vector3(0, 0, -sx * 14)), 0.3 * R, 0.02 * R, 0.8 * R, fur, "skin", 8)
		eb.cylinder(MeshKit.xf(Vector3(0, 0.02 * R, 0.1 * R), Vector3(0, 0, -sx * 14)), 0.17 * R, 0.02 * R, 0.55 * R, dark, "matte", 6)
		_ears.append([ep, sx, 0.0, 0.0])
	_tail = _joint("tail", body, Vector3(0, 0.0, -0.2 * dim["tb"]))
	var tb_ := _b("tail")
	tb_.sphere(MeshKit.xf(Vector3(0, -0.05, -0.22), Vector3(-35, 0, 0)), Vector3(0.12, 0.13, 0.3), fur, "cloth", 10, 8)
	tb_.sphere(MeshKit.xf(Vector3(0, -0.2, -0.46), Vector3(-50, 0, 0)), Vector3(0.14, 0.15, 0.24), fur, "cloth", 10, 8)
	tb_.sphere(MeshKit.xf(Vector3(0, -0.33, -0.62), Vector3(-60, 0, 0)), Vector3(0.1, 0.11, 0.14), light, "cloth", 8, 6)


## Bufanda roja y blanca que aparece en las acciones clave del capitán.
func _build_scarf() -> void:
	var chest: Node3D = parts["chest"]
	var th: float = dim["torso"]
	var scarf_ring := _joint("scarf0", chest, Vector3(0, th - 0.06, 0))
	_b("scarf0").cylinder(Transform3D.IDENTITY, 0.17 * dim["tb"], 0.16 * dim["tb"], 0.1, C("#d6202b"), "cloth", 12)
	_flair_nodes.append(scarf_ring)
	var parent: Node3D = chest
	for j in 4:
		var seg := _joint("scarf%d" % (j + 1), parent, Vector3(0.1, th - 0.02, -0.13) if j == 0 else Vector3(0, 0, -0.17))
		_b(seg.name).box(MeshKit.xf(Vector3(0, 0, -0.08)), Vector3(0.12, 0.03, 0.17), C("#d6202b") if j % 2 == 0 else Color.WHITE, "cloth")
		_scarf.append(seg)
		if j == 0:
			_flair_nodes.append(seg)
		parent = seg


## Portero oso (personaje original).
func _head_bear(head: Node3D) -> void:
	var R: float = dim["R"]
	var cy := R * 0.9
	var fur := C(pdef["skin"])
	var light := fur.lightened(0.35)
	var b := _b("head")
	b.sphere(MeshKit.xf(Vector3(0, cy, 0)), Vector3(1.05 * R, 0.98 * R, 1.0 * R), fur, "skin", 14, 10)
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.22 * R, 0.72 * R)), Vector3(0.48 * R, 0.38 * R, 0.42 * R), light, "skin", 10, 8)
	b.sphere(MeshKit.xf(Vector3(0, cy - 0.08 * R, 1.08 * R)), Vector3(0.17 * R, 0.12 * R, 0.1 * R), C("#15151a"), "glass", 8, 6)
	for sx in [-1.0, 1.0]:
		b.sphere(MeshKit.xf(Vector3(sx * 0.7 * R, cy + 0.72 * R, -0.05 * R)), Vector3(0.3 * R, 0.3 * R, 0.16 * R), fur, "skin", 10, 6)
		b.sphere(MeshKit.xf(Vector3(sx * 0.7 * R, cy + 0.72 * R, 0.05 * R)), Vector3(0.17 * R, 0.17 * R, 0.08 * R), light, "skin", 8, 6)
	_eyes(b, cy, R, 0.86 * R, false)


func _build_helpers() -> void:
	_blob = MeshKit.quad_instance(self, Vector2(1.9, 1.9), MeshKit.blob_material(), Vector3(0, 0.03, 0), true)
	var q := QuadMesh.new()
	q.size = Vector2(2.4, 2.4)
	q.orientation = PlaneMesh.FACE_Y
	_ring_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = RING_SHADER
	_ring_mat.shader = sh
	_ring_mat.set_shader_parameter("col", C(tdef["colors"]["primary"]).lightened(0.15))
	ring = MeshKit.mesh_instance(self, q, Vector3(0, 0.05, 0), false)
	ring.material_override = _ring_mat
	_aim_pivot = Node3D.new()
	add_child(_aim_pivot)
	_arrow_mat = StandardMaterial3D.new()
	_arrow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_arrow_mat.vertex_color_use_as_albedo = true
	_arrow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_arrow_mat.albedo_color = Color(1, 1, 1, 0.85)
	_arrow = MeshKit.mesh_instance(_aim_pivot, MeshKit.arrow_mesh(), Vector3(0, 0.07, 1.15), false)
	_arrow.material_override = _arrow_mat
	_arrow.visible = false
	_aura = MeshKit.quad_instance(visual, Vector2(3.4, 3.4), MeshKit.halo_material(C(tdef["colors"]["trail"]) * Color(1, 1, 1, 0.45)), Vector3(0, dim["hip"] + 0.6, 0))
	_aura.visible = false


# =============================================================================== equipamiento visible
func apply_gear(sel: Dictionary) -> void:
	var g: Dictionary = GameData.default_gear()
	for k in sel:
		g[k] = sel[k]
	if not _procedural:
		return
	for slot in GD.GEAR_SLOTS:
		for n in _gear_nodes.get(slot, []):
			_meshes.erase(n)
			n.queue_free()
		_gear_nodes[slot] = []
		var opt: Dictionary = GameData.gear_option(slot, g[slot])
		call("_gear_" + slot, opt)
		for joint in _builders:
			var mi := MeshKit.mesh_instance(parts[joint], _builders[joint].commit())
			_gear_nodes[slot].append(mi)
			_meshes.append(mi)
		_builders.clear()


func _gear_casco(opt: Dictionary) -> void:
	var R: float = dim["R"]
	var cy := R * 0.92
	var c := C(opt["color"])
	var b := _b("head")
	var kind: String = pdef.get("kind", "human")
	if opt["id"] == "basico":
		b.cylinder(MeshKit.xf(Vector3(0, cy + 0.2 * R, 0)), R * 1.04, R * 1.03, 0.2 * R, c, "cloth", 20)
		return
	if kind != "human":        # orejas: casco más bajo y abierto
		b.cylinder(MeshKit.xf(Vector3(0, cy + 0.22 * R, 0)), R * 1.07, R * 1.0, 0.32 * R, c, "metal", 20)
	else:
		var big := 1.12 if opt["id"] == "blindado" else 1.0
		b.sphere(MeshKit.xf(Vector3(0, cy + 0.42 * R, -0.12 * R)), Vector3(1.07 * R * big, 0.75 * R * big, 1.1 * R * big), c, "metal", 14, 8)
	match opt["id"]:
		"aero":
			b.box(MeshKit.xf(Vector3(0, cy + 0.95 * R, -0.5 * R), Vector3(-18, 0, 0)), Vector3(0.08 * R, 0.6 * R, 1.3 * R), c.darkened(0.3), "metal")
		"blindado":
			for dy in [-0.05, -0.35]:
				b.box(MeshKit.xf(Vector3(0, cy + dy * R, 1.0 * R)), Vector3(1.6 * R, 0.08 * R, 0.08 * R), C("#2a2f3a"), "metal")
		"visor":
			b.sphere(MeshKit.xf(Vector3(0, cy + 0.12 * R, 0.55 * R)), Vector3(0.9 * R, 0.25 * R, 0.5 * R), C("#35e0ff"), "glass", 12, 6)


func _gear_peto(opt: Dictionary) -> void:
	var th: float = dim["torso"]
	var tb: float = dim["tb"]
	var c := C(opt["color"])
	var b := _b("chest")
	for sx in [-1.0, 1.0]:
		match opt["id"]:
			"basico":
				b.sphere(MeshKit.xf(Vector3(sx * 0.32 * tb, th * 0.95, 0)), Vector3(0.13, 0.08, 0.13), c, "plastic", 10, 6)
			"acolchado":
				b.sphere(MeshKit.xf(Vector3(sx * 0.35 * tb, th * 0.97, 0)), Vector3(0.18, 0.11, 0.17), c, "plastic", 10, 6)
			"reactor":
				b.box(MeshKit.xf(Vector3(sx * 0.42 * tb, th * 1.02, 0), Vector3(0, 0, -sx * 25)), Vector3(0.05, 0.3, 0.16), c, "glow")
	match opt["id"]:
		"acolchado":
			for z in [0.2, -0.2]:
				b.box(MeshKit.xf(Vector3(0, th * 0.62, z * tb)), Vector3(0.46 * tb, 0.34, 0.05), c, "plastic")
		"ligero":
			b.cylinder(MeshKit.xf(Vector3(0, th * 0.12, 0), Vector3.ZERO, Vector3(tb, 1, 0.68 * tb)), 0.285, 0.31, th * 0.76, c, "metal", 16, false)
		"reactor":
			b.sphere(MeshKit.xf(Vector3(0, th * 0.62, 0.2 * tb)), Vector3.ONE * 0.085, c, "glow", 10, 8)
			b.cylinder(MeshKit.xf(Vector3(0, th * 0.62, 0.19 * tb), Vector3(90, 0, 0)), 0.13, 0.13, 0.03, C("#1b1f2a"), "metal", 16)


func _gear_guantes(opt: Dictionary) -> void:
	var c := C(opt["color"])
	var lb: float = dim["lb"]
	var size: float = {"basico": 0.1, "agarre": 0.105, "titanio": 0.135, "precision": 0.085}.get(opt["id"], 0.1) * lb * (1.35 if is_keeper else 1.0)
	for nm in ["L", "R"]:
		var b := _b("elbow" + nm)
		b.sphere(MeshKit.xf(Vector3(0, -0.27, 0)), Vector3.ONE * size, c, "metal" if opt["id"] == "titanio" else "plastic", 10, 8)
		b.cylinder(MeshKit.xf(Vector3(0, -0.19, 0)), 0.072 * lb, 0.072 * lb, 0.07, c.darkened(0.3), "cloth", 10, false, true)
		if opt["id"] == "precision":
			b.cylinder(MeshKit.xf(Vector3(0, -0.2, 0)), 0.08 * lb, 0.08 * lb, 0.02, C("#b388ff"), "glow", 12, false)


func _gear_botas(opt: Dictionary) -> void:
	var c := C(opt["color"])
	var lb: float = dim["lb"]
	var shin: float = dim["shin"]
	for nm in ["L", "R"]:
		var b := _b("knee" + nm)
		var toe := 0.42 if opt["id"] == "canon" else 0.38
		b.box(MeshKit.xf(Vector3(0, -shin - 0.01, 0.07)), Vector3((0.21 if opt["id"] == "canon" else 0.19) * lb, 0.1, toe), c, "plastic")
		b.box(MeshKit.xf(Vector3(0, -shin - 0.065, 0.08)), Vector3(0.2 * lb, 0.025, toe), C("#f0f0f0"), "matte")
		match opt["id"]:
			"turbo":
				for sx in [-1.0, 1.0]:
					b.box(MeshKit.xf(Vector3(sx * 0.09 * lb, -shin + 0.02, -0.16), Vector3(0, 0, sx * 20)), Vector3(0.02, 0.14, 0.18), C("#fff6d8"), "glow")
			"canon":
				b.sphere(MeshKit.xf(Vector3(0, -shin - 0.01, 0.27)), Vector3(0.1 * lb, 0.06, 0.07), C("#7a1111"), "metal", 8, 6)
			"control":
				for i in 3:
					b.box(MeshKit.xf(Vector3(0, -shin + 0.045, 0.02 + i * 0.07)), Vector3(0.1 * lb, 0.015, 0.02), C("#35e0ff"), "glow")


# =============================================================================== estado de juego
func reset_dynamic() -> void:
	vel = Vector3.ZERO
	vy = 0.0
	air = false
	stamina = GD.STAMINA_MAX
	stamina_delay = 0.0
	stun_t = 0.0
	down_t = 0.0
	dodge_t = 0.0
	dodge_age = 9.0
	dodge_cd = 0.0
	tackle_t = 0.0
	tackle_hit = false
	recover_t = 0.0
	no_ball_t = 0.0
	fence_cd = 0.0
	save_cd = 0.0
	boost_t = 0.0
	turbo_t = 0.0
	shield_t = 0.0
	special_t = 0.0
	charge = 0.0
	charging = ""
	hold_t = 0.0
	item = ""
	sprinting = false
	has_ball = false
	celebrate = false
	keeper_hold = 0.0
	position.y = 0.0
	inp.reset()
	if _sig_active:
		_end_signature()


func speed2d() -> float:
	return Vector2(vel.x, vel.z).length()


func busy() -> bool:
	return air or down_t > 0.0 or stun_t > 0.0


# =============================================================================== API visual
func set_selected(on: bool, show_stamina := false) -> void:
	_ring_mat.set_shader_parameter("sel", 1.0 if on else 0.35)
	_ring_mat.set_shader_parameter("arc_on", 1.0 if show_stamina else 0.0)
	_ring_mat.set_shader_parameter("stamina", stamina / GD.STAMINA_MAX)
	_ring_mat.set_shader_parameter("col", Color.WHITE if on else C(tdef["colors"]["primary"]).lightened(0.15))


## Flecha de puntería (grados, 0 = +Z). NAN la oculta. `sweet` la vuelve dorada (punto dulce).
func set_aim(deg: float, power := 0.0, sweet := false) -> void:
	_arrow.visible = not is_nan(deg)
	if _arrow.visible:
		_aim_pivot.global_rotation.y = deg_to_rad(deg)
		_arrow.scale = Vector3(1, 1, 0.7 + 1.1 * clampf(power, 0.0, 1.0))
		_arrow_mat.albedo_color = Color("#ffd166") if sweet else Color(1, 1, 1, 0.85)


func set_vis_state(s: String) -> void:
	if s == vis_state:
		return
	vis_state = s
	if s == "airborne":
		_tumble = 0.0


func trigger(name_: String, direction := 1.0) -> void:
	if ONESHOT_DUR.has(name_) and not _sig_active:
		_shot = [name_, 0.0, ONESHOT_DUR[name_], direction]
	if name_ == "hit":
		flash(Color.WHITE, 0.2)
	elif name_ == "perfect_dodge":
		flash(Color("#ffd166"), 0.4)


func set_charging(on: bool, level := 0.0) -> void:
	_vis_charging = on
	_vis_charge = level


func flash(c: Variant, dur := 0.25) -> void:
	_flash = [c, dur, dur] if c != null else []


func set_flair(on: bool) -> void:
	if on == flair_on:
		return
	flair_on = on
	for n in _flair_nodes:
		n.visible = on
	_aura.visible = on and is_leader


func set_shield(on: bool) -> void:
	if on and _shield == null:
		var sm := SphereMesh.new()
		sm.radius = 1.5
		sm.height = 3.0
		sm.radial_segments = 20
		sm.rings = 10
		var mat := MeshKit.halo_material(Color(0.2, 0.88, 1.0, 0.3), false)
		mat.albedo_texture = null
		_shield = MeshKit.mesh_instance(self, sm, Vector3(0, 1.0, 0), false)
		_shield.material_override = mat
	if _shield:
		_shield.visible = on


func set_turbo(on: bool) -> void:
	if on and _turbo == null:
		_turbo = GPUParticles3D.new()
		_turbo.amount = 16
		_turbo.lifetime = 0.35
		_turbo.local_coords = false
		var pm := ParticleProcessMaterial.new()
		pm.direction = Vector3(0, 1, -1)
		pm.spread = 25.0
		pm.initial_velocity_min = 1.0
		pm.initial_velocity_max = 3.0
		pm.gravity = Vector3(0, 2, 0)
		pm.scale_min = 0.25
		pm.scale_max = 0.45
		pm.color = Color("#ffb703")
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 0.6, 1))
		g.set_color(1, Color(1, 0.2, 0.0, 0))
		var gt := GradientTexture1D.new()
		gt.gradient = g
		pm.color_ramp = gt
		_turbo.process_material = pm
		var q := QuadMesh.new()
		var m := MeshKit.halo_material(Color.WHITE)
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		m.vertex_color_use_as_albedo = true
		q.material = m
		_turbo.draw_pass_1 = q
		_turbo.position = Vector3(0, 0.15, -0.2)
		add_child(_turbo)
	if _turbo:
		_turbo.emitting = on


func set_ghost(on: bool) -> void:
	_ghost = on


# =============================================================================== disparo potenciado (líderes)
## Lanza la secuencia de animación del líder. `on_impact` se llama en el instante del golpeo.
## Devuelve la duración total (s). Las secuencias van encadenadas con un Tween (~0.65–0.9 s).
func play_signature(on_impact: Callable) -> float:
	var frames := _signature_frames(str(pdef["key"]))
	if frames.is_empty():
		on_impact.call()
		return 0.0
	if _sig_tween and _sig_tween.is_valid():
		_sig_tween.kill()
	_sig_active = true
	_shot = []
	set_flair(true)
	_sig_pose = {}
	for k in POSE_KEYS + ROOT_KEYS:
		_sig_pose[k] = pose[k] if POSE_KEYS.has(k) else 0.0
	_sig_tween = create_tween()
	var total := 0.0
	var prev: Dictionary = _sig_pose.duplicate()
	for f in frames:
		var target := _full_pose(f["pose"])
		var tw := _sig_tween.tween_method(_sig_blend.bind(prev, target), 0.0, 1.0, f["dur"])
		tw.set_trans(f.get("trans", Tween.TRANS_SINE)).set_ease(f.get("ease", Tween.EASE_IN_OUT))
		total += f["dur"]
		if f.get("impact", false):
			_sig_tween.tween_callback(on_impact)
		prev = target
	_sig_tween.tween_callback(_end_signature)
	return total


func _full_pose(p: Dictionary) -> Dictionary:
	var out := {}
	for k in POSE_KEYS + ROOT_KEYS:
		out[k] = float(p.get(k, 0.0))
	return out


func _sig_blend(t: float, a: Dictionary, b: Dictionary) -> void:
	for k in a:
		_sig_pose[k] = lerpf(a[k], b[k], t)


func _end_signature() -> void:
	_sig_active = false
	visual.position = Vector3.ZERO
	visual.rotation = Vector3.ZERO


func signature_active() -> bool:
	return _sig_active


func _signature_frames(key: String) -> Array:
	var Q := Tween.TRANS_QUAD
	var E := Tween.TRANS_EXPO
	var B := Tween.TRANS_BACK
	var O := Tween.EASE_OUT
	match key:
		"jengibre":  # pirueta aérea 360°, bufanda al viento, estela roja y espiral de viento con azúcar
			return [
				{"dur": 0.16, "pose": {"kneeL": 55, "kneeR": 55, "hipL": -22, "hipR": -22, "lean": 22, "bodyY": -0.2, "armL": 35, "armR": 35}},
				{"dur": 0.34, "trans": Q, "ease": O, "pose": {"lift": 1.35, "spin": 360, "hipL": -30, "hipR": 45, "kneeR": 65, "armLz": -80, "armRz": 80, "lean": -8}},
				{"dur": 0.07, "impact": true, "pose": {"lift": 1.3, "spin": 360, "hipR": -40, "kneeR": 20, "lean": 6, "armLz": -60, "armRz": 60}},
				{"dur": 0.08, "pose": {"lift": 1.15, "spin": 360, "hipR": -105, "kneeR": 5, "lean": 16, "armLz": -50, "armRz": 50}},
				{"dur": 0.17, "trans": Q, "pose": {"lift": 0.0, "spin": 360, "kneeL": 30, "kneeR": 30, "lean": 6}},
			]
		"messi":     # finta, cambio de perfil, torso inclinado y zurdazo con rosca
			return [
				{"dur": 0.14, "trans": E, "ease": O, "pose": {"side": -0.45, "twist": 25, "lean": 10, "roll": -10, "hipL": -20, "armR": 40, "armLz": -30}},
				{"dur": 0.16, "trans": B, "ease": O, "pose": {"side": 0.35, "twist": -32, "roll": 12, "lean": 14, "hipL": 48, "kneeL": 62, "armL": -30, "armRz": 45}},
				{"dur": 0.07, "impact": true, "pose": {"side": 0.3, "twist": 18, "roll": 8, "lean": 18, "hipL": -55, "kneeL": 22, "armRz": 50}},
				{"dur": 0.11, "pose": {"side": 0.25, "twist": 35, "lean": 22, "hipL": -95, "kneeL": 5, "armR": -40, "armRz": 40, "lift": 0.1}},
				{"dur": 0.24, "pose": {}},
			]
		"cr7":       # salto potente, suspensión, arqueo de espalda y chilena
			return [
				{"dur": 0.16, "pose": {"kneeL": 70, "kneeR": 70, "hipL": -35, "hipR": -35, "lean": 25, "bodyY": -0.3, "armL": 50, "armR": 50}},
				{"dur": 0.22, "trans": Q, "ease": O, "pose": {"lift": 1.9, "armL": -160, "armR": -160, "kneeL": 30, "kneeR": 30, "lean": -10}},
				{"dur": 0.18, "pose": {"lift": 2.1, "pitch": -45, "lean": -25, "hipR": 50, "kneeR": 70, "hipL": -20, "armLz": -70, "armRz": 70}},
				{"dur": 0.08, "impact": true, "pose": {"lift": 2.0, "pitch": -110, "hipR": -120, "kneeR": 10, "hipL": 40, "armLz": -80, "armRz": 80}},
				{"dur": 0.08, "pose": {"lift": 1.6, "pitch": -150, "hipR": -110, "hipL": 30, "armLz": -80, "armRz": 80}},
				{"dur": 0.18, "trans": Q, "pose": {"lift": 0.0, "pitch": -360, "kneeL": 40, "kneeR": 40, "lean": 15}},
			]
		"mbappe":    # zancada explosiva, giro de cadera y latigazo cruzado
			return [
				{"dur": 0.14, "trans": E, "ease": O, "pose": {"slide": 0.6, "hipL": -60, "hipR": 40, "kneeR": 50, "lean": 25, "armR": -50, "armL": 50, "bodyY": -0.1}},
				{"dur": 0.12, "pose": {"slide": 0.9, "twist": -45, "hipR": 55, "kneeR": 80, "lean": 15, "roll": -8, "hipL": -20}},
				{"dur": 0.06, "impact": true, "trans": E, "ease": O, "pose": {"slide": 1.0, "twist": 50, "hipR": -90, "kneeR": 10, "roll": 10, "lean": 18}},
				{"dur": 0.1, "pose": {"slide": 1.1, "twist": 70, "hipR": -110, "lean": 20, "armRz": 60, "armLz": -40}},
				{"dur": 0.24, "pose": {}},
			]
	return []


# =============================================================================== animación
func _locomotion(dt: float, run: float, sprint: bool) -> Dictionary:
	run = clampf(run, 0.0, 1.5)
	_amp += (minf(1.0, run * 1.2) - _amp) * minf(1.0, dt * 10.0)
	_phase += dt * (5.2 + 9.0 * run)
	var ph := _phase
	var amp := _amp
	var sw := sin(ph) * amp * (36.0 + (14.0 if sprint else 0.0))
	var T := {}
	for k in POSE_KEYS:
		T[k] = 0.0
	T["hipL"] = -sw
	T["hipR"] = sw
	T["kneeL"] = amp * 62.0 * maxf(0.0, cos(ph))
	T["kneeR"] = amp * 62.0 * maxf(0.0, -cos(ph))
	T["armL"] = sw * 0.95
	T["armR"] = -sw * 0.95
	T["elbL"] = -(22.0 + 38.0 * amp)
	T["elbR"] = T["elbL"]
	T["armLz"] = -6.0
	T["armRz"] = 6.0
	T["lean"] = 3.0 + amp * (8.0 + (6.0 if sprint else 0.0))
	T["bodyY"] = absf(sin(ph)) * 0.07 * amp + sin(_clock * 2.4) * 0.006 * (1.0 - amp)
	T["twist"] = sin(ph) * 9.0 * amp
	T["head"] = -T["lean"] * 0.6
	return T


func _apply_state(T: Dictionary) -> void:
	var c := _clock
	match vis_state:
		"stunned":
			if c - _jit_t > 0.04:
				_jit_t = c
				for i in 8:
					_jit[i] = randf_range(-1.0, 1.0)
			var j := _jit
			T.merge({"armL": -70.0 + 25.0 * j[0], "armR": -70.0 + 25.0 * j[1], "armLz": -35.0, "armRz": 35.0, "elbL": -50.0, "elbR": -50.0,
				"hipL": 20.0 * j[2], "hipR": 20.0 * j[3], "kneeL": 30.0 + 15.0 * j[4], "kneeR": 30.0 + 15.0 * j[5],
				"lean": 12.0 + 8.0 * j[5], "roll": 8.0 * j[6], "twist": 10.0 * j[7], "bodyY": -0.04}, true)
		"down":
			T.merge({"lean": -85.0, "bodyY": -0.62, "armLz": -70.0, "armRz": 70.0, "armL": -20.0, "armR": -20.0, "hipL": -10.0, "hipR": 10.0, "head": 15.0}, true)
		"airborne":
			T.merge({"armL": -140.0, "armR": -140.0, "armLz": -40.0, "armRz": 40.0, "hipL": -30.0, "hipR": 30.0, "kneeL": 40.0, "kneeR": 40.0}, true)
		"celebrate":
			var up := -(150.0 + 15.0 * sin(c * 10.0))
			T.merge({"armL": up, "armR": up, "armLz": -12.0, "armRz": 12.0, "elbL": -10.0, "elbR": -10.0,
				"bodyY": absf(sin(c * 8.0)) * 0.22, "lean": -5.0, "head": -10.0, "hipL": 0.0, "hipR": 0.0, "kneeL": 10.0, "kneeR": 10.0}, true)
		_:
			if _vis_charging:
				T.merge({"hipR": 45.0 + 10.0 * _vis_charge, "kneeR": 55.0, "lean": -6.0, "armL": -30.0, "armR": 30.0,
					"twist": -8.0 + sin(c * 40.0) * 2.0 * _vis_charge}, true)
	if _shot.is_empty():
		return
	var nm: String = _shot[0]
	var u: float = minf(1.0, _shot[1] / _shot[2])
	var env := sin(PI * u)
	match nm:
		"kick", "lob":
			var lob := nm == "lob"
			if u < 0.38:
				var w := u / 0.38
				T.merge({"hipR": 50.0 * w, "kneeR": 60.0 * w, "lean": (-16.0 if lob else -6.0) * w, "armL": -30.0 * w, "armR": 40.0 * w, "twist": -14.0 * w}, true)
			else:
				var w2 := (u - 0.38) / 0.62
				var e := 1.0 - pow(1.0 - w2, 3.0)
				T.merge({"hipR": 50.0 + (-(105.0 if lob else 80.0) - 50.0) * e, "kneeR": 60.0 * (1.0 - e) + 8.0 * e,
					"lean": -6.0 + (2.0 if lob else 16.0) * e, "armL": -30.0 + 50.0 * e, "armR": 40.0 - 70.0 * e, "twist": -14.0 + 30.0 * e}, true)
		"tackle_quick":
			var k := minf(1.0, u * 5.0) * minf(1.0, (1.0 - u) * 4.0)
			T.merge({"lean": -62.0 * k, "bodyY": -0.34 * k, "hipR": -85.0 * k, "hipL": 25.0 * k, "kneeR": 8.0 * k,
				"armLz": -55.0 * k, "armRz": 55.0 * k, "armL": -40.0 * k, "armR": -40.0 * k}, true)
		"tackle_strong":
			if u < 0.3:
				var w3 := u / 0.3
				T.merge({"lean": -12.0 * w3, "armL": 60.0 * w3, "armR": 60.0 * w3, "hipR": 30.0 * w3}, true)
			else:
				var e2 := sin(PI * minf(1.0, (u - 0.3) / 0.7 * 1.3))
				T.merge({"lean": 38.0 * e2, "armL": -85.0 * e2, "armR": -85.0 * e2, "hipR": -60.0 * e2, "hipL": 30.0 * e2, "bodyY": 0.1 * e2}, true)
		"dodge", "perfect_dodge":
			T.merge({"lean": 22.0 * env, "bodyY": 0.12 * env, "armL": -60.0 * env, "armR": -60.0 * env, "elbL": -70.0 * env, "elbR": -70.0 * env}, true)
		"item":
			T["armR"] = 70.0 * (u / 0.3) if u < 0.3 else 70.0 - 200.0 * (u - 0.3) / 0.7
			T["twist"] = -20.0 * env
		"dive":
			T.merge({"roll": -float(_shot[3]) * 80.0 * env, "bodyY": 0.35 * env, "armL": -165.0 * env, "armR": -165.0 * env, "armLz": -10.0, "armRz": 10.0}, true)
		"hit":
			T.merge({"lean": -18.0 * env, "head": 12.0 * env}, true)


## Llamar cada frame. `run01` = velocidad / velocidad de carrera (0..~1.5).
func animate(dt: float, run01: float, sprint: bool) -> void:
	dt = minf(dt, 0.05)
	_clock += dt
	_blob.position.y = 0.03 - position.y
	var bs := 1.9 * maxf(0.45, 1.0 - position.y * 0.09)
	_blob.scale = Vector3(bs / 1.9, 1, bs / 1.9)
	if not _procedural:
		visual.position.y = absf(sin(_clock * 10.0)) * 0.05 * minf(1.0, run01)
		return
	var T: Dictionary
	if _sig_active:
		T = _sig_pose
		_amp = minf(1.0, _amp + dt * 4.0)
	else:
		T = _locomotion(dt, run01, sprint)
		_apply_state(T)
	var k := 1.0 - exp(-dt * (60.0 if _sig_active else (40.0 if not _shot.is_empty() else 22.0)))
	for key in POSE_KEYS:
		pose[key] += (float(T[key]) - pose[key]) * k
	for nm in ["L", "R"]:
		(parts["hip" + nm] as Node3D).rotation.x = deg_to_rad(pose["hip" + nm])
		(parts["knee" + nm] as Node3D).rotation.x = deg_to_rad(pose["knee" + nm])
		var arm: Node3D = parts["arm" + nm]
		arm.rotation = Vector3(deg_to_rad(pose["arm" + nm]), 0, deg_to_rad(pose["arm" + nm + "z"]))
		(parts["elbow" + nm] as Node3D).rotation.x = deg_to_rad(pose["elb" + nm])
	body.rotation = Vector3(deg_to_rad(pose["lean"]), 0, deg_to_rad(pose["roll"]))
	body.position.y = dim["hip"] + pose["bodyY"]
	(parts["chest"] as Node3D).rotation.y = deg_to_rad(pose["twist"])
	(parts["head"] as Node3D).rotation.x = deg_to_rad(pose["head"])
	if _sig_active:
		visual.position = Vector3(float(_sig_pose["side"]), float(_sig_pose["lift"]), float(_sig_pose["slide"]))
		visual.rotation = Vector3(0, deg_to_rad(_sig_pose["spin"]), 0)
		body.rotation.x += deg_to_rad(_sig_pose["pitch"])          # la chilena gira sobre la cadera
	elif vis_state == "airborne":
		_tumble += dt * 620.0
		body.rotation.x = deg_to_rad(fmod(_tumble, 360.0))
	if not _shot.is_empty():
		_shot[1] += dt
		if _shot[0] == "dodge" or _shot[0] == "perfect_dodge":
			body.rotation.y = TAU * minf(1.0, _shot[1] / _shot[2])
		if _shot[1] >= _shot[2]:
			_shot = []
	_tick_overlay(dt)
	_update_extras(dt)


func _tick_overlay(dt: float) -> void:
	var col := Color(0, 0, 0, 0)
	if vis_state == "stunned":
		col = Color(0.2, 0.88, 1.0, 0.35 + 0.3 * sin(_clock * 55.0))
	elif not _flash.is_empty():
		_flash[1] -= dt
		if _flash[1] <= 0.0:
			_flash = []
		else:
			var fc: Color = _flash[0]
			col = Color(fc.r, fc.g, fc.b, 0.7 * _flash[1] / _flash[2])
	elif _ghost:
		col = Color(0.6, 0.8, 1.0, 0.35)
	var want := col.a > 0.01
	if want:
		_overlay.albedo_color = col
	if want != _overlay_on:
		_overlay_on = want
		for mi in _meshes:
			if is_instance_valid(mi):
				(mi as MeshInstance3D).material_overlay = _overlay if want else null


func _update_extras(dt: float) -> void:
	var amp := _amp
	var ph := _phase
	for i in _ears.size():
		var e: Array = _ears[i]
		var target := -8.0 - amp * (26.0 + 18.0 * sin(ph * 2.0 + 0.6 * i))
		if _sig_active:
			target = -45.0 + 25.0 * sin(_clock * 30.0 + i)
		e[3] += (170.0 * (target - e[2]) - 11.0 * e[3]) * dt
		e[2] += e[3] * dt
		var ep: Node3D = e[0]
		ep.rotation = Vector3(deg_to_rad(e[2]), 0, deg_to_rad(e[1] * -6.0 * amp * sin(ph * 2.0 + i)))
	if _nose:
		var want := 1.9 if (_vis_charging or flair_on) else 1.0
		_nose.scale.z = lerpf(_nose.scale.z, want, minf(1.0, dt * 6.0))
	if _tail:
		_tail.rotation = Vector3(deg_to_rad(10.0 * amp), deg_to_rad(sin(_clock * 9.0) * (15.0 + 25.0 * amp)), 0)
	if flair_on:
		for j in _scarf.size():
			var seg: Node3D = _scarf[j]
			seg.rotation = Vector3(deg_to_rad(14.0 + 12.0 * sin(_clock * 9.0 - j * 0.9) - 25.0 * amp), deg_to_rad(8.0 * sin(_clock * 7.0 - j)), 0)
	if _aura.visible:
		var s := 1.0 + 0.1 * sin(_clock * 6.0)
		_aura.scale = Vector3(s, s, s)
	if ring.visible:
		ring.rotation.y += dt * 0.7
