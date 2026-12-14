# Auditoría Técnica del Controlador MIPI DSI (`FPGBC_pantalla-main`) e Integración en `PONG_RISCV`

**Fecha:** 2026-11-30  
**Fuente auditada:** `FPGBC_pantalla-main.zip` (extraído exclusivamente en directorio temporal aislado para inspección y pruebas; ZIP original y repositorios previos intactos).  
**Política aplicada:** No se ha integrado ni modificado ningún archivo RTL de `~/Documentos/PONG_RISCV/` en esta auditoría.  
**Objetivo:** Evaluar la reutilización directa del controlador MIPI DSI existente sin reescribirlo desde cero y definir la interfaz exacta entre nuestra futura PPU de Pong (`160×144`) y `mipi_tx` (`720×720` RGB888).

---

## 1. Resumen Ejecutivo

1. **Reutilización directa altamente viable y comprobada:** `FPGBC_pantalla-main` contiene un transmisor MIPI DSI de 2 carriles completo, modular y escrito en **Verilog puro** (35 archivos RTL), cuyo funcionamiento en placa Funnyplaying FPGBC (`GW2AR-LV18EQ144PC8/I7`) está documentado mostrando 8 barras RGB888 a `720 × 720` (~63.49 Hz).
2. **NO requiere LiteX ni Migen para integrarse en `PONG_RISCV`:** En `FPGBC_pantalla-main`, Migen/LiteX (`gateware/targets/fpgbc.py`) es únicamente un envoltorio estructural de ~100 líneas que conecta 7 bloques Verilog puros más buffers `IBUF`/`OBUF`. **Lo demostramos ejecutando directamente en nuestro Ubuntu tanto la síntesis Yosys (`synth_gowin -family gw2a`) como los 16/16 bancos de simulación Verilog (incluido el banco integrado `mipi_tx_TB`) mediante un top Verilog puro sin LiteX ni Migen.**
3. **Consumo de recursos sorprendentemente bajo (medido con Yosys 0.52 `synth_gowin -family gw2a`):** Solo **764 LUT1–4** (3.7 % de GW2AR-18), **432 DFFs** (2.8 %), **360 ALU**, **0 BSRAMs** y el conjunto exacto de primitivas PHY (`rPLL`, `OSC`, `BUFG`, `CLKDIV`, `OSER4`, `2×OSER8`, `IODELAY`, `TBUF`, `TLVDS_TBUF`). Sumado a nuestra CPU + 32 KiB BSRAM de Etapa 2 (`2,882 LUT`, `1,369 DFF`, `16 SP`), el sistema combinado proyectado queda muy por debajo del 25 % de lógica y ~40 % de BSRAM de la `GW2AR-18`.
4. **Hallazgos críticos de hardware y toolchain que impactan `PONG_RISCV`:**
   - **Nuevo pin obligatorio descubierto:** **Pin 26 (`PANEL_CTRL`, `IOL29B`, `LVCMOS33`, `DRIVE=8`, `SLEW_RATE=SLOW`, `PULL_MODE=UP`)** — genera un pulso alto de 200 µs en `panel_startup.v` indispensable para el prearranque del LCD.
   - **Estándar eléctrico real de `Pin 120` (`resetn`):** debe ser **`LVCMOS25 PULL_MODE=UP`** (no `LVCMOS33`), porque comparte el **Banco 1 (`VCCIO1 = 2.52 V`)** con los 3 pares HS `LVDS25`.
   - **Tensión real de Banco 0 (`Pin 127`):** `1.21 V` medidos con multímetro → pines LP (`122–128`) usan **`LVCMOS12`, `DRIVE=8`, `SLEW_RATE=FAST`, `PULL_MODE=NONE`**.
   - **Cruce de dominios de reloj obligatorio:** nuestra CPU/SoC opera en **`CLK_REF = 40 MHz`**, mientras `mipi_tx` y `video_source` operan en **`CLK_BYTE = 55 MHz`** (generado por `rPLL`, con FSM en `posedge` y datapath en `negedge`). La PPU de Pong deberá usar memoria de video de doble puerto/doble reloj (`40 MHz` escritura CPU / `55 MHz` lectura PPU) y sincronizador para `VBlank`.
   - **Restricción crítica de empaquetado (`apicula_mixed.py`):** en Banco 1 conviven `3 × TLVDS_TBUF (LVDS25)` + `IBUF (LVCMOS25)` (`Pin 120`). `FPGBC_pantalla-main` parcha específicamente **Apicula `0.32`** (`tools/audit/apicula_mixed.py`) y usa `--vopt disable_gp_clock_routing` en `nextpnr-himbaechel-gowin`, mientras `FPGBC_digital_UN` usa Apicula `0.36+psram`. Habrá que armonizar una sola versión de Apicula en Etapa 8.
   - **Flag `-nobram` en `FPGBC_pantalla`:** su target añade `-nobram` a Yosys; **NO debemos copiar `-nobram`** en `PONG_RISCV`, porque nuestra BSRAM de 32 KiB necesita inferir los 16 bloques `SP`.
   - **Validación eléctrica física aún parcial:** los propios autores documentan explícitamente que **no se han medido con osciloscopio amplitudes diferenciales/modo común HS a 440 Mbit/s, ojos de señal ni continuidad/función eléctrica del Pin 26** (solo pruebas funcionales con barras visibles y analizador lógico digital).

---

## 2. Arquitectura Completa del Controlador MIPI DSI

El controlador implementa un transmisor MIPI DSI unidireccional de 2 carriles (`D0`, `D1`) + reloj diferencial (`CLK`), organizado en **5 subsistemas Verilog independientes**:

```
              CLK_REF (40 MHz, Pin 11) + GLOBAL_RST_N (Pin 120)
                                      │
          ┌───────────────────────────┼───────────────────────────┐
          ▼                           ▼                           ▼
  +---------------+         +-------------------+         +---------------+
  | board_control |         |  phy_supervisor   |         | panel_startup |
  | POR + reset   |────────▶| OSC + BUFG + WDT  |────────▶| 281ms + LP01  |
  | BL_EN/BL_PWM  |  RST_SUP| RESET / RST_BYTE  |         | Pin26 200us   |
  +---------------+         +---------+---------+         | 100ms + cede  |
                                      │                   +-------+-------+
                                      ▼                           │ PRE_LP / INIT_ENABLE
  +-------------------+       +---------------+                   ▼
  |  init_sequencer   |──────▶|               |          +-----------------+
  | ROM 223x11b (LUT) | INIT  |    mipi_tx    |          |       phy       |
  | 18 paq. LPDT      |       | LINK_FSM      |  LP/HS   | rPLL (220/55MHz)|
  +---------+---------+       | FRAME_TIMING  |─────────▶| PHY_CTRL_GOWIN  |──▶ Pines LP (122..128)
            │ INIT_DONE       | LP_TX         |          | 2x HS_SERIALIZER|──▶ Pines HS (112..117)
            ▼                 | HS_PACKER     |          | CLOCK_DDR (32t) |
  +-------------------+       | PHY_IF        |          | DPHY_PADS       |
  |   video_source    |──────▶|               |          +-----------------+
  | [A SUSTITUIR POR  | VID_* +---------------+
  |   PPU DE PONG]    |       (Dominio CLK_BYTE = 55 MHz: FSM en ↑, datapath en ↓)
  +-------------------+
```

### Convención de Flancos (CRÍTICA para cualquier módulo que conecte a `mipi_tx`)
- **Dominio principal de video:** `CLK_BYTE = 55.000 MHz` (`T = 18.182 ns`).
- **FSMs** (`link_fsm`, `phy_ctrl_gowin`, `panel_startup`): evalúan y transicionan en **`posedge CLK_BYTE`**.
- **Datapath** (`v_count`, `hs_packer`, `frame_timing`, `phy_if`, `hs_serializer`): actualizan contadores y capturan palabras en **`negedge CLK_BYTE`**.
- Por tanto, `VID_WORD[15:0]` presentado a `mipi_tx` debe estar **estable antes de `negedge CLK_BYTE`** cuando `VID_RD == 1`!

---

## 3. Inventario de Módulos RTL: Reutilización Directa vs Adaptación

Total de módulos Verilog en `FPGBC_pantalla-main/rtl/`: **35 archivos**.

| Subsistema | Archivos RTL | Acción en `PONG_RISCV` | Justificación |
|---|---|---|---|
| **PHY Gowin** (11 archivos) | `rtl/phy/{phy.v, clock_gen.v, clock_ddr.v, hs_serializer.v, dphy_pads.v}`, `rtl/phy/phy_ctrl/{phy_ctrl_gowin.v, phy_ctrl_guard.v}`, `rtl/phy/phy_supervisor/{phy_supervisor.v, phy_supervisor_control.v, phy_supervisor_fault.v, phy_supervisor_rearm.v, phy_supervisor_reset_sync.v, phy_supervisor_watch.v}` | **Copiar intactos (100 % directo)** | Probados en `GW2AR-LV18EQ144PC8/I7`, contienen manejo de `rPLL`, `OSER8`, `OSER4`, `IODELAY`, `TLVDS_TBUF`, `TBUF`, watchdog `OSC` y corte seguro `ISO`. |
| **Transmisor DSI** (16 archivos) | `rtl/mipi_tx/{mipi_tx.v, reg_0.v}`, `frame_timing/*.v`, `hs_packer/*.v`, `link_fsm/*.v`, `lp_tx/*.v`, `phy_if/*.v` | **Copiar intactos** *(opción A: cero cambios)* o **añadir 1 salida opcional `FRAME_START`/`VBLANK`** *(opción B)* | `mipi_tx` genera exactamente VSS/HSS/HSE/Blanking/RGB888/CRC16/EoTp para 720×720. Se detalla comparación en §8. |
| **Secuenciador de inicialización** (6 archivos + hex) | `rtl/init_sequencer/{init_sequencer.v, init_sequencer_ctrl.v, init_sequencer_a_count.v, init_sequencer_d_count.v, init_mem.v, init_mem.hex}` + `tools/rom/gen_init_mem_table.py` | **Copiar intactos** | Genera `init_mem_table.vh` (ROM de 223×11 bits en LUTs) con los 18 paquetes LPDT validados en placa. |
| **Control de placa y prearranque** (2 archivos) | `rtl/board/panel_startup.v`, `rtl/board/board_control.v` | **Copiar `panel_startup.v` intacto; evaluar/adaptar ligeramente `board_control.v`** | `board_control.v` ya genera `RST_SUP` (botón Pin 120 + POR 16 ciclos) y gestiona `BL_EN`/`BL_PWM` (apagado seguro en `CUT_BL`). Podemos reutilizar `RST_SUP` también para sincronizar el reset del SoC RISC-V o compartir `GLOBAL_RST_N` limpio. |
| **Fuente de video de barras** (4 archivos) | `rtl/video_source/{video_source.v, video_timing.v, v_count.v, color_bars.v}` | **NO integrar en el juego final (sustituir por PPU Pong + adaptador MIPI)** | Conservar `video_source` únicamente como patrón opcional de prueba/diagnóstico de pantalla en placa (ej. modo test). |
| **Integración LiteX/Migen** (`gateware/*`) | `gateware/targets/fpgbc.py`, `gateware/platforms/fpgbc.py` | **NO usar LiteX/Migen; reemplazar por top Verilog puro (`pong_fpgbc_top.v`) + `.cst` + `.sdc`** | Elimina toda dependencia de Migen/LiteX en nuestro SoC standalone. |
| **Modelos de simulación** (`sim/models/*`) | `rpll_model.v`, `oser8_model.v`, `osc_model.v`, `gowin_pad_models.v`, `clock_ddr/primitives_model.v`, `dphy_pads/primitives_model.v` | **Copiar para simulación integrada en Icarus Verilog** | Permiten simular el sistema completo `CPU + BSRAM + PPU + MIPI_TX + PHY` en Ubuntu sin herramientas propietarias. |

---

## 4. Primitivas Específicas de Gowin y Compatibilidad con `GW2AR-LV18EQ144PC8/I7`

Todas las primitivas usadas fueron verificadas directamente en el RTL y sintetizadas con éxito con **Yosys 0.52 (`synth_gowin -family gw2a`)**:

| Primitiva Gowin | Instancias | Módulo | Parámetros verificados | Compatibilidad `GW2AR-LV18EQ144PC8/I7` |
|---|---:|---|---|---|
| `rPLL` | 1 | `clock_gen.v` | `DEVICE="GW2AR-18"`, `FCLKIN="40"`, `IDIV=1`, `FBDIV=10`, `ODIV=4`, `SDIV=4` → `CLK_HS=220 MHz`, `CLK_BYTE=55 MHz`, `VCO=880 MHz` | Compatible (`GW2AR-18` tiene 4 rPLL; rango VCO 400–1200 MHz en DS226E). |
| `OSC` + `BUFG` | 1 + 1 | `phy_supervisor.v` | `DEVICE="GW2AR-18"`, `FREQ_DIV=10` (reloj watchdog independiente) | Compatible (`GW2AR-18` posee oscilador interno `OSC`). |
| `CLKDIV` | 1 | `clock_ddr.v` | `DIV_MODE="2"` (`220 MHz → 110 MHz PCLK_110`) | Compatible (recurso dedicado de reloj rápido). |
| `OSER4` | 1 | `clock_ddr.v` | `HWL="false"`, `LSREN="true"` (serializa reloj DDR 220 MHz) | Compatible (IOLOGIC dedicado). |
| `IODELAY` | 1 | `clock_ddr.v` | `C_STATIC_DLY=32` (ajuste de fase del reloj reenviado) | Compatible (rango 0–127 taps). *Nota: los 32 taps no están certificados con osciloscopio en conector.* |
| `OSER8` | 2 | `hs_serializer.v` (D0, D1) | `PCLK=55 MHz`, `FCLK=220 MHz` (440 Mbit/s DDR/lane) | Compatible (IOLOGIC dedicado). |
| `TBUF` | 6 | `dphy_pads.v` | Ramas LP P/N (D0, D1, CLK) en Banco 0 | Compatible (`LVCMOS12`, `DRIVE=8`, `SLEW_RATE=FAST`). |
| `TLVDS_TBUF` | 3 | `dphy_pads.v` | Drivers HS diferenciales (D0, D1, CLK) en Banco 1 | Compatible (`LVDS25`, pares True LVDS verificados en UG115E). |
| `IBUF` / `OBUF` | 2 / 3 | Top | `clk40`, `global_rst_n`, `panel_ctrl_out`, `backlight_en`, `backlight_pwm` | Compatible. |

### Recursos Medidos en Yosys 0.52 (`synth_gowin -family gw2a`, top Verilog puro sin LiteX)

| Recurso | `FPGBC_pantalla` (MIPI completo) | `cpu_mem_top` (Etapa 2: CPU + 32 KiB BSRAM) | Suma estimada preliminar | Capacidad `GW2AR-18` | Margen libre aprox. |
|---|---:|---:|---:|---:|---:|
| **LUT1–LUT4** | **764** | 2,882 | **~3,646** (+ PPU/UART/BTNS) | 20,736 | **> 75 %** |
| **MUX2_LUT5..8** | **106** | 468 | **~574** | — | Amplio |
| **ALU** | **360** | 203 | **~563** | — | Amplio |
| **DFF (todos los tipos)** | **432** | 1,369 | **~1,801** | 15,552 | **> 85 %** |
| **BSRAM (`SP`, 18 Kbit)** | **0** | **16** | **16** (+ 2–3 para PPU = ~19) | 46 | **~59 % libre** |
| **`check -assert`** | **0 problemas** | **0 problemas** | — | — | Limpio |

---

## 5. Frecuencias, Temporizaciones, Pines y Restricciones Eléctricas

### 5.1 Dominios de Reloj (`constraints/fpgbc.sdc`)

| Reloj | Frecuencia | Período (ns) | Origen | Uso en `PONG_RISCV` integrado |
|---|---:|---:|---|---|
| `CLK_REF` | **40.000 MHz** | `25.000` | Pin 11 (`clk40`) | **SoC Pong** (`FemtoRV32`, `bram_32k`, UART 57600, botones, timer), `board_control`, `panel_startup` (pulso Pin 26) |
| `CLK_BYTE` | **55.000 MHz** | `18.181818` | `rPLL CLKOUTD` | `mipi_tx`, `init_sequencer`, `panel_startup`, lado lectura del **PPU Pong** |
| `CLK_HS` | **220.000 MHz** | `4.545455` | `rPLL CLKOUT` | `OSER8` (D0/D1) y `OSER4`/`CLKDIV` (440 Mbit/s DDR por carril) |
| `PCLK_110` | **110.000 MHz** | `9.090909` | `CLKDIV ÷2` | `OSER4` reloj reenviado |
| `CLK_WD` | ~25–31 MHz (`32.258 ns` en SDC) | `32.258064` | `OSC ÷10 + BUFG` | Watchdog independiente en `phy_supervisor` |

### 5.2 Temporización de Cuadro DSI (`720 × 720` RGB888)
- **Ciclos por línea (`C_LINE`):** `1,166` ciclos de `CLK_BYTE` (55 MHz) = **`21.20 µs`**.
- **Líneas por cuadro:** `743` líneas totales:
  - Línea `0`: `VSS → HSE → EoTp` (6 palabras HS tras SoT).
  - Líneas `1..7` (7 líneas VBP): `HSS → HSE → EoTp` (6 palabras HS).
  - Líneas `8..727` (**720 líneas activas**): `HSS → Blanking (0x19, 68 B) → RGB888 (0x3E, 2160 B = 1080 palabras de 16 bits) → EoTp` (`1,124` palabras HS).
  - Líneas `728..742` (15 líneas VFP): `HSS → HSE → EoTp` (6 palabras HS).
- **Periodo de cuadro:** `743 × 21.20 µs = 15.7516 ms` → **`63.4857 Hz`**.
- **Duración de VBlank total:** `23 líneas × 21.20 µs = 487.6 µs` (`~19,504 ciclos` de CPU a 40 MHz!).

### 5.3 Pines y Restricciones Eléctricas (Actualizaciones Necesarias respecto a nuestro `.cst` de Etapa 1)

| Señal | Pin | Banco | Estándar / Atributos en `FPGBC_pantalla` | Conflicto / Diferencia con nuestro `fpgbc_gw2ar18.cst` |
|---|---:|---:|---|---|
| `clk` (`clk40`) | `11` | 6 | `LVCMOS33` | Sin conflicto. |
| `resetn` (`global_rst_n`) | `120` | **1** | **`LVCMOS25 PULL_MODE=UP`** | **CORRECCIÓN OBLIGATORIA:** nuestro `.cst` tenía `LVCMOS33`. Banco 1 tiene `VCCIO1 = 2.52 V` medidos. |
| `panel_ctrl_out` | **`26`** | 6 | **`LVCMOS33 DRIVE=8 SLEW_RATE=SLOW PULL_MODE=UP`** | **PIN FALTANTE:** debe añadirse; no choca con ningún pin de Pong (estaba entre los 36 no listados). |
| `bl_en` / `bl_pwm` | `46` / `47` | 5 | `LVCMOS33 PULL_MODE=NONE` | `bl_pwm` es **activo en bajo** para brillo máximo (`BL_PWM = !BL_EN`). |
| `LP_D0/D1/CLK` (P/N) | `122/123`, `124/125`, `126/128` | **0** | **`LVCMOS12 DRIVE=8 SLEW_RATE=FAST PULL_MODE=NONE`** | `VCCIO0 = 1.21 V` medidos en Pin 127. Sin conflicto con Pong. |
| `HS_D0/D1/CLK` (P/N) | `117/116`, `115/114`, `113/112` | **1** | **`LVDS25 PULL_MODE=NONE`** | `VCCIO1 = 2.52 V` medidos en Pin 109. Sin conflicto con Pong. |
| `uart_tx` / `uart_rx` / `link_oe` | `27` / `28` / `29` | 6 | `LVCMOS33` | Sin conflicto (de hecho `fpgbc.py` ya declara `serial` en 27/28!). |
| `btn_n[7:0]` | `101, 100, 102, 99, 51, 50, 97, 98` | 2, 3, 4 | `LVCMOS33 PULL_MODE=UP` | Sin conflicto alguno con ningún pin de MIPI, backlight ni `panel_ctrl_out`. |

> **Advertencia de validación eléctrica (NO asumida como cerrada):** Como advierte `docs/hardware.md` del repositorio auditado, **NO se han medido en osciloscopio** los niveles diferenciales/modo común HS a 440 Mbit/s, el diagrama de ojo CLK/D0/D1 ni la continuidad/función exacta del Pin 26 ni `VCCIO5`/`VCCIO6`. La evidencia física existente consiste en barras RGB888 visibles en la placa probada y capturas con analizador lógico LA1010.

---

## 6. Secuencia de Inicialización y Compatibilidad con la FPGBC

- **Prearranque (`panel_startup.v`):**
  1. Espera `LP_DRIVEN` (`LP11` en los 3 pares).
  2. Espera `281.358 ms` (`INITIAL_TICKS = 15,474,682` a 55 MHz).
  3. Aplica evento `LP01` en los 3 pares durante `421` ciclos (`~7.65 µs`), vuelve a `LP11` (`~369 µs`).
  4. Emite pulso alto en **Pin 26 (`PANEL_CTRL`)** durante `8,000` ciclos de 40 MHz (`200 µs`) + `8,012` ciclos de recuperación (`200.3 µs`).
  5. Preámbulo corto en D0 (`11→10→00→01→00→10→11`) + espera `100 ms` (`FINAL_TICKS = 5,500,000`), luego cede el bus (`INIT_ENABLE = 1`).
- **Secuencia LPDT (`init_sequencer.v` + `init_mem.hex`):**
  - **18 paquetes DSI** (204 bytes útiles, 223 palabras de 11 bits en ROM, SHA-256 validado por `gen_init_mem_table.py`):
    - 15 pausas de `9 ms`, 2 pausas de `65 ms` (tras Sleep Out `0x11` y paquete 10) y 1 pausa final de `7 ms` (durante cuyo último `1 ms`, `PREPARE_CLK` enciende el reloj HS en continuo).
    - Incluye los mismos 18 mensajes con ECC y CRC16 validados contra las capturas reales de la FPGBC (`LP_MIPI_DSI.kvdat`).
  - Al leer `END`, afirma `INIT_DONE = 1`, habilitando simultáneamente el backlight (`BL_EN=1`, `BL_PWM=0`) y la fuente de video.
- **Tiempo total desde reset hasta primer cuadro de video:** ~`658 ms` (`281 ms + 100 ms + 272 ms` de pausas LP). Nuestra CPU en Pong debe contemplar que durante los primeros ~0.7 s `INIT_DONE` estará en `0` (o simplemente esperar `VID_STATUS.VBLANK` sin timeout fatal).

---

## 7. Auditoría de Testbenches: Documentado vs Comprobado Ejecutando en Ubuntu

Se ejecutaron las pruebas disponibles directamente en nuestro entorno Ubuntu (`iverilog 12.0`, `vvp`, `python3 3.14.4`, `yosys 0.52`) dentro del directorio temporal aislado:

| Categoría / Prueba | Estado documentado en el repo | Estado **comprobado ejecutando en nuestro Ubuntu** | Observaciones |
|---|---|---|---|
| **Generador ROM** (`gen_init_mem_table.py --capture init_mem.hex`) | Funcional | **PASS ejecutado** (224 líneas generadas, SHA-256 validado) | Solo requiere Python 3 estándar. |
| **15 bancos Verilog unitarios/PHY** (`lp_tx`, `hs_packer`, `init_sequencer`, `frame_timing`, `link_fsm`, `phy_if`, `reg`, `video_source`, `clock_gen`, `clock_ddr`, `hs_serializer`, `dphy_pads`, `clock_data_phase`, `panel_startup` fases 0 ns y 9 ns, `backlight_control`) | PASS | **15/15 PASS ejecutados** (`panel_startup` probado en ambas fases `0 ns` y `9 ns` a escala real) | **0 errores.** Solo usan `iverilog`/`vvp` + `sim/models/`. |
| **Banco integrado completo (`mipi_tx_TB`)** | PASS (usando `fpgbc.v` generado por Migen) | **PASS ejecutado** (con wrapper Verilog puro sin Migen/LiteX!) | Verificó: prearranque, 18 paquetes LP, backlight, adelanto CLK, cuadro VSS + 2 líneas RGB con CRC + CLK continuo, pérdida de `CLK_REF` + rearme, pérdida de `CLK_BYTE` + rearme y corte asíncrono por botón. |
| **Síntesis Yosys Gowin GW2A** | Funcional (vía LiteX `.ys` con `-nobram`) | **PASS ejecutado** con Yosys 0.52 sin LiteX (`check -assert` = 0 problemas; 764 LUTs, 432 DFFs, 0 BSRAM) | Confirma 100 % que el RTL es independiente de LiteX/Migen. |
| **Pruebas Python `tools/capture`** (7 tests) | PASS | **7/7 PASS ejecutados** | Solo Python 3 estándar. |
| **Pruebas Python `sim/python/`** (`test_frame_pack`, `test_review_io`, `test_review_fuses`) | PASS (en Pixi) | **NO ejecutables hoy** (`ModuleNotFoundError: No module named 'apycula'`) | Requieren instalar `apycula` (solo necesario en Etapa 8 para auditoría de bitstream). |
| **Place & Route (`yowasp-nextpnr-himbaechel-gowin`) y carga (`openFPGALoader`)** | Funcional en Pixi | **NO ejecutables hoy** (herramientas no instaladas aún) | Pendiente de Etapa 8. |
| **Prueba en placa física FPGBC** | Documentado: 8 barras RGB888 visibles | **NO comprobado por nosotros** (sin placa conectada ni bitstream propio cargado) | Pendiente de Etapa 8 física. |

---

## 8. Sustitución de `video_source` y `color_bars` por la PPU de Pong: Interfaz Exacta

### 8.1 Contrato Real de `mipi_tx` hacia la Fuente de Video

Examinando `rtl/mipi_tx/mipi_tx.v`, `link_fsm.v`, `hs_packer.v` y `video_source.v`, la interfaz hacia `mipi_tx` consta de **solo 4 señales** en el dominio `CLK_BYTE` (55 MHz):

| Señal | Dirección | Ancho | Semántica y temporización verificada |
|---|---|---:|---|
| `VID_REQ` | Fuente → `mipi_tx` | 1 | `1` cuando `INIT_DONE && !RST_BYTE` y la fuente tiene línea lista al inicio (`ADDR == 0`). |
| `VID_LINE_RDY` | Fuente → `mipi_tx` | 1 | `1` cuando la línea completa está disponible (puede ir ligada a `VID_REQ` si la PPU siempre tiene lista la línea en su line-buffer). |
| `VID_RD` | `mipi_tx` → Fuente | 1 | Activo (`1`) exactamente durante las **1,080 palabras** del payload RGB888 de cada línea activa (líneas `8..727`). **Nunca se activa** en líneas de blanking (`0..7` y `728..742`). |
| `VID_WORD` | Fuente → `mipi_tx` | 16 | Palabra empaquetada RGB888 de 2 carriles (D0 = `[7:0]`, D1 = `[15:8]`), **estable antes de `negedge CLK_BYTE`**, siguiendo el ciclo de 3 fases por cada par de píxeles `(P0, P1)`:<br>• Fase `0`: `{G0, R0}`<br>• Fase `1`: `{R1, B0}`<br>• Fase `2`: `{B1, G1}` |

### 8.2 Interfaz Propuesta: `ppu_pong` (40 MHz / 55 MHz) ↔ `mipi_tx` (55 MHz)

Proponemos dividir el subsistema de video de `PONG_RISCV` en **dos módulos limpios** que sustituyen a `rtl/video_source/*`:

```
  [Bus CPU FemtoRV32 @ 40 MHz (CLK_REF)]
       │ mem_addr, mem_wdata, mem_wmask, mem_rstrb, cs_video
       ▼
+-------------------------------------------------------------------+
|  perip_ppu.v  (Dual-Clock: CPU @ 40 MHz  |  Scanout @ 55 MHz)     |
|                                                                   |
|  • TILE_RAM  (1 KiB): SDPB dual-clock (W: 40 MHz / R: 55 MHz)     |
|  • BG_MAP    (1 KiB): SDPB dual-clock (W: 40 MHz / R: 55 MHz)     |
|  • OAM       (64 B) : 16 sprites x 32b (doble buffer al VBlank)   |
|  • CTRL/SCX/SCY     : registros sincronizados a 55 MHz            |
|  • STATUS           : VBLANK_FLAG (cruce 55 MHz -> 40 MHz 2-FF)   |
|  • Motor scanline   : renderiza 1 fila logica (160 px x 2 bpp)    |
|                       en un line-buffer de 160x2 bits durante     |
|                       blanking horizontal / repeticion 4x         |
+-------------------------------+-----------------------------------+
                                │  (Dominio CLK_BYTE = 55 MHz)
                                │  line_buf[0:159] (2 bpp) + active_y[9:0]
                                ▼
+-------------------------------------------------------------------+
|  ppu_mipi_adapter.v  (Reemplazo directo 1:1 de video_source.v)    |
|                                                                   |
|  Entradas:  CLK_BYTE, RST_BYTE, INIT_DONE, VID_RD                 |
|  Salidas:   VID_REQ, VID_LINE_RDY, VID_WORD[15:0],                |
|             LINE_Y[9:0] (0..719), VBLANK_PULSE (fin de linea 719) |
|                                                                   |
|  • Cuenta ADDR (0..1079), RGB_PHASE (0..2) y LINE_Y (0..719) en ↓ |
|  • Aplica escalado entero 4x4 centrado (640x576 en 720x720)       |
|  • Mapea 2 bpp -> paleta RGB888 de 4 tonos (bordes = color marco) |
|  • Empaqueta 2 pixeles cada 3 ciclos ({G0,R0}, {R1,B0}, {B1,G1})  |
+-------------------------------+-----------------------------------+
                                │  VID_REQ, VID_LINE_RDY, VID_WORD, VID_RD
                                ▼
                    mipi_tx.v (100 % INTACTO)
```

#### ¿Por qué esta arquitectura con `line_buf[160×2b]` y `mipi_tx` 100 % intacto es óptima?
1. **Cero modificaciones a `mipi_tx` ni a `phy`:** se preservan todas las garantías temporales y los 16 testbenches de `FPGBC_pantalla-main`.
2. **Sincronía vertical garantizada:** `frame_timing` y `ppu_mipi_adapter` comparten el mismo `CLK_BYTE` y `RST_BYTE`; `VID_RD` ocurre exactamente `1,080` veces por cada una de las `720` líneas activas y `0` veces en las `23` líneas de blanking. Al completarse `ADDR == 1079 && VID_RD`, `LINE_Y` avanza `0..719` y emite `VBLANK_PULSE` al terminar la línea `719`, justo al inicio de los `487.6 µs` de VBlank real. *(Como mejora defensiva opcional en Fase de Integración, puede exponerse `BURST_KIND == 2'b00` desde `mipi_tx` para re-anclar `LINE_Y <= 0` en cada `VSS` sin alterar la temporización DSI).*
3. **Presupuesto temporal sobrado a 55 MHz:** cada fila lógica de Pong (`gy = 0..143`) se repite durante **4 líneas físicas** (`4 × 1,166 = 4,664 ciclos` de `CLK_BYTE`). Renderizar los 160 píxeles lógicos de la siguiente fila en el `line_buf` toma solo **~320–480 ciclos** (< 10 % del tiempo disponible), y durante `VID_RD` el adaptador solo hace una lectura combinacional/registrada de 2 bits + LUT de paleta (camino crítico trivial a 55 MHz).
4. **Doble buffer de OAM en VBlank:** la CPU puede actualizar sprites en cualquier momento desde 40 MHz sin *tearing* ni corrupción CDC; al pulso `VBLANK_PULSE`, el dominio de 55 MHz captura una instantánea limpia de los 16 sprites.

---

## 9. Adaptación de Escalado: `160 × 144` → `720 × 720` Conservando Relación de Aspecto

La resolución lógica de Pong (`hal.h`) es **`160 × 144`** (relación de aspecto **`10 : 9` = `1.111`**, idéntica al Game Boy Color). El panel físico es **`720 × 720`** (relación **`1 : 1`**).

| Opción de escalado | Tamaño activo | Relación de aspecto | Bordes (izq/der, sup/inf) | Calidad visual | Costo hardware |
|---|---|---|---|---|---|
| **Opción A — Escalado entero exacto `4 × 4` (RECOMENDADA)** | **`640 × 576`** | **`10 : 9` exacta** (0 % distorsión) | `40 px` izq/der (`x ∈ [40..679]`), `72 px` sup/inf (`y ∈ [72..647]`) | **Píxeles perfectamente cuadrados y nítidos** (cubre 88.9 % ancho × 80 % alto) | **Mínimo**: `gx = (px_x - 40) >> 2`, `gy = (line_y - 72) >> 2` (solo restas y corrimientos de bits!) |
| Opción B — Escalado fraccional `4.5 × 4.5` | `720 × 648` | `10 : 9` | `0 px` izq/der, `36 px` sup/inf | Irregularidad visual (píxeles alternan entre 4 px y 5 px; texto/red desiguales) | Mayor (acumulador de fase fraccional `×2/9`) |
| Opción C — Estiramiento `4.5 × 5` | `720 × 720` | `1 : 1` (**distorsiona +11 % vertical**) | `0 px` | Pelota ovalada y artefactos horizontales | Mayor + viola conservación de aspecto |

### Detalle Matemático de Alineación de `4 × 4` con el Empaquetado de 2 Píxeles de `mipi_tx`
- `X_LEFT = 40` (par y múltiplo de 4), `X_RIGHT = 679`, `Y_TOP = 72`, `Y_BOTTOM = 647`.
- En `ppu_mipi_adapter`, el par de píxeles actuales `pair_idx = 0..359` (incrementa cada 3 ciclos de `RGB_PHASE`, es decir, `p0_x = pair_idx << 1`, `p1_x = p0_x | 1`):
  - **Propiedad clave:** como `X_LEFT = 40` y `WIDTH = 640` son múltiplos de 4, **`p0_x` y `p1_x` SIEMPRE pertenecen al MISMO píxel lógico `gx`!**
  - Comprobación: `p0_x = 2k`, `p1_x = 2k + 1`. Como `40` es múltiplo de 4, `(2k - 40) >> 2 == (2k + 1 - 40) >> 2` para TODO `k`!
  - **Resultado espectacular:** los dos píxeles del par (`P0` y `P1`) tienen **EXACTAMENTE EL MISMO COLOR `(R, G, B)`**! El empaquetador de `ppu_mipi_adapter` se reduce literalmente a:
    - Fase `0`: `VID_WORD = {G, R}`
    - Fase `1`: `VID_WORD = {R, B}`
    - Fase `2`: `VID_WORD = {B, G}`
    (¡idéntico en simplicidad al `color_bars.v` original, con **una sola lectura de `line_buf`** por cada 3 ciclos de `CLK_BYTE`!).

---

## 10. Dependencias, Herramientas e Incompatibilidades Detectadas

### 10.1 Dependencias de LiteX/Migen vs Nuestro Flujo Standalone
- **LiteX / Migen:** **NO son necesarios** para simular ni sintetizar el RTL de `FPGBC_pantalla`. Solo se usaban en `gateware/targets/fpgbc.py` para generar el top `fpgbc.v` y `fpgbc.cst`.
- **Generación de tabla ROM:** `tools/rom/gen_init_mem_table.py` solo usa Python 3 estándar (`hashlib`, `pathlib`, `argparse`).
- **Herramientas físicas (Etapa 8):**
  - `yosys >= 0.7` (actualmente Ubuntu tiene `0.52`, que ya sintetiza el RTL, pero el flujo oficial de PnR usa `yosys >= 0.7` + `nextpnr-himbaechel-gowin` + `apycula` + `openFPGALoader`).
  - **Flag de PnR obligatorio:** `--vopt disable_gp_clock_routing` (requerido para enrutar correctamente las 5 redes de reloj globales en `GW2A-18C`).

### 10.2 Incompatibilidades y Puntos de Atención Detectados

| # | Incompatibilidad / Riesgo | Severidad | Solución concreta |
|---|---|---|---|
| 1 | **`-nobram` en `gateware/targets/fpgbc.py` (L112)** | Alta | NO copiar `-nobram`: nuestra `bram_32k.v` requiere los 16 bloques `SP`, y `init_mem.v` usa `case` (sintetizado en LUTs de todas formas). |
| 2 | **Conflicto de versión de Apicula: `0.32` (`apicula_mixed.py`) vs `0.36+psram` (`FPGBC_digital_UN`)** | Alta (en Etapa 8) | Como `PONG_RISCV` **NO usa PSRAM**, podemos usar el flujo verificado de **`FPGBC_pantalla` (Apicula 0.32 + `apicula_mixed.py` + `audit_bitstream.py`)** o validar si Apicula 0.36 soporta nativamente `3×TLVDS_TBUF/LVDS25 + IBUF/LVCMOS25` en Banco 1 antes de programar. |
| 3 | **`resetn` (Pin 120) en `LVCMOS25` vs `LVCMOS33`** | Alta | Actualizar `constraints/fpgbc_gw2ar18.cst` a `IO_TYPE=LVCMOS25 PULL_MODE=UP` para Pin 120 (Banco 1 = 2.52 V). |
| 4 | **Cruce de reloj `40 MHz` ↔ `55 MHz` y flancos `↑`/`↓` en `mipi_tx`** | Alta | Aislar estrictamente ambos dominios en `perip_ppu.v` (`SDPB` dual-clock + doble buffer OAM + sincronizador 2-FF de `VBLANK_FLAG`) y registrar `VID_WORD` en `negedge CLK_BYTE`. |
| 5 | **Refresco nominal de `63.49 Hz` vs `60 Hz` esperados por `game.c`** | Baja | Diferencia de +5.8 % imperceptible e idéntica en ambas FPGBC (`LINK_TIMEOUT = 120` cuadros ≈ `1.89 s`). No requiere modificar `game.c`. |
| 6 | **Tiempo de inicialización LCD (~658 ms tras reset)** | Baja | Al arrancar, `hal_init()` en Pong carga tiles y dibuja título en la PPU (`TILE_RAM`/`BG_MAP`) de inmediato; las primeras llamadas a `hal_frame()` esperan `VBLANK_FLAG` (o usan fallback de timer si se compila sin MIPI). |
| 7 | **Uso de `RST_SUP` vs `resetn` en el SoC** | Media | `board_control.v` ya debounced/sincroniza `GLOBAL_RST_N` (Pin 120) + 16 ciclos de POR → `RST_SUP` (activo en alto en `CLK_REF`). El SoC RISC-V puede usar `soc_resetn = !RST_SUP` para arrancar limpio tanto en POR como al pulsar el botón de volumen. |

---

## 11. Viabilidad sin Alterar CPU, Memoria ni Lógica Original de Pong

**Conclusión verificada: SÍ, 100 % viable.**
- **CPU (`rtl/cpu/femtorv32_quark_un_irq.v`):** **0 cambios** (sigue operando a `40 MHz` con `interrupt_request = 1'b0`).
- **Memoria (`rtl/memory/bram_32k.v`):** **0 cambios** (sigue usando 16 bloques `SP` a `40 MHz`, dejando 30 bloques BSRAM libres para la PPU y FIFOs).
- **Lógica de Pong (`game.c`, `tiles.c`, `link.c`, `sound.c`, `main.c`, `hal.h`):** **0 cambios** (nuestra `perip_ppu.v` implementa exactamente el mapa `VIDEO.md` de `hal.h`, y `hal_soc.c` escribe directamente en `0x0050_0000`).

---

## 12. Propuesta Concreta de Integración (Para Ejecución en Etapas 6 y 8)

### A. Archivos a reutilizar directamente (copiar intactos desde `FPGBC_pantalla-main` a `rtl/video/mipi/` en Etapa 6)
- `rtl/phy/` completo (11 archivos Verilog).
- `rtl/mipi_tx/` completo (16 archivos Verilog).
- `rtl/init_sequencer/` completo (6 archivos Verilog + `init_mem.hex`) + `tools/rom/gen_init_mem_table.py` → `scripts/`.
- `rtl/board/panel_startup.v` y `rtl/board/board_control.v`.
- `sim/models/` (6 archivos de modelos de primitivas Gowin para simulación en Icarus Verilog).

### B. Archivos nuevos / adaptados a desarrollar en `PONG_RISCV` (en Etapas 6 y 8)
- **Nuevos (Etapa 6):**
  - `rtl/video/perip_ppu.v` — Periférico MMIO (`0x0050_0000`, mapa `VIDEO.md`) con `TILE_RAM`/`BG_MAP` dual-clock (`40 MHz` / `55 MHz`), doble buffer OAM y generador de línea `160 × 2 bpp`.
  - `rtl/video/ppu_mipi_adapter.v` — Sustituto directo de `video_source.v` + `color_bars.v`, con escalado entero `4×4` centrado (`640×576` en `720×720`), paleta RGB888 y empaquetado de 3 fases en `negedge CLK_BYTE`.
  - `simulation/testbenches/tb_ppu_mipi.v` — Testbench integrado que decodifica paquetes HS RGB888 desde los pads MIPI modelados (`HS_D0`/`HS_D1`/`HS_CLK`), verifica ECC y CRC16 de las 720 líneas y exporta cuadros reales de Pong en `.ppm` (`720×720` y `160×144`)!
- **Adaptados (Etapa 8):**
  - `constraints/fpgbc_gw2ar18.cst` — Corregir Pin 120 a `LVCMOS25`, añadir Pin 26 (`panel_ctrl_out`) y los 12 pines LP/HS MIPI con sus estándares exactos (`LVCMOS12` / `LVDS25`).
  - `constraints/fpgbc_gw2ar18.sdc` — Incorporar las 5 definiciones de reloj (`CLK_REF`, `CLK_BYTE`, `CLK_HS`, `PCLK_110`, `CLK_WD`).
  - `rtl/soc/pong_fpgbc_top.v` — Top Verilog puro que une `pong_soc` (40 MHz) + `perip_ppu` + `ppu_mipi_adapter` + `mipi_tx` + `phy` + `panel_startup` + `board_control` + `phy_supervisor` + `IBUF`/`OBUF`, sin LiteX/Migen.
  - Evaluar adaptación de `tools/audit/audit_bitstream.py` + `apicula_mixed.py` para auditar el bitstream final de Pong antes de cargarlo a la placa.

### C. Pruebas obligatorias antes de programar hardware físico
1. Regresión de los 16 bancos de `FPGBC_pantalla` dentro de `PONG_RISCV`.
2. Simulación unitaria de `perip_ppu.v` + `ppu_mipi_adapter.v` (verificación CDC `40 MHz ↔ 55 MHz`, 1,080 palabras/línea, 720 líneas activas, escalado `4×4` exacto, paleta y `VBLANK_FLAG`).
3. Simulación integrada `CPU + BSRAM + PPU + MIPI_TX + PHY` decodificando los pads MIPI y generando imagen `.ppm` verificable del tablero de Pong.
4. Síntesis Yosys GW2A del sistema completo verificando simultáneamente: `16` bloques `SP` de BSRAM CPU + BSRAMs de PPU + primitivas MIPI intactas (`rPLL`, `OSER8`, `OSER4`, `IODELAY`, `TLVDS_TBUF`, `TBUF`, `OSC`).
5. Place & Route con `nextpnr-himbaechel-gowin --vopt disable_gp_clock_routing` + auditoría de rutas de reloj globales y fusibles de Banco 0/1 antes de cargar por `openFPGALoader --write-sram`.

### D. Limitaciones pendientes
- **Instalación de entorno PnR/empaquetado Gowin** (`pixi` + `yosys >= 0.7` + `nextpnr-himbaechel-gowin` + `apycula` compatible con Banco 1 mixto + `openFPGALoader`).
- **Caracterización eléctrica física pendiente** en placa real (niveles LP/HS, ojo a 440 Mbit/s, taps de `IODELAY`, circuito de Pin 26 y backlight).
- **Prueba física real** del bitstream integrado de Pong en las dos placas Funnyplaying FPGBC.
