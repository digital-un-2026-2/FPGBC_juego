# =============================================================================
# Makefile maestro - PONG_RISCV (Funnyplaying FPGBC / GW2AR-LV18EQ144PC8/I7)
# =============================================================================

CROSS       ?= riscv64-unknown-elf
CC          := $(CROSS)-gcc
OBJCOPY     := $(CROSS)-objcopy
OBJDUMP     := $(CROSS)-objdump
SIZE        := $(CROSS)-size
NM          := $(CROSS)-nm

IVERILOG    ?= iverilog
VVP         ?= vvp
VERILATOR   ?= verilator
YOSYS       ?= yosys
PYTHON      ?= python3

# Arquitectura RV32I + Zicsr (femtorv32_quark_un_irq.v)
RV_ARCH     := -march=rv32i_zicsr -mabi=ilp32
CFLAGS_BASE := $(RV_ARCH) -Os -std=c99 -Wall -Wextra \
               -ffreestanding -fno-builtin -ffunction-sections -fdata-sections

BUILD_DIR   := build
STAGE1_DIR  := $(BUILD_DIR)/stage1_check
STAGE2_DIR  := $(BUILD_DIR)/stage2
STAGE3_DIR  := $(BUILD_DIR)/stage3
STAGE4_DIR  := $(BUILD_DIR)/stage4
STAGE5_P1   := $(BUILD_DIR)/player1
STAGE5_P2   := $(BUILD_DIR)/player2
SIM_P1_DIR  := $(BUILD_DIR)/sim_p1
SIM_P2_DIR  := $(BUILD_DIR)/sim_p2
SIM_VIS_P1  := $(BUILD_DIR)/sim_vis_p1
SIM_VIS_P2  := $(BUILD_DIR)/sim_vis_p2
STAGE6_DIR  := $(BUILD_DIR)/stage6
STAGE7_DIR  := $(BUILD_DIR)/stage7
STAGE8_P1   := $(BUILD_DIR)/synth_player1
STAGE8_P2   := $(BUILD_DIR)/synth_player2
VISUAL_DIR  := $(BUILD_DIR)/visual

VISUAL_MODE ?= menu
VISUAL_SRC  ?= 0
VISUAL_FPS  ?= 60
TELEM_BAUD  ?= 921600

CPU_RTL     := rtl/cpu/femtorv32_quark_un_irq.v
BRAM_RTL    := rtl/memory/bram_32k.v
UART_RTL    := rtl/uart/uart_core.v rtl/uart/perip_uart.v
BTN_RTL     := rtl/peripherals/perip_buttons.v
TMR_RTL     := rtl/peripherals/perip_timer_sys.v
PPU_RTL     := rtl/video/perip_ppu.v rtl/video/ppu_mipi_adapter.v
TELEM_RTL   := simulation/telemetry/sim_ppu_snoop.v \
               simulation/telemetry/sim_uart_telemetry.v \
               simulation/telemetry/pong_sim_dual_top.v
MIPI_RTL    := $(sort $(shell find rtl/video/mipi -name '*.v'))
MIPI_MODELS := $(sort $(shell find simulation/models/gowin -name '*.v'))
STAGE2_RTL  := $(CPU_RTL) $(BRAM_RTL) rtl/soc/cpu_mem_top.v
SOC_BASE_RTL:= $(CPU_RTL) $(BRAM_RTL) $(UART_RTL) $(BTN_RTL) $(TMR_RTL) rtl/soc/pong_soc.v
FULL_RTL    := $(SOC_BASE_RTL) $(PPU_RTL) $(MIPI_RTL) rtl/soc/pong_fpgbc_top.v

PONG_SRCS   := firmware/common/main.c \
               firmware/common/game.c \
               firmware/common/tiles.c \
               firmware/common/link.c \
               firmware/common/sound.c
PONG_OBJS   := $(patsubst firmware/common/%.c,$(STAGE1_DIR)/%.o,$(PONG_SRCS))

LDFLAGS_BM  := -nostdlib -nostartfiles -T firmware/common/linker.ld \
               -Wl,--gc-sections -Wl,--print-memory-usage

.PHONY: help check-env check-cpu check-pong-core check-scripts stage1-verify \
        stage2-fw stage2-sim stage2-synth stage2-verify \
        stage4-verify stage3-verify \
        fw-player1 fw-player2 fw-sim-p1 fw-sim-p2 fw-sim-vis-p1 fw-sim-vis-p2 stage5-verify \
        mipi-init-table stage6-sim stage6-synth stage6-verify \
        stage7-single stage7-dual stage7-verify \
        stage8-synth-p1 stage8-synth-p2 stage8-verify \
        visual-build run-visual visual-sim visual-gui visual-test \
        verify-fast verify-all clean

help:
	@echo "Objetivos disponibles:"
	@echo "  [Visual]  make run-visual    - Lanza simulacion RTL Dual-FPGA + UART telemetria $(TELEM_BAUD) + GUI"
	@echo "  [Visual]  make visual-build  - Compila firmware y simulador Verilator en tiempo real"
	@echo "  [Visual]  make visual-sim    - Ejecuta solo simulador RTL + puerto PTY (depuracion)"
	@echo "  [Visual]  make visual-gui PORT=/dev/pts/N - Conecta solo la ventana Python al PTY"
	@echo "  [Visual]  make visual-test   - Ejecuta pruebas automatizadas UART/protocolo/dual-FPGA"
	@echo "  [Etapa 1] make stage1-verify - Verifica herramientas, CPU, nucleo Pong y bin2hex.py"
	@echo "  [Etapa 2] make stage2-verify - Compila, simula y sintetiza CPU + BSRAM 32 KiB"
	@echo "  [Etapa 4] make stage4-verify - Pruebas unitarias y sintesis UART, botones y timer"
	@echo "  [Etapa 3] make stage3-verify - Compila, simula y sintetiza pong_soc completo"
	@echo "  [Etapa 5] make stage5-verify - Compila Pong completo para player1 y player2 (40 MHz)"
	@echo "  [Etapa 6] make stage6-verify - Simula PPU + MIPI DSI 720x720 y sintetiza top"
	@echo "  [Etapa 7] make stage7-verify - Simula jugabilidad 1P y dual-FPGA UART 57600"
	@echo "  [Etapa 8] make stage8-verify - Sintesis GW2A J1/J2, auditoria de pines/BSRAM y scripts"
	@echo "  [Suite]   make verify-fast   - Etapas 1,2,4,3,5,6,8 (~1.5 min)"
	@echo "  [Suite]   make verify-all    - Suite completa Etapas 1..8"
	@echo "  [Comun]   make clean         - Limpia directorio build/"

check-env:
	@echo "=== Verificacion de herramientas ==="
	@$(CC) --version | head -n 1
	@$(IVERILOG) -V | head -n 1
	@$(YOSYS) -V
	@$(PYTHON) --version

check-cpu:
	@mkdir -p $(STAGE1_DIR)
	@echo "=== [1/2] Verificacion Icarus Verilog de $(CPU_RTL) ==="
	$(IVERILOG) -g2012 -Wall -tnull $(CPU_RTL)
	@echo "=== [2/2] Sintesis de prueba Yosys (Gowin GW2A) de $(CPU_RTL) ==="
	$(YOSYS) -q -l $(STAGE1_DIR)/cpu_synth.log \
		-p "read_verilog $(CPU_RTL); synth_gowin -family gw2a -top FemtoRV32; check -assert; stat"
	@grep -E "Number of cells:|LUT|DFF|ALU" $(STAGE1_DIR)/cpu_synth.log | tail -n 20

$(STAGE1_DIR)/%.o: firmware/common/%.c
	@mkdir -p $(STAGE1_DIR)
	$(CC) $(CFLAGS_BASE) -Ifirmware/common -c $< -o $@

check-pong-core: $(PONG_OBJS)
	@echo "=== Tamano del nucleo Pong RV32I (-Os, sin HAL) ==="
	$(SIZE) -t $(PONG_OBJS)
	@echo "=== Simbolos externos requeridos (solo contrato hal.h) ==="
	@$(NM) -u $(PONG_OBJS) | awk '$$1=="U"{print $$2}' | sort -u

check-scripts:
	@mkdir -p $(STAGE1_DIR)
	@echo "=== Prueba unitaria de scripts/bin2hex.py ==="
	@$(PYTHON) -c '\
import subprocess, sys, os; \
d = "$(STAGE1_DIR)"; \
b = os.path.join(d, "sample.bin"); \
h = os.path.join(d, "sample.hex"); \
open(b, "wb").write(bytes([0x13,0x00,0x00,0x00, 0x78,0x56,0x34,0x12])); \
subprocess.run([sys.executable, "scripts/bin2hex.py", b, "-o", h, "--words", "16", "--lanes-prefix", os.path.join(d, "lane_")], check=True); \
lines = open(h).read().splitlines(); \
assert len(lines) == 16 and lines[0] == "00000013" and lines[1] == "12345678" and lines[2] == "00000000", lines[:4]; \
assert open(os.path.join(d, "lane_0.hex")).read().splitlines()[:2] == ["13", "78"]; \
assert open(os.path.join(d, "lane_3.hex")).read().splitlines()[:2] == ["00", "12"]; \
ovf = subprocess.run([sys.executable, "scripts/bin2hex.py", b, "-o", h, "--words", "1"], capture_output=True); \
assert ovf.returncode != 0, "Overflow check failed"; \
print("[check-scripts] PASS: palabras 32b, 4 bancos 8b y deteccion de desbordamiento verificados")'

stage1-verify: check-env check-cpu check-pong-core check-scripts
	@echo "=== ETAPA 1 VERIFICADA CON EXITO ==="

# -----------------------------------------------------------------------------
# Etapa 2: Integracion CPU FemtoRV32 + BSRAM interna 32 KiB
# -----------------------------------------------------------------------------
$(STAGE2_DIR)/crt0.o: firmware/common/crt0.S
	@mkdir -p $(STAGE2_DIR)
	$(CC) $(RV_ARCH) -c $< -o $@

$(STAGE2_DIR)/test_cpu_mem.o: firmware/tests/test_cpu_mem.c
	@mkdir -p $(STAGE2_DIR)
	$(CC) $(CFLAGS_BASE) -c $< -o $@

$(STAGE2_DIR)/test_cpu_mem.elf: $(STAGE2_DIR)/crt0.o $(STAGE2_DIR)/test_cpu_mem.o firmware/common/linker.ld
	$(CC) $(RV_ARCH) $(LDFLAGS_BM) -Wl,-Map=$(STAGE2_DIR)/test_cpu_mem.map \
		$(STAGE2_DIR)/crt0.o $(STAGE2_DIR)/test_cpu_mem.o -o $@
	$(SIZE) -A $@
	$(OBJDUMP) -d -S $@ > $(STAGE2_DIR)/test_cpu_mem.lst

$(STAGE2_DIR)/test_cpu_mem.bin: $(STAGE2_DIR)/test_cpu_mem.elf
	$(OBJCOPY) -O binary $< $@

stage2-fw: $(STAGE2_DIR)/test_cpu_mem.bin
	$(PYTHON) scripts/bin2hex.py $< \
		-o $(STAGE2_DIR)/test_cpu_mem.hex \
		--words 8192 --max-bytes 24576 \
		--lanes-prefix $(STAGE2_DIR)/test_cpu_mem_b

stage2-sim: stage2-fw
	@mkdir -p simulation/results
	@echo "=== Compilacion de simulacion Icarus Verilog (Etapa 2) ==="
	$(IVERILOG) -g2012 -Wall -s tb_cpu_mem -o $(STAGE2_DIR)/tb_cpu_mem.vvp \
		$(STAGE2_RTL) simulation/testbenches/tb_cpu_mem.v
	@echo "=== Ejecucion de simulacion (40 MHz) ==="
	$(VVP) $(STAGE2_DIR)/tb_cpu_mem.vvp | tee simulation/results/tb_cpu_mem.log

stage2-synth: stage2-fw
	@mkdir -p $(STAGE2_DIR)
	@echo "=== Sintesis Yosys Gowin GW2A (cpu_mem_top: FemtoRV32 + BSRAM 32 KiB) ==="
	$(YOSYS) -l $(STAGE2_DIR)/cpu_mem_synth.log \
		-p "read_verilog $(STAGE2_RTL); synth_gowin -family gw2a -top cpu_mem_top -json $(STAGE2_DIR)/cpu_mem_top.json; check -assert; stat" \
		| tail -n 45

stage2-verify: stage2-fw stage2-sim stage2-synth
	@echo "=== ETAPA 2 VERIFICADA (COMPILACION + SIMULACION + SINTESIS GW2A) ==="

# -----------------------------------------------------------------------------
# Etapa 4: Perifericos individuales (UART FIFO, Botones antirrebote, Timer/Sys)
# -----------------------------------------------------------------------------
stage4-verify:
	@mkdir -p $(STAGE4_DIR) simulation/results
	$(IVERILOG) -g2012 -Wall -s tb_uart -o $(STAGE4_DIR)/tb_uart.vvp $(UART_RTL) simulation/testbenches/tb_uart.v
	$(VVP) $(STAGE4_DIR)/tb_uart.vvp | tee simulation/results/tb_uart.log
	$(YOSYS) -q -l $(STAGE4_DIR)/uart_synth.log -p "read_verilog $(UART_RTL); synth_gowin -family gw2a -top perip_uart; check -assert; stat"
	$(IVERILOG) -g2012 -Wall -s tb_buttons -o $(STAGE4_DIR)/tb_buttons.vvp $(BTN_RTL) simulation/testbenches/tb_buttons.v
	$(VVP) $(STAGE4_DIR)/tb_buttons.vvp | tee simulation/results/tb_buttons.log
	$(YOSYS) -q -l $(STAGE4_DIR)/buttons_synth.log -p "read_verilog $(BTN_RTL); synth_gowin -family gw2a -top perip_buttons; check -assert; stat"
	$(IVERILOG) -g2012 -Wall -s tb_timer_sys -o $(STAGE4_DIR)/tb_timer_sys.vvp $(TMR_RTL) simulation/testbenches/tb_timer_sys.v
	$(VVP) $(STAGE4_DIR)/tb_timer_sys.vvp | tee simulation/results/tb_timer_sys.log
	$(YOSYS) -q -l $(STAGE4_DIR)/timer_synth.log -p "read_verilog $(TMR_RTL); synth_gowin -family gw2a -top perip_timer_sys; check -assert; stat"
	@echo "=== ETAPA 4 VERIFICADA (UART + BOTONES + TIMER/SYS) ==="

# -----------------------------------------------------------------------------
# Etapa 3: Integracion del SoC base (pong_soc.v)
# -----------------------------------------------------------------------------
$(STAGE3_DIR)/crt0.o: firmware/common/crt0.S
	@mkdir -p $(STAGE3_DIR)
	$(CC) $(RV_ARCH) -c $< -o $@

$(STAGE3_DIR)/test_soc_perip.o: firmware/tests/test_soc_perip.c
	@mkdir -p $(STAGE3_DIR)
	$(CC) $(CFLAGS_BASE) -c $< -o $@

$(STAGE3_DIR)/test_soc_perip.elf: $(STAGE3_DIR)/crt0.o $(STAGE3_DIR)/test_soc_perip.o firmware/common/linker.ld
	$(CC) $(RV_ARCH) $(LDFLAGS_BM) -Wl,-Map=$(STAGE3_DIR)/test_soc_perip.map \
		$(STAGE3_DIR)/crt0.o $(STAGE3_DIR)/test_soc_perip.o -o $@

$(STAGE3_DIR)/test_soc_perip.bin: $(STAGE3_DIR)/test_soc_perip.elf
	$(OBJCOPY) -O binary $< $@

stage3-fw: $(STAGE3_DIR)/test_soc_perip.bin
	$(PYTHON) scripts/bin2hex.py $< -o $(STAGE3_DIR)/test_soc_perip.hex \
		--words 8192 --max-bytes 24576 --lanes-prefix $(STAGE3_DIR)/test_soc_perip_b

stage3-verify: stage3-fw
	@mkdir -p simulation/results
	$(IVERILOG) -g2012 -Wall -Wno-timescale -s tb_soc_base -o $(STAGE3_DIR)/tb_soc_base.vvp \
		$(SOC_BASE_RTL) simulation/testbenches/tb_soc_base.v
	$(VVP) $(STAGE3_DIR)/tb_soc_base.vvp | tee simulation/results/tb_soc_base.log
	$(YOSYS) -q -l $(STAGE3_DIR)/pong_soc_synth.log -p \
		"read_verilog $(SOC_BASE_RTL); synth_gowin -family gw2a -top pong_soc; check -assert; stat"
	@grep -A 30 "=== pong_soc ===" $(STAGE3_DIR)/pong_soc_synth.log
	@echo "=== ETAPA 3 VERIFICADA (pong_soc BASE) ==="

# -----------------------------------------------------------------------------
# Etapa 5: Firmware completo de Pong (player1, player2 y variantes simulacion)
# -----------------------------------------------------------------------------
PONG_FW_SRCS := $(PONG_SRCS) firmware/common/hal_soc.c

define BUILD_PONG_FW
$(1)/crt0.o: firmware/common/crt0.S
	@mkdir -p $(1)
	$(CC) $(RV_ARCH) -c $$< -o $$@

$(1)/%.o: firmware/common/%.c
	@mkdir -p $(1)
	$(CC) $(CFLAGS_BASE) $(3) -Ifirmware/$(2) -Ifirmware/common -c $$< -o $$@

$(1)/pong_$(2).elf: $(1)/crt0.o $(patsubst firmware/common/%.c,$(1)/%.o,$(PONG_FW_SRCS)) firmware/common/linker.ld
	$(CC) $(RV_ARCH) $(LDFLAGS_BM) -Wl,-Map=$(1)/pong_$(2).map \
		$(1)/crt0.o $(patsubst firmware/common/%.c,$(1)/%.o,$(PONG_FW_SRCS)) -o $$@
	$(SIZE) -A $$@
	$(OBJDUMP) -d -S $$@ > $(1)/pong_$(2).lst

$(1)/pong_$(2).bin: $(1)/pong_$(2).elf
	$(OBJCOPY) -O binary $$< $$@

$(1)/pong_$(2).hex: $(1)/pong_$(2).bin
	$(PYTHON) scripts/bin2hex.py $$< -o $$@ \
		--words 8192 --max-bytes 24576 --lanes-prefix $(1)/pong_$(2)_b
endef

$(eval $(call BUILD_PONG_FW,$(STAGE5_P1),player1,))
$(eval $(call BUILD_PONG_FW,$(STAGE5_P2),player2,))
$(eval $(call BUILD_PONG_FW,$(SIM_P1_DIR),player1,-DTIMER_FRAME_CYCLES=110000u -DFORCE_TIMER_FRAME))
$(eval $(call BUILD_PONG_FW,$(SIM_P2_DIR),player2,-DTIMER_FRAME_CYCLES=110000u -DFORCE_TIMER_FRAME))
$(eval $(call BUILD_PONG_FW,$(SIM_VIS_P1),player1,-DTIMER_FRAME_CYCLES=96000u -DFORCE_TIMER_FRAME))
$(eval $(call BUILD_PONG_FW,$(SIM_VIS_P2),player2,-DTIMER_FRAME_CYCLES=96000u -DFORCE_TIMER_FRAME))

fw-player1:    $(STAGE5_P1)/pong_player1.hex
fw-player2:    $(STAGE5_P2)/pong_player2.hex
fw-sim-p1:     $(SIM_P1_DIR)/pong_player1.hex
fw-sim-p2:     $(SIM_P2_DIR)/pong_player2.hex
fw-sim-vis-p1: $(SIM_VIS_P1)/pong_player1.hex
fw-sim-vis-p2: $(SIM_VIS_P2)/pong_player2.hex

stage5-verify: fw-player1 fw-player2 fw-sim-p1 fw-sim-p2
	@cmp -s $(STAGE5_P1)/pong_player1.bin $(STAGE5_P2)/pong_player2.bin && \
		{ echo "ERROR: player1 y player2 son identicos (deben diferir en PLAYER_ID)"; exit 1; } || \
		echo "[stage5-verify] OK: binarios player1 y player2 distintos y verificados"
	@echo "=== ETAPA 5 VERIFICADA (FIRMWARE PONG J1 Y J2 COMPILADO) ==="

# -----------------------------------------------------------------------------
# Etapa 6: PPU 160x144 + Adaptador MIPI DSI 720x720 + Top integrado
# -----------------------------------------------------------------------------
build/mipi/init_mem_table.vh: rtl/video/mipi/init_sequencer/init_mem.hex scripts/gen_init_mem_table.py
	@mkdir -p build/mipi
	$(PYTHON) scripts/gen_init_mem_table.py --capture $< $@

mipi-init-table: build/mipi/init_mem_table.vh

stage6-sim: fw-player1 build/mipi/init_mem_table.vh
	@mkdir -p $(STAGE6_DIR) simulation/results
	$(IVERILOG) -g2012 -Wall -Wno-timescale -I build/mipi -s tb_ppu -o $(STAGE6_DIR)/tb_ppu.vvp \
		$(PPU_RTL) simulation/testbenches/tb_ppu.v
	$(VVP) $(STAGE6_DIR)/tb_ppu.vvp | tee simulation/results/tb_ppu.log
	$(IVERILOG) -g2012 -Wall -Wno-timescale -I build/mipi -s tb_pong_mipi_full -o $(STAGE6_DIR)/tb_pong_mipi_full.vvp \
		$(MIPI_MODELS) $(FULL_RTL) simulation/testbenches/tb_pong_mipi_full.v
	$(VVP) $(STAGE6_DIR)/tb_pong_mipi_full.vvp | tee simulation/results/tb_pong_mipi_full.log
	$(PYTHON) scripts/verify_ppm.py simulation/results/pong_title_mipi_720x720.ppm

stage6-synth: fw-player1 build/mipi/init_mem_table.vh
	@mkdir -p $(STAGE6_DIR)
	$(YOSYS) -q -l $(STAGE6_DIR)/perip_ppu_synth.log -p \
		"read_verilog $(PPU_RTL); synth_gowin -family gw2a -top perip_ppu; check -assert; stat"
	@grep -A 25 "=== perip_ppu ===" $(STAGE6_DIR)/perip_ppu_synth.log
	$(YOSYS) -q -l $(STAGE6_DIR)/pong_fpgbc_top_synth.log -p \
		"read_verilog -Ibuild/mipi $(FULL_RTL); \
		chparam -set INIT_FILE_B0 \"$(STAGE5_P1)/pong_player1_b0.hex\" \
		        -set INIT_FILE_B1 \"$(STAGE5_P1)/pong_player1_b1.hex\" \
		        -set INIT_FILE_B2 \"$(STAGE5_P1)/pong_player1_b2.hex\" \
		        -set INIT_FILE_B3 \"$(STAGE5_P1)/pong_player1_b3.hex\" pong_fpgbc_top; \
		synth_gowin -family gw2a -top pong_fpgbc_top -json $(STAGE6_DIR)/pong_fpgbc_top.json; \
		check -assert; stat"
	@grep -A 45 "=== pong_fpgbc_top ===" $(STAGE6_DIR)/pong_fpgbc_top_synth.log

stage6-verify: stage6-sim stage6-synth
	@echo "=== ETAPA 6 VERIFICADA (PPU + MIPI DSI 720x720 + SINTESIS GW2A) ==="

# -----------------------------------------------------------------------------
# Etapa 7: Simulacion completa de jugabilidad (1P IA y Dual-FPGA 1 VS 1 UART)
# -----------------------------------------------------------------------------
stage7-single: fw-sim-p1
	@mkdir -p $(STAGE7_DIR) simulation/results
	$(IVERILOG) -g2012 -Wall -Wno-timescale -s tb_pong_single -o $(STAGE7_DIR)/tb_pong_single.vvp \
		$(SOC_BASE_RTL) rtl/video/perip_ppu.v simulation/testbenches/tb_pong_single.v
	$(VVP) $(STAGE7_DIR)/tb_pong_single.vvp | tee simulation/results/tb_pong_single.log

stage7-dual: fw-sim-p1 fw-sim-p2
	@mkdir -p $(STAGE7_DIR) simulation/results
	$(IVERILOG) -g2012 -Wall -Wno-timescale -s tb_dual_fpga -o $(STAGE7_DIR)/tb_dual_fpga.vvp \
		$(SOC_BASE_RTL) rtl/video/perip_ppu.v simulation/testbenches/tb_dual_fpga.v
	$(VVP) $(STAGE7_DIR)/tb_dual_fpga.vvp | tee simulation/results/tb_dual_fpga.log

stage7-verify: stage7-single stage7-dual
	@echo "=== ETAPA 7 VERIFICADA (JUGABILIDAD 1P + DUAL-FPGA 1 VS 1 UART) ==="

# -----------------------------------------------------------------------------
# Etapa 8: Sintesis completa GW2A J1/J2, restricciones fisicas y scripts PnR
# -----------------------------------------------------------------------------
stage8-synth-p1: fw-player1 build/mipi/init_mem_table.vh
	@mkdir -p $(STAGE8_P1)
	$(YOSYS) -q -l $(STAGE8_P1)/synth.log -p \
		"read_verilog -Ibuild/mipi $(FULL_RTL); \
		chparam -set INIT_FILE_B0 \"$(STAGE5_P1)/pong_player1_b0.hex\" \
		        -set INIT_FILE_B1 \"$(STAGE5_P1)/pong_player1_b1.hex\" \
		        -set INIT_FILE_B2 \"$(STAGE5_P1)/pong_player1_b2.hex\" \
		        -set INIT_FILE_B3 \"$(STAGE5_P1)/pong_player1_b3.hex\" pong_fpgbc_top; \
		synth_gowin -family gw2a -top pong_fpgbc_top -json $(STAGE8_P1)/pong_fpgbc_player1.json; \
		check -assert; stat"

stage8-synth-p2: fw-player2 build/mipi/init_mem_table.vh
	@mkdir -p $(STAGE8_P2)
	$(YOSYS) -q -l $(STAGE8_P2)/synth.log -p \
		"read_verilog -Ibuild/mipi $(FULL_RTL); \
		chparam -set INIT_FILE_B0 \"$(STAGE5_P2)/pong_player2_b0.hex\" \
		        -set INIT_FILE_B1 \"$(STAGE5_P2)/pong_player2_b1.hex\" \
		        -set INIT_FILE_B2 \"$(STAGE5_P2)/pong_player2_b2.hex\" \
		        -set INIT_FILE_B3 \"$(STAGE5_P2)/pong_player2_b3.hex\" pong_fpgbc_top; \
		synth_gowin -family gw2a -top pong_fpgbc_top -json $(STAGE8_P2)/pong_fpgbc_player2.json; \
		check -assert; stat"

stage8-verify: stage8-synth-p1 stage8-synth-p2
	$(PYTHON) scripts/check_constraints.py \
		--cst constraints/fpgbc_gw2ar18.cst \
		--p1-json $(STAGE8_P1)/pong_fpgbc_player1.json \
		--p2-json $(STAGE8_P2)/pong_fpgbc_player2.json
	bash -n scripts/build_bitstream.sh scripts/flash_fpgbc.sh
	@echo "=== ETAPA 8 VERIFICADA (SINTESIS GW2A J1/J2 + PINES + SCRIPTS) ==="

# -----------------------------------------------------------------------------
# Simulacion en Tiempo Real + UART Virtual PTY + Visualizador Python
# (GB Link interno permanece fijo a 57600 8N1; telemetria virtual a TELEM_BAUD)
# -----------------------------------------------------------------------------
$(VISUAL_DIR)/Vpong_sim_dual_top: $(SOC_BASE_RTL) rtl/video/perip_ppu.v $(TELEM_RTL) simulation/telemetry/sim_main.cpp Makefile
	@mkdir -p $(VISUAL_DIR)
	$(VERILATOR) --cc --exe -O3 --x-assign fast --x-initial fast --noassert \
		-GTELEM_BAUD=$(TELEM_BAUD) \
		-Wno-WIDTH -Wno-UNOPTFLAT -Wno-CASEINCOMPLETE -Wno-TIMESCALEMOD \
		-Wno-UNSIGNED -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
		-CFLAGS "-O3 -march=native -fno-stack-protector -DDEFAULT_TELEM_BAUD=$(TELEM_BAUD)" \
		-Mdir $(VISUAL_DIR) --top-module pong_sim_dual_top \
		$(SOC_BASE_RTL) rtl/video/perip_ppu.v $(TELEM_RTL) simulation/telemetry/sim_main.cpp
	$(MAKE) -s -C $(VISUAL_DIR) -f Vpong_sim_dual_top.mk -j $$(nproc) \
		OPT_FAST="-O3 -march=native -fno-stack-protector" OPT_SLOW="-O2" OPT_GLOBAL="-O3"

visual-build: fw-sim-vis-p1 fw-sim-vis-p2 $(VISUAL_DIR)/Vpong_sim_dual_top
	@chmod +x visual/uart_bridge.py visual/pong_viewer.py visual/test_uart_protocol.py
	@echo "=== SIMULADOR TIEMPO REAL COMPILADO: $(VISUAL_DIR)/Vpong_sim_dual_top (TELEM_BAUD=$(TELEM_BAUD)) ==="

run-visual: visual-build
	$(PYTHON) visual/uart_bridge.py \
		--sim-bin $(VISUAL_DIR)/Vpong_sim_dual_top \
		--mode $(VISUAL_MODE) \
		--source $(VISUAL_SRC) \
		--fps $(VISUAL_FPS) \
		--baud $(TELEM_BAUD)

visual-sim: visual-build
	$(PYTHON) visual/uart_bridge.py \
		--sim-bin $(VISUAL_DIR)/Vpong_sim_dual_top \
		--mode $(VISUAL_MODE) \
		--source $(VISUAL_SRC) \
		--fps $(VISUAL_FPS) \
		--baud $(TELEM_BAUD) \
		--no-gui

visual-gui:
	@test -n "$(PORT)" || { echo "Uso: make visual-gui PORT=/dev/pts/N"; exit 1; }
	$(PYTHON) visual/pong_viewer.py --port $(PORT) --baud $(TELEM_BAUD)

visual-test: visual-build
	@mkdir -p simulation/results
	$(IVERILOG) -g2012 -Wall -Wno-timescale -s tb_uart_telemetry -o $(VISUAL_DIR)/tb_uart_telemetry.vvp \
		$(SOC_BASE_RTL) rtl/video/perip_ppu.v $(TELEM_RTL) simulation/testbenches/tb_uart_telemetry.v
	bash -o pipefail -c '$(VVP) $(VISUAL_DIR)/tb_uart_telemetry.vvp | tee simulation/results/tb_uart_telemetry.log'
	bash -o pipefail -c '$(PYTHON) visual/test_uart_protocol.py --sim-bin $(VISUAL_DIR)/Vpong_sim_dual_top | tee simulation/results/test_uart_protocol.log'

verify-fast: stage1-verify stage2-verify stage4-verify stage3-verify stage5-verify stage6-verify stage8-verify visual-test
	@echo "=== VERIFICACION RAPIDA (ETAPAS 1,2,4,3,5,6,8) COMPLETADA ==="

verify-all: verify-fast stage7-verify
	@echo "=== SUITE COMPLETA DE VERIFICACION (ETAPAS 1..8) SUPERADA ==="

clean:
	rm -rf $(BUILD_DIR)
