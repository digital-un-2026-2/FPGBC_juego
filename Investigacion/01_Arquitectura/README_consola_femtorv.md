# Consola FPGBC con FemtoRV: SoC oficial LiteX e integración final

> **Estado actualizado (versión oficial en `FPGBC_digital_UN`):**  
> Actualmente el SoC oficial completo se construye directamente desde [`FPGBC_digital_UN`](https://github.com/digital-un-2026-2/FPGBC_digital_UN) (`python3 soc/FPGBC_unal_target.py --video scene --link --integrated-main-ram-size 0 --build --flash`), integrando todos los periféricos oficiales sin duplicar hardware: CPU `FemtoRVIntermissumIRQ`, **PSRAM de 4 MiB** (para el binario completo de Pong de **`~21.7 KiB`**), pantalla `video_scene` **`15 × 15`** (`FPGBC_pantalla`), red `Link32Host` a **`38400 baudios`** (`FPGBC_red`), EEPROM `ST24C04` en **`0x8045_0000`** pines `23`/`24` (`FPGBC_eeprom` + `lib_unal`), audio `AudioAPU` pines `56–58`/`119`/`121` (`FPGBC_sonido`) y arranque `flashboot` de `pong.fbi` (`FPGBC_cartucho`).  
> El target `consola_target.py` + `cart_boot.S` documentado abajo corresponde a la **etapa intermedia previa** (cuando el juego básico ocupaba ~13.2 KiB en 16 KiB de RAM integrada).

Esta carpeta convierte el SoC oficial de **FPGBC_digital_UN** en una consola:
al encenderla, la FemtoRV lee el juego del **cartucho**, lo copia a la RAM y
lo ejecuta en la pantalla MIPI. Mientras se desarrolla, el mismo juego se
carga en segundos con `litex_term`, sin sintetizar ni quemar nada.

No modifica ningún archivo de FPGBC_digital_UN: lo importa.

```
                 ┌──────────────── SoC oficial (FPGBC_unal_target.py) ───────────────┐
  botones ──────►│ game_buttons (IRQ)                                                 │
  GB Link ◄─────►│ UART  ◄── litex_term / 1 VS 1        FemtoRV32 intermissum (IRQ)   │
  pantalla ◄─────│ video_scene (3 sprites + HUD + fondo)      │ Wishbone               │
                 │ ROM: BIOS LiteX   SRAM 8 KB   main_ram 16 KB (o PSRAM 4 MB)        │
                 └───────────────────────────────────────────┼────────────────────────┘
                     NUEVO (consola_target.py + cartucho.py) │ 0x2000_0000 (64 KB)
                                                   ┌─────────▼─────────┐
                                                   │ cart_bus_wb.v     │──► A0-A15, D0-D7, /RD, /WR, /CS, DIR
                                                   │ control + datapath│      (cartucho EverSave MBC5)
                                                   └───────────────────┘
```

## Cómo arranca

1. La BIOS de LiteX espera un momento por `litex_term` (serialboot).
2. Si nadie manda un programa, salta a `0x2000_0000` (`ROM_BOOT_ADDRESS`): el inicio del cartucho.
3. Allí está `cart_boot` (156 bytes): revisa el descriptor `FRV1`, copia el juego a `main_ram`
   (cambia de banco del MBC5 cada 16 KB si hace falta) y salta a él.
4. El juego corre desde la RAM a velocidad normal (no XIP).

## Carpetas

| Carpeta | Qué hay |
|---|---|
| `soc/consola_target.py` | Target LiteX: SoC oficial + cartucho + ROMs del juego |
| `soc/cartucho.py` | Periférico LiteX (pines del cartucho, CSR `cart_config`) |
| `soc/rtl/cart_bus_*.v` | Puente Wishbone → cartucho: `cart_bus_wb` (cableado), `cart_bus_control` (Moore), `cart_bus_datapath` |
| `soc/tb/tb_cart_bus.v` | Prueba corta (10 µs simulados) del puente |
| `soc/roms_pong/` | ROMs gráficas del Pong (raqueta, pelota, fuente A-Z, cancha) y su generador |
| `firmware/cart_boot/` | Arranque desde el cartucho + `empaquetar_cartucho.py` |
| `firmware/pong/` | Pong (usa `../../../pongv2/game.c` sin copiarlo) + `hal_scene.c` |
| `firmware/cart_test/` | Diagnóstico: cabecera, orden de bits D0..D7, tiempo de acceso |

## Uso

Repositorios lado a lado (`~/FPGBC_digital_UN` y `~/FPGBC_juego`). Todo dentro de `pixi shell` de FPGBC_digital_UN.

```bash
cd ~/FPGBC_juego/consola_femtorv

# 1. SoC (solo cuando cambie el hardware o las ROMs gráficas)
python3 soc/consola_target.py --build --load

# 2. Diagnóstico del cartucho (una vez, con un cartucho ya quemado puesto)
cd firmware/cart_test && make && litex_term /dev/ttyUSB0 --kernel=cart_test.bin

# 3. Pong cargado por cable (desarrollo, segundos)
cd ../pong && make && litex_term /dev/ttyUSB0 --kernel=pong.bin

# 4. Pong en el cartucho
make cartucho                    # -> pong_cartucho.gb (32 KB)
python3 ../../../Quemador/pc/fpgbc_cart.py --port /dev/ttyUSB0 burn pong_cartucho.gb   # con el bitstream del quemador cargado
# volver a cargar la consola (paso 1) y reiniciar: arranca solo
```

Opciones del target: `--cart-invertir` (si `cart_test` dice que D0..D7 están al revés),
`--cart-t-acc N` (espera por byte, 25 ns c/u), `--integrated-main-ram-size 0` (PSRAM de 4 MB para juegos
grandes), `--sin-arranque-cartucho`, `--roms ''` (ROMs originales de FPGBC_pantalla).

## Pong en la pantalla oficial (`FPGBC_pantalla`)

`video_scene` ofrece 3 sprites dinámicos de `16 × 16`, un fondo dinámico de `24 × 24` RGB888 y una **rejilla HUD multi-fila de `15 × 15`**, todos recargables dinámicamente desde C (`gfx.h`). `hal_scene.c` y `game.c` (`RISCV-FEMTO/firmware/consola_cart_boot/pong/`) aprovechan directamente este controlador oficial:

- **Inicialización (`hal_init()` + `hal_load_tiles()`):** espera a que el panel esté listo (`gfx_wait_panel_ready()`), carga dinámicamente los patrones de raqueta y pelota (`gfx_pattern_load()`), dibuja proceduralmente el fondo `24 × 24` (`gfx_bg_set_pixel()`, alternando modo menú y cancha) y convierte los tiles 2bpp de `game_tiles` para cargar la fuente del HUD (`gfx_font_clear()` + `gfx_font_load_glyph()` más símbolos auxiliares). Con esto el bitstream es genérico y no necesita sintetizarse con `roms_pong/`.
- El campo se dibuja a la mitad (`80 × 72`) en `(20, 28)`: la raqueta de `8 × 32` queda en `4 × 16`, justo un sprite.
- Raqueta J1 = sprite 0, raqueta J2 = sprite 1, pelota = sprite 2.
- **HUD multi-fila `15 × 15` (`scene_hud.h`):** dibuja menús completos, barra de usuario y `WINS` (conectada a la EEPROM oficial `lib_unal` en `0x8045_0000`), teclado virtual `6 × 6`, tabla `TOP 3` y marcador superior de 2 filas mediante envío diferencial por celda (`gfx_hud_putc_at` / `gfx_hud_clear_all`).
- *(Nota: la PPU `160 × 144` en `RISCV-FEMTO/rtl/soc_pong_dual/` fue únicamente un prototipo en Verilog para simulaciones en PC antes de pasar a las pruebas físicas sobre `video_scene`.)*

Consulta más detalles en [`RISCV-FEMTO/firmware/consola_cart_boot/pong/README.md`](../../RISCV-FEMTO/firmware/consola_cart_boot/pong/README.md).

## Verificado

- **Pruebas automáticas del Pong final (`RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas/`):** 23 de 23 pruebas superadas (IA, rebotes, EEPROM + `TOP 3`, teclado, `1 VS 1 LOCAL`, `1 VS 1 CABLE`, casos límite, desconexión/ruido/eco, fallos EEPROM y estrés de 50 000 cuadros).
- **Validación física en placa FPGBC:** ejecución verificada en hardware real (pantalla MIPI DSI, controles físicos, enlace `1 VS 1` entre dos consolas por GB Link y persistencia en EEPROM).
- **Puente previo `tb_cart_bus`:** verificado en simulación (lecturas, banco MBC5, escritura en RAM, bits invertidos sin contención).
