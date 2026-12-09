# Pong FPGBC - Proteccion contra bloqueos

## Objetivo

Identificar y prevenir esperas indefinidas del
controlador grafico durante la ejecucion de Pong
sobre FemtoRV32 en la consola FPGBC.

## Modificaciones

- Limites de espera en CMD_READY.
- Limites de espera en COMMIT_PENDING.
- Limites de espera en la inicializacion del panel.
- Registro de errores del controlador grafico.
- Diagnostico opcional mediante UART.
- Salida controlada ante fallos graficos.

## Versiones de referencia

FPGBC_juego:
4282eb8d1bc3e78af135ae7ccf8494c90b6ab5ca

FPGBC_pantalla:
73011eed57babab541e7c941c2f1998e7f7e9abf

FPGBC_cartucho:
43bbd9cc5843b10523a8cc07ac60f594b75271d4

## Resultados

- Compilacion del firmware: correcta.
- Pruebas unitarias de software: 6/6.
- Pruebas RTL del puente CDC: 6/6.
- Firmware corregido: 13592 bytes.
- Firmware con diagnostico: 13792 bytes.
- RAM principal disponible: 16384 bytes.

## Codigos de error

0: Funcionamiento normal.
1: Panel sin inicializar.
2: Fallo de confirmacion de comando.
3: Fallo de sincronizacion VSync.

## Estado

Pendiente de validacion en FPGA fisica.

Las pruebas realizadas comprueban la proteccion
contra esperas indefinidas, pero no confirman
la eliminacion de la causa original del bloqueo.

Los repositorios de pantalla, cartucho y SoC
se utilizaron como dependencias sin modificar
sus archivos fuente originales.

