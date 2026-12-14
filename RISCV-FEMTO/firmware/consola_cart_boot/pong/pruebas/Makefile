# Pruebas en el PC del Pong final de la consola (no es simulacion RTL: corre en segundos).
#
#   make                 compila y corre las 22 pruebas
#   make detalle         igual, pero imprime la pantalla HUD en las pruebas que la muestran
#   make clean
#
# Rutas: por defecto asume que FPGBC_juego esta como submodulo dentro de
# FPGBC_digital_UN (firmware/FPGBC_juego). Si no, indique donde esta lib_unal:
#   make LIB_UNAL_DIR=/ruta/a/FPGBC_digital_UN/firmware

CC ?= gcc
JUEGO_DIR    ?= ..
PONG_DIR     ?= ../../../../../Juegos/Pong
LIB_UNAL_DIR ?= ../../../../../..

ifeq ($(wildcard $(LIB_UNAL_DIR)/lib_unal/eeprom_perfil.c),)
$(error No encuentro lib_unal en '$(LIB_UNAL_DIR)'. Use: make LIB_UNAL_DIR=/ruta/a/FPGBC_digital_UN/firmware)
endif

CFLAGS += -std=c11 -O1 -g -Wall -Wno-unused-function -DUSE_SOUND \
          -I. -Istub -I$(JUEGO_DIR) -I$(PONG_DIR)/include -I$(LIB_UNAL_DIR) -I$(LIB_UNAL_DIR)/lib_unal

OBJ = obj
UNA_CONSOLA = envoltura_juego consola_falsa link sound eeprom_perfil eeprom_scores
OBJS = $(foreach c,a b,$(addprefix $(OBJ)/$(c)_,$(addsuffix .o,$(UNA_CONSOLA)))) $(OBJ)/tiles.o $(OBJ)/test_pong.o

vpath %.c . $(PONG_DIR)/src $(PONG_DIR)/assets $(LIB_UNAL_DIR)/lib_unal

all: test_pong
	./test_pong

detalle: test_pong
	./test_pong -v

test_pong: $(OBJS)
	$(CC) -o $@ $^

# Cada archivo de la consola se compila dos veces (consola a y consola b)
$(OBJ)/a_%.o: %.c | $(OBJ)
	$(CC) $(CFLAGS) -DCONSOLA=a -include renombrar.h -c $< -o $@
$(OBJ)/b_%.o: %.c | $(OBJ)
	$(CC) $(CFLAGS) -DCONSOLA=b -include renombrar.h -c $< -o $@
$(OBJ)/tiles.o: tiles.c | $(OBJ)
	$(CC) $(CFLAGS) -c $< -o $@
$(OBJ)/test_pong.o: test_pong.c pruebas.h | $(OBJ)
	$(CC) $(CFLAGS) -c $< -o $@
$(OBJ)/a_envoltura_juego.o $(OBJ)/b_envoltura_juego.o: $(JUEGO_DIR)/game.c pruebas.h renombrar.h

$(OBJ):
	mkdir -p $@

clean:
	rm -rf $(OBJ) test_pong test_pong.exe

.PHONY: all detalle clean
