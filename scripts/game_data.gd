extends Node
## Autoload «GameData»: equipos, equipamiento, estadísticas, reglas, niveles de IA y estado de la sesión
## (equipo elegido, piezas, rival, dificultad y copa de 4 equipos).
##
## Ejes del mundo: X = largo del campo (el equipo humano ataca hacia +X), Z = ancho, Y = altura.
## Un personaje con rotation.y = 0 mira hacia +Z (forward = Vector3(sin θ, 0, cos θ)).

# ---------------------------------------------------------------------------- campo
const FIELD_LENGTH := 72.0
const FIELD_WIDTH := 44.0
const HALF_L := 36.0
const HALF_W := 22.0
const PITCH_MARGIN := 2.0
const BOUND_X := 38.0                 # cara interior de la valla de fondo
const BOUND_Z := 24.0                 # cara interior de la valla lateral
const FENCE_HEIGHT := 2.7
const FENCE_GOAL_GAP := 7.5           # semihueco de la valla de fondo donde está la portería
const GOAL_WIDTH := 11.0
const GOAL_HALF := 5.5
const GOAL_HEIGHT := 3.6
const GOAL_DEPTH := 3.4
const PENALTY_AREA := Vector2(12.0, 26.0)
const GOAL_AREA := Vector2(5.0, 14.0)
const CENTER_CIRCLE_R := 6.0

# ---------------------------------------------------------------------------- partido
const MATCH_DURATION := 180.0
const KICKOFF_COUNTDOWN := 3.0
const GOAL_CELEBRATION_TIME := 3.6
const CUP_POINTS := {"win": 3, "draw": 1, "loss": 0}

# ---------------------------------------------------------------------------- física arcade
const PLAYER_RADIUS := 0.6
const BALL_RADIUS := 0.45
const GRAVITY := -24.0
const BALL_BOUNCE := 0.62
const BALL_ROLL_FRICTION := 0.55
const BALL_AIR_DRAG := 0.08
const BALL_MAX_SPEED := 62.0
const BASE_RUN_SPEED := 8.2
const SPRINT_COST := 38.0
const STAMINA_MAX := 100.0
const STAMINA_REGEN := 22.0
const STAMINA_REGEN_DELAY := 0.7
const BALL_CONTROL_RADIUS := 1.35
const CHARGE_TIME_MAX := 1.05
const SHOT_POWER_MIN := 22.0
const SHOT_POWER_MAX := 52.0
const PASS_SPEED := 26.0
const LOB_SPEED := 20.0
const LOB_UP := 11.0

# Disparo potenciado: soltar Círculo con la carga dentro del punto dulce
const SWEET_SPOT := Vector2(0.78, 0.95)
const SWEET_POWER_MULT := 1.18
const DANGER_ZONE_X := 12.0           # último tercio: x·lado > 12 …
const DANGER_ZONE_DIST := 32.0        # … y a menos de 32 m de la portería rival

# Esquiva y placajes
const DODGE_DURATION := 0.38
const DODGE_COOLDOWN := 1.1
const DODGE_SPEED := 17.0
const PERFECT_DODGE_WINDOW := 0.22
const PERFECT_DODGE_BOOST := 1.6
const PERFECT_DODGE_BOOST_TIME := 1.2
const TACKLE_QUICK_RANGE := 1.9
const TACKLE_QUICK_STUN := 0.9
const TACKLE_STRONG_CHARGE := 0.9
const TACKLE_STRONG_RANGE := 2.6
const TACKLE_STRONG_LAUNCH := Vector2(9.0, 12.0)     # (horizontal, vertical)
const TACKLE_STRONG_STUN := 2.0

# Valla electrificada
const FENCE_STUN_TIME := 2.0
const FENCE_KNOCKBACK := 9.0

# ---------------------------------------------------------------------------- objetos, orbe e Hyper Strike
const ITEM_BOXES_ON_FIELD := 3
const ITEM_BOX_RESPAWN := 18.0
const ITEM_DEFS := {
	"bomba": {"nombre": "Bomba", "color": "#ff7b00", "radio": 4.5, "fuse": 2.2, "stun": 1.6, "launch": 10.0},
	"misil": {"nombre": "Misil", "color": "#ff3b3b", "speed": 21.0, "turn": 3.2, "stun": 1.8, "life": 5.0},
	"turbo": {"nombre": "Turbo", "color": "#ffd60a", "mult": 1.7, "duracion": 4.0},
	"escudo": {"nombre": "Escudo", "color": "#35e0ff", "duracion": 6.0},
	"trampa": {"nombre": "Trampa", "color": "#7bd389", "radio": 1.8, "stun": 2.0, "vida": 25.0},
}
const ITEM_IDS := ["bomba", "misil", "turbo", "escudo", "trampa"]

const ORB_FIRST_SPAWN := Vector2(20.0, 35.0)
const ORB_RESPAWN := Vector2(30.0, 45.0)
const HYPER_DURATION := 15.0
const HYPER_GOALS := 2
const HYPER_SLOWMO := 0.28             # Engine.time_scale durante el medidor
const HYPER_MIN_ADVANCE := 4.0
const HYPER_HOLD_TIME := 0.35
const HYPER_MAX_DISTANCE := 36.0
const HYPER_SHOT_SPEED := 58.0
const SYNC_METER_SPEED := 1.7          # ciclos de ida y vuelta por segundo real (x0.5)
const SYNC_GREEN_ZONES := [Vector2(0.18, 0.30), Vector2(0.66, 0.78)]
const SYNC_TIME_LIMIT := 2.5
const HYPER_DUEL_TIME := 2.4
const HYPER_DUEL_PRESSES := 14

# ---------------------------------------------------------------------------- cámara
const CAMERA_OFFSET := Vector3(0.0, 19.5, 24.0)   # la cámara está en el lado +Z mirando a -Z
const CAMERA_FOV := 48.0
const CAMERA_FOLLOW_X := 0.65
const CAMERA_SMOOTH := 3.2
const CAMERA_ZOOM_NEAR_GOAL := 0.78
const CAMERA_SHAKE_DECAY := 3.0

# ---------------------------------------------------------------------------- IA
const AI_THINK_INTERVAL := 0.10
const AI_LEVELS := {
	"Novato": {"reaccion": 0.55, "velocidad": 0.86, "punteria": 0.55, "placaje": 0.30, "uso_objeto": 2.2, "orbe": 0.30, "error": 0.25},
	"Profesional": {"reaccion": 0.30, "velocidad": 0.96, "punteria": 0.78, "placaje": 0.60, "uso_objeto": 1.0, "orbe": 0.60, "error": 0.10},
	"Leyenda": {"reaccion": 0.12, "velocidad": 1.05, "punteria": 0.95, "placaje": 0.85, "uso_objeto": 0.35, "orbe": 0.95, "error": 0.02},
}
const AI_LEVEL_NAMES := ["Novato", "Profesional", "Leyenda"]
const AI_TEAMMATE_LEVEL := "Profesional"

# ---------------------------------------------------------------------------- estadísticas y equipamiento
const STAT_KEYS := ["fuerza", "velocidad", "tiro", "pase", "tecnica"]
const STAT_LABELS := {"fuerza": "Fuerza", "velocidad": "Velocidad", "tiro": "Tiro", "pase": "Pase", "tecnica": "Técnica"}
const LEADER_BONUS := {"tiro": 1, "tecnica": 1}
const LEADER_SHOT_POWER_MULT := 1.12
const LEADER_HYPER_ZONE_BONUS := 0.03

const GEAR_SLOTS := ["casco", "peto", "guantes", "botas"]
const GEAR_SLOT_LABELS := {"casco": "Casco", "peto": "Peto", "guantes": "Guantes", "botas": "Botas"}
const GEAR_CATALOG := {
	"casco": [
		{"id": "basico", "name": "Banda Táctica", "mods": {}, "color": "#e8e8f0", "blurb": "Sin modificadores."},
		{"id": "aero", "name": "Casco Aero", "mods": {"velocidad": 2, "fuerza": -2}, "color": "#ff6b35", "blurb": "Aerodinámico y ligero."},
		{"id": "blindado", "name": "Casco Blindado", "mods": {"fuerza": 2, "velocidad": -2}, "color": "#6c7a89", "blurb": "Pesado, para placar."},
		{"id": "visor", "name": "Visor Táctico", "mods": {"tecnica": 2, "tiro": -2}, "color": "#35e0ff", "blurb": "Visión de juego."},
	],
	"peto": [
		{"id": "basico", "name": "Hombreras Básicas", "mods": {}, "color": "#f2c14e", "blurb": "Sin modificadores."},
		{"id": "acolchado", "name": "Peto Acolchado", "mods": {"fuerza": 2, "tecnica": -2}, "color": "#c0392b", "blurb": "Más choque, menos finura."},
		{"id": "ligero", "name": "Peto Carbono", "mods": {"velocidad": 2, "pase": -2}, "color": "#1b1f2a", "blurb": "Rápido pero descuidado."},
		{"id": "reactor", "name": "Peto Reactor", "mods": {"tiro": 2, "fuerza": -2}, "color": "#35e0ff", "blurb": "Núcleo de energía."},
	],
	"guantes": [
		{"id": "basico", "name": "Guantes Clásicos", "mods": {}, "color": "#f5f5f5", "blurb": "Sin modificadores."},
		{"id": "agarre", "name": "Guantes de Agarre", "mods": {"tecnica": 2, "fuerza": -2}, "color": "#7bd389", "blurb": "Control fino del balón."},
		{"id": "titanio", "name": "Puños de Titanio", "mods": {"fuerza": 2, "pase": -2}, "color": "#9aa5b1", "blurb": "Golpean fuerte."},
		{"id": "precision", "name": "Guantes de Precisión", "mods": {"pase": 2, "velocidad": -2}, "color": "#b388ff", "blurb": "Pases quirúrgicos."},
	],
	"botas": [
		{"id": "basico", "name": "Botas Estándar", "mods": {}, "color": "#202633", "blurb": "Sin modificadores."},
		{"id": "turbo", "name": "Botas Turbo", "mods": {"velocidad": 2, "tiro": -2}, "color": "#ffd60a", "blurb": "Alas en los talones."},
		{"id": "canon", "name": "Botas Cañón", "mods": {"tiro": 2, "velocidad": -2}, "color": "#ff3b3b", "blurb": "Punteras reforzadas."},
		{"id": "control", "name": "Botas Control", "mods": {"pase": 2, "fuerza": -2}, "color": "#35e0ff", "blurb": "Cordones luminosos."},
	],
}

# ---------------------------------------------------------------------------- los 4 equipos
# Cada jugador: key, name, number, role (leader|forward|mid|defender|keeper),
# kind (human|ginger|wood|hare|wolf|bear), skin (piel o pelaje), hair, hair_style (short|fade|quiff|spiky|mohawk|curly|bald),
# beard, height, build, jersey (patrón propio opcional).
const TEAMS := [
	{
		"id": 0, "key": "jengibre", "name": "Fábula FC", "nickname": "Los del Cuento", "leader": "Hombre de Jengibre",
		"short": "JENGIBRE", "tagline": "¡Corre, corre, que no me alcanzas!",
		"style": "Regate, esquivas y tiros colocados con efecto.",
		"colors": {"primary": "#d6202b", "secondary": "#ffffff", "accent": "#15151a", "dark": "#1a1a20",
			"shorts": "#15151a", "socks": "#ffffff", "keeper": "#26262e", "trail": "#ff2a2a", "trail2": "#fff3e0"},
		"jersey": "hoops",
		"stats": {"fuerza": 5, "velocidad": 8, "tiro": 6, "pase": 6, "tecnica": 8},
		"ai": {"pase_corto": 0.60, "pase_largo": 0.40, "rango_tiro": 0.60, "potencia": 0.50, "regate": 0.95,
			"presion": 0.55, "bandas": 0.60, "placaje": 0.35, "objetos": 0.70},
		"players": [
			{"key": "jengibre", "name": "Jengibre", "number": 3, "role": "leader", "kind": "ginger", "skin": "#b8692f", "hair": "#b8692f", "hair_style": "bald", "height": 0.95, "build": 1.0, "jersey": "plain"},
			{"key": "pinocho", "name": "Pinocho", "number": 5, "role": "mid", "kind": "wood", "skin": "#d9a066", "hair": "#4a2f1b", "hair_style": "bald", "height": 0.95, "build": 0.95},
			{"key": "liebre", "name": "Liebre", "number": 11, "role": "forward", "kind": "hare", "skin": "#c9a27a", "hair": "#c9a27a", "hair_style": "bald", "height": 0.92, "build": 0.9},
			{"key": "lobo", "name": "Lobo Feroz", "number": 4, "role": "defender", "kind": "wolf", "skin": "#7d8590", "hair": "#5a6068", "hair_style": "bald", "height": 1.1, "build": 1.15},
		],
		"keeper": {"key": "papa_oso", "name": "Papá Oso", "number": 1, "role": "keeper", "kind": "bear", "skin": "#7a4e2d", "hair": "#7a4e2d", "hair_style": "bald", "height": 1.12, "build": 1.15},
	},
	{
		"id": 1, "key": "messi", "name": "Albiceleste Nova", "nickname": "La Pulga", "leader": "Lionel Messi",
		"short": "MESSI", "tagline": "Control milimétrico y definición clínica.",
		"style": "Pases filtrados, técnica altísima y silueta compacta y explosiva.",
		"colors": {"primary": "#75c3f0", "secondary": "#ffffff", "accent": "#f5c542", "dark": "#101820",
			"shorts": "#101820", "socks": "#ffffff", "keeper": "#f2c230", "trail": "#75c3f0", "trail2": "#f5c542"},
		"jersey": "stripes_v",
		"stats": {"fuerza": 4, "velocidad": 6, "tiro": 7, "pase": 9, "tecnica": 9},
		"ai": {"pase_corto": 0.90, "pase_largo": 0.35, "rango_tiro": 0.55, "potencia": 0.50, "regate": 0.70,
			"presion": 0.50, "bandas": 0.40, "placaje": 0.40, "objetos": 0.50},
		"players": [
			{"key": "messi", "name": "Lionel Messi", "number": 10, "role": "leader", "kind": "human", "skin": "#dcab86", "hair": "#4a3426", "hair_style": "short", "beard": "#4a3426", "height": 0.90, "build": 1.0},
			{"key": "fideo", "name": "Fideo", "number": 11, "role": "forward", "kind": "human", "skin": "#e0b290", "hair": "#2a1c14", "hair_style": "spiky", "height": 0.95, "build": 1.0},
			{"key": "pibe", "name": "Pibe", "number": 5, "role": "mid", "kind": "human", "skin": "#cf9c76", "hair": "#1d140f", "hair_style": "curly", "height": 0.98, "build": 1.0},
			{"key": "muro", "name": "Muro", "number": 2, "role": "defender", "kind": "human", "skin": "#d9a47a", "hair": "#1d140f", "hair_style": "bald", "height": 1.08, "build": 1.15},
		],
		"keeper": {"key": "guardian", "name": "Guardián", "number": 1, "role": "keeper", "kind": "human", "skin": "#d9a47a", "hair": "#241812", "hair_style": "fade", "height": 1.1, "build": 1.1},
	},
	{
		"id": 2, "key": "cr7", "name": "Imperio Lusitano", "nickname": "CR7", "leader": "Cristiano Ronaldo",
		"short": "RONALDO", "tagline": "Potencia brutal, salto y remate.",
		"style": "Disparo devastador, esprint explosivo y remates cargados.",
		"colors": {"primary": "#c1121f", "secondary": "#0b5d3b", "accent": "#f2c14e", "dark": "#0f2a1d",
			"shorts": "#0b5d3b", "socks": "#c1121f", "keeper": "#15191f", "trail": "#ff2b2b", "trail2": "#f2c14e"},
		"jersey": "plain",
		"stats": {"fuerza": 9, "velocidad": 7, "tiro": 8, "pase": 5, "tecnica": 5},
		"ai": {"pase_corto": 0.45, "pase_largo": 0.60, "rango_tiro": 0.85, "potencia": 0.95, "regate": 0.40,
			"presion": 0.60, "bandas": 0.35, "placaje": 0.70, "objetos": 0.60},
		"players": [
			{"key": "cr7", "name": "Cristiano Ronaldo", "number": 7, "role": "leader", "kind": "human", "skin": "#d6a073", "hair": "#241812", "hair_style": "quiff", "height": 1.08, "build": 1.12},
			{"key": "trueno", "name": "Trueno", "number": 9, "role": "forward", "kind": "human", "skin": "#c98f63", "hair": "#120c09", "hair_style": "mohawk", "height": 1.02, "build": 1.0},
			{"key": "alfa", "name": "Alfa", "number": 8, "role": "mid", "kind": "human", "skin": "#e0b290", "hair": "#3b2a1e", "hair_style": "short", "height": 1.0, "build": 1.0},
			{"key": "muralla", "name": "Muralla", "number": 4, "role": "defender", "kind": "human", "skin": "#b9825b", "hair": "#120c09", "hair_style": "bald", "height": 1.14, "build": 1.25},
		],
		"keeper": {"key": "coloso", "name": "Coloso", "number": 1, "role": "keeper", "kind": "human", "skin": "#c98f63", "hair": "#120c09", "hair_style": "bald", "height": 1.18, "build": 1.2},
	},
	{
		"id": 3, "key": "mbappe", "name": "Galáctico Flash", "nickname": "Donatello", "leader": "Kylian Mbappé",
		"short": "MBAPPÉ", "tagline": "Velocidad punta y desbordes por banda.",
		"style": "Aceleración fulminante y estética de alta velocidad.",
		"colors": {"primary": "#14307a", "secondary": "#ffffff", "accent": "#35e0ff", "dark": "#0a1330",
			"shorts": "#14307a", "socks": "#ffffff", "keeper": "#ff7a1a", "trail": "#2fa8ff", "trail2": "#35e0ff"},
		"jersey": "band",
		"stats": {"fuerza": 5, "velocidad": 10, "tiro": 7, "pase": 5, "tecnica": 6},
		"ai": {"pase_corto": 0.50, "pase_largo": 0.70, "rango_tiro": 0.60, "potencia": 0.65, "regate": 0.60,
			"presion": 0.50, "bandas": 0.95, "placaje": 0.45, "objetos": 0.50},
		"players": [
			{"key": "mbappe", "name": "Kylian Mbappé", "number": 9, "role": "leader", "kind": "human", "skin": "#8a5a3c", "hair": "#16110d", "hair_style": "fade", "height": 1.0, "build": 0.95},
			{"key": "rayo", "name": "Rayo", "number": 7, "role": "forward", "kind": "human", "skin": "#9a6743", "hair": "#16110d", "hair_style": "spiky", "height": 0.98, "build": 1.0},
			{"key": "cometa", "name": "Cometa", "number": 8, "role": "mid", "kind": "human", "skin": "#7a4d32", "hair": "#0e0a08", "hair_style": "curly", "height": 1.0, "build": 1.0},
			{"key": "orion", "name": "Orión", "number": 3, "role": "defender", "kind": "human", "skin": "#6e452d", "hair": "#0e0a08", "hair_style": "bald", "height": 1.1, "build": 1.15},
		],
		"keeper": {"key": "nebula", "name": "Nébula", "number": 1, "role": "keeper", "kind": "human", "skin": "#8a5a3c", "hair": "#16110d", "hair_style": "fade", "height": 1.14, "build": 1.1},
	},
]

# Nombre de la animación de disparo potenciado de cada líder (las secuencias están en footballer.gd)
const SIGNATURE := {
	"jengibre": "Pirueta de azúcar",
	"messi": "Zurda de seda",
	"cr7": "Chilena imperial",
	"mbappe": "Latigazo eléctrico",
}

const UI_COLORS := {"bg": "#070b1f", "panel": "#121a3a", "panel_hi": "#1d2b63", "text": "#f4f6ff",
	"muted": "#8f9bd6", "good": "#7bd389", "warn": "#ffd166", "bad": "#ff4d6d", "neon": "#35e0ff"}

# ---------------------------------------------------------------------------- calidad gráfica
## "baja": sin sombras ni luces de estadio, menos público. "media": recomendada para Intel UHD 620.
var quality := "media"
const QUALITY_PRESETS := {
	"baja": {"shadows": false, "omni": false, "crowd": 0.45, "particles": 0.5},
	"media": {"shadows": true, "omni": false, "crowd": 0.8, "particles": 0.8},
	"alta": {"shadows": true, "omni": true, "crowd": 1.0, "particles": 1.0},
}

# ---------------------------------------------------------------------------- estado de la sesión
var mode := "quick"                   # quick | cup
var team_id := 0
var gear: Dictionary = {}
var opp_id := 1
var level := "Profesional"
var cup: Dictionary = {}              # vacío = no hay copa en curso
var last_result: Dictionary = {}
var rng := RandomNumberGenerator.new()


func _ready() -> void:
	rng.randomize()
	gear = default_gear()


func q(key: String):
	return QUALITY_PRESETS[quality][key]


static func col(h: String, a: float = 1.0) -> Color:
	var c := Color.html(h)
	c.a = a
	return c


func get_team(i: int) -> Dictionary:
	return TEAMS[posmod(i, TEAMS.size())]


func default_gear() -> Dictionary:
	var g := {}
	for s in GEAR_SLOTS:
		g[s] = "basico"
	return g


func gear_option(slot: String, option_id: String) -> Dictionary:
	for o in GEAR_CATALOG[slot]:
		if o["id"] == option_id:
			return o
	return GEAR_CATALOG[slot][0]


func cycle_gear(sel: Dictionary, slot: String, step: int) -> Dictionary:
	var ids: Array = []
	for o in GEAR_CATALOG[slot]:
		ids.append(o["id"])
	var i: int = ids.find(sel.get(slot, "basico"))
	var out := sel.duplicate()
	out[slot] = ids[posmod(i + step, ids.size())]
	return out


## Estadísticas finales = base del equipo + piezas (±2) + bonus de capitán, limitadas a 1..10.
func final_stats(team: Dictionary, sel: Dictionary, leader: bool) -> Dictionary:
	var st: Dictionary = team["stats"].duplicate()
	for slot in GEAR_SLOTS:
		var mods: Dictionary = gear_option(slot, sel.get(slot, "basico"))["mods"]
		for k in mods:
			st[k] += mods[k]
	if leader:
		for k in LEADER_BONUS:
			st[k] += LEADER_BONUS[k]
	for k in st:
		st[k] = clampi(st[k], 1, 10)
	return st


## Traduce las 5 estadísticas a valores de juego.
func derive_attrs(st: Dictionary, leader: bool) -> Dictionary:
	var f: float = st["fuerza"]
	var v: float = st["velocidad"]
	var t: float = st["tiro"]
	var p: float = st["pase"]
	var te: float = st["tecnica"]
	var power := SHOT_POWER_MIN + (SHOT_POWER_MAX - SHOT_POWER_MIN) * (t / 10.0)
	return {
		"run_speed": BASE_RUN_SPEED * (0.80 + 0.040 * v),
		"sprint_mult": 1.42 + 0.020 * v,
		"shot_power": power * (LEADER_SHOT_POWER_MULT if leader else 1.0),
		"pass_speed": PASS_SPEED * (0.90 + 0.02 * p),
		"pass_error_deg": maxf(1.0, 11.0 - p),
		"tackle_power": 0.70 + 0.06 * f,
		"control_radius": BALL_CONTROL_RADIUS * (0.90 + 0.02 * te),
		"dribble_stick": 0.45 + 0.05 * te,
		"shot_curve": 0.10 + 0.05 * te,
		"sync_zone_bonus": (LEADER_HYPER_ZONE_BONUS if leader else 0.0) + 0.004 * t,
	}


# ---------------------------------------------------------------------------- Asistente de jugada
## Pantalla que SUGIERE y deja decidir a quien juega (Proyecto 3, forma «reglas»).
## Regla: «Tira si estás a assist_max_dist m o menos y hay assist_max_rivals rival o menos cerca; si no, pasa».
## Son variables para poder cambiar la forma de decidir sin tocar el resto.
var assist_max_dist := 20.0
var assist_max_rivals := 1
const ASSIST_DEFAULT_DIST := 20.0
const ASSIST_DIST_RANGE := Vector2(5.0, 40.0)   # el control deslizante mueve el corte entre 5 y 40 m
const ASSIST_NEAR_RADIUS := 5.0                  # «rival cerca» = a 5 m o menos (para el aviso en el partido)
var assist_show_zones := true                    # pintar en la cancha las zonas de tirar / pasar
const ASSIST_LIMIT := "No sé dónde está el portero ni si tu compañero está desmarcado. Tú decides la jugada en el partido: puedes ignorar esta sugerencia."


static func _num(v: float) -> String:
	return str(int(v)) if is_equal_approx(v, roundf(v)) else ("%.1f" % v)


var res_decision := ""


## La regla en sí: "tira" o "pasa". Con cut < 0 usa el corte actual (el del control deslizante).
func assist_decide(dist: float, riv: int, cut := -1.0) -> String:
	var c := assist_max_dist if cut < 0.0 else cut
	return "tira" if dist <= c and riv <= assist_max_rivals else "pasa"


## Pruebas guardadas (incluye los bordes 20/21 m y 1/2 rivales). Usan la regla por defecto: 20 m y 1 rival.
const ASSIST_SAVED_TESTS := [
	{"d": "14", "r": "1", "esperado": "tira"},
	{"d": "26", "r": "1", "esperado": "pasa"},
	{"d": "10", "r": "3", "esperado": "pasa"},
	{"d": "20", "r": "1", "esperado": "tira"},
	{"d": "21", "r": "1", "esperado": "pasa"},
	{"d": "20.5", "r": "1", "esperado": "pasa"},
	{"d": "14", "r": "2", "esperado": "pasa"},
	{"d": "20", "r": "2", "esperado": "pasa"},
]


func assist_saved_tests() -> Array:
	var out: Array = []
	for t in ASSIST_SAVED_TESTS:
		var got := assist_decide(float(t["d"]), int(t["r"]), ASSIST_DEFAULT_DIST)
		out.append({"d": t["d"], "r": t["r"], "esperado": t["esperado"], "obtenido": got, "ok": got == t["esperado"]})
	return out


## 10 casos NUEVOS (no usados al diseñar la regla). «real» es lo que funcionó mejor en el propio juego:
## cada jugada se simuló 40 veces tirando y 40 pasando (tools/evaluar_casos.tscn) y gana la que marcó más goles.
const ASSIST_CASES := [
	{"d": 8.0, "r": 0, "real": "pasa", "gol_tirando": 8, "gol_pasando": 12, "n": 40},
	{"d": 12.0, "r": 2, "real": "pasa", "gol_tirando": 3, "gol_pasando": 6, "n": 40},
	{"d": 16.0, "r": 1, "real": "tira", "gol_tirando": 9, "gol_pasando": 4, "n": 40},
	{"d": 19.0, "r": 0, "real": "tira", "gol_tirando": 13, "gol_pasando": 8, "n": 40},
	{"d": 22.0, "r": 1, "real": "tira", "gol_tirando": 11, "gol_pasando": 2, "n": 40},
	{"d": 25.0, "r": 0, "real": "tira", "gol_tirando": 16, "gol_pasando": 11, "n": 40},
	{"d": 28.0, "r": 2, "real": "pasa", "gol_tirando": 4, "gol_pasando": 7, "n": 40},
	{"d": 32.0, "r": 1, "real": "tira", "gol_tirando": 7, "gol_pasando": 4, "n": 40},
	{"d": 17.0, "r": 3, "real": "pasa", "gol_tirando": 2, "gol_pasando": 2, "n": 40},
	{"d": 35.0, "r": 0, "real": "tira", "gol_tirando": 9, "gol_pasando": 5, "n": 40},
]


## Compara la regla (con el corte indicado) y la línea base «siempre tira» contra la realidad simulada.
func assist_evaluate(cut := -1.0) -> Dictionary:
	var rows: Array = []
	var err_rule := 0
	var err_base := 0
	for c in ASSIST_CASES:
		if not c.has("real"):
			continue
		var rule := assist_decide(float(c["d"]), int(c["r"]), cut)
		var base := "tira"
		err_rule += 0 if rule == c["real"] else 1
		err_base += 0 if base == c["real"] else 1
		rows.append({"d": c["d"], "r": c["r"], "real": c["real"], "regla": rule, "base": base,
			"gol_tirando": c.get("gol_tirando", 0), "gol_pasando": c.get("gol_pasando", 0), "n": c.get("n", 0)})
	return {"rows": rows, "err_regla": err_rule, "err_base": err_base, "total": rows.size()}


## Devuelve {ok: false, aviso} si la entrada no es válida, o {ok: true, sugerencia, porque, limite, entrada}.
func assist_suggest(dist_text: String, rivals_text: String) -> Dictionary:
	var d := dist_text.strip_edges().replace(",", ".")
	var r := rivals_text.strip_edges()
	if not d.is_valid_float() or float(d) < 0.0 or float(d) > FIELD_LENGTH:
		return {"ok": false, "aviso": "Escribe la distancia a la portería en metros, de 0 a 72. No hay sugerencia."}
	if not r.is_valid_int() or int(r) < 0 or int(r) > 4:
		return {"ok": false, "aviso": "Escribe cuántos rivales tienes cerca: un número entero de 0 a 4. No hay sugerencia."}
	var dist := float(d)
	var riv := int(r)
	var near_ok := dist <= assist_max_dist
	var riv_ok := riv <= assist_max_rivals
	res_decision = assist_decide(dist, riv)
	var res := {"ok": true, "limite": ASSIST_LIMIT, "decision": res_decision,
		"entrada": "%s m de la portería · %d %s cerca" % [_num(dist), riv, "rival" if riv == 1 else "rivales"]}
	if near_ok and riv_ok:
		res["sugerencia"] = "Tira a puerta"
		res["porque"] = "Estás a %s m (%s m o menos) y hay %d %s cerca (%d o menos)." % [_num(dist), _num(assist_max_dist), riv, "rival" if riv == 1 else "rivales", assist_max_rivals]
	else:
		res["sugerencia"] = "Pasa a un compañero"
		var why: Array = []
		if not near_ok:
			why.append("Estás a %s m: a más de %s m sugiero pasar." % [_num(dist), _num(assist_max_dist)])
		if not riv_ok:
			why.append("Hay %d rivales cerca: con más de %d sugiero pasar." % [riv, assist_max_rivals])
		res["porque"] = " ".join(why)
	return res


# ---------------------------------------------------------------------------- copa de 4 equipos
## Cuadrangular a una vuelta: el humano juega 3 partidos (con gol de oro si hay empate);
## el otro partido de cada jornada se simula con un modelo estadístico basado en las estadísticas.
func start_cup() -> void:
	var a := team_id
	var others: Array = []
	for t in 4:
		if t != a:
			others.append(t)
	var table := {}
	for t in 4:
		table[t] = {"pj": 0, "gf": 0, "gc": 0, "pts": 0}
	cup = {
		"human": a, "level": level, "round": 0, "table": table, "log": [],
		"rounds": [[[a, others[0]], [others[1], others[2]]], [[a, others[1]], [others[0], others[2]]],
			[[a, others[2]], [others[0], others[1]]]],
	}


func cup_active() -> bool:
	return not cup.is_empty()


func cup_done() -> bool:
	return cup_active() and int(cup["round"]) >= 3


func cup_opponent() -> int:
	return cup["rounds"][cup["round"]][0][1]


func _cup_record(a: int, b: int, ga: int, gb: int) -> void:
	for e in [[a, ga, gb], [b, gb, ga]]:
		var r: Dictionary = cup["table"][e[0]]
		r["pj"] += 1
		r["gf"] += e[1]
		r["gc"] += e[2]
		r["pts"] += CUP_POINTS["win"] if e[1] > e[2] else (CUP_POINTS["draw"] if e[1] == e[2] else CUP_POINTS["loss"])
	cup["log"].append("%s %d-%d %s" % [get_team(a)["short"], ga, gb, get_team(b)["short"]])


func cup_finish_round(human_goals: int, opp_goals: int) -> void:
	var rd: Array = cup["rounds"][cup["round"]]
	_cup_record(rd[0][0], rd[0][1], human_goals, opp_goals)
	var res := simulate_result(rd[1][0], rd[1][1], cup["level"])
	_cup_record(rd[1][0], rd[1][1], res.x, res.y)
	cup["round"] += 1


func cup_standings() -> Array:
	var rows: Array = []
	for t in cup["table"]:
		rows.append([t, cup["table"][t]])
	rows.sort_custom(func(x, y):
		var rx: Dictionary = x[1]
		var ry: Dictionary = y[1]
		if rx["pts"] != ry["pts"]:
			return rx["pts"] > ry["pts"]
		var dx: int = rx["gf"] - rx["gc"]
		var dy: int = ry["gf"] - ry["gc"]
		if dx != dy:
			return dx > dy
		return rx["gf"] > ry["gf"])
	return rows


func cup_champion() -> int:
	return cup_standings()[0][0]


## Resultado estadístico de un partido IA vs IA (Poisson con medias según ataque/defensa y nivel).
func simulate_result(a: int, b: int, lvl: String) -> Vector2i:
	var base: float = {"Novato": 4.4, "Profesional": 4.0, "Leyenda": 2.6}.get(lvl, 4.0)
	var sa: Dictionary = get_team(a)["stats"]
	var sb: Dictionary = get_team(b)["stats"]
	var atk_a: float = sa["tiro"] * 0.5 + sa["tecnica"] * 0.3 + sa["velocidad"] * 0.2
	var atk_b: float = sb["tiro"] * 0.5 + sb["tecnica"] * 0.3 + sb["velocidad"] * 0.2
	var def_a: float = sa["fuerza"] * 0.5 + sa["pase"] * 0.5
	var def_b: float = sb["fuerza"] * 0.5 + sb["pase"] * 0.5
	var la := base * clampf(1.0 + (atk_a - def_b) * 0.08, 0.5, 1.6)
	var lb := base * clampf(1.0 + (atk_b - def_a) * 0.08, 0.5, 1.6)
	var ga := _poisson(la)
	var gb := _poisson(lb)
	if ga == gb and rng.randf() < 0.7:          # gol de oro
		if rng.randf() < la / (la + lb):
			ga += 1
		else:
			gb += 1
	return Vector2i(ga, gb)


func _poisson(lam: float) -> int:
	var l := exp(-lam)
	var k := 0
	var p := 1.0
	while true:
		p *= rng.randf()
		if p <= l:
			return k
		k += 1
	return k
