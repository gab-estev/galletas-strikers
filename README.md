# Strikers Arena 3D — Godot 4.3

Fútbol arcade 3D 5v5 inspirado en el ritmo de Mario Strikers: Battle League. Tiene 4 equipos (uno de ellos, Fábula FC, con personajes de cuentos populares en diseño propio), cada uno con su líder, partido rápido y una copa de 4 equipos. Todo es procedural: no usa modelos, texturas ni sonidos externos.

## Abrir y jugar
1. Instala **Godot 4.3** o superior, en la versión estándar (no hace falta la .NET).
2. En el gestor de proyectos, pulsa **Importar** y elige `project.godot`.
3. Pulsa **F5**. La primera vez que se abre, el proyecto importa los recursos durante unos segundos.

Usa el renderizador **Compatibility** (OpenGL 3.3), pensado para gráficas integradas como Intel UHD 620. En el menú principal hay una opción **Calidad** con tres niveles:
- **Baja:** sin sombras y con menos público.
- **Media:** recomendada para UHD 620.
- **Alta:** añade las luces de los focos.

## Asistente de jugada (Proyecto 3 · decide por reglas)
En el menú principal, **Asistente de jugada** sugiere si tirar o pasar y deja decidir a quien juega.
- **Entrada:** distancia a la portería en metros (de 0 a 72) y rivales cerca (número entero de 0 a 4).
- **Regla:** tira si estás a 20 m o menos y hay 1 rival o menos cerca; si no, pasa. Los dos cortes están en `game_data.gd` (`assist_max_dist`, `assist_max_rivals`).
- **Pantalla:** Entrada · Sugerencia · Por qué · Límite y quién decide.
- **Entrada inválida** (vacía, texto, negativa, fuera de rango o con decimales en los rivales): muestra un aviso y no da sugerencia.
- **Pruebas guardadas:** 14 m y 1 rival → «Tira a puerta» · 26 m y 1 rival → «Pasa a un compañero» · 10 m y 3 rivales → «Pasa a un compañero».

Los números del asistente son jugadas inventadas.

## Controles (DualShock 4 por USB o Bluetooth, con respaldo de teclado)
| Mando | Teclado | Acción |
|---|---|---|
| Stick izquierdo (zona muerta 0.15) | WASD / flechas | Mover |
| Cruz | K | Pase raso; sin balón, cambia al compañero más cercano al balón |
| Cuadrado | J | Globo; sin balón, placaje rápido |
| Círculo | L | Tiro cargado; si lo sueltas en la **zona dorada**, disparo potenciado. En campo rival con Hyper activo, medidor de sincronización. Sin balón, placaje fuerte cargado |
| Triángulo | I | Usar objeto |
| R1 | Espacio | Esquiva; a tiempo, esquiva perfecta con impulso |
| R2 | Shift | Sprint (la estamina se ve en el anillo bajo los pies) |
| D-Pad | WASD / flechas | Menús y equipamiento |
| Options | Esc / P | Pausa |

Puedes cambiar las asignaciones en *Proyecto → Configuración del proyecto → Mapa de entrada*.

## Disparo potenciado de los líderes
Si un líder suelta el tiro en la zona dorada dentro del último tercio del campo, ejecuta su animación de 0,65 a 0,9 s. La cámara se acerca y el balón sale en el instante del golpeo:
- **Hombre de Jengibre:** pirueta aérea de 360°, bufanda al viento y espiral de viento roja con azúcar glas.
- **Messi:** finta, cambio de perfil y zurdazo con rosca y estela celeste y dorada.
- **Ronaldo:** salto, suspensión, arqueo de espalda y chilena con onda de choque.
- **Mbappé:** zancada, giro de cadera y latigazo con rayos azul neón.

Con el Hyper Strike activo, un acierto en el medidor también lanza la animación del líder antes del tiro especial.

## Estructura
```
project.godot            InputMap (mando y teclado), autoloads, renderizado Compatibility
export_presets.cfg       Preset «Windows Desktop»
scenes/main.tscn         Menús y HUD (ui_hud.gd)
scenes/match.tscn        Partido: estadio, FX, balón, IA y cámara
scripts/game_data.gd     (autoload) equipos, equipamiento, estadísticas, reglas, IA y copa
scripts/sound_synth.gd   (autoload) audio procedural: ambiente con AudioStreamGenerator y efectos en memoria
scripts/stadium_builder.gd  estadio, gradas con MultiMesh y vallas eléctricas
scripts/footballer.gd    personajes articulados, equipamiento visible y animaciones (Tween)
scripts/ball.gd          física del balón, efecto, rebotes y estelas
scripts/ai_controller.gd IA que decide cada 0,10 s, con 3 niveles e identidad de cada líder
scripts/match_manager.gd flujo del partido, objetos, Orbe, Hyper Strike, porteros y cámara
scripts/ui_hud.gd        menús, equipamiento, copa, HUD y medidor curvo
scripts/mesh_kit.gd      (apoyo) mallas combinadas con SurfaceTool
scripts/fx.gd            (apoyo) partículas GPU, ondas de choque, rayos y espirales
```

## Modelos .glb opcionales
Si pones `assets/models/<clave>.glb` en el proyecto, ese archivo sustituye al modelo procedural del jugador. Por ejemplo, `messi.glb`, `cr7.glb`, `mbappe.glb` o `jengibre.glb`. Las claves están en `game_data.gd`.

## Generar el .exe de Windows
1. En el editor, abre *Editor → Gestionar plantillas de exportación* y descarga las de la versión 4.3. Solo se hace una vez.
2. Ve a *Proyecto → Exportar*, elige **Windows Desktop** y pulsa **Exportar proyecto**.

También se puede exportar desde la línea de comandos:
```
godot --headless --path . --export-release "Windows Desktop" build/StrikersArena.exe
```
El preset incrusta los datos del juego dentro del `.exe`, así que sale un único archivo.
