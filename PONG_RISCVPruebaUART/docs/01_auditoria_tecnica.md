# Etapa 1 — Auditoría Técnica: Pong RISC-V en Dos FPGA

**Fecha:** 2026-11-30  
**Proyecto:** `PONG_RISCV` (desarrollo independiente en `~/Documentos/PONG_RISCV/`)  
**Estado:** Auditoría completada sobre archivos reales de las fuentes originales (solo lectura; repositorios originales intactos).

---

## 1. Resumen Ejecutivo

Se auditaron exhaustivamente las dos fuentes de referencia y el entorno Ubuntu disponible:

- **Fuente A (`pongv1.9`)**: `/home/danielu/Descargas/pongv1.9/pong mas rec/pongv2/` (y `/home/danielu/Descargas/pongv1.9.zip`).
- **Fuente B (Repositorio del profesor)**: `/home/danielu/Descargas/digital_UN-main profe (1)/digital_UN-main/femtoRV/basic/` (más archivos de referencia de placas en `digital_UN-main/`).

### Hallazgos Críticos Principales

1. **La lógica del videojuego en `pongv1.9` es altamente reutilizable sin reescritura**: `main.c`, `game.c`, `tiles.c`, `link.c` y `sound.c` compilan limpiamente con `riscv64-unknown-elf-gcc 14.2.0` para `-march=rv32i -mabi=ilp32 -Os` con **cero advertencias** y **cero dependencias externas** de `libc` o `libgcc` (no requieren ni `__mulsi3` ni `__divsi3` ni `memcpy`/`memset`). Solo dependen de las 11 funciones de `hal.h`.
2. **La BRAM de referencia de 8 KiB (2048 palabras) es insuficiente**: La compilación real del núcleo del juego (`game.o + tiles.o + link.o + sound.o + main.o`) ocupa **9,082 B** en `.text/.rodata` y **59 B** en `.data/.bss` con `-Os` (**9,141 B** antes de añadir `crt0.S`, el HAL, buffers y la pila). Se requiere ampliar la BRAM a **16 KiB** (4096 palabras) o **32 KiB** (8192 palabras).
3. **No existe periférico de video ni de audio en RTL en ninguna de las dos fuentes**:
   - `VIDEO.md` en `pongv1.9` es únicamente una *propuesta de interfaz de registros* (tilemap + sprites tipo PPU de 160×144), sin RTL implementado.
   - `hal_cartucho.c` y `hal_fpgbc.c` renderizan una pantalla ASCII por UART hacia una terminal de PC (`#`, `o`, `|`, `=`).
   - `hal_tone()` no tiene módulo hardware asociado en ninguna fuente.
4. **Incompatibilidad directa de CPU entre `pongv1.9/cartucho/` y `femtorv32_quark_V2.v`**:
   - El SoC `cartucho/hw/SOC_pong.v` asume una CPU modificada (`femtorv32_quark_un_irq.v`, perteneciente a un repo externo `FPGBC_digital_UN` no presente aquí) con interrupciones y CSRs (`mstatus`, `mtvec`, `mepc`, `mcause`, `mret`).
   - `femtorv32_quark_V2.v` del profesor es **RV32I puro sin interrupciones ni CSRs de trap** (`isSYSTEM` solo expone `cycles`/`rdcycle`).
5. **El UART de referencia (`perip_uart.v` + `uart.v`) carece de FIFO y presenta defectos de diseño**:
   - `uart.v` solo almacena 1 byte en RX y 1 en TX. Sin interrupciones ni FIFO hardware, ráfagas de 13 bytes en modo 1 VS 1 (paquete `LINK_ESTADO`) provocarían pérdida de bytes si la CPU no sondea cada <173 µs.
   - `perip_uart.v` usa asignaciones bloqueantes (`=`) dentro de bloques secuenciales `always @(posedge clk)` y requiere doble escritura por software para generar pulsos en `tx_wr` y `rx_ack`.
   - `SOC.v` del profesor está fijado en `.clk_freq(12000000)` (12 MHz) y `bench_quark.v` usa `tck=40` (25 MHz) y `c_BIT_PERIOD=8320`, inconsistentes con la frecuencia prevista de **40 MHz** y **57600 baudios**.
6. **El protocolo 1 VS 1 maestro-esclavo ya existe, está probado en `pongv1.9` y es directamente aprovechable**: `link.c` + `game.c` implementan negociación aleatoria de rol (`LINK_HOLA`), envío de controles del esclavo (`LINK_BOTONES`, 5 bytes), sincronización completa del estado desde el maestro (`LINK_ESTADO`, 13 bytes, incluyendo sonido), detección de desconexión (2 s / 120 cuadros) y verificación de suma de comprobación (`0x5A | tipo | datos | suma`).
7. **Placas FPGA físicas pendientes de confirmación**: No se asume ningún modelo de placa; los archivos de restricciones existentes (`Tang Nano 20K`, `Tang Primer 25K`, `Colorlight`, `iCEBreaker`, `Efinix`, `GW2AR-LV18EQ144` de FPGBC) se documentan solo como referencia.

---

## 2. Auditoría de Fuente A: `pongv1.9`

### 2.1 Estructura Real Verificada

Ruta inspeccionada: `/home/danielu/Descargas/pongv1.9/pong mas rec/`

| Archivo / Carpeta | Rol real verificado | Dependencia de plataforma |
|---|---|---|
| `pong_cartucho.gb` | Imagen precompilada de 32 KiB (datos útiles hasta byte 11,977 ≈ 11.70 KiB) para cartucho FPGBC | FPGBC / MBC5 |
| `pongv2/main.c` | Bucle principal: `hal_init()`, `game_init()`, `do { game_update(); } while (hal_frame());`, `hal_shutdown()` | Independiente (solo `hal.h`) |
| `pongv2/game.c`, `game.h` | Lógica completa de Pong (916 líneas): menús, IA (3 niveles), 1 VS 1 local, 1 VS 1 por cable/UART, física entera, colisiones, puntuación a 7, pausa, fin de partida, revancha, efectos visuales | Independiente (solo `hal.h` y `<stdint.h>`) |
| `pongv2/tiles.c`, `tiles.h` | 42 tiles de 8×8 px a 2 bpp (672 bytes totales): vacío, bloque sólido, pared, pelota, red, dígitos `0-9`, letras `A-Z`, cursor | Formato planar 2 bpp estilo GB (reutilizable directo en PPU) |
| `pongv2/link.c`, `link.h` | Entramado/desentramado serial (`0x5A \| tipo \| datos \| suma`) sobre `hal_link_send()` / `hal_link_recv()` | Independiente (solo `hal.h`) |
| `pongv2/sound.c`, `sound.h` | Secuenciador de 13 efectos sonoros con prioridades y notas `{hz, frames}` sobre `hal_tone(hz)` | Independiente (solo `hal.h`) |
| `pongv2/hal.h` | Contrato HAL (11 funciones + constantes de pantalla `160x144`, `20x18` tiles, `MAX_TILES=64`, `MAX_SPRITES=16`, 8 botones) | Interfaz portable |
| `pongv2/hal_pc.c`, `link_pc.c/h` | Simulador PC en Windows/MinGW con raylib + UDP | Solo PC |
| `pongv2/hal_fpgbc.c`, `Makefile.fpgbc` | HAL para LiteX (`FPGBC_digital_UN`). Botones vía CSR `game_buttons`, UART vía `libbase/uart.h`, video condicional `#ifdef VIDEO_BASE` (inexistente), audio condicional `#ifdef CSR_GAME_AUDIO_BASE` (inexistente) | LiteX / `FPGBC_digital_UN` (no compilado contra SoC real según nota en archivo) |
| `pongv2/VIDEO.md` | Propuesta de mapa de registros de periférico PPU (1 KB tiles + 1 KB BG map + 64 B OAM + CTRL/STATUS/SCX/SCY) | **Solo especificación, sin RTL** |
| `pongv2/pruebas/` | `hal_test.c` y `link_test.c`: pruebas unitarias/integración en host (un jugador y dos consolas simuladas con pérdida de bytes) | Host C (GCC) |
| `pongv2/cartucho/hal_cartucho.c` | HAL bare-metal XIP desde cartucho: IRQ timer/RX/TX/botones, pantalla ASCII por UART, control por botones o teclado terminal | Específico de `SOC_pong.v` + `femtorv32_quark_un_irq.v` |
| `pongv2/cartucho/crt0.S`, `cartucho.ld`, `aritmetica.c` | Arranque con vector de trampa `mtvec`/`mret`, linker XIP (16 KiB cartucho + 8 KiB RAM en `0x10000`), mul/div software | Requiere CPU con IRQ/CSR |
| `pongv2/cartucho/hw/SOC_pong.v` | SoC mínimo: cartucho 16 KiB + BRAM 8 KiB + `perip_uart_irq` + `perip_botones` + `perip_irq` | Depende de repo externo `FPGBC_digital_UN` (`femtorv32_quark_un_irq.v`, `uart.v`, `bram.v`) |
| `pongv2/cartucho/hw/perip_botones.v` | Sincronizador 2-FF de 8 botones activos en bajo + pulso `cambio`. **Sin antirrebote hardware** | Adaptable (hay que añadir antirrebote) |
| `pongv2/cartucho/hw/perip_irq.v` | Controlador de 4 fuentes de interrupción (timer 60 Hz, UART RX, UART TX, botones) | No usable directamente con `femtorv32_quark_V2.v` (sin IRQ) |
| `pongv2/cartucho/hw/perip_uart_irq.v` | Copia de `perip_uart.v` con `rx_avail_o` y `tx_busy_o` expuestos; conserva asignaciones bloqueantes y falta de FIFO | Reemplazar por UART con FIFO limpio |
| `pongv2/cartucho/hw/cart_flash/*` | Lector de cartucho físico Game Boy (flash externa) | No requerido (nuestro sistema ejecuta sin cartucho externo) |
| `pongv2/cartucho/hw/pong_cartucho.cst/.sdc` | Restricciones de pines para GW2AR-LV18EQ144 (FPGBC) a 40 MHz (`period 25.000 ns`) | Solo referencia (no asumir esta placa) |
| `pongv2/cartucho/hw/tb_pong_cartucho.v` | Testbench del SoC con modelo de flash externa y captura UART | Referencia de metodología de verificación |

### 2.2 Análisis Funcional del Videojuego (12 Puntos de Verificación)

1. **Ciclo principal (`main.c`)**: Inicializa HAL y juego; ejecuta `game_update()` una vez por cuadro sincronizado por `hal_frame()` (objetivo: 60 Hz).
2. **Actualización de estado (`game.c`)**: Máquina de estados de 7 estados: `ST_TITLE`, `ST_SERVE`, `ST_PLAY`, `ST_PAUSE`, `ST_OVER`, `ST_LINK_WAIT`, `ST_LOST`, y 4 roles: `ROL_CPU`, `ROL_LOCAL`, `ROL_MAESTRO`, `ROL_ESCLAVO`.
3. **Representación de posiciones**: Enteros con signo `int16_t` en píxeles dentro de espacio lógico `160 × 144` (`FIELD_TOP = 24`, `FIELD_BOTTOM = 136`, `PADDLE_W = 8`, `PADDLE_H = 32`, `BALL_S = 8`, `P1_X = 8`, `P2_X = 144`). Velocidades `int8_t` (`ball_vx`, `ball_vy`).
4. **Cálculo de rebotes (`paddle_bounce`)**:
   - Aceleración: `s = 2 + (hits >> 2)` (sube +1 px/cuadro cada 4 golpes, acotado por `vel_max_bola`: 3/4/5 según dificultad). Activa parpadeo `ball_blink = 24` y `SND_SPEEDUP`.
   - Ángulo vertical: `off = centro_bola - centro_raqueta`, `ball_vy = off / 8` implementado con corrimiento `>> 3` (sin división). Si `ball_vy == 0`, fuerza `+1` o `-1` con `frame_count & 1` para evitar bucles horizontales infinitos.
5. **Colisiones (`ball_hits`, `update_ball`)**: AABB en enteros contra paredes superior/inferior (`FIELD_TOP` / `FIELD_BOTTOM - BALL_S`) y contra ambas raquetas (solo cuando la bola viaja hacia la raqueta correspondiente). Efecto visual de temblor `SHAKE_FRAMES = 6` (`x ± 1 px`).
6. **Puntuación (`point_for`)**: Gana quien alcance `WIN_SCORE = 7`. Actualiza marcador en mapa de fondo (`SCORE1_TX`, `SCORE2_TX`, fila `SCORE_TY = 1`) y parpadea el marcador del ganador en `ST_OVER`.
7. **Menús (`show_menu_page`, `update_title`)**:
   - `PAG_MODO`: `CONTRA IA` / `1 VS 1` (con bola de demostración rebotando).
   - `PAG_IA`: `FACIL` / `NORMAL` / `DIFICIL`.
   - `PAG_1VS1`: `LOCAL` / `CABLE`.
   - Navegación con `UP`/`DOWN`, confirmación `START`, retroceso `SELECT`.
   - *Nota estética menor*: la línea 323 dibuja `"FPGBC"` en el título; es fácil dejarla o parametrizarla (`"RISCV"` o mantenerla), sin afectar funcionalidad.
8. **Entradas (`hal_buttons`)**: Máscara de 8 bits activa en alto (`BTN_UP`, `BTN_DOWN`, `BTN_LEFT`, `BTN_RIGHT`, `BTN_A`, `BTN_B`, `BTN_START`, `BTN_SELECT`). Detección de flanco de subida en software (`b & ~prev_btn`). En modo 2 FPGA solo se requieren 4 botones mínimos por jugador (`UP`, `DOWN`, `START`, `SELECT`), y opcionalmente `A`/`B` si se desea conservar `1 VS 1 LOCAL` en una sola placa.
9. **Representación gráfica**:
   - Fondo por grilla de tiles `20 × 18` celdas de `8 × 8` píxeles (42 tiles definidos, 2 bpp, 4 colores).
   - 9 sprites activos simultáneos (4 sprites apilados por raqueta + 1 sprite para la pelota, de un máximo de `MAX_SPRITES = 16`), con color `0` transparente.
10. **Comunicación entre jugadores (`link.c` + `game.c`)**:
    - Paquete binario: `0x5A | tipo | datos | suma_8bit`.
    - `LINK_HOLA` (`'H'`, 2 B datos, 5 B total): negociación automática de rol con ID pseudoaleatorio xorshift16 mezclado con botones y `frame_count`; mayor ID = Maestro (J1 izquierda), menor ID = Esclavo (J2 derecha).
    - `LINK_BOTONES` (`'I'`, 2 B datos: `seq, btn`, 5 B total): Esclavo → Maestro cada cuadro.
    - `LINK_ESTADO` (`'S'`, 10 B datos: `state, p1_y, p2_y, ball_x+32, ball_y+32, score1, score2, flags, seq, evento_snd`, 13 B total): Maestro → Esclavo cada cuadro.
    - Timeout de desconexión: `LINK_TIMEOUT = 120` cuadros (2 s) → pantalla `SIN CONEXION`.
    - El maestro es autoridad única de física y estado; ambos jugadores pueden sacar, pausar, pedir revancha o volver al menú.
11. **Funciones del HAL (`hal.h`)**: Exactamente 11 funciones: `hal_init`, `hal_shutdown`, `hal_load_tiles`, `hal_set_bg`, `hal_set_sprite`, `hal_hide_sprite`, `hal_buttons`, `hal_link_send`, `hal_link_recv`, `hal_tone`, `hal_frame`.
12. **Dependencias específicas de Game Boy / FPGBC**:
    - Ninguna en `game.c`, `link.c`, `sound.c`, `main.c` (salvo la cadena `"FPGBC"` en título y la convención de formato de tile 2 bpp en `tiles.c`, que es trivialmente soportable en nuestro controlador de video hardware).
    - Todas las dependencias de Game Boy/FPGBC/PC están estrictamente aisladas en `hal_pc.c`, `hal_fpgbc.c`, `hal_cartucho.c` y `cartucho/hw/cart_flash/`.

### 2.3 Estado Real de Subsistemas en `pongv1.9`

| Subsistema | Interfaz SW existe | RTL implementado en `pongv1.9` | Estado real |
|---|---|---|---|
| **Video** | Sí (`hal.h`, `VIDEO.md`) | **No** | Solo salida ASCII por UART a terminal PC |
| **Audio** | Sí (`sound.c`, `hal_tone`) | **No** | Stub vacío en `hal_cartucho.c`; condicional inexistente en `hal_fpgbc.c` |
| **Botones** | Sí (`hal_buttons`) | Sí (`perip_botones.v`) | Sincronizador 2-FF sin antirrebote hardware |
| **Interrupciones** | Sí (`crt0.S`, `hal_cartucho.c`) | Sí (`perip_irq.v`) | Depende de CPU externa `femtorv32_quark_un_irq.v` (ausente) |
| **UART** | Sí (`hal_link_send/recv`) | Parcial (`perip_uart_irq.v`) | Depende de `uart.v` externo; sin FIFO; asignaciones bloqueantes |
| **Memoria** | Sí (`cartucho.ld`) | Parcial (`SOC_pong.v`) | 16 KiB XIP cartucho externo + 8 KiB BRAM (depende de `bram.v` externo) |
| **Interfaz cartucho** | Sí (`empaquetar_mbc5.py`) | Sí (`cart_flash/*`) | Específico de consola FPGBC física; lento (~240 ciclos/instr) |
| **Comunicación 1 VS 1** | Sí (`link.c`, `game.c`) | Parcial (sobre UART) | Probado en PC (`link_test.c`), no simulado aún entre 2 FPGA en Verilog |

---

## 3. Auditoría de Fuente B: Repositorio del Profesor (`femtoRV/basic/`)

### 3.1 Procesador `FemtoRV32 Quark V2` (`rtl/cores/cpu/femtorv32_quark_V2.v`)

Características verificadas directamente en el RTL:

- **ISA implementada**: RV32I base puro (`LOAD`, `STORE`, `ALUimm`, `ALUreg`, `LUI`, `AUIPC`, `BRANCH`, `JAL`, `JALR`, y `isSYSTEM` únicamente para leer contador `cycles` de 32 bits).
  - **Sin extensión M** (`mul`/`div`/`rem`): requiere compilación con `-march=rv32i -mabi=ilp32`.
  - **Sin extensión C** (instrucciones comprimidas de 16 bits).
  - **Sin soporte de interrupciones ni CSRs de máquina** (`mtvec`, `mstatus`, `mepc`, `mcause`, `mret` NO existen).
- **Ancho de direcciones**: `parameter ADDR_WIDTH = 24` (direcciona hasta 16 MiB: `0x000000`–`0xFFFFFF`), `parameter RESET_ADDR = 32'h00000000`.
- **Señales de bus**:
  - Salidas: `mem_addr[31:0]`, `mem_wdata[31:0]`, `mem_wmask[3:0]`, `mem_rstrb`.
  - Entradas: `mem_rdata[31:0]`, `mem_rbusy`, `mem_wbusy`, `clk`, `reset` (**activo en bajo**: `if (!reset)`).
- **FSM y latencias**:
  - 4 estados one-hot: `FETCH_INSTR` → `WAIT_INSTR` → `EXECUTE` → (`WAIT_ALU_OR_MEM` si `isLoad | isStore | (isALU & funct3IsShift)`).
  - Instrucciones ALU simples/saltos: **3 ciclos** (`FETCH_INSTR` → `WAIT_INSTR` → `EXECUTE`).
  - Loads y Stores en memoria de 1 ciclo (`mem_rbusy=0`, `mem_wbusy=0`): **4 ciclos**.
  - Shifts (`SLL`/`SRL`/`SRA`): shifter iterativo de 1 bit/ciclo (hasta 31 ciclos adicionales; opcionalmente 2 niveles con `` `define NRV_TWOLEVEL_SHIFTER ``).
  - Protocolo de lectura esperado para periféricos/BRAM: en el ciclo de `mem_rstrb = 1` se presenta `mem_addr`; el dato `mem_rdata` se muestrea en el flanco de subida siguiente (`WAIT_INSTR` o `WAIT_ALU_OR_MEM`) cuando `mem_rbusy == 0` → **latencia síncrona de 1 ciclo**.
  - Escritura por byte/halfword/word soportada vía `mem_wmask[3:0]` y replicación automática de bytes en `mem_wdata`.
- **Otras variantes presentes en el repo del profesor** (`rtl/cores/cpu/`): existen también `femtorv32_intermissum.v` (RV32IM + IRQ) y `femtorv32_gracilis.v` (RV32IMC + IRQ), pero la referencia oficial de la especificación (Sección 6.1) es **`femtorv32_quark_V2.v`**. Como se demuestra en la sección de análisis, `Quark V2` es completamente suficiente si el UART incorpora FIFO hardware.

### 3.2 SoC del Profesor (`rtl/SOC.v`) y Periféricos

- **Mapa de memoria (`SOC.v` y `libfemtorv/include/soc_memory_map.h`)**:
  - `0x0000_0000` (`mem_addr[31:16] == 16'h0000`, y default): BRAM (`bram.v`, 2048 palabras = 8 KiB).
  - `0x0040_0000`: UART (`perip_uart.v`: `+0x08` DATA, `+0x10` CTRL/STATUS).
  - `0x0041_0000`–`0x0046_0000`: periféricos matemáticos (`sqrt`, `mult`, `div`, `bin2bcd`, `dpRAM`, `bcd2bin`) — no necesarios para Pong.
  - `0x0047_0000`: reservado para WS2812 (no instanciado en `SOC.v`).
- **Memoria (`rtl/cores/bram/bram.v`)**:
  - `reg [31:0] MEM [0:2047]` (8 KiB), inicializado con `$readmemh("./firmware.hex", MEM)`.
  - Lectura/escritura síncrona de 1 ciclo con `mem_wmask[3:0]`.
  - *Problema detectado*: `wire [29:0] word_addr = mem_addr[31:2];` usa 30 bits para indexar un arreglo de 2048 posiciones; además, en algunas familias (ej. Gowin con Yosys), la escritura parcial en un único arreglo `reg [31:0]` puede sintetizarse con LUTs en lugar de BSRAM si no se separa en 4 bancos de 8 bits o se verifica el patrón de inferencia.
- **UART (`rtl/cores/uart/perip_uart.v` y `uart.v`)**:
  - `SOC.v` instancia `.clk_freq(12000000)` y `.baud(57600)` (configuración de iCEBreaker a 12 MHz — **NO copiar**).
  - `uart.v`: sobremuestreo 16× con `divisor = freq_hz / baud / 16`. A 40 MHz / 57600 baud: `40000000 / 57600 / 16 = 43` (velocidad real `58139.5 baud`, error `+0.94%`, dentro del límite UART ±2.5%, y 0% de error relativo entre dos FPGA iguales a 40 MHz).
  - Sin FIFO RX ni TX (1 byte único).
  - `perip_uart.v` emplea asignaciones bloqueantes (`=`) en bloques `always @(posedge clk)` (riesgo de condiciones de carrera en simulación).
  - `SOC.v` incluye un bloque `` `ifdef BENCH `` que imprime directamente a consola en cada escritura a `cs[5]`, útil en depuración pero que debe evitarse o condicionarse explícitamente en simulaciones con datos binarios del protocolo 1 VS 1.
- **Banco de pruebas (`rtl/bench_quark.v`)**:
  - `tck = 40` (25 MHz) y `c_BIT_PERIOD = 8320` (~120192 baud con `#1000` adicional en el start bit). **No corresponde a 40 MHz / 57600 baud** (período de reloj = 25 ns; período de bit = 17,361.1 ns).
- **Toolchain y generación de firmware (`firmware/c/` y `firmware/firmware_words_src/`)**:
  - Usa `riscv64-unknown-elf-gcc` con `-march=rv32i -mabi=ilp32`.
  - `firmware_words` (binario precompilado y fuente C++ disponibles) convierte `.elf` a `.hex` por palabras de 32 bits para `$readmemh()`. Nota: también podemos escribir un conversor Python propio de ~25 líneas (basado en `objcopy -O binary`) o compilar `firmware_words` dentro de `PONG_RISCV/scripts/` para máxima portabilidad y control de tamaño de RAM.
  - `firmware/c/linker.ld` del profesor declara `LENGTH = 0x40000` (256 KiB) aunque la BRAM real es de 8 KiB (`0x2000`), por lo que el enlazador del profesor no detecta desbordamientos reales de BRAM (solo `firmware_words -ram 8192` los atrapa después). Nuestro linker script sí fijará el tamaño exacto de BRAM y validará margen mínimo de pila con `ASSERT`.

---

## 4. Medición Empírica de Tamaño del Firmware y Capacidad de Memoria

Se compilaron en modo solo-lectura los fuentes reales de `pongv1.9` (`main.c`, `game.c`, `tiles.c`, `link.c`, `sound.c`) con el compilador instalado (`riscv64-unknown-elf-gcc 14.2.0`), generando objetos temporales en `~/Documentos/PONG_RISCV/build/audit_size/` (posteriormente limpiados):

```
riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -Os -std=c99 -Wall -Wextra \
  -ffreestanding -fno-builtin -ffunction-sections -fdata-sections -DUSE_SOUND
```

| Módulo | `.text` + `.rodata` (B) | `.data` (B) | `.bss` (B) | Total (B) |
|---|---:|---:|---:|---:|
| `game.o` | 7,230 | 2 | 36 | 7,268 |
| `tiles.o` | 672 | 0 | 0 | 672 |
| `link.o` | 584 | 0 | 15 | 599 |
| `sound.o` | 528 | 0 | 6 | 534 |
| `main.o` | 68 | 0 | 0 | 68 |
| **TOTAL núcleo Pong (`-Os`)** | **9,082** | **2** | **57** | **9,141** |
| *Referencia con `-O2`* | *13,764* | *2* | *57* | *13,823* |

### Verificación de Símbolos Sin Definir (`riscv64-unknown-elf-nm -u`)

Los únicos símbolos externos requeridos por el núcleo compilado son:
`hal_init`, `hal_shutdown`, `hal_load_tiles`, `hal_set_bg`, `hal_set_sprite`, `hal_hide_sprite`, `hal_buttons`, `hal_link_send`, `hal_link_recv`, `hal_tone`, `hal_frame`.  
**No requiere ninguna rutina de `libgcc` ni de `libc`** (ni multiplicación, ni división, ni `memcpy`/`memset`).

### Conclusión sobre Memoria

- La BRAM de referencia de **8 KiB (8,192 B)** **NO es suficiente** ni siquiera para el código del juego solo (`9,141 B > 8,192 B`).
- Sumando `crt0.S` (~100 B), nuestro `hal_soc.c` (~1,000–1,500 B), un mínimo buffer/variables (~256 B) y pila de seguridad (2 KiB), el requerimiento total estimado es de **~12.5 KiB**.
- **Solución recomendada**: Ampliar la BRAM interna del SoC a **16 KiB** (4096 palabras de 32 bits, `0x0000_0000–0x0000_3FFF`) — o **32 KiB** (8192 palabras, `0x0000_0000–0x0000_7FFF`) si la FPGA dispone de suficiente BSRAM (32 KiB = 16 bloques BSRAM de 18 Kbit en Gowin GW2A/GW5A, que cuentan con 46–56 bloques; 16 KiB = solo 8 bloques BSRAM). Con **16 KiB** queda ~3.5–4 KiB libres para pila y crecimiento futuro, y el módulo `bram.v` será parametrizable (`MEM_WORDS = 4096` por defecto).

---

## 5. Análisis Comparativo: Reutilizable vs Adaptable vs Faltante

| Categoría | Componentes | Acción planificada |
|---|---|---|
| **Reutilizable directo (copia a `PONG_RISCV`)** | `main.c`, `game.c`, `game.h`, `tiles.c`, `tiles.h`, `link.c`, `link.h`, `sound.c`, `sound.h` | Copiar íntegros a `firmware/common/`. Compilar con `-march=rv32i -mabi=ilp32 -Os -DUSE_SOUND`. |
| **Reutilizable directo (RTL CPU)** | `femtorv32_quark_V2.v` | Copiar íntegro a `rtl/cpu/femtorv32_quark_V2.v` (sin alterar original). |
| **Requiere adaptación** | `bram.v` | Reescribir limpio y parametrizable (`MEM_WORDS = 4096`, 16 KiB) usando 4 bancos de 8 bits o patrón inferible como BSRAM real en Yosys. |
| **Requiere adaptación** | `perip_uart.v` + `uart.v` | Rediseñar wrapper con **FIFO RX (64 B)** y **FIFO TX (32 B)**, asignaciones no bloqueantes (`<=`), cálculo preciso para **40 MHz / 57600 baud**, y registros limpios de lectura/escritura en 1 sola operación. |
| **Requiere adaptación** | `perip_botones.v` | Añadir **antirrebote hardware parametrizable** (~10 ms a 40 MHz, reducible en simulación) y polaridad configurable (activo en bajo/alto). |
| **Requiere adaptación** | `crt0.S`, `linker.ld`, `hal_soc.c` | Arranque RV32I bare-metal sin CSRs de IRQ (inicializa `sp`, limpia `.bss`, llama `main`), linker exacto para BRAM 16 KiB, y HAL limpio sobre los nuevos periféricos MMIO. |
| **Periféricos faltantes (diseño nuevo)** | **Controlador de video (PPU + generador de sincronización)** | Implementar PPU compatible con `VIDEO.md` (`TILE_RAM` 1 KiB + `BG_MAP` 1 KiB + `OAM` 16 sprites + `CTRL`/`STATUS` VBlank) con salida de video hardware **800×600 @ 60 Hz a 40 MHz** (escalado entero exacto 4×4 de 160×144 → 640×576 centrado, `HSYNC`/`VSYNC`/`DE`/`RGB`), sin PLL requerido. |
| **Periféricos faltantes (diseño nuevo)** | **Periférico de audio (onda cuadrada / PWM)** | Implementar registro `AUDIO_DIV` (32 bits): divisor de reloj que conmuta salida `audio_out` a `CLK_HZ / (2 * div)` (`div=0` → silencio). ~50 LUTs; soporta los 13 efectos de `sound.c`. |
| **No se adopta** | `cart_flash/*`, `perip_irq.v`, `hal_pc.c`, `hal_fpgbc.c`, periféricos matemáticos (`mult`, `div`, `sqrt`, `bin2bcd`, `bcd2bin`) | Eliminan dependencias de cartucho físico, LiteX, PC y lógica innecesaria. |

---

## 6. Estado de Herramientas en Ubuntu y Placas FPGA

### 6.1 Herramientas Verificadas

| Herramienta | Estado | Versión / Ruta |
|---|---|---|
| `riscv64-unknown-elf-gcc` | Disponible | `14.2.0` (`/usr/bin/riscv64-unknown-elf-gcc`) |
| `riscv64-unknown-elf-objcopy` / `objdump` / `size` / `nm` | Disponible | `/usr/bin/riscv64-unknown-elf-*` |
| `make` | Disponible | `/usr/bin/make` |
| `git` | Disponible | `/usr/bin/git` |
| `iverilog` / `vvp` | Disponible | Icarus Verilog `12.0` (`/usr/bin/iverilog`) |
| `gtkwave` | Disponible | `/usr/bin/gtkwave` |
| `yosys` | Disponible | `0.52` (`/usr/bin/yosys`) |
| `python3` | Disponible | `3.14.4` (`/usr/bin/python3`) |
| `yosys-config` | **No disponible** | No requerida para simulación RTL ni síntesis estándar |
| `nextpnr-*` / `openFPGALoader` / `gowin_pack` / `gw_sh` | **No instalados actualmente** | Solo requeridos en **Etapa 9** tras confirmar el modelo exacto de las FPGA |

### 6.2 Referencias de Placas Encontradas (Solo Informativas)

En el repositorio del profesor y `pongv1.9` existen archivos de restricciones para múltiples placas:
- **Gowin**: `sipeed_tang_nano_20k.cst` (GW2AR-18, clk 27 MHz), `sipeed_tang_primer_25k.cst` (GW5A-25A, clk 50 MHz), `gw2ar_eq144.cst` / `pong_cartucho.cst` (FPGBC GW2AR-18EQ144, clk 40 MHz).
- **Lattice ECP5 / iCE40**: `SOC.lpf`, `SOC_i5.lpf`, `SOC_i9.lpf`, `SOC_sugar.lpf`, `SOC.pcf`.
- **Efinix Trion**: `SOC.xml`, `SOC.sdc`.

**Información pendiente del usuario para Etapa 9 (y validación del backend físico de video):**
1. Modelo exacto de las **dos placas FPGA** (ej. foto o referencia exacta del chip/tarjeta).
2. Frecuencia real del oscilador de la placa (para confirmar si ya es 40 MHz o requerirá PLL).
3. **Interfaz física de salida de video** disponible en las placas (VGA por escalera resistiva/PMOD, HDMI/DVI, pantalla LCD RGB/SPI, panel LED HUB75, etc.).
4. Tipo de **controles físicos** a conectar (botones en placa, pulsadores externos, joystick/control NES, polaridad activo en bajo/alto).
5. Si existe buzzer/parlante o pin de salida para **audio PWM**.

---

## 7. Riesgos Técnicos Identificados y Mitigaciones

| Riesgo | Impacto | Mitigación diseñada |
|---|---|---|
| **Desbordamiento de BRAM** si se mantiene 8 KiB | Alto (el firmware no cabe) | Usar BRAM parametrizable de **16 KiB** (4096 palabras) con verificación de ocupación en linker (`ASSERT`) y script de conversión `.hex`. |
| **Pérdida de bytes UART en 1 VS 1** sin interrupciones en Quark V2 | Alto (desincronización o `SIN CONEXION`) | Incorporar **FIFO RX de 64 bytes** y **FIFO TX de 32 bytes** en hardware dentro de `perip_uart.v`. A 57600 baud, un paquete `LINK_ESTADO` (13 B) dura 2.26 ms; el FIFO absorbe hasta 4 paquetes completos sin intervención de la CPU. |
| **Inferencia de BRAM como LUTs** en síntesis | Medio (consumo excesivo de LUTs) | Escribir `bram.v` y memorias de video (`TILE_RAM`, `BG_MAP`) siguiendo plantillas síncronas limpias (4 bancos de 8 bits para BRAM; doble puerto simple `1R1W` para PPU) y validar con `yosys`. |
| **División por software en `hal_tone(hz)`** | Bajo (RV32I no tiene `div`) | Usar tabla precalculada de divisores o un algoritmo ligero de división entera solo cuando cambia la nota (ocurre <15 veces por segundo, nunca en camino crítico), o incluir pequeña función `udiv32` de ~60 bytes. |
| **Error de baudrate a 40 MHz / 57600 baud** | Bajo | Con sobremuestreo 16× (`divisor = 43`): `58139.5 baud` (+0.94%). Opcionalmente usar contador directo por bit (`694` ciclos → `57636.9 baud`, error **+0.064%**), compatible tanto entre las dos FPGA como con adaptadores USB-UART estándar de PC. |
| **Desconocimiento del backend físico de video** | Medio (afecta Etapa 9) | Desacoplar el núcleo PPU (`160×144` → píxel + `HSYNC`/`VSYNC`/`DE`/`RGB`) de la capa física de pines/codificador; así todo el SoC y el video se verifican en simulación de forma 100% independiente de la placa. |
| **Diferencia de reloj entre las dos FPGA** | Medio (deriva de cuadros 60 Hz) | El protocolo `link.c` ya está diseñado para relojes ligeramente distintos (probado en `link_test.c`): el esclavo envía botones en cada cuadro propio y el maestro dicta el estado autoritativo de forma idempotente. |

---

## 8. Verificación de Integridad de Fuentes Originales

- No se modificó, renombró ni eliminó ningún archivo en `/home/danielu/Descargas/digital_UN-main profe (1)/` ni en `/home/danielu/Descargas/pongv1.9/`.
- No se ejecutó `make clean` ni comandos Git en las carpetas originales.
- Todo el proyecto nuevo y su repositorio Git viven exclusivamente en `~/Documentos/PONG_RISCV/`.
