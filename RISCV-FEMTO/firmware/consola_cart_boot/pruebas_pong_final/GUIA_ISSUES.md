# Guía: un issue por cada aporte (FPGBC_juego)

## ¿Vale la pena?

Sí. C8 es individual y pesa 10 puntos. Hoy tu trabajo está en el repo, pero cuesta
relacionarlo contigo: casi todos tus commits dicen "Add files via upload", no tienes
PRs y tu rama `consola_femtoRV` entró a `main` dentro del commit de reorganización de
Daniel (`341e9ec`). Eso es justo el descriptor del nivel 2 ("difícil relacionar los
commits con la responsabilidad"). Con los issues y el PR de las pruebas puedes pasar a
nivel 3 (+3 puntos) o a nivel 4 (+6 puntos) si además el Project tiene estados y fechas.
En escala de 5.0 son entre 0.15 y 0.3. Toma una o dos horas.

Una regla de honestidad: estos issues se crean después del trabajo, y eso hay que
decirlo. Cada texto de abajo ya trae la línea "Issue creado después para dejar
trazabilidad". Las fechas que pongas en el Project deben ser las reales de los commits.

## Paso 0. Revisa si ya hay un Project

1. Entra a https://github.com/orgs/digital-un-2026-2/projects y busca el del equipo de
   juego o el general del curso.
2. Si existe, úsalo. Si no hay ninguno, crea uno: **New project → Table**, nombre
   "FPGBC juego". Agrega los campos `Start date` y `Target date` (tipo Date) desde el
   botón **+** de la tabla. El campo `Status` ya viene (Todo / In Progress / Done).
3. Si el profe pidió un Project por equipo, pregunta en el grupo antes de crear otro.

## Paso 1. Crear cada issue

En https://github.com/digital-un-2026-2/FPGBC_juego/issues → **New issue**:

1. Pega el título y el cuerpo de la sección correspondiente (abajo).
2. En la barra derecha:
   - **Assignees** → tu cuenta `jquejadab`.
   - **Labels** → si no hay, crea `juego`, `cartucho`, `pruebas`, `documentación` (es opcional).
   - **Projects** → el Project del Paso 0.
3. **Submit new issue**.
4. En el Project, en la fila del issue, pon `Start date` y `Target date` con las fechas
   que trae cada sección y `Status = Done` (o `In Progress` para los issues 7 y 8).

GitHub numera issues y PRs con la misma secuencia. Como el repo ya tiene PRs hasta el #9,
tus issues van a quedar del #10 en adelante (o más arriba si ya hay otros issues). Donde los textos dicen `#ISSUE5`,
`#ISSUE7`, etc., reemplaza por el número real que GitHub le dio a ese issue (créalos en
orden, del 1 al 8, y anota cada número).

Los hashes de commit como `5320c98` se vuelven enlaces solos dentro de los issues del
mismo repositorio, así que basta con pegarlos.

## Paso 2. Cerrar los issues de trabajo ya integrado (1 al 6)

En cada uno, abajo del todo, escribe el comentario de cierre que trae su sección y
pulsa **Close with comment** (cerrar como completado).

---

## Issue 1. Quemador del cartucho por UART (PC → FPGA → Flash MBC5)

Fechas: inicio 2026-10-22, fin 2026-10-23 (ajuste de pines 2026-11-24). Labels: `cartucho`.

```markdown
Issue creado después para dejar trazabilidad del trabajo ya entregado.

**Objetivo:** leer, programar y verificar la Flash del cartucho EverSave MBC5 desde el PC usando la FPGA como puente.

**Qué se hizo**
- RTL del puente UART ↔ bus del cartucho: `cart_bridge.v`, `cart_bus.v`, controladores y datapath (contadores, comparador, registros).
- Banco de prueba con modelo del cartucho (`sim/tb_cart_bridge.v`, `sim/cart_model.v`).
- Constraints de la FPGBC (`fpgbc_cart.cst`, `.sdc`) y script en Python (`pc/fpgbc_cart.py`, `pc/prueba_sin_hardware.py`).
- Diagramas de bloques y ASM (`docs/diagramas.md`, `docs/img/`).

**Commits:** 882ec1c (Makefile y README), ef8df84 (RTL), d72963a (datapath), 71d037d (simulación), 7487d6b (constraints), 4bb5fc4 (scripts PC), 003ffd9 y cdc26ff (diagramas), 2757583 (corrección de pines del cst, DIR = 59).

**Ubicación actual:** `Quemador/`
```

Comentario de cierre:

```markdown
Completado. El quemador quedó en `Quemador/`. Para la entrega final la grabación oficial se hace con el grabador USB del equipo de cartucho (`FPGBC_cartucho/FPGBC_grabador`), que ya estaba validado en hardware; este quemador queda como alternativa documentada y como referencia del protocolo del bus.
```

## Issue 2. Pong para la consola: menú, dificultades, pausa y fin de partida

Fechas: 2026-11-12 a 2026-11-12. Labels: `juego`.

```markdown
Issue creado después para dejar trazabilidad del trabajo ya entregado.

**Objetivo:** primer Pong en C portable para la FPGBC.

**Qué se hizo**
- `game.c`: menú con 3 dificultades (FÁCIL, NORMAL, DIFÍCIL), IA de la CPU, pausa, fin de partida a 7 puntos y pantalla GANASTE / PERDISTE.
- Simulador en el PC con raylib (`hal_pc.c`) y versión para la consola (`hal_fpgbc.c`, `Makefile.fpgbc`).
- Tiles del juego (`tiles.c`) y documentación (`README.md`, `VIDEO.md`).

**Commits:** 5320c98, a543a55

**Ubicación actual:** `Juegos/Pong/` (después de la reorganización 341e9ec). La lógica de este `game.c` es la base del Pong que hoy corre en la consola.
```

Comentario de cierre:

```markdown
Completado e integrado en `main` (reorganización 341e9ec, carpeta `Juegos/Pong/`).
```

## Issue 3. Capa de abstracción de hardware `hal.h`

Fechas: 2026-11-12 a 2026-11-19. Labels: `juego`.

```markdown
Issue creado después para dejar trazabilidad del trabajo ya entregado.

**Objetivo:** que el juego no dependa del hardware, para poder correr el mismo `game.c` en el PC y en la consola.

**Qué se hizo**
- `hal.h` define la interfaz: tiles, fondo, sprites, botones, puerto de enlace (`hal_link_send` / `hal_link_recv`), sonido (`hal_tone`) y fin de cuadro (`hal_frame`).
- Dos implementaciones: `hal_pc.c` (raylib) y `hal_fpgbc.c` (registros de la consola).
- En la versión 1 VS 1 se agregaron las funciones del enlace.

**Commits:** 5320c98 (primera versión), d9db0bc (funciones del enlace)

**Ubicación actual:** `Juegos/Pong/include/hal.h`. La consola final la implementa en `RISCV-FEMTO/firmware/consola_cart_boot/pong/hal_scene.c` sobre `video_scene`.
```

Comentario de cierre:

```markdown
Completado. `hal.h` sigue siendo la interfaz que usa el Pong final: `hal_scene.c` la implementa sobre `video_scene` y `FPGBC_red` reemplaza `hal_link_send/recv` con `--wrap`.
```

## Issue 4. Pong 1 VS 1 entre dos consolas por el puerto GB Link

Fechas: 2026-11-12 a 2026-11-19. Labels: `juego`.

```markdown
Issue creado después para dejar trazabilidad del trabajo ya entregado.

**Objetivo:** jugar Pong entre dos consolas FPGBC unidas por el cable de enlace (UART).

**Qué se hizo**
- Protocolo de paquetes en `link.h` / `link.c`: byte de sincronía `0x5A`, tipo (`LINK_HOLA`, `LINK_BOTONES`, `LINK_ESTADO`), datos de largo fijo y suma de verificación. Los paquetes corruptos se descartan sin perder la sincronía.
- Negociación maestro / esclavo con un id al azar, timeout de desconexión (pantalla SIN CONEXIÓN) y modo 1 VS 1 LOCAL.
- Enlace simulado por UDP en el PC (`link_pc.c`) para probar sin hardware.

**Commits:** d9db0bc (con a1d4e74 y d19c8f1)

**Ubicación actual:** `Juegos/Pong/src/link.c`, `Juegos/Pong/include/link.h`. En la consola final corre sobre la UART de `soc/FPGBC_red` (ver `docs/red.md` en FPGBC_digital_UN).
```

Comentario de cierre:

```markdown
Completado e integrado. El mismo protocolo se usa en el Pong final sobre la UART en Verilog de FPGBC_red (38400 baudios). Pruebas automáticas del protocolo en el PC: ver #ISSUE7.
```

## Issue 5. Consola femtoRV/LiteX con periférico de cartucho y arranque desde cartucho

Fechas: 2026-12-01 a 2026-12-04. Labels: `cartucho`.

```markdown
Issue creado después para dejar trazabilidad del trabajo ya entregado.

**Objetivo:** correr Pong en el SoC LiteX oficial con femtoRV32 leyendo el juego desde el cartucho.

**Qué se hizo**
- Periférico Wishbone del cartucho en `0x2000_0000`: `cart_bus_wb.v`, `cart_bus_control.v`, `cart_bus_datapath.v`, envoltura LiteX `cartucho.py` y banco de prueba `tb_cart_bus.v`.
- `consola_target.py`: extiende el SoC oficial sin modificar FPGBC_digital_UN.
- `cart_boot.S` y `empaquetar_cartucho.py`: copiar el juego del cartucho a RAM con bancos MBC5; `cart_test` para revisar el orden D0..D7.
- Primera versión de `hal_scene.c` (Pong sobre `video_scene`) y ROMs gráficas.

**Commits:** 1d38906 (rama `consola_femtoRV`)

**Ubicación actual:** `RISCV-FEMTO/rtl/consola_cartucho/` y `RISCV-FEMTO/firmware/consola_cart_boot/` (entró a main en 341e9ec). `hal_scene.c` luego lo mejoró Oscar (6f5b92e, f48a426) y es el que usa la consola final.
```

Comentario de cierre:

```markdown
Completado. El contenido de la rama `consola_femtoRV` se integró a main en la reorganización 341e9ec. La integración oficial terminó usando `CartridgeWB` del equipo de cartucho y el arranque `FLASH_BOOT` de LiteX (`pong.fbi` en 0x20000000) en lugar de `cart_boot.S`; `hal_scene.c` sí se mantiene. Ver el PR de la rama, cerrado sin fusionar.
```

## Issue 6. Especificación de señales del juego (`SENALES.md`)

Fechas: 2026-12-04 a 2026-12-04. Labels: `documentación`.

```markdown
Issue creado después para dejar trazabilidad del trabajo ya entregado.

**Objetivo:** dejar por escrito qué entradas y salidas usa el juego en la consola.

**Qué se hizo:** pines de la FPGA usados por el juego (botones, enlace, cartucho), CSR y direcciones, funciones de `hal.h` y protocolo del enlace.

**Commits:** 566bb9b, deae273

**Ubicación actual:** `Investigacion/01_Arquitectura/SENALES_consola_femtorv.md`
```

Comentario de cierre:

```markdown
Completado e integrado en 341e9ec.
```

## Issue 7. Pruebas automáticas del Pong final (abierto, se cierra con el PR)

Fechas: inicio 2026-12-14, objetivo el día que subas el PR. Status `In Progress`. Labels: `pruebas`.

```markdown
**Objetivo:** verificar el `game.c` que corre en la consola (`RISCV-FEMTO/firmware/consola_cart_boot/pong/`) con pruebas reproducibles que declaren estímulo, resultado esperado y criterio de aprobación.

**Alcance**
- 23 pruebas en el PC (casos normales, límites, errores y estrés) usando el `game.c` real, `link.c`, `sound.c` y los drivers EEPROM de `lib_unal`.
- Dos consolas conectadas por un cable simulado para probar el 1 VS 1, la desconexión, el ruido en la línea y el eco.
- EEPROM simulada: nueva, corrupta y sin respuesta del I2C.
- Lista de pruebas en hardware (`PRUEBAS_HARDWARE.md`) para registrar con video.

**Criterio de cierre:** `make` en `pruebas/` termina con "23 de 23 pruebas pasan".
```

## Issue 8. Textos del HUD que se cortan (lo encontraron las pruebas)

Fechas: 2026-12-14. Status `In Progress`. Labels: `juego`, `bug` (si existe).

```markdown
Encontrado con las pruebas de #ISSUE7 sobre el `game.c` de main del 13-dic.

1. En 1 VS 1 LOCAL contra el invitado el marcador muestra `INVITAD`. `draw_hud()` limita el nombre del J2 a 7 letras para alinearlo a la derecha, pero `INVITADO` tiene 8 y la última letra cae en la columna 15, que no existe. Pruebas N9 y F1.
2. Un perfil de 7 letras con 100 victorias o más se ve como `WINS:10`. `draw_user_wins_row()` necesita 16 columnas y solo hay 15. Prueba L6.

**Corrección propuesta:** permitir 8 letras para el J2 y usar la etiqueta corta `W:` cuando el número tiene 3 dígitos. Son dos cambios pequeños en `game.c`.
```

## Paso 3. Cerrar la rama `consola_femtoRV` con un PR

Así queda un PR tuyo que explica qué pasó con la rama, sin fusionar nada.

1. https://github.com/digital-un-2026-2/FPGBC_juego/compare/main...consola_femtoRV → **Create pull request**.
2. Título: `Consola femtoRV con periférico de cartucho (ya integrada en main)`.
3. Cuerpo:

```markdown
Relacionado con #ISSUE5 y #ISSUE6.

Esta rama tiene la consola femtoRV/LiteX con el periférico de cartucho, `cart_boot`, `hal_scene.c` y `SENALES.md` (commits 1d38906, 566bb9b, deae273). Su contenido ya entró a `main` en la reorganización 341e9ec, en `RISCV-FEMTO/` e `Investigacion/01_Arquitectura/`, así que no hace falta fusionarla.

Cierro este PR sin fusionar para dejar el registro.
```

4. **Create pull request**, y luego **Close pull request** (no "Merge"). Si GitHub
   marca conflictos, da igual: no se va a fusionar.
5. Opcional: borra la rama desde el mismo PR con **Delete branch** cuando el grupo esté de acuerdo.

## Paso 4. De aquí en adelante

- Todo cambio nuevo va en una rama con PR, nunca subido directo a `main`.
- Al subir por la web, cambia el mensaje "Add files via upload" por uno que diga qué
  hiciste, por ejemplo `Agregar pruebas automáticas del Pong final (#ISSUE7)`.
- En la descripción del PR escribe `Closes #ISSUE7` para que el issue se cierre solo al fusionar.
- Mueve la tarjeta del Project a Done cuando se fusione.
