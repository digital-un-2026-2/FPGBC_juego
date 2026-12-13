# =============================================================================
# Makefile - FPGBC Pong RISC-V + Persistencia EEPROM ST24C04 (I2C)
# Placa: Funnyplaying FPGBC (Gowin GW2AR-LV18EQ144PC8/I7 @ 40 MHz)
# Pines EEPROM fisicos: i2c_sda = Pin 23, i2c_scl = Pin 24 (LVCMOS33 PULL_MODE=UP)
# =============================================================================

SHELL       := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

CROSS       ?= riscv64-unknown-elf
CC          := $(CROSS)-gcc
OBJCOPY     := $(CROSS)-objcopy
SIZE        := $(CROSS)-size
YOSYS       ?= yosys
PYTHON      ?= python3

RV_ARCH     := -march=rv32i_zicsr -mabi=ilp32
CFLAGS      := $(RV_ARCH) -Os -std=c99 -Wall -Wextra \
               -ffreestanding -fno-builtin -ffunction-sections -fdata-sections \
               -Ifirmware/common
LDFLAGS     := -nostdlib -nostartfiles -T firmware/common/linker.ld \
               -Wl,--gc-sections -Wl,--print-memory-usage

PONG_SRCS   := firmware/common/crt0.S \
               firmware/common/main.c \
               firmware/common/game.c \
               firmware/common/tiles.c \
               firmware/common/link.c \
               firmware/common/sound.c \
               firmware/common/hal_soc.c \
               firmware/common/eeprom_storage.c

SOC_RTL     := rtl/cpu/femtorv32_quark_un_irq.v \
               rtl/memory/bram_32k.v \
               rtl/uart/uart_core.v \
               rtl/uart/perip_uart.v \
               rtl/peripherals/perip_buttons.v \
               rtl/peripherals/perip_timer_sys.v \
               rtl/peripherals/perip_i2c.v \
               rtl/soc/pong_soc.v

PPU_RTL     := rtl/video/perip_ppu.v \
               rtl/video/ppu_mipi_adapter.v

MIPI_RTL    := $(sort $(shell find rtl/video/mipi -name '*.v'))
FULL_RTL    := $(SOC_RTL) $(PPU_RTL) $(MIPI_RTL) rtl/soc/pong_fpgbc_top.v

.PHONY: help fw fw-player1 fw-player2 sim-eeprom mipi-init-table \
        synth-p1 synth-p2 synth-all bitstream flash-p1 flash-p2 clean

help:
	@echo "Objetivos disponibles (FPGBC Pong + EEPROM ST24C04):"
	@echo "  make fw           - Compila firmware RV32I para Player 1 y Player 2"
	@echo "  make sim-eeprom   - Ejecuta la suite completa de simulacion EEPROM (I2C, MMIO y SoC)"
	@echo "  make synth-all    - Compila + sintetiza GW2A (P1 y P2) + audita pines .cst"
	@echo "  make bitstream    - Ejecuta Place & Route + gowin_pack (genera bitstreams/*.fs)"
	@echo "  make flash-p1     - Programa Player 1 en SRAM de la FPGBC (openFPGALoader)"
	@echo "  make flash-p2     - Programa Player 2 en SRAM de la FPGBC (openFPGALoader)"
	@echo "  make clean        - Limpia archivos temporales de build/ y simulacion/"

fw: fw-player1 fw-player2

fw-player1:
	@mkdir -p build/player1
	$(CC) $(CFLAGS) -Ifirmware/player1 $(PONG_SRCS) $(LDFLAGS) -o build/player1/pong_player1.elf
	$(OBJCOPY) -O binary build/player1/pong_player1.elf build/player1/pong_player1.bin
	$(SIZE) build/player1/pong_player1.elf
	$(PYTHON) scripts/bin2hex.py build/player1/pong_player1.bin -o build/player1/pong_player1.hex \
		--words 8192 --max-bytes 24576 --lanes-prefix build/player1/pong_player1_b

fw-player2:
	@mkdir -p build/player2
	$(CC) $(CFLAGS) -Ifirmware/player2 $(PONG_SRCS) $(LDFLAGS) -o build/player2/pong_player2.elf
	$(OBJCOPY) -O binary build/player2/pong_player2.elf build/player2/pong_player2.bin
	$(SIZE) build/player2/pong_player2.elf
	$(PYTHON) scripts/bin2hex.py build/player2/pong_player2.bin -o build/player2/pong_player2.hex \
		--words 8192 --max-bytes 24576 --lanes-prefix build/player2/pong_player2_b

sim-eeprom:
	$(MAKE) -C simulacion/eeprom sim-all

mipi-init-table:
	@mkdir -p build/mipi
	$(PYTHON) scripts/gen_init_mem_table.py --panel build/mipi/init_mem_table.vh

synth-p1: fw-player1 mipi-init-table
	@mkdir -p build/synth_player1
	$(YOSYS) -q -l build/synth_player1/synth.log -p \
		"read_verilog -Ibuild/mipi $(FULL_RTL); \
		chparam -set INIT_FILE_B0 \"build/player1/pong_player1_b0.hex\" \
		        -set INIT_FILE_B1 \"build/player1/pong_player1_b1.hex\" \
		        -set INIT_FILE_B2 \"build/player1/pong_player1_b2.hex\" \
		        -set INIT_FILE_B3 \"build/player1/pong_player1_b3.hex\" pong_fpgbc_top; \
		synth_gowin -family gw2a -top pong_fpgbc_top -json build/synth_player1/pong_fpgbc_player1.json; \
		check -assert; stat"
	@grep -A 45 "=== pong_fpgbc_top ===" build/synth_player1/synth.log

synth-p2: fw-player2 mipi-init-table
	@mkdir -p build/synth_player2
	$(YOSYS) -q -l build/synth_player2/synth.log -p \
		"read_verilog -Ibuild/mipi $(FULL_RTL); \
		chparam -set INIT_FILE_B0 \"build/player2/pong_player2_b0.hex\" \
		        -set INIT_FILE_B1 \"build/player2/pong_player2_b1.hex\" \
		        -set INIT_FILE_B2 \"build/player2/pong_player2_b2.hex\" \
		        -set INIT_FILE_B3 \"build/player2/pong_player2_b3.hex\" pong_fpgbc_top; \
		synth_gowin -family gw2a -top pong_fpgbc_top -json build/synth_player2/pong_fpgbc_player2.json; \
		check -assert; stat"
	@grep -A 45 "=== pong_fpgbc_top ===" build/synth_player2/synth.log

synth-all: synth-p1 synth-p2
	$(PYTHON) scripts/check_constraints.py \
		--cst constraints/fpgbc_gw2ar18.cst \
		--p1-json build/synth_player1/pong_fpgbc_player1.json \
		--p2-json build/synth_player2/pong_fpgbc_player2.json
	@echo "=== SINTESIS GW2A P1 + P2 Y AUDITORIA DE PINES SUPERADAS ==="

bitstream: synth-all
	bash scripts/generar_fs.sh both

flash-p1:
	bash scripts/flash_fpgbc.sh player1 ram

flash-p2:
	bash scripts/flash_fpgbc.sh player2 ram

clean:
	rm -rf build
	$(MAKE) -C simulacion/eeprom clean
