/*
 * soc_regs.h - Definiciones de registros mapeados en memoria de pong_soc
 */
#ifndef SOC_REGS_H
#define SOC_REGS_H

#include <stdint.h>

#ifndef CLK_HZ
#define CLK_HZ 40000000u
#endif

#ifndef TIMER_FRAME_CYCLES
#define TIMER_FRAME_CYCLES (CLK_HZ / 60u)  /* 666,666 ciclos @ 40 MHz */
#endif

/* UART GB Link (Base 0x0040_0000, 57600 8N1, FIFOs RX 64B / TX 32B) */
#define UART_BASE            0x00400000u
#define UART_DATA            (*(volatile uint32_t *)(UART_BASE + 0x00u))
#define UART_STATUS          (*(volatile uint32_t *)(UART_BASE + 0x04u))
#define UART_CTRL            (*(volatile uint32_t *)(UART_BASE + 0x08u))

#define UART_DATA_VALID      (1u << 8)
#define UART_ST_RX_AVAIL     (1u << 0)
#define UART_ST_TX_FULL      (1u << 1)
#define UART_ST_TX_BUSY      (1u << 2)
#define UART_ST_RX_OVF       (1u << 3)
#define UART_ST_RX_ERR       (1u << 4)
#define UART_CTRL_CLEAR_RX   (1u << 0)
#define UART_CTRL_CLEAR_ERR  (1u << 1)

/* Botones FPGBC (Base 0x0041_0000, filtrados con antirrebote HW) */
#define BTN_BASE             0x00410000u
#define BTN_STATE            (*(volatile uint32_t *)(BTN_BASE + 0x00u))
#define BTN_RAW              (*(volatile uint32_t *)(BTN_BASE + 0x04u))

/* Sistema y Timer (Base 0x0043_0000) */
#define SYS_BASE             0x00430000u
#define SYS_STATUS           (*(volatile uint32_t *)(SYS_BASE + 0x00u))
#define SYS_CYCLES           (*(volatile uint32_t *)(SYS_BASE + 0x04u))
#define SYS_TIMER_PERIOD     (*(volatile uint32_t *)(SYS_BASE + 0x08u))
#define SYS_TIMER_STATUS     (*(volatile uint32_t *)(SYS_BASE + 0x0Cu))
#define SYS_INFO             (*(volatile uint32_t *)(SYS_BASE + 0x10u))

#define SYS_TIMER_TICK_F     (1u << 0)
#define SYS_INFO_MIPI_READY  (1u << 0)

/* Controlador I2C Maestro / EEPROM ST24C04 (Base 0x0045_0000) */
#define I2C_BASE             0x00450000u
#define I2C_CTRL             (*(volatile uint32_t *)(I2C_BASE + 0x00u))
#define I2C_STATUS           (*(volatile uint32_t *)(I2C_BASE + 0x00u))
#define I2C_ADDR             (*(volatile uint32_t *)(I2C_BASE + 0x04u))
#define I2C_WDATA            (*(volatile uint32_t *)(I2C_BASE + 0x08u))
#define I2C_RDATA            (*(volatile uint32_t *)(I2C_BASE + 0x0Cu))
#define I2C_DEV              (*(volatile uint32_t *)(I2C_BASE + 0x10u))
#define I2C_ID               (*(volatile uint32_t *)(I2C_BASE + 0x14u))

#define I2C_CMD_WRITE_BYTE     1u
#define I2C_CMD_READ_BYTE      2u
#define I2C_CMD_SEQ_READ_START 3u
#define I2C_CMD_SEQ_READ_NEXT  4u
#define I2C_CMD_SEQ_READ_LAST  5u
#define I2C_CMD_PAGE_WR_START  6u
#define I2C_CMD_PAGE_WR_NEXT   7u
#define I2C_CMD_PAGE_WR_STOP   8u
#define I2C_CMD_ACK_POLL       9u
#define I2C_CMD_ABORT_STOP     10u

#define I2C_CTRL_CLEAR_ERR     (1u << 4)
#define I2C_CTRL_NO_TWR_WAIT   (1u << 5)
#define I2C_CTRL_CUSTOM_DEV    (1u << 6)

#define I2C_ST_BUSY            (1u << 0)
#define I2C_ST_ACK_ERR         (1u << 1)
#define I2C_ST_TIMEOUT_ERR     (1u << 2)
#define I2C_ST_BUS_HELD        (1u << 3)
#define I2C_ST_DONE            (1u << 4)
#define I2C_ST_ERR_STAGE_SHIFT 5u
#define I2C_ST_ERR_STAGE_MASK  (0x7u << I2C_ST_ERR_STAGE_SHIFT)
#define I2C_ID_EXPECTED        0x24C00100u

/* Controlador de Video PPU (Base 0x0050_0000, compatible VIDEO.md) */
#define PPU_BASE             0x00500000u
#define PPU_TILE_RAM         ((volatile uint8_t  *)(PPU_BASE + 0x0000u))
#define PPU_BG_MAP           ((volatile uint8_t  *)(PPU_BASE + 0x0400u))
#define PPU_OAM              ((volatile uint32_t *)(PPU_BASE + 0x0800u))
#define PPU_VID_CTRL         (*(volatile uint32_t *)(PPU_BASE + 0x0C00u))
#define PPU_VID_STATUS       (*(volatile uint32_t *)(PPU_BASE + 0x0C04u))
#define PPU_VID_SCX          (*(volatile uint32_t *)(PPU_BASE + 0x0C08u))
#define PPU_VID_SCY          (*(volatile uint32_t *)(PPU_BASE + 0x0C0Cu))

#define PPU_CTRL_BG_ON       (1u << 0)
#define PPU_CTRL_SPR_ON      (1u << 1)
#define PPU_STATUS_IN_VBLANK (1u << 0)
#define PPU_STATUS_VBLANK_F  (1u << 1)
#define PPU_OAM_VISIBLE      0x80u

#endif
