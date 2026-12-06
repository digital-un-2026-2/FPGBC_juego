# Simulación RTL en Tiempo Real y Visualizador Python Fiel al Diseño Original (`57600 8N1`)

Este documento describe la arquitectura, el protocolo binario de telemetría **`PONG-UART-TLM v2`**, la interfaz UART virtual en Linux (PTY), el renderizador PPU fiel a `pongv1.9` (`GTK 3.0 + Cairo + pyserial`) y la auditoría comparativa frente a `FPGBC_LAUNCHER_ACTUALIZADO.gb` implementados en `/home/danielu/Documentos/PONG_RISCVPruebaUART`.

---

## 1. Principio de Diseño y Separación del Hardware Final

- **Hardware físico intacto:** No se modificó ninguno de los módulos de producción (`rtl/cpu/femtorv32_quark_un_irq.v`, `rtl/memory/bram_32k.v`, `rtl/uart/*`, `rtl/peripherals/*`, `rtl/video/{perip_ppu.v,ppu_mipi_adapter.v,mipi/*}`, `rtl/soc/{pong_soc.v,pong_fpgbc_top.v}`), el firmware Pong (`firmware/common/*`, `firmware/player1/*`, `firmware/player2/*`) ni las restricciones (`constraints/*`). Verificado por `diff -qr` 100 % idéntico contra `/home/danielu/Documentos/PONG_RISCV/`.
- **Instrumentación exclusiva de simulación:** Toda la lógica de observación y telemetría reside en `simulation/telemetry/` y `visual/`. El top físico `pong_fpgbc_top.v` y la síntesis Gowin GW2A (`make stage8-verify`) no instancian ni dependen de ninguno de estos módulos (`0` LUTs y `0` BSRAMs adicionales en el hardware final).
- **Enlace GB Link preservado:** Las dos consolas simuladas (`FPGBC #1` y `FPGBC #2`) se comunican entre sí usando el protocolo y los módulos UART reales del proyecto (`57600 8N1`, `uart_tx1 <-> uart_rx2`, `uart_tx2 <-> uart_rx1`, `link_oe1 = link_oe2 = 0`). La telemetría hacia Python usa un canal serie dedicado e independiente (`uart_core` @ `40 MHz / 57600 8N1`) para no alterar ni interferir con el protocolo entre jugadores (`link.c`).
- **Cero lógica simulada en Python:** Python no genera menús, ni textos, ni reglas, ni movimientos artificiales. Reconstruye la pantalla `160×144` píxel a píxel a partir de los **42 tiles 2bpp reales** (`TILE_RAM`), el **mapa de fondo real** (`BG_MAP` `20×18`) y los **sprites reales** (`OAM`) escritos por el FemtoRV32 ejecutando el firmware Pong original y transmitidos por UART virtual a `57600 8N1`.
- **Estado de hardware físico:** Esta herramienta corresponde a **simulación RTL y visualización en Ubuntu**. Las pruebas sobre placas FPGBC físicas y la UART física siguen pendientes hasta contar con hardware conectado y herramientas de Place & Route (`nextpnr-himbaechel`, `gowin_pack`, `openFPGALoader`).

---

## 2. Arquitectura del Pipeline en Tiempo Real (`PONG-UART-TLM v2`)

```
┌───────────────────────────────────────────────────────────────────────────┐
│ pong_sim_dual_top.v (Verilator 5.032 -O3 @ 40 MHz RTL)                    │
│                                                                           │
│  ┌──────────────────────┐  GB Link UART 57600 8N1  ┌────────────────────┐ │
│  │ FPGBC #1 (player1)   │ ◄──────────────────────► │ FPGBC #2 (player2) │ │
│  │ FemtoRV32 + 32KiB +  │  (uart_tx <-> uart_rx,   │ FemtoRV32 + 32KiB  │ │
│  │ perip_uart + perip_  │   link_oe = 0 fijo)      │ + perip_ppu        │ │
│  │ ppu (bus MMIO PPU)   │                          │ (bus MMIO PPU)     │ │
│  └──────────┬───────────┘                          └────────┬───────────┘ │
│             ▼ (bus pasivo VRAM)                             ▼             │
│  sim_ppu_snoop #1 (TILE_RAM+BG_MAP+OAM)     sim_ppu_snoop #2 (VRAM+OAM)   │
│             └───────────────► MUX Fuente (1/2) ◄────────────┘             │
│                                     │                                     │
│                                     ▼                                     │
│          sim_uart_telemetry (PONG-UART-TLM v2 sobre uart_core 57600)      │
└─────────────────────────────────────┬─────────────────────────────────────┘
                                      │ telem_uart_tx (onda serial 8N1)
                                      ▼
              sim_main.cpp (SoftUartRx 57600 8N1 + POSIX PTY)
                                      │
                       /dev/pts/N (termios 57600 8N1)
                                      │
                                      ▼
   visual/pong_viewer.py (pyserial + PpuFrameBuffer 160x144 + GTK3/Cairo)
```

### Espejo Pasivo de VRAM Real (`simulation/telemetry/sim_ppu_snoop.v`)

El monitor pasivo escucha únicamente las escrituras reales del bus MMIO `0x0050_0000` entre `pong_soc` y `perip_ppu`:
- **`TILE_RAM` (`0x000..0x3FF`):** Captura los 64 slots de 16 bytes 2bpp (42 tiles originales cargados por `tiles.c`: vacío, sólido, muro, red punteada, bola redondeada `TILE_BALL`, dígitos `0–9`, letras `A–Z` y cursor `▶`), registrando una máscara `tile_dirty_o[63:0]` por cambios reales.
- **`BG_MAP` (`0x400..0x7FF`):** Captura la rejilla visible `20×18` tiles (`filas 0..17, columnas 0..19`), marcando `bg_dirty_o[17:0]` solo cuando cambia al menos un byte respecto al contenido previo y publicando los deltas de forma atómica en el flanco de `hal_frame()`.
- **`OAM` (`0x800..0x83F`):** Extrae `OAM[0]` (`P1`, 4 sprites apilados `8×32`), `OAM[4]` (`P2`, 4 sprites `8×32`), `OAM[8]` (`BALL`, `8×8`), visibilidad y efecto shake.
- **Tráfico GB Link:** Dos receptores pasivos `uart_core` (`57600 8N1`) cuentan los bytes reales intercambiados entre `FPGBC #1` y `FPGBC #2`.

---

## 3. Apariencia Original y Auditoría vs `FPGBC_LAUNCHER_ACTUALIZADO.gb`

### Paleta y Composición Píxel a Píxel (exacta a `pongv1.9/hal_pc.c` y `VIDEO.md`)

`PpuFrameBuffer` (`visual/pong_viewer.py`) replica la canalización exacta de `hal_pc.c` (`render()`) a resolución nativa `160×144`, escalada exactamente `4×` (`640×576`) con filtro `cairo.FILTER_NEAREST` sobre marco negro `#000000`:

| Índice 2bpp | RGB (`hal_pc.c`) | Hex | Uso real en `tiles.c` / `game.c` |
|---:|---|---|---|
| `0` | `(224, 248, 208)` | `#E0F8D0` | Fondo de pantalla / color transparente en sprites OAM |
| `1` | `(136, 192, 112)` | `#88C070` | Tono medio DMG (reservado paleta Game Boy) |
| `2` | `( 52, 104,  86)` | `#346856` | Muros superior e inferior (`TILE_WALL`) |
| `3` | `(  8,  24,  32)` | `#081820` | Paletas (`TILE_SOLID`), pelota redondeada (`TILE_BALL`), red (`TILE_NET`), tipografía `0–9`/`A–Z`, cursor `▶` |

### Comparativa Verificada: Firmware RV32I (`pongv1.9`) vs `FPGBC_LAUNCHER_ACTUALIZADO.gb`

Se inspeccionó directamente la ROM de referencia `FPGBC_LAUNCHER_ACTUALIZADO.gb` (`65,536` bytes, cabecera `FPGBC_GAME`, DMG `BGP = 0xE4`):

| Elemento / Pantalla | En `FPGBC_LAUNCHER_ACTUALIZADO.gb` | En nuestro firmware RV32I + visualizador UART | Estado |
|---|---|---|---|
| Paleta DMG 4 tonos (`BGP=0xE4`) | Verde clásico Game Boy | `#E0F8D0 / #88C070 / #346856 / #081820` | **Idéntico** |
| Tiles 8×8 2bpp (`TILE_BALL` en `0x1b48`) | `3C 3C 7E 7E FF ... 3C 3C` | Exactamente los mismos 42 tiles de `tiles.c` recibidos por UART | **Idéntico byte a byte** |
| Menú principal Pong (`P O N G / FPGBC`) | `CONTRA IA` / `1 VS 1` + pelota demo | Reconstruido desde `BG_MAP` + `OAM` real | **Idéntico** |
| Submenú `CONTRA LA IA` | `FACIL` / `NORMAL` / `DIFICIL` (`START JUGAR`, `SELECT VOLVER`) | 100 % operativo y navegable por teclado | **Idéntico** |
| Submenú `1 VS 1` | `LOCAL` / `CABLE` (`START JUGAR`, `SELECT VOLVER`) | 100 % operativo (`LOCAL` con `J1`/`J2` y `CABLE` dual-FPGA) | **Idéntico** |
| Pantalla `CONECTANDO` | `1 VS 1 / CONECTANDO / UNE LAS CONSOLAS / CON EL CABLE / SELECT CANCELA` | Reconstruido desde `BG_MAP` durante handshake UART | **Idéntico** |
| Pantalla de juego + indicador `"TU"` | Muros, red, marcador, `"TU"` sobre lado propio en cable, `J1`/`J2` en local | Reconstruido desde `BG_MAP` + `OAM` real | **Idéntico** |
| `PAUSA` / `SIN CONEXION` / Fin de partida | `PAUSA`, `SIN CONEXION / REVISA EL CABLE`, `GANASTE / PERDISTE / GANA J1 / GANA J2`, `START OTRA / SELECT MENU` | Reconstruido desde `BG_MAP` real del firmware | **Idéntico** |
| Lanzador multijuego (`MARIO`, `SPACE INVADERS`, `ARKANOID` / `BREAKOUT ARCADE`) y pie `START ENTRAR / SELECT SALIR` | Presente solo en la ROM GB multijuego para salir al menú de juegos | **No existe en el firmware Pong RV32I** (`pongv1.9` es Pong standalone con pie `"PULSA START"`) | **No simulado en Python** (documentado) |

---

## 4. Especificación del Protocolo Binario `PONG-UART-TLM v2`

- **Capa física virtual:** Pseudo-terminal Linux (`/dev/pts/N`) configurado vía `termios` y `pyserial` a **57600 baudios, `8N1`**, modo raw.
- **Prioridad de transmisión en `sim_uart_telemetry.v`:** `1) PKT_TILE` -> `2) PKT_BG_ROW` -> `3) PKT_STATE`. Durante `ST_PLAY` normal sin cambios de texto ni tiles, el canal transmite únicamente paquetes `PKT_STATE` (22 B/cuadro). Al arranque se envían los 42 tiles (~1,008 B) y en cada transición de pantalla solo las filas `BG_MAP` que cambiaron.
- **Formato común:** `0xAA | 0x55 | PKT_ID | VER(0x02) | LEN | PAYLOAD[LEN] | CRC16_LE` (`CRC-16/CCITT-FALSE`, `poly=0x1021`, `init=0xFFFF` sobre `PKT_ID .. PAYLOAD[LEN-1]`).

| `PKT_ID` | Nombre | `LEN` | Total | Payload |
|---|---|---:|---:|---|
| `0x10` | `PKT_STATE` | `15` | `22 B` | `src_flags`, `game_state`, `vis_flags`, `p1_x`, `p1_y`, `p2_x`, `p2_y`, `ball_x_b32`, `ball_y_b32`, `dims_pack (0x8A)`, `scores`, `frame_seq (u16 LE)`, `link_rx_cnt`, `link_tx_cnt` |
| `0x11` | `PKT_TILE` | `17` | `24 B` | `tile_idx (0..63)` + `16 B` de datos 2bpp originales del tile (`TILE_RAM`) |
| `0x12` | `PKT_BG_ROW` | `21` o `1` | `28 B` o `8 B` | Si la fila no está vacía: `row_idx (0..17)` + `20 B` de índices de tile (`col 0..19`). Si está completamente vacía: `row_idx \| 0x80` (`LEN=1`, `8 B`) |

### Sincronización y Recuperación ante Errores

`TelemetryStreamParser` (`visual/protocol.py`) opera sobre un buffer deslizante:
1. Localiza `0xAA 0x55` contabilizando `resync_bytes`.
2. Valida `VER == 0x02` y la tupla `(PKT_ID, LEN)` permitida (`(0x10, 15)`, `(0x11, 17)`, `(0x12, 21)`, `(0x12, 1)`).
3. Verifica `CRC-16/CCITT-FALSE`. Ante cualquier error de CRC o paquete truncado, descarta `1` byte, incrementa `crc_errors` y se resincroniza en la siguiente trama íntegra.
4. Si transcurren más de `1.8 s` sin paquetes válidos, la ventana muestra el aviso **PERDIDA DE COMUNICACION UART** sin bloquearse y se recupera automáticamente al restablecerse el flujo.

### Canal Inverso de Control (GUI -> Simulador por el mismo PTY)

Tramas de 4 bytes: `0xC3 | CMD | ARG | (CMD ^ ARG ^ 0x5A)`:
- `0x01`/`0x02`: máscara manual de botones `btn1_n` / `btn2_n` (`UP=0x01, DOWN=0x02, A=0x10, B=0x20, START=0x40, SELECT=0x80`).
- `0x03`: modo automático (`0 = OFF / Manual interactivo`, `1 = Auto-Demo Dual-FPGA`, `2 = Auto-Demo 1P IA`).
- `0x04`: cambiar fuente de telemetría en caliente (`0 = FPGBC #1`, `1 = FPGBC #2`, disparando resincronización automática de `BG_MAP`).
- `0x05`: conectar (`1`) o cortar (`0`) el cable GB Link entre ambas FPGA.
- `0x06`: inyectar corrupción de `ARG` paquetes `PKT_STATE` sobre el PTY (verifica rechazo CRC y recuperación en vivo).
- `0x07`: reiniciar (`resetn`) ambas consolas FPGA.
- `0x08`: `CMD_SYNC_VRAM` (`ARG=0`: reenviar las 18 filas `BG_MAP`; `ARG=1`: reenviar todos los tiles `TILE_RAM` escritos + las 18 filas `BG_MAP`, utilizado automáticamente al conectar el visualizador).

---

## 5. Controles de Teclado y Comandos de Ejecución

### Controles en la Ventana GTK 3.0
- **FPGBC #1 (Jugador 1 / Navegación de menús):** `↑/↓` o `W/S` (mover cursor / paleta J1), `Enter` o `Espacio` (`START` / confirmar / sacar / pausar), `Esc` o `BackSpace` (`SELECT` / volver / menú).
- **Jugador 2 en `1 VS 1 LOCAL` (sobre FPGBC #1):** `Z` (`BTN_A` = subir J2) y `X` (`BTN_B` = bajar J2), exactamente igual que `game.c`.
- **FPGBC #2 manual en `1 VS 1 CABLE`:** `I/K` (`UP/DOWN`), `O` (`START`), `U` (`SELECT`). Si no se pulsan teclas manuales de J2 en modo interactivo (`menu`), al entrar FPGBC #1 en `CONECTANDO`, FPGBC #2 navega automáticamente a `1 VS 1 -> CABLE` para completar el handshake UART 57600 y mueve su paleta durante la partida.

### Comandos desde `/home/danielu/Documentos/PONG_RISCVPruebaUART`

```bash
# Modo por defecto: inicio interactivo en el menú original ("P O N G / FPGBC")
make run-visual

# Demo continua Dual-FPGA (1 VS 1 CABLE automático entre ambas FPGA)
make run-visual VISUAL_MODE=dual

# Demo continua 1 Jugador contra la IA interna del firmware
make run-visual VISUAL_MODE=single

# Observar la segunda consola (FPGBC #2)
make run-visual VISUAL_MODE=dual VISUAL_SRC=1

# Ejecución separada (depuración)
make visual-sim                  # Terminal 1: lanza Verilator + PTY /dev/pts/N
make visual-gui PORT=/dev/pts/1  # Terminal 2: conecta solo el visualizador GTK3

# Suite completa de pruebas automatizadas (Icarus + protocolo v2 + menús/modos + dual-FPGA)
make visual-test
```

---

## 6. Resultados de Verificación Observados

| Prueba | Resultado | Evidencia / Métricas verificadas |
|---|---|---|
| `tb_uart_telemetry.v` (Icarus Verilog) | **PASS** | `6` paquetes `PONG-UART-TLM v2` (`TILE_BALL = 3C 3C 7E 7E FF FF ...` exacto, `BG_ROW` y `STATE`, CRC-16 OK) por `uart_core` @ `57600 8N1` (`simulation/results/tb_uart_telemetry.log`) |
| `test_protocol_unit` (`visual/test_uart_protocol.py`) | **PASS** | Validación `STATE` (22 B), `TILE` (24 B), `BG_ROW` (28 B y 8 B), rechazo CRC-16, truncado y resincronización |
| `test_pty_loopback_57600` (`pyserial` + `/dev/pts/1`) | **PASS** | `3/3` tipos v2 entregados a `57600 8N1`, `1` error CRC inyectado rechazado y recuperado |
| `test_rtl_menus_and_modes` (Verilator + PTY `57600`) | **PASS** | **`42/42` tiles originales** recibidos por UART; verificados menú principal (`CONTRA IA` / `1 VS 1`), `CONTRA LA IA` (`FACIL` / `NORMAL` / `DIFICIL`), partida 1P, `PAUSA`, `1 VS 1` (`LOCAL` con `J1`/`J2` + `BTN_A`, `CONECTANDO` y `CABLE` con handshake real `rol=MAESTRO (J1)` y `"TU"`); **8 capturas PNG fieles** (`simulation/results/screen_01_menu_principal.png` .. `screen_08_1vs1_cable.png`) |
| `test_rtl_dual_fpga_live` (Verilator + PTY `57600`) | **PASS** | `560` cuadros `STATE` (`701` paquetes v2 en `46.48 s`, `704` cuadros RTL @ `15.14 FPS`, `112,805,627` ciclos, `15,698` bytes UART con `uart_err=0`), `42/42` tiles, fuentes `[0, 1]`, roles `[0, 2, 3]`, `483` posiciones de pelota, `5/10` rebotes X/Y, `41/38` posiciones P1/P2, `max_score_sum=3`, `3` errores CRC inyectados y recuperados, `SIN_CONEXION=True` (`screen_09_sin_conexion.png`), `link_oe_err=0`, `bus_faults=0` |
| Ventana en vivo GTK 3.0 (`uart_bridge.py` + `pong_viewer.py`) | **PASS** | `--mode menu` (`rc=0`, `15.39 FPS`, `42/42` tiles, `live_gui_menu.png`) y `--mode dual` (`rc=0`, `15.07 FPS`, `42/42` tiles, marcador `0-1`, `live_gui_dual.png`); `0` errores UART y cierre limpio |
| Regresión síntesis FPGA (`make stage8-verify`) + `diff -qr` | **PASS** | `pong_fpgbc_top` sin cambios (`19/46` BSRAMs, `28/28` pines 1:1, `INIT_RAM P1!=P2`); `rtl/`, `firmware/` y `constraints/` 100 % idénticos a `/home/danielu/Documentos/PONG_RISCV/` |
