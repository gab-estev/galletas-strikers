class_name Ball
extends Node3D
## Balón: física 3D arcade propia (gravedad, botes, rozamiento, efecto/curva, postes, larguero, red y vallas),
## detección de gol y parte visual (giro según la velocidad, sombra de contacto, halo y estela de partículas
## que cambia de color con el tipo de disparo).

signal ball_event(name: String, data: Dictionary)

const GD := preload("res://scripts/game_data.gd")
const R := GD.BALL_RADIUS

var vel := Vector3.ZERO
var curve := 0.0
var holder: Footballer = null        # jugador que lo controla (null = libre)
var last_touch: Footballer = null
var target: Footballer = null        # receptor previsto de un pase
var hyper := false                    # vuelo del Hyper Strike (recto, sin gravedad)
var live := true                      # detección de gol activa
var mode := "normal"                  # normal | charge | power | hyper

var _mesh: MeshInstance3D
var _blob: MeshInstance3D
var _halo: MeshInstance3D
var _halo_mat: StandardMaterial3D
var _trail: GPUParticles3D
var _trail_pm: ParticleProcessMaterial
var _trail_col := Color.WHITE
var _clock := 0.0


func _ready() -> void:
	var sm := SphereMesh.new()
	sm.radius = R
	sm.height = R * 2.0
	sm.radial_segments = 24
	sm.rings = 12
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _ball_texture()
	mat.roughness = 0.35
	mat.rim_enabled = true
	mat.rim = 0.2
	_mesh = MeshKit.mesh_instance(self, sm)
	_mesh.material_override = mat
	_blob = MeshKit.quad_instance(self, Vector2(1.3, 1.3), MeshKit.blob_material(), Vector3.ZERO, true)
	_halo_mat = MeshKit.halo_material(Color(1, 1, 1, 0))
	_halo = MeshKit.quad_instance(self, Vector2(R * 7, R * 7), _halo_mat)
	_trail = GPUParticles3D.new()
	_trail.amount = 48
	_trail.lifetime = 0.45
	_trail.local_coords = false
	_trail.emitting = false
	_trail.visibility_aabb = AABB(Vector3(-40, -5, -30), Vector3(80, 20, 60))
	_trail_pm = ParticleProcessMaterial.new()
	_trail_pm.spread = 180.0
	_trail_pm.initial_velocity_min = 0.2
	_trail_pm.initial_velocity_max = 1.0
	_trail_pm.gravity = Vector3.ZERO
	_trail_pm.scale_min = 0.6
	_trail_pm.scale_max = 1.0
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 0.9))
	g.set_color(1, Color(1, 1, 1, 0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	_trail_pm.color_ramp = gt
	var c := Curve.new()
	c.add_point(Vector2(0, 1))
	c.add_point(Vector2(1, 0.15))
	var ct := CurveTexture.new()
	ct.curve = c
	_trail_pm.scale_curve = ct
	_trail.process_material = _trail_pm
	var q := QuadMesh.new()
	var qm := MeshKit.halo_material(Color.WHITE)
	qm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	qm.billboard_keep_scale = true
	qm.vertex_color_use_as_albedo = true
	q.material = qm
	_trail.draw_pass_1 = q
	add_child(_trail)


func _ball_texture() -> Texture2D:
	var w := 128
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	img.fill(Color(0.97, 0.97, 0.98))
	var spots: Array = []
	for i in 5:
		spots.append(Vector2(i * 0.2 + 0.05, 0.3))
		spots.append(Vector2(i * 0.2 + 0.15, 0.7))
	spots.append(Vector2(0.5, 0.04))
	spots.append(Vector2(0.5, 0.96))
	for y in h:
		for x in w:
			var col := Color(0.97, 0.97, 0.98)
			for s in spots:
				var dx: float = absf(x - s.x * w)
				dx = minf(dx, w - dx)
				var squash := maxf(0.35, sin(PI * s.y))
				var rad := h * (0.085 if s.y > 0.15 and s.y < 0.85 else 0.14)
				if Vector2(dx * squash, y - s.y * h).length() < rad:
					col = Color(0.11, 0.12, 0.17)
			if absi(y - h / 2) < 2:
				col = Color(1.0, 0.62, 0.11)
			img.set_pixel(x, y, col)
	return ImageTexture.create_from_image(img)


func reset_at(p: Vector3) -> void:
	position = p
	vel = Vector3.ZERO
	curve = 0.0
	holder = null
	last_touch = null
	target = null
	hyper = false
	live = true
	mode = "normal"


func set_trail_colors(a: Color, _b: Color) -> void:
	_trail_col = a


# ------------------------------------------------------------------------------- física
func step(dt: float) -> void:
	if holder != null:
		return
	var n := clampi(int(vel.length() * dt / 0.5) + 1, 1, 6)
	for i in n:
		_substep(dt / n)


func _substep(dt: float) -> void:
	if hyper:
		position += Vector3(vel.x, 0, vel.z) * dt
		if absf(position.x) >= GD.HALF_L and vel.x * position.x > 0.0:
			ball_event.emit("hyper_arrive", {"x": position.x, "z": position.z})
		return
	vel.y += GD.GRAVITY * dt
	if curve != 0.0:
		var sp := Vector2(vel.x, vel.z).length()
		if sp > 3.0:
			var ax := -vel.z / sp * curve * dt
			var az := vel.x / sp * curve * dt
			vel.x += ax
			vel.z += az
		curve *= exp(-1.2 * dt)
	position += vel * dt
	if position.y <= R:
		position.y = R
		if vel.y < -3.0:
			if vel.y < -6.0:
				ball_event.emit("bounce", {"x": position.x, "z": position.z})
			vel.y = -vel.y * GD.BALL_BOUNCE
		else:
			vel.y = 0.0
			var hs := Vector2(vel.x, vel.z).length()
			if hs > 0.0:
				var nw := maxf(0.0, hs * exp(-GD.BALL_ROLL_FRICTION * dt) - 2.0 * dt)
				vel.x *= nw / hs
				vel.z *= nw / hs
	else:
		var f := exp(-GD.BALL_AIR_DRAG * dt)
		vel.x *= f
		vel.z *= f
	var hs2 := Vector2(vel.x, vel.z).length()
	if hs2 > GD.BALL_MAX_SPEED:
		vel.x *= GD.BALL_MAX_SPEED / hs2
		vel.z *= GD.BALL_MAX_SPEED / hs2
	_walls()
	_check_goal()


func _walls() -> void:
	var p := position
	var bz := GD.BOUND_Z
	var GH := GD.GOAL_HEIGHT
	var gate := GD.GOAL_HALF
	if p.z > bz - R:
		p.z = bz - R
		vel.z = -absf(vel.z) * 0.72
		ball_event.emit("fence_ball", {"x": p.x, "z": p.z})
	elif p.z < -bz + R:
		p.z = -bz + R
		vel.z = absf(vel.z) * 0.72
		ball_event.emit("fence_ball", {"x": p.x, "z": p.z})
	if Vector2(vel.x, vel.z).length() < 2.5 and p.y < R + 0.3:     # pegado a la valla: la descarga lo expulsa
		if absf(p.z) > bz - R - 0.4:
			vel.z = -signf(p.z) * 4.5
		if absf(p.x) > GD.BOUND_X - R - 0.4 and absf(p.z) >= gate:
			vel.x = -signf(p.x) * 4.5
	var sd := 1.0 if p.x > 0.0 else -1.0
	var d := sd * p.x
	if d < GD.HALF_L - R - 0.5:
		position = p
		return
	var in_mouth := absf(p.z) < gate
	if absf(d - GD.HALF_L) < R + 0.15:
		if absf(absf(p.z) - gate) < R + 0.12 and p.y < GH + 0.1:      # poste
			vel.x = -vel.x * 0.6
			p.x = sd * (GD.HALF_L + (R + 0.15) * (1.0 if vel.x * sd > 0.0 else -1.0))
			position = p
			ball_event.emit("post_hit", {"x": p.x, "z": p.z})
			return
		if in_mouth and absf(p.y - GH) < R + 0.12:                      # larguero
			vel.y = -vel.y * 0.6
			vel.x *= 0.7
			p.y = GH + (R + 0.12) * (1.0 if p.y > GH else -1.0)
			position = p
			ball_event.emit("post_hit", {"x": p.x, "z": p.z})
			return
	if d > GD.HALF_L:
		if in_mouth and p.y < GH:                                       # dentro: red
			if d > GD.HALF_L + GD.GOAL_DEPTH - R:
				p.x = sd * (GD.HALF_L + GD.GOAL_DEPTH - R)
				vel.x *= -0.15
				ball_event.emit("net_hit", {"x": p.x, "z": p.z})
			if absf(p.z) > gate - R:
				p.z = signf(p.z) * (gate - R)
				vel.z *= -0.2
		elif in_mouth:                                                  # por encima del larguero
			vel.x = -sd * absf(vel.x) * 0.5
			p.x = sd * GD.HALF_L
		elif d > GD.BOUND_X - R:
			p.x = sd * (GD.BOUND_X - R)
			vel.x = -sd * absf(vel.x) * 0.72
			ball_event.emit("fence_ball", {"x": p.x, "z": p.z})
	position = p


func _check_goal() -> void:
	if not live or hyper:
		return
	var sd := 1 if position.x > 0.0 else -1
	if sd * position.x > GD.HALF_L + R * 0.5 and absf(position.z) < GD.GOAL_HALF and position.y < GD.GOAL_HEIGHT:
		live = false
		ball_event.emit("goal_line", {"side": sd})


# ------------------------------------------------------------------------------- visual
func update_visual(dt: float) -> void:
	_clock += dt
	var hv := Vector3(vel.x, 0, vel.z)
	var sp := hv.length()
	if sp > 0.05:
		var axis := Vector3.UP.cross(hv).normalized()
		_mesh.basis = Basis(axis, sp * dt / R) * _mesh.basis
		_mesh.basis = _mesh.basis.orthonormalized()
	_blob.position.y = 0.03 - position.y
	var s := maxf(0.4, 1.0 - position.y * 0.12)
	_blob.scale = Vector3(s, 1, s)
	var col := Color.WHITE
	var a := 0.0
	match mode:
		"charge":
			col = Color("#35e0ff")
			a = 0.45
		"power":
			col = _trail_col
			a = 0.7
		"hyper":
			col = Color("#ff7b00")
			a = 0.8
	_halo_mat.albedo_color = Color(col.r, col.g, col.b, a * (0.75 + 0.25 * sin(_clock * 14.0)))
	var show := mode == "power" or mode == "hyper" or (sp > 18.0 and holder == null)
	_trail.emitting = show
	if show:
		_trail_pm.color = col if a > 0.0 else Color(1, 1, 1, 0.6)
