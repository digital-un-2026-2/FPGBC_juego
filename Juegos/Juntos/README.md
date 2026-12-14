# Juegos Juntos — `LAUNCHER_ACTUALIZADO`

Esta carpeta contiene el proyecto **Launcher** en [`LAUNCHER_ACTUALIZADO/`](LAUNCHER_ACTUALIZADO/), que unifica varios juegos dentro de una sola ROM `.gb` seleccionables desde un menú principal en Game Boy / FPGBC.

---

## Contenido de `LAUNCHER_ACTUALIZADO/`

- **ROM compilada:** [`LAUNCHER_ACTUALIZADO/FPGBC_LAUNCHER_ACTUALIZADO.gb`](LAUNCHER_ACTUALIZADO/FPGBC_LAUNCHER_ACTUALIZADO.gb) (`32,768` bytes).
- **Menú principal:** [`LAUNCHER_ACTUALIZADO/main.c`](LAUNCHER_ACTUALIZADO/main.c) (selector entre **Mario** y **Pong**).
- **Mario (plataformas, 3 niveles):** [`LAUNCHER_ACTUALIZADO/mario.c`](LAUNCHER_ACTUALIZADO/mario.c), [`LAUNCHER_ACTUALIZADO/mario.h`](LAUNCHER_ACTUALIZADO/mario.h), mapas en `niveles/` y gráficos `Mapa.*`, `Tile1.*`, `Tile2.*`.
- **Pong:** [`LAUNCHER_ACTUALIZADO/game.c`](LAUNCHER_ACTUALIZADO/game.c), [`LAUNCHER_ACTUALIZADO/game.h`](LAUNCHER_ACTUALIZADO/game.h), [`LAUNCHER_ACTUALIZADO/hal_gbdk.c`](LAUNCHER_ACTUALIZADO/hal_gbdk.c), [`LAUNCHER_ACTUALIZADO/tiles.c`](LAUNCHER_ACTUALIZADO/tiles.c).
- **Compilación:** [`LAUNCHER_ACTUALIZADO/compile.bat`](LAUNCHER_ACTUALIZADO/compile.bat) y [`LAUNCHER_ACTUALIZADO/Makefile`](LAUNCHER_ACTUALIZADO/Makefile).

## Controles y Retorno al Launcher

- **Menú del Launcher:** Cruceta Arriba / Abajo para elegir juego, `A` o `START` para iniciar.
- **Volver al menú del Launcher:** desde el menú de niveles de Mario pulsar `SELECT` o `B`; desde la pantalla principal de Pong pulsar `SELECT`.

## Compilación y Ejecución

- **Ejecutar en emulador (BGB / mGBA):** abrir [`LAUNCHER_ACTUALIZADO/FPGBC_LAUNCHER_ACTUALIZADO.gb`](LAUNCHER_ACTUALIZADO/FPGBC_LAUNCHER_ACTUALIZADO.gb).
- **Recompilar:** ejecutar [`LAUNCHER_ACTUALIZADO/compile.bat`](LAUNCHER_ACTUALIZADO/compile.bat) con GBDK-2020 configurado.
