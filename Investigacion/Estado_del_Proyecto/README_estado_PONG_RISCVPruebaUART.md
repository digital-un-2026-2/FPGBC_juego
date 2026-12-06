# PONG_RISCV — Pong Dual-FPGA sobre FemtoRV32 en Funnyplaying FPGBC

Proyecto independiente de desarrollo e integración del videojuego **Pong para 2 jugadores** ejecutándose directamente sobre **dos consolas Funnyplaying FPGBC** (`Gowin GW2AR-LV18EQ144PC8/I7`, reloj 40 MHz) con procesador **FemtoRV32 (`femtorv32_quark_un_irq.v`)** y comunicación **UART 57600 8N1** maestro-esclavo por el puerto **GB Link**.

## Especificaciones Aprobadas

| Parámetro | Configuración aprobada |
|---|---|
| **Placa física** | Funnyplaying FPGBC (`GW2AR-LV18EQ144PC8/I7`, eLQFP144P, Gowin Arora II) |
| **Procesador** | `femtorv32_quark_un_irq.v` (RV32I + Zicsr + MRET, bus nativo de 1 ciclo) |
| **Arquitectura SoC** | Standalone en Verilog (`pong_soc.v`), autónomo sin PC ni LiteX |
| **Memoria principal** | **32 KiB** BSRAM interna (`8192 × 32 bits`, `0x0000_0000–0x0000_7FFF`) |
| **Reloj del sistema** | **40 MHz** (`Pin 11`, `T = 25 ns`) |
| **Comunicación 2-FPGA** | UART **57600 8N1** en GB Link (`TXD=Pin 27`, `RXD=Pin 28`, `link_oe=Pin 29=0`, sin VCC entre placas) |
| **Protocolo 1 VS 1** | Maestro-Esclavo autoritativo (`link.c` + `game.c` de `pongv1.9`) |
| **Video** | PPU lógica hardware `160 × 144` (`VIDEO.md`) desacoplada del backend MIPI DSI |
| **Audio** | Diferido hasta identificar el pin físico del amplificador `TC8002D` |

## Estructura del Proyecto

```
PONG_RISCV/
├── docs/              # Auditorias, arquitectura y bitacora tecnica
├── rtl/
│   ├── cpu/           # femtorv32_quark_un_irq.v (copia verificada)
│   ├── memory/        # BSRAM interna 32 KiB (4 bancos de 8 bits)
│   ├── uart/          # UART 40 MHz / 57600 8N1 con FIFOs RX/TX
│   ├── peripherals/   # Botones FPGBC con antirrebote, timer/sistema
│   ├── video/         # PPU 160x144 (VIDEO.md) + backends desacoplados
│   └── soc/           # pong_soc.v y top-level FPGBC
├── firmware/
│   ├── common/        # Nucleo original Pong (pongv1.9) + crt0.S + linker.ld + hal_soc.c
│   ├── tests/         # Firmwares minimos de prueba por etapa
│   ├── player1/       # Configuracion especifica J1 (si aplica)
│   └── player2/       # Configuracion especifica J2 (si aplica)
├── simulation/
│   ├── testbenches/   # Testbenches unitarios, SoC y dual-FPGA
│   └── results/       # Capturas .vcd / .ppm / logs de verificacion
├── scripts/           # Conversores bin->hex y utilidades de verificacion
├── constraints/       # fpgbc_gw2ar18.cst y fpgbc_gw2ar18.sdc
├── build/             # Salidas de compilacion (no versionado)
└── Makefile           # Flujo reproducible de compilacion y pruebas
```

## Documentación Técnica

- [01_auditoria_tecnica.md](docs/01_auditoria_tecnica.md)
- [02_arquitectura_sistema.md](docs/02_arquitectura_sistema.md)
- [03_auditoria_hardware_fpgbc.md](docs/03_auditoria_hardware_fpgbc.md)
- [04_etapa2_cpu_memoria.md](docs/04_etapa2_cpu_memoria.md)
- [05_auditoria_controlador_mipi.md](docs/05_auditoria_controlador_mipi.md)
- [06_integracion_y_verificacion.md](docs/06_integracion_y_verificacion.md)
- [07_guia_programacion_fpgbc.md](docs/07_guia_programacion_fpgbc.md)
- [08_simulacion_visual_uart.md](docs/08_simulacion_visual_uart.md)
- [bitacora_desarrollo.md](docs/bitacora_desarrollo.md)

## Estado por Etapas de Implementación

1. **Estructura definitiva y preparación de fuentes** — Completada y verificada (`make stage1-verify`)
2. **Integración de CPU y memoria (32 KiB BSRAM)** — Completada y verificada (`make stage2-verify`: simulación 40 MHz + síntesis Yosys GW2A con `16` `SP`)
3. **Implementación y simulación del SoC mínimo** — Completada y verificada (`make stage3-verify`: `tb_soc_base` + síntesis GW2A `pong_soc`)
4. **Periféricos UART, botones y temporizadores** — Completada y verificada (`make stage4-verify`: `tb_uart`, `tb_buttons`, `tb_timer_sys`)
5. **Adaptación y compilación del firmware original de Pong** — Completada y verificada (`make stage5-verify`: `player1` 8,508 B y `player2` 8,556 B, 0 warnings)
6. **Implementación de la PPU 160×144 y controlador MIPI DSI 720×720** — Completada y verificada (`make stage6-verify`: `tb_ppu`, `tb_pong_mipi_full` con 18 LPDT + 743 líneas HS y 720/720 CRC16 OK, `verify_ppm.py`)
7. **Integración de dos FPGA y simulación de jugabilidad 1P / 1 VS 1 UART** — Completada y verificada (`make stage7-verify`: `tb_pong_single` y `tb_dual_fpga` @ 57600 baudios)
8. **Síntesis GW2A (J1 y J2), restricciones físicas y preparación de despliegue** — Verificada hasta netlist JSON + auditoría de pines/bancos (`make stage8-verify`). Place & Route (`.fs`) con `nextpnr-himbaechel`/`gowin_pack` y prueba en hardware físico **pendientes** de instalar OSS CAD Suite y conectar dos consolas FPGBC.

## Simulación en Tiempo Real y Visualizador Python Fiel al Diseño Original (`57600 8N1`)

```bash
make run-visual                     # Por defecto (menu): inicio interactivo en el menú original "P O N G / FPGBC"
make run-visual VISUAL_MODE=dual    # Demo continua 2 jugadores Dual-FPGA (1 VS 1 CABLE por UART 57600)
make run-visual VISUAL_MODE=single  # Demo continua 1 Jugador contra la IA interna del firmware
make run-visual VISUAL_MODE=dual VISUAL_SRC=1  # Observar telemetría desde FPGBC #2
make visual-sim                     # Solo simulador RTL + PTY (depuración)
make visual-gui PORT=/dev/pts/N     # Conectar solo visualizador Python al PTY
make visual-test                    # Suite automatizada: Icarus + protocolo v2 + menús/modos + dual-FPGA
```

## Flujo de Verificación Rápida

```bash
make verify-fast   # Ejecuta etapas 1, 2, 4, 3, 5, 6, 8 y visual-test
make stage7-verify # Ejecuta simulación completa de jugabilidad 1P y dual-FPGA UART en Icarus
make verify-all    # Suite completa de todas las etapas (1..8 + visual-test)
```
