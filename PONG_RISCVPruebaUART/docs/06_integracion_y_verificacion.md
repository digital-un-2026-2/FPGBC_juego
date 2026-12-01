# Informe Técnico de Integración y Verificación (`PONG_RISCV` en FPGBC)

Este documento consolida la verificación técnica integral del SoC completo `pong_fpgbc_top` sobre **Gowin GW2AR-LV18EQ144PC8/I7** (`GW2AR-18C`), cubriendo los siete ejes críticos solicitados para el sistema de dos consolas Funnyplaying FPGBC con Pong RV32I, PPU hardware 160×144, controlador MIPI DSI 720×720 y comunicación UART 57600 8N1 por GB Link.

---

## 1. Consumo Total de BSRAM (46 Bloques Disponibles) y Recursos FPGA

La síntesis completa con **Yosys 0.52** (`synth_gowin -family gw2a -top pong_fpgbc_top`, **sin** `-nobram` y con `check -assert` = 0 errores) arroja idéntica utilización estructural para ambos firmwares (`player1` y `player2`), con contenidos `INIT_RAM_*` verificados distintos entre consolas:

| Recurso GW2AR-18 | Usado (`pong_fpgbc_top`) | Disponible | Ocupación | Desglose por subsistema |
|---|---:|---:|---:|---|
| **`SP` (BSRAM 16K)** | **16** | — | — | `u_soc.u_bram` (32 KiB: 4 bancos de 8 bits × 8192 palabras) |
| **`DPX9B` (BSRAM dual-clock)** | **2** | — | — | `u_ppu.tile_ram` (`1 KiB`) + `u_ppu.bg_map` (`1 KiB`) |
| **`SPX9` (BSRAM ROM)** | **1** | — | — | `u_init_seq.mem` (ROM de inicialización LCD `223 × 11 bits`) |
| **Total bloques BSRAM** | **19** | **46** | **41.3 %** | **27 bloques BSRAM libres** |
| **`RAM16SDP4` (SSRAM LUT)** | **32** | — | — | `u_ppu.lbuf` (doble buffer de línea `512 × 2 bpp`) |
| **LUT1 – LUT4** | **5,471** | **20,736** | **26.4 %** | `272` LUT1 + `949` LUT2 + `1,326` LUT3 + `2,924` LUT4 |
| **MUX2_LUT5..8** | **462** | — | — | `453` LUT5 + `6` LUT6 + `2` LUT7 + `1` LUT8 |
| **ALU** | **1,176** | — | — | CPU FemtoRV32 + comparadores PPU + contadores MIPI |
| **Flip-Flops (`DFF*`)** | **3,299** | **15,552** | **21.2 %** | CPU, OAM (`16×32b`), sombras por cuadro, UART FIFOs, MIPI |
| **Firmware `player1.elf`** | `8,508 B` ROM / `64 B` RAM | `24 KiB` / `8 KiB` | `34.62 %` / `0.78 %` | `.text=7448`, `.rodata=1056`, `.data=4`, `.bss=60` |
| **Firmware `player2.elf`** | `8,556 B` ROM / `64 B` RAM | `24 KiB` / `8 KiB` | `34.81 %` / `0.78 %` | `.text=7496`, `.rodata=1056`, `.data=4`, `.bss=60` |

> **Verificación `INIT_RAM_*`:** En `scripts/check_constraints.py`, las **16 celdas `SP`** contienen 64 atributos `INIT_RAM_*` no nulos (`16/16` activas) y los mapas `INIT_RAM_*` de `player1` y `player2` difieren entre sí al embeber `PLAYER_ID = 1` vs `PLAYER_ID = 2`.

---

## 2. Cruces de Reloj (`40 MHz <-> 55 MHz <-> ~31 MHz`)

| Señal / Canal | Dominio Origen | Dominio Destino | Mecanismo CDC Implementado | Verificación |
|---|---|---|---|---|
| `TILE_RAM` (`1 KiB`) | `clk40` (`40 MHz`, R/W) | `clk_byte` (`55 MHz`, R) | BSRAM dual-port verdadero `DPX9B` con relojes independientes por puerto (`A=clk_cpu`, `B=clk_byte`) | `tb_ppu`, `tb_pong_mipi_full`, `synth_gowin` |
| `BG_MAP` (`1 KiB`) | `clk40` (`40 MHz`, R/W) | `clk_byte` (`55 MHz`, R) | BSRAM dual-port verdadero `DPX9B` con relojes independientes por puerto (`A=clk_cpu`, `B=clk_byte`) | `tb_ppu`, `tb_pong_mipi_full`, `synth_gowin` |
| `oam_cpu[0..15]`, `vid_ctrl/scx/scy` | `clk40` (`40 MHz`) | `clk_byte` (`55 MHz`) | Captura atómica a sombra (`oam_shadow`, `ctrl_shadow`, `scx_shadow`, `scy_shadow`) al iniciar la línea 71 (`~1.99 ms` tras VBlank; escritura CPU estable durante VBlank) | `tb_ppu`, `tb_pong_mipi_full` |
| Evento VBlank (`719 -> 0`) | `clk_byte` (`55 MHz`) | `clk40` (`40 MHz`) | Flip-flop alternante `vblank_toggle_byte` + sincronizador de 3 etapas `vblank_toggle_sync[2:0]` + detector de cambio `XOR` (`[2] ^ [1]`) -> bit W1C `vblank_flag` | `tb_ppu` |
| Estado instantáneo `in_vblank` | `clk_byte` (`55 MHz`) | `clk40` (`40 MHz`) | Sincronizador de 2 flip-flops `in_vblank_sync[1:0]` | `tb_ppu` |
| `init_done` (`SYS_INFO[0]`) | `clk_byte` (`55 MHz`) | `clk40` (`40 MHz`) | Sincronizador de 2 flip-flops (`init_done_sync1/2`) dentro de `perip_timer_sys.v` | `tb_timer_sys`, `tb_pong_mipi_full` |
| Bloque MIPI / Watchdog | `CLK_REF`, `CLK_BYTE`, `CLK_WD` | Cruzado | Sincronizadores dedicados del controlador `FPGBC_pantalla-main` (`phy_supervisor`, `board_control`, `panel_startup`, `clock_ddr`) | `tb_pong_mipi_full` |

En `constraints/fpgbc_gw2ar18.sdc`, los grupos de reloj `{clk40}`, `{clk_byte clk_hs pclk_110}` y `{clk_wd}` quedan explícitamente declarados con `set_clock_groups -asynchronous`.

---

## 3. Compatibilidad de Primitivas Gowin (`GW2AR-LV18EQ144PC8/I7`)

Todas las primitivas requeridas por la CPU, la memoria, la PPU y el PHY MIPI DSI aparecen instanciadas e inferidas limpiamente en la síntesis GW2A (`check -assert` = 0 errores):

| Primitiva | Cantidad | Módulo / Origen | Función |
|---|---:|---|---|
| `SP` | `16` | `bram_32k` (`pong_soc`) | Memoria unificada RV32I 32 KiB |
| `DPX9B` | `2` | `perip_ppu` (`tile_ram`, `bg_map`) | Memorias dual-clock de video |
| `SPX9` | `1` | `init_sequencer.mem` | ROM tabla `init_mem.hex` (`223 × 11 b`) |
| `RAM16SDP4` | `32` | `perip_ppu.lbuf` | Doble buffer de línea `512 × 2 bpp` |
| `rPLL` | `1` | `u_phy.clocks` (`clock_gen`) | `CLKIN=40 MHz -> VCO=880 MHz -> CLK_HS=220 MHz, CLK_BYTE=55 MHz` |
| `OSC` | `1` | `u_phy_sup.oscillator` | Oscilador watchdog interno (`GW2AR-18`, `FREQ_DIV=10`) |
| `BUFG` | `1` | `u_phy_sup.watchdog_clock` | Buffer global de `CLK_WD` |
| `CLKDIV` | `1` | `u_phy.forwarded` (`clock_ddr`) | Divisor `/2` (`220 MHz -> 110 MHz` `PCLK_110`) |
| `OSER4` | `1` | `u_phy.forwarded` (`clock_ddr`) | Serialización DDR del reloj HS reenviado |
| `OSER8` | `2` | `u_phy.d0`, `u_phy.d1` (`hs_serializer`) | Serialización DDR 8:1 de carriles `HS_D0` y `HS_D1` |
| `IODELAY` | `1` | `u_phy.forwarded` (`clock_ddr`) | Retardo estático de fase de reloj (`C_STATIC_DLY=32` taps) |
| `TBUF` | `6` | `u_phy.pads` (`dphy_pads`) | Drivers triestado LP (`D0`, `D1`, `CLK` P/N) |
| `TLVDS_TBUF` | `3` | `u_phy.pads` (`dphy_pads`) | Drivers diferenciales HS (`D0`, `D1`, `CLK`) |
| `IBUF` / `OBUF` | `11` / `11` | Top FPGBC (`+` wrappers `HS_*` para PnR) | Buffers GPIO y pares diferenciales |

---

## 4. Configuración Eléctrica de Bancos I/O (Banco 0, Banco 1 y GPIO 3.3 V)

Auditado por `scripts/check_constraints.py` sobre `constraints/fpgbc_gw2ar18.cst` (21 puertos / 28 bits físicos):

| Grupo / Banco | Pines físicos | Señales | `IO_TYPE` | `PULL_MODE` / Otros | Justificación hardware |
|---|---|---|---|---|---|
| **Banco 0 (`VCCIO0 = 1.2 V`)** | `122,123,124,125,126,128` | `LP_D0_{P,N}`, `LP_D1_{P,N}`, `LP_CLK_{P,N}` | `LVCMOS12` | `DRIVE=8`, `SLEW_RATE=FAST`, `PULL_MODE=NONE` | Niveles MIPI D-PHY LP de 1.2 V hacia resistencias serie |
| **Banco 1 HS (`VCCIO1 = 2.5 V`)** | `117,116,115,114,113,112` | `HS_D0_{P,N}`, `HS_D1_{P,N}`, `HS_CLK_{P,N}` | `LVDS25` | `PULL_MODE=NONE` | Pares diferenciales LVDS hacia carriles D-PHY HS |
| **Banco 1 Reset** | `120` | `global_rst_n` | `LVCMOS25` | `PULL_MODE=UP` | Botón volumen/reset compartido en Banco 1; incompatible con `LVCMOS33` |
| **GB Link UART** | `27 (TX), 28 (RX), 29 (OE)` | `uart_tx`, `uart_rx`, `link_oe` | `LVCMOS33` | `link_oe=0` fijo | Deshabilita `TT5` para evitar contención en `SC` (`Pin 30`) |
| **Botones FPGBC** | `101,100,102,99,51,50,97,98` | `btn_n[0..7]` | `LVCMOS33` | `PULL_MODE=UP` | Activos en bajo alineados 1:1 con `BTN_*` de `hal.h` |
| **Control LCD & Backlight** | `26`, `46`, `47` | `panel_ctrl_out`, `backlight_en`, `backlight_pwm` | `LVCMOS33` | Pin 26 `DRIVE=8 SLEW_RATE=SLOW PULL_MODE=UP`; 46/47 `NONE` | Pulso 200 µs en Pin 26 y control PWM activo bajo en 47 |
| **Reloj 40 MHz** | `11` | `clk40` | `LVCMOS33` | — | Oscilador físico FPGBC `40.000 MHz` |

---

## 5. Compatibilidad de Toolchain (`Yosys`, `nextpnr-himbaechel`, `Apicula`)

1. **Yosys `0.52` (`synth_gowin -family gw2a`):**
   - **No usar `-nobram`:** aunque `FPGBC_pantalla-main` lo añadía en LiteX porque no usaba BSRAMs, omitir `-nobram` permite alojar los 32 KiB de código/datos del SoC en `16 SP`, las memorias PPU en `2 DPX9B` y `init_mem` en `1 SPX9` (`19/46 BSRAMs`).
   - En los puertos `HS_{D0,D1,CLK}_{P,N}`, Yosys `0.52` conserva envoltorios `HS_*_OBUF_O` conectados después de `TLVDS_TBUF`. Como se comprobó en `FPGBC_pantalla-main/tools/probes/dphy_pads/verify_route.py` y `clock_ddr/verify_route.py`, `nextpnr-himbaechel` fusiona esos buffers al emitir el diseño ruteado en formato `TLVDS_TBUF` (`DIFF_TYPE="TLVDS_TBUF"`).
2. **`nextpnr-himbaechel`:** Debe invocarse con `--device GW2AR-LV18EQ144PC8/I7 --vopt family=GW2A-18C --vopt disable_gp_clock_routing` (implementado en `scripts/build_bitstream.sh`).
3. **`Apicula` (`0.32` vs `>= 0.36`):**
   - En Apicula `>= 0.36`, el perfil mixto de Banco 1 (`TLVDS_TBUF` `LVDS25` + `IBUF` `LVCMOS25` en Pin 120) y Banco 0 (`LVCMOS12`) está soportado nativamente.
   - Si se utiliza Apicula `0.32`, `gowin_pack.place()` requiere el adaptador `apicula_mixed.py` documentado en `docs/05_auditoria_controlador_mipi.md`.
4. **Limitación del entorno actual:** `nextpnr-himbaechel`, `gowin_pack` y `openFPGALoader` no están instalados en esta máquina Ubuntu; la verificación llega hasta los netlists JSON post-síntesis y validación exhaustiva de restricciones. La generación del `.fs` y prueba en hardware físico quedan pendientes hasta contar con dichas herramientas y las dos placas FPGBC.

---

## 6. Resumen de Verificación por Etapas

| Etapa | Prueba / Comando | Resultado observado | Evidencia clave |
|---|---|---|---|
| **Etapa 1** | `make stage1-verify` | **PASS** | `femtorv32_quark_un_irq.v` GW2A synth OK; núcleo Pong RV32I sin HAL; `bin2hex.py` PASS |
| **Etapa 2** | `make stage2-verify` | **PASS** | `tb_cpu_mem` frío+caliente (`844` ciclos, `status=0xc0de003f`, `bus_fault=0`); `16 SP` con `INIT_RAM` |
| **Etapa 4** | `make stage4-verify` | **PASS** | `tb_uart` (1B, 13B burst, 32B TX_FULL, RX_ERR), `tb_buttons` (8ch), `tb_timer_sys` (W1C+CDC) |
| **Etapa 3** | `make stage3-verify` | **PASS** | `tb_soc_base` (`90,638` ciclos @ 40 MHz, `status=0xc0de0003`, `bus_fault=0`, `link_oe=0`) |
| **Etapa 5** | `make stage5-verify` | **PASS** | `player1.elf` (`8508 B` ROM), `player2.elf` (`8556 B` ROM), 0 warnings, 10 archivos `pongv1.9` intactos |
| **Etapa 6** | `make stage6-verify` | **PASS** | `tb_ppu`, `tb_pong_mipi_full` (18 LPDT / 204 B + 743 líneas HS, **720/720 CRC16 OK**), `verify_ppm.py`, GW2A top synth |
| **Etapa 7** | `make stage7-verify` | **PASS** | `tb_pong_single` (**PASS** `187.27 ms`); `tb_dual_fpga` (**PASS** `616.27 ms`: `FPGA2=MAESTRO`/`FPGA1=ESCLAVO` en 4 cuadros, `p2y=64/64`, `bx=128/126`, corrupción UART recuperada, pausa M/S y `"SIN CONEXION"` >120 cuadros) |
| **Etapa 8** | `make stage8-verify` | **PASS** | `synth_gowin -family gw2a` J1+J2 (`check -assert`=0), `check_constraints.py` **28/28** pines 1:1 y `INIT_RAM P1!=P2` |
