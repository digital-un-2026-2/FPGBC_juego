# Señales que recibe y entrega el juego (Pong en la consola FemtoRV)

Este documento fija la **interfaz del juego**: qué entra, qué sale, por dónde y con qué
formato. Sirve como contrato entre el equipo de juego, arquitectura (SoC y pantalla) y cartucho.

Las direcciones salen del SoC generado por `soc/consola_target.py`, con las opciones por defecto
(`build/consola/software/include/generated/csr.h` y `mem.h`).

## 1. Caja negra

```
                      ┌──────────────────────────────────────────┐
  8 botones ─────────►│                                          │────► Pantalla: 3 sprites + HUD (video_scene)
  UART RX (GB Link) ─►│              JUEGO (Pong)                │────► UART TX (GB Link): paquetes 1 VS 1
  Estado del panel ──►│   corre en la FemtoRV, desde main_ram    │────► Sonido: AudioAPU / TC8002D (pines 56, 57, 58)
  Reloj de cuadro ───►│                                          │
                      └──────────────────────────────────────────┘
                        ▲ al encender: el juego llega desde el CARTUCHO (cart_boot lo copia a la RAM)
```

| # | Señal | Sentido | Origen o destino | Forma |
|---|---|---|---|---|
| E1 | Botones A, B, START, SELECT, ←, →, ↑, ↓ | entra | 8 pulsadores de la consola | nivel, activo en bajo, con IRQ por cambio |
| E2 | Byte recibido del otro jugador | entra | UART del GB Link (pin 28 = Serial In) | 8N1, 115200 baudios, IRQ |
| E3 | Panel listo / comando aceptado / cuadro aplicado | entra | `video_scene_status` | bits de estado |
| E4 | Ritmo de cuadro | entra | VSync del panel (~63 Hz), o `timer0` a 60 Hz si no hay panel | espera bloqueante en `gfx_commit(true)` |
| S1 | Posición, patrón, color y visibilidad de 3 sprites | sale | `video_scene_sprite_cfg` / `sprite_color` | comando SET_SPRITE |
| S2 | 15 caracteres del HUD | sale | `video_scene_hud_cfg` | comando WRITE_HUD |
| S3 | Publicar el cuadro | sale | `video_scene_cmd` = COMMIT | una vez por cuadro |
| S4 | Byte enviado al otro jugador | sale | UART del GB Link (pin 27 = Serial Out) | 8N1, 115200 baudios |
| S5 | Tono (Hz) | sale | `hal_tone()` (`AudioAPU` / `FPGBC_sonido`) | PWM hacia amplificador `TC8002D` (pines `56` `audio_l`, `57` `audio_r`, `58` `amp_sd`; volumen físico en pines `119` `Vol+` y `121` `Vol-`) |

## 2. Nivel físico (pines de la GW2AR-18)

| Señal | Pin(es) | Nota |
|---|---|---|
| Reloj | 11 | 40 MHz |
| Reset de depuración | 120 | botón de volumen "push", activo en bajo |
| Botones A, B, START, SELECT | 51, 50, 97, 98 | pull-up interno, 0 = presionado |
| Botones →, ↑, ↓, ← | 99, 101, 100, 102 | igual |
| UART TX / RX (GB Link) | 27 / 28 | el cable 1 VS 1 cruza TX ↔ RX y une tierras |
| Pantalla MIPI DSI | 112-117 (HS), 122-128 (LP), 26 (reset), 46-47 (backlight) | los maneja `video_scene`, el juego no los toca |
| Cartucho A0-A15 | 64-72, 76, 78-80, 82-84 | solo los usa `cart_boot` al arrancar |
| Cartucho D0-D7 | 45 … 38 | **por confirmar el orden** con `cart_test` |
| Cartucho /WR, /RD, /CS, CLK | 61, 62, 63, 60 | |
| OE (control) / DIR (datos) | 48 / 59 | DIR = 1 lee del cartucho |
| Audio PWM (`audio_l`, `audio_r`, `amp_sd`) | 56, 57, 58 | `LVCMOS33`, amplificador `TC8002D` (`FPGBC_sonido`, `amp_sd = 0` activo) |
| Botones de volumen (`Vol+`, `Vol-`) | 119, 121 | `LVCMOS25`, pull-up interno, activos en bajo |

## 3. Nivel de registros (lo que ve la CPU)

`CSR_BASE = 0x8200_0000`. Todos son de 32 bits.

| Registro | Dirección | Acceso | Uso en el juego |
|---|---|---|---|
| `game_buttons_in` | 0x8200_1800 | L | bits: 0 A, 1 B, 2 START, 3 SELECT, 4 →, 5 ↑, 6 ↓, 7 ← (0 = presionado) |
| `game_buttons_ev_*` | 0x8200_180C… | L/E | IRQ de botones (línea 2); el Pong lee por *polling* una vez por cuadro |
| `uart_rxtx` | 0x8200_3000 | L/E | byte del enlace; la librería `uart_read()` / `uart_write()` usa IRQ (línea 0) y colas |
| `uart_rxempty` / `txfull` | 0x8200_3008 / 3004 | L | `hal_link_recv()` devuelve -1 si no hay nada; nunca espera |
| `timer0_*` | 0x8200_2800… | L/E | ritmo de 60 Hz sin panel (línea 1) |
| `video_scene_sprite_cfg` | 0x8200_3000* | E | `[1:0]` id, `[3:2]` patrón, `[4]` visible, `[12:5]` x, `[20:13]` y (con signo) |
| `video_scene_sprite_color` | 0x8200_3004* | E | RGB888 |
| `video_scene_hud_cfg` | 0x8200_3008* | E | `[3:0]` columna 0-14, `[11:4]` ASCII |
| `video_scene_mem_addr` | 0x8200_300C* | E | `[9:0]` dirección: patrón (`0..23`), fondo (`0..575`) o fuente (`0..1023`) |
| `video_scene_mem_data` | 0x8200_3010* | E | `[7:0]` fila 1bpp (patrón/fuente) o `[23:0]` RGB888 (fondo) |
| `video_scene_cmd` | 0x8200_3014* | E | `1` COMMIT, `2` WRITE_HUD, `3` SET_SPRITE, `4` WRITE_PAT, `5` WRITE_BG, `6` WRITE_FONT |
| `video_scene_status` | 0x8200_3018* | L | `[0]` panel listo, `[4]` cmd_ready, `[5]` commit pendiente |
| `cart_config` | 0x8200_0000 | L/E | `[7:0]` t_acc, `[8]` invertir D0..D7 (solo target `consola_target.py`) |

*(\*Las direcciones exactas de `video_scene_*` se resuelven automáticamente vía `<generated/csr.h>` según el orden de CSRs del SoC sintetizado.)*

Mapa de memoria: ROM/BIOS `0x0000_0000` (128 KB), SRAM `0x0100_0000` (8 KB: variables y pila),
main_ram `0x4000_0000` (16 KB: código del juego, o 4 MB de PSRAM con `--integrated-main-ram-size 0`),
cartucho `0x2000_0000` (64 KB).

## 4. Nivel del juego (`hal.h`)

| Función | Entra/sale | Contrato |
|---|---|---|
| `hal_init()` | inicializa | espera `gfx_wait_panel_ready()`, carga patrones de sprite (`gfx_pattern_load`) y fondo `24×24` (`gfx_bg_set_pixel`), oculta sprites y limpia HUD |
| `hal_load_tiles(first, count, data)` | sale | limpia la fuente (`gfx_font_clear`) y carga los glifos del HUD (`0–9`, `A–Z`, `>`, `:`, `-`, `!`, `.`) convirtiendo `game_tiles` de 2bpp a 1bpp |
| `hal_buttons()` | entra | máscara con 1 = presionado: `BTN_UP 0x01, DOWN 0x02, LEFT 0x04, RIGHT 0x08, A 0x10, B 0x20, START 0x40, SELECT 0x80` |
| `hal_link_recv()` | entra | siguiente byte (0-255) o -1; no bloquea |
| `hal_link_send(b)` | sale | encola un byte |
| `hal_set_sprite(id, x, y, tile)` | sale | coordenadas de juego (160x144). Ids usados: 0 = raqueta J1, 4 = raqueta J2, 8 = pelota (1-3 y 5-7 se ignoran) |
| `hal_hide_sprite(id)` | sale | oculta |
| `hal_set_bg(tx, ty, tile)` | sale | texto en mapa 20x18; el HAL muestra una fila en el HUD |
| `hal_tone(hz)` | sale | 0 = silencio; enlazado a `AudioAPU` (`TC8002D`, pines 56/57/58) vía `hal_audio.c` con `-DUSE_SOUND` |
| `hal_frame()` | sincroniza | publica todo y espera el siguiente cuadro |

Conversión a la pantalla (en `hal_scene.c`): `x_pantalla = 20 + x/2`, `y_pantalla = 28 + y/2`.

## 5. Ciclo de un cuadro (~15,9 ms)

```
leer botones (E1) ─► leer paquetes del enlace (E2) ─► actualizar física y marcador
   ─► (maestro) enviar estado / (esclavo) enviar botones (S4)
   ─► mover 3 sprites (S1) y, si cambió el texto, el HUD (S2)
   ─► gfx_commit(true) (S3): el hardware aplica todo junto en el VSync y el juego espera (E4)
```

## 6. Protocolo 1 VS 1 por el cable (E2 / S4)

Paquete: `0x5A | tipo | datos | suma`, con suma = 8 bits de (tipo + datos). Si la suma no cuadra,
el paquete se descarta y el receptor busca el siguiente `0x5A`.

| Tipo | Quién lo manda | Datos | Cuándo |
|---|---|---|---|
| `'H'` hola | ambos | 2 bytes: id aleatorio | 8 veces por segundo mientras buscan pareja; el id mayor es el **maestro** |
| `'I'` botones | esclavo → maestro | `[0]` secuencia, `[1]` máscara de botones | cada cuadro |
| `'S'` estado | maestro → esclavo | `[0]` estado, `[1]` y J1, `[2]` y J2, `[3]` x pelota + 32, `[4]` y pelota + 32, `[5]` puntos J1, `[6]` puntos J2, `[7]` efectos (bit0 tiembla J1, bit1 tiembla J2, bit2 pelota parpadea), `[8]` secuencia, `[9]` libre | cada cuadro |

Sin paquetes válidos durante 120 cuadros (~2 s) se muestra "SIN CONEXION".
El mismo UART es la consola de `litex_term`: al jugar 1 VS 1 no se debe usar `printf`.
Los mensajes de la BIOS al arrancar llegan como basura al otro lado y el protocolo los descarta.

## 7. Arranque (una sola vez, antes del juego)

BIOS (espera `litex_term`) → salta a `0x2000_0000` → `cart_boot` lee el descriptor en `0x0150`
(`"FRV1"`, tamaño, destino, entrada) → copia el juego desde `0x0200` del cartucho a `main_ram`
(cambiando el banco del MBC5 con escrituras en `0x2000` / `0x3000` si pasa de 32 KB) → salta al juego.
