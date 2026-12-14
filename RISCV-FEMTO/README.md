# RISCV-FEMTO — Implementación de Consola y Pong sobre FemtoRV32 (FPGA)

Esta carpeta reúne todos los archivos RTL en Verilog, firmware RISC-V (`RV32I`), linker scripts, constraints Gowin, bancos de pruebas de simulación y herramientas de visualización correspondientes al desarrollo sobre procesador **FemtoRV32** en la plataforma **FPGBC**.

---

## Subproyectos Consolidados

Para evitar duplicados manteniendo intacto cada entorno, se distingue claramente la **integración oficial final sobre LiteX** de las **etapas previas de simulación en PC**:

1. **`consola_cart_boot/pong/` *(versión oficial final sobre LiteX — `FPGBC_digital_UN`)*:** Firmware final de Pong ejecutándose sobre el **SoC oficial LiteX** (`FPGBC_digital_UN/soc/FPGBC_unal_target.py`, CPU `FemtoRVIntermissumIRQ` RV32I + IRQ). Reutiliza todos los periféricos oficiales del repositorio madre sin duplicar hardware:
   - **Memoria:** `SiPPSRAM` de **4 MiB** (`--integrated-main-ram-size 0`), necesaria porque el binario completo con HUD `15 × 15`, EEPROM, red y audio ocupa **~21.7 KiB** (el juego inicial solo en C básico pesaba ~13.2–14 KiB y cabía en 16 KiB).
   - **Pantalla (`FPGBC_pantalla`):** controlador oficial `video_scene` (`VideoSceneMIPIDSIPHY`, HUD multi-fila `15 × 15`, 3 sprites `16 × 16`, fondo `24 × 24` RGB888 sobre MIPI DSI `720 × 720`).
   - **Red (`FPGBC_red`):** `Link32Host` (`--link`, UART 8N1 a **38400 baudios** por GB Link, enlazado con `-Wl,--wrap=hal_link_send -Wl,--wrap=hal_link_recv`).
   - **EEPROM (`FPGBC_eeprom`):** `ST24C04` en `0x8045_0000` (pines `23` `SDA` y `24` `SCL`) vía `lib_unal/{eeprom_perfil.h, eeprom_scores.h}` (3 perfiles + tabla `TOP 3`).
   - **Audio (`FPGBC_sonido`):** `AudioAPU` / `TC8002D` (pines `56` `audio_l`, `57` `audio_r`, `58` `amp_sd`; volumen en pines `119` y `121`).
   - **Pruebas automáticas:** [`firmware/consola_cart_boot/pong/pruebas/`](firmware/consola_cart_boot/pong/pruebas/) (`23/23` pruebas).
   - *(La carpeta `rtl/consola_cartucho/` conserva el puente local previo de cartucho `cart_bus_wb.v` anterior a la integración de `CartridgeWB` + `pong.fbi` en `FPGBC_digital_UN`.)*
2. **`pong_soc_dual/` *(versión Verilog standalone para simulaciones en PC — etapa previa)*:** Prototipo autónomo en Verilog (`femtorv32_quark_un_irq.v`, PPU propia `160 × 144`, UART a `57600 baudios` y visualizador GTK/Python) utilizado para simulaciones RTL en PC antes de pasar a las pruebas físicas con el SoC oficial LiteX. **No corresponde al hardware final de la consola.**
3. **`pong_femto_uart/` *(prototipo inicial)*:** Primera adaptación de Pong sobre FemtoRV32 (`main_femto.c`, `hal_femto.c`, `start.S`) con transmisión gráfica por UART y reconstrucción PNG/GIF desde Icarus Verilog.

---

## Estructura de Directorios

| Carpeta | Contenido |
| :--- | :--- |
| [`rtl/`](rtl/) | Módulos Verilog del CPU, memoria, periféricos, PPU, MIPI DSI (`soc_pong_dual/`) y puente Wishbone de cartucho + target LiteX (`consola_cartucho/`). |
| [`firmware/`](firmware/) | Código fuente C/Assembly para las variantes `pong_soc_dual/`, `consola_cart_boot/` y `pong_femto_uart/`. |
| [`linker/`](linker/) | Scripts de enlazado `.ld` (`pong_soc_dual.ld`, `consola_cart_boot.ld`, `consola_cart_test.ld`, `consola_pong.ld`, `pong_femto_bram.ld`). |
| [`scripts/`](scripts/) | `Makefile`, scripts de conversión `.bin -> .hex`, síntesis/grabación Gowin, empaquetado de cartucho y decodificación UART. |
| [`simulacion/`](simulacion/) | Testbenches Verilog, modelos de primitivas Gowin y entorno Verilator/telemetría para simulación RTL. |
| [`constraints/`](constraints/) | Asignación de pines y restricciones temporales para FPGA Gowin ([`fpgbc_gw2ar18.cst`](constraints/fpgbc_gw2ar18.cst), [`fpgbc_gw2ar18.sdc`](constraints/fpgbc_gw2ar18.sdc)). |
| [`herramientas/`](herramientas/) | Visualizador gráfico en Python/GTK de telemetría UART en tiempo real (`visual_uart/`). |

---

## Documentación e Informes Relacionados

Toda la documentación técnica, auditorías, bitácoras y capturas resultantes de las simulaciones se encuentran en `../Investigacion/`:

- **Arquitectura y señales:** [`../Investigacion/01_Arquitectura/02_arquitectura_sistema_pong_riscv.md`](../Investigacion/01_Arquitectura/02_arquitectura_sistema_pong_riscv.md), [`../Investigacion/01_Arquitectura/SENALES_consola_femtorv.md`](../Investigacion/01_Arquitectura/SENALES_consola_femtorv.md), [`../Investigacion/01_Arquitectura/07_guia_programacion_fpgbc.md`](../Investigacion/01_Arquitectura/07_guia_programacion_fpgbc.md)
- **Investigación y auditorías:** [`../Investigacion/02_Investigacion/01_auditoria_tecnica_pong_riscv.md`](../Investigacion/02_Investigacion/01_auditoria_tecnica_pong_riscv.md), [`../Investigacion/02_Investigacion/03_auditoria_hardware_fpgbc.md`](../Investigacion/02_Investigacion/03_auditoria_hardware_fpgbc.md), [`../Investigacion/02_Investigacion/05_auditoria_controlador_mipi.md`](../Investigacion/02_Investigacion/05_auditoria_controlador_mipi.md)
- **Desarrollo e informes:** [`../Investigacion/03_Desarrollo/bitacora_desarrollo_pong_riscv.md`](../Investigacion/03_Desarrollo/bitacora_desarrollo_pong_riscv.md), [`../Investigacion/06_Informes/06_integracion_y_verificacion_pong_riscv.md`](../Investigacion/06_Informes/06_integracion_y_verificacion_pong_riscv.md)
- **Capturas y resultados de simulación:** [`../Investigacion/05_Resultados/pong_riscv_uart/`](../Investigacion/05_Resultados/pong_riscv_uart/) y [`../Investigacion/05_Resultados/pong_femtorv32_sim/`](../Investigacion/05_Resultados/pong_femtorv32_sim/)
