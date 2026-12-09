#include "gfx.h"

#include <generated/csr.h>

/* Códigos de operación de video_scene_cmd.op (gateware/cores/video_scene.py). */
#define GFX_OP_COMMIT      1u
#define GFX_OP_WRITE_HUD   2u
#define GFX_OP_SET_SPRITE  3u

/* Máscaras de estado en video_scene_status. */
#define GFX_STATUS_INIT_DONE      (1u << CSR_VIDEO_SCENE_STATUS_INIT_DONE_OFFSET)
#define GFX_STATUS_CMD_READY      (1u << CSR_VIDEO_SCENE_STATUS_CMD_READY_OFFSET)
#define GFX_STATUS_COMMIT_PENDING (1u << CSR_VIDEO_SCENE_STATUS_COMMIT_PENDING_OFFSET)

/* Limites en numero de lecturas CSR, NO en milisegundos. Ajustables
 * al reloj/latencia del SoC. Un fallo queda latched: no se envian mas
 * comandos a una escena cuyo estado ya no se puede garantizar. */
#ifndef GFX_PANEL_POLL_LIMIT
#define GFX_PANEL_POLL_LIMIT 10000000u
#endif
#ifndef GFX_CMD_POLL_LIMIT
#define GFX_CMD_POLL_LIMIT   2000000u
#endif
#ifndef GFX_VSYNC_POLL_LIMIT
#define GFX_VSYNC_POLL_LIMIT 2000000u
#endif
static uint32_t gfx_fault;
static uint32_t gfx_fault_status;

uint32_t gfx_get_fault(void) { return gfx_fault; }
uint32_t gfx_get_fault_status(void) { return gfx_fault_status; }

static bool gfx_wait_bits(uint32_t mask, uint32_t expected,
                          uint32_t polls, uint32_t fault) {
    uint32_t status = 0u;
    if (gfx_fault != GFX_FAULT_NONE) return false;
    while (polls-- != 0u) {
        status = video_scene_status_read();
        if ((status & mask) == expected) return true;
    }
    gfx_fault_status = status;
    gfx_fault = fault;
    return false;
}

static bool gfx_wait_cmd_ready(void) {
    return gfx_wait_bits(GFX_STATUS_CMD_READY, GFX_STATUS_CMD_READY,
                         GFX_CMD_POLL_LIMIT, GFX_FAULT_COMMAND);
}

static bool gfx_wait_commit_clear(void) {
    return gfx_wait_bits(GFX_STATUS_COMMIT_PENDING, 0u,
                         GFX_VSYNC_POLL_LIMIT, GFX_FAULT_VSYNC);
}

bool gfx_is_panel_ready(void) {
    return (video_scene_status_read() & GFX_STATUS_INIT_DONE) != 0u;
}

void gfx_wait_panel_ready(void) {
    (void)gfx_wait_bits(GFX_STATUS_INIT_DONE, GFX_STATUS_INIT_DONE,
                        GFX_PANEL_POLL_LIMIT, GFX_FAULT_PANEL);
}

void gfx_sprite_set(uint8_t id, int8_t x, int8_t y,
                    uint8_t pattern, uint32_t rgb888, bool enable) {
    if (id >= GFX_MAX_SPRITES) {
        return;
    }

    uint32_t cfg =
        (((uint32_t)(id & 0x3u))           << CSR_VIDEO_SCENE_SPRITE_CFG_ID_OFFSET)      |
        (((uint32_t)(pattern & 0x3u))      << CSR_VIDEO_SCENE_SPRITE_CFG_PATTERN_OFFSET) |
        (((uint32_t)(enable ? 1u : 0u))    << CSR_VIDEO_SCENE_SPRITE_CFG_ENABLE_OFFSET)  |
        (((uint32_t)((uint8_t)x))          << CSR_VIDEO_SCENE_SPRITE_CFG_X_OFFSET)       |
        (((uint32_t)((uint8_t)y))          << CSR_VIDEO_SCENE_SPRITE_CFG_Y_OFFSET);

    if (!gfx_wait_cmd_ready()) return;
    video_scene_sprite_color_write(rgb888 & 0xFFFFFFu);
    video_scene_sprite_cfg_write(cfg);
    video_scene_cmd_write(GFX_OP_SET_SPRITE);
}

void gfx_sprite_hide(uint8_t id) {
    gfx_sprite_set(id, 0, 0, 0u, 0u, false);
}

void gfx_hud_putc(uint8_t col, char c) {
    if (col >= GFX_HUD_COLS) {
        return;
    }

    uint32_t cfg =
        (((uint32_t)(col & 0xFu))          << CSR_VIDEO_SCENE_HUD_CFG_COL_OFFSET)  |
        (((uint32_t)((uint8_t)c & 0x7Fu))  << CSR_VIDEO_SCENE_HUD_CFG_CHAR_OFFSET);

    if (!gfx_wait_cmd_ready()) return;
    video_scene_hud_cfg_write(cfg);
    video_scene_cmd_write(GFX_OP_WRITE_HUD);
}

void gfx_hud_puts(uint8_t col, const char *s) {
    if (s == 0) {
        return;
    }
    while (*s != '\0' && col < GFX_HUD_COLS) {
        gfx_hud_putc(col++, *s++);
    }
}

void gfx_hud_u16(uint8_t col, uint16_t value, uint8_t digits) {
    if (digits == 0u || col >= GFX_HUD_COLS) {
        return;
    }
    if (digits > 5u) {
        digits = 5u;
    }

    char buf[5];
    for (int i = (int)digits - 1; i >= 0; --i) {
        buf[i] = (char)('0' + (value % 10u));
        value /= 10u;
    }
    for (uint8_t i = 0u; i < digits && (uint8_t)(col + i) < GFX_HUD_COLS; ++i) {
        gfx_hud_putc((uint8_t)(col + i), buf[i]);
    }
}

void gfx_wait_vsync(void) {
    /* Primero esperar el acuse CDC del comando; despues su publicacion. */
    if (!gfx_wait_cmd_ready()) return;
    (void)gfx_wait_commit_clear();
}

void gfx_commit(bool wait_vsync) {
    /* No publicar otro COMMIT sobre uno todavia pendiente. */
    if (!gfx_wait_cmd_ready() || !gfx_wait_commit_clear()) return;
    video_scene_cmd_write(GFX_OP_COMMIT);
    if (wait_vsync) gfx_wait_vsync();
}
