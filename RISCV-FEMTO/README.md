# RISCV-FEMTO — Implementación de Consola y Pong sobre FemtoRV32 (FPGA)

Esta carpeta reúne todos los archivos RTL en Verilog, firmware RISC-V (`RV32I`), linker scripts, constraints Gowin, bancos de pruebas de simulación y herramientas de visualización correspondientes al desarrollo sobre procesador **FemtoRV32** en la plataforma **FPGBC**.

---

## Subproyectos Consolidados

Para evitar duplicados manteniendo intacto cada entorno, los archivos se organizan por etapa/variante dentro de las carpetas estándar:

1. **`pong_soc_dual/`**: SoC autónomo para **dos placas Funnyplaying FPGBC** (`GW2AR-LV18EQ144PC8/I7`), PPU hardware 160×144, controlador MIPI DSI 720×720, CPU `femtorv32_quark_un_irq.v` con 32 KiB BSRAM interna y enlace UART por puerto GB Link (con telemetría y visualizador GTK/Python).
2. **`consola_cartucho/` / `consola_cart_boot/`**: Extensión del SoC oficial LiteX (`FPGBC_digital_UN`) con puente Wishbone hacia el cartucho EverSave MBC5 (`cart_bus_wb.v`, `cart_boot.S`, empaquetado de cartucho y HAL `hal_scene.c`).
3. **`pong_femto_uart/`**: Adaptación inicial de Pong sobre FemtoRV32 (`main_femto.c`, `hal_femto.c`, `start.S`) con transmisión gráfica por UART y reconstrucción PNG/GIF desde Icarus Verilog.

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
