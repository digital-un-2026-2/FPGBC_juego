# Bitácora de Desarrollo — PONG_RISCV

Registro técnico cronológico de acciones, archivos creados, comandos ejecutados, pruebas, errores y pendientes.

---

## 2026-11-30 — Etapa 1 (Auditoría Técnica) y Etapa 2 (Diseño de Arquitectura)

### Acciones realizadas
1. Verificación en modo solo lectura de:
   - Fuente A: `/home/danielu/Descargas/pongv1.9/pong mas rec/pongv2/` (incluyendo `cartucho/` y `cartucho/hw/`).
   - Fuente B: `/home/danielu/Descargas/digital_UN-main profe (1)/digital_UN-main/femtoRV/basic/`.
   - Entorno Ubuntu y herramientas instaladas (`riscv64-unknown-elf-gcc 14.2.0`, `iverilog 12.0`, `yosys 0.52`, `gtkwave`, `python3 3.14.4`, `make`, `git`).
2. Creación del proyecto independiente en `~/Documentos/PONG_RISCV/` e inicialización de repositorio Git local (sin tocar los repositorios originales).
3. Medición empírica real de tamaño del núcleo Pong (`main.c`, `game.c`, `tiles.c`, `link.c`, `sound.c`) compilado para `-march=rv32i -mabi=ilp32 -Os`:
   - Total núcleo: `9,082 B` `.text/.rodata` + `2 B` `.data` + `57 B` `.bss` = **`9,141 B`** (0 warnings, 0 dependencias de `libc`/`libgcc`).
   - Confirmación cuantitativa de que la BRAM de 8 KiB del profesor es insuficiente → diseño con BRAM parametrizable de **16 KiB** (4096 palabras).
4. Redacción de documentos técnicos:
   - `docs/01_auditoria_tecnica.md`
   - `docs/02_arquitectura_sistema.md`

### Hallazgos / Problemas detectados en fuentes originales
- `femtorv32_quark_V2.v` no tiene soporte de interrupciones ni CSRs de trap (`mtvec`/`mret`), mientras `pongv1.9/cartucho/` dependía de `femtorv32_quark_un_irq.v` (no presente en el repo del profesor).
- Ni `pongv1.9` ni `digital_UN-main/femtoRV/basic` contienen RTL de video ni audio implementado.
- `uart.v` y `perip_uart.v` del profesor no tienen FIFO, usan asignaciones bloqueantes en bloques secuenciales y `SOC.v` está configurado a 12 MHz (`bench_quark.v` a 25 MHz).
- `yosys-config`, `nextpnr-*` y `openFPGALoader` no están instalados actualmente (no bloquean Etapas 1–8; solo serán requeridos en Etapa 9).

### Pendientes
- Confirmación del modelo exacto de las dos placas FPGA y tipo de salida de video física por parte del usuario (para Etapa 9 y validación del backend de video).
- Aprobación/luz verde para ejecutar Etapas 3–8 (estructura del proyecto, RTL modular, pruebas unitarias, firmware RV32I y simulación dual-FPGA).

---

## 2026-11-30 — Etapa 1B (Auditoría de Hardware Oficial FPGBC) y Revisión 2 de Arquitectura

### Acciones realizadas
1. Extracción en directorio temporal de inspección (fuera de `PONG_RISCV` y sin alterar archivos originales) de `FPGBC_digital_UN-main.zip`.
2. Auditoría exhaustiva de Fuente C (`FPGBC_digital_UN`):
   - Verificación física de FPGA `GW2AR-LV18EQ144PC8/I7`, reloj de `40 MHz` en `Pin 11`, BSRAM `828 Kbit` (46 bloques), PSRAM SiP `64 Mbit` (26 pines internos + wheel `apycula-0.36+psram`), Flash `W25Q16JVSIQ`, EEPROM `24C04C`, MCU `CH32V203C8T6`, amplificador `TC8002D` y convertidores de nivel (`SN74LVC8T245`, `TXB0104`, `TXS0101`).
   - Revisión completa de `gowin_ar_lv18e144pc.csv` (108/144 pines identificados), `FPGBC_unal_platform.py`, `FPGBC_unal_target.py`, `test/env/min_soc/`, `docs/GB Link Port Connections.jpeg`, `docs/schematic/FPGBC_reverse.kicad_sch`, `pixi.toml` y `digital_UN-main/FPGBC/Docs/mipi_controlador_trama.md`.
   - Comparación técnica de las 3 variantes de FemtoRV32 (`femtorv32_quark_V2.v`, `femtorv32_quark_un_irq.v`, `femtorv32_intermissum.v`).
3. Creación de `docs/03_auditoria_hardware_fpgbc.md` y actualización de `docs/02_arquitectura_sistema.md` a Revisión 2.

### Hallazgos críticos de la auditoría FPGBC
- **Video real**: La FPGBC NO tiene VGA ni HDMI; usa un LCD IPS por **MIPI DSI de 2 lanes** (`112..117` HS LVDS + `122..128` LP CMOS + backlight `46/47`). No existe RTL MIPI implementado aún y los paquetes HS del panel siguen abiertos (`mipi_controlador_trama.md`). Se adopta arquitectura de video en 2 capas (`ppu_core.v` + backend intercambiable).
- **GB Link**: Confirmado `TXD=27` (contacto 3), `RXD=28` (contacto 2), `link_oe=29` (`OE TT5`), `CLK=30` (vía `TT5`). Detectada inversión documental en `blocks/connections.d2`. Para comunicación UART entre 2 FPGBC con cable cruzado se debe fijar **`link_oe = 0`** para evitar contención en `SC` (Pin 5/30) y NO conectar Pin 1 (`VCC`).
- **CPU**: Se recomienda **`femtorv32_quark_un_irq.v`** (RV32I + Zicsr + IRQ, reset limpio sin latches/initial, ya probado en `GW2AR-18C` a 40 MHz) sobre un **SoC standalone en BSRAM interna (16–32 KiB)** sin dependencia obligatoria de LiteX ni PSRAM.
- **Audio**: Amplificador `TC8002D` presente en placa, pero pin FPGA aún no mapeado en el CSV (36 pines pendientes).
- **Herramientas faltantes**: `pixi`, `nextpnr-himbaechel` (Gowin `GW2A-18C`), `apycula`/`gowin_pack`, `openFPGALoader` (y actualizar `yosys` a `>=0.71` dentro de Pixi para PnR).

---

## 2026-11-30 — Etapa de Implementación 1: Estructura Definitiva y Preparación de Fuentes

### Decisiones aprobadas aplicadas
- CPU: `femtorv32_quark_un_irq.v` (RV32I + Zicsr + MRET).
- SoC standalone en Verilog con **32 KiB BSRAM** (`MEM_WORDS = 8192`, `0x0000_0000–0x0000_7FFF`), reloj **40 MHz**, UART **57600 8N1** (`TXD=27`, `RXD=28`, `link_oe=29=0`), PPU lógico `160 × 144` desacoplado de MIPI DSI, audio diferido hasta identificar pin físico.

### Archivos creados / copiados en `~/Documentos/PONG_RISCV/`
- Estructura de carpetas: `rtl/{cpu,memory,uart,peripherals,video,soc}`, `firmware/{common,tests,player1,player2}`, `simulation/{testbenches,results}`, `scripts`, `constraints`, `build`.
- Copias verificadas byte a byte (`diff -q` sin diferencias):
  - `rtl/cpu/femtorv32_quark_un_irq.v` (desde Fuente C)
  - `firmware/common/{main.c,game.c,game.h,tiles.c,tiles.h,link.c,link.h,sound.c,sound.h,hal.h}` (desde Fuente A)
- Infraestructura base creada:
  - `.gitignore`, `Makefile`, `README.md`
  - `scripts/bin2hex.py`
  - `constraints/fpgbc_gw2ar18.cst`, `constraints/fpgbc_gw2ar18.sdc`
- Actualización de `docs/02_arquitectura_sistema.md` a **32 KiB BSRAM**.

### Pruebas ejecutadas (`make stage1-verify`)
1. `iverilog -g2012 -Wall -tnull rtl/cpu/femtorv32_quark_un_irq.v` → **PASS** (0 errores, 0 warnings).
2. `yosys synth_gowin -family gw2a -top FemtoRV32; check -assert; stat` → **PASS** (5,282 celdas totales: ~2,951 LUT1–4, 203 ALU, 1,302 DFF/DFFE/DFFR/DFFRE/DFFSE; 0 errores).
3. Compilación RV32I (`-march=rv32i_zicsr -mabi=ilp32 -Os -Wall -Wextra`) de los 5 archivos `.c` de Pong → **PASS** (0 errores, 0 warnings; tamaño total núcleo sin HAL: `8,823 B` text/rodata + `2 B` data + `57 B` bss = `8,882 B` ≈ 27.1 % de 32 KiB; 0 dependencias fuera de `hal.h`).
4. Prueba unitaria de `scripts/bin2hex.py` (palabras 32b little-endian, 4 bancos 8b y rechazo de desbordamiento) → **PASS**.

### Errores encontrados y corregidos
- Ninguno en esta etapa.

### Pendientes (Siguiente etapa)
- **Etapa 2 de Implementación:** Integración de `femtorv32_quark_un_irq.v` + módulo `rtl/memory/bram.v` (32 KiB, 4 bancos de 8 bits inferidos como BSRAM en Yosys GW2A) + `crt0.S` + `linker.ld` + testbench de ejecución real en Icarus Verilog.

---

## 2026-11-30 — Etapa de Implementación 2: Integración CPU FemtoRV32 + BSRAM 32 KiB

### Archivos creados / modificados (solo en `~/Documentos/PONG_RISCV/`)
- `rtl/memory/bram_32k.v`: BSRAM de 32 KiB (`8192 × 32 bits`) en 4 bancos independientes de 8 bits (`mem0..mem3`), inicializable por `$readmemh`, latencia síncrona de 1 ciclo.
- `rtl/soc/cpu_mem_top.v`: Integración de `femtorv32_quark_un_irq.v` (sin modificar, `diff -q` OK) + `bram_32k.v` + decodificador estricto (`0x0000_0000–0x0000_7FFF`), registro `status_out` (`0x0043_0000`) y detector `bus_fault`.
- `firmware/common/linker.ld`: Mapa 32 KiB dividido lógicamente en `CODE_ROM` (24 KiB) + `DATA_RAM` (8 KiB), pila en `0x0000_8000` con `ASSERT >= 2 KiB`.
- `firmware/common/crt0.S`: Arranque bare-metal (`sp`, copia `.data` desde LMA a VMA para soportar reset en caliente, limpieza `.bss`, salto a `main`).
- `firmware/tests/test_cpu_mem.c`: Firmware de prueba RV32I (aritmética/lógica/shifts, recursión y bucles sobre pila, `SW/LW`, `SB/LB/LBU`, `SH/LH/LHU`, `.data`/`.bss`, `rdcycle`).
- `simulation/testbenches/tb_cpu_mem.v`: Testbench a 40 MHz que verifica arranque en frío y reset en caliente leyendo directamente `u_bram.mem0..3` y monitoreando bus y `CODE_ROM`.
- `Makefile`, `README.md`, `docs/04_etapa2_cpu_memoria.md`.

### Resultados verificados (`make stage2-verify`)
- **Compilación firmware (`-march=rv32i_zicsr -mabi=ilp32 -Os`):** 0 errores, 0 warnings. Ocupación: `CODE_ROM = 632 B / 24 KiB (2.57 %)`, `DATA_RAM = 36 B / 8 KiB (0.44 %)`.
- **Conversión `bin2hex.py`:** `632 B / 32768 B (1.9 %)` → `.hex` 32b + 4 bancos `*_b[0..3].hex` verificados en Icarus Verilog y Yosys.
- **Simulación Icarus Verilog (40 MHz):** **PASS completo** en arranque en frío y reset en caliente (ambos: `844 ciclos / 21.10 µs`, `223 fetches`, `20 rd / 37 wr`, `bus_fault = 0`, `status_out = 0xC0DE003F`, todos los valores de `0x7800..0x781C` verificados exactos en BSRAM). Evidencias en `simulation/results/tb_cpu_mem.log` y `.vcd`.
- **Síntesis Yosys Gowin GW2A (`synth_gowin -family gw2a -top cpu_mem_top`):** **PASS (`check -assert` 0 problemas)**. Inferencia comprobada de **16 bloques BSRAM `SP`** (`BIT_WIDTH=2`, 16/16 con filas `INIT_RAM_*` no cero = 34.8 % de las 46 BSRAM de `GW2AR-18`), **0 LUT-RAM / 0 DFF-RAM**, `2,882` LUT1–4 (13.9 %), `203` ALU, `1,369` DFFs (8.8 %).

### Errores encontrados y corregidos
- **Carrera en contador `cycle_cnt` del testbench en la segunda corrida (`RESET EN CALIENTE`):** `cycle_cnt = 0` se ejecutaba antes de bajar `resetn` y se sobrescribía por la NBA `cycle_cnt <= cycle_cnt + 1` reportando 1,689 ciclos. Corregido reiniciando los contadores del testbench después de bajar `resetn = 0`; la segunda corrida reportó `844` ciclos exactos.

### Pendientes
- Esperar revisión y autorización del usuario para iniciar la **Etapa 3 (Implementación y simulación del SoC)**.

---

## 2026-11-30 — Auditoría Técnica del Controlador MIPI DSI (`FPGBC_pantalla-main`)

### Acciones realizadas (solo auditoría; cero cambios en RTL de `PONG_RISCV` ni en archivos originales)
1. Inspección completa de `FPGBC_pantalla-main.zip` en directorio temporal aislado (`scratch/fpgbc_pantalla_ref/`): 35 archivos RTL Verilog, `gateware/` (LiteX/Migen), `constraints/fpgbc.sdc`, `tools/rom/gen_init_mem_table.py`, `tools/audit/apicula_mixed.py`, `tools/audit/audit_bitstream.py`, `sim/` y `docs/`.
2. Ejecución empírica en Ubuntu (`iverilog 12.0`, `vvp`, `python3 3.14.4`, `yosys 0.52`) en scratch aislado:
   - `gen_init_mem_table.py --capture init_mem.hex` → **PASS** (224 líneas, SHA-256 validado).
   - 15/15 bancos unitarios/PHY Verilog (+ 2ª fase de `panel_startup`) → **PASS**.
   - Banco integrado completo `mipi_tx_TB` usando wrapper Verilog puro (sin LiteX/Migen) → **PASS** (prearranque, 18 paquetes LP, backlight, cuadro RGB+CRC, recuperación tras pérdida de `CLK_REF` y `CLK_BYTE`, corte por botón).
   - Síntesis Yosys 0.52 `synth_gowin -family gw2a` en Verilog puro → **PASS** (`check -assert` 0 problemas; `764` LUT1–4, `432` DFFs, `360` ALU, `0` BSRAMs, todas las primitivas Gowin intactas).
   - Pruebas Python `tools/capture`: **7/7 PASS**; `sim/python/test_*`: bloqueadas únicamente por falta de `apycula` instalada en Ubuntu.
3. Redacción de `docs/05_auditoria_controlador_mipi.md` con arquitectura de integración PPU (`160×144`, 40 MHz) ↔ `mipi_tx` (`720×720`, 55 MHz, escalado entero exacto `4×4` → `640×576` centrado) e identificación de hallazgos críticos (`Pin 26 PANEL_CTRL`, `Pin 120 LVCMOS25`, `Pin 127 = 1.21 V` LP `LVCMOS12`, `apicula_mixed.py` v0.32 vs v0.36, y no copiar `-nobram`).

### Pendiente
- Esperar revisión y aprobación del informe `docs/05_auditoria_controlador_mipi.md` antes de integrar archivos o continuar con la Etapa 3.

---

## 2026-12-01 — Etapas 3 y 4: Periféricos (UART FIFO, Botones Antirrebote, Timer/Sys) y SoC Base (`pong_soc.v`)

### Archivos creados
- `rtl/uart/uart_core.v`, `rtl/uart/perip_uart.v`: UART 40 MHz / 57600 8N1 (`CLKS_PER_BIT = 694`, error +0.064%), FIFO RX 64 B, FIFO TX 32 B, detección de `RX_OVF`/`RX_ERR`.
- `rtl/peripherals/perip_buttons.v`: 8 canales activos en bajo con sincronizador 2-FF y filtro antirrebote parametrizable (10 ms a 40 MHz en hardware), alineados 1:1 con `hal.h`.
- `rtl/peripherals/perip_timer_sys.v`: `SYS_STATUS`, `SYS_CYCLES`, `SYS_TIMER_PERIOD`/`STATUS` (W1C), `SYS_INFO` con sincronizador 2-FF para `mipi_init_done`.
- `rtl/soc/pong_soc.v`: SoC standalone en dominio 40 MHz integrando `FemtoRV32` (intacto), `bram_32k`, `perip_uart`, `perip_buttons`, `perip_timer_sys` y puerto externo de expansión PPU (`0x0050_0000`), con `link_oe = 0` fijo.
- `firmware/tests/test_soc_perip.c` y testbenches `simulation/testbenches/{tb_uart.v,tb_buttons.v,tb_timer_sys.v,tb_soc_base.v}`.

### Resultados verificados
- `tb_uart.v`: **PASS** (1B bidireccional, ráfaga de 13 B `LINK_ESTADO` sin pérdidas, saturación `TX_FULL` 32B y drenaje 33B en RX FIFO, `CLEAR_RX` e inyección `RX_ERR`).
- `tb_buttons.v`: **PASS** (rechazo de glitches y rebotes al soltar, los 8 canales estables).
- `tb_timer_sys.v`: **PASS** (`SYS_STATUS` R/W byte/word, `SYS_CYCLES`, timer W1C y CDC `mipi_init_done`).
- `tb_soc_base.v`: **PASS** (`test_soc_perip.c` = 536 B `CODE_ROM`; `90,638` ciclos a 40 MHz; loopback UART 13 bytes + timer + botones filtrados; `link_oe = 0`, `bus_fault = 0`, `status_out = 0xC0DE0003`).
- Síntesis Yosys GW2A de `pong_soc`: **PASS** (`check -assert` 0 problemas; `16` `SP` BSRAM, `12` `RAM16SDP4` para FIFOs UART, `3,364` LUT1–4, `709` ALU).

### Errores encontrados y corregidos
- En la primera corrida de `tb_timer_sys.v`, la escritura parcial de byte 1 en `SYS_STATUS` enviaba `32'h0000_0055` con `wmask=4'b0010` en lugar de alinear el byte al carril `d_in[15:8]` (`32'h0000_5500` como hace FemtoRV32). Corregido el estímulo del testbench; simulación verificada `PASS`.

---

## 2026-12-01 — Etapa 5: Adaptación HAL (`hal_soc.c`) y Compilación Firmware Pong (Player 1 y Player 2)

### Archivos creados
- `firmware/common/soc_regs.h`: Definiciones MMIO de UART, botones, timer/sistema y PPU (`VIDEO.md`).
- `firmware/common/hal_soc.c`: Implementación de las 11 funciones de `hal.h` para `pong_soc` (limpieza de memorias PPU en `hal_init()`, sincronización dual VBlank/timer en `hal_frame()`, desfase inicial determinista para `PLAYER_ID > 1`, `hal_tone` diferido).
- `firmware/player1/player_cfg.h` (`PLAYER_ID = 1`) y `firmware/player2/player_cfg.h` (`PLAYER_ID = 2`).
- Reglas `fw-player1`, `fw-player2`, `fw-sim-p1`, `fw-sim-p2` y `stage5-verify` en `Makefile`.

### Resultados verificados (`make stage5-verify`)
- Compilación RV32I (`-march=rv32i_zicsr -mabi=ilp32 -Os -Wall -Wextra -nostdlib`): **0 errores, 0 warnings** en las 4 variantes.
- **`pong_player1.elf`:** `CODE_ROM = 8,508 B / 24 KiB (34.62 %)`, `DATA_RAM = 64 B / 8 KiB (0.78 %)` (`.text=7448`, `.rodata=1056`, `.data=4`, `.bss=60`) → `26.0 %` de los 32 KiB BSRAM.
- **`pong_player2.elf`:** `CODE_ROM = 8,556 B / 24 KiB (34.81 %)`, `DATA_RAM = 64 B / 8 KiB (0.78 %)`.
- Generación `.hex` + 4 bancos `*_b[0..3].hex` verificada con `bin2hex.py` y diferencia binaria confirmada entre J1 y J2.
- Verificación `diff -q` contra `pongv1.9`: los 10 archivos originales en `firmware/common/` permanecen intactos.

---

## 2026-12-01 — Etapa 6: PPU Pong (160×144), Adaptador MIPI (720×720) y Top Integrado (`pong_fpgbc_top`)

### Archivos creados e integrados
- Controlador MIPI DSI reutilizado **intacto** desde `FPGBC_pantalla-main`: 41 archivos Verilog + `init_mem.hex` en `rtl/video/mipi/{board,init_sequencer,mipi_tx,phy}` (`diff -q` 100 % idéntico a origen), modelos Gowin de simulación en `simulation/models/gowin/` y generador `scripts/gen_init_mem_table.py` -> `build/mipi/init_mem_table.vh`.
- `rtl/video/perip_ppu.v`: PPU hardware `160×144` dual-clock `40 MHz <-> 55 MHz` (`TILE_RAM` y `BG_MAP` en 2 `DPX9B`, line double-buffer `512×2b` en `32 RAM16SDP4`, `16` sprites OAM, renderizador por línea con ventana `SCX`/`SCY` y CDC de VBlank por toggle).
- `rtl/video/ppu_mipi_adapter.v`: Adaptador sin estado hacia `mipi_tx` con escalado entero exacto `4×4` (`640×576` centrado en `720×720` con bordes de `40 px` horizontal y `72 px` vertical), reemplazo directo de `video_source`.
- `rtl/soc/pong_fpgbc_top.v`: Top físico puro en Verilog instanciando `IBUF`/`OBUF`, `board_control`, `phy_supervisor`, `panel_startup`, `init_sequencer`, `mipi_tx`, `phy`, `ppu_mipi_adapter`, `perip_ppu` y `pong_soc`.
- `simulation/testbenches/tb_ppu.v`, `simulation/testbenches/tb_pong_mipi_full.v` y `scripts/verify_ppm.py`.

### Resultados verificados (`make stage6-verify`)
- **`tb_ppu.v`:** **PASS** (escalado `4×4`, bordes y CDC de VBlank verificados; salida en `simulation/results/ppu_unit_720x720.ppm`).
- **`tb_pong_mipi_full.v`** (cargando firmware real `build/player1/pong_player1.hex` sobre `pong_fpgbc_top`): **PASS**
  - Aislamiento inicial completo de los 12 pines LP/HS en alta impedancia, `backlight_en=0`, `backlight_pwm=1`, `panel_ctrl_out=0`.
  - Prearranque desde pads: `LP11` -> `early_LP` (`01_01_01`) -> pulso `panel_ctrl_out` de `200,000.0 ns` (200 µs) -> preámbulo `LP`.
  - Inicialización LCD por pines `LP_D0_P/N`: **18 paquetes LPDT**, selector `0x87` y **204 bytes DSI** verificados byte a byte contra `init_mem.hex`.
  - Encendido posterior del backlight (`backlight_en=1`, `backlight_pwm=0`).
  - Transmisión física HS DDR por `HS_CLK_P/N`, `HS_D0_P/N`, `HS_D1_P/N`: **1 cuadro completo de 743 líneas** (`1 VSS + 22 HSS + 720 líneas RGB`), cabecera `3E 70 08 13`, **CRC16 verificado 720/720 líneas**, SoC `status=50470002`, `bus_fault=0`, `link_oe=0`.
- **`scripts/verify_ppm.py` (`simulation/results/pong_title_mipi_720x720.ppm`):** **PASS** (720×720 RGB888 válido, marco exterior uniforme `0x080C18`, replicación exacta `4×4`, píxeles de título `192` y menú/demo `337` visibles).
- **Síntesis Yosys GW2A (`perip_ppu` y `pong_fpgbc_top` sin `-nobram`):** **PASS** (`check -assert` = 0 errores).
  - `perip_ppu`: `2 DPX9B`, `32 RAM16SDP4`, `2,110 LUT1–4`.
  - `pong_fpgbc_top`: **`16 SP` + `2 DPX9B` + `1 SPX9` = 19 / 46 BSRAMs (41.3 %)**, `32 RAM16SDP4`, `5,488 LUT1–4`, `1,176 ALU`, `1 rPLL`, `1 OSC`, `1 BUFG`, `1 CLKDIV`, `1 OSER4`, `2 OSER8`, `1 IODELAY`, `6 TBUF`, `3 TLVDS_TBUF`.

---

## 2026-12-01 — Etapa 7: Simulación Completa de Jugabilidad (1P IA y Dual-FPGA 1 VS 1 por UART 57600)

### Archivos creados
- `simulation/testbenches/tb_pong_single.v`: Testbench completo de modo 1 Jugador (`sim_p1`, `DEBOUNCE_CYCLES=4`, `TIMER_INIT_PERIOD=110_000`) con capturas PPU `160×144` en juego y pausa.
- `simulation/testbenches/tb_dual_fpga.v`: Testbench de **dos nodos `pong_soc + perip_ppu` completos** conectados por enlace serie cruzado `uart_tx <-> uart_rx` a `57600 8N1` con relojes asíncronos (`40.00 MHz` vs `40.02 MHz`, deriva `+0.05 %`), `PLAYER_ID=1` vs `PLAYER_ID=2`, interruptor de cable e inyector de corrupción UART.
- Reglas `stage7-single`, `stage7-dual` y `stage7-verify` en `Makefile`.

### Resultados verificados (`make stage7-verify`)
- **`tb_pong_single.v`:** **PASS** (`PASS [tb_pong_single]: 1P IA completo (titulo, menu, paletas, juego, pausa, PPMs)`, `$finish` en `187.27 ms`).
  - Verificados rótulo `P O N G` y movimiento de bola demo en título, navegación `CONTRA IA -> NORMAL`, movimiento vertical de paleta J1 por botones filtrados, saque (`START`), desplazamiento activo de bola, rótulo `PAUSA`, reanudación y retorno al título con `SELECT`, con `link_oe=0` y `bus_fault=0`.
  - Capturas generadas: `simulation/results/pong_1p_play_160x144.ppm` (`68 KB`) y `simulation/results/pong_1p_pause_160x144.ppm` (`68 KB`).
- **`tb_dual_fpga.v`:** **PASS** (`$finish` en `616.27 ms`).
  - `PASS handshake UART: FPGA2=MAESTRO (TU izq), FPGA1=ESCLAVO (TU der) en 4 cuadros`.
  - `PASS sync OAM 1vs1: p2y=64/64 bx=128/126 (capturas PPM generadas)` tras mover la paleta J2 desde el esclavo (`LINK_BOTONES` -> `LINK_ESTADO`).
  - Recuperación ante ráfaga corrupta por UART mediante checksum de `link.c` sin caída de enlace.
  - Pausa iniciada desde el Esclavo reflejada en ambos nodos y reanudada desde el Maestro.
  - Desconexión física simulada del cable (`>120` cuadros): aparición de `"SIN CONEXION"` en ambos nodos y retorno limpio con `SELECT`.
  - Capturas generadas: `simulation/results/pong_2p_master_160x144.ppm`, `pong_2p_slave_160x144.ppm`, `pong_2p_lost_p1_160x144.ppm` y `pong_2p_lost_p2_160x144.ppm` (`68 KB` c/u).

---

## 2026-12-01 — Etapa 8: Restricciones Físicas, Síntesis Completa GW2A (J1/J2), Scripts y Documentación Final

### Archivos creados y actualizados
- `constraints/fpgbc_gw2ar18.cst`: Mapeo 1:1 completo de los `21` puertos (`28` bits físicos) de `pong_fpgbc_top`, corrigiendo `global_rst_n` (Pin 120) a `LVCMOS25 PULL_MODE=UP`, habilitando Banco 0 `LVCMOS12` (`LP_*`), Banco 1 `LVDS25` (`HS_*`), `panel_ctrl_out` (Pin 26) y `backlight_en/pwm` (Pines 46/47).
- `constraints/fpgbc_gw2ar18.sdc`: Definición de los 5 relojes (`clk40`, `clk_byte`, `clk_hs`, `pclk_110`, `clk_wd`) y grupos asíncronos.
- `scripts/check_constraints.py`: Auditor automático de biyección puerto↔pin, estándares eléctricos por banco, primitivas Gowin obligatorias y diferenciación de `INIT_RAM_*` entre J1 y J2.
- `scripts/build_bitstream.sh` y `scripts/flash_fpgbc.sh`: Flujo reproducible `Yosys -> nextpnr-himbaechel --vopt disable_gp_clock_routing -> gowin_pack` y programación `openFPGALoader --cable ft232RL --pins TXD:CTS:RTS:RXD` para consolas #1 y #2.
- `docs/06_integracion_y_verificacion.md`, `docs/07_guia_programacion_fpgbc.md`, `README.md` y reglas `stage8-synth-p1/p2`, `stage8-verify`, `verify-fast`, `verify-all` en `Makefile`.

### Resultados verificados (`make verify-fast` + `make stage7-verify` + auditoría de fuentes)
- Síntesis GW2A (`synth_gowin -family gw2a -top pong_fpgbc_top`, `check -assert` = 0 errores) para `player1` y `player2`: `10,561` celdas totales, **`16 SP` + `2 DPX9B` + `1 SPX9` = 19 / 46 BSRAMs (41.3 %)**, `32 RAM16SDP4`, `5,471` LUT1–4, `1,176` ALU, `3,299` Flip-Flops, `1 rPLL`, `1 OSC`, `1 BUFG`, `1 CLKDIV`, `1 OSER4`, `2 OSER8`, `1 IODELAY`, `6 TBUF`, `3 TLVDS_TBUF`.
- `scripts/check_constraints.py`: **PASS** (`28` puertos/pines 1:1 sin conflictos, `sp_activas=16/16`, `INIT_RAM P1!=P2` verificado).
- Verificación de integridad por `diff -q`: los 10 archivos de `pongv1.9`, los 41 Verilog + `init_mem.hex` de `FPGBC_pantalla-main` y `femtorv32_quark_un_irq.v` de `FPGBC_digital_UN` permanecen intactos.
- Pendiente externo al entorno actual: generación del `.fs` (`nextpnr-himbaechel`, `gowin_pack`) y validación en las dos consolas físicas FPGBC (`openFPGALoader`).

---

## 2026-12-01 — Simulación en Tiempo Real y Visualizador Python vía UART Virtual (`57600 8N1`)

### Archivos añadidos (exclusivos de simulación / visualización en `PONG_RISCVPruebaUART`)
- `simulation/telemetry/sim_ppu_snoop.v`: Monitor pasivo del bus MMIO PPU (`0x0050_0000`) que reconstruye OAM (`P1`, `P2`, pelota), marcador (`BG_MAP`), rol (`MAESTRO`/`ESCLAVO`/`1P IA`) y estado sin alterar `perip_ppu.v`, `pong_soc.v` ni el firmware Pong.
- `simulation/telemetry/sim_uart_telemetry.v`: Empaquetador binario `PONG-UART-TLM v1` (22 bytes, `SYNC=0xAA 0x55`, `PKT_ID=0x10`, `VER=0x01`, CRC-16/CCITT-FALSE) transmitido mediante una instancia real de `rtl/uart/uart_core.v` a `40 MHz / 57600 8N1`.
- `simulation/telemetry/pong_sim_dual_top.v`: Top dual-FPGA de simulación instanciando dos nodos intactos `pong_soc + perip_ppu` unidos por el enlace real GB Link UART `57600 8N1`, con selección en vivo de fuente de telemetría (`FPGBC #1` o `FPGBC #2`).
- `simulation/telemetry/sim_main.cpp`: Harness Verilator 5.032 (`-O3`) con `SoftUartRx` 57600 8N1, creación de PTY Linux (`/dev/pts/N` vía `termios` B57600 8N1), canal inverso de control y manos virtuales sobre `btn1_n`/`btn2_n`.
- `simulation/testbenches/tb_uart_telemetry.v`: Testbench Icarus Verilog de validación de `sim_uart_telemetry` y conmutación `FPGBC #1/#2`.
- `visual/{protocol.py,uart_bridge.py,pong_viewer.py,test_uart_protocol.py}`: Protocolo + parser con resincronización, puente orquestador, aplicación gráfica GTK 3.0 / Cairo (`pyserial`) y suite automatizada.
- `docs/08_simulacion_visual_uart.md`, reglas `visual-build`, `run-visual`, `visual-sim`, `visual-gui`, `visual-test` en `Makefile` y corrección de `--capture` en la regla `build/mipi/init_mem_table.vh`.

### Resultados verificados
- `make visual-test`: **PASS**
  - `tb_uart_telemetry.v` (Icarus): `3` paquetes `PONG-UART-TLM v1` (22 B, CRC16 OK, fuentes FPGBC #1 y #2) a `57600 8N1`.
  - `test_protocol_unit`: **PASS** (CRC16, corrupción, truncado, resincronización).
  - `test_pty_loopback_57600`: **PASS** (`/dev/pts/1 @ 57600 8N1`, `20` OK + `1` CRC rechazado y recuperado).
  - `test_rtl_dual_fpga_live`: **PASS** (`560` paquetes válidos en `25.82 s` = `21.7 FPS` sin freno, `90,328,945` ciclos @ 40 MHz, `12,397` bytes UART con `uart_err=0`, fuentes `[0, 1]`, roles `[0, 2, 3]`, `378` posiciones de pelota, `4/5` rebotes X/Y, `42/39` posiciones P1/P2, `max_score_sum=4`, `3` errores CRC recuperados, `SIN_CONEXION=True`, `link_oe_err=0`, `bus_faults=0`).
- Prueba en vivo de la ventana GTK 3.0 en Ubuntu (`visual/uart_bridge.py` + `visual/pong_viewer.py`): **PASS** (Dual-FPGA: `315` cuadros @ `22.18 FPS`, cierre limpio sin errores; 1P IA: `179` cuadros @ `21.76 FPS`; capturas en `simulation/results/visual_live_*.png`).
- `make stage8-verify`: **PASS** (`pong_fpgbc_top` sin cambios: `19/46` BSRAMs, `28/28` pines 1:1, `INIT_RAM P1!=P2`).

---

## 2026-12-01 — Fidelidad Visual Original, Menús/Modos Completos y Protocolo `PONG-UART-TLM v2`

### Investigación del diseño original y referencia `FPGBC_LAUNCHER_ACTUALIZADO.gb`
- Se analizaron `pongv1.9/pong mas rec/pongv2/{hal_pc.c,VIDEO.md,hal_fpgbc.c}`, `firmware/common/{tiles.c,game.c,link.c}` y la ROM de referencia `FPGBC_LAUNCHER_ACTUALIZADO.gb` (`65,536 B`, DMG `BGP=0xE4`).
- Confirmada paleta DMG original exacta de 4 tonos verdes (`#E0F8D0`, `#88C070`, `#346856`, `#081820` sobre marco `#000000`) y coincidencia byte a byte de los 42 tiles `8×8` 2bpp (`TILE_BALL` en `0x1b48` = `3C 3C 7E 7E FF ... 3C 3C`), así como de todos los menús, dificultades (`FACIL`, `NORMAL`, `DIFICIL`), modos (`CONTRA IA`, `1 VS 1 LOCAL`, `1 VS 1 CABLE`) y pantallas (`CONECTANDO`, `PAUSA`, `SIN CONEXION`, victoria/derrota).
- Documentada la diferencia real respecto al lanzador multijuego de `FPGBC_LAUNCHER_ACTUALIZADO.gb` (`MARIO`, `SPACE INVADERS`, `ARKANOID`/`BREAKOUT ARCADE` y texto `START ENTRAR / SELECT SALIR`), sin simularlos artificialmente en Python.

### Actualizaciones (exclusivas de `simulation/telemetry/`, `visual/` y `docs/`)
- `simulation/telemetry/{sim_ppu_snoop.v,sim_uart_telemetry.v,pong_sim_dual_top.v,sim_main.cpp}`: Actualización a **`PONG-UART-TLM v2`** (`PKT_STATE=0x10` 22 B, `PKT_TILE=0x11` 24 B, `PKT_BG_ROW=0x12` 28 B / 8 B comprimido) sobre `uart_core` @ `57600 8N1`, con `CMD_SYNC_VRAM=0x08` y modo interactivo por defecto `--mode menu` (con acompañamiento automático de FPGBC #2 al entrar en `1 VS 1 CABLE`).
- `visual/{protocol.py,pong_viewer.py,uart_bridge.py,test_uart_protocol.py}`: Sustitución del dibujado geométrico por **`PpuFrameBuffer`**, replicando píxel a píxel el renderizador `160×144` 2bpp (`TILE_RAM + BG_MAP + OAM`) de `hal_pc.c` escalado `4×` (`cairo.FILTER_NEAREST`), controles completos de teclado (`↑/↓`/`W/S`, `Enter/Espacio`, `Esc`, `Z/X` para J2 en `1 VS 1 LOCAL`, `I/K/O/U` para FPGBC #2) y pruebas automatizadas de todas las pantallas.
- `simulation/testbenches/tb_uart_telemetry.v`, `Makefile`, `docs/08_simulacion_visual_uart.md`, `README.md`.

### Resultados verificados
- `make visual-test`: **PASS**
  - `tb_uart_telemetry.v`: `6` paquetes v2 por UART `57600 8N1`, CRC-16 OK, `TILE_BALL=3C7EFFFF` exacto.
  - `test_protocol_unit` y `test_pty_loopback_57600`: **PASS**.
  - `test_rtl_menus_and_modes`: **PASS** (`42/42` tiles originales, menú principal, `CONTRA LA IA -> DIFICIL`, partida 1P, `PAUSA`, `1 VS 1 LOCAL` con `J1`/`J2` y `BTN_A`, `CONECTANDO` y `1 VS 1 CABLE` con handshake `rol=MAESTRO (J1)` + `"TU"`, 8 capturas PNG `screen_01..screen_08` inspeccionadas).
  - `test_rtl_dual_fpga_live`: **PASS** (`560` cuadros `STATE` / `701` paquetes v2, `704` cuadros RTL @ `15.14 FPS`, `15,698` bytes UART, `uart_err=0`, `42/42` tiles, fuentes `[0, 1]`, roles `[0, 2, 3]`, `483` posiciones de pelota, `5/10` rebotes X/Y, `max_score_sum=3`, `3` errores CRC recuperados, `SIN_CONEXION=True` con `screen_09_sin_conexion.png`, `link_oe_err=0`, `bus_faults=0`).
- Ventana GTK 3.0 en vivo (`--mode menu` y `--mode dual`): **PASS** (`~15 FPS`, `42/42` tiles, `rc=0`, `0` errores UART; capturas `live_gui_menu.png` y `live_gui_dual.png` inspeccionadas).
- `make stage8-verify` + `diff -qr` contra `/home/danielu/Documentos/PONG_RISCV/`: **PASS** (`19/46` BSRAMs, `28/28` pines 1:1, `rtl/`, `firmware/` y `constraints/` 100 % intactos).
