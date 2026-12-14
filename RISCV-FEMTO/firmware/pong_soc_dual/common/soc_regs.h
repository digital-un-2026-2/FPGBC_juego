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
