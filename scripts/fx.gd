class_name FX
extends Node3D
## Efectos visuales con pools de GPUParticles3D (one-shot, sin crear nodos durante el partido),
## ondas de choque (anillos), rayos eléctricos y espirales de viento (cintas orientadas a cámara).

var _pools := {}
var _rings: Array = []          # [MeshInstance3D, material, t, dur, radius, activo]
var _ribbons: Array = []        # [MeshInstance3D, ImmediateMesh, material, t, dur, activo]
var _q := 1.0


func _ready() -> void:
	_q = float(GameData.q("particles"))
	#               tipo        n    vida  aditivo  config
	_pool("burst", 3, 18, 0.55, true, {"vel": Vector2(3, 7), "grav": -8.0, "scale": Vector2(0.25, 0.5), "spread": 180.0})
	_pool("sparks", 4, 16, 0.4, true, {"vel": Vector2(4, 11), "grav": -14.0, "scale": Vector2(0.1, 0.2), "spread": 70.0})
	_pool("fire", 2, 34, 0.8, true, {"vel": Vector2(3, 10), "grav": 2.0, "scale": Vector2(0.9, 1.7), "spread": 180.0, "damp": 3.0, "radius": 0.5})
	_pool("smoke", 2, 14, 1.4, false, {"vel": Vector2(1, 3), "grav": 1.6, "scale": Vector2(1.6, 2.6), "spread": 180.0, "damp": 1.0, "radius": 0.6})
	_pool("confetti", 1, 110, 2.6, false, {"vel": Vector2(6, 14), "grav": -7.0, "scale": Vector2(0.18, 0.3), "spread": 55.0, "damp": 0.8, "plain": true})
	_pool("dust", 3, 10, 0.5, false, {"vel": Vector2(1, 3), "grav": -3.0, "scale": Vector2(0.4, 0.7), "spread": 90.0, "damp": 2.0})
	for i in 6:
		var mat := MeshKit.halo_material(Color.WHITE, false)
		mat.albedo_texture = null
		var mi := MeshKit.mesh_instance(self, MeshKit.flat_ring(0.86, 1.0, "glow", 48), Vector3.ZERO, false)
		mi.material_override = mat
		mi.visible = false
		_rings.append([mi, mat, 0.0, 0.5, 6.0, false])
	for i in 8:
		var im := ImmediateMesh.new()
		var mat := MeshKit.halo_material(Color.WHITE, false)
		mat.albedo_texture = null
		mat.vertex_color_use_as_albedo = true
		var mi := MeshKit.mesh_instance(self, im, Vector3.ZERO, false)
		mi.material_override = mat
		mi.visible = false
		_ribbons.append([mi, im, mat, 0.0, 0.2, false])


func _pool(kind: String, count: int, amount: int, life: float, additive: bool, cfg: Dictionary) -> void:
	var items: Array = []
	for i in count:
		var p := GPUParticles3D.new()
		p.amount = maxi(2, int(amount * _q))
		p.lifetime = life
		p.one_shot = true
		p.explosiveness = 1.0
		p.randomness = 0.3
		p.local_coords = false
		p.emitting = false
		p.visibility_aabb = AABB(Vector3(-14, -3, -14), Vector3(28, 18, 28))
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var pm := ParticleProcessMaterial.new()
		pm.direction = Vector3.UP
		pm.spread = cfg.get("spread", 180.0)
		pm.initial_velocity_min = cfg["vel"].x
		pm.initial_velocity_max = cfg["vel"].y
		pm.gravity = Vector3(0, cfg.get("grav", -9.0), 0)
		pm.damping_min = cfg.get("damp", 0.5)
		pm.damping_max = cfg.get("damp", 0.5) * 1.5
		pm.scale_min = cfg["scale"].x
		pm.scale_max = cfg["scale"].y
		pm.lifetime_randomness = 0.35
		if cfg.has("radius"):
			pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
			pm.emission_sphere_radius = cfg["radius"]
		var grad := Gradient.new()
		grad.set_color(0, Color(1, 1, 1, 1))
		grad.set_color(1, Color(1, 1, 1, 0))
		var gt := GradientTexture1D.new()
		gt.gradient = grad
		pm.color_ramp = gt
		var curve := Curve.new()
		curve.add_point(Vector2(0, 1))
		curve.add_point(Vector2(1, 0.25))
		var ct := CurveTexture.new()
		ct.curve = curve
		pm.scale_curve = ct
		if kind == "confetti":
			var palette := Gradient.new()
			var cols := ["#ff3b3b", "#ffd166", "#35e0ff", "#7bd389", "#ffffff", "#75c3f0", "#c1121f", "#f5c542"]
			var offs := PackedFloat32Array()
			var pcs := PackedColorArray()
			for i2 in cols.size():
				offs.append(float(i2) / cols.size())
				pcs.append(Color.html(cols[i2]))
			palette.offsets = offs
			palette.colors = pcs
			palette.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
			var it := GradientTexture1D.new()
			it.gradient = palette
			pm.color_initial_ramp = it
			pm.angular_velocity_min = -360.0
			pm.angular_velocity_max = 360.0
		p.process_material = pm
		var quad := QuadMesh.new()
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.vertex_color_use_as_albedo = true
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mat.billboard_keep_scale = true
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		if not cfg.get("plain", false):
			mat.albedo_texture = MeshKit.glow_texture()
		if additive:
			mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		quad.material = mat
		p.draw_pass_1 = quad
		add_child(p)
		items.append(p)
	_pools[kind] = {"items": items, "i": 0}


func _fire(kind: String, pos: Vector3, color := Color.WHITE, dir := Vector3.UP) -> void:
	var pool: Dictionary = _pools[kind]
	var p: GPUParticles3D = pool["items"][pool["i"]]
	pool["i"] = (pool["i"] + 1) % pool["items"].size()
	p.global_position = pos
	var pm := p.process_material as ParticleProcessMaterial
	pm.color = color
	pm.direction = dir
	p.restart()
	p.emitting = true


# ------------------------------------------------------------------------------- API
func burst(pos: Vector3, color := Color.WHITE) -> void:
	_fire("burst", pos, color)


func sparks(pos: Vector3, normal := Vector3.UP, color := Color("#35e0ff")) -> void:
	_fire("sparks", pos, color, (normal + Vector3.UP * 0.6).normalized())


func dust(pos: Vector3) -> void:
	_fire("dust", pos, Color(0.78, 0.86, 0.74, 0.8))


func explosion(pos: Vector3, scale_f := 1.0) -> void:
	_fire("fire", pos, Color("#ffae3b"))
	_fire("smoke", pos + Vector3.UP * 0.5, Color(0.16, 0.16, 0.2, 0.85))
	_fire("sparks", pos, Color("#ffd166"))
	shockwave(pos, Color("#ffd166"), 7.0 * scale_f, 0.5)


func confetti(pos: Vector3) -> void:
	_fire("confetti", pos, Color.WHITE)


func shockwave(pos: Vector3, color := Color.WHITE, radius := 6.0, dur := 0.5) -> void:
	for r in _rings:
		if not r[5]:
			var mi: MeshInstance3D = r[0]
			mi.global_position = Vector3(pos.x, 0.08, pos.z) if pos.y < 1.5 else pos
			mi.visible = true
			r[1].albedo_color = color
			r[2] = 0.0
			r[3] = dur
			r[4] = radius
			r[5] = true
			return


## Rayo quebrado entre dos puntos (cinta orientada a la cámara).
func lightning(p0: Vector3, p1: Vector3, color := Color("#35e0ff"), dur := 0.16, jag := 0.6, width := 0.14) -> void:
	var pts: Array = []
	var segs := 10
	for i in segs + 1:
		var k := float(i) / segs
		var off := 0.0 if i == 0 or i == segs else jag
		pts.append(p0.lerp(p1, k) + Vector3(randf_range(-off, off), randf_range(-off, off), randf_range(-off, off)))
	_ribbon(pts, color, dur, width)


## Espiral de viento a lo largo de una dirección (pirueta de Snoopy).
func wind_spiral(from: Vector3, dir: Vector3, length := 9.0, color := Color("#ffffff"), dur := 0.7) -> void:
	var d := dir.normalized()
	var side := d.cross(Vector3.UP)
	if side.length() < 0.1:
		side = Vector3.RIGHT
	side = side.normalized()
	var up := side.cross(d).normalized()
	var pts: Array = []
	var n := 40
	for i in n + 1:
		var k := float(i) / n
		var ang := k * TAU * 2.6
		var rad := 1.1 * (1.0 - k * 0.7)
		pts.append(from + d * (k * length) + (side * cos(ang) + up * sin(ang)) * rad)
	_ribbon(pts, color, dur, 0.12)


func _ribbon(pts: Array, color: Color, dur: float, width: float) -> void:
	var slot: Array = []
	for r in _ribbons:
		if not r[5]:
			slot = r
			break
	if slot.is_empty():
		slot = _ribbons[0]
	var mi: MeshInstance3D = slot[0]
	var im: ImmediateMesh = slot[1]
	var cam := get_viewport().get_camera_3d()
	var cam_pos: Vector3 = cam.global_position if cam else Vector3(0, 30, 30)
	im.clear_surfaces()
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in pts.size():
		var p: Vector3 = pts[i]
		var nxt: Vector3 = pts[mini(i + 1, pts.size() - 1)]
		var prv: Vector3 = pts[maxi(i - 1, 0)]
		var t := (nxt - prv).normalized()
		var s := t.cross((cam_pos - p).normalized()).normalized() * width
		var fade := 1.0 - absf(float(i) / (pts.size() - 1) - 0.5) * 0.8
		im.surface_set_color(Color(color.r, color.g, color.b, fade))
		im.surface_add_vertex(p - s)
		im.surface_set_color(Color(color.r, color.g, color.b, fade))
		im.surface_add_vertex(p + s)
	im.surface_end()
	mi.global_position = Vector3.ZERO
	mi.visible = true
	slot[2].albedo_color = Color(1, 1, 1, 1)
	slot[3] = 0.0
	slot[4] = dur
	slot[5] = true


func _process(delta: float) -> void:
	for r in _rings:
		if not r[5]:
			continue
		r[2] += delta
		var k: float = r[2] / r[3]
		var mi: MeshInstance3D = r[0]
		if k >= 1.0:
			r[5] = false
			mi.visible = false
			continue
		var s: float = r[4] * (0.1 + 0.9 * k)
		mi.scale = Vector3(s, 1, s)
		var c: Color = r[1].albedo_color
		c.a = 0.9 * (1.0 - k)
		r[1].albedo_color = c
	for rb in _ribbons:
		if not rb[5]:
			continue
		rb[3] += delta
		var k2: float = rb[3] / rb[4]
		if k2 >= 1.0:
			rb[5] = false
			rb[0].visible = false
			continue
		rb[2].albedo_color = Color(1, 1, 1, 1.0 - k2 * k2)
