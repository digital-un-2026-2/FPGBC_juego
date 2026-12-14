# Pong en FemtoRV32

## Descripción

Implementación del videojuego Pong sobre el procesador RISC-V FemtoRV32 Quark mediante simulación RTL con Icarus Verilog.

Se conserva la lógica original del videojuego en `game.c` y se implementa una nueva capa de abstracción de hardware en `hal_femto.c`.

## Características

- Compilación para la arquitectura RISC-V RV32I.
- Compatibilidad mínima con GBDK.
- Ampliación de la memoria BRAM de 4 KiB a 32 KiB.
- Generación del firmware en formato hexadecimal.
- Comunicación UART bidireccional.
- Control de los botones mediante RXD.
- Transmisión de información gráfica mediante TXD.
- Captura de señales en formato VCD.
- Reconstrucción gráfica mediante Python.
- Resolución original de 160 × 144 píxeles.
- Modo de simulación con UART acelerado, pendiente de validación.

## Arquitectura

```text
game.c
   |
hal_femto.c
   |
firmware.hex
   |
FemtoRV32
   |
UART TXD
   |
pong.vcd
   |
decodificar_uart.py
   |
Frames PNG
```

## Resultados

Se verificó la ejecución del videojuego en el procesador simulado, obteniendo 1130 bytes UART sin errores de trama durante una simulación inicial de 200 ms.

Posteriormente, mediante el envío de botones por RXD, se consiguió iniciar una partida y visualizar el movimiento de la pelota.

| Menú | Transición | Campo de juego |
|---|---|---|
| ![Menu](capturas/frame_000.png) | ![Transicion](capturas/frame_001.png) | ![Campo](capturas/frame_002.png) |

| Saque | Pelota en movimiento |
|---|---|
| ![Saque](capturas/frame_003.png) | ![Movimiento](capturas/frame_004.png) |

Las imágenes son reconstruidas utilizando los datos transmitidos por el UART del procesador simulado, junto con los patrones gráficos originales de `tiles.c`. Python no ejecuta la lógica del videojuego.

## Requisitos

```bash
sudo apt install git make gcc g++ iverilog gtkwave \
    gcc-riscv64-unknown-elf \
    binutils-riscv64-unknown-elf \
    python3 python3-pil
```

## Preparación del simulador

Los repositorios `FPGBC_juego` y `digital_UN` deben estar ubicados dentro de una misma carpeta.

```bash
git clone https://github.com/cicamargoba/digital_UN.git
```

Desde la carpeta `FPGBC_juego/Pong_FemtoRV32`:

```bash
SIM="$PWD/simulacion"
RTL="../../digital_UN/basic_circuits/test_peripherals/rtl"

git -C ../../digital_UN checkout "$(cat "$SIM/digital_UN_version.txt")"

git -C ../../digital_UN apply --check "$SIM/digital_UN.patch"
git -C ../../digital_UN apply "$SIM/digital_UN.patch"

cp "$SIM/"*.v "$RTL/"
cp "$SIM/"*.py "$RTL/"
```

Aplicar el parche únicamente sobre una copia limpia y compatible de `digital_UN`.

## Compilación del firmware

Desde `mario-pong`:

```bash
cd femto
make
make install
```

## Simulación RTL

Desde `mario-pong/femto`:

```bash
cd ../../../digital_UN/basic_circuits/test_peripherals/rtl
make sim_pong
```

## Reconstrucción de los frames

Desde la carpeta `rtl`:

```bash
python3 decodificar_uart.py build/sim_pong/pong.vcd \
    --tiles ../../../../FPGBC_juego/Pong_FemtoRV32/tiles.c \
    --frames 5
```

Las imágenes generadas se almacenan en la carpeta `capturas`.

## Protocolo UART

Cada frame está compuesto por 446 bytes:

| Campo | Bytes |
|---|---:|
| Encabezado AA 55 | 2 |
| Número de frame | 2 |
| Mapa de fondo | 360 |
| Información de sprites | 80 |
| Terminador 55 AA | 2 |
| Total | 446 |

## Trabajo futuro

- Optimización del protocolo gráfico.
- Reducción de información redundante entre frames.
- Validación del modo de simulación acelerado.
- Generación de animaciones de partidas completas.
- Implementación sobre hardware FPGA físico.
