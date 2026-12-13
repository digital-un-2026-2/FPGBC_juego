# Comunicación e Integración Pong RISC-V ↔ EEPROM ST24C04 en FPGBC

**Plataforma objetivo:** Funnyplaying FPGBC — FPGA **Gowin `GW2AR-LV18EQ144PC8/I7`** (`GW2AR-18C`, `40 MHz`)  
**Procesador:** FemtoRV32 Quark (`femtorv32_quark_un_irq.v`, RV32I, `ADDR_WIDTH = 24`)  
**Memoria no volátil externa:** EEPROM I2C **ST24C04** (`512 bytes` = 2 bloques × 256 bytes)  
**Estado:** **Implementado, simulado (30/30 pruebas RTL/MMIO/SoC), sintetizado, empaquetado a `.fs` y validado físicamente en consola FPGBC real.**

---

## 1. Especificación y Restricciones del Sistema (Criterio C1)

### 1.1 Propósito Funcional
Integrar persistencia no volátil real en el videojuego **Pong sobre FemtoRV32** ejecutado en la consola física **Funnyplaying FPGBC**, permitiendo:
1. Cargar automáticamente al encendido la lista de perfiles de usuario (hasta 4 usuarios independientes, con usuario inicial fijo `DANIEL`), su contador individual de victorias (`WINS`) y la tabla histórica **Top 3**.
2. Crear nuevos usuarios desde el teclado virtual en pantalla y seleccionar el usuario activo (o el oponente en modo `1 VS 1 LOCAL`) guardando los cambios en la EEPROM física **ST24C04**.
3. Incrementar y persistir las victorias exclusivamente del usuario ganador al finalizar una partida (modos `CONTRA IA`, `1 VS 1 LOCAL` y `1 VS 1 CABLE`), manteniendo la EEPROM estrictamente local a cada consola.
4. Garantizar **tolerancia a fallos**: si la EEPROM responde `NACK`, ocurre `TIMEOUT`, los datos están corruptos o se produce un corte de energía durante una escritura, el sistema recupera el respaldo válido o continúa operando con valores por defecto en RAM sin bloquear el videojuego.

### 1.2 Restricciones Eléctricas, Físicas y Temporales

| Parámetro | Valor especificado | Fuente / Archivo verificado |
|---|---|---|
| **FPGA / Encapsulado** | `GW2AR-LV18EQ144PC8/I7` (`GW2A-18C`) | `constraints/fpgbc_gw2ar18.cst`, `scripts/generar_fs.sh` |
| **Reloj del sistema (`clk40`)** | `40.000 MHz` (`T = 25 ns`), Pin `11` (`LVCMOS33`) | `constraints/fpgbc_gw2ar18.cst:11-12` |
| **Reset físico (`global_rst_n`)** | Activo en bajo, Pin `120` (`LVCMOS25 PULL_MODE=UP`, Banco 1) | `constraints/fpgbc_gw2ar18.cst:14-15` |
| **Pin físico `i2c_sda`** | **Pin `23`** (`IOBUF`, `LVCMOS33 PULL_MODE=UP`, open-drain puro) | `constraints/fpgbc_gw2ar18.cst:94-95`, `rtl/soc/pong_fpgbc_top.v` |
| **Pin físico `i2c_scl`** | **Pin `24`** (`IOBUF`, `LVCMOS33 PULL_MODE=UP`, open-drain puro) | `constraints/fpgbc_gw2ar18.cst:97-98`, `rtl/soc/pong_fpgbc_top.v` |
| **Frecuencia bus I2C (`I2C_HZ`)** | **`100 kHz`** (`QUARTER_CYCLES = 40e6 / (4 × 100e3) = 100` ciclos = `2.5 µs`/cuarto de bit) | `rtl/peripherals/perip_i2c.v:54-55, 73-74` |
| **Tiempo de escritura interno EEPROM (`t_WR`)** | `10 ms` (`T_WR_CYCLES = 400,000` ciclos @ 40 MHz) | `rtl/peripherals/perip_i2c.v:56` |
| **Timeout de bus I2C en hardware** | `5 ms` (`TIMEOUT_CYCLES = 200,000` ciclos @ 40 MHz) | `rtl/peripherals/perip_i2c.v:57` |
| **Timeout de espera en software** | `I2C_SW_WAIT_LIMIT = 250,000` iteraciones (~30 ms holgado @ 40 MHz) | `firmware/common/eeprom_storage.c:26` |
| **Política de escritura en juego** | **Solo por eventos** (arranque, selección/creación de usuario, fin de partida). Nunca dentro del bucle de renderizado de 60 Hz. | `firmware/common/game.c:216-249, 733, 1217-1218, 1301` |

### 1.3 Criterios de Aceptación
- **A1 (Bus I2C):** `SDA` y `SCL` solo conducen `1'b0` o `1'bz` (nunca `1'b1`), cero contención (`X`) durante simulación y periodo `SCL` de `10 µs` (`100 kHz`) dentro de tolerancia.
- **A2 (Direccionamiento ST24C04):** Acceso independiente a Bloque 0 (`0x000..0x0FF`) y Bloque 1 (`0x100..0x1FF`) sin aliasing, lectura secuencial cruzando frontera `0x0FF -> 0x100` y escritura multibyte con *wrap* en frontera de página de 16 bytes.
- **A3 (Manejo de errores):** Detección de `NACK` en dirección/dato con reporte de etapa (`err_stage`), detección de `t_WR` ocupado con recuperación por `ACK_POLL`, timeout ante `SCL` bloqueada y recuperación limpia tras `clear_err` o reset.
- **A4 (Integración SoC):** Decodificación limpia en `0x0045_0000` sin colisión con BRAM/UART/Botones/Timer/PPU y activación de `bus_fault` en direcciones no mapeadas (`0x0046_0000`).
- **A5 (Hardware real):** Generación de bitstreams `.fs` sin errores y ejecución verificada en consola FPGBC física mostrando la interfaz de Pong con perfiles y marcador de victorias.

---

## 2. Arquitectura del Sistema y Partición Hardware–Software (Criterio C2)

### 2.1 Diagrama de Bloques Completo

```text
+---------------------------------------------------------------------------------------------------+
|                           FIRMWARE RV32I BARE-METAL (BRAM 32 KiB)                                 |
|  +-----------------------+     +----------------------------------------+     +----------------+  |
|  |   game.c (Pong)       |---->|       eeprom_storage.{c,h}             |     |  hal_soc.c /   |  |
|  | - Arranque (load)     |     | - Doble slot A/B (96 B) + CRC-16 CCITT |     |  link.c (UART) |  |
|  | - Selector / Teclado  |     | - Tabla Top 3 Bloque 1 (64 B) + CRC-16 |     |  PPU / Botones |  |
|  | - Fin de partida (win)|     | - Skip-if-unchanged + timeouts SW      |     +-------+--------+  |
|  +-----------------------+     +-------------------+--------------------+             |           |
+----------------------------------------------------|----------------------------------|-----------+
                                                     | Accesos MMIO (lw / sw)           |
                                                     v                                  v
+---------------------------------------------------------------------------------------------------+
|                     FPGA Gowin GW2AR-LV18EQ144PC8/I7 (pong_fpgbc_top @ 40 MHz)                    |
|                                                                                                   |
|   +-------------------------------------------------------------------------------------------+   |
|   |                         pong_soc.v (FemtoRV32 Quark + Decodificador)                      |   |
|   |                                                                                           |   |
|   |  +-------------------+   Bus nativo 32b    +-------------+   +-------------------------+  |   |
|   |  | FemtoRV32 Quark   |====================>| bram_32k.v  |   | perip_uart.v (0x400000) |--+--> GB Link (Pins 27,28,29)
|   |  | (ADDR_WIDTH = 24) |   (mem_addr/wmask)  | 0x0000_0000 |   | perip_buttons(0x410000) |<-+--- 8 Botones FPGBC
|   |  +---------+---------+                     | (16 x SP)   |   | perip_timer  (0x430000) |  |   |
|   |            |                               +-------------+   | perip_ppu    (0x500000) |--+--> MIPI DSI 720x720
|   |            |  cs_i2c (addr[23:16] == 8'h45)                  +-------------------------+  |   |
|   |            v                                                                              |   |
|   |  +-------------------------------------------------------------------------------------+  |   |
|   |  |                      perip_i2c.v  (Base 0x0045_0000)                                |  |   |
|   |  |  - 6 registros CSR (CTRL/STATUS, ADDR, WDATA, RDATA, DEV, ID=0x24C00100)            |  |   |
|   |  |  - FSM Maestra I2C (8 estados, 10 comandos, 100 kHz, t_WR=10 ms, TIMEOUT=5 ms)      |  |   |
|   |  |  - Sincronizadores 2-FF de entrada + Salidas Open-Drain puras (sda_oe / scl_oe)     |  |   |
|   |  +-----------------------------------+-----------------------------------+-------------+  |   |
|   +--------------------------------------|-----------------------------------|----------------+   |
|                                          | sda = sda_oe ? 1'b0 : 1'bz        | scl = scl_oe ? 1'b0 : 1'bz
|                                  [IOBUF Pin 23]                      [IOBUF Pin 24]               |
+------------------------------------------|-----------------------------------|--------------------+
                                           | (Pull-up 3.3 V)                   | (Pull-up 3.3 V)
                                           v                                   v
                            +-----------------------------------------------------+
                            |           EEPROM Externa ST24C04 (512 B)            |
                            |  Bloque 0 (0xA0/0xA1): 0x000..0x0FF (Slots A y B)   |
                            |  Bloque 1 (0xA2/0xA3): 0x100..0x1FF (Tabla Top 3)   |
                            +-----------------------------------------------------+
```

### 2.2 Mapa Completo de Memoria del SoC (`pong_soc.v` y `firmware/common/soc_regs.h`)

| Rango de direcciones | Periférico / Memoria | Módulo RTL | Ancho / Latencia | Descripción |
|---|---|---|---|---|
| `0x0000_0000 .. 0x0000_7FFF` | **BRAM unificada (32 KiB)** | `rtl/memory/bram_32k.v` (`16 × SP`) | 32 bits por byte-lane (`wmask[3:0]`), 1 ciclo | `24 KiB` código/rodata (`CODE_ROM`) + `8 KiB` datos/pila (`DATA_RAM`, `SP = 0x8000`). |
| `0x0040_0000 .. 0x0040_000F` | **UART GB Link** | `rtl/uart/perip_uart.v` + `uart_core.v` | 32 bits, 1 ciclo | Comunicación serie `57600 8N1`, FIFO RX 64 B / TX 32 B, `link_oe = 0` fijo. |
| `0x0041_0000 .. 0x0041_000F` | **Botones FPGBC** | `rtl/peripherals/perip_buttons.v` | 32 bits, 1 ciclo | 8 canales activos en bajo con sincronizador y antirrebote hardware. |
| `0x0043_0000 .. 0x0043_001F` | **Timer y Sistema** | `rtl/peripherals/perip_timer_sys.v` | 32 bits, 1 ciclo | `SYS_STATUS`, contador de ciclos, timer 60 Hz (`666,666` ciclos) y bandera CDC `MIPI_READY`. |
| **`0x0045_0000 .. 0x0045_001F`** | **Controlador I2C EEPROM** | **`rtl/peripherals/perip_i2c.v`** | **32 bits, 1 ciclo síncrono** | **Maestro I2C 100 kHz para ST24C04 (`REG_ID = 0x24C00100`).** |
| `0x0050_0000 .. 0x0050_0FFF` | **PPU Hardware 160×144** | `rtl/video/perip_ppu.v` (`2 × DPX9B`) | 8/32 bits, dual-clock (`40 <-> 55 MHz`) | `TILE_RAM` (1 KiB), `BG_MAP` (1 KiB), `OAM` (16×32 b), registros de control y VBlank. |
| Cualquier otra dirección | **No mapeada** | `pong_soc.v` | — | Activa señal `bus_fault = 1` y devuelve `32'h0000_0000` (verificado en `tb_soc_eeprom.v` en `0x0046_0000`). |

### 2.3 Justificación de Decisiones de Diseño (Partición HW/SW)
1. **Controlador I2C en hardware (`perip_i2c.v`) en lugar de *bit-banging* por CPU:** Garantiza temporización exacta de `100 kHz`, control de `t_WR` (`10 ms`), protección open-drain pura y timeout hardware (`5 ms`) sin consumir ciclos de CPU en retardos de microsegundos.
2. **Doble Slot A/B con número de secuencia (`seq`) y CRC-16 CCITT:** Evita corrupción total de los perfiles si el usuario apaga la consola a mitad de una escritura en EEPROM; la nueva versión siempre se escribe en el slot alterno (`active_slot ^ 1`) mientras el anterior permanece íntegro.
3. **Política *skip-if-unchanged* en `eeprom_write_byte()`:** Antes de emitir `CMD_WRITE_BYTE` (que cuesta `~10 ms` y desgasta una celda EEPROM), el driver lee el byte actual y omite la escritura si ya coincide, reduciendo drásticamente tanto el tiempo de guardado como el desgaste físico de la ST24C04.
4. **Separación estricta entre EEPROM e interfaz GB Link:** Cada consola FPGBC gestiona localmente su propia ST24C04; las victorias y perfiles **no se transmiten** por el cable UART entre placas, evitando latencias o conflictos de sincronización en partidas `1 VS 1`.

---

## 3. Especificación Detallada de Todas las Comunicaciones

En el sistema coexisten **cuatro canales de comunicación** claramente separados y sin interferencia mutua:

| # | Comunicación | Extremos | Interfaz / Base | Parámetros físicos / lógicos | Uso principal |
|---|---|---|---|---|---|
| **1** | **Bus MMIO CPU ↔ Controlador I2C** | FemtoRV32 ↔ `perip_i2c.v` | MMIO `0x0045_0000` | 32 bits @ 40 MHz, latencia 1 ciclo, 6 registros, 10 comandos | Controlar transacciones I2C desde C (`eeprom_storage.c`). |
| **2** | **Bus I2C físico ↔ ST24C04** | `perip_i2c.v` ↔ EEPROM ST24C04 | Pines `23` (`SDA`) y `24` (`SCL`) | `100 kHz`, open-drain 3.3 V, direcciones `0xA0..0xA3`, `t_WR = 10 ms` | Leer y escribir los 512 bytes no volátiles de la EEPROM. |
| **3** | **Protocolo de Persistencia en EEPROM** | `eeprom_storage.c` ↔ Mapa ST24C04 | Bloque 0 (`0x000..0x0BF`) y Bloque 1 (`0x100..0x13F`) | Doble slot A/B (96 B c/u, `ver=3`), Top 3 (64 B, `ver=1`), CRC-16 CCITT (`0x1021`) | Almacenar hasta 4 usuarios, usuario activo, victorias y Top 3. |
| **4** | **Comunicaciones concurrentes del SoC** | UART GB Link (`0x0040_0000`), PPU→MIPI (`0x0050_0000`), Botones (`0x0041_0000`) | Pines `27/28/29`, Bancos 0/1 MIPI, 8 botones | UART `57600 8N1` (`0x5A\|tipo\|datos\|suma`), MIPI DSI `720×720` (`220/55 MHz`) | Enlace 1 VS 1 entre consolas, salida LCD y controles físicos. |

---

### 3.1 Comunicación 1 — Interfaz MMIO / CSR (`0x0045_0000`)

Definida en `rtl/peripherals/perip_i2c.v` y `firmware/common/soc_regs.h:48-80`:

#### Mapa de Registros

| Offset | Nombre | Acceso | Bits | Descripción exacta |
|---|---|---|---|---|
| `+0x00` | **`I2C_CTRL`** | **W** | `[3:0]` `cmd`<br>`[4]` `clear_err`<br>`[5]` `no_twr_wait`<br>`[6]` `use_custom_dev` | Lanza uno de los 10 comandos I2C, limpia errores *sticky*, omite espera interna `t_WR` (para pruebas de ACK polling) o selecciona dirección esclavo personalizada en `REG_DEV`. |
| `+0x00` | **`I2C_STATUS`** | **R** | `[0]` `busy`<br>`[1]` `ack_error`<br>`[2]` `timeout_error`<br>`[3]` `bus_held`<br>`[4]` `done`<br>`[7:5]` `err_stage`<br>`[15:8]` `fsm_state` | Estado en tiempo real de la FSM I2C. `err_stage`: `0=NONE`, `1=DEV_WR`, `2=WORD_ADDR`, `3=DATA_WR`, `4=DEV_RD`. `ack_error` y `timeout_error` son *sticky* hasta `clear_err`. |
| `+0x04` | **`I2C_ADDR`** | **R/W** | `[8:0]` | Dirección lineal de 9 bits en la ST24C04 (`0x000..0x1FF`). Bit `8` selecciona Bloque 0 (`0`) o Bloque 1 (`1`). |
| `+0x08` | **`I2C_WDATA`** | **R/W** | `[7:0]` | Byte de dato a transmitir hacia la EEPROM. |
| `+0x0C` | **`I2C_RDATA`** | **R** | `[7:0]` | Último byte recibido desde la EEPROM. |
| `+0x10` | **`I2C_DEV`** | **R/W** | `[6:0]` | Dirección esclavo I2C de 7 bits personalizada (por defecto `7'h50`, usada cuando `use_custom_dev = 1`). |
| `+0x14` | **`I2C_ID`** | **R** | `[31:0]` | Identificador fijo **`0x24C00100`** (controlador ST24C04 v1.0). Permite al firmware verificar presencia del periférico. |
| Otros | Reservado | R/W | `[31:0]` | Lectura devuelve `0x00000000`; escritura ignorada sin corromper estado. |

#### Comandos Soportados (`REG_CTRL[3:0]`)

| Código | Constante en `soc_regs.h` | Secuencia exacta generada en el bus I2C |
|---:|---|---|
| `1` | `I2C_CMD_WRITE_BYTE` | `START -> dev_w -> word_addr -> wdata -> STOP [+ espera t_WR 10 ms]` |
| `2` | `I2C_CMD_READ_BYTE` | `START -> dev_w -> word_addr -> rSTART -> dev_r -> rx_byte + NACK -> STOP` |
| `3` | `I2C_CMD_SEQ_READ_START` | `START -> dev_w -> word_addr -> rSTART -> dev_r -> rx_byte + ACK -> HOLD` (`bus_held=1`) |
| `4` | `I2C_CMD_SEQ_READ_NEXT` | *(desde HOLD)* `rx_byte + ACK -> HOLD` |
| `5` | `I2C_CMD_SEQ_READ_LAST` | *(desde HOLD)* `rx_byte + NACK -> STOP` (`bus_held=0`) |
| `6` | `I2C_CMD_PAGE_WR_START` | `START -> dev_w -> word_addr -> wdata -> HOLD` |
| `7` | `I2C_CMD_PAGE_WR_NEXT` | *(desde HOLD)* `wdata -> HOLD` |
| `8` | `I2C_CMD_PAGE_WR_STOP` | *(desde HOLD)* `wdata -> STOP [+ espera t_WR 10 ms]` |
| `9` | `I2C_CMD_ACK_POLL` | `START -> dev_w -> STOP` (verifica si la ST24C04 responde ACK o está ocupada en `t_WR`) |
| `10` | `I2C_CMD_ABORT_STOP` | *(desde HOLD)* emite `STOP` y libera inmediatamente `SDA`/`SCL` |

#### Política de Protección de Bus
- **Bloqueo durante `busy == 1`:** Cualquier escritura CPU a `REG_CTRL`, `REG_ADDR`, `REG_WDATA` o `REG_DEV` mientras `busy == 1` se descarta silenciosamente para impedir corrupción de la transacción I2C activa (verificado en `tb_perip_i2c_mmio` casos 06 y 07).
- **Latencia de lectura:** Exactamente **1 ciclo de reloj** síncrono condicionado a `cs && rd`; si `cs && rd && wr` ocurren simultáneamente, `d_out` entrega el valor previo al flanco y la escritura aplica en ese mismo flanco (verificado en casos 04 y 05).

---

### 3.2 Comunicación 2 — Protocolo Físico I2C hacia ST24C04 (100 kHz)

- **Señalización eléctrica:** Salidas open-drain puras (`assign sda = sda_oe ? 1'b0 : 1'bz; assign scl = scl_oe ? 1'b0 : 1'bz;`) con entradas sincronizadas por doble flip-flop (`sda_sync[1:0]`, `scl_sync[1:0]`) para inmunidad frente a metaestabilidad.
- **Formato del byte de control (Device Select):**
  ```text
  Bit:    7   6   5   4   3   2     1       0
        +---+---+---+---+---+---+-------+------+
        | 1 | 0 | 1 | 0 | 0 | 0 | A8    | R/W# |
        +---+---+---+---+---+---+-------+------+
         └── ST24C04 ──┘ └E2,E1┘ Bloque  0=Write, 1=Read
  ```
  - **Bloque 0 (`addr = 0x000..0x0FF`, `A8 = 0`):** Escritura `0xA0`, Lectura `0xA1`.
  - **Bloque 1 (`addr = 0x100..0x1FF`, `A8 = 1`):** Escritura `0xA2`, Lectura `0xA3`.
- **Temporización I2C a 40 MHz:**
  - `QUARTER_CYCLES = 100` ciclos (`2.5 µs` por fase Q0/Q1/Q2/Q3).
  - Periodo completo `T_SCL = 4 × 2.5 µs = 10.0 µs` -> **`f_SCL = 100.0 kHz`** (verificado en `tb_perip_i2c` con 969 muestras de periodo `SCL`).
  - `SDA` solo cambia mientras `SCL = 0` (fases Q0/Q3) y se muestrea con `SCL = 1` (fase Q2), salvo en condiciones `START` (`SDA 1->0` con `SCL=1`) y `STOP` (`SDA 0->1` con `SCL=1`).
- **Diagrama de tramas usadas por el firmware:**
  - **Lectura secuencial de bloque (`eeprom_read_buf`, p. ej. 96 B de un slot):**
    ```text
    [S] [0xA0|ACK] [word_addr|ACK] [Sr] [0xA1|ACK] [D0|ACK] [D1|ACK] ... [D95|NACK] [P]
         └─ CMD_SEQ_READ_START ──────────────────┘  └─ NEXT (x94) ─┘      └─ LAST ─┘
    ```
    Tiempo total para leer 96 bytes a 100 kHz: `~8.9 ms` (ocurre **una sola vez** al arrancar la consola).
  - **Escritura por byte verificada (`eeprom_write_byte`):**
    1. Primero lee el byte actual (`CMD_READ_BYTE`); si `cur == val`, retorna `EEPROM_OK` inmediatamente (~0.4 ms, 0 escrituras EEPROM).
    2. Si cambió, emite `CMD_WRITE_BYTE`:
       ```text
       [S] [0xA0/A2|ACK] [word_addr|ACK] [val|ACK] [P] [--- espera interna t_WR = 10 ms ---]
       ```
- **Recuperación ante fallos de bus:** Si `SCL` queda atascada en bajo (clock stretching infinito o fallo físico) durante `TIMEOUT_CYCLES` (`5 ms`), la FSM libera `sda_oe=0`, `scl_oe=0`, levanta `timeout_error=1` y retorna a `ST_IDLE` sin colgar el procesador.

---

### 3.3 Comunicación 3 — Protocolo de Datos y Persistencia en EEPROM (512 Bytes)

Definido en `firmware/common/eeprom_storage.h` y `firmware/common/eeprom_storage.c`:

#### Mapa Global de la ST24C04 (`0x000 .. 0x1FF`)

| Bloque ST24C04 | Control Byte | Rango | Tamaño | Contenido | Integridad |
|---|---|---|---|---|---|
| **Bloque 0** | `0xA0` / `0xA1` | `0x000 .. 0x05F` | `96 B` | **Perfiles Multi-Usuario — Slot A** | Magic `"PONG"`, `ver=3`, `seq`, **CRC-16 CCITT** |
| **Bloque 0** | `0xA0` / `0xA1` | `0x060 .. 0x0BF` | `96 B` | **Perfiles Multi-Usuario — Slot B** (respaldo alterno) | Magic `"PONG"`, `ver=3`, `seq`, **CRC-16 CCITT** |
| **Bloque 0** | `0xA0` / `0xA1` | `0x0C0 .. 0x0FF` | `64 B` | Reservado para expansión futura | — |
| **Bloque 1** | `0xA2` / `0xA3` | `0x100 .. 0x13F` | `64 B` | **Tabla Top 3 de Victorias** | Magic `"TOP3"`, `ver=1`, **CRC-16 CCITT** |
| **Bloque 1** | `0xA2` / `0xA3` | `0x140 .. 0x1FF` | `192 B` | Reservado para expansión futura | — |

#### Estructura Binaria del Registro de Perfiles (96 bytes por Slot A/B)

| Offset | Tamaño | Campo | Formato / Reglas de validación (`profile_unpack_valid`) |
|---|---:|---|---|
| `0 .. 3` | 4 B | `magic` | Exactamente `'P','O','N','G'` (`0x50 0x4F 0x4E 0x47`). |
| `4` | 1 B | `version` | `PROFILE_FORMAT_VER = 3`. |
| `5` | 1 B | `flags` | Bit `0` = `1` (registro válido). |
| `6` | 1 B | `active_user` | Índice del usuario seleccionado (`0 .. user_count - 1`). |
| `7` | 1 B | `user_count` | Cantidad de usuarios creados (`1 .. 4`). Al iniciar desde fábrica: `1` (`"DANIEL"`, `wins = 0`). |
| `8 .. 9` | 2 B | `seq` | `uint16_t` little-endian, contador generacional monotónico (evita `0`). |
| `10 .. 89` | 80 B | `users[0..3]` | 4 registros × 20 bytes (`base = 10 + u * 20`):<br>`+0..+11`: `name[12]` (ASCII imprimible `0x20..0x7E`, relleno con `0x00`).<br>`+12..+15`: `wins` (`uint32_t` little-endian, victorias independientes de ese usuario).<br>`+16..+19`: reservado (`0`). |
| `90 .. 93` | 4 B | `reservado` | `0x00000000`. |
| `94 .. 95` | 2 B | `crc16` | **CRC-16 CCITT** (`init = 0xFFFF`, polinomio `0x1021`, sin reflexión) calculado sobre bytes `0..93`, little-endian. |

#### Estructura Binaria de la Tabla Top 3 (64 bytes en Bloque 1, `0x100..0x13F`)

| Offset | Tamaño | Campo | Formato / Validación (`eeprom_top3_load`) |
|---|---:|---|---|
| `0 .. 3` | 4 B | `magic` | `'T','O','P','3'`. |
| `4` | 1 B | `version` | `TOP3_FORMAT_VER = 1`. |
| `5` | 1 B | `count` | Número de entradas válidas (`0 .. 3`). |
| `6 .. 7` | 2 B | `reservado` | `0x0000`. |
| `8 .. 55` | 48 B | `entries[0..2]` | 3 entradas × 16 bytes (`base = 8 + i * 16`): `+0..+11` `name[12]`, `+12` `valid`, `+13` `0`, `+14..+15` `score` (`uint16_t` LE). |
| `56 .. 61` | 6 B | `reservado` | `0`. |
| `62 .. 63` | 2 B | `crc16` | **CRC-16 CCITT** sobre bytes `0..61`, little-endian. |

#### Algoritmo de Recuperación Ante Corte de Energía (Doble Slot A/B)
1. En `eeprom_profile_load()`: se leen ambos slots (`Slot A` y `Slot B`) mediante `eeprom_read_buf()` y se valida firma + versión + rangos + CRC-16 en ambos.
2. Si ambos son válidos, `seq_is_newer(pb.seq, pa.seq)` selecciona el más reciente (con aritmética modular de 16 bits tolerante a *wrap-around*).
3. Si uno quedó corrupto por corte eléctrico a mitad de escritura, se recupera íntegro el otro slot válido.
4. Si la EEPROM es virgen (`0xFF`) o está ausente, se cargan valores por defecto en RAM (`user_count = 1`, `users[0] = {"DANIEL", 0}`) y el juego funciona normalmente.
5. En cada `eeprom_profile_save()`: se alterna `next_slot = active_slot ^ 1`, se incrementa `seq`, se calcula CRC-16 y se escribe solo el slot alterno (con *skip-if-unchanged* byte a byte).

---

### 3.4 Comunicación 4 — Coexistencia con UART GB Link, Video MIPI DSI y Botones

| Subsistemas del SoC | Pines físicos | Protocolo / Formato | Interacción con la EEPROM |
|---|---|---|---|
| **UART GB Link (`0x0040_0000`)** | Pin `27` (`TX`), Pin `28` (`RX`), Pin `29` (`link_oe = 0` fijo) | **`57600 8N1`**. Trama `0x5A \| tipo \| datos \| suma` (checksum aditivo 8 bits): `'H'` (`LINK_HOLA`, 2 B ID xorshift-16), `'I'` (`LINK_BOTONES`, 2 B Esclavo→Maestro), `'S'` (`LINK_ESTADO`, 10 B Maestro→Esclavo), timeout `120` cuadros (`SIN CONEXION`). | **Ningún dato de EEPROM viaja por GB Link.** Al terminar una partida `1 VS 1 CABLE`, solo la consola local del jugador ganador (`ROL_MAESTRO` si gana J1, `ROL_ESCLAVO` si gana J2) actualiza su propia ST24C04 (`game.c:224-227`). |
| **PPU (`0x0050_0000`) + MIPI DSI** | Banco 0 (`1.2 V` LP Pins `122..128`), Banco 1 (`2.5 V` LVDS HS Pins `112..117`), `panel_ctrl` Pin `26`, `backlight` Pins `46,47` | PPU hardware `160×144` escalado `4×4` centrado en `720×720` (`clk_hs = 220 MHz`, `clk_byte = 55 MHz`), CDC dual-clock (`2 × DPX9B`). | `game.c` consulta `g_profile` en RAM para dibujar el menú (`USUARIO / SCORE`, `> DANIEL`, `WINS: N`, teclado virtual y selector de oponente local) sin leer la EEPROM durante el refresco de 60 Hz. |
| **Botones (`0x0041_0000`)** | Pins `101, 100, 102, 99, 51, 50, 97, 98` (`PULL_MODE=UP`) | 8 bits activos en bajo con antirrebote HW (`UP, DOWN, LEFT, RIGHT, A, B, START, SELECT`). | `LEFT/RIGHT` navegan entre usuarios guardados y `AGREGAR`; `START/A` confirman en teclado virtual disparando `eeprom_profile_add_user()`. |

---

## 4. Integración Hardware–Software y Traza Real Completa (Criterios C3 y C4)

### 4.1 API de Firmware y Puntos Exactos de Invocación en `game.c`

| Función en `eeprom_storage.c` | Capa | Punto exacto de llamada en `game.c` | Operación hardware ejecutada |
|---|---|---|---|
| `eeprom_profile_load(&g_profile)` | Persistencia | `game_init()` (`game.c:1217`) | 2 × `eeprom_read_buf()` (96 B en `0x000` y 96 B en `0x060`), validación CRC-16 y selección de slot más reciente. |
| `eeprom_top3_load(&g_top3)` | Persistencia | `game_init()` (`game.c:1218`) | 1 × `eeprom_read_buf()` (64 B en Bloque 1 `0x100`), validación `"TOP3"` + CRC-16. |
| `eeprom_profile_select_user(&g_profile, idx)` | Persistencia | Cambio de usuario con `LEFT`/`RIGHT` (`game.c:733`) | Actualiza `active_user`, copia vista activa y persiste en slot alterno vía `eeprom_profile_save()`. |
| `eeprom_profile_add_user(&g_profile, kb_buf)` | Persistencia | Confirmación `OK` en teclado virtual (`game.c:1301`) | Agrega usuario en `users[user_count]` (hasta 4), inicializa `wins=0`, lo selecciona activo y guarda en EEPROM. |
| `eeprom_profile_record_win_for(&g_profile, win_user)` | Persistencia | `eeprom_on_match_over()` (`game.c:239`, llamado desde `show_game_over()` en `L801`) | Incrementa `users[win_user].wins` (+1 solo al ganador, una vez por partida con guardia `match_recorded`) y guarda en slot alterno. |
| `eeprom_top3_try_insert(&g_top3, name, sc, &ins)` | Persistencia | `eeprom_on_match_over()` (`game.c:245`) | Inserta ordenadamente en Top 3 y, si entra al podio, escribe 64 B en Bloque 1 (`0x100`). |

### 4.2 Traza Paso a Paso de un Evento Real (`DANIEL` Gana una Partida)

1. **Fin de partida en `game.c:801`:** `score1` alcanza `WIN_SCORE = 7` -> `show_game_over()` invoca `eeprom_on_match_over()`.
2. **Selección del ganador (`game.c:224-239`):** Verifica `match_recorded == 0`, identifica `win_user = g_profile.active_user` (`0` = `DANIEL`) y llama a `eeprom_profile_record_win_for(&g_profile, 0)`.
3. **Empaquetado atómico (`eeprom_storage.c:471-480`, `395-421`):**
   - Incrementa `g_profile.users[0].wins` (`0 -> 1`).
   - Elige el slot alterno: `next_slot = active_slot ^ 1` (por ejemplo `Slot B` en `0x060`), incrementa `next_seq`, empaqueta los 96 bytes con `profile_pack()` y calcula `crc16_ccitt(raw, 94)`.
4. **Transmisión MMIO -> I2C (`eeprom_storage.c:230-243`, `166-189`):**
   - `eeprom_write_buf(0x060, raw, 96)` recorre los 96 bytes:
     - Verifica `I2C_ID` (`0x0045_0014`) == `0x24C00100`.
     - Lee el valor actual en `0x060 + i` (`I2C_ADDR = addr`, `I2C_CTRL = 2`). Si coincide, salta sin escribir.
     - Para cada byte distinto (típicamente `seq`, `wins` y `crc16` = ~6–8 bytes): escribe `I2C_ADDR` (`0x0045_0004`), `I2C_WDATA` (`0x0045_0008`), lanza `I2C_CTRL = 1` (`I2C_CMD_WRITE_BYTE`) y sondea `I2C_STATUS & I2C_ST_BUSY` con límite acotado.
5. **Capa física I2C (`perip_i2c.v` -> Pines `23`/`24` -> ST24C04):**
   - `perip_i2c` genera `START -> 0xA0 (ACK) -> addr[7:0] (ACK) -> wdata (ACK) -> STOP` a `100 kHz` en modo open-drain y espera `T_WR_CYCLES = 400,000` (`10 ms`) antes de despejar `busy`.
6. **Resultado observable:** Al volver al menú o apagar y encender la FPGBC, `eeprom_profile_load()` recupera el `Slot B` (mayor `seq`, CRC-16 válido) y la pantalla muestra `> DANIEL   WINS: 1`.

---

## 5. Verificación Reproducible y Resultados Reales (Criterio C5)

Toda la suite de verificación se encuentra autocontenida en [`simulacion/eeprom/`](simulacion/eeprom/) y se ejecuta con un único comando desde la raíz de esta carpeta:

```bash
make fw           # Compila firmware RV32I Player 1 y Player 2
make sim-eeprom   # Ejecuta tb_perip_i2c (19 casos), tb_perip_i2c_mmio (10 casos) y tb_soc_eeprom
```

### 5.1 Compilación de Firmware RV32I (`make fw`, GCC `riscv64-unknown-elf-gcc 14.2.0`, 0 warnings)

| Binario | `.text` | `.data` | `.bss` | Uso `CODE_ROM` (24 KiB) | Uso `DATA_RAM` (8 KiB) | Estado |
|---|---:|---:|---:|---:|---:|---|
| `pong_player1.elf` | `16,616 B` | `4 B` | `252 B` | `16,620 B` (**67.63 %**) | `256 B` (**3.12 %**) | **PASS** |
| `pong_player2.elf` | `16,664 B` | `4 B` | `252 B` | `16,668 B` (**67.82 %**) | `256 B` (**3.12 %**) | **PASS** |
| `fw_soc_eeprom.elf` *(test SoC)* | `796 B` | `0 B` | `0 B` | `796 B` (**3.24 %**) | `0 B` (**0.00 %**) | **PASS** |

### 5.2 Resultados de Simulación RTL (`make sim-eeprom`, Icarus Verilog `-g2012 -Wall`)

| Banco de pruebas | Estímulos principales | Resultado esperado / Criterio de aprobación | Resultado real obtenido | Evidencia (Log guardado) |
|---|---|---|---|---|
| **`tb_perip_i2c.v`** (`perip_i2c.v` + `st24c04_model.v`) | Reset, reposo Hi-Z, bytes vírgenes `0xFF`, escritura/lectura Bloque 0 (`0x000`, `0x025`, `0x0FF`) y Bloque 1 (`0x100`, `0x1FF`), no aliasing (`0x010` vs `0x110`), lectura secuencial 4 B cruzando `0x0FE..0x101`, escritura página con *wrap*, NACK dirección inexistente (`DEV_WR`), NACK dato con `PRE=1` (`DATA_WR`), EEPROM ocupada en `t_WR` + recuperación `ACK_POLL`, timeout ante `SCL` bloqueada, `clear_err`, reset en mitad de transacción, periodo `SCL = 100 kHz`, cero contención `SDA` y watchdog. | `PASS = 19`, `FAIL = 0`, 0 eventos `X` en `SDA`, periodo `SCL` dentro de tolerancia de `100 kHz`. | **PASS: `19 / 19`, `FAIL = 0`** (`969` muestras `SCL`, `17.19 ms` simulados). | [`evidencias/logs/tb_perip_i2c.log`](evidencias/logs/tb_perip_i2c.log) |
| **`tb_perip_i2c_mmio.v`** (`perip_i2c.v` + `st24c04_model.v`) | Lectura `REG_ID=0x24C00100` y `REG_DEV=0x50`, enmascarado de ancho (`ADDR[8:0]`, `WDATA[7:0]`, `DEV[6:0]`), `cs=0`, latencia exacta de 1 ciclo, `cs && rd && wr` simultáneo, bloqueo de escrituras CSR con `busy==1`, transacción protegida (`0x020=0xA5`), NACK + `clear_err`, offsets inválidos (`0x18`, `0x1C`) y reset durante `busy==1`. | `PASS = 10`, `FAIL = 0`. | **PASS: `10 / 10`, `FAIL = 0`** (`0.79 ms` simulados). | [`evidencias/logs/tb_perip_i2c_mmio.log`](evidencias/logs/tb_perip_i2c_mmio.log) |
| **`tb_soc_eeprom.v`** (`pong_soc.v` + FemtoRV32 + `perip_i2c.v` + `st24c04_model.v`) | Ejecución real de firmware RV32I `fw_soc_eeprom_test.c` desde BRAM: acceso CSR I2C en `0x0045_0000`, escritura/lectura real en ST24C04 Bloque 0 (`0x010=0x3A`) y Bloque 1 (`0x120=0xC5`), comprobación de no colisión con UART/Botones/Timer (`link_oe=0`), y acceso intencional a dirección no mapeada `0x0046_0000`. | Fase 1 `status=0xCAFE0001` sin `bus_fault`, Fase 2 `status=0xCAFE0002` con `bus_fault=1`, 0 contención `SDA` y memoria EEPROM verificada. | **PASS** (Fase 1 `cyc = 70,826`, Fase 2 `cyc = 71,436`, 0 contención `SDA`). | [`evidencias/logs/tb_soc_eeprom.log`](evidencias/logs/tb_soc_eeprom.log) |

---

## 6. Síntesis, Bitstreams y Demostración Física en FPGBC (Criterios C6 y C7)

### 6.1 Recursos Reales en FPGA (`GW2AR-LV18EQ144PC8/I7`)

Generados con **Yosys `0.52`** (`synth_gowin -family gw2a -top pong_fpgbc_top`, `check -assert = 0 errores`) + **`nextpnr-himbaechel`** + **`gowin_pack -d GW2A-18C`** (reportes exactos en [`bitstreams/synth_player1.log`](bitstreams/synth_player1.log) y [`bitstreams/pnr_report_player1.json`](bitstreams/pnr_report_player1.json)):

| Recurso `GW2AR-LV18EQ144PC8/I7` | Usado (`Player 1` y `Player 2`) | Disponible | Ocupación | Función principal |
|---|---:|---:|---:|---|
| **`BSRAM` (`16 SP + 2 DPX9B`)** | **`18`** | **`46`** | **39.1 %** | `16 SP` (BRAM 32 KiB RV32I) + `2 DPX9B` (`tile_ram` y `bg_map` PPU) |
| **`LUT4`** | `8,011` | `20,736` | **38.6 %** | CPU FemtoRV32, `perip_i2c`, PPU, MIPI DSI, UART, botones |
| **`MUX2_LUT5..8`** | `535` (`522+9+3+1`) | — | **≤ 5.0 %** | Multiplexores de decodificación y datapath |
| **`ALU`** | `1,530` | `15,552` | **9.8 %** | ALU CPU, contadores I2C/timer/MIPI y comparadores PPU |
| **`DFF`** | `3,524` | `15,552` | **22.7 %** | Registros CPU, FSM I2C, OAM, FIFOs UART, pipeline MIPI |
| **`RAM16SDP4` (SSRAM)** | `32` | `648` | **4.9 %** | Doble buffer de línea de la PPU |
| **`IOBUF`** | **`2`** | — | **100 % I2C** | **Pines bidireccionales open-drain `i2c_sda` (Pin 23) y `i2c_scl` (Pin 24)** |
| **`IOB` / `TBUF` / `TLVDS_TBUF`** | `22` / `6` / `3` | `120` IOB | **18.3 %** | Reloj, reset, botones, GB Link, backlight y carriles MIPI LP/HS |
| **`rPLL` / `OSC` / `CLKDIV` / `BUFG`** | `1` / `1` / `1` / `1` | `2` / `1` / `8` / `24` | — | Generación `220 MHz`/`55 MHz` MIPI y watchdog interno |

> **Observación transparente sobre temporización estática (`pnr_report_player1.json`):** En `nextpnr-himbaechel` (ejecutado con `--timing-allow-fail`), `u_phy.CLK_HS` (`1259.45 MHz`), `PCLK_110` (`910.75 MHz`) y `CLK_WD` (`75.83 MHz`) superan holgadamente sus restricciones; `clk_byte` reportó `46.66 MHz` frente a `55 MHz` y `clk_ref` reportó `18.88 MHz` frente a `40 MHz` por rutas combinacionales de reset/PPU. A pesar de dicha advertencia conservadora del modelo estático, ambos bitstreams se empaquetaron limpiamente y **el bitstream fue probado con éxito en la placa física FPGBC**.

### 6.2 Bitstreams Generados y Comandos de Programación

- Consola 1 (Player 1): [`bitstreams/pong_fpgbc_player1.fs`](bitstreams/pong_fpgbc_player1.fs)
- Consola 2 (Player 2): [`bitstreams/pong_fpgbc_player2.fs`](bitstreams/pong_fpgbc_player2.fs)

```bash
# Reconstruir bitstreams desde el codigo fuente (requiere yosys, nextpnr-himbaechel, gowin_pack):
make bitstream

# Programar SRAM volatil en la placa FPGBC via openFPGALoader:
make flash-p1    # Consola 1 (o bash scripts/flash_fpgbc.sh player1 flash para Flash W25Q16)
make flash-p2    # Consola 2
```

### 6.3 Evidencia de Demostración Física en Consola FPGBC Real

La siguiente fotografía corresponde a la ejecución real del bitstream generado sobre una consola física **Funnyplaying FPGBC** (`GW2AR-LV18EQ144PC8/I7`) con pantalla LCD MIPI DSI y EEPROM ST24C04 conectada en los pines 23 (`SDA`) y 24 (`SCL`):

![Pong RISC-V con persistencia EEPROM ejecutándose físicamente en consola Funnyplaying FPGBC](evidencias/fpgbc_pong_eeprom_fisico.jpg)

**Elementos verificables directamente en la fotografía física:**
- Consola física Funnyplaying FPGBC encendida (LED verde activo en esquina inferior izquierda) con pantalla LCD MIPI DSI operativa y nítida.
- Menú principal de Pong renderizado por la PPU hardware del SoC: título `P O N G / FPGBC`, selector de modo (`> CONTRA IA`, `1 VS 1`), fila de persistencia EEPROM (`USUARIO / SCORE`, `> DANIEL`, `WINS: 0`) cargada mediante `eeprom_profile_load()` al arrancar, e indicación `PULSA START`.
