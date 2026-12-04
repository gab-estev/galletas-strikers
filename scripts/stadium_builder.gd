class_name StadiumBuilder
extends Node3D
## Estadio 3D: césped con franjas y líneas (shader, 1 llamada de dibujo), porterías con red animada,
## gradas con miles de espectadores en MultiMesh (animados en GPU), torres de focos, vallas LED,
## vallas perimetrales electrificadas y el entorno (cielo nocturno, luz direccional con sombras).

const GD := preload("res://scripts/game_data.gd")

const GRASS_SHADER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform float half_len = 38.0;
uniform float half_wid = 24.0;
uniform float stripes = 14.0;
uniform float zone_on = 0.0;      // zonas del Asistente de jugada
uniform float zone_x = 36.0;      // x de la portería que ataca el jugador
uniform float zone_r = 20.0;      // corte de distancia (m)
varying vec3 wpos;
void vertex() { wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
	vec2 i = floor(p); vec2 f = fract(p); f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}
float ln(float d, float w) { float aa = fwidth(d) * 1.2; return 1.0 - smoothstep(w - aa, w + aa, abs(d)); }
float box_line(vec2 p, vec2 c, vec2 h, float w) {
	vec2 d = abs(p - c) - h;
	return ln(length(max(d, 0.0)) + min(max(d.x, d.y), 0.0), w);
}
void fragment() {
	vec2 p = wpos.xz;
	float s = mod(floor((p.x + half_len) / (2.0 * half_len / stripes)), 2.0);
	vec3 c = mix(vec3(0.115, 0.36, 0.11), vec3(0.085, 0.29, 0.085), s);
	float n = vnoise(p * 0.35) * 0.55 + vnoise(p * 2.7) * 0.45;
	c *= 0.82 + 0.3 * n + 0.07 * (hash(floor(p * 22.0)) - 0.5);
	vec2 field = vec2(36.0, 22.0);
	float out_f = step(field.x, abs(p.x)) + step(field.y, abs(p.y));
	c *= mix(1.0, 0.82, clamp(out_f, 0.0, 1.0));
	float w = 0.11;
	float m = box_line(p, vec2(0.0), field, w);
	m = max(m, ln(p.x, w) * step(abs(p.y), field.y));
	m = max(m, ln(length(p) - 6.0, w));
	m = max(m, 1.0 - smoothstep(0.28, 0.33, length(p)));
	for (int i = 0; i < 2; i++) {
		float sd = i == 0 ? -1.0 : 1.0;
		m = max(m, box_line(p, vec2(sd * 30.0, 0.0), vec2(6.0, 13.0), w));
		m = max(m, box_line(p, vec2(sd * 33.5, 0.0), vec2(2.5, 7.0), w));
		m = max(m, 1.0 - smoothstep(0.24, 0.29, length(p - vec2(sd * 27.5, 0.0))));
		m = max(m, ln(length(p - vec2(sd * 27.5, 0.0)) - 6.0, w) * step(sd * p.x, 24.0));
	}
	if (zone_on > 0.5) {
		float inside_field = step(abs(p.x), field.x) * step(abs(p.y), field.y);
		float dz = length(p - vec2(zone_x, 0.0)) - zone_r;
		float shoot = step(dz, 0.0) * inside_field;
		c = mix(c, vec3(0.25, 0.95, 0.45), 0.22 * shoot);
		float ring = ln(dz, 0.16) * inside_field * step(0.0, sign(zone_x) * (p.x - 0.0));
		c = mix(c, vec3(0.45, 1.0, 0.3), ring * 0.8);
	}
	ALBEDO = mix(c, vec3(0.92), m * 0.92);
	ROUGHNESS = 0.95;
}
"""

const NET_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
uniform vec2 size = vec2(11.0, 3.6);
uniform float cell = 0.3;
uniform float ripple = 0.0;
uniform float t = 0.0;
void vertex() {
	float w = sin(VERTEX.x * 1.9 + t * 17.0) * sin(VERTEX.y * 2.3 + t * 13.0);
	VERTEX += NORMAL * ripple * 0.55 * w;
}
void fragment() {
	vec2 g = UV * size / cell;
	vec2 f = abs(fract(g) - 0.5);
	vec2 fw = fwidth(g);
	float lw = 0.07;
	float m = max(1.0 - smoothstep(0.5 - lw - fw.x, 0.5 - lw, f.x), 0.0);
	m = max(1.0 - smoothstep(0.5 - lw - fw.y, 0.5 - lw, f.y), 0.0) * m;
	float a = 1.0 - m;
	if (a < 0.35) discard;
	ALBEDO = vec3(0.93, 0.95, 1.0);
	ROUGHNESS = 0.8;
}
"""

const ENERGY_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform float length_m = 10.0;
uniform float flash = 0.0;
uniform float seed = 0.0;
uniform vec3 tint : source_color = vec3(0.2, 0.88, 1.0);
void fragment() {
	float x = UV.x * length_m + seed * 7.0;
	float y = UV.y;
	float a = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		float c = 0.2 + 0.3 * fi + 0.07 * sin(x * 1.3 + TIME * (3.0 + fi) + fi * 2.0) + 0.03 * sin(x * 5.1 - TIME * 9.0 + fi);
		float d = abs(y - c);
		a = max(a, exp(-pow(d / 0.02, 2.0)) + 0.35 * exp(-pow(d / 0.08, 2.0)));
	}
	float flick = 0.75 + 0.25 * sin(TIME * 40.0 + x * 3.0);
	vec3 col = mix(tint, vec3(1.0), clamp(a * a * 0.6 + flash * 0.6, 0.0, 1.0));
	ALBEDO = col * a * flick * (0.75 + flash * 1.4) + tint * (0.035 + 0.15 * flash);
}
"""

const CROWD_SHADER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform float excitement = 0.0;
uniform vec3 skins[5];
varying vec3 shirt;
varying vec3 skin;
varying float head;
void vertex() {
	float ph = fract(INSTANCE_CUSTOM.a) * 6.2831;
	int si = clamp(int(floor(INSTANCE_CUSTOM.a)), 0, 4);
	shirt = INSTANCE_CUSTOM.rgb;
	skin = skins[si];
	head = COLOR.g;
	VERTEX.y += abs(sin(TIME * (2.4 + 3.2 * excitement) + ph)) * (0.04 + 0.34 * excitement);
	VERTEX.x += COLOR.b * sin(TIME * 9.0 + ph) * 0.25 * excitement;
}
void fragment() { ALBEDO = mix(shirt, skin, head); ROUGHNESS = 0.9; }
"""

const SKY_SHADER := """
shader_type sky;
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void sky() {
	float h = clamp(EYEDIR.y, -1.0, 1.0);
	vec3 top = vec3(0.004, 0.006, 0.03);
	vec3 hor = vec3(0.05, 0.035, 0.16);
	vec3 c = mix(hor, top, smoothstep(0.0, 0.6, h));
	vec2 uv = vec2(atan(EYEDIR.x, EYEDIR.z), asin(h)) * 120.0;
	float st = step(0.996, hash(floor(uv))) * smoothstep(0.05, 0.4, h);
	c += vec3(st) * 0.8;
	c = mix(c, vec3(0.02, 0.02, 0.05), smoothstep(0.0, -0.2, h));
	COLOR = c;
}
"""

var fx: FX
var excitement := 0.0
var _grass_mat: ShaderMaterial
var _fence_mats: Array = []
var _fence_flash := 0.0
var _segments: Array = []
var _crowd_mat: ShaderMaterial
var _nets := {-1: [], 1: []}
var _net_ripple := {-1: 0.0, 1: 0.0}
var _t := 0.0
var _rng := RandomNumberGenerator.new()


func setup(fx_node: FX) -> void:
	fx = fx_node
	_rng.seed = 7
	_build_environment()
	_build_ground()
	for sd in [-1, 1]:
		_build_goal(sd)
	_build_fence()
	_build_stands()
	_build_floodlights()
	_build_flags()


# ------------------------------------------------------------------------------- entorno y luz
func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = SKY_SHADER
	sm.shader = sh
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("#8d97cf")
	env.ambient_light_energy = 0.55
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.05
	env.glow_enabled = true
	env.glow_intensity = 0.6
	env.glow_bloom = 0.05
	env.fog_enabled = true
	env.fog_light_color = Color("#1a1f4a")
	env.fog_density = 0.0035
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color("#fff0d8")
	sun.light_energy = 1.25
	sun.rotation_degrees = Vector3(-58, 35, 0)
	sun.shadow_enabled = bool(GameData.q("shadows"))
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 110.0
	sun.shadow_blur = 1.2
	add_child(sun)


# ------------------------------------------------------------------------------- césped
func _build_ground() -> void:
	var pm := PlaneMesh.new()
	pm.size = Vector2(GD.BOUND_X * 2.0, GD.BOUND_Z * 2.0)
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = GRASS_SHADER
	mat.shader = sh
	var mi := MeshKit.mesh_instance(self, pm, Vector3.ZERO, false)
	mi.material_override = mat
	_grass_mat = mat
	var outer := PlaneMesh.new()
	outer.size = Vector2(GD.BOUND_X * 2.0 + 120.0, GD.BOUND_Z * 2.0 + 110.0)
	var om := StandardMaterial3D.new()
	om.albedo_color = Color("#16301a")
	om.roughness = 1.0
	var omi := MeshKit.mesh_instance(self, outer, Vector3(0, -0.04, 0), false)
	omi.material_override = om


# ------------------------------------------------------------------------------- porterías
func _build_goal(side: int) -> void:
	var root := Node3D.new()
	root.position = Vector3(side * GD.HALF_L, 0, 0)
	add_child(root)
	var hw := GD.GOAL_HALF
	var h := GD.GOAL_HEIGHT
	var dp := GD.GOAL_DEPTH
	var b := MeshKit.builder()
	var white := Color("#f4f6ff")
	var grey := Color("#c9d1e8")
	for z in [-hw, hw]:
		b.cylinder(MeshKit.xf(Vector3(0, 0, z)), 0.12, 0.12, h, white, "metal", 10)
		b.cylinder(MeshKit.xf(Vector3(side * dp, 0, z)), 0.08, 0.08, h * 0.8, grey, "metal", 8)
		b.cylinder(MeshKit.xf(Vector3(0, h, z), Vector3(0, 0, -90 * side)), 0.07, 0.07, dp, grey, "metal", 8)
		b.cylinder(MeshKit.xf(Vector3(0, 0.02, z), Vector3(0, 0, -90 * side)), 0.05, 0.05, dp, grey, "metal", 6)
	b.cylinder(MeshKit.xf(Vector3(0, h, -hw), Vector3(90, 0, 0)), 0.12, 0.12, 2 * hw, white, "metal", 10)
	b.box(MeshKit.xf(Vector3(0, h + 0.15, 0)), Vector3(0.1, 0.06, 2 * hw), Color("#ffd166"), "glow")
	MeshKit.mesh_instance(root, b.commit())
	var sh := Shader.new()
	sh.code = NET_SHADER
	# fondo, laterales y techo de la red
	var specs := [
		[Vector2(2 * hw, h), Vector3(side * dp, h / 2, 0), Vector3(0, 90, 0)],
		[Vector2(dp, h), Vector3(side * dp / 2, h / 2, -hw), Vector3.ZERO],
		[Vector2(dp, h), Vector3(side * dp / 2, h / 2, hw), Vector3.ZERO],
		[Vector2(dp, 2 * hw), Vector3(side * dp / 2, h, 0), Vector3(-90, 0, 0)],
	]
	for s in specs:
		var q := QuadMesh.new()
		q.size = s[0]
		q.subdivide_width = 10
		q.subdivide_depth = 6
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("size", s[0])
		var mi := MeshKit.mesh_instance(root, q, s[1], true)
		mi.rotation_degrees = s[2]
		mi.material_override = m
		_nets[side].append(m)


## Pinta en la cancha la zona donde el Asistente sugiere tirar (círculo de radio `radius` alrededor de la portería).
func set_shot_zone(on: bool, goal_x: float, radius: float) -> void:
	if _grass_mat:
		_grass_mat.set_shader_parameter("zone_on", 1.0 if on else 0.0)
		_grass_mat.set_shader_parameter("zone_x", goal_x)
		_grass_mat.set_shader_parameter("zone_r", radius)


func goal_scored(side: int) -> void:
	_net_ripple[side] = 1.0
	excitement = 1.0
	if fx:
		fx.confetti(Vector3(0, 9, -6))
		fx.confetti(Vector3(side * 26, 9, -10))


# ------------------------------------------------------------------------------- valla eléctrica
func _build_fence() -> void:
	var bx := GD.BOUND_X
	var bz := GD.BOUND_Z
	var H := GD.FENCE_HEIGHT
	var gap := GD.FENCE_GOAL_GAP
	_segments = [[-bx, -bz, bx, -bz], [-bx, bz, bx, bz]]
	for sx in [-1, 1]:
		_segments.append([sx * bx, -bz, sx * bx, -gap])
		_segments.append([sx * bx, gap, sx * bx, bz])
	var sh := Shader.new()
	sh.code = ENERGY_SHADER
	var b := MeshKit.builder()
	var struct_c := Color("#2b3150")
	var glow_c := Color("#35e0ff")
	var i := 0
	for s in _segments:
		var p0 := Vector3(s[0], 0, s[1])
		var p1 := Vector3(s[2], 0, s[3])
		var L := p0.distance_to(p1)
		var mid := (p0 + p1) * 0.5
		var along_x: bool = abs(s[3] - s[1]) < 1e-4
		var q := QuadMesh.new()
		q.size = Vector2(L, H * 0.8)
		var m := ShaderMaterial.new()
		m.shader = sh
		m.set_shader_parameter("length_m", L)
		m.set_shader_parameter("seed", float(i))
		var mi := MeshKit.mesh_instance(self, q, Vector3(mid.x, H * 0.45, mid.z), false)
		mi.rotation_degrees.y = 0.0 if along_x else 90.0
		mi.material_override = m
		_fence_mats.append(m)
		var rail_size := Vector3(L, 0.14, 0.14) if along_x else Vector3(0.14, 0.14, L)
		b.box(MeshKit.xf(Vector3(mid.x, 0.3, mid.z)), rail_size, struct_c, "metal")
		b.box(MeshKit.xf(Vector3(mid.x, H * 0.86, mid.z)), rail_size, glow_c, "glow")
		var n := int(L / 5.0) + 1
		for k in n + 1:
			var pp := p0.lerp(p1, float(k) / n)
			b.box(MeshKit.xf(Vector3(pp.x, (H + 0.5) / 2, pp.z)), Vector3(0.3, H + 0.5, 0.3), struct_c, "metal")
			b.box(MeshKit.xf(Vector3(pp.x, H + 0.55, pp.z)), Vector3(0.42, 0.22, 0.42), glow_c, "glow")
		i += 1
	MeshKit.mesh_instance(self, b.commit())


## Si (x, z) toca la valla devuelve {"normal": hacia dentro, "point": punto de contacto}; si no, {}.
func fence_contact(x: float, z: float, radius := 0.5) -> Dictionary:
	var bx := GD.BOUND_X
	var bz := GD.BOUND_Z
	if z > bz - radius:
		return {"normal": Vector3(0, 0, -1), "point": Vector3(x, 1.0, bz)}
	if z < -bz + radius:
		return {"normal": Vector3(0, 0, 1), "point": Vector3(x, 1.0, -bz)}
	if abs(x) > bx - radius and abs(z) >= GD.FENCE_GOAL_GAP:
		var sx := signf(x)
		return {"normal": Vector3(-sx, 0, 0), "point": Vector3(sx * bx, 1.0, z)}
	return {}


## Descarga visual (chispas, rayo y destello de la valla).
func zap(point: Vector3, normal: Vector3) -> void:
	_fence_flash = 1.0
	if fx:
		fx.sparks(point, normal, Color("#35e0ff"))
		fx.lightning(point + Vector3.UP * 1.4, point + normal * 2.0 + Vector3.DOWN * 0.6, Color("#9ff3ff"))


# ------------------------------------------------------------------------------- gradas y público
func _build_stands() -> void:
	var density: float = GameData.q("crowd")
	var palette: Array = []
	for t in GD.TEAMS:
		palette.append(t["colors"]["primary"])
		palette.append(t["colors"]["secondary"])
	palette += ["#ffd166", "#ffffff", "#2ec4b6", "#ff7b00"]
	var skins := ["#f1c9a5", "#d9a47a", "#b97a57", "#8a5a3c", "#5c3a28"]
	var bx := GD.BOUND_X
	var bz := GD.BOUND_Z
	# (eje, signo, longitud, filas, distancia inicial)
	var layouts := [["z", 1, 2 * bx + 16, 9, bz + 4.0], ["z", -1, 2 * bx + 16, 9, bz + 4.0],
		["x", 1, 2 * bz + 6, 6, bx + 4.0], ["x", -1, 2 * bz + 6, 6, bx + 4.0]]
	var step_h := 0.95
	var step_d := 1.45
	var steps := MeshKit.builder()
	var ads := MeshKit.builder()
	var people: Array = []          # [pos, shirt, skin_idx]
	for lay in layouts:
		var axis: String = lay[0]
		var sg: int = lay[1]
		var length: float = lay[2]
		var rows: int = lay[3]
		var d0: float = lay[4]
		for k in rows:
			var dist := d0 + k * step_d + step_d / 2
			var h := (k + 1) * step_h
			var col := Color("#2b2f4a") if k % 2 == 0 else Color("#343a5c")
			var size := Vector3(length, h, step_d) if axis == "z" else Vector3(step_d, h, length)
			var cpos := Vector3(0, h / 2, sg * dist) if axis == "z" else Vector3(sg * dist, h / 2, 0)
			steps.box(MeshKit.xf(cpos), size, col, "matte")
			var spacing := 0.8 / density
			var n := int(length / spacing)
			for i in n:
				if _rng.randf() < 0.06:
					continue
				var s := -length / 2 + spacing * (i + 0.5) + _rng.randf_range(-0.08, 0.08)
				var shirt: String = palette[(i / 9 * 5 + k * 3) % palette.size()] if _rng.randf() < 0.72 else palette[_rng.randi() % palette.size()]
				var pos := Vector3(s, h, sg * dist) if axis == "z" else Vector3(sg * dist, h, s)
				var yaw := 0.0
				if axis == "z":
					yaw = 180.0 if sg > 0 else 0.0
				else:
					yaw = -90.0 if sg > 0 else 90.0
				people.append([pos, shirt, _rng.randi() % skins.size(), yaw])
		var back := d0 + rows * step_d + 1.0
		var wall_size := Vector3(length, 14, 1.0) if axis == "z" else Vector3(1.0, 14, length)
		steps.box(MeshKit.xf(Vector3(0, 7, sg * back) if axis == "z" else Vector3(sg * back, 7, 0)), wall_size, Color("#171a30"), "matte")
		var nads := int(length / 6.0)
		for i in nads:
			var s2 := -length / 2 + 3 + i * 6
			var c := Color.html(GD.TEAMS[i % 4]["colors"]["primary" if i % 2 else "accent"])
			if axis == "z":
				ads.box(MeshKit.xf(Vector3(s2, 0.65, sg * (d0 - 1.1))), Vector3(5.6, 1.1, 0.2), c, "glow")
			else:
				ads.box(MeshKit.xf(Vector3(sg * (d0 - 1.1), 0.65, s2)), Vector3(0.2, 1.1, 5.6), c, "glow")
	MeshKit.mesh_instance(self, steps.commit())
	MeshKit.mesh_instance(self, ads.commit(), Vector3.ZERO, false)
	# malla de un espectador: cuerpo (G=0), cabeza (G=1), brazos (B=1, se agitan con la emoción)
	var pb := MeshKit.builder()
	pb.box(MeshKit.xf(Vector3(0, 0.45, 0)), Vector3(0.66, 0.9, 0.48), Color(1, 0, 0), "matte")
	pb.box(MeshKit.xf(Vector3(0, 1.12, 0)), Vector3(0.42, 0.42, 0.42), Color(0, 1, 0), "matte")
	pb.box(MeshKit.xf(Vector3(-0.42, 1.05, 0), Vector3(0, 0, -15)), Vector3(0.16, 0.55, 0.16), Color(0, 0, 1), "matte")
	pb.box(MeshKit.xf(Vector3(0.42, 1.05, 0), Vector3(0, 0, 15)), Vector3(0.16, 0.55, 0.16), Color(0, 0, 1), "matte")
	var pmesh := pb.commit()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = pmesh
	mm.instance_count = people.size()
	for i in people.size():
		var e: Array = people[i]
		var t := Transform3D(Basis.from_euler(Vector3(0, deg_to_rad(e[3]), 0)), e[0])
		mm.set_instance_transform(i, t)
		var sc := Color.html(e[1]).srgb_to_linear()
		mm.set_instance_custom_data(i, Color(sc.r, sc.g, sc.b, float(e[2]) + _rng.randf() * 0.98))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_crowd_mat = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = CROWD_SHADER
	_crowd_mat.shader = sh
	var sk := PackedVector3Array()
	for s3 in skins:
		var lc := Color.html(s3).srgb_to_linear()
		sk.append(Vector3(lc.r, lc.g, lc.b))
	_crowd_mat.set_shader_parameter("skins", sk)
	mmi.material_override = _crowd_mat
	add_child(mmi)
	spectators = people.size()


var spectators := 0


# ------------------------------------------------------------------------------- focos
func _build_floodlights() -> void:
	var bx := GD.BOUND_X + 13
	var bz := GD.BOUND_Z + 15
	var b := MeshKit.builder()
	var lamps := MeshKit.builder()
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			var base := Vector3(sx * bx, 0, sz * bz)
			b.cylinder(MeshKit.xf(base), 0.6, 0.38, 27.0, Color("#3a4060"), "metal", 10)
			var yaw := rad_to_deg(atan2(-base.x, -base.z))
			var head := Transform3D(Basis.from_euler(Vector3(deg_to_rad(18), deg_to_rad(yaw), 0)), Vector3(base.x, 27.5, base.z))
			b.box(head * MeshKit.xf(Vector3(0, 0, -0.25)), Vector3(7.2, 3.4, 0.35), Color("#1b1f36"), "metal")
			for x in [-2.4, -1.2, 0.0, 1.2, 2.4]:
				for y in [-0.85, 0.0, 0.85]:
					lamps.box(head * MeshKit.xf(Vector3(x, y, 0.0)), Vector3(0.95, 0.7, 0.2), Color("#fff6d8"), "glow")
			var halo := MeshKit.quad_instance(self, Vector2(18, 18), MeshKit.halo_material(Color(1.0, 0.94, 0.78, 0.5)), head.origin + head.basis.z * 0.6)
			halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if GameData.q("omni"):
				var o := OmniLight3D.new()
				o.position = Vector3(base.x * 0.45, 22, base.z * 0.45)
				o.omni_range = 60.0
				o.light_energy = 0.55
				o.light_color = Color("#ffe9c4")
				add_child(o)
	MeshKit.mesh_instance(self, b.commit())
	MeshKit.mesh_instance(self, lamps.commit(), Vector3.ZERO, false)


func _build_flags() -> void:
	var b := MeshKit.builder()
	for sx in [-1, 1]:
		for sz in [-1, 1]:
			var p := Vector3(sx * GD.HALF_L, 0, sz * GD.HALF_W)
			b.cylinder(MeshKit.xf(p), 0.04, 0.04, 1.7, Color.WHITE, "plastic", 8)
			b.box(MeshKit.xf(Vector3(p.x - sx * 0.2, 1.55, p.z)), Vector3(0.38, 0.26, 0.03), Color("#ffd166"), "cloth")
	MeshKit.mesh_instance(self, b.commit())


# ------------------------------------------------------------------------------- animación
func _process(delta: float) -> void:
	_t += delta
	_fence_flash = maxf(0.0, _fence_flash - delta * 2.5)
	for m in _fence_mats:
		m.set_shader_parameter("flash", _fence_flash)
	for sd in [-1, 1]:
		var r: float = _net_ripple[sd]
		if r > 0.0:
			r = maxf(0.0, r - delta * 0.9)
			_net_ripple[sd] = r
			for m in _nets[sd]:
				m.set_shader_parameter("ripple", r)
				m.set_shader_parameter("t", _t)
	if _crowd_mat:
		_crowd_mat.set_shader_parameter("excitement", excitement)
	excitement = maxf(0.0, excitement - delta * 0.22)
	if fx and randf() < delta * 2.5 and not _segments.is_empty():
		var s: Array = _segments[randi() % _segments.size()]
		var k := randf()
		var p := Vector3(lerpf(s[0], s[2], k), randf_range(0.4, GD.FENCE_HEIGHT), lerpf(s[1], s[3], k))
		fx.sparks(p, Vector3.UP, Color("#35e0ff"))
