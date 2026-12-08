# Consola FPGBC con FemtoRV: SoC oficial + cartucho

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

## Pong en la pantalla oficial

`video_scene` tiene 3 sprites de 16×16, un HUD de 15 letras y un fondo de 24×24, todos recargables dinámicamente desde C. `hal_scene.c` traduce lo que pide `game.c` (pantalla 160×144 con tiles):

- **Inicialización (`hal_init()` + `hal_load_tiles()`):** espera a que el panel esté listo (`gfx_wait_panel_ready()`), carga dinámicamente los patrones de raqueta y pelota (`gfx_pattern_load()`), dibuja la cancha en el fondo `24×24` (`gfx_bg_set_pixel()`) y convierte los tiles 2bpp de `game_tiles` para cargar la fuente completa del HUD (`gfx_font_clear()` + `gfx_font_load_glyph()`). Con esto el bitstream de la consola es genérico y no necesita sintetizarse con `roms_pong/`.
- El campo se dibuja a la mitad (80×72) en `(20, 28)`: la raqueta de 8×32 queda en 4×16, justo un sprite.
- Raqueta J1 = sprite 0, raqueta J2 = sprite 1, pelota = sprite 2.
- El texto que `game.c` pone en el mapa de tiles sale en el HUD: la opción con el cursor del menú; si no
  hay, el mensaje (PAUSA, GANASTE...); si no, el marcador.

Consulta más detalles en [`RISCV-FEMTO/firmware/consola_cart_boot/pong/README.md`](../../RISCV-FEMTO/firmware/consola_cart_boot/pong/README.md).

## Verificado y pendiente

Verificado en la nube: `tb_cart_bus` (lecturas, banco MBC5, escritura en RAM, bits invertidos; sin
contención en el bus), el SoC se genera con LiteX y sintetiza con Yosys (`synth_gowin`: ~4.100 LUT,
24 BSRAM, 8 IOBUF del bus de datos), BIOS + `pong.bin` (13,2 KB, cabe en los 16 KB) + `cart_test.bin`
compilan, y `cart_boot` copia bien un juego de 13 KB y otro de 70 KB (4 bancos) en un emulador RV32I.

Pendiente en la placa: place & route con el nextpnr parcheado del equipo de arquitectura, orden de
D0..D7 (el CSV de pines dice D0 en el pin 38 y la calculadora usa el 45; `cart_test` lo resuelve),
polaridad de DIR al escribir (se supone 0 = FPGA → cartucho), y el `t_acc` real.
