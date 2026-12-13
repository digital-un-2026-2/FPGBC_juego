# =============================================================================
# Makefile - Suite reproducible de verificacion EEPROM ST24C04 + perip_i2c
# Directorio de ejecucion: simulacion/eeprom/
# =============================================================================

SHELL       := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

CROSS       ?= riscv64-unknown-elf
CC          := $(CROSS)-gcc
OBJCOPY     := $(CROSS)-objcopy
SIZE        := $(CROSS)-size
IVERILOG    ?= iverilog
VVP         ?= vvp
PYTHON      ?= python3

RTL_ROOT    := ../../rtl
FW_ROOT     := ../../firmware
LINKER_LD   := $(FW_ROOT)/common/linker.ld
BIN2HEX     := ../../scripts/bin2hex.py

RV_ARCH     := -march=rv32i_zicsr -mabi=ilp32
CFLAGS      := $(RV_ARCH) -Os -std=c99 -Wall -Wextra \
               -ffreestanding -fno-builtin -ffunction-sections -fdata-sections \
               -I$(FW_ROOT)/common
LDFLAGS     := -nostdlib -nostartfiles -T $(LINKER_LD) \
               -Wl,--gc-sections -Wl,--print-memory-usage

I2C_RTL     := $(RTL_ROOT)/peripherals/perip_i2c.v
EEPROM_MDL  := st24c04_model.v

SOC_RTL     := $(RTL_ROOT)/cpu/femtorv32_quark_un_irq.v \
               $(RTL_ROOT)/memory/bram_32k.v \
               $(RTL_ROOT)/uart/uart_core.v \
               $(RTL_ROOT)/uart/perip_uart.v \
               $(RTL_ROOT)/peripherals/perip_buttons.v \
               $(RTL_ROOT)/peripherals/perip_timer_sys.v \
               $(I2C_RTL) \
               $(RTL_ROOT)/soc/pong_soc.v

BUILD_DIR   := build
LOG_DIR     := logs

.PHONY: help dirs sim-i2c sim-mmio build-soc-fw sim-soc sim-all clean

help:
	@echo "Suite de simulacion EEPROM ST24C04 (simulacion/eeprom/):"
	@echo "  make sim-i2c   - Testbench unitario I2C + ST24C04 (19 casos)"
	@echo "  make sim-mmio  - Testbench de interfaz CSR/MMIO (10 casos)"
	@echo "  make sim-soc   - Testbench de integracion pong_soc + FemtoRV32 + ST24C04"
	@echo "  make sim-all   - Ejecuta los 3 testbenches completos"
	@echo "  make clean     - Limpia build/ y logs/"

dirs:
	@mkdir -p $(BUILD_DIR) $(LOG_DIR)

sim-i2c: dirs
	$(IVERILOG) -g2012 -Wall -o $(BUILD_DIR)/tb_perip_i2c.vvp $(I2C_RTL) $(EEPROM_MDL) tb_perip_i2c.v
	$(VVP) $(BUILD_DIR)/tb_perip_i2c.vvp 2>&1 | tee $(LOG_DIR)/tb_perip_i2c.log

sim-mmio: dirs
	$(IVERILOG) -g2012 -Wall -o $(BUILD_DIR)/tb_perip_i2c_mmio.vvp $(I2C_RTL) $(EEPROM_MDL) tb_perip_i2c_mmio.v
	$(VVP) $(BUILD_DIR)/tb_perip_i2c_mmio.vvp 2>&1 | tee $(LOG_DIR)/tb_perip_i2c_mmio.log

build-soc-fw: dirs
	$(CC) $(CFLAGS) $(FW_ROOT)/common/crt0.S fw_soc_eeprom_test.c $(LDFLAGS) -o $(BUILD_DIR)/fw_soc_eeprom.elf 2>&1 | tee $(LOG_DIR)/build_soc_fw.log
	$(OBJCOPY) -O binary $(BUILD_DIR)/fw_soc_eeprom.elf $(BUILD_DIR)/fw_soc_eeprom.bin
	$(SIZE) $(BUILD_DIR)/fw_soc_eeprom.elf | tee -a $(LOG_DIR)/build_soc_fw.log
	$(PYTHON) $(BIN2HEX) $(BUILD_DIR)/fw_soc_eeprom.bin -o $(BUILD_DIR)/fw_soc_eeprom.hex \
		--words 8192 --max-bytes 24576 --lanes-prefix $(BUILD_DIR)/fw_soc_eeprom_b | tee -a $(LOG_DIR)/build_soc_fw.log

sim-soc: build-soc-fw
	$(IVERILOG) -g2012 -Wall -o $(BUILD_DIR)/tb_soc_eeprom.vvp $(SOC_RTL) $(EEPROM_MDL) tb_soc_eeprom.v
	$(VVP) $(BUILD_DIR)/tb_soc_eeprom.vvp 2>&1 | tee $(LOG_DIR)/tb_soc_eeprom.log

sim-all: sim-i2c sim-mmio sim-soc
	@echo "=== SUITE EEPROM COMPLETA SUPERADA ==="

clean:
	rm -rf $(BUILD_DIR) $(LOG_DIR)
