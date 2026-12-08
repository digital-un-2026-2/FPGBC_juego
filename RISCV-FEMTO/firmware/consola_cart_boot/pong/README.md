# HAL de Pong para `video_scene` (`hal_scene.c`)

Esta carpeta adapta la lógica portátil de Pong (`Juegos/Pong/src/game.c`, `link.c`, `main.c` y `assets/tiles.c`) al motor gráfico **`video_scene`** (`VideoSceneMIPIDSIPHY`) del SoC oficial de la consola **FPGBC** (`FPGBC_digital_UN`).

## Carga dinámica de recursos gráficos

A partir de esta versión, **el binario del juego es completamente autónomo respecto a los gráficos**: ya no requiere sintetizar la FPGA con ROMs `.hex` personalizadas por juego (`--scene-roms` / `roms_pong/`). Al arrancar, `hal_scene.c` carga los tres recursos directamente en las memorias internas de `video_scene` mediante la API extendida de `gfx.h`:

1. **Espera de panel (`hal_init()`):** llama a `gfx_wait_panel_ready()` para asegurar que la secuencia LPDT del LCD haya finalizado antes de enviar comandos de escena o `gfx_commit(true)` (esencial cuando el juego arranca automáticamente desde el cartucho).
2. **Patrones de sprite (`cargar_graficos_pong()` en `hal_init()`):**
   - `GFX_PAT_INVADER` (`0`) y `GFX_PAT_CANNON` (`2`): patrón de raqueta (`8 × 8` bits con `0xC0` en todas las filas → `4 × 16` píxeles lógicos).
   - `GFX_PAT_SAUCER` (`1`): patrón de pelota (`0xC0, 0xC0, 0, 0, 0, 0, 0, 0` → `4 × 4` píxeles lógicos).
   - Se cargan mediante `gfx_pattern_load()`.
3. **Fondo de la cancha (`cargar_graficos_pong()` en `hal_init()`):**
   - Genera proceduralmente la rejilla `24 × 24` RGB888 con la misma geometría de `roms_pong/generar_roms.py` (evitando tablas de 2,3 KiB en el binario):
     - Exterior: negro (`#000000`).
     - Cancha (`col ∈ [4..19]`, `fila ∈ [7..19]`): verde oscuro (`#0A2A18`).
     - Paredes superior/inferior (`fila = 7` y `19`): gris claro (`#C8C8C8`).
     - Red central punteada (`col = 11`, filas pares): verde claro (`#3C6A4C`).
   - Se escribe píxel a píxel con `gfx_bg_set_pixel()`.
4. **Fuente del HUD (`hal_load_tiles()`):**
   - `game_init()` invoca `hal_load_tiles(0, TILE_COUNT, game_tiles)`.
   - `hal_scene.c` limpia la tabla de glifos (`gfx_font_clear()`), convierte los tiles 2bpp (16 bytes por tile) de `game_tiles` en filas 1bpp (`plano_bajo | plano_alto`) para dígitos `0–9`, letras `A–Z` y el cursor `>`, y los carga con `gfx_font_load_glyph()`.
   - Además carga los glifos auxiliares `:`, `-`, `!` y `.`.

## Mapeo entre `game.c` y `video_scene`

| Elemento en `game.c` | Traducción en `hal_scene.c` |
| :--- | :--- |
| Pantalla lógica `160 × 144` | Rejilla `120 × 120` escalada a la mitad (`80 × 72`) con desplazamiento `(OFS_X = 20, OFS_Y = 28)` |
| Raqueta J1 (`id = 0..3`) | Sprite `0`, patrón `GFX_PAT_INVADER`, color `#50C8FF` (piezas `1..3` ignoradas) |
| Raqueta J2 (`id = 4..7`) | Sprite `1`, patrón `GFX_PAT_INVADER`, color `#FF7850` (piezas `5..7` ignoradas) |
| Pelota (`id = 8`) | Sprite `2`, patrón `GFX_PAT_SAUCER`, color `#FFFFFF` |
| Mapa de texto `20 × 18` | Selección automática de la fila prioritaria (cursor → mensaje de estado → marcador), centrada en las 15 columnas del HUD |
| Botones físicos (`game_buttons_n`) | Activos en bajo con antirrebote de 2 cuadros consecutivos |
| Enlace 1 vs 1 | UART del puerto GB Link (`uart_write` / `uart_read_nonblock`) |
| Sincronización de cuadro | `gfx_commit(true)` (~63 Hz, VSync del panel) |

## Requisitos

- Core `VideoSceneMIPIDSIPHY` y driver `sw/gfx.h` / `sw/gfx.c` de `FPGBC_pantalla` con soporte de carga dinámica (`gfx_pattern_load`, `gfx_bg_set_pixel`, `gfx_font_clear`, `gfx_font_load_glyph`).
- SoC generado con `--video scene` en `FPGBC_digital_UN` (no requiere `--scene-roms`).

## Compilación

Desde `FPGBC_digital_UN/firmware/pong/` (dentro de `pixi shell`):

```bash
make            # genera pong.bin (serial) y pong.fbi (arranque flashboot desde cartucho)
```
