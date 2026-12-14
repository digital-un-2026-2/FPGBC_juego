#ifndef FPGBC_GFX_H
#define FPGBC_GFX_H

#include <stdbool.h>
#include <stdint.h>

/* Dimensiones de la rejilla lógica (escalada 6x a 720x720 en el LCD). */
#define GFX_SCREEN_W      120
#define GFX_SCREEN_H      120

/* Sprites: 3 slots (0..2), tamaño lógico 16x16 (96x96 píxeles físicos). */
#define GFX_MAX_SPRITES   3u
#define GFX_SPRITE_W      16
#define GFX_SPRITE_H      16

/* Patrones de sprite disponibles en ROM. */
#define GFX_PAT_INVADER   0u
#define GFX_PAT_SAUCER    1u
#define GFX_PAT_CANNON    2u

/* Barra HUD superior: 15 columnas (0..14), ASCII de 7 bits. */
#define GFX_HUD_COLS      15u

/* Helper para construir colores RGB888 de 24 bits. */
#define GFX_RGB(r, g, b) \
    ((((uint32_t)(r) & 0xFFu) << 16) | (((uint32_t)(g) & 0xFFu) << 8) | ((uint32_t)(b) & 0xFFu))

/* Estado del enlace MIPI DSI. */
/* Fallos persistentes de video; se conservan hasta reiniciar el programa. */
#define GFX_FAULT_NONE       0u
#define GFX_FAULT_PANEL      1u
#define GFX_FAULT_COMMAND    2u
#define GFX_FAULT_VSYNC      3u
uint32_t gfx_get_fault(void);
uint32_t gfx_get_fault_status(void);

bool gfx_is_panel_ready(void);
void gfx_wait_panel_ready(void);

/* Control de sprites (escriben en tabla sombra hasta gfx_commit). */
void gfx_sprite_set(uint8_t id, int8_t x, int8_t y,
                    uint8_t pattern, uint32_t rgb888, bool enable);
void gfx_sprite_hide(uint8_t id);

/* Control del HUD (escriben en tabla sombra hasta gfx_commit). */
void gfx_hud_putc(uint8_t col, char c);
void gfx_hud_puts(uint8_t col, const char *s);
void gfx_hud_u16(uint8_t col, uint16_t value, uint8_t digits);

/* Publicación atómica al inicio del siguiente cuadro (VSync). */
void gfx_commit(bool wait_vsync);
void gfx_wait_vsync(void);

#endif /* FPGBC_GFX_H */
