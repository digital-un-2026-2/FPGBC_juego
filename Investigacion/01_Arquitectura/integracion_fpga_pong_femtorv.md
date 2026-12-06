# Integracion de Pong con la FPGA FPGBC

## Objetivo

Ejecutar el videojuego Pong sobre el procesador FemtoRV32
utilizando la pantalla, los botones y el cartucho fisico
de la consola FPGBC.

## Repositorios utilizados

- https://github.com/cicamargoba/digital_UN
- https://github.com/digital-un-2026-2/FPGBC_juego
- https://github.com/digital-un-2026-2/FPGBC_digital_UN
- https://github.com/digital-un-2026-2/FPGBC_cartucho

Las versiones utilizadas se encuentran en versiones.txt.

## Organizacion local

    Proyecto-Pong-Femto/
    |-- digital_UN/
    |-- FPGBC_juego/
    |   `-- Pong_FemtoRV32/
    |-- FPGBC_digital_UN/
    `-- FPGBC_cartucho/

## Controlador grafico

Se estudio el ejemplo de video_scene disponible en la rama:

    feat/video-scene-guia-juego

Este controlador permite realizar operaciones como:

- Modificar la posicion de los sprites.
- Cambiar el color de los sprites.
- Mostrar y ocultar sprites.
- Actualizar la pantalla.
- Sincronizar los cambios graficos.

La propuesta consiste en adaptar la HAL del videojuego
para utilizar estas funciones en lugar de transmitir
la informacion grafica mediante UART.

## Punto actual del desarrollo

Se prepararon los repositorios y el entorno de trabajo
para la integracion fisica.

No se ha verificado el funcionamiento sobre la placa
porque no se disponia de la FPGA.

## Siguiente prueba

Ingresar al repositorio de arquitectura:

    cd ~/Proyecto-Pong-Femto/FPGBC_digital_UN

Activar el entorno:

    pixi shell

Con la FPGA conectada, ejecutar:

    python3 soc/FPGBC_unal_target.py --video scene --build --load

Verificar el funcionamiento del ejemplo de sprites.

## Etapas pendientes

1. Probar el ejemplo original de sprites.
2. Adaptar la HAL de Pong al controlador grafico.
3. Representar las dos raquetas y la pelota.
4. Implementar la lectura de botones fisicos.
5. Ejecutar Pong en la pantalla MIPI.
6. Estudiar e integrar el controlador del cartucho.
7. Generar el firmware RISC-V para el cartucho.
8. Implementar el arranque desde ROM.
9. Transferir el programa a RAM.
10. Ejecutar el videojuego desde RAM.

## Arquitectura propuesta

    Cartucho GBC
         |
    Controlador de cartucho
         |
    Bus del procesador
         |
    RAM
         |
    FemtoRV32
         |
    HAL grafica
         |
    Controlador video_scene
         |
    Pantalla MIPI

Esta arquitectura corresponde al trabajo futuro.
Todavia no ha sido implementada ni validada completamente.
