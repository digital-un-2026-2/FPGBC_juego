# Etapa 2 — Diseño de Arquitectura del Sistema: Pong RISC-V en Dos Placas FPGBC

**Fecha:** 2026-11-30 (Revisión 2 — Actualizada tras Auditoría de Hardware FPGBC)  
**Proyecto:** `PONG_RISCV`  
**Hardware objetivo confirmado:** Dos consolas **Funnyplaying FPGBC** (`Gowin GW2AR-LV18EQ144PC8/I7`, familia Arora II, encapsulado `eLQFP144P`)  
**Reloj de sistema:** `40.000 MHz` (`Pin 11`, `T_clk = 25.0 ns`)  
**Comunicación entre FPGA:** UART `57600 baudios` (8N1) sobre puerto **GB Link** (`TXD=Pin 27`, `RXD=Pin 28`, `link_oe=Pin 29=0`, `GND`)  
**Referencia de hardware detallada:** Ver [03_auditoria_hardware_fpgbc.md](./03_auditoria_hardware_fpgbc.md).

---

## 0. Cambios respecto a la Revisión 1 (Impacto de la Fuente C — FPGBC)

| Aspecto | Revisión 1 (genérica) | Revisión 2 (adaptada a FPGBC real) | Motivo técnico verificado |
|---|---|---|---|
| **Placa FPGA** | `[PENDIENTE]` | **Funnyplaying FPGBC (`GW2AR-LV18EQ144PC8/I7`)** | Confirmado por Fuente C (`FPGBC_digital_UN`). |
| **Procesador** | `femtorv32_quark_V2.v` (sin IRQ) | **`femtorv32_quark_un_irq.v`** (de `FPGBC_digital_UN/test/env/min_soc`) | Misma ISA `RV32I` + bus nativo 1 ciclo que `Quark V2`, pero con reset síncrono limpio (sin `initial`/latches), ya validado en `GW2AR-18C` a 40 MHz y con `interrupt_request` disponible. |
| **Memoria principal** | BRAM 16 KiB | **BRAM interna 32 KiB (`MEM_WORDS=8192`)** usando BSRAM de la `GW2AR-18C` (16 de 46 bloques) | Decisión aprobada: amplio margen para firmware, datos, buffers y pila sin PSRAM ni cartucho físico; arranque autónomo sin PC ni LiteX. |
| **Salida de video** | VGA 800×600 @ 60 Hz fija | **Arquitectura en 2 capas desacopladas**: (1) **`ppu_core.v`** (`VIDEO.md`, `160×144` → píxel streaming RGB + VBlank) + (2) **PHY Backend intercambiable**: **MIPI DSI 2-lane TX** (target FPGBC, `[PENDIENTE parámetros HS]`) o **Raster Sim / VGA** (para simulación y pruebas de laboratorio) | La FPGBC **NO tiene puerto VGA ni HDMI**; su pantalla física es un LCD IPS por **MIPI DSI 2 lanes** cuyos paquetes HS aún no están completamente cerrados en ingeniería inversa. |
| **Controles** | 8 botones genéricos | **Los 8 botones físicos de la FPGBC** (`51, 50, 97, 98, 99, 100, 101, 102`, activos en bajo con `PULL_MODE=UP`) + Reset en `Pin 120` | Mapeo real verificado en `FPGBC_unal_platform.py` y `gowin_ar_lv18e144pc.csv`. |
| **UART / Enlace** | UART genérica | **UART 40 MHz / 57600 8N1 con FIFO RX 64 B / TX 32 B** sobre **GB Link (`TX=27, RX=28`)** con **`link_oe (Pin 29) = 0`** | Evita contención en `SC` (Pin 30 / `TT5`) al conectar dos FPGBC mediante cable GB Link cruzado; niveles 3.3 V compatibles entre dos FPGBC. |
| **Audio** | PWM en pin genérico | **`perip_audio.v`** (onda cuadrada 1 canal) diseñado y simulable; **pin físico del amplificador `TC8002D` `[PENDIENTE]`** | El amplificador `TC8002D` está verificado en placa, pero su pin de la FPGA aún no figura en el CSV de 108/144 pines. |

---

## 1. Visión General y Decisiones Arquitectónicas

El sistema consta de **dos placas Funnyplaying FPGBC idénticas**, cada una ejecutando un SoC standalone ligero (`pong_soc`) desde la BSRAM interna de su `GW2AR-LV18EQ144PC8/I7`, sin depender de PC, cartucho externo ni LiteX para jugar.

### ¿Por qué SoC Standalone en BSRAM y no LiteX + PSRAM?

1. **Autonomía total sin PC**: Al cargar el bitstream en la FPGA, el firmware del Pong ya reside en la BSRAM inicializada y arranca en <1 ms (sin `litex_term` ni BIOS serial).
2. **Recursos sobrados en la `GW2AR-18C`**: La FPGA cuenta con **46 bloques BSRAM de 18 Kbit (~92 KiB útiles)**. El Pong completo + pila (16 KiB = 8 bloques) + memoria PPU (2.1 KiB = 2 bloques) consumen solo **~10 de 46 bloques (22 %)**.
3. **Menor complejidad y cero dependencias de HyperRAM**: Evita el controlador `GowinHyperRAM`, su PLL 2×/4× y la dependencia obligatoria de los pines SiP internos de PSRAM.
4. **Portabilidad hacia LiteX si el curso lo exige**: Todos los periféricos (`ppu_core`, `perip_uart`, `perip_buttons`, `perip_audio`) se diseñan como módulos Verilog independientes con interfaz síncrona limpia, fácilmente encapsulables en Wishbone/LiteX si fuese necesario.

---

## 2. Diagrama de Bloques del Sistema

### 2.1 Sistema Completo (Dos Placas Funnyplaying FPGBC)

```
+-------------------------------------------+       Cable GB Link cruzado       +-------------------------------------------+
|         FPGBC #1 (GW2AR-LV18EQ144)        |       (3.3 V entre FPGBCs)        |         FPGBC #2 (GW2AR-LV18EQ144)        |
|                                           |                                   |                                           |
|  Botones (50,51,97..102) -> +-----------+ |  Pin 27 (c3) ------> Pin 28 (c2)  | +-----------+ <- Botones (50,51,97..102)  |
|  Reset Vol.Push (120)   ->  | pong_soc  |-+---------------------------------->| | pong_soc  | <- Reset Vol.Push (120)     |
|  Cristal 40 MHz (11)    ->  | FemtoRV32 |<+-----------------------------------+-| FemtoRV32 | <- Cristal 40 MHz (11)      |
|                             | Quark UN  | |  Pin 28 (c2) <------ Pin 27 (c3)  | | Quark UN  |                             |
|  LCD MIPI 2L (112..128) <-- |  40 MHz   | |  GND (c6)    <-----> GND (c6)     | |  40 MHz   | --> LCD MIPI 2L (112..128)  |
|  Backlight (46, 47)     <-- |           | |  (Pin 1 VCC NO conectar;          | |           | --> Backlight (46, 47)      |
|  Audio TC8002D ([PEND]) <-- +-----------+ |   Pin 29 link_oe = 0 -> SC hi-Z)  | +-----------+ --> Audio TC8002D ([PEND])  |
+-------------------------------------------+                                   +-------------------------------------------+
         (Rol negociado: Maestro J1)                                                      (Rol negociado: Esclavo J2)
```

### 2.2 Arquitectura Interna de `pong_soc`

```
                           clk (40 MHz, Pin 11), resetn (Pin 120)
                                             |
                                             v
                         +---------------------------------------+
                         |     FemtoRV32 (quark_un_irq.v)        |
                         | RV32I + Zicsr + MRET | ADDR_WIDTH=24  |
                         | interrupt_request (0 en modo polling) |
                         +-------------------+-------------------+
                                             |
                 mem_addr[31:0], mem_wdata[31:0], mem_wmask[3:0],
                 mem_rstrb, mem_rdata[31:0] (latencia 1 ciclo)
                                             |
                 +---------------------------+---------------------------+
                 |               Decodificador de Bus + MUX              |
                 +----+--------+--------+--------+--------+--------------+
                      |        |        |        |        |
                      v        v        v        v        v
                 +--------+ +------+ +------+ +------+ +-----------------+
                 |  BRAM  | | UART | | BTNS | |AUDIO | |    PPU CORE     |
                 | 16 KiB | | FIFO | |Debnc | | Tone | |  (VIDEO.md)     |
                 |4x8-bit | |64/32B| | 8-ch | | PWM  | | 160x144 -> RGB  |
                 +--------+ +--+---+ +--+---+ +--+---+ +--------+--------+
                               |        |        |              |
                          TX=27,RX=28  btn_n   audio_o   [Interfaz Video Interna]
                          link_oe=0   [7:0]   [PEND]            |
                                                    +-----------+-----------+
                                                    |                       |
                                                    v                       v
                                          +-------------------+   +-------------------+
                                          | Backend SIM / RGB |   | Backend MIPI DSI  |
                                          | (60 Hz + .ppm TB) |   | 2-lane FPGBC      |
                                          +-------------------+   | [PENDIENTE HS]    |
                                                                  +-------------------+
```

---

## 3. Mapa de Memoria del SoC

Decodificación limpia sobre `mem_addr[31:16]`. Accesos fuera de rango leen `32'h0000_0000` y no escriben en BRAM.

| Rango de direcciones | Tamaño asignado | Tamaño usado | Periférico / Memoria | Acceso |
|---|---:|---:|---|---|
| `0x0000_0000` – `0x0000_7FFF` | 32 KiB | 32 KiB (`MEM_WORDS=8192`) | **BRAM** (`.text`/`.rodata` + `.data`/`.bss` + pila; 16 de 46 bloques BSRAM) | R/W (byte/half/word) |
| `0x0000_8000` – `0x0000_FFFF` | 32 KiB | Reservado | Expansión opcional de BRAM (hasta 64 KiB) | — |
| `0x0040_0000` – `0x0040_FFFF` | 64 KiB | 12 B | **UART GB Link** (`57600 8N1`, FIFO RX 64 B / TX 32 B) | R/W (word) |
| `0x0041_0000` – `0x0041_FFFF` | 64 KiB | 8 B | **Botones FPGBC** (8 canales, sincronizador + antirrebote HW) | R (word) |
| `0x0042_0000` – `0x0042_FFFF` | 64 KiB | 4 B | **Audio** (generador de onda cuadrada / divisor 32 bits) | R/W (word) |
| `0x0043_0000` – `0x0043_FFFF` | 64 KiB | 16 B | **Sistema / Diagnóstico / Backlight** (control backlight, contador ciclos) | R/W (word) |
| `0x0050_0000` – `0x0050_FFFF` | 64 KiB | 3,088 B | **Controlador de Video PPU** (mapa `VIDEO.md` exacto) | R/W (byte/word) |

---

## 4. Especificación de Periféricos

### 4.1 Memoria Principal (`rtl/memory/bram.v`)
- 4 bancos de 8 bits × `MEM_WORDS` (por defecto `8192` → **32 KiB**, ocupando 16 de 46 bloques BSRAM de 18 Kbit) para inferencia nativa de BSRAM en Yosys (`synth_gowin -family gw2a`).
- Inicialización por `$readmemh` desde 4 archivos de banco (`firmware_b0.hex` .. `firmware_b3.hex`) generados por `scripts/bin2hex.py`, validada en Yosys Gowin + Icarus Verilog.

### 4.2 UART GB Link con FIFOs (`rtl/uart/perip_uart.v` + `rtl/uart/uart_core.v`)
- `CLK_HZ = 40_000_000`, `BAUD = 57_600` → `CLKS_PER_BIT = 694` (`57,636.9 baud`, error **+0.064 %**).
- **FIFO RX de 64 B** + **FIFO TX de 32 B**: permite operación 100 % sin pérdidas en 1 VS 1 mediante polling, sin requerir interrupciones (aunque expone señales `rx_avail_o`/`tx_empty_o` por si se activan IRQ en el futuro).
- Salida fija `link_oe = 1'b0` en top-level FPGBC para deshabilitar `TT5` (`TXS0101`) y evitar contención en `SC` (Pin 30) al unir dos consolas con cable GB Link.
- Registros en `0x0040_0000`: `+0x00 UART_DATA` (W: encola TX; R: desencola RX `{23'b0, valid, byte}`), `+0x04 UART_STATUS` (`RX_AVAIL`, `TX_FULL`, `TX_BUSY`, `RX_OVF`, `RX_ERR`, conteos), `+0x08 UART_CTRL` (`CLEAR_RX`, `CLEAR_ERR`).

### 4.3 Controles FPGBC con Antirrebote (`rtl/peripherals/perip_buttons.v`)
- Mapeado directo a los 8 pulsadores físicos de la FPGBC (`ACTIVE_LOW = 1`, `PULL_MODE=UP`):
  - `bit 0 = UP (101)`, `bit 1 = DOWN (100)`, `bit 2 = LEFT (102)`, `bit 3 = RIGHT (99)`, `bit 4 = A (51)`, `bit 5 = B (50)`, `bit 6 = START (97)`, `bit 7 = SELECT (98)`.
- Coincide bit a bit con las máscaras `BTN_*` de `hal.h` (cero reordenamiento en C).
- Sincronizador 2-FF + filtro antirrebote por contador estable (`DEBOUNCE_CYCLES = 400_000` = `10 ms` a 40 MHz; parametrizable a `16` en simulación).
- Registros en `0x0041_0000`: `+0x00 BTN_STATE` (filtrado), `+0x04 BTN_RAW` (sin antirrebote).

### 4.4 Audio (`rtl/audio/perip_audio.v`)
- Registro `0x0042_0000` (`AUDIO_DIV`, R/W): divisor de semiperíodo de 32 bits; `0` = silencio; `f_out = 40_000_000 / (2 * AUDIO_DIV)`.
- Soporta los 13 efectos de `sound.c` vía `hal_tone(hz)`.
- **Pin físico en FPGBC**: `[PENDIENTE]` mapear el pin conectado al amplificador `TC8002D` en la PCB antes de Etapa 9.

### 4.5 Sistema / Backlight (`rtl/peripherals/perip_sys.v`)
- `+0x00 SYS_CTRL`: bit 0 = `bl_en` (Pin 46, encendido de backlight), bits `[7:1]` = diagnóstico/estado.
- `+0x04 SYS_BL_PWM`: duty cycle de 8 bits para `bl_pwm` (Pin 47, brillo de backlight).
- `+0x08 SYS_CYCLES`: contador libre de 32 bits a 40 MHz.

### 4.6 Video en 2 Capas: PPU Core + Backend Intercambiable (`rtl/video/`)

#### Capa 1: `ppu_core.v` (Independiente de la pantalla física)
- Implementa íntegramente el mapa de `VIDEO.md` en `0x0050_0000`:
  - `+0x0000` `TILE_RAM` (1024 B: 64 tiles × 16 B, formato 2 bpp planar).
  - `+0x0400` `BG_MAP` (1024 B: 32 × 32 celdas, visibles 20 × 18).
  - `+0x0800` `OAM` (64 B: 16 sprites × 32 bits `{ATTR, TILE, X+8, Y+16}`).
  - `+0x0C00` `VID_CTRL` (`BG_ON`, `SPR_ON`), `+0x0C04` `VID_STATUS` (`IN_VBLANK`, `VBLANK_FLAG` W1C), `+0x0C08` `VID_SCX`, `+0x0C0C` `VID_SCY`.
- Expone una interfaz interna de barrido síncrona (`req_x[7:0]`, `req_y[7:0]` → `pixel_color[1:0]` → `pixel_rgb[23:0]` mediante paleta de 4 colores + pulso `frame_vblank_i` proveniente del backend de temporización).
- Memoria total: **2,112 bytes** (2 bloques BSRAM + 16 registros OAM).

#### Capa 2: Adaptadores de Salida (Backends)
1. **Backend de Simulación / Raster Estándar (`video_raster_backend.v`)** — *Listo para Etapas 5–8*:
   - Genera temporización de cuadro de 60 Hz a 40 MHz (con modo rápido parametrizable para simulación), consulta `ppu_core` con escalado entero `4×4` (`160×144` → `640×576`), genera `vblank` exacto para `VID_STATUS`, y expone `hsync`, `vsync`, `de`, `rgb[23:0]` para capturar imágenes `.ppm` reales en los bancos de pruebas.
2. **Backend MIPI DSI 2-Lane FPGBC (`video_mipi_dsi_backend.v`)** — *`[PENDIENTE cierre de parámetros HS]`*:
   - Conectará `ppu_core` (con escalado entero `4×4` → `640×576` centrado en el panel `720×720` o `640×640`) hacia los pines MIPI físicos (`112..117` HS `TLVDS_TBUF`/`OSER8` + `122..128` LP CMOS), incorporando:
     - Secuenciador de inicialización LP con los **18 paquetes ya validados** de `mipi_controlador_trama.md`.
     - Generadores hardware de **ECC (6 bits)** y **CRC16 (`0x8408`)** ya especificados.
     - Empaquetador HS de 2 lanes + PLL Gowin (`rPLL`) — **pendiente únicamente de confirmar los parámetros HS del panel** (resolución activa exacta, bitrate DDR/PLL, orden de paquetes de sincronismo y tensión `VCCIO0`).

---

## 5. Interfaz Firmware ↔ Hardware (`hal_soc.c`) y Protocolo 1 VS 1

Se conserva sin modificaciones la interfaz `hal.h`, la lógica completa de `game.c`, `tiles.c`, `link.c`, `sound.c` y `main.c` (ver detalles completos en la tabla HAL↔MMIO y diagrama de secuencia de `link.c`: trama `0x5A | tipo | datos | suma`, negociación aleatoria `LINK_HOLA`, `LINK_BOTONES` 5 B a 60 Hz, `LINK_ESTADO` 13 B a 60 Hz, autoridad única del Maestro y timeout `SIN CONEXION` a 120 cuadros / 2 s).

---

## 6. Resumen de Pendientes para Síntesis Física en FPGBC (Etapa 9)

1. **`[PENDIENTE]` Parámetros HS del LCD MIPI DSI** (o disponibilidad del módulo controlador de video del equipo de pantalla del curso).
2. **`[PENDIENTE]` Pin físico del amplificador de audio `TC8002D`** en la GW2AR-LV18EQ144.
3. **`[PENDIENTE]` Instalación del entorno de síntesis Gowin en Ubuntu** (`pixi` + `yosys >= 0.71` + `nextpnr-himbaechel` para `GW2A-18C` + `apycula` + `openFPGALoader`, o alternativamente Gowin EDA Education).
4. **`[PENDIENTE]` Verificación física del cable FT232RL** (`RTS` vs `DTR` en `openFPGALoader --detect`) y prueba eléctrica de continuidad en el cable GB Link entre las dos consolas.
