# Pong integrado para la consola FPGBC (`video_scene` 15 × 15 + EEPROM + Red + Audio)

Esta carpeta contiene la versión de **Pong** adaptada al SoC oficial de [`FPGBC_digital_UN`](https://github.com/digital-un-2026-2/FPGBC_digital_UN) usando el motor gráfico oficial **`video_scene`** (`soc/FPGBC_pantalla`) sin duplicar hardware ni modificar la lógica portable de PC/GBDK en `Juegos/Pong/`.

## Archivos de esta carpeta

| Archivo | Propósito |
| :--- | :--- |
| `game.c` | Lógica de Pong integrada con el diseño multi-fila del juego (menú principal con barra de usuario y `WINS`, teclado `6 × 6`, pantalla `TOP 3`, selector de rival `1 VS 1 LOCAL`, pantalla `CONECTANDO...` y marcador de 2 filas) conectada a la EEPROM oficial de `lib_unal`. |
| `hal_scene.c` | Capa HAL sobre el motor `video_scene` (`gfx.h`): rejilla HUD completa `15 × 15` con envío diferencial por celda, fondo dinámico `24 × 24` RGB888 (paleta azul oscuro para menú y cancha), 3 sprites dinámicos `16 × 16`, carga dinámica de fuente y botones físicos con antirrebote de 2 cuadros. |
| `scene_hud.h` | Interfaz interna entre `game.c` y `hal_scene.c` para escribir en la rejilla `15 × 15` y alternar el fondo entre menú (`SCENE_BG_MENU`) y cancha (`SCENE_BG_FIELD`). |

Los archivos comunes (`main.c`, `link.c`, `sound.c`, `tiles.c` y cabeceras `hal.h`/`link.h`/`sound.h`/`tiles.h`) se siguen tomando directamente desde `Juegos/Pong/` sin duplicarlos.

## Integración con los periféricos oficiales de `FPGBC_digital_UN`

1. **Pantalla (`soc/FPGBC_pantalla`, `--video scene`):**
   - Usa la extensión multi-fila **`15 × 15`** de `hud_layer.v` (`gfx_hud_putc_at` / `gfx_hud_clear_all`) para mostrar menús, teclado `6 × 6`, tabla `TOP 3` y marcador superior de 2 filas directamente sobre el panel MIPI DSI de `720 × 720`.
   - En `hal_init()` espera a que finalice el arranque del panel (`gfx_wait_panel_ready()`), carga los patrones de raqueta/pelota (`gfx_pattern_load()`), dibuja proceduralmente el fondo `24 × 24` (`gfx_bg_set_pixel()`) y convierte los tiles 2bpp de `game_tiles` en glifos del HUD más los símbolos auxiliares `:`, `-`, `!`, `.`, `+`, `?`, `/`.
   - Sincroniza cada cuadro al VSync (~63 Hz) con `gfx_commit(true)`.

2. **Persistencia en EEPROM (`soc/FPGBC_eeprom` + `firmware/lib_unal/`):**
   - Protegida bajo `#ifdef EEPROM_I2C_BASE` (`0x80450000`), así el juego sigue funcionando en RAM si el SoC se compila sin EEPROM.
   - Usa los drivers oficiales **`eeprom_perfil.h`** (3 ranuras persistentes de jugador con nombre de hasta 7 caracteres y contador de victorias) y **`eeprom_scores.h`** (tabla `TOP 3` ordenada sin duplicar el nombre del mismo jugador).
   - Al arrancar (`game_init()`) inicializa y carga los perfiles en RAM; al finalizar una partida (`ST_OVER`, una sola vez por partida) registra la victoria del jugador ganador en su perfil y actualiza el `TOP 3`.

3. **Multijugador `1 VS 1 CABLE` (`soc/FPGBC_red`):**
   - Conserva el protocolo de paquetes de `Juegos/Pong/src/link.c` (`LINK_HOLA`, `LINK_BOTONES`, `LINK_ESTADO`).
   - Al compilar desde `FPGBC_digital_UN/firmware/pong/`, `soc/FPGBC_red/firmware/uart_link.c` se enlaza con `-DUART_LINK_WRAP` y `-Wl,--wrap=hal_link_send -Wl,--wrap=hal_link_recv` para usar la UART 8N1 en Verilog a 38400 baudios por el puerto GB Link.

4. **Sonido y volumen (`soc/FPGBC_sonido`):**
   - Al compilar con `-DUSE_SOUND` desde `FPGBC_digital_UN/firmware/pong/`, `hal_audio.c` enlaza `hal_tone()` y `sound_update()` con `AudioAPU` (`TC8002D`) y la rueda física de volumen (`volume_buttons`).

## Pantallas y controles

| Botón | Función |
| :--- | :--- |
| `UP` / `DOWN` | Navegar menús y teclado; mover la raqueta del Jugador 1 |
| `LEFT` / `RIGHT` | Cambiar perfil activo en el título (`USUARIO / SCORE`); mover cursor en el teclado `6 × 6` |
| `START` | Elegir opción, confirmar letra/`BORRAR`/`OK`, sacar la pelota, pausar/continuar y pedir revancha |
| `SELECT` | Volver al menú anterior, cancelar teclado o salir desde pausa/fin de partida |
| `A` / `B` | Mover la raqueta del Jugador 2 en `1 VS 1 LOCAL`; en el teclado `A` confirma y `B` borra una letra |
| `Vol+` / `Vol-` | Subir y bajar el volumen del audio PWM (9 niveles) |

## Requisitos y compilación

- SoC oficial generado en `FPGBC_digital_UN` con `--video scene --integrated-main-ram-size 0` (la PSRAM de 4 MiB es necesaria porque el binario completo con EEPROM + red + audio ocupa ~21.7 KiB, superando los 16 KiB de RAM integrada). Añadir `--link` para el bitstream de consola con `1 VS 1 CABLE`.
- `soc/FPGBC_pantalla` con soporte de HUD `15 × 15` (`GFX_HUD_ROWS`).

Desde `FPGBC_digital_UN` (dentro de `pixi shell`):

```bash
make -C firmware/pong clean && make -C firmware/pong
```

Esto genera `firmware/pong/pong.bin` (carga por `litex_term`) y `firmware/pong/pong.fbi` (arranque autónomo `flashboot` desde el cartucho).
