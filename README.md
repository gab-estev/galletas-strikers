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
- **Regla:** tira si estás a 20 m o menos y hay 1 rival o menos cerca; si no, pasa.
- **Pantalla:** Entrada · Sugerencia · Por qué · Límite y quién decide.
- **Entrada inválida** (vacía, texto, negativa, fuera de rango o con decimales en los rivales): muestra un aviso y no da sugerencia.
- **La regla en la cancha:** un dibujo de media cancha pinta en verde la zona donde la regla sugiere tirar y en azul la de pasar, con tu jugada marcada encima.
- **Control del corte:** un control deslizante mueve el corte de distancia entre 5 y 40 m. La sugerencia, el dibujo y las zonas del partido usan el nuevo corte. El botón «Volver al corte de 20 m» lo restablece.
- **En el partido:** la zona de tiro también se pinta sobre el césped, y cuando tienes el balón el HUD muestra la sugerencia («Asistente: TIRA · 14 m, 1 rival cerca · decides tú»). Se puede apagar desde la pantalla del asistente.

### Pruebas guardadas (botón «Pruebas guardadas»)
Con la regla por defecto (20 m y 1 rival), incluidos los bordes 20/21 m y 1/2 rivales. Las 8 salen bien.

| Distancia | Rivales | Esperado |
|---|---|---|
| 14 m | 1 | tira |
| 26 m | 1 | pasa |
| 10 m | 3 | pasa |
| 20 m | 1 | tira |
| 21 m | 1 | pasa |
| 20,5 m | 1 | pasa |
| 14 m | 2 | pasa |
| 20 m | 2 | pasa |

### Evaluación con 10 casos nuevos (botón «Evaluar 10 casos nuevos»)
Para saber qué era lo correcto en cada caso, `tools/evaluar_casos.tscn` simula la jugada en el propio juego: 40 veces tirando y 40 pasando al compañero mejor situado, durante 6 s. Lo correcto es la acción que marcó más goles; si empatan, «pasa». La línea base responde siempre lo mismo: «tira».

| Caso | Goles tirando / pasando (de 40) | Real | Regla (20 m) | Siempre tira |
|---|---|---|---|---|
| 8 m, 0 rivales | 8 / 12 | pasa | tira ✗ | tira ✗ |
| 12 m, 2 rivales | 3 / 6 | pasa | pasa | tira ✗ |
| 16 m, 1 rival | 9 / 4 | tira | tira | tira |
| 19 m, 0 rivales | 13 / 8 | tira | tira | tira |
| 22 m, 1 rival | 11 / 2 | tira | pasa ✗ | tira |
| 25 m, 0 rivales | 16 / 11 | tira | pasa ✗ | tira |
| 28 m, 2 rivales | 4 / 7 | pasa | pasa | tira ✗ |
| 32 m, 1 rival | 7 / 4 | tira | pasa ✗ | tira |
| 17 m, 3 rivales | 2 / 2 | pasa | pasa | tira ✗ |
| 35 m, 0 rivales | 9 / 5 | tira | pasa ✗ | tira |

**Errores:** la regla con 20 m falla **5 de 10** y la línea base «siempre tira» falla **4 de 10**: la línea base gana. En este juego el tiro funciona incluso de lejos, y lo que más pesa es tener 2 o más rivales cerca. Con el control, la regla baja a 3 errores con 30 m y a 1 error con 40 m. Pero ese corte se eligió mirando estos mismos 10 casos, así que habría que comprobarlo con casos nuevos.

Para volver a calcular la realidad de los casos:
```
godot --headless --path . res://tools/evaluar_casos.tscn
```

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
