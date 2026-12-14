# Señales que recibe y entrega el juego (Pong en la consola FemtoRV)

Este documento fija la **interfaz del juego**: qué entra, qué sale, por dónde y con qué
formato. Sirve como contrato entre el equipo de juego, arquitectura (SoC y pantalla) y cartucho.

Las direcciones y periféricos corresponden al SoC oficial LiteX de **`FPGBC_digital_UN`** (`soc/FPGBC_unal_target.py --video scene --link --integrated-main-ram-size 0`), que integra CPU `FemtoRVIntermissumIRQ`, PSRAM de 4 MiB, `FPGBC_pantalla` (`video_scene` `15 × 15`), `FPGBC_red` (`Link32Host`), `FPGBC_eeprom` (`ST24C04`), `FPGBC_sonido` (`AudioAPU`) y `FPGBC_cartucho`.

*(Nota: la PPU `160 × 144` y el SoC standalone de `RISCV-FEMTO/rtl/soc_pong_dual/` fueron una versión en Verilog utilizada únicamente para simulaciones en PC antes de pasar a las pruebas físicas; no forman parte del hardware final de la consola.)*

## 1. Caja negra

```
                      ┌──────────────────────────────────────────────────┐
  8 botones ─────────►│                                                  │────► Pantalla: 3 sprites + HUD 15×15 + fondo 24×24 (video_scene)
  GB Link RX (38400) ►│                  JUEGO (Pong)                    │────► GB Link TX (38400): paquetes 1 VS 1 (FPGBC_red / Link32Host)
  EEPROM ST24C04 I2C ◄►│   corre en FemtoRV32 LiteX, desde PSRAM 4 MiB   │────► Sonido: AudioAPU / TC8002D (pines 56, 57, 58)
  Estado del panel ──►│                                                  │
  Reloj de cuadro ───►│                                                  │
                      └──────────────────────────────────────────────────┘
                        ▲ al encender: la BIOS LiteX arranca pong.fbi desde el CARTUCHO (0x2000_0000)
```

| # | Señal | Sentido | Origen o destino | Forma |
|---|---|---|---|---|
| E1 | Botones A, B, START, SELECT, ←, →, ↑, ↓ | entra | 8 pulsadores de la consola (`game_buttons`) | nivel, activo en bajo, antirrebote de 2 cuadros |
| E2 | Byte recibido del otro jugador | entra | **`FPGBC_red` (`Link32Host`, `--link`)** en pin 28 (`SI`) | **8N1, 38400 baudios** (`DIV=1042`, colas 64 B); en desarrollo `--no-link` usa UART LiteX (`115200`) |
| E3 | Panel listo / comando aceptado / cuadro aplicado | entra | `video_scene_status` (`FPGBC_pantalla`) | bits de estado (`INIT_DONE`, `CMD_READY`, `COMMIT_PENDING`) |
| E4 | Ritmo de cuadro | entra | VSync del panel (~63 Hz) | espera bloqueante en `gfx_commit(true)` |
| E5 | Perfiles de usuario y `TOP 3` | entra/sale | **`FPGBC_eeprom` (`ST24C04`, `0x8045_0000`)** en pines 23/24 | I2C vía `lib_unal/{eeprom_perfil.h, eeprom_scores.h}` (3 perfiles + `TOP 3`) |
| S1 | Posición, patrón, color y visibilidad de 3 sprites | sale | `video_scene_sprite_cfg` / `sprite_color` | comando `SET_SPRITE` (raqueta J1, raqueta J2, pelota) |
| S2 | Rejilla HUD multi-fila **`15 × 15`** | sale | `video_scene_hud_cfg` (`gfx_hud_putc_at` / `gfx_hud_clear_all`) | comando `WRITE_HUD` diferencial por celda (menús, teclado `6 × 6`, `TOP 3`, marcador) |
| S3 | Publicar el cuadro | sale | `video_scene_cmd` = `COMMIT` | una vez por cuadro (`gfx_commit(true)`) |
| S4 | Byte enviado al otro jugador | sale | **`FPGBC_red` (`Link32Host`, `--link`)** en pin 27 (`SO`) | **8N1, 38400 baudios** (enlazado vía `-Wl,--wrap=hal_link_send -Wl,--wrap=hal_link_recv`) |
| S5 | Tono (Hz) y volumen | sale | `hal_tone()` (`AudioAPU` / `FPGBC_sonido`) | PWM hacia amplificador `TC8002D` (pines `56` `audio_l`, `57` `audio_r`, `58` `amp_sd`; volumen físico en pines `119` `Vol+` y `121` `Vol-`) |

## 2. Nivel físico (pines de la GW2AR-18)

| Señal | Pin(es) | Nota |
|---|---|---|
| Reloj | 11 | 40 MHz |
| Reset de depuración | 120 | botón de volumen "push", activo en bajo |
| Botones A, B, START, SELECT | 51, 50, 97, 98 | pull-up interno, 0 = presionado |
| Botones →, ↑, ↓, ← | 99, 101, 100, 102 | igual |
| GB Link TX / RX / OE / CLK (`FPGBC_red`) | 27 / 28 / 29 / 30 | `LVCMOS33`; cable 1 VS 1 cruza `2 ↔ 3` y une `GND` (no unir VCC); `clk_oe` (29) habilitado por `Link32Host` cuando `role != 0` |
| EEPROM ST24C04 I2C (`FPGBC_eeprom`) | 23 (`SDA`) / 24 (`SCL`) | `LVCMOS33`, bus I2C en `EEPROM_I2C_BASE = 0x8045_0000` |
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
| `link32_*` (`--link`) | `CSR_LINK32_BASE` | L/E | `role`, `tx_data`, `rx_data`, `cmd`, `status` (`FPGBC_red` a **38400 baudios**, enlazado vía `uart_link.c` y `--wrap`) |
| `uart_rxtx` (`--no-link`) | `CSR_UART_BASE` | L/E | UART estándar de desarrollo de LiteX (**115200 baudios**, `litex_term`) |
| `eeprom_i2c` | `0x8045_0000` | L/E | Controlador I2C `ST24C04` (`FPGBC_eeprom`), usado por `lib_unal/eeprom_perfil.h` y `eeprom_scores.h` |
| `timer0_*` | `CSR_TIMER0_BASE` | L/E | Temporizador del sistema / BIOS |
| `video_scene_sprite_cfg` | `CSR_VIDEO_SCENE_*` | E | `[1:0]` id, `[3:2]` patrón, `[4]` visible, `[12:5]` x, `[20:13]` y (con signo) |
| `video_scene_sprite_color` | `CSR_VIDEO_SCENE_*` | E | RGB888 |
| `video_scene_hud_cfg` | `CSR_VIDEO_SCENE_*` | E | Celda `(col, fila)` en rejilla **`15 × 15`** + carácter ASCII (`gfx_hud_putc_at`) |
| `video_scene_mem_addr` | `CSR_VIDEO_SCENE_*` | E | `[9:0]` dirección: patrón (`0..23`), fondo (`0..575`) o fuente (`0..1023`) |
| `video_scene_mem_data` | `CSR_VIDEO_SCENE_*` | E | `[7:0]` fila 1bpp (patrón/fuente) o `[23:0]` RGB888 (fondo) |
| `video_scene_cmd` | `CSR_VIDEO_SCENE_*` | E | `1` COMMIT, `2` WRITE_HUD, `3` SET_SPRITE, `4` WRITE_PAT, `5` WRITE_BG, `6` WRITE_FONT |
| `video_scene_status` | `CSR_VIDEO_SCENE_*` | L | `[0]` panel listo, `[4]` cmd_ready, `[5]` commit pendiente |
| `audio_*` | `CSR_AUDIO_BASE` | L/E | Generador PWM `AudioAPU` (`FPGBC_sonido` -> `TC8002D`) |

*(\*Las direcciones CSR exactas se resuelven automáticamente vía `<generated/csr.h>` según el SoC sintetizado en `FPGBC_digital_UN`.)*

**Mapa de memoria y tamaño del binario:**
- ROM/BIOS: `0x0000_0000`, SRAM: `0x0100_0000` (8 KiB: variables y pila), Cartucho Flash: `0x2000_0000` (8 MiB, `FLASH_BOOT_ADDRESS`), EEPROM I2C: `0x8045_0000` (4 KiB), FRAM Cartucho: `0x9000_0000` (128 KiB).
- **`main_ram` (`0x4000_0000`):** El Pong inicial (solo código C básico sin EEPROM, red, sonido ni HUD multi-fila) pesaba `~13.2–14 KiB` y cabía en `16 KiB` de RAM integrada. Al integrar HUD `15 × 15`, EEPROM (`lib_unal`), red (`FPGBC_red`) y audio (`FPGBC_sonido`), el binario final pesa **`~21.7 KiB`**, por lo que en el SoC oficial se utiliza la **PSRAM de `4 MiB`** (`--integrated-main-ram-size 0`).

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
| `hal_set_bg(tx, ty, tile)` / `scene_hud_*` | sale | escribe texto en la rejilla multi-fila **`15 × 15`** del HUD con envío diferencial por celda y alterna fondo de menú/cancha |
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
| `'S'` estado | maestro → esclavo | `[0]` estado, `[1]` y J1, `[2]` y J2, `[3]` x pelota + 32, `[4]` y pelota + 32, `[5]` puntos J1, `[6]` puntos J2, `[7]` efectos (bit0 tiembla J1, bit1 tiembla J2, bit2 pelota parpadea), `[8]` secuencia, `[9]` evento de sonido (`0` o `id+1`) | cada cuadro |

Sin paquetes válidos durante 120 cuadros (~2 s) se muestra `"SIN CONEXION"`.

**Aclaración sobre velocidades UART del proyecto:**
- **`38400 baudios` (oficial final):** velocidad del periférico **`FPGBC_red` (`Link32Host`, `--link`)** en las consolas físicas FPGBC.
- **`115200 baudios` (desarrollo LiteX):** velocidad estándar de la UART interna de LiteX (`litex_term`, `--no-link`), usada para carga por cable y pruebas tempranas antes de integrar `FPGBC_red`.
- **`57600 baudios` (simulación PC previa):** velocidad del prototipo standalone en Verilog (`pong_soc_dual`) empleado en simulaciones RTL en PC antes de que existiera `FPGBC_red`.

## 7. Persistencia en EEPROM (`FPGBC_eeprom` / `lib_unal`)

En `RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c` la persistencia está protegida bajo `#ifdef EEPROM_I2C_BASE` (`0x8045_0000`, ST24C04 en pines `23` `SDA` y `24` `SCL`) y utiliza directamente los drivers oficiales de `FPGBC_digital_UN/firmware/lib_unal/`:
- **`eeprom_perfil.h`:** gestiona hasta **3 perfiles independientes** (nombre de hasta 7 caracteres y contador de victorias). Al arrancar (`game_init()`) carga los perfiles; al crear usuario en el teclado `6 × 6` o al ganar una partida (`ST_OVER`, una sola vez por partida) guarda los cambios en EEPROM.
- **`eeprom_scores.h`:** mantiene la tabla **`TOP 3`** ordenada sin duplicar el nombre del mismo jugador.
- Cada consola gestiona únicamente su propia EEPROM local (no se transmiten datos de EEPROM por el cable GB Link).

## 8. Arranque en la consola oficial

En el SoC oficial (`FPGBC_digital_UN/soc/FPGBC_unal_target.py`), la BIOS de LiteX arranca automáticamente la imagen **`pong.fbi`** desde `FLASH_BOOT_ADDRESS = 0x2000_0000` (copiándola a la PSRAM de `4 MiB` en `0x4000_0000`). *(El mecanismo anterior `cart_boot.S` + descriptor `"FRV1"` en `RISCV-FEMTO/firmware/consola_cart_boot/cart_boot/` se conserva como etapa previa de integración local.)*
