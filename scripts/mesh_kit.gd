class_name MeshKit
extends RefCounted
## Utilidades de geometría procedural: combina muchas primitivas (cajas, esferas, cilindros, anillos)
## en UNA ArrayMesh con colores por vértice (SurfaceTool), con una superficie por tipo de material.
## Así un jugador entero son ~15 llamadas de dibujo y el estadio apenas unas decenas: clave para 60 FPS
## en gráficas integradas.

## tipo -> [rugosidad, metálico, rim]
const KINDS := {
	"cloth": [0.88, 0.0, 0.25], "skin": [0.62, 0.0, 0.3], "plastic": [0.32, 0.0, 0.15],
	"metal": [0.28, 0.75, 0.1], "glass": [0.06, 0.1, 0.25], "matte": [0.95, 0.0, 0.0],
}

static var _mats: Dictionary = {}
static var _tex: Dictionary = {}


## Material compartido de un tipo. "glow" = sin iluminación (luces, LED); "add" = aditivo translúcido.
static func material(kind: String) -> Material:
	if _mats.has(kind):
		return _mats[kind]
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	if kind == "glow":
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	elif kind == "add":
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.no_depth_test = false
	elif kind == "alpha":
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.roughness = 0.1
	else:
		var k: Array = KINDS.get(kind, KINDS["plastic"])
		m.roughness = k[0]
		m.metallic = k[1]
		if k[2] > 0.0:
			m.rim_enabled = true
			m.rim = k[2]
			m.rim_tint = 0.6
	_mats[kind] = m
	return m


## Textura de brillo radial (partículas, halos, sombras de contacto).
static func glow_texture() -> Texture2D:
	if _tex.has("glow"):
		return _tex["glow"]
	var size := 64
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	for y in size:
		for x in size:
			var d := Vector2(x - size * 0.5 + 0.5, y - size * 0.5 + 0.5).length() / (size * 0.5)
			var a := pow(clampf(1.0 - d, 0.0, 1.0), 2.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	var t := ImageTexture.create_from_image(img)
	_tex["glow"] = t
	return t


## Material de halo (billboard aditivo con textura radial).
static func halo_material(color: Color, billboard := true) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.albedo_texture = glow_texture()
	m.albedo_color = color
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return m


## Sombra de contacto (mancha oscura bajo personajes y balón; funciona también sin sombras reales).
static func blob_material() -> StandardMaterial3D:
	if _mats.has("_blob"):
		return _mats["_blob"]
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = glow_texture()
	m.albedo_color = Color(0, 0, 0, 0.5)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats["_blob"] = m
	return m


static func mesh_instance(parent: Node, mesh: Mesh, pos := Vector3.ZERO, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func quad_instance(parent: Node, size: Vector2, mat: Material, pos := Vector3.ZERO, flat := false) -> MeshInstance3D:
	var q := QuadMesh.new()
	q.size = size
	if flat:
		q.orientation = PlaneMesh.FACE_Y
	var mi := mesh_instance(parent, q, pos, false)
	mi.material_override = mat
	return mi


## Constructor de mallas combinadas.
class Builder:
	var tools := {}
	var order: Array = []

	func _st(kind: String) -> SurfaceTool:
		if not tools.has(kind):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			tools[kind] = st
			order.append(kind)
		return tools[kind]

	## Triángulo con orientación automática: la cara frontal siempre mira hacia donde apuntan las normales.
	func tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, na: Vector3, nb: Vector3, nc: Vector3, col: Color) -> void:
		var fn := (b - a).cross(c - a)
		if fn.dot(na + nb + nc) > 0.0:          # Godot: cara frontal en sentido horario
			var t := b
			b = c
			c = t
			var tn := nb
			nb = nc
			nc = tn
		st.set_color(col)
		st.set_normal(na)
		st.add_vertex(a)
		st.set_normal(nb)
		st.add_vertex(b)
		st.set_normal(nc)
		st.add_vertex(c)

	func quad(st: SurfaceTool, p: Array, n: Array, col: Color) -> void:
		tri(st, p[0], p[1], p[2], n[0], n[1], n[2], col)
		tri(st, p[0], p[2], p[3], n[0], n[2], n[3], col)

	func box(xf: Transform3D, size: Vector3, col: Color, kind := "plastic") -> void:
		var st := _st(kind)
		var h := size * 0.5
		var faces := [[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.BACK, Vector3.UP],
			[Vector3.UP, Vector3.BACK, Vector3.RIGHT], [Vector3.DOWN, Vector3.RIGHT, Vector3.BACK],
			[Vector3.BACK, Vector3.RIGHT, Vector3.UP], [Vector3.FORWARD, Vector3.UP, Vector3.RIGHT]]
		for f in faces:
			var n: Vector3 = f[0]
			var u: Vector3 = f[1]
			var v: Vector3 = f[2]
			var c := n * h
			var uu := u * h
			var vv := v * h
			var pts := [xf * (c - uu - vv), xf * (c + uu - vv), xf * (c + uu + vv), xf * (c - uu + vv)]
			var wn := (xf.basis * n).normalized()
			quad(st, pts, [wn, wn, wn, wn], col)

	func sphere(xf: Transform3D, radii: Vector3, col: Color, kind := "plastic", seg := 12, rings := 8) -> void:
		var st := _st(kind)
		var grid: Array = []
		var norms: Array = []
		for i in rings + 1:
			var th := PI * i / rings
			var row: Array = []
			var nrow: Array = []
			for j in seg + 1:
				var ph := TAU * j / seg
				var unit := Vector3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
				row.append(xf * (unit * radii))
				var nl := Vector3(unit.x / maxf(radii.x, 1e-4), unit.y / maxf(radii.y, 1e-4), unit.z / maxf(radii.z, 1e-4))
				nrow.append((xf.basis * nl).normalized())
			grid.append(row)
			norms.append(nrow)
		for i in rings:
			for j in seg:
				var p := [grid[i][j], grid[i][j + 1], grid[i + 1][j + 1], grid[i + 1][j]]
				var n := [norms[i][j], norms[i][j + 1], norms[i + 1][j + 1], norms[i + 1][j]]
				if i == 0:
					tri(st, p[0], p[2], p[3], n[0], n[2], n[3], col)
				elif i == rings - 1:
					tri(st, p[0], p[1], p[2], n[0], n[1], n[2], col)
				else:
					quad(st, p, n, col)

	## Cilindro/cono truncado de y=0 a y=h (o hacia abajo con down=true, ideal para extremidades).
	func cylinder(xf: Transform3D, r0: float, r1: float, h: float, col: Color, kind := "plastic", seg := 12,
			caps := true, down := false) -> void:
		var st := _st(kind)
		var s := -1.0 if down else 1.0
		var slope := (r0 - r1) / maxf(h, 1e-5)
		var bot: Array = []
		var top: Array = []
		var nrm: Array = []
		for j in seg + 1:
			var a := TAU * j / seg
			var ca := cos(a)
			var sa := sin(a)
			bot.append(xf * Vector3(r0 * ca, 0, r0 * sa))
			top.append(xf * Vector3(r1 * ca, s * h, r1 * sa))
			nrm.append((xf.basis * Vector3(ca, slope * s, sa)).normalized())
		for j in seg:
			quad(st, [bot[j], bot[j + 1], top[j + 1], top[j]], [nrm[j], nrm[j + 1], nrm[j + 1], nrm[j]], col)
		if caps:
			var nb := (xf.basis * Vector3(0, -s, 0)).normalized()
			var cb := xf * Vector3.ZERO
			for j in seg:
				tri(st, cb, bot[j], bot[j + 1], nb, nb, nb, col)
			if r1 > 1e-3:
				var nt := (xf.basis * Vector3(0, s, 0)).normalized()
				var ct := xf * Vector3(0, s * h, 0)
				for j in seg:
					tri(st, ct, top[j], top[j + 1], nt, nt, nt, col)

	## Anillo plano mirando hacia arriba (líneas del campo, círculo central).
	func ring_flat(xf: Transform3D, r_in: float, r_out: float, col: Color, kind := "matte", seg := 48) -> void:
		var st := _st(kind)
		var n := (xf.basis * Vector3.UP).normalized()
		for j in seg:
			var a0 := TAU * j / seg
			var a1 := TAU * (j + 1) / seg
			var p := [xf * Vector3(r_in * cos(a0), 0, r_in * sin(a0)), xf * Vector3(r_out * cos(a0), 0, r_out * sin(a0)),
				xf * Vector3(r_out * cos(a1), 0, r_out * sin(a1)), xf * Vector3(r_in * cos(a1), 0, r_in * sin(a1))]
			quad(st, p, [n, n, n, n], col)

	func commit() -> ArrayMesh:
		var mesh := ArrayMesh.new()
		for kind in order:
			var st: SurfaceTool = tools[kind]
			st.commit(mesh)
			mesh.surface_set_material(mesh.get_surface_count() - 1, MeshKit.material(kind))
		return mesh


static func builder() -> Builder:
	return Builder.new()


## Atajo: transformación con posición, rotación en grados y escala.
static func xf(pos := Vector3.ZERO, rot_deg := Vector3.ZERO, scl := Vector3.ONE) -> Transform3D:
	var b := Basis.from_euler(Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z)))
	return Transform3D(b * Basis.from_scale(scl), pos)


static func flat_ring(r_in: float, r_out: float, kind := "glow", seg := 48, col := Color.WHITE) -> ArrayMesh:
	var b := Builder.new()
	b.ring_flat(Transform3D.IDENTITY, r_in, r_out, col, kind, seg)
	return b.commit()


## Flecha plana sobre el suelo apuntando hacia +Z (puntería).
static func arrow_mesh() -> ArrayMesh:
	var b := Builder.new()
	var st := b._st("glow")
	var n := Vector3.UP
	var w := 0.13
	var hw := 0.38
	var L := 1.5
	var col := Color.WHITE
	b.quad(st, [Vector3(-w, 0, 0), Vector3(w, 0, 0), Vector3(w, 0, L), Vector3(-w, 0, L)], [n, n, n, n], col)
	b.tri(st, Vector3(-hw, 0, L), Vector3(hw, 0, L), Vector3(0, 0, L + 0.75), n, n, n, col)
	return b.commit()
