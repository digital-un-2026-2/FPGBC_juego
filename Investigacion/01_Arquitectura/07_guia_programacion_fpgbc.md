# Guía de Programación Física en Funnyplaying FPGBC (`GW2AR-LV18EQ144PC8/I7`)

Esta guía describe el procedimiento reproducible para generar los bitstreams (`.fs`) de **Jugador 1 (`player1`)** y **Jugador 2 (`player2`)**, programar dos consolas **Funnyplaying FPGBC**, interconectarlas mediante el cable **GB Link UART**, y ejecutar la lista de verificación de puesta en marcha física.

> **Estado actual en este entorno Ubuntu:**
> - **Herramientas instaladas y verificadas:** `riscv64-unknown-elf-gcc 14.2.0`, `yosys 0.52`, `iverilog 12.0`, `vvp 12.0`, `python3 3.14.4`, `make`, `git`.
> - **Herramientas NO instaladas en este entorno:** `nextpnr-himbaechel`, `gowin_pack` (`apycula >= 0.36`) y `openFPGALoader`.
> - En consecuencia, los archivos sintetizados JSON (`build/synth_player1/pong_fpgbc_player1.json` y `build/synth_player2/pong_fpgbc_player2.json`) y las restricciones físicas están verificados, mientras que el Place & Route final (`.fs`) y la programación/prueba sobre placas FPGBC reales quedan pendientes hasta instalar dichas herramientas y conectar el hardware físico.

---

## 1. Requisitos de Toolchain (OSS CAD Suite / Apicula >= 0.36)

1. Descarga e instala la distribución **OSS CAD Suite** (que incluye `yosys`, `nextpnr-himbaechel`, `gowin_pack`/Apicula y `openFPGALoader`):
   ```bash
   # Ejemplo en Ubuntu x86_64
   mkdir -p ~/tools && cd ~/tools
   # Extraer el tarball de OSS CAD Suite en ~/tools/oss-cad-suite
   export PATH="$HOME/tools/oss-cad-suite/bin:$PATH"
   ```
2. Verifica que las herramientas estén en `PATH` y comprueba la versión de Apicula:
   ```bash
   yosys -V
   nextpnr-himbaechel --version
   python3 -c "import importlib.metadata as m; print('apycula:', m.version('apycula'))"
   openFPGALoader --version
   ```
   - **Nota sobre Apicula (`0.32` vs `>= 0.36`):** El perfil eléctrico mixto del Banco 1 (`HS_*` en `LVDS25` compartido con `global_rst_n` Pin `120` en `LVCMOS25 PULL_MODE=UP`) y el Banco 0 (`LP_*` en `LVCMOS12`) requiere **Apicula >= 0.36** de forma nativa (en Apicula `0.32` se requería parchar `gowin_pack.place()`, véase `docs/05_auditoria_controlador_mipi.md`).
   - **Nota sobre `nextpnr-himbaechel`:** Debe invocarse con `--vopt disable_gp_clock_routing` para preservar la fase del reloj MIPI HS sobre IOLOGIC local.
   - **Nota sobre Yosys:** **NO** pasar `-nobram`, para mantener las 19 BSRAMs (`16 SP` de CPU 32 KiB + `2 DPX9B` de PPU + `1 SPX9` de `init_mem`) fuera de la tela de LUTs.

---

## 2. Generación de Bitstreams Diferenciados (FPGBC #1 y FPGBC #2)

Desde la raíz del repositorio (`~/Documentos/PONG_RISCV/`):

```bash
# Construir J1, J2 o ambos:
./scripts/build_bitstream.sh both
```

Esto ejecuta de forma automática:
1. Compilación de firmware bare-metal con `PLAYER_ID=1` (`build/player1/`) y `PLAYER_ID=2` (`build/player2/`), produciendo bancos BSRAM distintos (`pong_player1_b[0..3].hex` vs `pong_player2_b[0..3].hex`).
2. Generación de `build/mipi/init_mem_table.vh` desde `rtl/video/mipi/init_sequencer/init_mem.hex`.
3. Síntesis Yosys GW2A (`synth_gowin -family gw2a -top pong_fpgbc_top`) inyectando el firmware de cada jugador mediante `chparam`.
4. Place & Route con `nextpnr-himbaechel --device GW2AR-LV18EQ144PC8/I7 --vopt family=GW2A-18C --vopt disable_gp_clock_routing --vopt cst=constraints/fpgbc_gw2ar18.cst --sdc constraints/fpgbc_gw2ar18.sdc`.
5. Empaquetado con `gowin_pack -d GW2A-18C` en:
   - `build/synth_player1/pong_fpgbc_player1.fs` (Consola #1)
   - `build/synth_player2/pong_fpgbc_player2.fs` (Consola #2)

Antes de generar el `.fs`, puedes auditar pines y recursos offline en cualquier momento con:
```bash
make stage8-verify
```

---

## 3. Programación de Ambas Consolas FPGBC (`FT232RL`)

El programador JTAG de la FPGBC utiliza un adaptador USB **FT232RL** con mapeo bit-bang `--pins TXD:CTS:RTS:RXD` hacia los puntos JTAG de la placa.

### Consola #1 (`player1`)
```bash
# Prueba rápida en SRAM volátil (se borra al apagar):
./scripts/flash_fpgbc.sh player1 ram

# Escritura persistente en Flash SPI externa (Winbond W25Q16):
./scripts/flash_fpgbc.sh player1 flash
```

### Consola #2 (`player2`)
```bash
# Prueba rápida en SRAM volátil:
./scripts/flash_fpgbc.sh player2 ram

# Escritura persistente en Flash SPI externa (Winbond W25Q16):
./scripts/flash_fpgbc.sh player2 flash
```

*(Asegúrate de programar `player1` en una consola y `player2` en la otra para conservar el desfase determinista inicial `PLAYER_ID` en `hal_soc.c`.)*

---

## 4. Cableado Físico GB Link Entre Dos Consolas FPGBC

La comunicación UART a **57600 baudios 8N1** usa 3 hilos entre los puertos GB Link de ambas placas:

```
  FPGBC #1 (J1)                          FPGBC #2 (J2)
  ─────────────────────                  ─────────────────────
  TXD (Pin 27 -> SI #3) ───────────────> RXD (Pin 28 <- SO #2)
  RXD (Pin 28 <- SO #2) <─────────────── TXD (Pin 27 -> SI #3)
  GND (Pin 6 GB Link)   ───────────────  GND (Pin 6 GB Link)

  Pin 1 (VCC)           ── X (NO CONECTAR) X ──  Pin 1 (VCC)
  link_oe (Pin 29) = 0 fijo en ambas FPGA (TT5 deshabilitado en SC/Pin 30)
```

> **Advertencia eléctrica crítica:**
> - **NO conectar el Pin 1 (VCC)** entre las dos placas FPGBC para evitar conflictos entre sus reguladores/baterías de alimentación.
> - **NO habilitar `link_oe` (Pin 29 permanece fijo en `0`):** el buffer bidireccional `TT5` queda en alta impedancia sobre `SC` (`Pin 30`).

---

## 5. Lista de Verificación en Hardware Físico (Pendiente de Placas)

Una vez programadas ambas consolas físicas, verificar en orden:

1. **Encendido y LCD individual (J1 y J2 por separado):**
   - [ ] A los ~300 ms tras liberar reset, `panel_ctrl_out` (Pin 26) emite el pulso de 200 µs y la secuencia LP/LPDT inicializa el LCD sin errores visuales.
   - [ ] El backlight enciende (`Pin 46 = 1`, `Pin 47 = 0`) solo tras concluir la inicialización MIPI.
   - [ ] Se muestra la pantalla de título `P O N G / FPGBC` centrada en `640×576` dentro del panel `720×720`, sin artefactos en los bordes (`40 px` izq/der, `72 px` sup/inf) y con la bola demo rebotando a 60 Hz.
2. **Controles y reset:**
   - [ ] `UP`, `DOWN`, `START` y `SELECT` navegan por `CONTRA IA -> NORMAL` y mueven la paleta sin rebotes espurios.
   - [ ] El botón físico de volumen/reset (`Pin 120`, `global_rst_n`, activo en bajo) reinicia limpiamente CPU + MIPI + backlight.
3. **Modo 1 Jugador (`CONTRA IA`):**
   - [ ] Saque con `START`, colisión bola-paleta, rebote en paredes, incremento de marcador (`0..7`), `PAUSA`/`SELECT MENU`.
4. **Modo 2 Jugadores (`1 VS 1 -> CABLE`) con cable GB Link de 3 hilos:**
   - [ ] Ambas consolas muestran `CONECTANDO` y negocian automáticamente roles (`TU` arriba a la izquierda en el Maestro, arriba a la derecha en el Esclavo).
   - [ ] El movimiento de raqueta en el Esclavo se refleja en tiempo real en ambas pantallas y la bola se mantiene sincronizada sin saltos.
   - [ ] Pausa/reanudación iniciada por cualquiera de los dos jugadores afecta a ambas pantallas.
   - [ ] Al desconectar físicamente el cable durante la partida, transcurridos ~2 segundos (`120` cuadros) ambas pantallas muestran `SIN CONEXION / REVISA EL CABLE`.
5. **Audio (`TC8002D`):** Diferido en esta versión hasta identificar y validar el pin físico del amplificador en PCB.
