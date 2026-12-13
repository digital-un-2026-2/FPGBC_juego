# FPGBC Pong RISC-V + Persistencia EEPROM ST24C04 (Hardware Físico Verificado)

Implementación completa, autocontenida y verificada en **FPGA física Funnyplaying FPGBC (`Gowin GW2AR-LV18EQ144PC8/I7 @ 40 MHz`)** del videojuego **Pong** ejecutándose sobre el procesador **FemtoRV32 (RV32I)** con controlador maestro I2C (`perip_i2c.v`) conectado a la EEPROM externa **ST24C04** (512 bytes) para persistencia multi-usuario de nombres y victorias.

> **Documento técnico principal (especificación completa de comunicaciones, protocolos, registros, pruebas y evidencia física):**  
> **[`COMUNICACION_PONG_EEPROM.md`](COMUNICACION_PONG_EEPROM.md)**

---

## Evidencia Física en Consola FPGBC

![Pong con persistencia EEPROM ejecutándose físicamente en consola FPGBC](evidencias/fpgbc_pong_eeprom_fisico.jpg)

---

## Estructura de la Carpeta

| Carpeta / Archivo | Contenido |
|---|---|
| [`COMUNICACION_PONG_EEPROM.md`](COMUNICACION_PONG_EEPROM.md) | Especificación técnica completa de toda la comunicación Pong ↔ EEPROM (MMIO `0x0045_0000`, I2C `100 kHz`, formato binario A/B + CRC-16, Top 3, coexistencia con UART GB Link y MIPI DSI, trazas, pruebas y evidencia física). |
| [`rtl/`](rtl/) | Código Verilog sintetizable: CPU `femtorv32_quark_un_irq.v`, `bram_32k.v`, **`peripherals/perip_i2c.v`**, `perip_buttons.v`, `perip_timer_sys.v`, `uart/`, `video/` (PPU + MIPI DSI) y `soc/pong_fpgbc_top.v`. |
| [`firmware/`](firmware/) | Firmware bare-metal RV32I: **`common/eeprom_storage.{c,h}`**, `common/soc_regs.h`, `common/game.c`, `common/hal_soc.c`, `common/link.{c,h}`, `player1/`, `player2/` y `tests/`. |
| [`constraints/`](constraints/) | Restricciones físicas y temporales Gowin (`fpgbc_gw2ar18.cst` con `i2c_sda` Pin 23 y `i2c_scl` Pin 24; `fpgbc_gw2ar18.sdc`). |
| [`simulacion/eeprom/`](simulacion/eeprom/) | Suite autocontenida de verificación RTL con Icarus Verilog: `st24c04_model.v`, `tb_perip_i2c.v` (19 casos), `tb_perip_i2c_mmio.v` (10 casos), `tb_soc_eeprom.v` y `fw_soc_eeprom_test.c`. |
| [`bitstreams/`](bitstreams/) | Bitstreams `.fs` listos para programar (`pong_fpgbc_player1.fs`, `pong_fpgbc_player2.fs`) junto con sus reportes reales de síntesis (`synth_player*.log`) y Place & Route (`pnr_report_player*.json`). |
| [`evidencias/`](evidencias/) | Fotografía de demostración física (`fpgbc_pong_eeprom_fisico.jpg`) y logs reales de la suite de simulación (`evidencias/logs/`). |
| [`scripts/`](scripts/) | Utilidades reproducibles de conversión `.bin -> .hex`, validación de constraints, generación de bitstreams (`generar_fs.sh`) y grabación (`flash_fpgbc.sh`). |
| [`Makefile`](Makefile) | Punto de entrada unificado para compilar firmware, correr simulaciones, sintetizar y programar la FPGA. |

---

## Reproducción Rápida

### 1. Compilar firmware RV32I (Consola 1 y Consola 2)
```bash
make fw
```

### 2. Ejecutar suite completa de simulación EEPROM (`19/19 I2C`, `10/10 MMIO`, `SoC + ST24C04`)
```bash
make sim-eeprom
```

### 3. Reconstruir síntesis, Place & Route y bitstreams `.fs` (requiere OSS CAD Suite en `PATH`)
```bash
make bitstream
```

### 4. Programar la consola física FPGBC (`openFPGALoader`)
```bash
make flash-p1   # Consola 1 (usa bitstreams/pong_fpgbc_player1.fs)
make flash-p2   # Consola 2 (usa bitstreams/pong_fpgbc_player2.fs)
```
Para programación permanente en Flash externa W25Q16:
```bash
bash scripts/flash_fpgbc.sh player1 flash
bash scripts/flash_fpgbc.sh player2 flash
```
