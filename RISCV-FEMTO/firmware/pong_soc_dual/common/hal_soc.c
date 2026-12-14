/*
 * hal_soc.c - Implementacion de hal.h para el SoC standalone pong_soc (FPGBC)
 *
 * Conecta el juego original de pongv1.9 (game.c, tiles.c, link.c, main.c)
 * sin modificarlo contra los perifericos hardware MMIO en Verilog:
 *   - PPU dual-clock (0x0050_0000, mapa VIDEO.md)
 *   - Botones FPGBC con antirrebote HW (0x0041_0000)
 *   - UART 57600 8N1 con FIFOs RX/TX sobre GB Link (0x0040_0000)
 *   - Timer de cuadro y estado MIPI (0x0043_0000)
 *   - Audio: pines identificados en FPGBC_digital_UN/FPGBC_sonido (audio_l=56,
 *     audio_r=57, amp_sd=58, vol_up=119, vol_down=121); en este HAL standalone queda en silencio.
 */
#include "hal.h"
#include "soc_regs.h"
#include "player_cfg.h"

#ifndef PLAYER_ID
#define PLAYER_ID 1
#endif

static uint32_t frame_cnt;

/* Utilidades bare-metal por si el compilador emite llamadas con -fno-builtin */
void *memset(void *dst, int c, unsigned int n)
{
    uint8_t *p = (uint8_t *)dst;
    while (n--) {
        *p++ = (uint8_t)c;
    }
    return dst;
}

void *memcpy(void *dst, const void *src, unsigned int n)
{
    uint8_t       *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    while (n--) {
        *d++ = *s++;
    }
    return dst;
}

void hal_init(void)
{
    uint32_t i;

    frame_cnt = 0u;
    SYS_STATUS = 0x50470000u;

    /* Limpiar UART RX FIFO y banderas de error */
    UART_CTRL = UART_CTRL_CLEAR_RX | UART_CTRL_CLEAR_ERR;

    /* Inicializar memorias de video PPU a estado limpio */
    PPU_VID_CTRL = 0u;
    PPU_VID_SCX  = 0u;
    PPU_VID_SCY  = 0u;

    for (i = 0u; i < 1024u; i++) {
        PPU_BG_MAP[i] = 0u;
    }
    for (i = 0u; i < MAX_SPRITES; i++) {
        PPU_OAM[i] = 0u;
    }

    PPU_VID_STATUS = PPU_STATUS_VBLANK_F;
    PPU_VID_CTRL   = PPU_CTRL_BG_ON | PPU_CTRL_SPR_ON;

    /* Configurar timer de respaldo / simulacion a ~60 Hz */
    SYS_TIMER_PERIOD = TIMER_FRAME_CYCLES;
    SYS_TIMER_STATUS = SYS_TIMER_TICK_F;

    /*
     * Desfase determinista inicial entre FPGA 1 y FPGA 2 para romper simetria
     * si ambas placas arrancan exactamente en el mismo ciclo.
     */
    if (PLAYER_ID > 1) {
        for (i = 0u; i < (uint32_t)PLAYER_ID; i++) {
            while ((SYS_TIMER_STATUS & SYS_TIMER_TICK_F) == 0u) {}
            SYS_TIMER_STATUS = SYS_TIMER_TICK_F;
        }
    }
}

void hal_shutdown(void)
{
    /* Sistema embebido continuo: no retorna */
}

void hal_load_tiles(uint8_t first, uint8_t count, const uint8_t *data)
{
    uint32_t total;
    uint32_t offset;
    uint32_t i;

    if ((uint32_t)first + (uint32_t)count > MAX_TILES) {
        return;
    }

    total  = (uint32_t)count << 4;
    offset = (uint32_t)first << 4;
    for (i = 0u; i < total; i++) {
        PPU_TILE_RAM[offset + i] = data[i];
    }
}

void hal_set_bg(uint8_t tx, uint8_t ty, uint8_t tile)
{
    if (tx >= MAP_W || ty >= MAP_H || tile >= MAX_TILES) {
        return;
    }
    PPU_BG_MAP[((uint32_t)ty << 5) + tx] = tile;
}

void hal_set_sprite(uint8_t id, int16_t x, int16_t y, uint8_t tile)
{
    uint32_t w;

    if (id >= MAX_SPRITES || tile >= MAX_TILES) {
        return;
    }

    w  = (uint32_t)(uint8_t)(y + 16);
    w |= (uint32_t)(uint8_t)(x + 8) << 8;
    w |= (uint32_t)tile << 16;
    w |= (uint32_t)PPU_OAM_VISIBLE << 24;
    PPU_OAM[id] = w;
}

void hal_hide_sprite(uint8_t id)
{
    if (id >= MAX_SPRITES) {
        return;
    }
    PPU_OAM[id] = 0u;
}

uint8_t hal_buttons(void)
{
    return (uint8_t)(BTN_STATE & 0xFFu);
}

void hal_link_send(uint8_t byte)
{
    while (UART_STATUS & UART_ST_TX_FULL) {}
    UART_DATA = (uint32_t)byte;
}

int hal_link_recv(void)
{
    uint32_t word = UART_DATA;
    if (word & UART_DATA_VALID) {
        return (int)(word & 0xFFu);
    }
    return -1;
}

void hal_tone(uint16_t hz)
{
    /* Pines fisicos identificados en FPGBC_digital_UN/FPGBC_sonido: audio_l=56, audio_r=57, amp_sd=58 */
    (void)hz;
}

int hal_frame(void)
{
#ifdef FORCE_TIMER_FRAME
    while ((SYS_TIMER_STATUS & SYS_TIMER_TICK_F) == 0u) {}
    SYS_TIMER_STATUS = SYS_TIMER_TICK_F;
#else
    if (SYS_INFO & SYS_INFO_MIPI_READY) {
        while ((PPU_VID_STATUS & PPU_STATUS_VBLANK_F) == 0u) {}
        PPU_VID_STATUS = PPU_STATUS_VBLANK_F;
    } else {
        while ((SYS_TIMER_STATUS & SYS_TIMER_TICK_F) == 0u) {}
        SYS_TIMER_STATUS = SYS_TIMER_TICK_F;
    }
#endif

    frame_cnt++;
    SYS_STATUS = 0x50470000u | (frame_cnt & 0xFFFFu);
    return 1;
}
