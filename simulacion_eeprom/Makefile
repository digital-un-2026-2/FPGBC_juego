IVERILOG ?= iverilog
VVP      ?= vvp
IVFLAGS  ?= -g2012 -Wall

BUILD_DIR := build
LOG_DIR   := logs

.PHONY: all sim-all sim-i2c sim-mmio clean help

all: sim-all

$(BUILD_DIR) $(LOG_DIR):
	@mkdir -p $@

sim-i2c: $(BUILD_DIR) $(LOG_DIR)
	$(IVERILOG) $(IVFLAGS) -o $(BUILD_DIR)/tb_perip_i2c.vvp \
		perip_i2c.v st24c04_model.v tb_perip_i2c.v
	$(VVP) $(BUILD_DIR)/tb_perip_i2c.vvp 2>&1 | tee $(LOG_DIR)/tb_perip_i2c.log

sim-mmio: $(BUILD_DIR) $(LOG_DIR)
	$(IVERILOG) $(IVFLAGS) -o $(BUILD_DIR)/tb_perip_i2c_mmio.vvp \
		perip_i2c.v st24c04_model.v tb_perip_i2c_mmio.v
	$(VVP) $(BUILD_DIR)/tb_perip_i2c_mmio.vvp 2>&1 | tee $(LOG_DIR)/tb_perip_i2c_mmio.log

sim-all: sim-i2c sim-mmio

clean:
	rm -rf $(BUILD_DIR) $(LOG_DIR)/*.vcd

help:
	@echo "Objetivos disponibles:"
	@echo "  make sim-i2c   - Simula perip_i2c + ST24C04 (19 pruebas I2C/EEPROM)"
	@echo "  make sim-mmio  - Simula interfaz MMIO/CSR de perip_i2c (10 pruebas)"
	@echo "  make sim-all   - Ejecuta sim-i2c y sim-mmio"
	@echo "  make clean     - Elimina build/ y archivos .vcd generados"
