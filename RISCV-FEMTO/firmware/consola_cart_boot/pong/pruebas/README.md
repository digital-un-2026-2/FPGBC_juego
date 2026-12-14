# Pruebas automáticas del Pong final (en el PC)

Estas pruebas ejercitan el **mismo `game.c` que corre en la FPGBC**
(`RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c`), junto con el protocolo de
enlace real (`Juegos/Pong/src/link.c`), el sonido real (`Juegos/Pong/src/sound.c`) y
los drivers oficiales de EEPROM de `lib_unal` (`eeprom_perfil.c`, `eeprom_scores.c`).
Solo se reemplaza lo que toca hardware (pantalla `video_scene`, UART de `FPGBC_red`,
`AudioAPU` e I2C) por una consola de mentira en memoria (`consola_falsa.c`).

No es una simulación RTL: compila y corre las 23 pruebas en un segundo, más o menos.

## Cómo correrlas

Necesita `gcc` y `make` (Linux, WSL o macOS). Con `FPGBC_juego` como submódulo de
`FPGBC_digital_UN` (en `firmware/FPGBC_juego`), basta con:

```bash
cd firmware/FPGBC_juego/RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas
make            # compila y corre; termina con "Resultado: 23 de 23 pruebas pasan"
make detalle    # además dibuja la pantalla HUD 15x15 en algunas pruebas
```

Si `FPGBC_juego` está clonado por separado, se le indica dónde está `lib_unal`:

```bash
make LIB_UNAL_DIR=/ruta/a/FPGBC_digital_UN/firmware
```

`make` devuelve error (código ≠ 0) si alguna prueba falla, así que sirve también
para integración continua.

## Cómo funciona

| Archivo | Qué hace |
|---|---|
| `test_pong.c` | Las 23 pruebas. Cada una aplica un estímulo (botones, cable, EEPROM) y revisa el resultado con `REVISAR(condición, mensaje)`. |
| `consola_falsa.c` | Implementa `hal.h` y `scene_hud.h` en memoria: guarda la rejilla HUD 15×15, los sprites, los tonos, una EEPROM de 256 bytes y un "cable" con cola de bytes. Cuenta las letras que se salen de la rejilla. |
| `envoltura_juego.c` | Incluye `game.c` sin modificarlo y agrega funciones para leer su estado. Con `_Static_assert` verifica que los estados y constantes de `game.c` no hayan cambiado. |
| `renombrar.h` | Compila todo dos veces (consola `a` y consola `b`) para conectar dos consolas por cable dentro del mismo programa. |
| `stub/generated/mem.h` | Sustituye el archivo que genera LiteX: solo define `EEPROM_I2C_BASE`. |

## Casos de prueba

Criterio general: la prueba **pasa** si se cumplen todas sus condiciones. Un cuadro es
una llamada a `game_update()`, o sea 1/60 s en la consola.

| ID | Tipo | Estímulo | Resultado esperado | Criterio de aprobación |
|---|---|---|---|---|
| N1 | Normal | Encender con EEPROM nueva (todo `0xFF`) | Título con `P O N G` y menú; se crea el perfil `JUG1` | `state = ST_TITLE`; perfil 0 = `JUG1` en EEPROM con firma `0xB8` en `0x40`; 0 letras fuera de la rejilla |
| N2 | Normal | `START`, `START` (Contra IA, Normal), `START` (saque) | Cancha, marcador `JUG1 0 - 0 CPU`, la bola se mueve | `ST_SERVE` y después `ST_PLAY`; `ball_x` cambia en 5 cuadros; 3 sprites visibles |
| N3 | Normal | Bola pegada a la raqueta J1 yendo a la izquierda | Rebota | `ball_vx > 0` y `hits = 1` en 1 cuadro |
| N4 | Normal | Bola arriba a la izquierda, lejos de la raqueta | Punto para la CPU | marcador 0-1 en estado y en HUD; `ST_SERVE` |
| N5 | Normal | Marcador 6-0 y la bola pasa la raqueta de la CPU | Fin a 7, `GANASTE!`, victoria guardada, revancha | `ST_OVER`; `victorias = 1` en RAM y EEPROM; TOP 3 = `JUG1 1`; se cuenta una sola vez en 30 cuadros; `START` → 0-0 |
| N6 | Normal | Ganar, apagar y volver a encender conservando la EEPROM; abrir TOP 3 | La victoria persiste | `>JUG1 … WINS:1` en el título; página TOP 3 muestra `1JUG1` |
| N7 | Normal | `START` en juego, esperar 30 cuadros, `START`, `START`+`SELECT` | Pausa, la bola quieta, sigue, vuelve al menú | `ST_PAUSE` con `PAUSA`; posición de la bola igual; `ST_PLAY`; `ST_TITLE` |
| N8 | Normal | `DER` → AGREGAR USR → SI → teclear `MALE` → OK | Nuevo usuario activo | 2 usuarios, activo = `MALE`, ranura 1 de la EEPROM = `MALE` con 0 victorias |
| N9 | Normal | 1 VS 1 → LOCAL → INVITADO; mantener `A` 10 cuadros | Raqueta J2 sube; J1 quieta; nombres completos | `p2_y` baja 20 px; `p1_y` igual; 0 letras fuera de la rejilla |
| N10 | Normal | Dos consolas → 1 VS 1 → CABLE; el esclavo sostiene `UP`, saca; el maestro anota; el maestro pausa | Se conectan, se sincronizan, suena en ambas | Conectan en < 120 cuadros; un maestro y un esclavo; `p2_y` del maestro baja; bola del esclavo a ≤ 5 px de la del maestro; punto 1-0 en el HUD del esclavo; el esclavo emite tonos; pausa llega al esclavo |
| L1 | Límite | Mantener `UP` 100 cuadros y luego `DOWN` 100 | La raqueta se detiene en los bordes | `p1_y = 24` y luego `p1_y = 104` |
| L2 | Límite | Bola contra el techo, el piso y la esquina superior izquierda | Rebota y no sale | `vy` cambia de signo; `24 ≤ ball_y ≤ 128` |
| L3 | Límite | 40 golpes seguidos | Acelera hasta el máximo de la dificultad | `max |vx| = vel_max_bola` (4 en Normal) |
| L4 | Límite | Teclear 9 letras como nombre | Solo se aceptan 7 | nombre = `ABCDEFG` en RAM y EEPROM; 0 letras fuera |
| L5 | Límite | Crear 2 usuarios más (3 llenos) y recorrer con `DER` | Ya no se ofrece agregar | `AGREGAR USR` no aparece en 6 pulsaciones |
| L6 | Límite | Usuario de 7 letras gana 100 partidas | La barra muestra el número completo | 100 victorias; 0 letras fuera de la rejilla |
| E1 | Error | Desconectar el cable a mitad de partida | Ambas consolas lo detectan | `ST_LOST` y `SIN CONEXION!` en ≤ 125 cuadros (≈ 2 s); `SELECT` → título |
| E2 | Error | Bytes basura antes de conectar; paquete con suma mala en juego | Se ignoran | Igual se conectan; marcador y estado no cambian; no se pierde la conexión en 60 cuadros |
| E3 | Error | CABLE sin nadie al otro lado, 300 cuadros | Espera sin bloquearse | `ST_LINK_WAIT` con `CONECTANDO...`; `SELECT` → título |
| E4 | Error | TX unido a RX de la misma consola (eco) | No juega contra sí misma | sigue en `ST_LINK_WAIT` tras 300 cuadros |
| E5 | Error | EEPROM llena de ceros; luego firmas válidas con nombres sin `'\0'` | Se recupera | arranca con `JUG1`; nombres cortados a 7 letras |
| E6 | Error | El I2C no responde (lecturas y escrituras fallan) | El juego funciona sin EEPROM | `ST_TITLE` con `JUG1`; se puede ganar (`victorias = 1` en RAM) |
| F1 | Estrés | 50 000 cuadros (~14 min) con botones al azar (semilla fija) | Nunca se rompe | ningún estado inválido; la bola nunca sale del campo; 0 letras fuera de la rejilla |

## Resultados y defectos encontrados

Con el `game.c` de `main` del 13-dic-2026 (commit de la integración de Pong + EEPROM):
**20 de 23 pasan**. Las 3 que fallan apuntan a dos defectos reales de pantalla:

| Defecto | Prueba que lo detecta | Causa | Corrección |
|---|---|---|---|
| D1. En 1 VS 1 LOCAL contra el invitado, el marcador muestra `INVITAD` | N9 y F1 | `draw_hud()` limita el nombre del J2 a 7 letras para alinearlo a la derecha, pero `INVITADO` tiene 8: se escribe desde la columna 8 y la última letra cae en la columna 15 (no existe) | Limitar a 8 letras: el J1 ocupa como máximo las columnas 0–6 y el J2 las 7–14 |
| D2. Un perfil de 7 letras con 100 o más victorias se ve como `WINS:10` | L6 | `draw_user_wins_row()` necesita 1 + 7 + 5 + 3 = 16 columnas y solo hay 15: el último dígito se pierde | Con 3 dígitos se usa la etiqueta corta `W:` (por ejemplo `>ABCDEFG  W:100`) |

Con la corrección (`correccion_hud.patch`, 2 cambios pequeños en `game.c`):
**23 de 23 pasan**. Las salidas completas están en `resultado_main_13dic.txt` y
`resultado_con_correccion.txt`.

Para comprobar que las pruebas detectan errores de verdad, se dañó el código a propósito
dos veces: al quitar el límite de la raqueta falla L1, y al aceptar paquetes con suma
incorrecta en `link.c` falla E2.

## Qué no cubren (se prueba en la consola)

- El dibujo real en el panel MIPI y el tiempo de cuadro (`hal_scene.c`, `video_scene`).
- La UART en Verilog de `FPGBC_red` y el cable físico (aquí el cable es una cola de bytes).
- El I2C real con la ST24C04 (aquí la EEPROM es un arreglo; su controlador tiene su propio testbench en `Pong_EEPROM_FPGBC/simulacion/eeprom`).
- El arranque desde el cartucho (`pong.fbi` en `0x20000000`).

Para eso está la lista de pruebas en hardware de `PRUEBAS_HARDWARE.md`.
