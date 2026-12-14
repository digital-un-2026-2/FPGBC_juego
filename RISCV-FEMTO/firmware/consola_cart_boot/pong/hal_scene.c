/*
 * hal_scene.c - HAL de Pong para el SoC oficial FPGBC_digital_UN con --video scene.
 *
 * Usa exclusivamente el motor grafico oficial de soc/FPGBC_pantalla (gfx.h):
 *   - Rejilla logica 120x120 escalada 6x a 720x720 en el panel MIPI DSI.
 *   - 3 sprites dinamicos 16x16 (raqueta J1, raqueta J2, pelota).
 *   - Fondo dinamico 24x24 RGB888 con paleta azul oscuro (menu y cancha).
 *   - Rejilla HUD completa 15x15 con actualizacion diferencial por celda y
 *     fuente dinamica (0-9, A-Z, >, :, -, !, ., +, ?, /).
 *   - Botones fisicos (game_buttons) con antirrebote de 2 cuadros.
 *   - Enlace 1 VS 1 (uart_link.c via --wrap) y audio PWM (hal_audio.c via --wrap).
 */
#include <stdbool.h>
#include <stdint.h>

#include <generated/csr.h>
#include <generated/soc.h>
#include <irq.h>
#include <libbase/uart.h>
#include <lib_unal/game_buttons.h>

#include "gfx.h"
#include "hal.h"
#include "tiles.h"
#include "scene_hud.h"

/* Geometria de la cancha 80x72 centrada en la rejilla logica 120x120 */
#define OFS_X  20
#define OFS_Y  28

/* Ids de sprite que usa game.c */
#define SPR_P1    0
#define SPR_P2    4
#define SPR_BALL  8

#define COLOR_P1    GFX_RGB(80, 200, 255)
#define COLOR_P2    GFX_RGB(255, 120, 80)
#define COLOR_BALL  GFX_RGB(255, 255, 255)

static char    hud_target[GFX_HUD_ROWS][GFX_HUD_COLS];
static char    hud_actual[GFX_HUD_ROWS][GFX_HUD_COLS];
static bool    hud_dirty = true;
static uint8_t current_bg_mode = 0xFFu;

/* Antirrebote por bit (2 muestras consecutivas iguales) */
static uint8_t btn_prev_raw;
static uint8_t btn_stable;

/* ------------------------------------------------------- carga de assets */
static void cargar_patrones_pong(void)
{
    static const uint8_t pat_raqueta[8] = {
        0xC0u, 0xC0u, 0xC0u, 0xC0u, 0xC0u, 0xC0u, 0xC0u, 0xC0u
    };
    static const uint8_t pat_pelota[8] = {
        0xC0u, 0xC0u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u, 0x00u
    };

    gfx_pattern_load(GFX_PAT_INVADER, pat_raqueta);
    gfx_pattern_load(GFX_PAT_SAUCER,  pat_pelota);
    gfx_pattern_load(GFX_PAT_CANNON,  pat_raqueta);
}

void hal_scene_bg_mode(uint8_t mode)
{
    uint8_t fila, col;

    if (mode == current_bg_mode)
        return;
    current_bg_mode = mode;

    /* Paleta azul oscuro elegante del diseno grafico de Pong */
    for (fila = 0u; fila < GFX_BG_H; fila++) {
        for (col = 0u; col < GFX_BG_W; col++) {
            uint32_t color = GFX_RGB(0x08, 0x0C, 0x18);
            if (mode == SCENE_BG_FIELD) {
                if (col >= 4u && col <= 19u && fila >= 7u && fila <= 19u) {
                    color = GFX_RGB(0x0C, 0x12, 0x20);
                    if (fila == 7u || fila == 19u)
                        color = GFX_RGB(0x70, 0xB0, 0xE0);
                    else if (col == 11u && (fila & 1u) == 0u)
                        color = GFX_RGB(0x48, 0x70, 0xA0);
                }
            } else {
                if (col >= 1u && col <= 22u && fila >= 1u && fila <= 22u)
                    color = GFX_RGB(0x0C, 0x12, 0x20);
            }
            gfx_bg_set_pixel(col, fila, color);
        }
    }
}

void hal_scene_hud_clear(void)
{
    uint8_t r, c;
    for (r = 0u; r < GFX_HUD_ROWS; r++) {
        for (c = 0u; c < GFX_HUD_COLS; c++)
            hud_target[r][c] = ' ';
    }
    hud_dirty = true;
}

void hal_scene_hud_clear_row(uint8_t row)
{
    uint8_t c;
    if (row >= GFX_HUD_ROWS)
        return;
    for (c = 0u; c < GFX_HUD_COLS; c++)
        hud_target[row][c] = ' ';
    hud_dirty = true;
}

void hal_scene_hud_putc(uint8_t col, uint8_t row, char c)
{
    if (col >= GFX_HUD_COLS || row >= GFX_HUD_ROWS)
        return;
    if (hud_target[row][col] != c) {
        hud_target[row][col] = c;
        hud_dirty = true;
    }
}

void hal_scene_hud_puts(uint8_t col, uint8_t row, const char *s)
{
    if (s == 0 || row >= GFX_HUD_ROWS)
        return;
    while (*s != '\0' && col < GFX_HUD_COLS) {
        hal_scene_hud_putc(col++, row, *s++);
    }
}

static void flush_hud(void)
{
    uint8_t r, c;
    for (r = 0u; r < GFX_HUD_ROWS; r++) {
        for (c = 0u; c < GFX_HUD_COLS; c++) {
            if (hud_target[r][c] != hud_actual[r][c]) {
                gfx_hud_putc_at(c, r, hud_target[r][c]);
                hud_actual[r][c] = hud_target[r][c];
            }
        }
    }
    hud_dirty = false;
}

/* ----------------------------------------------------------------- init */
void hal_init(void)
{
    uint8_t r, c;

#ifdef CONFIG_CPU_HAS_INTERRUPT
    irq_setmask(0);
    irq_setie(1);
#endif
    uart_init();

    gfx_wait_panel_ready();
    cargar_patrones_pong();
    hal_scene_bg_mode(SCENE_BG_MENU);

    btn_prev_raw = 0u;
    btn_stable   = 0u;

    gfx_sprite_hide(0);
    gfx_sprite_hide(1);
    gfx_sprite_hide(2);
    gfx_hud_clear_all();
    for (r = 0u; r < GFX_HUD_ROWS; r++) {
        for (c = 0u; c < GFX_HUD_COLS; c++) {
            hud_target[r][c] = ' ';
            hud_actual[r][c] = ' ';
        }
    }
    hud_dirty = false;
    gfx_commit(true);
}

void hal_shutdown(void) {}

static char tile_a_ascii(uint8_t t)
{
    if (t >= TILE_DIGIT0 && t < TILE_DIGIT0 + 10)
        return (char)('0' + (t - TILE_DIGIT0));
    if (t >= TILE_LETTER_A && t < TILE_LETTER_A + 26)
        return (char)('A' + (t - TILE_LETTER_A));
    if (t == TILE_CURSOR)
        return '>';
    return ' ';
}

/* Carga la fuente del HUD desde los tiles 2bpp del juego + simbolos de UI */
void hal_load_tiles(uint8_t first, uint8_t count, const uint8_t *data)
{
    static const uint8_t glifo_dos_puntos[8] = {0x00, 0x18, 0x18, 0x00, 0x00, 0x18, 0x18, 0x00};
    static const uint8_t glifo_guion[8]      = {0x00, 0x00, 0x00, 0x7E, 0x00, 0x00, 0x00, 0x00};
    static const uint8_t glifo_exclam[8]     = {0x18, 0x18, 0x18, 0x18, 0x18, 0x00, 0x18, 0x00};
    static const uint8_t glifo_punto[8]      = {0x00, 0x00, 0x00, 0x00, 0x00, 0x18, 0x18, 0x00};
    static const uint8_t glifo_mas[8]        = {0x00, 0x18, 0x18, 0x7E, 0x18, 0x18, 0x00, 0x00};
    static const uint8_t glifo_pregunta[8]   = {0x3C, 0x66, 0x06, 0x0C, 0x18, 0x00, 0x18, 0x00};
    static const uint8_t glifo_barra[8]      = {0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x00, 0x00};
    uint8_t i, r;

    if (data == 0)
        return;

    gfx_font_clear();
    for (i = 0u; i < count; i++) {
        char c = tile_a_ascii((uint8_t)(first + i));
        if (c != ' ') {
            uint8_t rows[8];
            const uint8_t *tile = data + ((uint32_t)i * 16u);
            for (r = 0u; r < 8u; r++)
                rows[r] = (uint8_t)(tile[2u * r] | tile[2u * r + 1u]);
            gfx_font_load_glyph(c, rows);
        }
    }
    gfx_font_load_glyph(':', glifo_dos_puntos);
    gfx_font_load_glyph('-', glifo_guion);
    gfx_font_load_glyph('!', glifo_exclam);
    gfx_font_load_glyph('.', glifo_punto);
    gfx_font_load_glyph('+', glifo_mas);
    gfx_font_load_glyph('?', glifo_pregunta);
    gfx_font_load_glyph('/', glifo_barra);
}

void hal_set_bg(uint8_t tx, uint8_t ty, uint8_t tile)
{
    (void)tx;
    (void)ty;
    (void)tile;
}

/* -------------------------------------------------------------- sprites */
static int8_t a_x(int16_t x) { return (int8_t)(OFS_X + (x >> 1)); }
static int8_t a_y(int16_t y) { return (int8_t)(OFS_Y + (y >> 1)); }

void hal_set_sprite(uint8_t id, int16_t x, int16_t y, uint8_t tile)
{
    (void)tile;
    if (id == SPR_P1)
        gfx_sprite_set(0, a_x(x), a_y(y), GFX_PAT_INVADER, COLOR_P1, true);
    else if (id == SPR_P2)
        gfx_sprite_set(1, a_x(x), a_y(y), GFX_PAT_INVADER, COLOR_P2, true);
    else if (id == SPR_BALL)
        gfx_sprite_set(2, a_x(x), a_y(y), GFX_PAT_SAUCER, COLOR_BALL, true);
}

void hal_hide_sprite(uint8_t id)
{
    if (id == SPR_P1)        gfx_sprite_hide(0);
    else if (id == SPR_P2)   gfx_sprite_hide(1);
    else if (id == SPR_BALL) gfx_sprite_hide(2);
}

/* -------------------------------------------------------------- botones */
uint8_t hal_buttons(void)
{
#ifdef CSR_GAME_BUTTONS_BASE
    uint32_t n   = game_buttons_in_read();    /* activos en bajo: 0 = presionado */
    uint8_t  raw = 0u;
    uint8_t  same;

    if (!(n & (1u << GAME_BUTTONS_UP)))     raw |= BTN_UP;
    if (!(n & (1u << GAME_BUTTONS_DOWN)))   raw |= BTN_DOWN;
    if (!(n & (1u << GAME_BUTTONS_LEFT)))   raw |= BTN_LEFT;
    if (!(n & (1u << GAME_BUTTONS_RIGHT)))  raw |= BTN_RIGHT;
    if (!(n & (1u << GAME_BUTTONS_A)))      raw |= BTN_A;
    if (!(n & (1u << GAME_BUTTONS_B)))      raw |= BTN_B;
    if (!(n & (1u << GAME_BUTTONS_START)))  raw |= BTN_START;
    if (!(n & (1u << GAME_BUTTONS_SELECT))) raw |= BTN_SELECT;

    same         = (uint8_t)~(raw ^ btn_prev_raw);
    btn_stable   = (uint8_t)((btn_stable & (uint8_t)~same) | (raw & same));
    btn_prev_raw = raw;
    return btn_stable;
#else
    return 0u;
#endif
}

/* --------------------------------------------------------------- enlace */
void hal_link_send(uint8_t byte)
{
    uart_write((char)byte);
}

int hal_link_recv(void)
{
    if (!uart_read_nonblock())
        return -1;
    return (uint8_t)uart_read();
}

/* --------------------------------------------------------------- sonido */
void hal_tone(uint16_t hz);
void hal_tone(uint16_t hz)
{
    (void)hz;
}

/* --------------------------------------------------------------- cuadro */
int hal_frame(void)
{
    if (hud_dirty)
        flush_hud();
    gfx_commit(true);
    return 1;
}
