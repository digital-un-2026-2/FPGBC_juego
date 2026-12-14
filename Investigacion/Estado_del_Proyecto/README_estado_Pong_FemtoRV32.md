# Pong sobre FemtoRV32

## Descripcion

Implementacion del videojuego Pong sobre el procesador
RISC-V FemtoRV32 Quark mediante simulacion RTL.

El proyecto conserva la logica original del videojuego
y utiliza una capa de abstraccion de hardware que permite
ejecutarlo sobre el procesador FemtoRV32.

## Arquitectura

    Pong en C
        |
    hal_femto.c
        |
    Firmware RV32I
        |
    FemtoRV32 Quark
        |
    UART TX/RX
        |
    Simulacion RTL
        |
    Archivo VCD
        |
    Decodificacion mediante Python
        |
    Reconstruccion grafica

## Implementaciones realizadas

- Compilacion del juego para RISC-V RV32I.
- Capa de abstraccion de hardware hal_femto.c.
- Ampliacion de la memoria BRAM de 4 KiB a 32 KiB.
- Comunicacion UART bidireccional.
- Control de botones mediante UART RX.
- Transmision de informacion grafica mediante UART TX.
- Simulacion RTL mediante Icarus Verilog.
- Captura de señales en archivos VCD.
- Reconstruccion grafica mediante Python.
- Generacion de imagenes PNG y animaciones GIF.

## Resultados

Durante la simulacion se verifico la ejecucion de Pong
sobre el procesador FemtoRV32.

Python reconstruye las imagenes a partir de los datos
transmitidos por UART. No ejecuta la logica del juego.

### Menu

![Menu](simulacion/capturas/frame_000.png)

### Campo de juego

![Campo](simulacion/capturas/frame_002.png)

### Movimiento de la pelota

![Movimiento](simulacion/capturas/frame_004.png)

### Captura de la simulacion rapida

![Pong](simulacion/pong.gif)

La simulacion rapida cuenta con 14 cuadros reconstruidos.
Su temporizacion y funcionamiento deben terminar de validarse.

## Documentacion

- [Compilacion y simulacion RTL](simulacion/README.md)
- [Integracion con la FPGA](integracion_fpga/README.md)
- [Versiones de repositorios](integracion_fpga/versiones.txt)
- [Documentacion del proyecto base](README_mario_pong.md)

## Estado del proyecto

| Implementacion | Estado |
|---|---|
| Ejecucion de Pong en FemtoRV32 simulado | Verificada |
| Compilacion RISC-V | Verificada |
| UART TX y RX | Verificada |
| Reconstruccion grafica | Verificada |
| Simulacion RTL acelerada | Validacion parcial |
| Preparacion del entorno FPGA | Realizada |
| Pantalla MIPI | Pendiente |
| Botones fisicos | Pendiente |
| Controlador del cartucho GBC | Pendiente |
| Bootloader ROM a RAM | Pendiente |
| Ejecucion en FPGA fisica | Pendiente |

## Trabajo futuro

Integrar Pong con el controlador de video_scene de la
arquitectura FPGBC_digital_UN.

Posteriormente se implementara la lectura del programa
desde un cartucho GBC, su transferencia a RAM y su
ejecucion mediante el procesador FemtoRV32.

## Autor

David Santiago Rico Rico
