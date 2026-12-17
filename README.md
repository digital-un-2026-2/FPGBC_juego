# FPGBC_juego

## Integrantes

- David Santiago Rico Rico
- Daniel Suárez Roa
- Sebastián Quejada

### Desarrollo de videojuegos para Game Boy / Game Boy Color mediante FPGA

Repositorio del proyecto académico **FPGBC**, orientado al desarrollo de videojuegos y su integración con una plataforma basada en FPGA, tomando como referencia la arquitectura de las consolas Game Boy y Game Boy Color.

El proyecto reúne el desarrollo de videojuegos en C (GBDK-2020 y RISC-V FemtoRV32), sus recursos gráficos, herramientas de compilación, pruebas, evidencias de investigación y el sistema de lectura y programación del cartucho EverSave MBC5.

---

## Descripción del proyecto

El objetivo es desarrollar videojuegos compatibles con la arquitectura Game Boy y con el SoC basado en **FemtoRV32** del proyecto FPGBC, utilizando lenguaje C, herramientas como GBDK-2020 y entornos de simulación/síntesis FPGA.

El trabajo contempla tanto el desarrollo del software de los juegos como su integración con el hardware del proyecto FPGBC. Para ello, se trabaja con herramientas de compilación, emulación, diseño de recursos gráficos, simulación RTL y programación de memorias externas.

Adicionalmente, se incorpora un sistema de comunicación entre el computador y la FPGA de la consola, destinado a leer, programar y verificar juegos en el cartucho EverSave MBC5.

## Componentes del proyecto

| Componente | Descripción |
|---|---|
| Videojuegos GB/GBC (`Juegos/`) | Pong, Arkanoid, Space Invaders, Launcher conjunto y Mario plataformas, cada uno con código, recursos y scripts de compilación. |
| Consola RISC-V FemtoRV32 (`RISCV-FEMTO/`) | Diseño RTL, firmware RISC-V, scripts de enlace, simulación y utilidades UART para ejecutar Pong en FPGA FPGBC. |
| Quemador del cartucho (`Quemador/`) | Sistema de comunicación PC–FPGA para lectura, programación y verificación de la memoria Flash del cartucho EverSave MBC5. |
| Investigación y pruebas (`Investigacion/`) | Documentación de arquitectura, auditorías, bitácoras de desarrollo, pruebas automatizadas, resultados visuales e informes. |

## Arquitectura general

El flujo de desarrollo e integración contempla las siguientes etapas:

```text
       DESARROLLO DEL VIDEOJUEGO
                  |
                  v
        Código fuente en C
                  |
          +-------+-------+
          |               |
          v               v
      GBDK-2020       RISC-V (RV32I)
          |               |
          v               v
     Archivo ROM     Firmware / SoC
        (.gb)         FemtoRV32
          |               |
   +------+------+        +------> Simulación RTL / UART
   |             |
   v             v
EMULACIÓN    SISTEMA DE
Y PRUEBAS     QUEMADO
                 |
                 v
            Comunicación
                UART
                 |
                 v
           FPGA FPGBC
                 |
                 v
          Cartucho MBC5
                 |
                 v
          Memoria Flash
```

El diagrama representa el flujo general de desarrollo e integración. La grabación y ejecución en hardware físico completo dependen de la validación en laboratorio sobre la placa FPGA.

## Máquina de estados principal del juego (Pong)

El firmware integrado (`RISCV-FEMTO/firmware/consola_cart_boot/pong/game.c`) gestiona el ciclo completo de la partida mediante 7 estados principales:

```mermaid
stateDiagram-v2
    [*] --> ST_TITLE : Inicio / eeprom_load_all()

    ST_TITLE --> ST_SERVE : CONTRA IA o 1 VS 1 LOCAL
    ST_TITLE --> ST_LINK_WAIT : 1 VS 1 CABLE

    ST_LINK_WAIT --> ST_TITLE : Cancelar (BTN_B / BTN_SELECT)
    ST_LINK_WAIT --> ST_SERVE : Handshake LINK_HOLA OK (MAESTRO / ESCLAVO)

    ST_SERVE --> ST_PLAY : BTN_START (saque)
    ST_PLAY --> ST_SERVE : Punto anotado (marcador < 7)

    ST_PLAY --> ST_PAUSE : BTN_START
    ST_PAUSE --> ST_PLAY : BTN_START (reanudar)
    ST_PAUSE --> ST_TITLE : BTN_SELECT (volver al menu)

    ST_PLAY --> ST_OVER : Marcador == 7 (ganar / perder + EEPROM)
    ST_OVER --> ST_SERVE : BTN_START (revancha)
    ST_OVER --> ST_TITLE : BTN_SELECT (volver al menu)

    ST_SERVE --> ST_LOST : Timeout cable (120 cuadros sin datos)
    ST_PLAY --> ST_LOST : Timeout cable (120 cuadros sin datos)
    ST_PAUSE --> ST_LOST : Timeout cable (120 cuadros sin datos)
    ST_LOST --> ST_TITLE : BTN_START o BTN_SELECT
```

| Estado | Función en `game.c` |
|---|---|
| `ST_TITLE` | Menú principal (`CONTRA IA`, `1 VS 1`, `TOP 3`), selección de dificultad, selector de usuario/rival y teclado virtual `6×6` para perfiles en EEPROM. |
| `ST_LINK_WAIT` | Pantalla `CONECTANDO` en modo `1 VS 1 CABLE`; intercambia `LINK_HOLA` por GB Link (`38400 8N1`) y negocia roles `ROL_MAESTRO` / `ROL_ESCLAVO`. |
| `ST_SERVE` | Posiciona paletas y pelota al centro esperando `BTN_START` para iniciar el saque. |
| `ST_PLAY` | Partida activa: lectura de botones, IA (en 1P), física de pelota/rebotes, colisiones, sonido y sincronización maestro-esclavo. |
| `ST_PAUSE` | Detiene la física y muestra `PAUSA`; permite reanudar (`BTN_START`) o regresar al menú (`BTN_SELECT`). |
| `ST_OVER` | Pantalla `GANASTE` / `PERDISTE` al alcanzar `WIN_SCORE = 7`; registra una sola vez la victoria local y el `TOP 3` en la EEPROM ST24C04 (`eeprom_on_match_over`). |
| `ST_LOST` | Pantalla `SIN CONEXION` si pasan `120` cuadros (`LINK_TIMEOUT`) sin recibir paquetes válidos del enlace por cable. |

## Estructura del repositorio

El repositorio está organizado en cuatro directorios principales que separan claramente los juegos, la arquitectura RISC-V/FPGA, el quemador y toda la documentación e investigación:

| Directorio / archivo | Contenido |
|---|---|
| `Juegos/` | Videojuegos listos para compilar y ejecutar (`Pong/`, `Arkanoid/`, `Space_Invaders/`, `Juntos/LAUNCHER_ACTUALIZADO/` y `Otros_Juegos/Mario_Plataformas/`). |
| `RISCV-FEMTO/` | SoC FemtoRV32 en Verilog, firmware RISC-V, linker scripts, constraints, simulación RTL y visualizador UART. |
| `Quemador/` | Diseño Verilog y herramientas Python para la lectura y programación del cartucho EverSave MBC5. |
| `Investigacion/` | Arquitectura, investigaciones, bitácoras, pruebas, resultados visuales, informes técnicos y estados históricos del proyecto. |
| `README.md` | Documentación general de navegación del repositorio. |

## Tecnologías y herramientas

| Tecnología | Aplicación |
|---|---|
| C | Desarrollo de la lógica de los videojuegos y HAL portátil. |
| GBDK-2020 | Compilación de programas y ROMs `.gb` para Game Boy / GBC. |
| RISC-V (`rv32i`) | Compilación de firmware para el procesador FemtoRV32 en FPGA. |
| Verilog | Diseño digital del SoC FemtoRV32, puente de cartucho y controlador de video. |
| Python | Comunicación serial UART, generadores de niveles, simulador visual y pruebas PyBoy. |
| FPGA Gowin | Implementación de la lógica digital en GW2AR-18 / GW1NZ-LV1. |
| Icarus Verilog / Verilator | Simulación RTL de módulos digitales y SoC dual-FPGA. |
| GTKWave | Visualización y análisis de señales de simulación. |
| Git y GitHub | Control de versiones y colaboración. |

## Hardware de referencia e integración oficial (`FPGBC_digital_UN`)

El juego final de Pong (`RISCV-FEMTO/firmware/consola_cart_boot/pong/`) corre sobre el **SoC oficial LiteX** del repositorio madre [`FPGBC_digital_UN`](https://github.com/digital-un-2026-2/FPGBC_digital_UN) (`FemtoRVIntermissumIRQ` en FPGA **Gowin GW2AR-LV18EQ144PC8/I7 @ 40 MHz**), reutilizando todos los periféricos oficiales del curso sin duplicar hardware:

| Componente | Referencia oficial | Detalle / Pines |
|---|---|---|
| Procesador | `FemtoRVIntermissumIRQ` (LiteX, RV32I + IRQ) | SoC oficial `FPGBC_unal_target.py` *(el SoC standalone `pong_soc_dual/` fue la versión en Verilog para simulaciones en PC previas a las pruebas físicas)* |
| Memoria principal | PSRAM interna (`SiPPSRAM`) | **4 MiB** (`0x4000_0000`, `--integrated-main-ram-size 0`), necesaria para el binario final completo (`~21.7 KiB`) |
| Pantalla | `FPGBC_pantalla` (`video_scene`, `--video scene`) | MIPI DSI `720 × 720`, 3 sprites `16 × 16`, fondo `24 × 24` y **HUD multi-fila `15 × 15`** |
| Red (`1 VS 1 CABLE`) | `FPGBC_red` (`Link32Host`, `--link`) | UART 8N1 a **38400 baudios** por GB Link (pines `27` TX, `28` RX, `29` OE); `115200` es la UART interna estándar de LiteX en desarrollo (`--no-link`) |
| Persistencia EEPROM | `FPGBC_eeprom` (`ST24C04` + `lib_unal`) | Bus I2C en **`0x8045_0000`** (pines **`23` `SDA`** y **`24` `SCL`**): hasta 3 perfiles con victorias y tabla `TOP 3` |
| Audio y volumen | `FPGBC_sonido` (`AudioAPU` / `TC8002D`) | Pines `56` `audio_l`, `57` `audio_r`, `58` `amp_sd`; volumen físico en pines `119` y `121` |
| Cartucho | EverSave MBC5 (`FPGBC_cartucho`) | Flash `S29GL064N` (`8 MiB`, `0x2000_0000`, `pong.fbi`) y FRAM `FM28V100` (`128 KiB`, `0x9000_0000`) |

La compatibilidad de cada videojuego depende de su tipo de controlador, tamaño de ROM, requisitos de memoria y funcionalidades utilizadas.

## Documentación

La documentación técnica está centralizada en [`Investigacion/`](Investigacion/README.md) y en el directorio [`Quemador/`](Quemador/README.md):

- **Quemador:** [Documentación del quemador](Quemador/README.md) y [compatibilidad de juegos con MBC5](Quemador/compatibilidad_juegos.md).
- **Arquitectura e investigación:** [Investigación y estado inicial](Investigacion/02_Investigacion/INVESTIGACION_Y_ESTADO_DEL_JUEGO.md) y documentos de arquitectura del SoC FemtoRV32 en [`Investigacion/01_Arquitectura/`](Investigacion/01_Arquitectura/).
- **Pruebas y resultados:** Suites automatizadas y pruebas de color/sonido en [`Investigacion/04_Pruebas/`](Investigacion/04_Pruebas/) y capturas en [`Investigacion/05_Resultados/`](Investigacion/05_Resultados/).
- **Revisión técnica e informes:** [Informe de revisión técnica](Investigacion/06_Informes/INFORME_REVISION_TECNICA.md) e [informe de integración RISC-V](Investigacion/06_Informes/06_integracion_y_verificacion_pong_riscv.md).

## Estado del proyecto

El desarrollo comprende diferentes etapas de trabajo:

- [x] Organización consolidada del código, juegos, hardware RISC-V, pruebas e investigación.
- [x] Desarrollo de los videojuegos en GBDK-2020 (Pong con IA/1 vs 1 y sonido, Arkanoid, Space Invaders, Mario plataformas y Launcher conjunto).
- [x] Implementación de Pong sobre FemtoRV32 y verificación por simulación RTL con telemetría UART.
- [x] Diseño del sistema de quemado mediante FPGA y Python y análisis de compatibilidad EverSave MBC5.
- [x] Pruebas automatizadas en emulador (PyBoy), simulación RTL/PC y suite del Pong final.
- [x] Validación física en la placa FPGA FPGBC.
- [x] Verificación física del enlace entre las dos consolas sobre FPGA real.
- [x] Ejecución verificada del juego en la consola FPGBC física.

*Se realizaron pruebas físicas sobre las placas FPGBC (ejecución del juego y enlace entre consolas). Las pruebas y resultados del Pong final se encuentran dentro de [`RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas/`](RISCV-FEMTO/firmware/consola_cart_boot/pong/pruebas/).*

## Objetivo final

Consolidar videojuegos funcionales y procedimientos reproducibles para su compilación, simulación, transferencia y ejecución en la plataforma FPGBC, integrando software, hardware FPGA y documentación desarrollados durante el proyecto.

---

**Proyecto académico – Universidad Nacional de Colombia**  
**Repositorio:** `digital-un-2026-2/FPGBC_juego`
