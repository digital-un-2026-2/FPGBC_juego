# Etapa 1B — Auditoría Oficial de Hardware: Funnyplaying FPGBC

**Fecha:** 2026-11-30  
**Fuente auditada (Fuente C):** `FPGBC_digital_UN-main.zip` (snapshot local de `https://github.com/digital-un-2026-2/FPGBC_digital_UN`)  
**Fuentes cruzadas:** Fuente A (`pongv1.9`), Fuente B (`digital_UN-main/femtoRV/basic/` y `digital_UN-main/FPGBC/Docs/`).  
**Política de archivos:** Inspección en modo solo lectura; cero modificaciones en los repositorios originales.

---

## 1. Identificación Verificada del Hardware

Todos los parámetros físicos fueron contrastados directamente contra archivos de plataforma, constraints, esquemático KiCad y pinout del repositorio `FPGBC_digital_UN`:

| Característica | Valor verificado | Evidencia directa en archivos | Estado |
|---|---|---|---|
| **Placa / Consola** | Funnyplaying FPGBC | `README.md` (L3), `soc/FPGBC_unal_platform.py` | **Verificado** |
| **FPGA** | Gowin `GW2AR-LV18EQ144PC8/I7` (`devicename="GW2AR-18C"`, familia PnR `GW2A-18C`, serie Arora II) | `soc/FPGBC_unal_platform.py` (L97), `test/env/min_soc/Makefile` (L53–54), `docs/identified_pins/chips.md` (L1) | **Verificado** |
| **Encapsulado** | `eLQFP144P` (144 pines externos + 26 IOB internos SiP para PSRAM) | `scripts/apycula_psram/README.md` (L1–4), `docs/identified_pins/gowin_ar_lv18e144pc.csv` | **Verificado** |
| **Reloj de entrada** | Oscilador/cristal de **40.000 MHz** (`period = 25.000 ns`) en **Pin 11** (`IOL27A/GCLKT_7`, `LVCMOS33`) | `soc/FPGBC_unal_platform.py` (L22, L93), `test/env/min_soc/gw2ar_eq144.cst` (L1–2), `gw2ar_eq144.sdc` (L1), `gowin_ar_lv18e144pc.csv` (L109) | **Verificado** |
| **BSRAM interna** | **828 Kbit** = 46 bloques de 18 Kbit (`~92 KiB` útiles en modo byte/32-bit) | `README.md` (L26), Gowin DS226E | **Verificado** |
| **PSRAM interna (SiP)** | **64 Mbit** (2 canales × 8 bits DQ = 16 bits, 26 pines internos SiP; canal 0 probado en LiteX como 4 MiB útiles con `GowinHyperRAM`, `clk_ratio="2:1"`) | `README.md` (L24, L101–102), `soc/FPGBC_unal_platform.py` (L77–86), `soc/FPGBC_unal_target.py` (L104–119), `scripts/apycula_psram/README.md` | **Verificado** |
| **Flash SPI externa** | Winbond **W25Q16JVSIQ** (16 Mbit = 2 MiB) en pines `93`–`96` | `docs/identified_pins/chips.md` (L15), `soc/FPGBC_unal_platform.py` (L34–40), `soc/FPGBC_unal_target.py` (L98) | **Verificado** |
| **EEPROM I2C** | HGSEMI **24C04C** (4 Kbit) en pines `23` (SDA) y `24` (SCL) | `docs/identified_pins/chips.md` (L5), `soc/FPGBC_unal_platform.py` (L43–47) | **Verificado** |
| **MCU auxiliar** | WCH **CH32V203C8T6** conectado a pines de configuración FPGA (`15`, `20`, `21`, `22`, `86`, `88`, `90`, `144`) y USB | `docs/identified_pins/chips.md` (L3), `gowin_ar_lv18e144pc.csv` (L6–9, L12–16) | **Verificado** |
| **Amplificador de audio** | **TC8002D** (compatible HXJ8002 / IS31AP4991) | `docs/identified_pins/chips.md` (L13), `docs/schematic/FPGBC_reverse.kicad_sch` (L8, L12580) | **Verificado (pines FPGA sin mapear aún)** |
| **Convertidores de nivel** | `SN74LVC8T245` (datos cartucho, DIR=pin 59), `TXB0104` (comandos cartucho, OE=pin 48), `TXS0101` (`TT5`, CLK de GB Link, OE=pin 29) | `docs/identified_pins/chips.md` (L7, L9, L19), `gowin_ar_lv18e144pc.csv` (L32, L100–101), `docs/GB Link Port Connections.jpeg` | **Verificado** |
| **PMIC / Potencia** | `EA3059` y `LP28303A` | `docs/identified_pins/chips.md` (L11, L17) | **Verificado** |
| **Pines identificados totales** | **108 de 144 pines** documentados en `gowin_ar_lv18e144pc.csv` (36 pines aún sin mapear) | Análisis directo de `gowin_ar_lv18e144pc.csv` y `lqfp144_pinout.png` | **Verificado** |

---

## 2. Tabla Completa de Asignación de Pines Relevantes (`GW2AR-LV18EQ144PC8/I7`)

Fuentes primarias: `docs/identified_pins/gowin_ar_lv18e144pc.csv`, `soc/FPGBC_unal_platform.py`, `test/env/min_soc/gw2ar_eq144.cst`.

### 2.1 Reloj, Reset y JTAG

| Señal | Pin FPGA | Nombre Gowin | Estándar / Pull | Observación |
|---|---:|---|---|---|
| `clk` (40 MHz) | **11** | `IOL27A/GCLKT_7` | `LVCMOS33` | Entrada de reloj global (`25.000 ns`) |
| `resetn` (Vol. push) | **120** | `IOT30B/GCLKC_1` | `LVCMOS33 PULL_MODE=UP` | Botón push de rueda de volumen (activo en bajo, usado como reset en LiteX y `min_soc`) |
| `vol_up_n` | **119** | `IOT38A` | `LVCMOS33 PULL_MODE=UP` | Rueda de volumen + (activo en bajo) |
| `vol_down_n` | **121** | `IOT30A/GCLKT_1` | `LVCMOS33 PULL_MODE=UP` | Rueda de volumen − (activo en bajo) |
| `JTAG TMS / TCK / TDI / TDO` | **13 / 14 / 16 / 18** | `IOR25B / 26A / 26B / 25A` | Dedicados JTAG | Programación SRAM vía `ft232RL` |

### 2.2 Botones de Juego (Todos activos en bajo, pull-up interno requerido)

| Botón | Pin FPGA | Nombre Gowin | Estándar / Pull | Uso en Pong |
|---|---:|---|---|---|
| `A` | **51** | `IOB20B` | `LVCMOS33 PULL_MODE=UP` | J2 subir (solo 1 VS 1 local) |
| `B` | **50** | `IOB20A` | `LVCMOS33 PULL_MODE=UP` | J2 bajar (solo 1 VS 1 local) |
| `START` | **97** | `IOR27B/GCLKC_2` | `LVCMOS33 PULL_MODE=UP` | Elegir / Sacar / Pausa / Revancha |
| `SELECT` | **98** | `IOR27A/GCLKT_2` | `LVCMOS33 PULL_MODE=UP` | Volver / Menú / Cancelar |
| `RIGHT` | **99** | `IOR22B` | `LVCMOS33 PULL_MODE=UP` | Disponible |
| `DOWN` | **100** | `IOR22A` | `LVCMOS33 PULL_MODE=UP` | Bajar paleta / Menú |
| `UP` | **101** | `IOR20B` | `LVCMOS33 PULL_MODE=UP` | Subir paleta / Menú |
| `LEFT` | **102** | `IOR20A` | `LVCMOS33 PULL_MODE=UP` | Disponible |

### 2.3 Interfaz GB Link (Comunicación entre las Dos Placas)

| Señal FPGA | Pin FPGA | Nombre Gowin | Conector GB Link | Electrónica verificada (`GB Link Port Connections.jpeg`) |
|---|---:|---|---|---|
| `TXD` (`serial_out`) | **27** | `IOL33B` | **Pin 3 (`SI`)** | Conexión directa a pin 3 del conector (3.3 V LVCMOS) |
| `RXD` (`serial_in`) | **28** | `IOL33A` | **Pin 2 (`SO`)** | Conexión directa a pin 2 del conector (3.3 V LVCMOS) |
| `link_oe` (`OE TT5`) | **29** | `IOL36A` | Habilitador `TT5` (`TXS0101`) | Controla salida del traductor de nivel `TT5` para el pin 5 (`SC`) |
| `link_clk` (`GB LINK CLK`) | **30** | `IOL36B` | **Pin 5 (`SC`)** vía `TT5` | Línea bidireccional de reloj SPI del Game Boy |
| `GND` | `VSS` | — | **Pin 6 (`GND`) y Shield** | Tierra común obligatoria entre ambas consolas |
| `VCC` | — | — | **Pin 1 (`VCC`)** | **NO interconectar** entre dos FPGBC con alimentación independiente |

### 2.4 Interfaz de Video (LCD MIPI DSI 2 Lanes + Backlight)

| Señal | Pin FPGA (HS LVDS, Banco 1) | Pin FPGA (LP CMOS vía 100 Ω, Banco 0) | Observación |
|---|---:|---:|---|
| `MIPI CLK_P / CLK_N` | **113 / 112** (`IOT48A / 48B`) | **126 / 128** (`IOT23A / 19A`) | Reloj diferencial D-PHY + ramas LP |
| `MIPI DATA 1_P / 1_N` | **115 / 114** (`IOT42A / 42B`) | **124 / 125** (`IOT23B / 22A`) | Carril de datos 1 HS + LP |
| `MIPI DATA 0_P / 0_N` | **117 / 116** (`IOT40A / 40B`) | **122 / 123** (`IOT27B / 27A`) | Carril de datos 0 HS + LP (LPDT init) |
| `Backlight Power Enable` | **46** (`IOB14A`) | — | Encendido del backlight del LCD |
| `Backlight PWM` | **47** (`IOB14B`) | — | Control de brillo del backlight |

### 2.5 Otros Periféricos en Placa (Referencia)

- **SPI Flash (`W25Q16JVSIQ`)**: `CLK=93`, `CS_N=94`, `MOSI=95`, `MISO=96`.
- **EEPROM I2C (`24C04C`)**: `SDA=23`, `SCL=24`.
- **Cartucho Game Boy**: `CLK=60`, `/WR=61`, `/RD=62`, `/CS=63`, `OE_cmd=48`, `DIR_data=59`, `A0..A15` = `64..72, 76, 78..80, 82..84`, `D0..D7` = `45..38` (orden corregido verificado en `gw2ar_eq144.cst` L62–78).
- **Audio (`TC8002D`)**: **Pines FPGA no identificados aún** en `gowin_ar_lv18e144pc.csv` ni en `FPGBC_reverse.kicad_sch` (quedan 36 pines de la FPGA sin mapear: `[3, 4, 6, 7, 9, 10, 12, 25, 26, 32..35, 49, 52, 54, 56..58, 85, 92, 105, 106, 110, 111, 118, 129..138]`).

---

## 3. Análisis Técnico de la Interfaz GB Link para Comunicación Dual-FPGA

### 3.1 Discrepancia Detectada entre Archivos del Repositorio

Se encontró una inconsistencia documental importante que quedó resuelta mediante triangulación:
- `soc/FPGBC_unal_platform.py` (L26–27), `soc/FPGBC_unal_target.py` (L91–92), `test/env/min_soc/gw2ar_eq144.cst` (L4–7), `docs/identified_pins/gowin_ar_lv18e144pc.csv` (L30–31) y `digital_UN-main/Litex/board/fpgbc_plat.py` (L22–23) coinciden unánimemente en: **`TXD = Pin 27`**, **`RXD = Pin 28`**.
- En cambio, `blocks/connections.d2` (L157–158) tiene los nombres invertidos (`Serial Out = 28`, `Serial In = 27`).
- La imagen `docs/GB Link Port Connections.jpeg` explica el origen físico exacto: **Pin 27** va al contacto **3 (`SI`)** del conector y **Pin 28** va al contacto **2 (`SO`)**. Por eso, en el SoC de la UNAL (`TXD=27`, `RXD=28`), un **cable de enlace cruzado de Game Boy** (que cruza contacto `2 ↔ 3` y une `6 GND ↔ 6 GND`) conecta automáticamente:
  - **FPGBC 1 `TXD` (Pin 27 → contacto 3)** ──► **contacto 2 → FPGBC 2 `RXD` (Pin 28)**
  - **FPGBC 1 `RXD` (Pin 28 → contacto 2)** ◄── **contacto 3 ← FPGBC 2 `TXD` (Pin 27)**
  - **FPGBC 1 `GND` (contacto 6)** ──── **FPGBC 2 `GND` (contacto 6)**

### 3.2 Características Eléctricas y Riesgos en GB Link

1. **Niveles lógicos**: Según `GB Link Port Connections.jpeg`, los pines 27 y 28 de la FPGA van directamente al conector (nivel `LVCMOS33` = 3.3 V; `VCCX/VCCIO4/VCCIO6 = 3.3 V` en pines 31 y 55). Entre **dos placas FPGBC**, ambas operan a **3.3 V**, por lo que la interconexión UART es **eléctricamente segura y directa**. *Advertencia*: no conectar directamente un Game Boy clásico de 5 V sin verificar tolerancia de voltaje, ni unir el Pin 1 (`VCC`) entre dos consolas alimentadas por separado.
2. **Contención potencial en Pin 30 / `TT5` (`TXS0101`)**: Un cable GB Link estándar conecta el Pin 5 (`SC`) **directo (sin cruzar)** entre ambas consolas. En `min_soc/SOC.v` (L40) se asigna `link_oe = 1'b1` (habilitando `TT5`), lo cual funciona con un adaptador USB-UART en PC, pero **entre dos FPGBC podría causar contención eléctrica en `SC` si ambas manejan el pin 30 como salida**.
   - **Mitigación obligatoria**: En modo UART entre dos FPGBC, mantener **`link_oe = 1'b0`** (pone `TT5` en alta impedancia) y dejar Pin 30 como entrada/alta impedancia.
3. **Evaluación UART vs SPI (GB Link nativo)**:
   - El protocolo original Game Boy sobre GB Link es un SPI síncrono a ~8 kHz que requiere compartir reloj en `SC` (Pin 5) y gestionar `TT5`.
   - **UART asíncrono (57600 baudios, 8N1) sobre Pins 27 (TX) / 28 (RX) + GND** es **técnicamente superior** para nuestro proyecto porque:
     - Está probado en la FPGBC física tanto en LiteX como en `min_soc`.
     - Reutiliza directamente `link.c` y la arquitectura maestro-esclavo de `pongv1.9` (con trama `0x5A | tipo | datos | suma`, tolerancia a pérdida y timeout `SIN CONEXION`).
     - Elimina la contención de reloj en `SC` y permite usar el **mismo puerto físico** con un adaptador USB-UART 3.3 V en el PC para depuración.
     - No hay ningún otro conector serial externo libre en la FPGBC (salvo JTAG o soldar cables al slot de cartucho).

---

## 4. Auditoría de la Interfaz de Video Real de la FPGBC

### 4.1 Hechos Verificados vs Limitaciones Críticas

1. **No existe salida VGA ni HDMI en la FPGBC**: La única pantalla física de la placa es el panel **LCD IPS de 3.1" conectado por MIPI DSI de 2 carriles** (6 pines HS True LVDS + 6 pines LP CMOS con resistencias de 100 Ω + 2 pines de backlight).
2. **No existe RTL de controlador MIPI DSI en `FPGBC_digital_UN`**: En `soc/FPGBC_unal_platform.py` (L73) figura explícitamente `#MIPI LDC TODO`.
3. **Estado real de la ingeniería inversa del LCD MIPI** (verificado en `digital_UN-main/FPGBC/Docs/mipi_controlador_trama.md`, fechado 2026-11-23/24):
   - **Verificado**: Secuencia de inicialización LP completa (18 paquetes LPDT con escape `0x87`, ECC y CRC16 validados; incluye `Sleep Out 0x11` y `Display On 0x29`), esquema eléctrico D-PHY TX con `OSER8` + `TLVDS_TBUF` + ramas `100 Ω` confirmadas en PCB.
   - **NO verificado aún (pendiente en el curso / equipo de pantalla)**:
     - Frecuencia exacta del reloj HS D-PHY (`FCLK`/`Rlane`) y relación de fase de 90° en `rPLL` de Gowin.
     - Paquetes HS de píxeles no decodificados (no confirmado si el panel usa `RGB888` `DT=0x3E`, resolución activa exacta `720×720` vs `640×640`, ni orden exacto de paquetes `VSS`/`HSS`/blanking).
     - Relación temporal con reset/alimentación del panel y confirmación de `VCCIO0` (`2.5 V` en CSV vs `LVCMOS12` en la nota de Gowin IPUG112).

### 4.2 Consecuencia Arquitectónica para el Video de Pong

- **La propuesta previa de VGA 800×600 @ 60 Hz NO puede usarse como salida física definitiva hacia la pantalla interna de la FPGBC.**
- **Estrategia técnicamente correcta (Video en 2 Capas Desacopladas)**:
  1. **Capa 1 — Motor PPU (`ppu_core.v`) compatible con `VIDEO.md`**: Genera en hardware los píxeles lógicos `160 × 144` (64 tiles de 8×8 a 2 bpp + mapa de fondo 32×32 + 16 sprites OAM + paleta RGB + señal `VBlank`), consumiendo solo **~2.1 KiB de BSRAM**.
  2. **Capa 2 — Adaptador de Salida (PHY Backend intercambiables)**:
     - **Backend FPGBC (objetivo físico final):** **Controlador MIPI DSI 2-lane TX** (secuenciador LP con los 18 mensajes validados + empaquetador DSI ECC/CRC16 + escalador entero `4×4` de `160×144` → `640×576` centrado + `OSER8`/`TLVDS_TBUF` Gowin) — **bloqueado en hardware real hasta cerrar los parámetros HS del panel** (o integrar el módulo que entregue el equipo de pantalla del curso).
     - **Backend de Simulación / Verificación (`video_raster_sim` / interfaz RGB+Sync):** Permite verificar el PPU completo, los 60 Hz de VBlank y exportar cuadros reales en formato `.ppm` en Icarus Verilog **desde hoy, sin depender de los parámetros HS del MIPI**.
     - **Alternativa temporal de pruebas en placa física** (mientras se cierra MIPI HS): salida ASCII por UART en pruebas de 1 sola placa (como `hal_cartucho.c`), o verificación con analizador lógico / DAC VGA externo en pines libres del conector de cartucho si se requiriera demostración externa.

---

## 5. Comparación de las Tres Implementaciones de FemtoRV32

| Característica | `femtorv32_quark_V2.v` (Fuente B — Profesor) | `femtorv32_quark_un_irq.v` (Fuente C — `min_soc`) | `femtorv32_intermissum.v` (Fuente C — LiteX) |
|---|---|---|---|
| **ISA** | `RV32I` (solo `rdcycle` 32b) | `RV32I` + `Zicsr` + `MRET` (`mstatus`, `mtvec`, `mepc`, `mcause`, `cycle`/`cycleh` 64b) | `RV32IM` + `Zicsr` + `MRET` (mul/div HW) |
| **Interrupciones** | No | **Sí** (1 línea `interrupt_request` con latch sticky) | **Sí** (1 línea + wrapper CSR 32 IRQ en LiteX) |
| **Calidad de síntesis Gowin** | Usa bloques `initial`; 1 solo bloque `always` mixto | **Excelente**: FSM explícita 2 bloques (secuencial + combinacional), reset síncrono en todo registro, sin `initial`, sin latches | Bueno, pero mayor complejidad y área (~2× LUTs) |
| **Validado en `GW2AR-18C` (FPGBC) a 40 MHz** | No validado directamente | **Sí** (`test/env/min_soc` a 40 MHz) | **Sí** (`soc/FPGBC_unal_target.py` a 40 MHz) |
| **Compatibilidad de bus** | Bus nativo simple (1 ciclo) | **Exactamente el mismo bus nativo simple** | Wishbone vía wrapper LiteX (o bus nativo standalone) |
| **Adecuación para Pong** | Suficiente (solo polling) | **Óptima**: mínimo tamaño, probado en FPGBC, bus simple, y permite polling o IRQ a elección | Sobredimensionado para Pong (Pong no usa `mul`/`div` ni necesita 4 MiB PSRAM) |

### Decisión Recomendada de CPU y SoC

- **CPU recomendada**: **`femtorv32_quark_un_irq.v`** (de `FPGBC_digital_UN/test/env/min_soc/cores/cpu/`).
  - Mantiene la filosofía **Quark RV32I** del profesor (misma interfaz de memoria y mismo conjunto `rv32i` sin multiplicador), corrige problemas de inicialización/latches en síntesis real Gowin, ya está probada en la `GW2AR-LV18EQ144PC8/I7` a 40 MHz y aporta soporte de interrupciones + contador `cycle` de 64 bits sin penalización relevante de área.
- **SoC recomendado**: **SoC standalone en Verilog (`pong_soc.v`) ejecutando 100 % desde BSRAM interna (16 KiB o 32 KiB)**, sin depender de LiteX ni de cartucho externo ni de PSRAM:
  - La `GW2AR-18C` posee **46 bloques BSRAM (92 KiB útiles)**; el Pong completo + PPU ocupa solo **~18–20 KiB (~10 bloques = 22 % de la BSRAM)**.
  - Arranca autónomamente al energizar/resetear la FPGBC **sin PC ni `litex_term`**.
  - Si más adelante se requiere integrar dentro del SoC LiteX del curso (`FPGBC_unal_target.py`), nuestros módulos Verilog (`ppu_core`, `perip_buttons`, `perip_audio`, `perip_uart`) están escritos de forma modular y son fácilmente encapsulables en LiteX.

---

## 6. Herramientas Necesarias para Síntesis, PnR y Programación de la FPGBC

### 6.1 Flujo Oficial Verificado en `FPGBC_digital_UN`

```
Verilog RTL ─► Yosys (synth_gowin -family gw2a) ─► nextpnr-himbaechel (--device GW2AR-LV18EQ144PC8/I7 --vopt family=GW2A-18C)
                                                              │
                                                              ▼
   openFPGALoader (--cable ft232RL --pins TXD:CTS:RTS:RXD --write-sram) ◄── gowin_pack (-d GW2A-18C) [.fs]
```

*Discrepancia menor documentada en JTAG*: `README.md` (L119) menciona `--pins TXD:CTS:DTR:RXD`, mientras que tanto `soc/FPGBC_unal_platform.py` (L109) como `test/env/min_soc/Makefile` (L58, L64) usan **`TXD:CTS:RTS:RXD`**. Se debe confirmar físicamente el cableado del adaptador FT232RL del usuario antes de cargar bitstream.

### 6.2 Comparación: Instalado en Ubuntu vs Faltante

| Herramienta | Estado en Ubuntu actual | Requerido por FPGBC (`pixi.toml`) | ¿Cuándo se necesita? |
|---|---|---|---|
| `riscv64-unknown-elf-gcc` | Instalado (`14.2.0`) | Compatible (`-march=rv32i_zicsr -mabi=ilp32`) | Ya listo (Etapas 3–9) |
| `iverilog` / `vvp` / `gtkwave` | Instalado (`12.0`) | Compatible (`<=12.0`) | Ya listo (Etapas 3–8) |
| `make`, `git`, `python3` | Instalados | Compatibles | Ya listo |
| `yosys` | Instalado (`0.52`) | `pixi.toml` usa `>=0.71` para emparejar con `nextpnr-0.11.1` / `apycula 0.36` | `0.52` sirve para chequeo RTL; actualizar vía Pixi para PnR |
| **`pixi`** | **No instalado** | Gestor oficial del entorno `FPGBC_digital_UN` | Etapa 9 (síntesis física) |
| **`nextpnr-himbaechel` (Gowin)** | **No instalado** | Compilado contra `apycula 0.36` para `GW2A-18C` | Etapa 9 |
| **`apycula` (`gowin_pack`)** | **No instalado** | `0.36` (wheel `+psram` solo obligatorio si se usa PSRAM) | Etapa 9 |
| **`openFPGALoader`** | **No instalado** | `>=1.1.1` + regla udev `FT232RL` (`0403:6001`) | Etapa 9 |

> **Nota práctica sobre PSRAM y `apycula`:** Como nuestro SoC standalone ejecuta Pong desde **BSRAM interna** (sin PSRAM), incluso una instalación estándar de `yosys + nextpnr-himbaechel-gowin + apycula + openFPGALoader` (o el entorno `pixi` oficial de `FPGBC_digital_UN`, o Gowin EDA) sirve directamente para generar el `.fs` de la `GW2AR-LV18EQ144PC8/I7`.

---

## 7. Limitaciones y Puntos Abiertos Detectados

1. **Parámetros HS del LCD MIPI DSI sin cerrar** (`[PENDIENTE]`): Impiden hoy garantizar imagen en la pantalla física de la FPGBC sin una captura HS o el módulo PHY del equipo de pantalla del curso.
2. **Pines físicos de audio (`TC8002D`) sin mapear** (`[PENDIENTE]`): No figuran en `gowin_ar_lv18e144pc.csv`; el periférico `perip_audio.v` puede implementarse y simularse, quedando su pin en `.cst` pendiente de medición física.
3. **Almacenamiento no volátil del bitstream**: `openFPGALoader --write-sram` carga el bitstream en SRAM volátil de la FPGA (se borra al apagar); grabar en la Flash SPI (`W25Q16JVSIQ`, pines 93–96) requiere precaución porque podría interactuar con el bootloader del MCU `CH32V203C8T6` que gestiona el arranque/menú de la FPGBC. Se recomienda trabajar primero en SRAM (`--write-sram`).
4. **Inconsistencia menor en pines FT232RL (`RTS` vs `DTR`)**: Verificar el cable físico antes de ejecutar `openFPGALoader --detect`.
