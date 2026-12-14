CROSS ?= riscv64-unknown-elf

CC = $(CROSS)-gcc
OBJCOPY = $(CROSS)-objcopy
OBJDUMP = $(CROSS)-objdump
SIZE = $(CROSS)-size

RTL = ../../../digital_UN/basic_circuits/test_peripherals/rtl

CFLAGS = -march=rv32i -mabi=ilp32 \
         -Os -ffreestanding -fno-builtin \
         -fno-pic -fno-pie \
         -fno-stack-protector \
         -msmall-data-limit=0 \
         -ffunction-sections -fdata-sections \
         -I. -I..

LDFLAGS = -nostdlib -nostartfiles \
          -T bram.ld \
          -Wl,--gc-sections \
          -Wl,--no-relax \
          -Wl,--build-id=none \
          -Wl,-Map=firmware.map

SRC = start.S \
      main_femto.c \
      ../game.c \
      ../hal_femto.c \
      ../sound.c \
      ../tiles.c

HEADERS = $(wildcard ../*.h) gb/gb.h

all: firmware.hex

firmware.elf: $(SRC) $(HEADERS) bram.ld
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRC) -lgcc -o $@
	$(SIZE) $@

firmware.bin: firmware.elf
	$(OBJCOPY) -O binary $< $@

firmware.hex: firmware.bin bin2hex.py
	python3 bin2hex.py $< $@

install: firmware.hex
	cp firmware.hex $(RTL)/firmware.hex

disasm: firmware.elf
	$(OBJDUMP) -d $< > firmware.lst

clean:
	rm -f firmware.elf firmware.bin firmware.hex
	rm -f firmware.lst firmware.map

.PHONY: all install disasm clean

