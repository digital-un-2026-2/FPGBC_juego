# Makefile - Mario + Pong como programa de PC (Windows, w64devkit + raylib)
#
# Genera juegos.exe: el simulador con ventana. Corre SOLO en Windows y sirve para
# probar y depurar. Lo que se graba en el cartucho es juegos.gb (ver Makefile.gbdk).
#
# RAYLIB = carpeta que contiene "include" y "lib" de raylib.
#   Opcion A (la mas simple): copiar las carpetas include y lib junto a este Makefile -> RAYLIB = .
#   Opcion B (instalador de raylib): RAYLIB = C:/raylib/raylib
#
# Objetivos:
#   make        -> juegos.exe       (jugar con el teclado)
#   make demo   -> juegos_demo.exe  (el juego se juega solo, recorriendo las pantallas)
#   make test   -> pruebas sin ventana (NO necesita raylib); deja capturas en pruebas/capturas
#   make clean
RAYLIB = .

CC           = gcc
CFLAGS_EXTRA =
CFLAGS       = -std=c99 -Wall -Wextra -O2 -Ipc -I. -I$(RAYLIB)/include $(CFLAGS_EXTRA)
LDFLAGS      = -L$(RAYLIB)/lib
LIBS         = -lraylib -lopengl32 -lgdi32 -lwinmm

# El "gb/gb.h" que encuentra el compilador es pc/gb/gb.h (por -Ipc), no el de GBDK
GAME_SRC = main.c mario.c game.c sound.c tiles.c hal_gbdk.c pc/gbshim.c
SRC      = $(GAME_SRC) pc/gbshim_raylib.c
# mario.c incluye estos .c directamente: si cambian, hay que recompilar
DATA     = Tile1.c Tile2.c Mapa.c niveles/NivelesData.c
HDRS     = $(wildcard *.h pc/*.h pc/gb/*.h niveles/*.h)

juegos.exe: $(SRC) $(DATA) $(HDRS)
	$(CC) $(CFLAGS) -o juegos.exe $(SRC) $(LDFLAGS) $(LIBS)

demo: juegos_demo.exe

juegos_demo.exe: $(SRC) $(DATA) $(HDRS)
	$(CC) $(CFLAGS) -DDEMO_AUTOPLAY -o juegos_demo.exe $(SRC) $(LDFLAGS) $(LIBS)

# Pruebas: corren el juego completo con botones de un guion y guardan capturas .ppm
# (se abren con GIMP o IrfanView; pruebas/hoja.py las junta en un PNG).
test: $(GAME_SRC) $(DATA) $(HDRS)
	mkdir -p pruebas/capturas/demo pruebas/capturas/mario
	$(CC) -std=c99 -Wall -Wextra -O2 -DDEMO_AUTOPLAY -Ipc -I. -o pruebas/test_demo $(GAME_SRC) pruebas/plat_test.c
	$(CC) -std=c99 -Wall -Wextra -O2 -Ipc -I. -o pruebas/test_mario $(GAME_SRC) pruebas/plat_test.c
	TEST_FRAMES=7200 TEST_SCRIPT=pruebas/demo.txt TEST_OUT=pruebas/capturas/demo ./pruebas/test_demo
	TEST_FRAMES=720 TEST_SCRIPT=pruebas/mario.txt TEST_OUT=pruebas/capturas/mario ./pruebas/test_mario
	@echo "Capturas en pruebas/capturas/demo y pruebas/capturas/mario"

clean:
	rm -f juegos.exe juegos_demo.exe pruebas/test_demo pruebas/test_demo.exe pruebas/test_mario pruebas/test_mario.exe
	rm -rf pruebas/capturas

.PHONY: demo test clean
