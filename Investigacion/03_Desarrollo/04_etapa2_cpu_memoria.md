# Etapa 2 de Implementación — Integración CPU FemtoRV32 + BSRAM Interna 32 KiB

**Fecha:** 2026-11-30  
**Módulos verificados:** `rtl/cpu/femtorv32_quark_un_irq.v` (intacto), `rtl/memory/bram_32k.v`, `rtl/soc/cpu_mem_top.v`, `firmware/common/linker.ld`, `firmware/common/crt0.S`, `firmware/tests/test_cpu_mem.c`, `scripts/bin2hex.py`, `simulation/testbenches/tb_cpu_mem.v`.  
**Estado:** Implementado, compilado, simulado (Icarus Verilog a 40 MHz) y sintetizado (Yosys `synth_gowin -family gw2a`). **No probado aún en hardware físico.**

---

## 1. Mapa de Memoria y Organización de la BSRAM (32 KiB)

### 1.1 Mapa de Direcciones de Etapa 2 (`cpu_mem_top.v` y `linker.ld`)

| Rango de direcciones | Tamaño | Rol | Acceso | Notas |
|---|---:|---|---|---|
| `0x0000_0000` – `0x0000_5FFF` | 24 KiB | `CODE_ROM` (`.text.start`, `.text`, `.rodata`, copia LMA de `.data`) | R (y W físico bloqueado por convención/testbench) | Arranque de CPU en `RESET_ADDR = 0x0000_0000` |
| `0x0000_6000` – `0x0000_7FFF` | 8 KiB | `DATA_RAM` (`.data` en ejecución, `.bss`, scratch y pila) | R/W (byte, media palabra y palabra) | Pila inicializada en `_stack_top = 0x0000_8000` (crece hacia abajo, alineada a 16 B) |
| `0x0000_7800` – `0x0000_781F` | 32 B | Bloque fijo de resultados de prueba (Etapa 2) | R/W | Inspeccionado directamente por `tb_cpu_mem.v` en los 4 bancos BSRAM |
| `0x0043_0000` | 4 B | Registro `status_out` (observabilidad y firma final) | R/W | Evita poda en síntesis Yosys y señaliza fin de prueba (`0xC0DE003F`) |
| Resto del espacio de 32 bits | — | No mapeado | Lectura `0x0000_0000`, escritura ignorada | Activa bandera `bus_fault = 1` ante cualquier acceso fuera de rango |

### 1.2 Organización Física de Palabras, Ancho de Datos y Temporización

- **Capacidad total:** `8,192 palabras × 32 bits = 32,768 bytes (32 KiB)`.
- **Ancho de palabra:** 32 bits little-endian (`mem_addr[14:2]` selecciona la palabra `0..8191`, `mem_addr[1:0]` selecciona byte/media palabra dentro de la palabra).
- **Organización en 4 bancos de 8 bits (`bram_32k.v`):**
  - `mem0[0:8191]` → bits `[7:0]` (`mem_wmask[0]`)
  - `mem1[0:8191]` → bits `[15:8]` (`mem_wmask[1]`)
  - `mem2[0:8191]` → bits `[23:16]` (`mem_wmask[2]`)
  - `mem3[0:8191]` → bits `[31:24]` (`mem_wmask[3]`)
- **Compatibilidad temporal con `femtorv32_quark_un_irq.v`:**
  - **Reset (`resetn`):** activo en bajo (`0` = reset). La CPU inicia en `WAIT_ALU_OR_MEM` con `PC = 0x0000_0000` y `mem_wmask = 4'b0000`. Al liberarse `resetn`, el primer fetch ocurre en `PC = 0x0000_0000` en el ciclo 1.
  - **Lectura síncrona (Fetch y `LW`/`LH`/`LB`):** latencia exacta de **1 ciclo** (`mem_rstrb = 1` en `FETCH_INSTR` o `EXECUTE`; `mem_rdata` disponible y muestreado en `WAIT_INSTR` o `WAIT_ALU_OR_MEM`, con `mem_rbusy = 0`).
  - **Escritura síncrona (`SW`/`SH`/`SB`):** en `femtorv32_quark_un_irq.v`, `mem_wmask` se registra al salir de `EXECUTE` y se presenta durante `WAIT_ALU_OR_MEM` (mientras `mem_rstrb = 0`). Cada banco actualiza su byte solo si `cs & mem_wmask[i]` es `1`, sin afectar los demás bytes de la palabra.
  - **Soporte de reset en caliente:** `linker.ld` ubica la copia inicial (LMA) de `.data` en `CODE_ROM` y su dirección de ejecución (VMA) en `DATA_RAM` (`0x0000_6000`). En cada reset, `crt0.S` copia `_data_load → _data_start.._data_end` y limpia `_bss_start.._bss_end` en cero.

---

## 2. Verificación de `scripts/bin2hex.py` y Ocupación de Memoria

El módulo `bram_32k.v` se inicializa mediante `$readmemh` con 4 archivos de banco de 8 bits (`*_b0.hex .. *_b3.hex`), generados directamente por:

```bash
python3 scripts/bin2hex.py build/stage2/test_cpu_mem.bin \
  -o build/stage2/test_cpu_mem.hex \
  --words 8192 --max-bytes 24576 \
  --lanes-prefix build/stage2/test_cpu_mem_b
```

- **Compatibilidad comprobada:** los 4 archivos de 8192 líneas de 2 dígitos hexadecimales son leídos correctamente tanto por **Icarus Verilog 12.0** (simulación) como por **Yosys 0.52 `synth_gowin`** (donde 16/16 primitivas `SP` recibieron atributos `INIT_RAM_*` no nulos).

### Ocupación Real del Firmware de Prueba (`test_cpu_mem.elf`)

| Región / Sección | Ocupado | Disponible | % usado | Margen libre |
|---|---:|---:|---:|---:|
| `CODE_ROM` (`.text` 628 B + `.rodata` 0 B + LMA `.data` 4 B) | **632 B** | 24,576 B (24 KiB) | **2.57 %** | 23,944 B |
| `DATA_RAM` (`.data` 4 B + `.bss` 32 B) | **36 B** | 8,192 B (8 KiB) | **0.44 %** | 8,156 B (pila + scratch) |
| **Total en BSRAM física de 32 KiB** | **668 B** (imagen inicial: 632 B) | **32,768 B (32 KiB)** | **2.04 %** | **32,100 B** |

---

## 3. Resultados de Simulación (Icarus Verilog 12.0 a 40 MHz)

Comando ejecutado: `make stage2-sim` (`T_clk = 25.0 ns`, reloj exacto de 40 MHz).  
Evidencias generadas: `simulation/results/tb_cpu_mem.log` y `simulation/results/tb_cpu_mem.vcd`.

| Verificación | Arranque en frío | Reset en caliente | Esperado | Resultado |
|---|---:|---:|---:|---|
| Primer fetch tras reset | `0x00000000` (ciclo 1) | `0x00000000` (ciclo 1) | `0x00000000` | **PASS** |
| Firma externa `status_out` (`0x0043_0000`) | `0xC0DE003F` | `0xC0DE003F` | `0xC0DE003F` | **PASS** |
| Fallo de bus (`bus_fault`) / escritura ilegal en `CODE_ROM` | `0` / `0` | `0` / `0` | `0` / `0` | **PASS** |
| Ciclos totales de ejecución | `844` (`21.10 µs`) | `844` (`21.10 µs`) | Determinista | **PASS** |
| Fetches de instrucciones / Lecturas / Escrituras BSRAM | `223` / `20` / `37` | `223` / `20` / `37` | Activos | **PASS** |
| `[0x7800]` `MAGIC` leído directo de `u_bram.mem0..3` | `0x504F4E47` | `0x504F4E47` | `0x504F4E47` | **PASS** |
| `[0x7804]` Máscara de 6 grupos de pruebas | `0x0000003F` | `0x0000003F` | `0x0000003F` | **PASS** |
| `[0x7808]` Suma recursiva + iterativa `1..20` (pila + saltos) | `210` | `210` | `210` | **PASS** |
| `[0x780C]` Escritura/lectura por byte (`SB`/`LB`/`LBU`) | `0x44802211` | `0x44802211` | `0x44802211` | **PASS** |
| `[0x7810]` Escritura/lectura por media palabra (`SH`/`LH`/`LHU`) | `0xCAFE8001` | `0xCAFE8001` | `0xCAFE8001` | **PASS** |
| `[0x7814]` Delta de `rdcycle` | `570` ciclos | `570` ciclos | `> 100` | **PASS** |
| `[0x7818]` Variable `.data` (`0x13579BDF + 1`) | `0x13579BE0` | `0x13579BE0` | `0x13579BE0` | **PASS** |
| `[0x781C]` Conteo de errores internos | `0` | `0` | `0` | **PASS** |

---

## 4. Resultados de Síntesis Yosys para Gowin `GW2A` (`cpu_mem_top`)

Comando ejecutado:
```bash
yosys -l build/stage2/cpu_mem_synth.log \
  -p "read_verilog rtl/cpu/femtorv32_quark_un_irq.v rtl/memory/bram_32k.v rtl/soc/cpu_mem_top.v; \
      synth_gowin -family gw2a -top cpu_mem_top -json build/stage2/cpu_mem_top.json; \
      check -assert; stat"
```

### 4.1 Demostración Directa de Inferencia de BSRAM (`SP`)

| Tipo de memoria / recurso | Cantidad reportada por Yosys | Capacidad disponible en `GW2AR-18` | Uso (%) | Diagnóstico |
|---|---:|---:|---:|---|
| **BSRAM Gowin (`SP`, 18 Kbit)** | **16** (`u_bram.mem0.0.0 .. mem3.0.3`, `BIT_WIDTH=2`) | 46 bloques | **34.8 %** | **BSRAM REAL INFERIDA** (4 bancos × 4 bloques `SP` = 32 KiB; **16/16 con `INIT_RAM_*` no nulos**) |
| **Memoria en LUTs / registros (RAM distribuida)** | **0** (`Number of memories: 0`, sin `RAM16S4` ni registros para `mem0..3`) | — | **0 %** | **La memoria de 32 KiB NO usa LUTs ni DFFs** |
| **LUT1–LUT4** | **2,882** (185 LUT1 + 67 LUT2 + 803 LUT3 + 1827 LUT4) | 20,736 LUT4 | **13.9 %** | Pertenecen a la CPU `FemtoRV32` y muxes de decodificación |
| **MUX2_LUT5..8** | **468** (408 + 47 + 12 + 1) | — | — | Pertenecen a la CPU (decodificación/lectura de `registerFile`) |
| **ALU** | **203** | — | — | Sumadores/contadores de `FemtoRV32` (`PC`, `cycles`, ALU) |
| **Flip-Flops (`DFF`/`DFFE`/`DFFR`/`DFFRE`/`DFFSE`)** | **1,369** (incluye 992 `DFFE` del banco `registerFile[31:0]` de la CPU + 64 regs `status_out`/`status_rdata`) | 15,552 DFF | **8.8 %** | Normal en FemtoRV32; cero DFFs usados para la BSRAM |
| **`check -assert`** | **0 problemas** | — | — | Integridad estructural limpia |

### 4.2 Advertencias Observadas y Análisis

1. **Icarus Verilog:** `warning: Some design elements have no explicit time unit... module FemtoRV32` — se debe a que `rtl/cpu/femtorv32_quark_un_irq.v` no declara `` `timescale `` en su archivo original (se mantiene intacto por regla de no modificar la CPU; sin impacto funcional al estar la lógica 100 % síncrona).
2. **Yosys `gowin/brams_map.v:112` (4 mensajes únicos, 64 ocurrencias):** `Range select out of bounds on signal '\PORT_A_WR_DATA'` — advertencia interna estándar del mapeador de Yosys 0.52 cuando conecta un banco de `BIT_WIDTH=2` sobre el bus genérico de 36 bits del `SP` Gowin; los bits superiores quedan sin usar y `check -assert` confirma 0 problemas.
3. **ABC:** `Warning: The network is combinational.` — mensaje informativo rutinario de ABC sobre subredes puramente combinacionales.

---

## 5. Limitaciones Actuales y Pendientes

- **Place & Route y cierre temporal (`nextpnr-himbaechel` a 40 MHz):** aún no ejecutado (pendiente de instalar entorno Gowin/Pixi en Etapa 8).
- **Prueba física en placa Funnyplaying FPGBC:** pendiente (no se afirma funcionamiento en hardware físico todavía).
- **Siguiente etapa pendiente de autorización:** **Etapa 3 (Implementación y simulación del SoC base)** y **Etapa 4 (Periféricos UART 40 MHz/57600 con FIFO, botones con antirrebote y temporizadores)**.
