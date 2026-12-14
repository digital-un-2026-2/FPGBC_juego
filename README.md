# Rama personal `juegos-dansuarezro` — Proyecto FPGBC (Digital II)

**Autor:** Daniel Suárez (`dansuarezro`)  
**Repositorio:** `digital-un-2026-2/FPGBC_juego`

Esta rama concentra el portafolio de trabajo personal desarrollado a lo largo del proyecto **FPGBC** (consola RISC-V sobre FPGA **Gowin GW2AR-LV18**), desde los primeros prototipos en GBDK-2020 hasta las simulaciones RTL en PC del SoC FemtoRV32, el visualizador en tiempo real por UART virtual, la verificación I2C/EEPROM ST24C04, la prueba física en la consola y la documentación técnica integrada en `main`.

> **Nota de arquitectura oficial:** El SoC final integrado de la consola vive en [`digital-un-2026-2/FPGBC_digital_UN`](https://github.com/digital-un-2026-2/FPGBC_digital_UN) (**LiteX `BaseSoC`**, `FemtoRVIntermissumIRQ`, **PSRAM 4 MiB**, pantalla `video_scene` 15×15, enlace `FPGBC_red` a 38400 baudios, audio `FPGBC_sonido` y EEPROM oficial `FPGBC_eeprom` en `0x8045_0000`, pines 23/24) y el firmware final de Pong vive en la rama [`main`](https://github.com/digital-un-2026-2/FPGBC_juego/tree/main/RISCV-FEMTO/firmware/consola_cart_boot/pong). Los directorios `PONG_RISCVPruebaUART/` y `simulacion_eeprom/` de esta rama corresponden al **entorno de prototipado y simulación en PC** desarrollado antes y durante la validación hacia hardware real.

---

## 1. Índice del trabajo en esta rama

| Carpeta / Archivo | Descripción |
|---|---|
| [`COMUNICACION_EEPROM_PONG.md`](COMUNICACION_EEPROM_PONG.md) | Guía técnica paso a paso (con diagramas Mermaid, mapa MMIO `0x8045_0000` y mapa de memoria ST24C04) de la comunicación entre Pong (`game.c`), `lib_unal` y la EEPROM oficial `FPGBC_eeprom`. |
| [`simulacion_eeprom/`](simulacion_eeprom/) | Banco de pruebas RTL autocontenido en Icarus Verilog para el controlador I2C (`perip_i2c.v`) y modelo conductual de la EEPROM **ST24C04** (`st24c04_model.v`), con logs verificados (`19/19` y `10/10` PASS). |
| [`evidencias/fpgbc_pong_eeprom_fisico.jpg`](evidencias/fpgbc_pong_eeprom_fisico.jpg) | Evidencia fotográfica de la prueba física de Pong con perfiles y persistencia EEPROM ejecutándose en la consola FPGBC real. |
| [`PONG_RISCVPruebaUART/`](PONG_RISCVPruebaUART/) | Prototipo de simulación en PC con FemtoRV32 (SoC dual-FPGA standalone), PPU 160×144 DMG y visualizador gráfico Python por UART virtual optimizado a ~48 FPS (telemetría `PONG-UART-TLM v2` a 921600 8N1 con enlace simulado a 57600 8N1). |
| [`juegos_gbdk/Arkanoid/`](juegos_gbdk/Arkanoid/) | Juego completo estilo Breakout/Arkanoid en C con GBDK-2020 (3 niveles, bloques 1–3 HP, audio APU y paleta CGB/DMG). |
| [`juegos_gbdk/Space_invaders/`](juegos_gbdk/Space_invaders/) | Juego Space Invaders desarrollado en C con GBDK-2020. |
| [`juegos_gbdk/LAUNCHER_ACTUALIZADO/`](juegos_gbdk/LAUNCHER_ACTUALIZADO/) | ROM y recursos del launcher / menú actualizado usado como referencia visual y de experiencia de usuario para Pong. |
| [`juegos_gbdk/Plataformas/`](juegos_gbdk/Plataformas/) | Videojuego de plataformas de 3 niveles en C con GBDK-2020 (`codigo/`, `herramientas/`, `pruebas/`, `recursos/`, `compile.bat` e informes). |
| [`juegos_gbdk/prototipos_iniciales/`](juegos_gbdk/prototipos_iniciales/) | Tiles, mapas y pruebas iniciales de GBDK-2020 (`Mapa.*`, `Nivel1.*`, `Tile1.*`, `Tile2.*`, `ejemplo.*`). |

---

## 2. Prueba física en consola FPGBC (Pong + EEPROM)

Validación ejecutada directamente sobre la consola física **Funnyplaying FPGBC** (`GW2AR-LV18EQ144PC8/I7`), verificando en pantalla el menú principal con selección de modo (`CONTRA IA` / `1 VS 1`), perfil de usuario (`USUARIO: DANIEL`) y contador de victorias (`SCORE` / `WINS: 0`) persistido en EEPROM:

<p align="center">
  <img src="evidencias/fpgbc_pong_eeprom_fisico.jpg" alt="Prueba física de Pong con persistencia EEPROM en consola FPGBC" width="420">
</p>

El flujo completo de integración oficial entre `game.c`, los drivers de `lib_unal` (`eeprom_perfil.h`, `eeprom_scores.h`, `eeprom_i2c.h`) y el controlador hardware `I2CEEPROMController` (`0x8045_0000`, `SDA=Pin 23`, `SCL=Pin 24`) está documentado paso a paso en [`COMUNICACION_EEPROM_PONG.md`](COMUNICACION_EEPROM_PONG.md).

---

## 3. Simulación RTL y verificación I2C / EEPROM ST24C04 (`simulacion_eeprom/`)

Antes de llevar la persistencia a placa física, se construyó y validó una suite de verificación RTL para el bus I2C a 100 kHz y la memoria EEPROM **ST24C04** (512 bytes divididos en 2 bloques de 256 bytes, páginas de 16 bytes y ciclo interno `t_WR`):

| Banco de pruebas | Archivo | Resultado | Log verificado |
|---|---|---|---|
| Protocolo I2C + modelo ST24C04 (bloques 0/1, wrap de página, NACK, ACK polling `t_WR`, timeout SCL, reset y sin contención) | [`tb_perip_i2c.v`](simulacion_eeprom/tb_perip_i2c.v) | **19 / 19 PASS** | [`logs/tb_perip_i2c.log`](simulacion_eeprom/logs/tb_perip_i2c.log) |
| Interfaz MMIO / CSR (latencia 1 ciclo, enmascarado de registros, bloqueo en `busy`, `clear_err`, offsets inválidos y reset) | [`tb_perip_i2c_mmio.v`](simulacion_eeprom/tb_perip_i2c_mmio.v) | **10 / 10 PASS** | [`logs/tb_perip_i2c_mmio.log`](simulacion_eeprom/logs/tb_perip_i2c_mmio.log) |
| Integración SoC completo + firmware C (`fw_soc_eeprom_test.c`) + detección de `bus_fault` | [`tb_soc_eeprom.v`](simulacion_eeprom/tb_soc_eeprom.v) | **PASS** (71 436 ciclos) | [`logs/tb_soc_eeprom.log`](simulacion_eeprom/logs/tb_soc_eeprom.log) |
| Regresión del SoC base (UART + timers + botones sin interferencia con I2C) | `tb_soc_base.v` | **PASS** (90 638 ciclos) | [`logs/tb_soc_base.log`](simulacion_eeprom/logs/tb_soc_base.log) |

### Cómo ejecutar las simulaciones unitarias I2C / MMIO
Requiere `iverilog` y `vvp`:

```bash
cd simulacion_eeprom
make sim-i2c    # Ejecuta las 19 pruebas de protocolo I2C + ST24C04
make sim-mmio   # Ejecuta las 10 pruebas de registros MMIO/CSR
make clean      # Limpia temporales build/ y archivos .vcd
```

---

## 4. Simulación en PC: Pong RISC-V dual-FPGA y visualizador UART (`PONG_RISCVPruebaUART/`)

Entorno de simulación en tiempo real desarrollado en Ubuntu para depurar y observar la ejecución del firmware Pong sobre **FemtoRV32** sin depender de tener las dos placas conectadas:

- **Simulación RTL continua (Verilator):** ejecuta el procesador RISC-V, el firmware Pong y la PPU DMG (`160×144`), con soporte para 1 jugador contra IA y modo dual-FPGA (dos instancias enlazadas por UART simulada a `57600 8N1`).
- **Visualizador Python GTK/Cairo (`visual/pong_viewer.py`):** reconstruye en tiempo real la imagen original de Pong desde los paquetes binarios de telemetría (`PONG-UART-TLM v2` con CRC y envío diferencial de tiles/filas) sobre un puerto serie virtual PTY a `921600 8N1`, alcanzando **~48 FPS estables** (optimizado desde ~14 FPS iniciales).
- **Ejecución rápida:** ver instrucciones completas en [`PONG_RISCVPruebaUART/README.md`](PONG_RISCVPruebaUART/README.md) (`make run-visual`).

### Capturas de la simulación ejecutándose en PC

| Menú principal (visualizador UART) | Partida 1P contra IA |
| :---: | :---: |
| ![Menú principal en visualizador UART](PONG_RISCVPruebaUART/simulation/results/live_gui_menu.png) | ![Partida 1P contra IA](PONG_RISCVPruebaUART/simulation/results/screen_03_partida_1p_ia.png) |

| Ventana en vivo modo dual-FPGA | Partida 1 vs 1 por cable simulado |
| :---: | :---: |
| ![Ventana en vivo modo dual-FPGA](PONG_RISCVPruebaUART/simulation/results/live_gui_dual.png) | ![Partida 1 vs 1 por cable simulado](PONG_RISCVPruebaUART/simulation/results/screen_08_1vs1_cable.png) |

Galería completa de las 11 capturas en [`PONG_RISCVPruebaUART/simulation/results/`](PONG_RISCVPruebaUART/simulation/results/).

---

## 5. Aportes integrados en la rama `main` oficial

Además del trabajo experimental y de simulación en esta rama personal, los siguientes aportes ya fueron integrados y verificados en la rama [`main`](https://github.com/digital-un-2026-2/FPGBC_juego/tree/main):

- **PR #6 (`Organizado`):** consolidación y reorganización de la estructura del repositorio (`Juegos/`, `RISCV-FEMTO/`, `Quemador/`, `Investigacion/`).
- **Commit `c907832`:** actualización de pines físicos de audio (`TC8002D`: `audio_l=56`, `audio_r=57`, `amp_sd=58`, `Vol+=119`, `Vol-=121`) y estado de pruebas físicas en el `README.md` raíz.
- **Commit `e047907`:** alineación documental de CPU (`FemtoRVIntermissumIRQ`), memoria principal (`SiPPSRAM` 4 MiB), pantalla (`video_scene` 15×15), enlace (`FPGBC_red` 38400 baudios) y EEPROM oficial (`FPGBC_eeprom`) respecto al repositorio madre `FPGBC_digital_UN`.
- **Commit `e60e468`:** publicación oficial de [`Investigacion/03_Desarrollo/COMUNICACION_EEPROM_PONG.md`](https://github.com/digital-un-2026-2/FPGBC_juego/blob/main/Investigacion/03_Desarrollo/COMUNICACION_EEPROM_PONG.md).

---

## 6. Etapa inicial: juegos en C con GBDK-2020

Como punto de partida para dominar los gráficos por tiles/sprites 2bpp, mapas de fondo, entradas y canales de audio APU de Game Boy antes de migrar a RISC-V, se desarrollaron tres juegos en C con **GBDK-2020**:

- **Plataformas (3 niveles)** ([`juegos_gbdk/Plataformas/codigo/juego_completo.c`](juegos_gbdk/Plataformas/codigo/juego_completo.c)): selector de nivel en español, físicas de gravedad en punto fijo, patrullas enemigas con colisión AABB, disparo de energía, gemas coleccionables en WRAM y audio chiptune nativo.
- **Arkanoid / Breakout** ([`juegos_gbdk/Arkanoid/README.md`](juegos_gbdk/Arkanoid/README.md)): 3 niveles (`CLÁSICO`, `FORTALEZA`, `CIUDADELA`), bloques de 1 a 3 impactos, rebote direccional y audio APU.
- **Space Invaders** ([`juegos_gbdk/Space_invaders/`](juegos_gbdk/Space_invaders/)): oleadas de enemigos, disparos y marcador en pantalla DMG/CGB.
- **Prototipos iniciales** ([`juegos_gbdk/prototipos_iniciales/`](juegos_gbdk/prototipos_iniciales/)): mapas, tilesets y ROMs de prueba iniciales.
