# Makefile para Windows (MinGW-w64 / w64devkit) con raylib
RAYLIB = .

CC           = gcc
CFLAGS_EXTRA =
CFLAGS       = -std=c99 -Wall -Wextra -O2 -I../include -I$(RAYLIB)/include $(CFLAGS_EXTRA)
LDFLAGS      = -L$(RAYLIB)/lib
LIBS         = -lraylib -lopengl32 -lgdi32 -lwinmm
GAME_SRC     = ../src/game.c ../assets/tiles.c ../src/sound.c
SRC          = ../src/main.c $(GAME_SRC) ../src/hal_pc.c
HDR          = ../include/hal.h ../include/game.h ../include/tiles.h ../include/sound.h

pong.exe: $(SRC) $(HDR)
	$(CC) $(CFLAGS) -o pong.exe $(SRC) $(LDFLAGS) $(LIBS)

clean:
	rm -f pong.exe

.PHONY: clean
