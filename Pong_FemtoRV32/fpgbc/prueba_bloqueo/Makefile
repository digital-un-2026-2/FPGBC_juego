# Makefile - Pong FPGBC con proteccion contra bloqueos.
# Los repositorios externos se utilizan solo como dependencias.

SOC_ROOT ?= $(abspath ../../../../FPGBC_digital_UN)

BUILD_DIR ?= $(SOC_ROOT)/build/FPGBC_unal_platform

include $(BUILD_DIR)/software/include/generated/variables.mak
include $(SOC_DIRECTORY)/software/common.mak

# Directorios de trabajo

GFX_DIR       := $(CURDIR)/sw
JUEGO_DIR     := $(SOC_ROOT)/firmware/FPGBC_juego
PONG_SRC      := $(JUEGO_DIR)/Juegos/Pong/src
PONG_INC      := $(JUEGO_DIR)/Juegos/Pong/include
PONG_ASSETS   := $(JUEGO_DIR)/Juegos/Pong/assets
HAL_SCENE_DIR := $(CURDIR)

INCLUDES += -I$(SOC_ROOT)/firmware
INCLUDES += -I$(GFX_DIR)
INCLUDES += -I$(PONG_INC)

OBJECTS = crt0.o main.o game.o link.o tiles.o hal_scene.o gfx.o

COMMA = ,

REGULAR_LIBS = $(filter-out $(ALWAYS_LINK_LIBS),$(LIBS))

ALWAYS_LINK_LIBFLAGS = $(if $(ALWAYS_LINK_LIBS),-Wl$(COMMA)--whole-archive $(ALWAYS_LINK_LIBS:lib%=-l%) -Wl$(COMMA)--no-whole-archive)

.DEFAULT_GOAL := all

all: pong.bin
	$(PYTHON) -m litex.soc.software.memusage pong.elf $(BUILD_DIR)/software/include/generated/regions.ld $(TRIPLE)

%.bin: %.elf %.lst
	$(OBJCOPY) -O binary $< $@
	chmod -x $@

vpath %.a $(PACKAGES:%=../%)

pong.lst: pong.elf
	$(OBJDUMP) -d -S $< > $@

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

-include $(OBJECTS:.o=.d)

# Directorios donde make buscara los archivos fuente.

VPATH = $(PONG_SRC):$(PONG_ASSETS):$(HAL_SCENE_DIR):$(CPU_DIRECTORY):$(GFX_DIR)

%.o: %.c
	$(compile)

%.o: %.S
	$(assemble)

clean:
	$(RM) $(OBJECTS) $(OBJECTS:.o=.d) pong.elf pong.elf.map pong.lst pong.bin

.PHONY: all clean

# Diagnostico UART para las pruebas de bloqueo
hal_scene.o: INCLUDES += -DHAL_DEBUG

