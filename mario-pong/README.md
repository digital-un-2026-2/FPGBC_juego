# Mario + Pong para FPGBC

Menú principal con dos juegos para Game Boy / FPGBC, escritos en C con
[GBDK-2020](https://github.com/gbdk-2020/gbdk-2020): **Mario** (plataformas con 3 niveles) y
**Pong** (contra la CPU, con 3 dificultades, pausa y sonido). Incluye un **simulador para PC**
(raylib) y un **modo demostración** en que el juego se juega solo.

## Qué se obtiene al compilar

| Archivo | Qué es | Dónde corre |
|---|---|---|
| `juegos.gb` | ROM de Game Boy | Game Boy, FPGA de Game Boy Color y emuladores. **Es lo que se graba en el cartucho.** |
| `juegos_demo.gb` | la misma ROM, pero se juega sola | igual que la anterior |
| `juegos.exe` | simulador con ventana | **solo Windows**; sirve para probar en el PC |
| `juegos_demo.exe` | el simulador, jugándose solo | solo Windows |

Un `.exe` hecho con w64devkit es un programa de Windows (procesador x86): no corre en la consola.

## Compilar la ROM (GBDK)

Requisitos: GBDK-2020 y `make` (por ejemplo el de [w64devkit](https://github.com/skeeto/w64devkit)).
`GBDK_HOME` es la carpeta de GBDK que contiene `bin`, con barra final.

```
make -f Makefile.gbdk GBDK_HOME=C:/gbdk-win64/gbdk/        # juegos.gb
make -f Makefile.gbdk demo GBDK_HOME=C:/gbdk-win64/gbdk/   # juegos_demo.gb
```

Sin `make`, el mismo resultado con un solo comando:

```
C:\gbdk-win64\gbdk\bin\lcc -Wm-ynFPGBCGAMES -o juegos.gb main.c mario.c game.c sound.c tiles.c hal_gbdk.c
```

Después se abre `juegos.gb` en un emulador (BGB, SameBoy, mGBA, Emulicious…) o se graba al cartucho.

## Compilar el simulador de PC (Windows)

Requisitos: w64devkit y [raylib](https://github.com/raysan5/raylib/releases) (el zip `win64_mingw-w64`).
Copia las carpetas `include` y `lib` de raylib junto al `Makefile` (están en `.gitignore`: no se
suben al repositorio) o cambia la línea `RAYLIB =` del `Makefile`.

```
make          # juegos.exe
make demo     # juegos_demo.exe
make test     # pruebas sin ventana (no necesita raylib)
```

## Controles

| Botón Game Boy | Teclado en el simulador |
|---|---|
| Cruceta | flechas o WASD |
| A / B | Z / X |
| START | Enter |
| SELECT | Shift derecho o Backspace |
| (salir del simulador) | Esc |

- **Menú principal:** arriba/abajo elige, A o START entra.
- **Pong:** arriba/abajo mueve la raqueta; A o START saca; START pausa; en el título, arriba/abajo
  elige la dificultad y B sale al menú; SELECT o B vuelve al título.
- **Mario:** izquierda/derecha camina; B o arriba salta; A dispara; SELECT vuelve al menú de niveles.

## Modo demostración

Con `demo`, un guion pulsa los botones y el juego recorre todas las pantallas, como un video:
menú principal → Pong → título → elección de dificultad → saque → partido (la raqueta izquierda
la maneja una IA y la derecha, la CPU) → pausa → fin de partida → título → … Hace una partida
en FÁCIL, otra en NORMAL y otra en DIFÍCIL (a 3 puntos) y vuelve al menú, y repite. **Mario todavía
no tiene piloto automático**: la demostración entra solo al Pong.

## Organización del código

```
main.c, mario.c                menú principal y Mario (usan la API de GBDK directamente)
game.c, sound.c, tiles.c       Pong (escrito contra hal.h, sin tocar el hardware directo)
hal.h, hal_gbdk.c              capa de hardware del Pong, implementada con GBDK
Tile1/Tile2/Mapa .c/.h         gráficos de Mario (GBTD)
niveles/                       mapas de los 3 niveles
pc/                            simulador de PC ("mini Game Boy")
pruebas/                       pruebas sin ventana
Makefile, Makefile.gbdk        .exe de Windows / ROM .gb
```

**Simulador de PC.** `pc/gb/gb.h` reemplaza al `gb/gb.h` de GBDK al compilar con `-Ipc`, de modo que
los mismos archivos compilan en Windows sin cambios. `pc/gbshim.c` guarda los tiles, el mapa de fondo
(32×32 con scroll), los 40 sprites y las paletas, y dibuja cada cuadro como lo haría la PPU;
`pc/gbshim_raylib.c` es la ventana y el teclado.

**Pong portable.** `game.c` solo usa enteros y las funciones de `hal.h`, y `sound.c` reproduce
los efectos nota por nota pidiendo solo una frecuencia (`hal_tone`). Por eso se puede llevar a
otro hardware escribiendo una nueva implementación de `hal.h`.

## Pruebas

`make test` corre el juego sin ventana con guiones de botones (`pruebas/demo.txt`, `pruebas/mario.txt`)
y guarda capturas `.ppm` en `pruebas/capturas/`. `python pruebas/hoja.py pruebas/capturas/demo demo.png`
las junta en una sola imagen (necesita `pip install pillow`).

## Limitaciones conocidas

- El simulador de PC **no imita** el procesador, el sonido (los registros `NRxx` son variables
  sueltas: en el PC los juegos corren en silencio), los bloqueos de VRAM ni el límite de 10 sprites
  por línea. Algo puede verse bien en el `.exe` y fallar en la consola: probar siempre también la ROM.
- Mario y el menú usan GBDK directamente: esta carpeta compila para Game Boy y para PC, no para el
  procesador FemtoRV.
- Si el enlazador de GBDK indica que el código no cabe en 32 KB, hay que pasar a una ROM con bancos.

## Autores

(Completar con los nombres del equipo.)
