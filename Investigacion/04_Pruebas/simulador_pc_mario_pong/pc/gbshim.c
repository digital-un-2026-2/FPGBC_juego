/*
 * gbshim.c - "Mini Game Boy" para el PC: guarda la memoria de video que los
 * juegos llenan con la API de GBDK y dibuja cada cuadro, igual que lo haria
 * la PPU de la consola.
 *
 * Modelo de memoria (el de la Game Boy con el LCDC que deja GBDK):
 *   - vram[0..255]   = 0x8000-0x8FFF : sprites 0..255  y  fondo 128..255
 *   - vram[256..383] = 0x9000-0x97FF : fondo 0..127
 *   - mapa de fondo de 32x32 tiles que "da la vuelta", con scroll SCX/SCY
 *   - 40 sprites en la OAM: X+8, Y+16; color 0 = transparente; paleta OBP0
 */
#include "gb/gb.h"
#include "gbshim.h"

uint8_t gb_BGP = 0xE4, gb_OBP0 = 0xE4, gb_OBP1 = 0xE4;
uint8_t gb_nr[0x30];
uint8_t gb_lcd_on, gb_bg_on, gb_spr_on;

static uint8_t vram[384][16];
static uint8_t bgmap[32][32];
static struct { uint8_t y, x, tile; } oam[40];
static uint8_t scx, scy;

static uint8_t fb[GB_W * GB_H * 4];
static int     started;

/* Paleta de la pantalla (0 = mas claro) */
static const uint8_t shade[4][3] = {
    { 224, 248, 208 }, { 136, 192, 112 }, { 52, 104, 86 }, { 8, 24, 32 }
};

static void quit_now(void)
{
    plat_shutdown();
}

static void ensure_started(void)
{
    if (started) return;
    started = 1;
    plat_init();
    atexit(quit_now);
}

/* ---------------- memoria de video ---------------- */

void set_bkg_data(uint8_t first, uint8_t n, const uint8_t *data)
{
    unsigned i, idx;
    for (i = 0; i < n; i++) {
        idx = (unsigned)(uint8_t)(first + i);
        idx = (idx < 128) ? 256 + idx : idx;          /* fondo 0..127 -> 0x9000 */
        memcpy(vram[idx], data + i * 16, 16);
    }
}

void set_sprite_data(uint8_t first, uint8_t n, const uint8_t *data)
{
    unsigned i;
    for (i = 0; i < n; i++)
        memcpy(vram[(uint8_t)(first + i)], data + i * 16, 16);
}

void set_bkg_tiles(uint8_t x, uint8_t y, uint8_t w, uint8_t h, const uint8_t *tiles)
{
    unsigned r, c;
    for (r = 0; r < h; r++)
        for (c = 0; c < w; c++)
            bgmap[(y + r) & 31][(x + c) & 31] = tiles[r * w + c];
}

uint8_t set_bkg_tile_xy(uint8_t x, uint8_t y, uint8_t tile)
{
    bgmap[y & 31][x & 31] = tile;
    return tile;
}

void set_sprite_tile(uint8_t nb, uint8_t tile)
{
    if (nb < 40) oam[nb].tile = tile;
}

void move_sprite(uint8_t nb, uint8_t x, uint8_t y)
{
    if (nb < 40) { oam[nb].x = x; oam[nb].y = y; }
}

void hide_sprite(uint8_t nb)
{
    if (nb < 40) { oam[nb].x = 0; oam[nb].y = 0; }
}

void move_bkg(uint8_t x, uint8_t y)
{
    scx = x;
    scy = y;
}

/* ---------------- dibujo de un cuadro ---------------- */

static uint8_t tile_color(unsigned mem, int px, int py)
{
    uint8_t lo  = vram[mem][py * 2];
    uint8_t hi  = vram[mem][py * 2 + 1];
    int     bit = 7 - px;
    return (uint8_t)((((hi >> bit) & 1) << 1) | ((lo >> bit) & 1));
}

static void render(void)
{
    static uint8_t shades[GB_W * GB_H];
    int x, y, i, px, py;

    /* 1) Fondo (con scroll) */
    for (y = 0; y < GB_H; y++) {
        for (x = 0; x < GB_W; x++) {
            uint8_t c = 0, s = 0;
            if (gb_lcd_on && gb_bg_on) {
                int mx = (x + scx) & 255, my = (y + scy) & 255;
                uint8_t id = bgmap[my >> 3][mx >> 3];
                c = tile_color(id < 128 ? 256u + id : id, mx & 7, my & 7);
                s = (uint8_t)((gb_BGP >> (c * 2)) & 3);
            }
            shades[y * GB_W + x] = s;
        }
    }

    /* 2) Sprites de 8x8: el de numero mas bajo queda encima */
    if (gb_lcd_on && gb_spr_on) {
        for (i = 39; i >= 0; i--) {
            for (py = 0; py < 8; py++) {
                y = (int)oam[i].y - 16 + py;
                if (y < 0 || y >= GB_H) continue;
                for (px = 0; px < 8; px++) {
                    uint8_t c;
                    x = (int)oam[i].x - 8 + px;
                    if (x < 0 || x >= GB_W) continue;
                    c = tile_color(oam[i].tile, px, py);
                    if (c) shades[y * GB_W + x] = (uint8_t)((gb_OBP0 >> (c * 2)) & 3);
                }
            }
        }
    }

    /* 3) Tonos -> RGBA */
    for (i = 0; i < GB_W * GB_H; i++) {
        fb[i * 4 + 0] = shade[shades[i]][0];
        fb[i * 4 + 1] = shade[shades[i]][1];
        fb[i * 4 + 2] = shade[shades[i]][2];
        fb[i * 4 + 3] = 255;
    }
}

/* ---------------- tiempo y botones ---------------- */

void vsync(void)
{
    ensure_started();
    render();
    plat_present(fb);
    if (plat_should_quit()) exit(0);
}

void wait_vbl_done(void)
{
    vsync();
}

void delay(uint16_t ms)
{
    unsigned frames = ((unsigned)ms * 60u + 999u) / 1000u;
    while (frames--) vsync();
}

uint8_t joypad(void)
{
    ensure_started();
    return plat_joypad();
}

void waitpad(uint8_t mask)
{
    while (!(joypad() & mask)) vsync();
}

void waitpadup(void)
{
    while (joypad()) vsync();
}
