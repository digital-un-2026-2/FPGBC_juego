# Makefile - Pong para la consola FPGBC (SoC oficial + cartucho).
#
# Requisitos: haber generado el SoC con soc/consola_target.py (crea
# build/consola/software/include/generated/...). Se compila dentro de
# "pixi shell" de FPGBC_digital_UN.
#
#   make             -> pong.bin           (cargar con: litex_term /dev/ttyUSB0 --kernel=pong.bin)
#   make cartucho    -> pong_cartucho.gb   (quemar con Quemador/pc/fpgbc_cart.py)
#
# La logica del juego se toma de ../../../../Juegos/Pong (game.c, link.c, tiles.c, main.c)
# sin copiarla: si alguien mejora el juego, aqui se recompila igual.

BUILD_DIR   ?= ../../build/consola
PONG_DIR    ?= ../../../../Juegos/Pong
PONG_SRC    := $(PONG_DIR)/src
PONG_INC    := $(PONG_DIR)/include
PONG_ASSETS := $(PONG_DIR)/assets
DIGITAL_UN  ?= ../../../../FPGBC_digital_UN
GFX_DIR     ?= $(DIGITAL_UN)/soc/FPGBC_pantalla/sw
BOOT_DIR    := ../cart_boot

include $(BUILD_DIR)/software/include/generated/variables.mak
include $(SOC_DIRECTORY)/software/common.mak

# hal_scene.c y game.c en esta carpeta reemplazan a hal_pc.c / game.c de Juegos/Pong
# para aprovechar el HUD 15x15 de video_scene y la EEPROM oficial (lib_unal).
INCLUDES += -I. -I$(PONG_INC) -I$(GFX_DIR) -I$(DIGITAL_UN)/firmware
OBJECTS = crt0.o main.o game.o link.o tiles.o hal_scene.o gfx.o

COMMA = ,
REGULAR_LIBS = $(filter-out $(ALWAYS_LINK_LIBS),$(LIBS))
ALWAYS_LINK_LIBFLAGS = $(if $(ALWAYS_LINK_LIBS),-Wl$(COMMA)--whole-archive $(ALWAYS_LINK_LIBS:lib%=-l%) -Wl$(COMMA)--no-whole-archive)

all: pong.bin
	$(PYTHON) -m litex.soc.software.memusage pong.elf $(BUILD_DIR)/software/include/generated/regions.ld $(TRIPLE)

%.bin: %.elf
	$(OBJCOPY) -O binary $< $@
	chmod -x $@

pong.elf: $(OBJECTS)
	$(CC) $(LDFLAGS) -T linker.ld -N -o $@ \
		$(OBJECTS) \
		$(PACKAGES:%=-L$(BUILD_DIR)/software/%) \
		-Wl,--start-group \
		$(REGULAR_LIBS:lib%=-l%) \
		$(ALWAYS_LINK_LIBFLAGS) \
		-Wl,--end-group \
		-Wl,--gc-sections \
		-Wl,-Map,$@.map
	chmod -x $@

# ---- Imagen para el cartucho ----
cart_boot.elf: $(BOOT_DIR)/cart_boot.S $(BOOT_DIR)/cart_boot.ld
	$(TARGET_PREFIX)gcc -march=rv32i -mabi=ilp32 -nostdlib -T $(BOOT_DIR)/cart_boot.ld $< -o $@

cart_boot.bin: cart_boot.elf
	$(OBJCOPY) -O binary $< $@

cartucho: pong_cartucho.gb

pong_cartucho.gb: cart_boot.bin pong.bin
	$(PYTHON) $(BOOT_DIR)/empaquetar_cartucho.py cart_boot.bin pong.bin $@ \
		--titulo "PONG RISCV" --destino $(MAIN_RAM_BASE) --ram $(MAIN_RAM_SIZE)

MAIN_RAM_BASE = $(shell sed -n 's/^\#define MAIN_RAM_BASE \(0x[0-9a-fA-F]*\).*/\1/p' $(BUILD_DIR)/software/include/generated/mem.h)
MAIN_RAM_SIZE = $(shell sed -n 's/^\#define MAIN_RAM_SIZE \(0x[0-9a-fA-F]*\).*/\1/p' $(BUILD_DIR)/software/include/generated/mem.h)

-include $(OBJECTS:.o=.d)

# Directorio local primero (game.c y hal_scene.c para video_scene 15x15);
# luego PONG_SRC para que main.c sea el de Pong y no el de la BIOS.
VPATH = .:$(PONG_SRC):$(PONG_ASSETS):$(CPU_DIRECTORY):$(GFX_DIR)

%.o: %.c
	$(compile)

%.o: %.S
	$(assemble)

clean:
	$(RM) $(OBJECTS) $(OBJECTS:.o=.d) pong.elf pong.elf.map pong.bin cart_boot.elf cart_boot.bin pong_cartucho.gb

.PHONY: all clean cartucho
